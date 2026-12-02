# n3: n2's columns page on plain http-nu, its state in the xs store
# http-nu opens. The page is n2's own templates (templates/), fed from
# the store's frames, folded (fold.nu) into what n2's server gives them
# (view.nu).
#
#   http-nu --datastar --store ./store 127.0.0.1:3093 serve.nu
use http-nu/datastar *
use fold.nu
use view.nu

const DIR = path self .
const TPL = path self ./templates
let page_tpl = .mj compile ($TPL | path join niri.html)
let live_tpl = .mj compile ($TPL | path join niri_live.html)
let glance_tpl = .mj compile ($TPL | path join stacks_glance.html)

def now [] { date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }
# a new id each start, as n2's boot id: a page on an old stream reopens it
let BOOT = random chars --length 8
def board []: nothing -> record { .cat | reduce --fold (fold empty) {|f, b| $b | fold step $f } }
# the board once the store's history is read (xs.threshold), then after each new frame
def live [each_board: closure] {
  .cat --follow | generate {|f, s = {b: {n: 0 cards: {} sleeps: {}} live: false}|
    if $f.topic == "xs.threshold" { return {out: $s.b next: ($s | update live true)} }
    let s = $s | update b {|x| $x.b | fold step $f }
    if $s.live { {out: $s.b next: $s} } else { {next: $s} }
  } | each $each_board
}
def cols [b: record]: nothing -> string {
  let ts = $b | view threads
  {cols: ($ts | sort-by since_ms --reverse | each {|t| {kind: task ms: $t.since_ms t: $t} }) closed: []} | .mj render $live_tpl
}
def glance [b: record]: nothing -> string { {counts: (view counts ($b | view threads)) home: "/"} | .mj render $glance_tpl }
def page [b: record]: nothing -> string {
  {
    title: "n3" description: "" current: "/" rev: "1" pages: [] nav_rev: "" brand: "n3"
    brand_css: (open ($DIR | path join www brand.css)) brand_pick: "null" own_stream: false datastar: $DATASTAR_JS_PATH icons: (view icons) sid: ""
    glance: (glance $b) request_area: (view busy-area input) request_box: (view send-box input "/request?page=%2F" "New request")
    brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a>" disk: "" rename_area: "" rename_box: ""
    live: (cols $b)
  } | .mj render $page_tpl
}
def signals [req: record]: string -> record { let r = $in; if ($r | is-empty) { {} } else { $r | from datastar-signals $req | default {} } }
def ok [] { null | metadata set { merge {'http.response': {status: 204}} } }
# the pictures and files sent with a box: <sig>_images, their URLs, space apart
def images [s: record, sig: string]: nothing -> list { $s | get -o $"($sig)_images" | default "" | split row " " | where {|u| $u | str starts-with "/uploads/" } }

{|req|
  let body = $in
  let raw = try { $body | default "" | if ($in | describe) == binary { decode utf-8 } else { into string } } catch { "" }
  let id = $req.path | parse -r '^/[a-z]+/(?<id>\d+)$' | get 0?.id
  match [$req.method ($req.path | str replace -r '/\d+$' '/:id')] {
    ["GET" "/"] | ["GET" "/prototypes/niri/"] => { page (board) }
    # the columns and the counts on each change, and the heartbeat's echo
    # (base.html: the page POSTs /heartbeat and reads it back here), first
    # a beat of its own the moment the stream opens
    ["GET" "/prototypes/niri/sse"] => {
      null | interleave { live {|b| [(cols $b | to datastar-patch-elements) (glance $b | to datastar-patch-elements)] } | flatten } { .bus sub "n3.beat" | each {|e| {n2beat: ($e.value.n? | default "")} | to datastar-patch-signals } }
      | prepend ({n2beat: $"open:($BOOT)"} | to datastar-patch-signals) | to sse
    }
    ["POST" "/heartbeat"] => { {n: ($raw | from json | get -o n | default "" | into string)} | .bus pub "n3.beat"; null | metadata set { merge {'http.response': {status: 204 headers: {'x-n2-boot': $BOOT}}} } }
    ["GET" "/ping"] => { null | metadata set { merge {'http.response': {status: 204 headers: {'cache-control': 'no-store' 'x-n2-boot': $BOOT}}} } }
    ["GET" $f] if ($f | str starts-with "/static/") => { .static ($DIR | path join www) ($req.path | str replace "/static/" "/") }
    ["POST" "/request"] => {
      let s = $raw | signals $req
      let text = $s.input? | default "" | str trim
      if $text != "" { .append n3.request --meta {text: $text page: ($req.query.page? | default "") images: (images $s input) at: (now)} | ignore }
      {input: "" input_images: "" input_busy: false input_from: ""} | to datastar-patch-signals | to sse
    }
    ["POST" "/followup/:id"] => {
      let s = $raw | signals $req
      let text = $s | get -o $"fu($id)" | default "" | str trim
      if $text != "" { .append n3.request --meta {text: $text re: ($id | into int) images: (images $s $"fu($id)") at: (now)} | ignore }
      ok
    }
    ["POST" "/answer/:id"] => {
      let s = $raw | signals $req
      let c = (board).cards | get -o $id
      let i = $req.query.c? | if $in == null { null } else { into int }
      let typed = $s | get -o $"ans($id)" | default "" | str trim
      if $c != null and $c.answer == "" {
        let pick = if $i == null { $typed } else if $typed == "" { $c.choices | get $i } else { $"($c.choices | get $i)\n($typed)" }
        .append n3.answer --meta {card: ($id | into int) answer: $pick images: (images $s $"ans($id)")} | ignore
      }
      ok
    }
    ["POST" "/clear/:id"] => { .append n3.clear --meta {task: ($id | into int) undo: ($req.query.undo? == "1")} | ignore; ok }
    ["POST" "/sleep/:id"] => { .append n3.sleep --meta {task: ($id | into int) until: ($req.query.until? | default "")} | ignore; ok }
    ["POST" "/wake/:id"] => { .append n3.wake --meta {task: ($id | into int)} | ignore; ok }
    # a picture or file sent with a box, kept in the store: its frame's
    # content, named in its meta, and fetched back by the frame's id
    ["POST" "/upload"] => {
      let name = $req.query.name? | default "file" | str replace -a -r '[^A-Za-z0-9._-]' '_'
      let f = $body | .append n3.upload --meta {name: $name type: ($req.headers | get -o content-type | default "application/octet-stream")}
      {url: $"/uploads/($f.id)/($name)"} | to json
    }
    ["GET" $u] if ($u | str starts-with "/uploads/") => {
      let fid = $u | split row "/" | get 2
      let f = .cat -T n3.upload | where id == $fid | get 0?
      if $f == null { return ("no such upload" | metadata set { merge {'http.response': {status: 404}} }) }
      .cas $f.hash | metadata set { merge {'http.response': {headers: {content-type: $f.meta.type cache-control: "max-age=31536000, immutable"}}} }
    }
    # the engine's side, as n2's: what waits, its answers, its cards' changes
    ["GET" "/pending"] => { live {|b| {event: pending data: ($b | fold pending | to json -r)} } | to sse }
    ["POST" "/respond/:id"] => {
      let b = $raw | from json
      let before = (board).n
      .append n3.respond --meta ($b | select -o text status steps choices | merge {task: ($id | into int) at: (now)}) | ignore
      {id: ($before + 1)} | to json
    }
    ["POST" "/cards/:id"] => { .append n3.card --meta ($raw | from json | merge {id: ($id | into int)}) | ignore; {ok: true id: $id} | to json }
    ["GET" "/cards.json"] => { (board).cards | values | sort-by id | to json }
    # what n2's pages ask of every server, which n3 has no part of
    _ => { ok }
  }
}

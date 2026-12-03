# n3: n2's columns page on plain http-nu, its state in the xs store
# http-nu opens. The page is n2's own templates (templates/), fed from
# the store's frames, folded (fold.nu) into what n2's server gives them
# (view.nu).
#
#   http-nu --datastar --services --tls cert.pem --store ./store 127.0.0.1:3093 serve.nu
use http-nu/datastar *
use fold.nu
use view.nu
use design.nu

const DIR = path self .
const TPL = path self ./templates
let page_tpl = .mj compile ($TPL | path join niri.html)
let live_tpl = .mj compile ($TPL | path join niri_live.html)
let glance_tpl = .mj compile ($TPL | path join stacks_glance.html)
let doc_card_tpl = .mj compile ($TPL | path join doc_card.html)
let design_tpl = .mj compile ($TPL | path join design.html)

# The notify actor (actors/notify.nu), registered with the store when its
# script changes, with this machine's deno and n3's push sender filled in;
# http-nu runs it when started with --services
let notify = open --raw ($DIR | path join actors notify.nu) | str replace -a "DENO" (which deno | get 0?.path | default "deno") | str replace -a "SEND" ($DIR | path join tools push send.ts)
let registered = .cat -T xs.actor.n3notify.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $registered != $notify { $notify | .append xs.actor.n3notify.create | ignore }
# the stash actor (actors/stash.nu): ends a stash when its condition is met
let stash = open --raw ($DIR | path join actors stash.nu)
let stash_registered = .cat -T xs.actor.n3stash.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $stash_registered != $stash { $stash | .append xs.actor.n3stash.create | ignore }

def now [] { date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }
# a new id each start, as n2's boot id: a page on an old stream reopens it
let BOOT = random chars --length 8
def board []: nothing -> record { .cat | reduce --fold (fold empty) {|f, b| $b | fold step $f } }
# the board once the store's history is read (xs.threshold), then after each new frame
def live [each_board: closure] {
  .cat --follow | generate {|f, s = {b: {n: 0 cards: {} clips: {} stacks: {} names: {} brand: null tags: {} holds: {}} live: false}|
    if $f.topic == "xs.threshold" { return {out: $s.b next: ($s | update live true)} }
    let s = $s | update b {|x| $x.b | fold step $f }
    if $s.live { {out: $s.b next: $s} } else { {next: $s} }
  } | each $each_board
}
# the open stacks and tasks as columns, newest first; a closed stack's
# tasks go with it, and the closed stacks are listed for Open stack
# Tags (n3 #541): a thread's or document's own, plus stashed for a closed
# document and cleared for a cleared thread, which were there before tags
def own-tags [b: record, k: string]: nothing -> list {
  let own = $b.tags? | default {} | get -o $k | default []
  let was = if ($k | str starts-with "s") {
    if ($b.stacks | get -o ($k | str substring 1..) | get -o closed | default false) { ["stashed"] } else { [] }
  } else {
    if ($b.cards | get -o $k | get -o cleared | default false) { ["cleared"] } else { [] }
  }
  $own | append $was | uniq
}
# what ends a stash that has a condition, in words (n3 #531)
def hold-note [b: record, k: string]: nothing -> string {
  let h = $b.holds? | default {} | get -o $k
  if $h == null { return "" }
  if $h.note != "" { $h.note } else if $h.until != "" { $"until (($h.until | into int) * 1_000_000 | into datetime | date to-timezone local | format date '%a %-H:%M')" } else { $"until #($h.after) finishes" }
}
# a thread also carries its documents' tags: any document's, but stashed and
# cleared only once every document it's in has them, as a closed document
# took its threads with it
def thread-tags [b: record, t: record]: nothing -> list {
  let own = own-tags $b ($t.request.id | into string)
  let docs = $t.stacks | each {|s| own-tags $b $s }
  let any = $docs | flatten | where $it not-in [stashed cleared]
  let every = if ($docs | is-empty) { [] } else { [stashed cleared] | where {|x| $docs | all {|d| $x in $d } } }
  # and the documents themselves: a document's id is a tag its threads
  # hold, so focus is the filter with that id in it (n3 #633)
  $own | append $any | append $every | append $t.stacks | uniq
}
# The board is a filter of tags, from the address: ?f=nushell,-cleared,-stashed
# (a leading - is "not"); with none given, not cleared and not stashed
def filter-of [q: any]: nothing -> list {
  let q = $q | default "-cleared,-stashed" | into string
  $q | split row "," | each { str trim | str downcase } | where $it not-in ["" "-"] | each {|x| if ($x | str starts-with "-") { {tag: ($x | str substring 1..) not: true} } else { {tag: $x not: false} } }
}
def fits [tags: list, f: list]: nothing -> bool { $f | all {|x| ($x.tag in $tags) != $x.not } }
# the threads and documents the filter lets through, most recently changed
# first; a thread shows its own tags, a document its own
def cols [b: record, f: list]: nothing -> record {
  let ss = $b | view stacks {|c| {c: $c} | .mj render $doc_card_tpl } | each {|s| $s | insert tags (own-tags $b $"s($s.id)") | insert hold (hold-note $b $"s($s.id)") }
  let ts = $b | view threads --all | each {|t| $t | insert tags (own-tags $b ($t.request.id | into string)) | insert reach (thread-tags $b $t) | insert hold (hold-note $b ($t.request.id | into string)) }
  let cs = $ss | where {|s| fits ($s.tags | append $"s($s.id)") $f } | each {|s| {kind: stack ms: $s.ms s: $s} } | append ($ts | where {|t| fits $t.reach $f } | each {|t| {kind: task ms: $t.since_ms t: $t} })
  let cs = $cs | sort-by ms --reverse
  # the tabs (n3 #635): one per document shown, in the columns' order, with
  # how many of the threads shown are in it; drawn here with the columns,
  # so the page only marks the one you're in
  let ts_shown = $cs | where kind == task | get t
  let tabs = $cs | where kind == stack | get s | each {|s|
    let n = $ts_shown | where {|t| $"s($s.id)" in $t.stacks } | length
    let short = $s.name | parse -r '^(?<p>\S+ #\d+)\s' | get 0?.p | default $s.name
    $'<button type="button" class="stack-tab" data-id="s($s.id)" title="($s.name | view esc-html)(if $n > 0 { $': ($n) open thread(if $n == 1 { '' } else { 's' })' } else { '' })">($short | view esc-html)(if $n > 0 { $'<span class="n">($n)</span>' } else { '' })</button>'
  } | str join ""
  {
    cols: ({cols: $cs closed: ($ss | where closed | sort-by ms --reverse | select id name)} | .mj render $live_tpl)
    tabs: $'<span id="stack-tabs" class="stack-tabs" aria-label="open documents">($tabs)</span>'
  }
}
# Find thread's search (n3 #505, #518): every card's and clip's text in an
# in-memory FTS5 table in stor, rebuilt whenever the board has changed since
# (about 16 ms for n3's ~500 cards). A thread's row is its root's id; a
# clip's is its stack's, as s<id>.
def search-index [b: record] {
  let key = [($b.cards | values | select id text cleared) ($b.clips | values | select id hash) ($b.stacks | values | select id name clips)] | to json -r | hash md5
  let have = try { stor open | query db "SELECT v FROM search_key" | get 0?.v } catch { null }
  if $have == $key { return }
  stor open | query db "DROP TABLE IF EXISTS search" | ignore
  stor open | query db "DROP TABLE IF EXISTS search_key" | ignore
  stor open | query db "CREATE VIRTUAL TABLE search USING fts5(target UNINDEXED, body)" | ignore
  stor open | query db "CREATE TABLE search_key (v TEXT)" | ignore
  for c in ($b.cards | values) {
    let t = if $c.re == "" { $c.id } else { $c.re }
    stor open | query db "INSERT INTO search VALUES (?, ?)" -p [($t | into string) $c.text] | ignore
  }
  for st in ($b.stacks | values) {
    stor open | query db "INSERT INTO search VALUES (?, ?)" -p [$"s($st.id)" $st.name] | ignore
    for i in $st.clips {
      let c = $b.clips | get -o ($i | into string)
      if $c != null { stor open | query db "INSERT INTO search VALUES (?, ?)" -p [$"s($st.id)" (.cas $c.hash | into string)] | ignore }
    }
  }
  stor open | query db "INSERT INTO search_key VALUES (?)" -p [$key] | ignore
}
# a search: each word, at least two letters, matched as a word's start, all
# of them needed; the best-ranked passage per thread or stack, best first
def search [b: record, q: string]: nothing -> list {
  let words = $q | parse -r '(?<w>[\p{L}\p{N}]{2,})' | get w
  if ($words | is-empty) { return [] }
  search-index $b
  let fts = $words | each {|w| $'"($w)"*' } | str join " "
  stor open | query db "SELECT target, snippet(search, 1, '', '', '...', 12) AS snip, bm25(search) AS rank FROM search WHERE search MATCH ? ORDER BY rank LIMIT 300" -p [$fts]
  | uniq-by target | first 20
  | each {|r|
    if ($r.target | str starts-with "s") {
      let st = $b.stacks | get -o ($r.target | str substring 1..)
      {target: $r.target title: $"Document ($st.name? | default '')" snippet: ($r.snip | str replace -a "\n" " ") gone: ($st.closed? | default false)}
    } else {
      let c = $b.cards | get -o $r.target
      {target: $r.target title: $"#($r.target) ($c.text? | default '' | lines | get 0? | default '' | str substring 0..<80)" snippet: ($r.snip | str replace -a "\n" " ") gone: ($c.cleared? | default false)}
    }
  }
}
def glance [b: record]: nothing -> string { {counts: (view counts ($b | view threads)) home: "/"} | .mj render $glance_tpl }
# the filter, as one chip in the top bar (n3 #631): named for how it differs
# from the usual board (not cleared, not stashed), "Open" when it doesn't;
# clicking it opens the Actions menu's Filter mode, which changes it
def chips [f: list, b: record]: nothing -> string {
  let terms = $f | each {|x| if $x.not { $"-($x.tag)" } else { $x.tag } }
  let say = {|g| if $g =~ '^s\d+$' { $b.stacks | get -o ($g | str substring 1..) | get -o name | default $g } else { $g } }
  # what differs: each term beyond the usual, and each usual one left out
  let extra = $terms | where $it not-in [-cleared -stashed] | each {|x| if ($x | str starts-with "-") { $"not (do $say ($x | str substring 1..))" } else { do $say $x } }
  let dropped = [cleared stashed] | where {|g| $"-($g)" not-in $terms and $g not-in $terms }
  let label = if ($terms | is-empty) { "All" } else { $extra | append $dropped | if ($in | is-empty) { "Open" } else { str join ", " } }
  $'<span id="filter-chips" class="filter-chips" data-f="($terms | str join "," | view esc-html)"><button type="button" class="chip" id="filter-add" title="the filter: change it">($label | view esc-html)<span aria-hidden="true">▾</span></button></span>'
}
# /design (n3 #635): a component's stories, each a made-up board drawn by
# the code that draws the live one. A story's ids start far past any real
# card's, and what it would write goes to /design/sink, so trying a
# component never touches the board.
def design-page [b: record, slug: string]: nothing -> string {
  let entry = $design.CATALOG | where slug == $slug | first
  let sink = {|h| $h | str replace -a -r `(['"])/(answer|followup|clear|sleep|wake|clips|request|tag)\b` '${1}/design/sink/${2}' }
  let stories = if $slug == "filter" {
    $design.FILTERS | each {|x| {label: $"($x.label): `/?f=($x.q)`" html: $'<div class="bar">(chips (filter-of $x.q) $b)</div>'} }
  } else {
    design stories $slug | enumerate | each {|e|
      if ($e.item.html? != null) { {label: $e.item.label html: $e.item.html} } else {
        let d = design board (900000 + ($e.index + 1) * 1000) (do $e.item.frames (900000 + ($e.index + 1) * 1000))
        let v = cols $d []
        {label: $e.item.label html: (if ($e.item.part? | default "") == "tabs" { $'<div class="bar">($v.tabs)</div>' } else { do $sink $v.cols })}
      }
    }
  }
  {
    title: $"n3 design: ($entry.title)" description: $entry.desc current: "/design/" rev: "1" pages: [] nav_rev: "" brand: "n3"
    brand_css: ($b.brand.css? | default "") brand_pick: ($b.brand | if $in == null { null } else { select hue chroma } | to json -r) own_stream: true datastar: $DATASTAR_JS_PATH icons: (view icons) sid: "" page_script: ""
    glance: (glance $b) brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a> <a href=\"/design/\">design</a>" disk: "" rename_area: "" rename_box: ""
    # the board's own request box, its sends going nowhere
    request_area: (view busy-area input) request_box: (view send-box input "/design/sink/request" "New request")
    catalog: ($design.CATALOG) slug: $slug entry: $entry stories: $stories
    slugs: ($design.CATALOG | get slug | to json -r) slug_js: ($slug | to json -r)
  } | .mj render $design_tpl
}
def page [b: record, fq: any = null]: nothing -> string {
  let f = filter-of $fq
  {
    title: "n3" description: "" current: "/" rev: "1" pages: [] nav_rev: "" brand: "n3"
    brand_css: ($b.brand.css? | default "") brand_pick: ($b.brand | if $in == null { null } else { select hue chroma } | to json -r) own_stream: false datastar: $DATASTAR_JS_PATH icons: (view icons) sid: "" page_script: "/static/push.js"
    glance: (glance $b) request_area: (view busy-area input) request_box: (view send-box input "/request?page=%2F" "New request")
    brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a>" disk: "" rename_area: "" rename_box: ""
    live: (cols $b $f | get cols) tabs_html: (cols $b $f | get tabs) sse: $"/prototypes/niri/sse?f=(filter-of $fq | each {|x| if $x.not { $'-($x.tag)' } else { $x.tag } } | str join ',' | url encode)" filter_html: (chips $f $b)
  } | .mj render $page_tpl
}
# the brand's style element, as every page's stream patches it in (n2's
# brand-style): empty for stellar's own colours
def brand-style [b: record]: nothing -> string { $"<style id=\"brand-css\">($b.brand.css? | default '')</style>" }
# what the brand control may save, as n2 checks it: only neutral colours
const BRAND_CSS = '^:root \{ (--neutral-\d{1,2}(-on|-dim)?: #[0-9a-f]{6}; )+\} :root\.dark \{ (--neutral-\d{1,2}(-on|-dim)?: #[0-9a-f]{6}; )+\}$'
def signals [req: record]: string -> record { let r = $in; if ($r | is-empty) { {} } else { $r | from datastar-signals $req | default {} } }
def ok [] { null | metadata set { merge {'http.response': {status: 204}} } }
# the pictures and files sent with a box: <sig>_images, their URLs, space apart
def images [s: record, sig: string]: nothing -> list { $s | get -o $"($sig)_images" | default "" | split row " " | where {|u| $u | str starts-with "/uploads/" } }

{|req|
  let body = $in
  let raw = try { $body | default "" | if ($in | describe) == binary { decode utf-8 } else { into string } } catch { "" }
  let id = $req.path | parse -r '^/[a-z]+/(?<id>\d+)$' | get 0?.id
  match [$req.method ($req.path | str replace -r '/\d+$' '/:id')] {
    ["GET" "/"] | ["GET" "/prototypes/niri/"] => { page (board) ($req.query | get -o f) }
    ["GET" "/design"] | ["GET" "/design/"] => { null | metadata set { merge {'http.response': {status: 302 headers: {location: $"/design/($design.CATALOG | first | get slug)"}}} } }
    ["GET" $d] if ($req.path | str starts-with "/design/") => {
      let slug = $req.path | str replace "/design/" "" | str trim -c "/"
      if $slug not-in ($design.CATALOG | get slug) { return ("No such component" | metadata set { merge {'http.response': {status: 404}} }) }
      design-page (board) $slug
    }
    ["POST" $d] if ($req.path | str starts-with "/design/sink/") => { ok }
    # the columns and the counts on each change, and the heartbeat's echo
    # (base.html: the page POSTs /heartbeat and reads it back here), first
    # a beat of its own the moment the stream opens
    ["GET" "/prototypes/niri/sse"] => {
      let f = filter-of ($req.query | get -o f)
      null | interleave { live {|b| let v = cols $b $f; [($v.tabs | to datastar-patch-elements) ($v.cols | to datastar-patch-elements) (glance $b | to datastar-patch-elements) (brand-style $b | to datastar-patch-elements)] } | flatten } { .bus sub "n3.beat" | each {|e| {n2beat: ($e.value.n? | default "")} | to datastar-patch-signals } }
      | prepend ({n2beat: $"open:($BOOT)"} | to datastar-patch-signals) | to sse
    }
    ["POST" "/heartbeat"] => { {n: ($raw | from json | get -o n | default "" | into string)} | .bus pub "n3.beat"; null | metadata set { merge {'http.response': {status: 204 headers: {'x-n2-boot': $BOOT}}} } }
    ["GET" "/ping"] => { null | metadata set { merge {'http.response': {status: 204 headers: {'cache-control': 'no-store' 'x-n2-boot': $BOOT}}} } }
    ["GET" $f] if ($f | str starts-with "/static/") => { .static ($DIR | path join www) ($req.path | str replace "/static/" "/") }
    ["POST" "/request"] => {
      let s = $raw | signals $req
      # a fork (the card's fork button sets input_from) keeps only the card
      # it came from; the quote the button puts in the box is left out, as
      # the page shows the thread it came from instead
      let from = $s.input_from? | default "" | into string | parse -r '^(?<n>\d+)$' | get 0?.n | if $in == null { null } else { into int }
      let text = $s.input? | default "" | str trim | if $from != null { str replace -r '^"[^"]*"\s*' '' } else { $in }
      if $text != "" { .append n3.request --meta ({text: $text page: ($req.query.page? | default "") images: (images $s input) at: (now)} | if $from != null { insert from $from } else { $in }) | ignore }
      {input: "" input_images: "" input_busy: false input_from: ""} | to datastar-patch-signals | to sse
    }
    ["POST" "/followup/:id"] => {
      let s = $raw | signals $req
      let text = $s | get -o $"fu($id)" | default "" | str trim
      if $text != "" { .append n3.request --meta {text: $text re: ($id | into int) images: (images $s $"fu($id)") at: (now)} | ignore }
      # the box empties once its text is taken, as the request box does: left
      # in it, the text came back with the box after the answer, the pencil
      # counted it unsent, and it could be sent twice (n3 #394)
      {$"fu($id)": "" $"fu($id)_images": ""} | to datastar-patch-signals | to sse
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
    # Sleep is a stash until a time, and Wake takes the stash off (n3 #531)
    ["POST" "/sleep/:id"] => { .append n3.tag --meta {target: $id tag: stashed on: true until: ($req.query.until? | default "") note: ($req.query.note? | default "") at: (now)} | ignore; ok }
    ["POST" "/wake/:id"] => { .append n3.tag --meta {target: $id tag: stashed on: false at: (now)} | ignore; ok }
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
      # card: the id this card gets, so a push can open it (n3 #661)
      .append n3.respond --meta ($b | select -o text status steps choices | merge {task: ($id | into int) card: ($before + 1) at: (now)}) | ignore
      {id: ($before + 1)} | to json
    }
    # a task joined to a stack, {stack}, or taken out of one, {stack, out:
    # true}; a task can be in several
    ["POST" "/tasks/:id"] => {
      let s = try { $raw | from json } catch { {} }
      if ((board).cards | get -o $id) == null or ("stack" not-in ($s | columns)) { return ("A task and {stack}" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.task --meta {task: ($id | into int) stack: ($s.stack | default "" | into string) out: ($s.out? | default false)} | ignore
      {id: $id stack: $s.stack} | to json
    }
    ["POST" "/cards/:id"] => { .append n3.card --meta ($raw | from json | merge {id: ($id | into int)}) | ignore; {ok: true id: $id} | to json }
    ["GET" "/cards.json"] => { (board).cards | values | sort-by id | to json }
    # clips and stacks, as n2's: POST /clips {type?, text, stack?} makes a
    # clip and answers its id; POST /clips/<id> {clip_text} saves its text
    # over (the stack's edit) and answers it drawn; POST /stacks {name,
    # clips} makes a stack (or adds to the one with that name); POST
    # /stacks/<id> {name?, clips?, closed?} changes one
    ["POST" "/clips"] => {
      let b = $raw | from json
      let text = $b.text? | default ""
      if ($text | str trim | is-empty) { return ("A clip needs text" | metadata set { merge {'http.response': {status: 400}} }) }
      let before = (board).n
      $text | .append n3.clip --meta {type: ($b.type? | default "Markdown") stack: ($b.stack? | default null) source: ($b.source? | default null) at: (now)} | ignore
      {id: ($before + 1 | into string)} | to json
    }
    # An edit of a clip starts a thread of its own in each of the clip's
    # stacks, holding what changed, so it reaches the engine whatever
    # became of the thread the clip came from (n3 #255). The engine's own
    # updates pass quiet.
    ["POST" "/clips/:id"] => {
      let b = $raw | from json
      let text = $b | get -o clip_text | default ""
      let clip = (board).clips | get -o $id
      if ($text | str trim | is-empty) or $clip == null { return ("No such clip, or no text" | metadata set { merge {'http.response': {status: 400}} }) }
      let old = .cas $clip.hash
      let src = $b | get -o source
      $text | .append n3.clip.update --meta ({id: ($id | into int) at: (now)} | if $src != null { insert source $src } else { $in }) | ignore
      if not ($b.quiet? | default false) and $old != $text {
        let ss = (board).stacks | values | where {|s| ($id | into int) in $s.clips }
        let a = mktemp -t n3clip.XXXXXX; let z = mktemp -t n3clip.XXXXXX
        $old | save -f $a; $text | save -f $z
        let d = ^diff -U2 $a $z | complete | get stdout | lines | skip 2 | where {|l| not ($l | str starts-with '\') } | str join "\n"
        rm -f $a $z
        let where = $ss | each {|s| $"\"($s.name)\"" } | str join ", " | if $in == "" { "" } else { $" in ($in)" }
        let tid = (board).n + 1
        .append n3.request --meta {text: $"Edited clip #($id)($where)." diff: $d page: (if ($ss | is-empty) { "" } else { $"/stacks/($ss.0.id)/" }) images: [] at: (now)} | ignore
        for s in $ss { .append n3.task --meta {task: $tid stack: ($s.id | into string) out: false} | ignore }
      }
      $text | view clip-html ($clip.type? | default '')
    }
    ["POST" "/stacks"] => {
      let b = $raw | from json
      let name = $b.name? | default "" | str trim
      if $name == "" { return ("A stack needs a name" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.stack --meta {name: $name clips: ($b.clips? | default [] | each { into int }) task: ($b.task? | default null) at: (now)} | ignore
      let s = (board).stacks | values | where {|s| ($s.name | str downcase) == ($name | str downcase) } | get 0
      {id: ($s.id | into string)} | to json
    }
    ["POST" "/stacks/:id"] => {
      let b = $raw | from json
      if ((board).stacks | get -o $id) == null { return ("No such stack" | metadata set { merge {'http.response': {status: 404}} }) }
      .append n3.stack.update --meta ($b | select -o name clips closed | merge {id: ($id | into int) at: (now)}) | ignore
      {id: $id} | to json
    }
    # the brand control's save (n2's POST /brand): kept as a frame
    ["POST" "/brand"] => {
      let b = try { $raw | from json } catch { null }
      if not ($b | describe | str starts-with "record") { return ("Not a JSON object" | metadata set { merge {'http.response': {status: 400}} }) }
      if ($b.reset? | default false) { .append n3.brand --meta {reset: true} | ignore; return (ok) }
      if (($b.hue? | describe) not-in [int float]) or (($b.chroma? | describe) not-in [int float]) or $b.hue < 0 or $b.hue > 360 or $b.chroma < 0 or $b.chroma > 0.06 or not (($b.css? | default "") =~ $BRAND_CSS) {
        return ("Not a brand: hue 0..360, chroma 0..0.06, and the control's own CSS" | metadata set { merge {'http.response': {status: 400}} })
      }
      .append n3.brand --meta ($b | select hue chroma css) | ignore
      ok
    }
    # Web Push: the service worker at the top, so it covers the whole page;
    # n3's public key for subscribing; and each browser's subscription,
    # kept as a frame for the notify actor
    ["GET" "/sw.js"] => { open --raw ($DIR | path join www sw.js) | metadata set { merge {'http.response': {headers: {content-type: "text/javascript" cache-control: "no-cache"}}} } }
    ["GET" "/push/key"] => { open ($DIR | path join vapid.json) | get publicKey }
    ["POST" "/push/subscribe"] => {
      let s = try { $raw | from json } catch { {} }
      if ($s.endpoint? | default "" | str starts-with "https://") and ($s.keys?.p256dh? != null) and ($s.keys?.auth? != null) { .append n3.push.subscribe --meta {endpoint: $s.endpoint keys: ($s.keys | select p256dh auth)} | ignore }
      ok
    }
    ["POST" "/push/unsubscribe"] => {
      let s = try { $raw | from json } catch { {} }
      if ($s.endpoint? | default "") != "" { .append n3.push.unsubscribe --meta {endpoint: $s.endpoint} | ignore }
      ok
    }
    # what keeps a thread off the page (n3 #531): cleared, or every stack it's
    # in closed; a link to it brings it back by undoing that
    ["GET" "/reach/:id"] => {
      let b = board
      let c = $b.cards | get -o $id
      if $c == null { return ({} | to json -r) }
      let root = if $c.re == "" { $c } else { $b.cards | get -o $c.re }
      let shut = $b.stacks | values | where closed | each {|s| $"s($s.id)" }
      {thread: ($root.id | into string) card: ($c.id | into string) cleared: $root.cleared closed: (view stacks-of $b $root | where {|s| $s in $shut })} | to json -r
    }
    # tags (n3 #541): put one on or take it off a thread or document,
    # POST /tag {target: "411" or "s334", tag, on}; and every tag in use
    ["POST" "/tag"] => {
      let m = $raw | from json
      if ($m.target? | default "" | into string) == "" or ($m.tag? | default "" | str trim) == "" { return ("A tag needs a target and a tag" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.tag --meta ({target: ($m.target | into string) tag: ($m.tag | str trim | str downcase) on: ($m.on? | default true) at: (now)} | merge ([until after note] | where {|k| ($m | get -o $k) != null } | reduce --fold {} {|k, acc| $acc | insert $k ($m | get $k) })) | ignore
      ok
    }
    ["GET" "/tags.json"] => { let b = board; $b.tags? | default {} | values | flatten | append [stashed cleared] | uniq | sort | to json -r }
    ["GET" "/search"] => { search (board) ($req.query.q? | default "") | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} } }
    ["GET" "/stacks.json"] => { (board).stacks | values | sort-by id | to json }
    ["GET" "/clips.json"] => {
      let only = $req.query.only? | default "" | split row "," | where $it != ""
      (board).clips | values | where {|c| ($only | is-empty) or (($c.id | into string) in $only) } | each {|c| $c | insert text (.cas $c.hash | into string) } | to json
    }
    # what n2's pages ask of every server, which n3 has no part of
    _ => { ok }
  }
}

# n3 on an iPhone: its own routes and templates, sized for a phone. serve.nu
# hands this module every request whose user agent is an iPhone's. A request
# it has no route for returns null and goes on to the board's own routes. The
# page shows one thread or document (n3 #2475, #4162), or the home when its
# address names neither (n3 #3886).
use http-nu/datastar *
use ../fold.nu
use ../view.nu
use ../columns.nu

const TPL = path self templates
const THREAD = path self ../templates/thread.html
const HOME = path self ../templates/phone_home.html
const LIST = path self ../templates/phone_list.html
const RESULTS = path self ../templates/phone_results.html
const RECENT = 15

# Safari and pai-sho's web view name the iPhone in the user agent. Pai-sho's
# share extension names only itself, so it still gets the board, and its
# manifest.
export def is-iphone [req: record]: nothing -> bool {
  $req.headers | get -o user-agent | default "" | str contains "iPhone"
}

def thread-of [b: record, path: string]: nothing -> any {
  let p = $path | parse -r '^/(?<n>\d+)(?:/(?<m>\d+))?$' | get 0?
  if $p == null { return null }
  if ($b.stacks | get -o $p.n) != null { return $"s($p.n)" }
  let c = $b.cards | get -o ($p.m? | default "" | if $in == "" { $p.n } else { $in })
  if $c == null { null } else if $c.re == "" { $c.id | into string } else { $c.re | into string }
}

# A card's or a clip's first words: its first line that isn't a heading,
# with its tags and pictures taken out, and its links and bold reduced to
# their words.
def gist [text: string]: nothing -> string {
  let ls = $text | str replace -ra '<[^>]+>' ' ' | str replace -ra '!\[[^\]]*\]\([^)]*(\)|$)' '' | lines | each { str trim } | where {|l| $l | is-not-empty }
  let first = $ls | where {|l| not ($l starts-with "#") } | get 0? | default ($ls | get 0? | default "") | str replace -a '**' '' | str replace -r '^#+\s*' '' | str replace -ra '\[([^\]]*)\]\([^)]*(\)|$)' '$1' | str replace -ra '\s+' ' ' | str trim
  if ($first | str length) > 140 { $"($first | str substring 0..<139)..." } else { $first }
}

def item-text [c: record]: nothing -> string { if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string } }

# A row of the home or of a search (n3 #3886, #5964), from a thread's or a
# document's entry (columns thread-entry, doc-entry): its name, the newest
# card's or clip's first words, where it stands and when that changed, and a
# thread's Penstar cover. gone marks a search's cleared thread.
def row [s: record, --gone]: nothing -> record {
  let doc = $s.kind == document
  let state = if $doc { "document" } else if $gone { "cleared" } else { match $s.lane { "needs" => "asks you" "moving" => "working" "snoozed" => "snoozed" _ => "done" } }
  let badge = if $doc { "closed" } else { match $s.lane { "needs" => "needs" "moving" => "flight" _ => "closed" } }
  {id: $s.id kind: $s.kind title: $s.name state: $state badge: $badge lane: ($s.lane | default document) text: (gist (item-text $s.last)) ms: $s.ms ago: (view ago-text $s.ms) cover: $s.cover}
}

# Pinned threads and documents come first (n3 #5964). Then every thread that
# asks you, then one box naming each thread being worked on, a line each, so
# a wall of working rows doesn't bury the asks (n3 #6018). Then the newest
# other threads and every open document. Each part is the newest change
# first, and each row shows the time of the change it shows.
export def list [b: record]: nothing -> string {
  let pins = $b.tags? | default {} | items {|k, v| if "pinned" in $v { $k } } | compact
  let pinned = columns by-change $b | where key in $pins | each {|s| row $s }
  let open = columns by-change $b --skip $pins
  let lane = {|l| $open | where kind == thread and lane == $l | each {|s| row $s } }
  let rest = $open | where kind == document or lane not-in [needs moving]
  let newest = $rest | where kind == thread | first $RECENT | get key
  let rest = $rest | where {|s| $s.kind == document or $s.key in $newest } | each {|s| row $s }
  {pinned: $pinned asks: (do $lane needs) working: (do $lane moving) rest: $rest} | .mj $LIST
}

# Each thread or document with every word typed, best first: a document's
# row shows the words found, as a thread's does.
export def results [b: record, q: string, search: closure]: nothing -> string {
  let tasks = $b | fold tasks | reduce --fold {} {|t, acc| $acc | insert ($t.request.id | into string) $t }
  let hits = if ($q | str trim | is-empty) { [] } else {
    do $search $q | uniq-by target | each {|r|
      let e = if ($r.target | str starts-with "s") {
        let s = $b.stacks | get -o ($r.target | str substring 1..)
        if $s == null or ($s.clips | is-empty) { null } else { columns doc-entry $b $s }
      } else {
        let t = $tasks | get -o $r.target
        if $t == null { null } else { columns thread-entry $b $t }
      }
      if $e == null { null } else { row $e --gone=($r.gone? | default false) | update text (gist $r.snippet) }
    } | compact
  }
  {q: ($q | str trim) hits: $hits} | .mj $RESULTS
}

export def home [b: record, search: closure, q: string = ""]: nothing -> string {
  {results: (results $b $q $search) list: (list $b)} | .mj $HOME
}

# Closed, the box keeps its words for next time (n3 #4078). --open draws it
# open, for /design.
def box [id: string, name: string, sig: string, url: string, attrs: list<string>, --open]: nothing -> string {
  let a = [(if $open { "open" } else { "" }) (view busy-area $sig)] | append $attrs | where $it != "" | str join " "
  $"<dialog id=\"($id)\" class=\"phone-compose\" aria-label=\"($name)\" ($a)><header><button type=\"button\" data-close>Close</button><b>($name)</b></header>(view send-box $sig $url $name --area)</dialog>"
}

export def compose [--open]: nothing -> string {
  let go = "$input_made && (el.close(), location.href = '/' + $input_made)"
  box compose "New request" input /request ["data-signals:input_made__ifmissing=\"''\"" $"data-effect=\"($go)\""] --open=$open
}

export def follow [id: string, --open]: nothing -> string {
  box $"follow-($id)" "Follow up" $"fu($id)" $"/followup/($id)" ["data-sent-closes"] --open=$open
}

# A thread's sheet of actions (n3 #4167). --open draws it open, for /design.
export def acts [t: record, --open]: nothing -> string {
  let id = $t.request.id
  let b = {|label, attrs| $"<button type=\"button\" ($attrs)>($label)</button>" }
  let follow = if $t.lane in [finished snoozed moving] { do $b "Follow up" $'data-opens="follow-($id)"' }
  let sleep = if $t.lane in [moving cleared] { null } else if $t.asleep { do $b "Wake" $'data-post="/tag?target=($id)&tag=stashed&on=false"' } else {
    [[k label]; [morning "until morning"] [monday "until Monday"] [hours "for 2 hours"]] | each {|s| do $b $"Sleep ($s.label)" $'data-post="/tag?target=($id)&tag=stashed&" data-sleep="($s.k)" data-home' }
  }
  let clear = if $t.lane == cleared { do $b "Bring back" $'data-post="/clear/($id)?undo=1"' } else if $t.lane != moving { do $b "Clear" $'data-post="/clear/($id)" data-home' }
  let rows = [$follow $sleep $clear] | flatten | compact | str join ""
  $'<div class="lone-acts"><button type="button" data-opens="acts-($id)">Actions</button></div><dialog id="acts-($id)" class="phone-sheet" aria-label="Actions" data-preserve-attr="open"(if $open { " open" } else { "" })>($rows)<button type="button" data-close>Cancel</button></dialog>'
}

# An open ask on the iPhone has a box for a note, sent alone or with the
# choice tapped (n2 #5987). The board's asks have none: its Actions menu
# sends the note (n3 #2825).
def ask-box []: record -> record {
  let c = $in
  if ($c.choices? | default [] | is-empty) or ($c.answer? | default "") != "" { return $c }
  $c | merge {area: (view busy-area $"ans($c.id)") reply_box: (view send-box $"ans($c.id)" $"/answer/($c.id)" "Add a note, or say something else")}
}

# A phone has no editor to annotate a card or edit a clip in, so its cards
# carry no edit.
export def draw [b: record, id: any, --sheet]: nothing -> string {
  if ($id | default "" | into string | str starts-with "s") {
    let s = $b | view stacks --only [($id | str substring 1..)] {|c| $c | reject -o edit | ask-box } | get 0?
    return ({title: $s.name label: $"document #($id)" cards: $s.clips attrs: $'data-doc="($id)"'} | .mj $THREAD)
  }
  let t = if $id == null { null } else { $b | view threads --all --only [($id | into string)] | get 0? }
  if $t == null { return '<main class="thread lone-thread" id="thread"><p class="sv-help">No open threads.</p></main>' }
  let t = $t | update request { reject -o edit } | update responses { each { reject -o edit | ask-box } } | update before { each { reject -o edit | ask-box } }
  let title = $b.titles? | default {} | get -o ($id | into string) | default (columns first-line $t.request.text)
  {title: $title label: $"#($id)" cards: ($t.before | append $t.request | append $t.responses) foot: (acts $t --open=$sheet)
   attrs: $'data-thread="($t.request.id)" data-lane="($t.lane)" ($t.area)'} | .mj $THREAD
}

export def route [req: record, rows: closure, rev: string, search: closure]: nothing -> any {
  match [$req.method ($req.path | str replace -r '^/\d+(/\d+)?$' '/')] {
    ["GET" "/"] => {
      let b = fold board
      let id = thread-of $b $req.path
      let brand = do $rows | where kind == brand | get 0?.html | default ""
      let body = if $id == null { home $b $search } else { draw $b $id }
      {thread: $body sse: $"/iphone/sse?at=($id | default '')" datastar: $DATASTAR_JS_PATH rev: $rev brand_css: $brand home: ($id == null)
       compose: (compose) follow: (if $id != null and not ($id | str starts-with "s") { follow $id } else { "" })} | .mj ($TPL | path join index.html)
    }
    _ => null
  }
}

# serve.nu routes the page's streams in its own match, as it does the
# Penstar's: a `let` drops a stream's content type, and an event stream served
# as HTML never starts (n3 #3886).

export def live [at: string, boot: string]: nothing -> any {
  null | interleave {
    if $at == "" {
      .cat --follow --new | where topic == "n3.cols" | each { [(list (fold board) | to datastar-patch-elements)] } | view settled
    } else {
      .cat --follow --new | where topic == "n3.cols" | where {|f| ($f.meta.all? | default false) or ($at in ($f.meta.ids? | default [])) }
      | each { [(draw (fold board) $at | to datastar-patch-elements)] }
      | prepend [[(draw (fold board) $at | to datastar-patch-elements)]]
      | view settled
    }
  } { .bus sub "n3.beat" | each {|e| {beat: ($e.value.n? | default "")} | to datastar-patch-signals } }
  | prepend ({beat: $"open:($boot)"} | to datastar-patch-signals)
  | to sse
}

export def found [req: record, search: closure]: nothing -> any {
  let q = try { $req.query.datastar? | default "{}" | from json | get -o q | default "" } catch { "" }
  [(results (fold board) $q $search | to datastar-patch-elements)] | to sse
}

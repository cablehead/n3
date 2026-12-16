# n3 on an iPhone: its own routes and templates, sized for a phone. serve.nu
# hands this module every request whose user agent is an iPhone's. A request
# it has no route for returns null and goes on to the board's own routes. The
# page shows one thread or document (n3 #2475, #4162), or the home when its
# address names neither (n3 #3886).
use http-nu/datastar *
use ../fold.nu
use ../view.nu
use ../columns.nu
use ../acts.nu
use ../terminal.nu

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

# New request sends where you were, a thread or a document, as the board's
# does (n3 #5757).
export def compose [--open, --at: string = ""]: nothing -> string {
  let go = "$input_made && (el.close(), location.href = '/' + $input_made)"
  let url = if $at in ["" "/"] { "/request" } else { $"/request?focus=($at | url encode)" }
  box compose "New request" input $url ["data-signals:input_made__ifmissing=\"''\"" $"data-effect=\"($go)\""] --open=$open
}

# Follow up on a thread, or in a document, where it starts a thread (n3
# #5757). k is the thread's id, or s<id> for a document.
export def follow [k: string, --open]: nothing -> string {
  box $"follow-($k)" "Follow up" $"fu($k)" $"/followup/($k)" ["data-sent-closes"] --open=$open
}

# Actions at the foot of a thread or a document, opening the sheet of every
# action on it (acts.nu, www/acts.js). --sheet draws the sheet open, with
# its rows, for /design: the stack's, or with --item the card's or clip's,
# and with --pick the rows that action picks from, or its box for words.
export def acts-foot [b: record, k: string, --sheet, --item: string = "", --pick: string = ""]: nothing -> string {
  let attr = {|x| $x | to json -r | str replace -a "&" "&amp;" | str replace -a '"' "&quot;" }
  let open = if not $sheet { "" } else {
    let rows = acts list $b $k $item | where of == (if $item == "" { "stack" } else { "item" })
    let el = if $pick == "" { $'<n3-acts target="($k)" item="($item)" rows="(do $attr $rows)"></n3-acts>' } else {
      let row = $rows | where name == $pick | first
      let more = if $row.pick == words { 'words=""' } else { $'picks="(do $attr (acts picks $b $pick $k $item))"' }
      $'<n3-acts target="($k)" item="($item)" rows="(do $attr [$row])" ($more)></n3-acts>'
    }
    $'<dialog class="phone-sheet" aria-label="Actions" open>($el)</dialog>'
  }
  $'<div class="lone-acts"><button type="button" data-acts="($k)">Actions</button></div>($open)'
}

# An open ask on the iPhone has a box for a note, sent alone or with the
# choice tapped (n2 #5987). The board's asks have none: its Actions menu
# sends the note (n3 #2825).
def ask-box []: record -> record {
  let c = $in
  if ($c.choices? | default [] | is-empty) or ($c.answer? | default "") != "" { return $c }
  $c | merge {area: (view busy-area $"ans($c.id)") reply_box: (view send-box $"ans($c.id)" $"/answer/($c.id)" "Add a note, or say something else")}
}

# Each card and clip has actions of its own (acts), as a card picked on the
# board does.
export def draw [b: record, id: any, --sheet, --item: string = "", --pick: string = ""]: nothing -> string {
  let mark = {|c| $c | insert acts true | ask-box }
  if ($id | default "" | into string | str starts-with "s") {
    let s = $b | view stacks --only [($id | str substring 1..)] {|c| do $mark $c } | get 0?
    return ({title: $s.name label: $"document #($id | str substring 1..)" cards: $s.clips foot: (acts-foot $b $id --sheet=$sheet --item $item --pick $pick) attrs: $'data-doc="($id)" data-target="($id)"'} | .mj $THREAD)
  }
  let t = if $id == null { null } else { $b | view threads --all --only [($id | into string)] | get 0? }
  if $t == null { return '<main class="thread lone-thread" id="thread"><p class="sv-help">No open threads.</p></main>' }
  # The cards before a fork are another stack's, drawn as they were.
  let t = $t | update request { do $mark $in } | update responses { each { do $mark $in } } | update before { each { reject -o edit | ask-box } } | update shown { each { do $mark $in } } | update fold { if $in == null { null } else { update clips { each { do $mark $in } } } }
  let title = $b.titles? | default {} | get -o ($id | into string) | default (columns first-line $t.request.text)
  # A folded thread shows its fold, then its latest turn (n3 #6731).
  let cards = if $t.fold == null { $t.before | append $t.request | append $t.responses } else { $t.shown }
  {title: $title label: $"#($id)" cards: $cards folded: $t.fold foot: (acts-foot $b ($id | into string) --sheet=$sheet --item $item --pick $pick)
   attrs: $'data-thread="($t.request.id)" data-target="($t.request.id)" data-lane="($t.lane)"'} | .mj $THREAD
}

# Where the board has a terminal, the header's Engine opens /engine: the
# engine's terminal alone, as the board's last column shows it (n3 #6918).
# Its stream sends the terminal's ticks while the page reports it shows it,
# as the board's page does (POST /term/shows/<v>).
export def route [req: record, rows: closure, rev: string, search: closure]: nothing -> any {
  let term = terminal on
  let page = {|body, sse, more| {thread: $body sse: $sse datastar: $DATASTAR_ROCKET_JS_PATH rev: $rev brand_css: (do $rows | where kind == brand | get 0?.html | default "") engine: $term compose: (compose --at $req.path) follow: ""} | merge $more | .mj ($TPL | path join index.html) }
  match [$req.method ($req.path | str replace -r '^/\d+(/\d+)?$' '/')] {
    ["GET" "/"] => {
      let b = fold board
      let id = thread-of $b $req.path
      let body = if $id == null { home $b $search } else { draw $b $id }
      do $page $body $"/iphone/sse?at=($id | default '')" {home: ($id == null) follow: (if $id != null { follow ($id | into string) } else { "" })}
    }
    ["GET" "/engine"] if $term => {
      let v = random int 100000000..999999999
      # nu_plugin_ghostty's element draws it, with the plugin's stylesheet
      # first, as the board's page has it (serve.nu TERM_CSS).
      do $page (terminal column) $"/iphone/sse?at=engine&v=($v)" {view: $v term_css: $'<link rel="stylesheet" href="/ghostty/ghostty-term.css?v=($rev)">'}
    }
    _ => null
  }
}

# serve.nu routes the page's streams in its own match, as it does the
# Penstar's: a `let` drops a stream's content type, and an event stream served
# as HTML never starts (n3 #3886).

export def live [at: string, boot: string, vid: string = ""]: nothing -> any {
  null | interleave {
    if $at == "engine" {
      terminal ticks $vid | each { to datastar-patch-signals }
    } else if $at == "" {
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

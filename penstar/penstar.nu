# n3 on the Penstar eNote 2: its own routes and templates, light enough for
# its e-ink screen and its Chrome 116. serve.nu hands this module every
# request whose user agent is the Penstar's; a request it has no route for
# returns null, and goes on to the board's own routes (/static, /upload, ...).
#
# The page lists the threads, then the stacks that hold clips, the one
# changed last first, a page at a time (n3 #2979, #2996, #2999). /<id>
# opens a thread or a stack, as the board's own address does (n3 #3191),
# in pages to turn and write on in ink; Send posts the marked
# pages as pictures through the board's own /upload, then /followup for a
# thread or /request for a stack. /new, opened with New on the list, is a
# blank page to write a new request on, which Send files as a request sent
# from no stack (n3 #3325). Each page holds a stream open (live, below),
# which says when the board changes what the page shows, and the page draws
# itself again (n3 #3345).
#
# /count is a test of a stream the Penstar holds open (n3 #3077): a number
# that fills the page, which the board counts up once a second over
# /count/sse, from 01 each time the stream opens. The stream is on the
# board's own routes (serve.nu), as serve.nu reads what this module answers
# whole before handing it on. Each event's id is the
# seconds since it opened, so a stream that drops and opens again names how
# long the last one lasted (its Last-Event-ID, in local/access.log).
use ../fold.nu
use ../view.nu

const TPL = path self templates
const THREADS = 12

# The Penstar names itself N10Pro, in its browser and in Pai Sho's web view.
# A Supernote (Ratta's e-ink tablets; a Manta names itself "Supernote Nomad",
# Android 11, Chrome 109) gets the same pages.
export def is-penstar [req: record]: nothing -> bool {
  let ua = $req.headers | get -o user-agent | default ""
  ($ua | str contains "N10Pro") or ($ua | str contains "Supernote")
}

def hhmm [at: string]: nothing -> string {
  if $at == "" { "" } else { $at | into datetime | date to-timezone local | format date "%H:%M" }
}

# The threads not cleared or stashed, the one with the newest card first,
# each with its name and where it stands: its last card an ask waiting on
# the person, still in flight, or answered.
def threads [b: record]: nothing -> list {
  $b.cards | values | group-by {|c| if $c.re == "" { $c.id | into string } else { $c.re } } | items {|k, cs|
    let first = $b.cards | get -o $k
    let tags = $b.tags? | default {} | get -o $k | default []
    if $first == null or $first.cleared or "cleared" in $tags or "stashed" in $tags { return null }
    let last = $cs | sort-by id | last
    let stands = if $last.kind == response and ($last.choices | is-not-empty) and $last.answer == "" { "asks you" } else if $last.status == "in-flight" { "working" } else if $last.kind == request { "sent" } else { "answered" }
    let name = $b.titles? | default {} | get -o $k | default ($first.text | lines | get 0? | default "" | str substring 0..<80)
    {id: $k name: $name at: $last.at stands: $stands when: (hhmm $last.at)}
  } | compact | sort-by at --reverse | first $THREADS
}

# A thread's cards as the reader's sections: who sent each and when, its
# text, the pictures sent with it, its steps and its choices.
def thread-cards [b: record, id: string]: nothing -> list {
  $b.cards | values | where {|c| ($c.id | into string) == $id or $c.re == $id } | sort-by id | each {|c|
    let who = if $c.kind == request { "You" } else { "Engine" }
    let steps = $c.steps | each {|s| $"<li>(if $s.done { '&#10003;' } else { '&#9744;' }) ($s.label | view esc-html)</li>" } | str join ""
    let pics = $c.images | each {|u| $"<img class=\"sent\" src=\"($u)\" alt=\"sent with it\">" } | str join ""
    let choices = if ($c.choices | is-empty) { "" } else { $"<p class=\"choices\">Choices: ($c.choices | each { view esc-html } | str join ' | ')(if $c.answer != '' { ' (picked: ' + ($c.answer | view esc-html) + ')' } else { '' })</p>" }
    let html = ($c.text | view clip-html) + (if $steps == "" { "" } else { $"<ul class=\"steps\">($steps)</ul>" }) + $pics + $choices
    {id: $c.id label: $"($who), (hhmm $c.at)" html: $html}
  }
}

# What the page shows at /<n>: a document, the thread a card is in, or the
# list when n is null. tests/draw.nu draws each with it (n3 #3064).
export def shows [b: record, n: any]: nothing -> record {
  let stack = if $n == null { null } else { $b.stacks | get -o $n }
  let card = if $n == null { null } else { $b.cards | get -o $n }
  let t = if $card == null { null } else if $card.re == "" { $n } else { $card.re }
  if $stack != null {
    let clips = $stack.clips | each {|i| $b.clips | get -o ($i | into string) } | compact | each {|c|
      {id: $c.id label: "" html: (.cas $c.hash | default "" | into string | view clip-html ($c.type? | default ''))}
    }
    {read: {kind: stack id: $stack.id name: $stack.name} sections: $clips}
  } else if $t != null {
    let first = $b.cards | get -o $t
    let name = $b.titles? | default {} | get -o $t | default ($first.text | lines | get 0? | default "" | str substring 0..<80)
    {read: {kind: thread id: $t name: $name} sections: (thread-cards $b $t)}
  } else {
    let stacks = $b.stacks | values | where {|s| $s.clips | is-not-empty } | sort-by at --reverse | each {|s| {id: $s.id name: $s.name n: ($s.clips | length)} }
    {threads: (threads $b) stacks: $stacks}
  }
}

# The page at /<n> as HTML, with no stream position: what tests/draw.nu
# renders for every thread and document.
export def page [b: record, n: any]: nothing -> string {
  shows $b $n | insert after "" | .mj ($TPL | path join index.html)
}

export def route [req: record]: nothing -> any {
  # /<stack>, or a card or clip in it, /<stack>/<clip>: a document, else
  # the thread its card is in
  let n = $req.path | parse -r '^/(?<n>\d+)(?:/\d+)?$' | get 0?.n
  # the newest frame before the fold, which the page's stream reads after,
  # so it misses no change (live, below)
  let after = .last | get -o id | default ""
  let shows = match [$req.method (if $n == null { $req.path } else { "/" })] {
    ["GET" "/"] => { shows (fold board) $n }
    ["GET" "/new"] => { {read: {kind: new id: "" name: "New request"} sections: []} }
    ["GET" "/count"] => { return (open --raw ($TPL | path join count.html) | metadata set { merge {'http.response': {headers: {'content-type': 'text/html; charset=utf-8' 'cache-control': 'no-store'}}} }) }
    _ => { return null }
  }
  $shows | insert after $after | .mj ($TPL | path join index.html)
}

# What would change the page at `at` (its path: the list, a stack or a
# thread), as a test of a frame from the store: for a thread, a card in it
# or answering, moving or editing one, and its name; for a stack, a clip
# put in it or a change to one of its clips, and a change to the stack;
# for the list, any change to a thread or a stack.
def touches [b: record, at: string]: nothing -> closure {
  let n = $at | parse -r '^/(?<n>\d+)(?:/\d+)?$' | get 0?.n
  let stack = if $n == null { null } else { $b.stacks | get -o $n }
  let card = if $n == null { null } else { $b.cards | get -o $n }
  if $stack != null {
    let k = $stack.id | into string
    return {|f| let m = $f.meta? | default {}; match $f.topic {
      "n3.clip" => { ($m.stack? | default "" | into string) == $k }
      "n3.clip.update" => { ($m.id? | default 0 | into int) in $stack.clips }
      "n3.stack.update" | "n3.stack.drop" => { ($m.id? | default "" | into string) == $k }
      "n3.stack" => { ($m.name? | default "" | str trim) == $stack.name }
      _ => false
    } }
  }
  if $card != null {
    let t = if $card.re == "" { $n } else { $card.re }
    let ids = $b.cards | values | where {|c| ($c.id | into string) == $t or $c.re == $t } | get id | each { into string }
    let mine = {|x| ($x | default "" | into string) in $ids }
    return {|f| let m = $f.meta? | default {}; match $f.topic {
      "n3.request" => { do $mine $m.re? }
      "n3.respond" => { do $mine $m.task? }
      "n3.card" => { do $mine $m.id? }
      "n3.answer" => { do $mine $m.card? }
      "n3.move" => { (do $mine $m.card?) or (do $mine $m.to?) }
      "n3.title" => { ($m.task? | default "" | into string) == $t }
      _ => false
    } }
  }
  if $at != "/" { return {|f| false } }
  {|f| $f.topic in [n3.request n3.fork n3.respond n3.answer n3.clear n3.tag n3.sleep n3.wake n3.move n3.title n3.clip n3.clip.update n3.stack n3.stack.update n3.stack.drop] or ($f.topic == "n3.card" and $f.meta?.status? != null) }
}

# The stream a page holds open (n3 #3345), as /penstar/sse?at=<its path>&after=<frame>:
# "changed" when a frame from the store changes what the page shows, read
# from the frame after the newest one the page was drawn from, so none is
# missed, even when the stream drops and opens again; and "beat" when it
# opens and every 15s after, so the page can tell a stream gone quiet.
export def live [at: string, after: string]: nothing -> any {
  let changes = touches (fold board) $at
  (if $after == "" { .cat --follow --new --pulse 15000 } else { .cat --follow --after $after --pulse 15000 })
  | where {|f| $f.topic == "xs.pulse" or (do $changes $f) }
  | each {|f| {data: (if $f.topic == "xs.pulse" { "beat" } else { "changed" })} }
  | prepend {data: "beat"}
  | to sse
}

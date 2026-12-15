# n3 on the Penstar eNote 2: its own routes and templates, light enough for
# its e-ink screen and its Chrome 116. serve.nu hands this module every
# request whose user agent is the Penstar's. A request it has no route for
# returns null and goes on to the board's own routes. The page lists threads
# and documents a page at a time (n3 #2979), opens one in pages to write on in
# ink, and sends the marked pages as pictures (n3 #3325). Each page holds a
# stream open and draws itself again when the board changes what it shows (n3
# #3345). /count tests a stream the Penstar holds open (n3 #3077). Its stream
# is on serve.nu's own routes, as serve.nu reads what this module answers
# whole before handing it on. Each event's id is the seconds since the stream
# opened, so a stream that drops and opens again names how long the last one
# lasted, as its Last-Event-ID in local/server.log.
use ../fold.nu
use ../view.nu
use ../columns.nu

const TPL = path self templates
const THREADS = 12

# The Penstar names itself N10Pro, in its browser and in Pai Sho's web view. A
# Supernote (a Manta names itself "Supernote Nomad", Android 11, Chrome 109)
# gets the same pages.
export def is-penstar [req: record]: nothing -> bool {
  let ua = $req.headers | get -o user-agent | default ""
  ($ua | str contains "N10Pro") or ($ua | str contains "Supernote")
}

def hhmm [at: string]: nothing -> string {
  if $at == "" { "" } else { $at | into datetime | date to-timezone local | format date "%H:%M" }
}

# The list (n3 #5824): the newest threads and every open document, as
# covers, the newest change first. A thread's caption says where it stands,
# and a document's says it is one.
def covers [b: record]: nothing -> list {
  columns by-change $b --threads $THREADS | each {|s|
    let stands = if $s.kind == document { "document" } else {
      let l = $s.last
      if $l.kind == response and ($l.choices | is-not-empty) and $l.answer == "" { "asks you" } else if $l.status == "in-flight" { "working" } else if $l.kind == request { "sent" } else { "answered" }
    }
    {id: $s.id kind: $s.kind name: $s.name stands: $stands when: (hhmm $s.at) cover: $s.cover}
  }
}

def thread-cards [b: record, id: string]: nothing -> list {
  $b.cards | values | where {|c| ($c.id | into string) == $id or $c.re == $id } | sort-by id | each {|c|
    let who = if $c.kind == request { "You" } else { "Engine" }
    let steps = $c.steps | each {|s| $"<li>(if $s.done { '&#10003;' } else { '&#9744;' }) ($s.label | view esc-html)</li>" } | str join ""
    let pics = $c.images | each {|u| $"<img class=\"sent\" src=\"($u)\" alt=\"sent with it\">" } | str join ""
    let choices = if ($c.choices | is-empty) { "" } else { $"<p class=\"choices\">Choices: ($c.choices | each { view esc-html } | str join ' | ')(if $c.answer != '' { ' (picked: ' + ($c.answer | view esc-html) + ')' } else { '' })</p>" }
    let html = ($c.text | view clip-html ($c.type? | default '')) + (if $steps == "" { "" } else { $"<ul class=\"steps\">($steps)</ul>" }) + $pics + $choices
    {id: $c.id label: $"($who), (hhmm $c.at)" html: $html}
  }
}

# A clip's text: its own on /design's made-up board, else from the store.
def clip-text [c: record]: nothing -> string { if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string } }

# A clip as its card on a document's overview (n3 #6080): its first line,
# a heading's marks taken off, and the words after it as plain text, with no
# code, tables or markup. A clip that is only a table shows the table's: its
# header row for the first line, then its rows. The page shows as much of
# them as the card holds.
def gist [text: string]: nothing -> record {
  let plain = {|l| $l | str replace -ra '!?\[([^\]]*)\]\([^)]*\)' '$1' | str replace -ra '[*_`]+' '' | str replace -r '^(#+|>|[-*+]|\d+\.)\s+' '' | str replace -a '&amp;' '&' | str replace -a '&lt;' '<' | str replace -a '&gt;' '>' | str replace -a '&quot;' '"' | str replace -a '&nbsp;' ' ' | str trim }
  let all = $text | str replace -ra '(?s)```.*?```' '' | str replace -ra '<[^>]*>' ' ' | lines | each { str trim } | where {|l| $l != "" }
  let lines = $all | where {|l| not ($l | str starts-with "|") }
  if ($lines | is-empty) {
    let rows = $all | where {|l| not ($l =~ '^\|[\s:|-]+$') } | each {|l| $l | str trim -c '|' | split row '|' | each {|c| do $plain $c } | where {|c| $c != "" } }
    return {head: ($rows | get 0? | default [] | str join ", ") words: ($rows | skip 1 | each { str join " " } | str join "; " | str substring 0..<400)}
  }
  {head: (do $plain ($lines | get 0)) words: ($lines | skip 1 | where {|l| not ($l =~ '^#+\s') } | each {|l| do $plain $l } | where {|l| $l != "" } | str join " " | str substring 0..<400)}
}

# tests/draw.nu draws each page with this (n3 #3064).
export def shows [b: record, n: any]: nothing -> record {
  let stack = if $n == null { null } else { $b.stacks | get -o $n }
  let card = if $n == null { null } else { $b.cards | get -o $n }
  let t = if $card == null { null } else if $card.re == "" { $n } else { $card.re }
  if $stack != null {
    let clips = $stack.clips | each {|i| $b | fold item $i } | compact | each {|c|
      let text = clip-text $c
      # v, the clip's version, which Ask names (n3 #5893); a card has one
      {id: $c.id label: "" html: ($text | view clip-html ($c.type? | default '')) v: ([($c.versions? | default [] | length) 1] | math max) gist: (gist $text)}
    }
    {read: {kind: stack id: $stack.id name: $stack.name} sections: $clips}
  } else if $t != null {
    let first = $b.cards | get -o $t
    let name = $b.titles? | default {} | get -o $t | default ($first.text | lines | get 0? | default "" | str substring 0..<80)
    {read: {kind: thread id: $t name: $name} sections: (thread-cards $b $t)}
  } else {
    # A cleared or stashed thread or document is left out (n3 #4662).
    {covers: (covers $b)}
  }
}

# The Actions page (n3 #4662): what can be done to the thread or document
# open, each a row as big as a row of the list, for the pen. A row posts what
# the board's Actions menu posts, then goes to its then: the list after Clear
# and Stash, which put the thread or document away, or back to the page it
# came from (back). Bookmark is the board's, for a clip in a document: the
# clip at the top of the page shown (c), as a thread's cards aren't clips.
export def actions [b: record, n: string, c: any = null, p: any = null]: nothing -> any {
  let stack = $b.stacks | get -o $n
  let card = $b.cards | get -o $n
  if $stack == null and $card == null { return null }
  let back = $"/($n)(if $p == null { '' } else { $'?p=($p)' })"
  let k = if $stack != null { $"s($stack.id)" } else if $card.re == "" { $n } else { $card.re }
  let tags = $b.tags? | default {} | get -o $k | default []
  let tag = {|g, on| {to: "/tag" body: {target: $k tag: $g on: $on}} }
  if $stack != null {
    let clip = if $c != null and ($c | into string) in ($stack.clips | each { into string }) { $b.clips | get -o ($c | into string) } else { null }
    let head = if $clip == null { "" } else { clip-text $clip | lines | where {|l| $l | str trim | is-not-empty } | get 0? | default "" | str replace -r '^#+\s*' '' | str substring 0..<60 }
    let acts = [
      (if "cleared" in $tags { {label: "Bring the document back" note: "" posts: [(do $tag cleared false)] then: $back} } else { {label: "Clear document" note: "done with it: it leaves the list" posts: [(do $tag cleared true)] then: "/"} })
      (if "stashed" in $tags { {label: "Unstash document" note: "" posts: [(do $tag stashed false)] then: $back} } else { {label: "Stash document" note: "to come back to: it leaves the list" posts: [(do $tag stashed true)] then: "/"} })
      (if $clip != null { {label: "Bookmark clip" note: $head posts: [{to: $"/bookmark/($clip.id)" body: null}] then: $back} })
    ] | compact
    return {read: {kind: stack id: $stack.id name: $stack.name} acts: ($acts | each {|a| $a | update posts { to json -r } }) back: $back}
  }
  let first = $b.cards | get -o $k
  let name = $b.titles? | default {} | get -o $k | default ($first.text | lines | get 0? | default "" | str substring 0..<80)
  # A thread is cleared on the server, as the board clears one (C).
  let acts = [
    (if $first.cleared or "cleared" in $tags { {label: "Bring the thread back" note: "" posts: [{to: $"/clear/($k)?undo=1" body: null} (do $tag cleared false)] then: $back} } else { {label: "Clear thread" note: "done with it: it leaves the list" posts: [{to: $"/clear/($k)" body: null}] then: "/"} })
    (if "stashed" in $tags { {label: "Unstash thread" note: "" posts: [(do $tag stashed false)] then: $back} } else { {label: "Stash thread" note: "to come back to: it leaves the list" posts: [(do $tag stashed true)] then: "/"} })
  ]
  {read: {kind: thread id: $k name: $name} acts: ($acts | each {|a| $a | update posts { to json -r } }) back: $back}
}

# A page as the Penstar draws it, at an address: a thread, a document, the
# list, or a thread's or document's Actions (/<n>/actions?c=&p=). /design
# draws its stories with it, still: with no stream.
export def draw [b: record, at: string, --still]: nothing -> any {
  let a = $at | parse -r '^/(?<n>\d+)/actions(?:\?(?<q>.*))?$' | get 0?
  let shows = if $a != null {
    let q = $a.q | default "" | split row "&" | parse "{k}={v}" | reduce --fold {} {|x, acc| $acc | upsert $x.k ($x.v | url decode) }
    actions $b $a.n ($q.c? | default null) ($q.p? | default null)
  } else { shows $b ($at | parse -r '^/(?<n>\d+)' | get 0?.n) }
  if $shows == null { return null }
  $shows | insert after "" | insert still $still | .mj ($TPL | path join index.html)
}

export def page [b: record, n: any]: nothing -> string {
  shows $b $n | insert after "" | .mj ($TPL | path join index.html)
}

export def route [req: record]: nothing -> any {
  let n = $req.path | parse -r '^/(?<n>\d+)(?:/\d+)?$' | get 0?.n
  let a = $req.path | parse -r '^/(?<n>\d+)/actions$' | get 0?.n
  # The newest frame before the fold, which the page's stream reads after, so
  # it misses no change.
  let after = .last | get -o id | default ""
  if $a != null and $req.method == "GET" {
    let shows = actions (fold board) $a ($req.query.c? | default null) ($req.query.p? | default null)
    if $shows == null { return null }
    return ($shows | insert after $after | .mj ($TPL | path join index.html))
  }
  let shows = match [$req.method (if $n == null { $req.path } else { "/" })] {
    ["GET" "/"] => { shows (fold board) $n }
    ["GET" "/new"] => { {read: {kind: new id: "" name: "New request"} sections: []} }
    ["GET" "/count"] => { return (open --raw ($TPL | path join count.html) | metadata set { merge {'http.response': {headers: {'content-type': 'text/html; charset=utf-8' 'cache-control': 'no-store'}}} }) }
    _ => { return null }
  }
  $shows | insert after $after | .mj ($TPL | path join index.html)
}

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

# The stream reads from the frame after the newest one the page was drawn
# from, so no change is missed, even when the stream drops and opens again (n3
# #3345). It beats when it opens and every 15 s after, so the page can tell a
# stream gone quiet.
export def live [at: string, after: string]: nothing -> any {
  let changes = touches (fold board) $at
  (if $after == "" { .cat --follow --new --pulse 15000 } else { .cat --follow --after $after --pulse 15000 })
  | where {|f| $f.topic == "xs.pulse" or (do $changes $f) }
  | each {|f| {data: (if $f.topic == "xs.pulse" { "beat" } else { "changed" })} }
  | prepend {data: "beat"}
  | to sse
}

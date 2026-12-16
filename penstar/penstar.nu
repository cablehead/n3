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
use ../acts.nu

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

# A thread's first card and what its list holds (n3 #7081): its cards, and
# a clip added to it, drawn as a clip.
def thread-cards [b: record, id: string]: nothing -> list {
  let q = $b.cards | get -o $id
  if $q == null { return [] }
  [$q] | append (fold listed $b $q) | each {|c|
    if $c.kind? == null { return {id: $c.id label: "Clip" html: (clip-text $c | view clip-html ($c.type? | default ''))} }
    let who = if $c.kind == request { "You" } else { "Engine" }
    let steps = $c.steps | each {|s| $"<li>(if $s.done { '&#10003;' } else { '&#9744;' }) ($s.label | view esc-html)</li>" } | str join ""
    let pics = $c.images | each {|u| $"<img class=\"sent\" src=\"($u)\" alt=\"sent with it\">" } | str join ""
    let choices = if ($c.choices | is-empty) { "" } else { choices $c }
    let html = ($c.text | view clip-html ($c.type? | default '')) + (if $steps == "" { "" } else { $"<ul class=\"steps\">($steps)</ul>" }) + $pics + $choices
    {id: $c.id label: $"($who), (hhmm $c.at)" html: $html}
  }
}

# An ask's choices (n3 #5757). Open, a row each, big enough for the pen; a
# tap sends it as the board's and the iPhone's do (/answer/<ask>?c=), and
# ink sent on the page still answers it in words. Answered, every choice,
# the one picked checked, and under them the note sent with it, or the
# words sent instead of a choice.
def choices [c: record]: nothing -> string {
  if $c.answer == "" {
    let rows = $c.choices | enumerate | each {|x| $"<button type=\"button\" class=\"choice\" data-answer=\"/answer/($c.id)?c=($x.index)\">($x.item | view esc-html)</button>" } | str join ""
    return $"<div class=\"choices\" role=\"group\" aria-label=\"choices\">($rows)</div>"
  }
  let picked = $c.answer | split row "\n" | first
  let note = $c.answer | split row "\n" | skip 1 | str join "\n" | str trim
  if $picked not-in $c.choices { return $"<p class=\"typed\">Your answer: ($c.answer | view esc-html)</p>" }
  let rows = $c.choices | each {|ch| if $ch == $picked { $"<li class=\"chosen\">&#9745; ($ch | view esc-html)</li>" } else { $"<li>&#9744; ($ch | view esc-html)</li>" } } | str join ""
  $"<ol class=\"choices closed\" aria-label=\"your answer\">($rows)</ol>" + (if $note == "" { "" } else { $"<p class=\"typed\">($note | view esc-html)</p>" })
}

# Find (n3 #5757), which the list's top bar opens: a box for words, and once
# sent, each thread and document holding them all, best first, as the
# board's and the iPhone's search finds them (search.nu). A row is its name,
# the words around the ones found, and what it is; a cleared or stashed one
# says so. A row opens it on its last page, as a cover does.
export def found [b: record, q: string, search: closure]: nothing -> record {
  let q = $q | str trim
  let hits = if $q == "" { [] } else {
    do $search $q | uniq-by target | each {|r|
      let doc = $r.target | str starts-with "s"
      let id = $r.target | str replace -r '^s' ''
      if ($doc and ($b.stacks | get -o $id) == null) or (not $doc and ($b.cards | get -o $id) == null) { return null }
      let gone = $r.gone? | default false
      let what = if $doc { if $gone { "document, stashed" } else { "document" } } else if $gone { "thread, cleared" } else { "thread" }
      let name = if $doc { ($b.stacks | get $id).name } else { $b.titles? | default {} | get -o $id | default (($b.cards | get $id).text | lines | get 0? | default "" | str substring 0..<80) }
      let said = gist $r.snippet | $"($in.head) ($in.words)" | str replace -ra '\s+' ' ' | str trim
      {href: $"/($id)?p=Infinity" title: $name said: $said what: $what}
    } | compact
  }
  {read: {kind: find id: "" name: "Find"} find: {q: $q hits: $hits} back: "/"}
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

# A folded thread's first page is its fold (n3 #6731), as a document's is
# its overview: what it folded, and its document's clips. Its cards start on
# the next page, from the latest turn. all shows every card instead, as they
# were sent.
def fold-page [b: record, q: record]: nothing -> any {
  let f = $q.fold? | default null
  if $f == null { return null }
  let s = $b.stacks | get -o ($f.stack | into string)
  let rs = fold own $b $q
  let turns = fold turns $q $rs | where at <= $f.upto | length
  let cards = ($rs | where id <= $f.upto | length) + 1
  let html = $s.clips? | default [] | each {|i| $b | fold item $i } | compact | each {|c| clip-text $c | view clip-html ($c.type? | default '') } | str join ""
  {upto: $f.upto turns: $turns cards: $cards html: $html}
}

# tests/draw.nu draws each page with this (n3 #3064).
export def shows [b: record, n: any, --all]: nothing -> record {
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
    let fold = if $all { null } else { fold-page $b $first }
    let shown = if $fold == null { thread-cards $b $t } else { thread-cards $b $t | where id > $fold.upto }
    {read: {kind: thread id: $t name: $name} sections: $shown fold: $fold}
  } else {
    # A cleared or stashed thread or document is left out (n3 #4662).
    {covers: (covers $b)}
  }
}

# The Actions page (n3 #4662, #5757): what can be done to the thread or
# document open, from the server's one list of actions (acts.nu), each a row
# as big as a row of the list, for the pen. The stack's rows come first, as
# Actions sits by its name, then the rows of the card or clip at the top of
# the page shown (c). Follow up, and Annotate or Edit, are left out: on the
# Penstar you write those in ink on the page itself, and Send. A row with
# rows to pick from, or words to type, opens a page of them (a, of); a pick
# that undoes a change (Recent) needs the board's list of changes, recent.
# A row posts to /acts/<name>, then goes to its then: the list after a row
# that puts the stack away (home), else the page it came from (back).
export def actions [b: record, n: string, q: record, recent?: closure]: nothing -> any {
  let stack = $b.stacks | get -o $n
  let card = $b.cards | get -o $n
  if $stack == null and $card == null { return null }
  let k = if $stack != null { $"s($stack.id)" } else if $card.re == "" { $n } else { $card.re }
  let p = $q.p? | default "" | into string
  let back = $"/($n)(if $p == '' { '' } else { $'?p=($p)' })"
  let c = $q.c? | default "" | into string | if $in != "" and (acts place $b $k $in) != null { $in } else { "" }
  let at = acts place $b $k (if $c == "" { null } else { $c })
  let all = acts list $b $k (if $c == "" { null } else { $c }) | where pick not-in [box edit]
  let here = {|x| $"/($n)/actions?" + ({p: $p c: $c} | merge $x | transpose k v | where v != "" | each {|e| $"($e.k)=($e.v)" } | str join "&") }
  let then = {|r| if ($r.home? | default false) { "/" } else { $back } }
  let row = {|r| {label: $r.label act: $r.name of: $r.of body: ({to: $r.to?} | lean | to json -r) then: (do $then $r) href: (if $r.pick in [list words] { do $here {a: $r.name of: $r.of} } else { "" }) note: (if ($r.home? | default false) { "it leaves the list" } else { "" })} }
  let shown = {target: $k item: $c}
  let read = {kind: (if $stack != null { "stack" } else { "thread" }) id: $at.id name: $at.name}
  let r = if ($q.a? | default "") == "" { null } else { $all | where name == $q.a and of == ($q.of? | default stack) | get 0? }
  if $r == null {
    let one = if $at.kind == document { "clip" } else { "card" }
    # its first line, cut at a word to fit the heading
    let line = if $c == "" { "" } else { gist (clip-text ($b | fold item $c)) | get head | if ($in | str length) > 50 { ($in | str substring 0..<50 | str replace -r '\s+\S*$' '') + "…" } else { $in } }
    let groups = [
      {head: $"This ($at.kind)" rows: ($all | where of == stack | each {|r| do $row $r })}
      (if $c != "" { {head: ($"The ($one) at the top of page (if $p == '' { '1' } else { $p })" + (if $line == "" { "" } else { $": “($line)”" })) rows: ($all | where of == item | each {|r| do $row $r })} })
    ] | compact
    return {read: $read acts: ($shown | insert groups $groups) back: $back}
  }
  # The rows to pick from, each sending what it holds; Sleep's times are
  # worked out from the Penstar's clock (sleep.js). A row that takes words
  # is a box, as is a new tag.
  let picks = if $r.pick != list { [] } else if $recent == null { acts picks $b $r.name $k (if $r.of == item { $c } else { null }) } else { acts picks $b $r.name $k (if $r.of == item { $c } else { null }) --recent {|| do $recent $b } }
  let rows = $picks | each {|x| {label: $x.label act: $r.name of: $r.of body: ({to: $x.to? on: $x.on? after: $x.after?} | lean | to json -r) sleep: ($x.sleep? | default "") off: ($x.off? | default false) note: ($x.note? | default "") then: (do $then $r) href: ""} }
  let box = if $r.pick == words { {value: $r.value go: "Save" hint: ""} } else if $r.say? != null { {value: "" go: ($r.say | str replace "“%”" "" | str trim) hint: "a new one"} }
  let group = {head: ($r.label | str replace -r '…$' '') rows: $rows box: ($box | if $in == null { null } else { insert act $r.name | insert of $r.of | insert then (do $then $r) })}
  {read: $read acts: ($shown | insert groups [$group]) back: (do $here {})}
}

# A record without its empty fields.
def lean []: record -> record { transpose k v | where v != null | reduce --fold {} {|e, acc| $acc | insert $e.k $e.v } }

# A page as the Penstar draws it, at an address: a thread, a document, the
# list, a thread's or document's Actions (/<n>/actions?p=&c=&a=&of=), or
# Find (/find?q=), which searches with search. /design draws its stories
# with it, still: with no stream.
export def draw [b: record, at: string, --still, --search: closure]: nothing -> any {
  let a = $at | parse -r '^/(?<n>\d+)/actions(?:\?(?<q>.*))?$' | get 0?
  let f = $at | parse -r '^/find(?:\?q=(?<q>.*))?$' | get 0?
  let shows = if $a != null {
    let q = $a.q | default "" | split row "&" | parse "{k}={v}" | reduce --fold {} {|x, acc| $acc | upsert $x.k ($x.v | url decode) }
    actions $b $a.n $q
  } else if $f != null and $search != null {
    found $b ($f.q | default "" | url decode) $search
  } else { shows $b ($at | parse -r '^/(?<n>\d+)' | get 0?.n) }
  if $shows == null { return null }
  $shows | insert after "" | insert still $still | .mj ($TPL | path join index.html)
}

export def page [b: record, n: any]: nothing -> string {
  shows $b $n | insert after "" | .mj ($TPL | path join index.html)
}

# recent is the board's list of changes, which Recent picks from, and
# search the board's search, which Find asks (serve.nu).
export def route [req: record, recent?: closure, --search: closure]: nothing -> any {
  let n = $req.path | parse -r '^/(?<n>\d+)(?:/\d+)?$' | get 0?.n
  let a = $req.path | parse -r '^/(?<n>\d+)/actions$' | get 0?.n
  # The newest frame before the fold, which the page's stream reads after, so
  # it misses no change.
  let after = .last | get -o id | default ""
  if $a != null and $req.method == "GET" {
    let shows = actions (fold board) $a $req.query $recent
    if $shows == null { return null }
    return ($shows | insert after $after | .mj ($TPL | path join index.html))
  }
  let shows = match [$req.method (if $n == null { $req.path } else { "/" })] {
    ["GET" "/"] => { shows (fold board) $n --all=(($req.query.all? | default "") == "1") }
    ["GET" "/new"] => { {read: {kind: new id: "" name: "New request"} sections: []} }
    ["GET" "/find"] => { if $search == null { return null }; found (fold board) ($req.query.q? | default "") $search }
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
    let ids = [$t] | append ($b.cards | get -o $t | get -o clips | default [] | each { into string })
    let mine = {|x| ($x | default "" | into string) in $ids }
    return {|f| let m = $f.meta? | default {}; match $f.topic {
      "n3.request" => { do $mine $m.re? }
      "n3.respond" => { do $mine $m.task? }
      "n3.card" => { do $mine $m.id? }
      "n3.answer" => { do $mine $m.card? }
      "n3.move" => { (do $mine $m.card?) or (do $mine $m.to?) }
      "n3.title" => { ($m.task? | default "" | into string) == $t }
      # a change to the thread's list (n3 #7081)
      "n3.stack.update" | "n3.stack.drop" => { ($m.id? | default "" | into string) == $t }
      # its fold, and an edit of the fold's clip (n3 #6731)
      "n3.fold" => { ($m.task? | default "" | into string) == $t }
      "n3.clip" | "n3.clip.update" => { let fs = $b.cards | get -o $t | get -o fold.stack; $fs != null and (($m.stack? | default "" | into string) == ($fs | into string) or ($m.id? | default 0 | into int) in ($b.stacks | get -o ($fs | into string) | get -o clips | default [])) }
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

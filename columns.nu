# The board's columns as rows (n3 #791): one per thread and per document,
# each its HTML and what a page needs to filter, order and count it. The
# columns actor (actors/columns.nu) keeps them in SQLite, in n3_cols, and
# redraws only those an event changed; /design draws its made-up boards
# with the same rows.
use fold.nu
use view.nu
use diff.nu

# Tags (n3 #541): a thread's or document's own, plus cleared for a cleared
# thread, which was there before tags
export def own-tags [b: record, k: string]: nothing -> list {
  let own = $b.tags? | default {} | get -o $k | default []
  let was = if ($b.cards | get -o $k | get -o cleared | default false) { ["cleared"] } else { [] }
  $own | append $was | uniq
}

# Whether a filter (as serve.nu's filter-of reads it) shows a column with
# these tags. The column needs every tag the filter names, and none of the
# tags it names with a minus.
export def fits [tags: list, f: list]: nothing -> bool { $f | all {|x| ($x.tag in $tags) != $x.not } }

# what ends a stash that has a condition, in words (n3 #531)
export def hold-note [b: record, k: string]: nothing -> string {
  let h = $b.holds? | default {} | get -o $k
  if $h == null { return "" }
  $h.note
}

# a thread also carries its documents' tags: any document's, but stashed and
# cleared only once every document it's in has them
export def thread-tags [b: record, t: record]: nothing -> list {
  let own = own-tags $b ($t.request.id | into string)
  let docs = $t.stacks | each {|s| own-tags $b $s }
  let any = $docs | flatten | where $it not-in [stashed cleared]
  let every = if ($docs | is-empty) { [] } else { [stashed cleared] | where {|x| $docs | all {|d| $x in $d } } }
  # and the documents themselves: a document's id is a tag its threads
  # hold, so focus is the filter with that id in it (n3 #633); and the
  # thread's own id, so focus on a thread alone is the same (n3 #2677); a
  # fork of a card holds its thread's id too, so that focus shows its forks
  let src = $b.cards | get -o ($t.request.from? | default "" | into string)
  let from = if $src == null { [] } else if $src.re == "" { [($src.id | into string)] } else { [$src.re] }
  $own | append $any | append $every | append $t.stacks | append ($t.request.id | into string) | append $from | uniq
}

# The rows for the columns named in only (thread numbers, s<n> for a
# document), or for all of them. A row:
#   id     the column: a thread's number, or s<n> for a document
#   kind   task or stack
#   ms     when it last changed, for the order
#   tags   the tags a filter matches it on (a document's own id among them)
#   html   the column, drawn by column.html
#   meta   for the counts and the tabs: a thread's lane, cleared and
#          documents; a document's name and short name
export def rows [b: record, col_tpl: any, doc_tpl: any, --only: list<string>]: nothing -> list {
  let sonly = if $only == null { null } else { $only | where ($it | str starts-with "s") | each { str substring 1.. } }
  let tonly = if $only == null { null } else { $only | where not ($it | str starts-with "s") }
  let doc = {|c| {c: $c} | .mj render $doc_tpl }
  let ss = if $sonly == null { $b | view stacks $doc } else if ($sonly | is-empty) { [] } else { $b | view stacks --only $sonly $doc }
  # a projected document draws the two it compares in place of clips of its own (n3 #2669)
  let ss = $ss | each {|s|
    let of = $b.stacks | get $s.id | get -o of.diff
    if $of == null { $s } else {
      let x = diff side $b $of.0
      let y = diff side $b $of.1
      let cs = if $x == null or $y == null { [] } else { diff cards $x $y $doc }
      $s | merge {clips: $cs n: ($cs | length) of: {a: $x.name? b: $y.name? ids: $of}}
    }
  }
  let ts = if $tonly == null { $b | view threads --all } else if ($tonly | is-empty) { [] } else { $b | view threads --all --only $tonly }
  let stacks = $ss | each {|s|
    let k = $"s($s.id)"
    let s = $s | insert tags (own-tags $b $k) | insert hold (hold-note $b $k)
    # the Bookmarks document is always the leftmost column (n3 #4134): its
    # time, which puts the columns in order, is the latest a page can hold
    let ms = if ($s.name | str downcase) == "bookmarks" { 8640000000000000 } else { $s.ms }
    {id: $k kind: stack ms: $ms tags: ($s.tags | append $k) html: ({col: {kind: stack ms: $ms s: $s}} | .mj render $col_tpl)
     meta: {name: $s.name short: ($s.name | parse -r '^(?<p>\S+ #\d+)\s' | get 0?.p | default $s.name)}}
  }
  let threads = $ts | each {|t|
    let k = $t.request.id | into string
    # a fork's first card holds no words: its first follow-up's name it,
    # and until then where it forked
    let ask = first-line ([$t.request] | append $t.responses | where {|c| $c.kind == request and $c.text != "" } | get 0?.text | default $"Fork of ($t.request.from_label? | default '')")
    let t = $t | insert tags (own-tags $b $k) | insert reach (thread-tags $b $t) | insert hold (hold-note $b $k) | insert title ($b.titles? | default {} | get -o $k | default $ask)
    {id: $k kind: task ms: $t.since_ms tags: $t.reach html: ({col: {kind: task ms: $t.since_ms t: $t}} | .mj render $col_tpl)
     meta: {lane: $t.lane cleared: $t.request.cleared stacks: $t.stacks ask: $ask}}
  }
  $stacks | append $threads
}

# A request's first line, cut short: a thread's tab until it is named
export def first-line [text: string]: nothing -> string {
  let first = $text | lines | where {|l| $l | str trim | is-not-empty } | first | default "" | str trim
  if ($first | str length) > 40 { $"($first | str substring 0..<39)..." } else { $first }
}

# The threads' names (n3 #1365) as a row of their own, as the brand is, so a
# new name redraws the tabs; the thread's column redraws for its head
export def titles-row [b: record]: nothing -> record { {id: titles kind: titles ms: 0 tags: [] html: "" meta: ($b.titles? | default {})} }

# The thread a frame adds a settled card to (a request, a follow-up, an
# answer, or a card that isn't in flight), or null
export def settled [b: record, f: record]: nothing -> any {
  let m = $f.meta? | default {}
  match $f.topic {
    "n3.request" => { if $m.re? == null { $b.n | into string } else { $m.re | into string } }
    "n3.respond" => { if ($m.status? | default "") == "in-flight" { null } else { $m.task | into string } }
    "n3.answer" => { $b.cards | get -o ($m.card | into string) | if $in == null { null } else { $in.re } }
    _ => null
  }
}

# What the namer is asked, for a thread in no document and not cleared, or
# null: what's around it, its cards with the newest given in full, its name
# so far, and how to write one
export def title-ask [b: record, k: string]: nothing -> any {
  let q = $b.cards | get -o $k
  # the Shared stack keeps its name
  if $q == null or $q.re != "" or $q.cleared or ($q.shared? | default false) or ((view stacks-of $b $q) | is-not-empty) { return null }
  let cs = $b.cards | values | where {|c| ($c.id | into string) == $k or $c.re == $k } | where status != "in-flight" | sort-by id
  let n = $cs | length
  let lines = $cs | enumerate | each {|e|
    let who = if $e.item.kind == "request" { "PERSON" } else { "ENGINE" }
    let room = if $e.index >= $n - 4 { 1500 } else { 200 }
    let t = $e.item.text | str trim
    $"($who): (if ($t | str length) > $room { $"($t | str substring 0..<$room)..." } else { $t })"
  }
  let from = if $q.from? == null { "" } else { $b.cards | get -o ($q.from | into string) | get -o text | default "" | str substring 0..<300 }
  let page = $q.page? | default ""
  let sn = $page | parse -r '^/stacks/(?<n>\d+)/' | get 0?.n
  let doc = if $sn == null { "" } else { $b.stacks | get -o $sn | get -o name | default "" }
  let old = $b.titles? | default {} | get -o $k | default ""
  [
    "Name this thread for a tab on a board of threads. Reply with the name only."
    "The name is 2 to 5 words, a plain noun phrase for what the thread is about now, in sentence case, with no quotes and no full stop."
    "Weigh the latest cards most: when the thread has turned to something new, name that. When the current name still fits, reply with it unchanged."
    ""
    $"Current name: (if $old == '' { 'none yet' } else { $old })"
    (if $doc == "" { "" } else { $"Asked from the document: ($doc)" })
    (if $from == "" { "" } else { $"Forked from a card that said: ($from)" })
    ""
    "The thread, oldest card first:"
    ...$lines
  ] | str join "
"
}

# What the namer is asked for a new thread whose request starts with a word
# and a colon, already its tag (fold.nu): which of the board's other tags
# fit it, each shown with names of threads and documents that carry it
# (n3 #3310). {ask, tags}, the tags it may pick from, or null
export def tags-ask [b: record, k: string]: nothing -> any {
  let q = $b.cards | get -o $k
  if $q == null or $q.re != "" or (fold word $q.text) == null { return null }
  let on = $b.tags | get -o $k | default []
  let has = $b.tags | transpose k v | where k != $k
  let name = {|x| if ($x | str starts-with "s") { $b.stacks | get -o ($x | str substring 1..) | get -o name } else { $b.titles? | default {} | get -o $x | default ($b.cards | get -o $x | get -o text | if $in == null { null } else { first-line $in }) } }
  let tags = $has | get v | flatten | uniq | where {|t| $t not-in [stashed cleared] and $t not-in $on } | sort
  if ($tags | is-empty) { return null }
  let lines = $tags | each {|t| let eg = $has | where {|r| $t in $r.v } | last 3 | each {|r| do $name $r.k } | where $it != null | each { str substring 0..<60 }; $"- ($t): ($eg | str join '; ')" }
  let ask = [
    "Pick the tags that fit this new request on a board, from the board's tags below, each shown with names of things that carry it. Reply with the tags only, separated by commas, or with none."
    "Pick a tag only when the request is the same kind of thing as those it is on. Most requests fit none."
    ""
    ...$lines
    ""
    $"Request: ($q.text | str trim | str substring 0..<1500)"
  ] | str join "\n"
  {ask: $ask tags: $tags}
}

# Each column's fingerprint: a hash of everything its row is drawn from, so
# the actor redraws a column only when its fingerprint changes.
export def prints [b: record]: nothing -> record {
  let tasks = $b | fold tasks | each {|t|
    let k = $t.request.id | into string
    let st = view stacks-of $b $t.request
    # a fork shows the stack it came from, up to where it forked
    let from = (view forked $b $t.request).before
    let names = $st | each {|s| $b.stacks | get -o ($s | str substring 1..) | get -o name }
    let src_of = {t: $t st: $st names: $names own: (own-tags $b $k) docs: ($st | each {|s| own-tags $b $s }) hold: (hold-note $b $k) from: $from title: ($b.titles? | default {} | get -o $k)}
    [$k ($src_of | to json -r | hash md5)]
  }
  let stacks = $b.stacks | values | each {|s|
    let k = $"s($s.id)"
    # a projected document changes with the two it compares
    let from = $s.of?.diff? | default [] | each {|d| $b.stacks | get -o ($d | into string) } | compact
    let src_of = {s: $s clips: ($s.clips | append ($from | each {|f| $f.clips } | flatten) | each {|i| $b.clips | get -o ($i | into string) }) from: $from own: (own-tags $b $k) hold: (hold-note $b $k)}
    [$k ($src_of | to json -r | hash md5)]
  }
  $tasks | append $stacks | reduce --fold {} {|p, acc| $acc | insert $p.0 $p.1 }
}

# Which columns differ between two sets of fingerprints: changed, new, or gone.
export def changed [was: record, now: record]: nothing -> list<string> {
  let gone = $was | columns | where $it not-in ($now | columns)
  let moved = $now | transpose k v | where {|r| ($was | get -o $r.k) != $r.v } | get k
  $moved | append $gone
}

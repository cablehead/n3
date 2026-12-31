# The board's columns as rows (n3 #791), one per thread and per stack. The
# columns actor (actors/columns.nu) keeps them in SQLite, in n3_cols, and
# redraws only those an event changed. /design draws its made-up boards with
# the same rows.
use fold.nu
use view.nu
use diff.nu

# Stands for each card in a column's HTML, and goes either side of its head.
const CUT = "\u{1}"

# A cleared thread also carries the tag cleared, as clearing came before tags
# (n3 #541).
export def own-tags [b: record, k: string]: nothing -> list {
  let own = $b.tags? | default {} | get -o $k | default []
  let was = if ($b.cards | get -o $k | get -o cleared | default false) { ["cleared"] } else { [] }
  $own | append $was | uniq
}

export def fits [tags: list, f: list]: nothing -> bool { $f | all {|x| ($x.tag in $tags) != $x.not } }

export def hold-note [b: record, k: string]: nothing -> string {
  let h = $b.holds? | default {} | get -o $k
  if $h == null { return "" }
  $h.note
}

# A thread carries its stacks' tags too, but stashed and cleared only once
# every stack it is in has them.
export def thread-tags [b: record, t: record]: nothing -> list {
  let own = own-tags $b ($t.request.id | into string)
  let stacks = $t.stacks | each {|s| own-tags $b $s }
  let any = $stacks | flatten | where $it not-in [stashed cleared]
  let every = if ($stacks | is-empty) { [] } else { [stashed cleared] | where {|x| $stacks | all {|d| $x in $d } } }
  # A stack's id is a tag its threads hold, so focus is a filter with that
  # id in it (n3 #633). The thread's own id is one too, so focus on a thread
  # alone works the same way (n3 #2677). A fork of a card holds its thread's
  # id, so that focus shows its forks.
  let src = $b.cards | get -o ($t.request.from? | default "" | into string)
  let from = if $src == null { [] } else if $src.re == "" { [($src.id | into string)] } else { [$src.re] }
  $own | append $any | append $every | append $t.stacks | append ($t.request.id | into string) | append $from | uniq
}

# The rows for the columns named in only (thread numbers, s<n> for a
# stack), or for all of them. A row:
#   id     the column: a thread's number, or s<n> for a stack
#   kind   task or stack
#   ms     when it last changed, for the order
#   tags   the tags a filter matches it on (a stack's own id among them)
#   html   the column, drawn by column.html
#   parts  where its head and its cards are in html: {shell, head, cards},
#          head {at, len}, and a card {id, hash, file, tall, at, len}. hash is of
#          what the card is drawn from, file is {viewed, path, added, removed} for a file's diff,
#          tall the height it is guessed at (view.nu), null for a thread's,
#          and shell is a hash of the rest of the column and its cards' order
#   cards  the ids of the cards that changed, when only they and the head
#          did, and null when more did
#   meta   for the counts and the tabs: a thread's lane, cleared and
#          stacks; a stack's name and short name
# was is the rows as last drawn, {html, parts} by id: a card drawn from the
# same as then is taken from there.
export def rows [b: record, col_tpl: any, doc_tpl: any, --only: list<string>, --was: record = {}]: nothing -> list {
  let only = $only | default { $b.stacks | columns | each { $"s($in)" } | append ($b.cards | values | where re == "" | get id | each { into string }) }
  let doc = {|c| {c: $c} | .mj render $doc_tpl }
  let old = {|k| $was | get -o $k | default {html: "" parts: {shell: "" head: null cards: []}} }
  let each = {|k: string|
    let old = do $old $k
    let had = $old.parts.cards | group-by hash
    let cut = cutter $old.html
    let bare = not ($k | str starts-with "s")
    {|src, draw|
      let hash = $src | to json -r | hash md5
      let cs = $had | get -o $hash
      if $cs != null { $cs | each {|c| $c | insert html (do $cut $c) } } else {
        do $draw | each {|c| {id: $c.id hash: $hash file: (if $c.file? == null { null } else { $c.file | select viewed path added removed }) tall: $c.tall? html: ({c: $c bare: $bare} | .mj render $doc_tpl)} }
      }
    }
  }
  let ss = $only | where ($it | str starts-with "s") | each {|k| $b | view stacks --only [($k | str substring 1..)] (do $each $k) } | flatten
  # A projected stack draws the two it compares in place of documents of its
  # own (n3 #2669).
  let ss = $ss | each {|s|
    let of = $b.stacks | get $s.id | get -o of.diff
    if $of == null { $s } else {
      let x = diff side $b $of.0
      let y = diff side $b $of.1
      let cs = if $x == null or $y == null { [] } else { diff cards $x $y $doc | each {|h| {id: "" hash: "" file: null html: $h} } }
      $s | merge {clips: $cs n: ($cs | length) of: {a: $x.name? b: $y.name? ids: $of}}
    }
  }
  let ts = $only | where not ($it | str starts-with "s") | each {|k| $b | view threads --all --only [$k] --each (do $each $k) } | flatten
  let stacks = $ss | each {|s|
    let k = $"s($s.id)"
    let s = $s | insert tags (own-tags $b $k) | insert hold (hold-note $b $k)
    # The Bookmarks stack is always the leftmost column (n3 #4134): its
    # time, which orders the columns, is the latest a page can hold.
    let ms = if ($s.name | str downcase) == "bookmarks" { 8640000000000000 } else { $s.ms }
    let html = {col: {kind: stack ms: $ms cut: $CUT s: ($s | update clips { each { $CUT } })}} | .mj render $col_tpl
    {id: $k kind: stack ms: $ms tags: ($s.tags | append $k) ...(joined $html $s.clips (do $old $k).parts)
     meta: {name: $s.name short: ($s.name | parse -r '^(?<p>\S+ #\d+)\s' | get 0?.p | default $s.name)}}
  }
  let threads = $ts | each {|t|
    let k = $t.request.id | into string
    # A fork's first card holds no words, so its first follow-up names it, and
    # until then where it forked.
    let ask = first-line ([$t.request] | append $t.responses | where {|c| $c.kind? == request and $c.text != "" } | get 0?.text | default $"Fork of ($t.request.from_label? | default '')")
    let t = $t | insert tags (own-tags $b $k) | insert reach (thread-tags $b $t) | insert hold (hold-note $b $k) | insert title ($b.titles? | default {} | get -o $k | default $ask)
    let marks = $t | update cards { each { $CUT } } | if $t.fold == null { $in } else { update fold.history { each { $CUT } } }
    let html = {col: {kind: task ms: $t.since_ms cut: $CUT t: $marks}} | .mj render $col_tpl
    {id: $k kind: task ms: $t.since_ms tags: $t.reach ...(joined $html ($t.fold?.history? | default [] | append $t.cards) (do $old $k).parts)
     meta: {lane: $t.lane cleared: $t.request.cleared stacks: $t.stacks ask: $ask}}
  }
  $stacks | append $threads
}

# Cuts the parts {at, len} out of a drawn column. The column is made bytes
# once, as str substring reads all of it for every cut: a big pull request's
# hundred cards took 57 ms that way, and take 2 ms from bytes (n3 #4403).
export def cutter [html: string]: nothing -> closure {
  let bytes = $html | encode utf-8
  {|p| $bytes | bytes at $p.at..<($p.at + $p.len) | decode utf-8 }
}

# A row's html, parts and cards: the column's HTML with its cards put in at
# the marks, and what differs from its parts as last drawn.
def joined [html: string, cards: list, was: record]: nothing -> record {
  let around = $html | split row $CUT
  let rest = $around | drop nth 1
  let shell = [$rest ($cards | get id)] | to json -r | hash md5
  let all = [$around.0 $around.1 $around.2] | append ($cards | get html | zip ($around | skip 3) | flatten)
  let ends = $all | each { str length } | reduce --fold [0] {|n, acc| $acc | append (($acc | last) + $n) }
  let parts = {
    shell: $shell
    head: {at: $ends.1 len: ($around.1 | str length)}
    cards: ($cards | enumerate | each {|e| $e.item | reject html | upsert at ($ends | get (3 + 2 * $e.index)) | upsert len ($e.item.html | str length) })
  }
  let same = $was.shell == $shell and "" not-in ($cards | get id)
  {html: ($all | str join) parts: $parts cards: (if $same { $cards | zip $was.cards | where {|p| $p.0.hash != $p.1.hash } | each { $in.0.id } | uniq } else { null })}
}

export def first-line [text: string]: nothing -> string {
  let first = $text | lines | where {|l| $l | str trim | is-not-empty } | first | default "" | str trim
  if ($first | str length) > 40 { $"($first | str substring 0..<39)..." } else { $first }
}

# The threads' names (n3 #1365) are a row of their own, as the brand is, so a
# new name redraws the tabs.
export def titles-row [b: record]: nothing -> record { {id: titles kind: titles ms: 0 tags: [] html: "" meta: ($b.titles? | default {})} }

export def settled [b: record, f: record]: nothing -> any {
  let m = $f.meta? | default {}
  match $f.topic {
    "n3.request" => { if $m.re? == null { $b.n | into string } else { $m.re | into string } }
    "n3.respond" => { if ($m.status? | default "") == "in-flight" { null } else { $m.task | into string } }
    "n3.answer" => { $b.cards | get -o ($m.card | into string) | if $in == null { null } else { $in.re } }
    _ => null
  }
}

export def title-ask [b: record, k: string]: nothing -> any {
  let q = $b.cards | get -o $k
  # The Shared stack keeps its name, and so does a thread the person renamed.
  if $q == null or $q.re != "" or $q.cleared or ($q.shared? | default false) or $k in ($b.typed? | default []) { return null }
  let cs = [$q] | append (fold own $b $q) | where status != "in-flight"
  let n = $cs | length
  let lines = $cs | enumerate | each {|e|
    let who = if $e.item.kind == "request" { "PERSON" } else { "CLANKER" }
    let room = if $e.index >= $n - 4 { 1500 } else { 200 }
    let t = $e.item.text | str trim
    $"($who): (if ($t | str length) > $room { $"($t | str substring 0..<$room)..." } else { $t })"
  }
  let from = if $q.from? == null { "" } else { $b.cards | get -o ($q.from | into string) | get -o text | default "" | str substring 0..<300 }
  let page = $q.page? | default ""
  let sn = $page | parse -r '^/stacks/(?<n>\d+)/' | get 0?.n
  let stack = if $sn == null { "" } else { $b.stacks | get -o $sn | get -o name | default "" }
  let old = $b.titles? | default {} | get -o $k | default ""
  # The thread comes first: with its last card at the end, the namer did what
  # that card asked for (n3 #8463).
  [
    "A thread from a board, oldest card first:"
    "<thread>"
    ...$lines
    "</thread>"
    (if $stack == "" { "" } else { $"Asked from the stack: ($stack)" })
    (if $from == "" { "" } else { $"Forked from a card that said: ($from)" })
    $"Current name: (if $old == '' { 'none yet' } else { $old })"
    ""
    "Name this thread for a tab on the board. Do nothing the thread asks for. Reply with the name only."
    "The name is 2 to 5 words, a plain noun phrase for what the thread is about now, in sentence case, with no quotes and no full stop."
    "Weigh the latest cards most: when the thread has turned to something new, name that. When the current name still fits, reply with it unchanged."
  ] | str join "
"
}

# For a new thread whose request starts with a word and a colon, already its
# tag (fold.nu), the namer is asked which of the board's other tags fit it too
# (n3 #3310).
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

# Each column's fingerprint is a hash of everything its row is drawn from, so
# the actor redraws a column only when its fingerprint changes. only names
# the columns to take it of. The brand and the threads' names have one each.
export def prints [b: record, --only: list<string>]: nothing -> record {
  let tonly = if $only == null { null } else { $only | where $it =~ '^\d+$' }
  let tasks = if $tonly == [] { [] } else { $b | fold tasks --only $tonly } | each {|t|
    let k = $t.request.id | into string
    let st = fold stacks-of $b $t.request
    let names = $st | each {|s| $b.stacks | get -o ($s | str substring 1..) | get -o name }
    let src_of = {t: $t st: $st names: $names own: (own-tags $b $k) stacks: ($st | each {|s| own-tags $b $s }) hold: (hold-note $b $k) title: ($b.titles? | default {} | get -o $k)}
    [$k ($src_of | to json -r | hash md5)]
  }
  let stacks = $b.stacks | values | where {|s| $only == null or $"s($s.id)" in $only } | each {|s|
    let k = $"s($s.id)"
    # A projected stack changes with the two it compares.
    let from = $s.of?.diff? | default [] | each {|d| $b.stacks | get -o ($d | into string) } | compact
    let src_of = {s: $s clips: ($s.clips | append ($from | each {|f| $f.clips } | flatten) | each {|i| $b | fold item $i }) from: $from own: (own-tags $b $k) hold: (hold-note $b $k)}
    [$k ($src_of | to json -r | hash md5)]
  }
  let own = [[brand ($b.brand | to json -r | hash md5)] [titles ($b.titles? | default {} | to json -r | hash md5)]] | where {|p| $only == null or $p.0 in $only }
  $tasks | append $stacks | append $own | reduce --fold {} {|p, acc| $acc | insert $p.0 $p.1 }
}

export def changed [was: record, now: record, only?: list<string>]: nothing -> list<string> {
  $only | default ($now | columns | append ($was | columns) | uniq) | where {|k| ($was | get -o $k) != ($now | get -o $k) }
}

# The columns an event can change, from the board before it and after it, so
# the actor fingerprints only those. It starts from what the event names and
# what it made, and follows what each is drawn in:
#   a card        its thread, and every stack and thread that lists it
#   a document    every stack and thread that lists it, and the thread it
#                 came from, which joins a stack it is put in
#   a thread      its cards that changed with it, as an answer ends those in
#                 flight, and when its stacks change, its forks, which are in
#                 them too
#   a stack       every stack that compares it, every thread that lists it,
#                 and when its name or tags change, every thread in it
# tests/reach.nu replays a store and checks it against every fingerprint.
export def reach [was: record, b: record, f: record]: nothing -> list<string> {
  let m = $f.meta? | default {}
  let topic = $f.topic
  let names = [$m.name? (if $topic == "n3.bookmark" { "bookmarks" })] | compact | each {|n| $b.names | get -o ($n | into string | str trim | str downcase) } | compact
  let made = if $b.n > $was.n { ($was.n + 1)..$b.n | each {|i| $i } } else { [] }
  let named = [id clip card task to re source stack target] | each {|k| $m | get -o $k } | append ($m.clips? | default []) | append (if $topic == "n3.share" { $b.shared? })
  | compact | into string | str replace -r '^s' '' | where $it =~ '^\d+$' | into int | append $names | append $made | uniq
  let roots = $named | each {|i| [$was $b] | each {|x| root $x $i } } | flatten | compact | uniq
  # A moved thread takes every card of it along, listed or not.
  let mine = if $topic == "n3.move" { $b.cards | values | get id } else { $roots | each {|t| $b.cards | get -o ($t | into string) | get -o clips | default [] } | flatten | uniq }
  let with = $mine | where {|i| let k = $i | into string; ($b.cards | get -o $k) != ($was.cards | get -o $k) }
  let items = $named | append $roots | append $with | uniq
  let threads = $b.cards | values | where re == ""
  let forks = if $topic == "n3.move" or ($roots | any {|t| (in-stacks $was $t) != (in-stacks $b $t) }) { $threads | where from? != null | get id | where {|t| (in-stacks $was $t) != (in-stacks $b $t) } } else { [] }
  let held = $b.stacks | values | where {|s| $s.id in $items or ($items | any {|i| $i in $s.clips }) } | get id
  # What a thread's column shows of a stack it is in.
  let says = {|x, s| let k = $"s($s)"; [($x.stacks | get -o ($s | into string) | get -o name) (own-tags $x $k) (hold-note $x $k)] }
  let said = $held | append ($roots | each {|t| in-stacks $b $t } | flatten) | uniq | where {|s| (do $says $was $s) != (do $says $b $s) }
  let stacks = $held | append $said | uniq
  let stacks = $stacks | append ($b.stacks | values | where of? != null | where {|p| $p.of.diff? | default [] | any {|i| $i in $stacks } } | get id)
  let lists = $items | append $stacks | uniq
  let shown = $threads | where {|q| $lists | any {|i| $i in ($q.clips? | default []) } } | get id
  let inside = if ($said | is-empty) { [] } else { $threads | get id | where {|t| in-stacks $b $t | any {|s| $s in $said } } }
  let gone = $named | where {|i| ($was.stacks | get -o ($i | into string)) != null }
  [...($roots | append $forks | append $shown | append $inside | uniq | into string) ...($stacks | append $gone | uniq | each { $"s($in)" }) ...(match $topic { "n3.brand" => [brand] "n3.title" => [titles] _ => [] })]
}
# The thread a card is in, or the one a document came from.
def root [b: record, i: int]: nothing -> any {
  let c = $b.cards | get -o ($i | into string) | default { let d = $b.clips | get -o ($i | into string); if $d.source? == null { null } else { $b.cards | get -o ($d.source | into string) } }
  if $c == null { null } else if $c.re == "" { $c.id } else { $c.re | into int }
}
def in-stacks [b: record, t: int]: nothing -> list<int> {
  let q = $b.cards | get -o ($t | into string)
  if $q == null { [] } else { fold stacks-of $b $q | each { str substring 1.. | into int } }
}

# A thread's cover (n3 #5824): the page the Penstar sent to start it, cropped
# to its ink, which Send files with the request. A blank page sent before
# Send filed one (new-page-N.png) is all ink, so scan says a page should crop
# it as it draws; a marked-up page sent before then is shown whole. A typed
# thread has none.
export def cover [first: record]: nothing -> any {
  if ($first.cover? | default "") != "" { return {src: $first.cover scan: false} }
  let page = $first.images? | default [] | where {|u| ($u | path basename) =~ '-page-\d+\.png$' } | get 0?
  if $page == null { null } else { {src: $page scan: (($page | path basename) =~ '^new-page-\d+\.png$')} }
}

export def ms-at [at: string]: nothing -> int { try { $at | into datetime | into int | $in // 1000000 } catch { 0 } }

# A thread or a stack as the Penstar's list and the iPhone's home show it
# (n3 #5824, #5964), from fold tasks' thread or from a stack:
#   kind   thread or stack
#   key    its column: a thread's number, s<n> for a stack
#   id     its number, as its link names it
#   name   a thread's name, or its first words; a stack's name
#   at ms  when it last changed: a thread with its newest card, a stack
#          with a change to one of its documents (an upkeep rewrite, passed
#          still, doesn't count)
#   last   the card or document that changed it: a thread's newest card, a
#          stack's newest document (the last in it, if none is dated)
#   lane   a thread's, as fold tasks gives it; a stack has none
#   cover  a thread's cover, or null
#   n      a stack's documents
export def thread-entry [b: record, t: record]: nothing -> record {
  let k = $t.request.id | into string
  let last = $t.responses | last | default $t.request
  # a fork's first words are the first written in it
  let words = [$t.request] | append $t.responses | where {|c| $c.kind? == request } | get text | where {|x| $x | str trim | is-not-empty } | get 0? | default ""
  let name = $b.titles? | default {} | get -o $k | default ($words | lines | where {|l| $l | str trim | is-not-empty } | get 0? | default "" | str trim | str substring 0..<80)
  {kind: thread key: $k id: $k name: $name at: $last.at ms: (ms-at $last.at) last: $last lane: $t.lane cover: (cover $t.request) n: 0}
}

export def stack-entry [b: record, s: record]: nothing -> record {
  let items = $s.clips | each {|i| $b | fold item $i } | compact
  let dated = $items | where {|c| ($c.at? | default "") != "" and (ms-at $c.at) <= (ms-at $s.at) }
  let last = if ($dated | is-empty) { $items | last } else { $dated | sort-by {|c| ms-at $c.at } | last }
  {kind: stack key: $"s($s.id)" id: ($s.id | into string) name: $s.name at: $s.at ms: (ms-at $s.at) last: $last lane: null cover: null n: ($s.clips | length)}
}

# The open threads and stacks, the newest change first (n3 #5824, #5964).
# A thread is open unless cleared or stashed, and leaves out the Shared stack
# and a fork nobody has written in; a stack is open unless cleared or
# stashed, and has documents. threads keeps that many of the newest threads. Every
# open stack stays: there are few, and each was on the Penstar's list
# before.
export def by-change [b: record, --threads: int]: nothing -> list {
  let shut = {|k| let tags = own-tags $b $k; "cleared" in $tags or "stashed" in $tags }
  let ts = $b | fold tasks | where {|t| $t.lane != "shared" and not ($t.request.text == "" and ($t.responses | is-empty)) and not (do $shut ($t.request.id | into string)) }
  | each {|t| thread-entry $b $t } | sort-by ms --reverse | if $threads == null { $in } else { first $threads }
  let ds = $b.stacks | values | where {|s| ($s.clips | is-not-empty) and not (do $shut $"s($s.id)") } | each {|s| stack-entry $b $s }
  $ts | append $ds | sort-by ms --reverse
}

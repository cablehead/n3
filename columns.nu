# The board's columns as rows (n3 #791): one per thread and per document,
# each its HTML and what a page needs to filter, order and count it. The
# columns actor (actors/columns.nu) keeps them in SQLite, in n3_cols, and
# redraws only those an event changed; /design draws its made-up boards
# with the same rows.
use fold.nu
use view.nu

# Tags (n3 #541): a thread's or document's own, plus cleared for a cleared
# thread, which was there before tags
export def own-tags [b: record, k: string]: nothing -> list {
  let own = $b.tags? | default {} | get -o $k | default []
  let was = if ($b.cards | get -o $k | get -o cleared | default false) { ["cleared"] } else { [] }
  $own | append $was | uniq
}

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
  # hold, so focus is the filter with that id in it (n3 #633)
  $own | append $any | append $every | append $t.stacks | uniq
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
  let ts = if $tonly == null { $b | view threads --all } else if ($tonly | is-empty) { [] } else { $b | view threads --all --only $tonly }
  let stacks = $ss | each {|s|
    let k = $"s($s.id)"
    let s = $s | insert tags (own-tags $b $k) | insert hold (hold-note $b $k)
    {id: $k kind: stack ms: $s.ms tags: ($s.tags | append $k) html: ({col: {kind: stack ms: $s.ms s: $s}} | .mj render $col_tpl)
     meta: {name: $s.name short: ($s.name | parse -r '^(?<p>\S+ #\d+)\s' | get 0?.p | default $s.name)}}
  }
  let threads = $ts | each {|t|
    let k = $t.request.id | into string
    let t = $t | insert tags (own-tags $b $k) | insert reach (thread-tags $b $t) | insert hold (hold-note $b $k)
    {id: $k kind: task ms: $t.since_ms tags: $t.reach html: ({col: {kind: task ms: $t.since_ms t: $t}} | .mj render $col_tpl)
     meta: {lane: $t.lane cleared: $t.request.cleared stacks: $t.stacks}}
  }
  $stacks | append $threads
}

# Each column's fingerprint: a hash of everything its row is drawn from, so
# the actor redraws a column only when its fingerprint changes.
export def prints [b: record]: nothing -> record {
  let tasks = $b | fold tasks | each {|t|
    let k = $t.request.id | into string
    let st = view stacks-of $b $t.request
    # a fork shows the cards of the thread it came from
    let src = if $t.request.from? == null { null } else { $b.cards | get -o ($t.request.from | into string) }
    let root = if $src == null { "" } else if $src.re == "" { $src.id | into string } else { $src.re }
    let from = if $root == "" { [] } else { $b.cards | values | where {|c| ($c.id | into string) == $root or $c.re == $root } }
    let names = $st | each {|s| $b.stacks | get -o ($s | str substring 1..) | get -o name }
    let src_of = {t: $t st: $st names: $names own: (own-tags $b $k) docs: ($st | each {|s| own-tags $b $s }) hold: (hold-note $b $k) from: $from}
    [$k ($src_of | to json -r | hash md5)]
  }
  let stacks = $b.stacks | values | each {|s|
    let k = $"s($s.id)"
    let src_of = {s: $s clips: ($s.clips | each {|i| $b.clips | get -o ($i | into string) }) own: (own-tags $b $k) hold: (hold-note $b $k)}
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

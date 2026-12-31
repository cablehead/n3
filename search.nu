# Search for the whole board (n3 #4258). Find stack, the iPhone's home and
# clanker search all call find, below. The columns actor calls index each
# time it redraws a column, so the index is always current.
use columns.nu
use fold.nu
use meaning.nu
use view.nu

# A thread or stack changed this many days ago ranks as it matches.
# Newer ones rank higher, and older ones lower.
const RECENT = 7

# Puts the board's words in a SQLite full-text table kept in memory,
# n3_search unless a table is named. Each card is a row, and so is each
# stack's name, each document, and each earlier version of a document among its
# last 20: a document a script rewrites every minute has thousands (n3 #5600). A row has
# four fields:
#   col     the thread ("4183") or stack ("s3313") it belongs to
#   target  the same, or for an earlier version "s3313@4260.2" (document 4260,
#           version 2), and "s3313!4260.2" when the stack dropped the document
#   title   "#4183 " and the request's first line, or "Stack " and its name
#   body    the words searched
# Given ids, it redoes only those threads and stacks. Given none, it
# builds the whole table again.
export def index [b: record, ids?: list<string>, --table: string = "n3_search"]: nothing -> nothing {
  if $ids == null {
    try { stor open | query db $"DROP TABLE ($table)" | ignore } catch { null }
    stor open | query db $"CREATE VIRTUAL TABLE ($table) USING fts5\(col UNINDEXED, target UNINDEXED, title UNINDEXED, body\)" | ignore
  } else {
    for id in $ids { stor open | query db $"DELETE FROM ($table) WHERE col = ?" -p [$id] | ignore }
  }
  let want = {|id| $ids == null or $id in $ids }
  # A thread is found by what its list holds (n3 #7081), less what a fork
  # copied, which is found in the thread it came from.
  for q in ($b.cards | values | where re == "" | where {|q| do $want ($q.id | into string) }) {
    let t = {id: ($q.id | into string) cards: (fold listed $b $q | skip until {|c| $c.id == $q.id })}
    let title = $"#($t.id) ($q.text | lines | get 0? | default '' | str substring 0..<80)"
    # its fold among them (n3 #6731), and no other document, as those are
    # found in their stacks
    for c in ($t.cards | where {|c| $c.kind? != null or $c.id == $q.fold?.clip? }) { put $table $t.id $t.id $title (words $c) }
  }
  # each stack's name, its documents, their earlier versions, and every
  # version of a document it dropped (n3 #1173)
  for st in ($b.stacks | values | where {|st| do $want $"s($st.id)" }) {
    let d = $"s($st.id)"
    let title = $"Stack ($st.name)"
    put $table $d $d $title $st.name
    for i in $st.clips {
      let c = $b.clips | get -o ($i | into string)
      if $c != null { put $table $d $d $title (words $c) }
    }
    let kept = $st.clips | each {|i| {i: $i mark: "@" old: true} }
    let gone = $st.dropped? | default [] | each {|i| {i: $i mark: "!" old: false} }
    for k in ($kept | append $gone) {
      let c = $b.clips | get -o ($k.i | into string)
      if $c == null { continue }
      let vs = $c.versions? | default [] | enumerate | last 20
      let vs = if $k.old { $vs | drop 1 } else { $vs }
      for v in $vs { put $table $d $"($d)($k.mark)($c.id).($v.index + 1)" $title (words $v.item) }
    }
  }
}
# A document's or a version's words: its own, on /design's made-up boards, where
# no store holds them, or else from the store.
def words [c: record]: nothing -> string { if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string } }
def put [table: string, col: string, target: string, title: string, body: string] {
  stor open | query db $"INSERT INTO ($table) VALUES \(?, ?, ?, ?\)" -p [$col $target $title $body] | ignore
}

# Keeps the live board's index in step with its drawn columns, for
# actors/search.nu. prints has the fingerprint each column was drawn at, null
# for one that is gone. A column's fingerprint in n3_found is written last, so
# one stopped halfway is indexed again.
export def follow [b: record, prints: record]: nothing -> nothing {
  let ids = $prints | columns
  for id in $ids { stor open | query db "DELETE FROM n3_found WHERE id = ?" -p [$id] | ignore }
  index $b $ids
  for id in $ids { let p = $prints | get $id; if $p != null { stor open | query db "INSERT INTO n3_found VALUES (?, ?)" -p [$id $p] | ignore } }
}
# Indexes every column n3_found has at another fingerprint than n3_cols does.
# With no columns drawn yet, it does nothing. A fingerprint begins with a hash
# of the code (actors/columns.nu), and an index made by other code is made over.
export def sync [b: record]: nothing -> nothing {
  let of = {|t| try { stor open | query db $"SELECT id, print FROM ($t)" | reduce --fold {} {|r, acc| $acc | insert $r.id $r.print } } catch { null } }
  let drawn = do $of n3_cols
  if ($drawn | is-empty) { return }
  let code = $drawn | values | first | str substring 0..<32
  let found = do $of n3_found
  if $found == null or ($found | values | any {|p| not ($p | str starts-with $code) }) {
    stor open | query db "DROP TABLE IF EXISTS n3_found" | ignore
    stor open | query db "CREATE TABLE n3_found (id TEXT PRIMARY KEY, print TEXT)" | ignore
    index $b
    for r in ($drawn | transpose id print) { stor open | query db "INSERT INTO n3_found VALUES (?, ?)" -p [$r.id $r.print] | ignore }
  } else {
    let ids = columns changed $found $drawn
    if ($ids | is-not-empty) { follow $b ($ids | reduce --fold {} {|id, acc| $acc | insert $id ($drawn | get -o $id) }) }
  }
}

# How many places down a list a result's weight halves (rank fusion).
const RANK = 60

# Finds the threads and stacks with a card or document holding every word,
# and those that mean nearly the same (meaning.nu), where this host can. Each
# list has its own order, and a result weighs 1 / (RANK + its place) in each
# list it is in, so one found both ways comes before one found once.
# A word needs two letters or more, and matches the start of a word, so
# "drag" finds "dragon". Given f, a filter as serve.nu's filter-of reads it,
# it finds only what that filter shows, or with --hidden, only what it hides.
# It answers at most 20, each with its best passage, best first. SQLite's
# match score (bm25) is weighed by how recently each changed (n3 #4188):
# 1.5 for now, 1 for a week ago, 0.5 for long ago.
# A stack found only in an earlier version of a document, or in a document it
# dropped, says which document and which version.
# Given a table and cols (each column's ms and tags by id), it searches
# those instead of the live board's.
export def find [q: string, --f: any, --hidden, --table: string = "n3_search", --cols: any]: nothing -> list<record> {
  let words = $q | parse -r '(?<w>[\p{L}\p{N}]{2,})' | get w
  if ($words | is-empty) { return [] }
  let live = $table == "n3_search"
  let fts = $words | each {|w| $'"($w)"*' } | str join " "
  let rows = if $cols != null { $cols } else { try { stor open | query db "SELECT id, ms, tags FROM n3_cols" } catch { [] } | reduce --fold {} {|r, acc| $acc | insert $r.id {ms: $r.ms tags: ($r.tags | from json)} } }
  let now = (date now | into int) // 1_000_000
  let hits = try { stor open | query db $"SELECT col, target, title, snippet\(($table), 3, '', '', '...', 12\) AS snip, bm25\(($table)\) AS rank FROM ($table) WHERE ($table) MATCH ? ORDER BY rank LIMIT 1000" -p [$fts] } catch { [] }
  let shown = {|col| $f == null or (($rows | get -o $col) != null and (columns fits ($rows | get $col).tags $f) != $hidden) }
  let found = $hits
  | where {|r| do $shown $r.col }
  | update rank {|r| let ms = $rows | get -o $r.col | get -o ms | default 0; $r.rank * (0.5 + 2 ** (-1 * ($now - $ms) / 86_400_000 / $RECENT)) }
  | sort-by rank
  # A stack can give two results (n3 #1177). The first is its text: as
  # it is now if the words are there, or else the newest earlier version
  # that has them. The second is the best document it dropped that matches.
  | insert kind {|r| if ($r.target | str contains "!") { "!" } else { "" } }
  | insert key {|r| $"($r.col)($r.kind)" }
  | group-by --to-table key | first 20
  | each {|g|
    let top = $g.items.0
    let tags = $rows | get -o $top.col | get -o tags | default []
    # When it last changed, which the menu shows beside it (n3 #838).
    let ms = $rows | get -o $top.col | get -o ms | default 0
    let ago = if $ms > 0 { view ago-text $ms } else { "" }
    let now = $g.items | where target == $top.col | get 0?
    if not ($top.col | str starts-with "s") {
      return {target: $top.col title: $top.title snippet: ($top.snip | str replace -a "\n" " ") gone: ("cleared" in $tags) ago: $ago}
    }
    let base = {target: $top.col snippet: (($now | default $top).snip | str replace -a "\n" " ") gone: ("stashed" in $tags) ago: $ago}
    if $now != null { return ($base | insert title $top.title) }
    let old = $g.items | each {|r| $r.target | parse -r '^s\d+(?<m>[@!])(?<c>\d+)\.(?<v>\d+)$' | get 0 | merge {snip: $r.snip} }
    let pick = if $top.kind == "!" { let c = $old.0.c; $old | where c == $c | sort-by {|x| $x.v | into int } | last } else { $old | sort-by {|x| $x.v | into int } | last }
    let was = if $pick.m == "!" { ", in a dropped document" } else { ", words since removed" }
    $base | merge {title: $"($top.title)($was)" snippet: ($pick.snip | str replace -a "\n" " ") clip: ($pick.c | into int) version: ($pick.v | into int) dropped: ($pick.m == "!")}
  }
  if not $live { return $found }
  let near = meaning near $q | where {|n| ($rows | get -o $n.col) != null and (do $shown $n.col) }
  let titles = $near | where col not-in ($found | get target) | each {|n| {target: $n.col, title: (titled $n.col $table), snippet: ($n.text | split row -r '\s+' | first 12 | str join " "), gone: (["cleared" "stashed"] | any {|t| $t in ($rows | get $n.col).tags }), ago: (view ago-text ($rows | get $n.col).ms)} }
  let places = [($found | get target) ($near | get col)] | each { enumerate | reduce --fold {} {|p, acc| $acc | upsert $p.item (1 / ($RANK + $p.index + 1)) } }
  $found | append $titles | sort-by -r {|r| $places | each { get -o $r.target | default 0 } | math sum } | first 20
}

# A thread's or a stack's title, as the index has it.
def titled [col: string, table: string]: nothing -> string {
  stor open | query db $"SELECT title FROM ($table) WHERE col = ? LIMIT 1" -p [$col] | get 0?.title | default $col
}

# Searches a board that isn't the live one, such as one of /design's made-up
# boards. It indexes the board in a table of its own, searches it, and drops
# the table, so the live index is never touched.
export def find-in [b: record, q: string]: nothing -> list<record> {
  let t = $"n3_search_(random chars --length 12 | str downcase)"
  index $b --table $t
  let found = find $q --table $t --cols {}
  stor open | query db $"DROP TABLE ($t)" | ignore
  $found
}

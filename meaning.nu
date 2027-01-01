# Search by meaning (n3 #2862), where this host has n3-vec and its model
# (clanker.nu settings; docs/running.md, Search by meaning). n3-vec holds a vector for
# each passage of the board and answers on a socket in N3_LOCAL. A board
# without it searches by words alone.

def socket []: nothing -> string { $env.N3_LOCAL? | default "" | path join vec.sock }
export def on []: nothing -> bool { ([$env.N3_VEC? $env.N3_VEC_MODEL? $env.N3_LOCAL?] | all { is-not-empty }) }

# Runs n3-vec for as long as the board runs, and gives it the texts of each
# column search indexes again (actors/search.nu), all of them first.
export def follow [] {
  # Without n3-vec it waits all the same: a service that returns is started
  # again each second, and each start is a frame in the store.
  if not (on) { .cat --follow --new -T n3.found | ignore; return }
  .cat --follow --new -T n3.found
  | each {|f| if $f.topic == "n3.found" and not ($f.meta.all? | default false) { {cols: (texts $f.meta.ids)} } else { {all: true cols: (texts)} } }
  | where {|c| $c.cols | is-not-empty }
  # each line with its own end: joined by "\n", a line ends only as the next comes
  | each { $"($in | to json -r)\n" }
  | str join
  | ^$env.N3_VEC $env.N3_VEC_MODEL (socket) ($env.N3_LOCAL | path join vectors)
}

# Each column's texts, by its id, each with its title as its first line. They
# are the words search keeps, less old versions and diffs. A column that is
# gone has none.
def texts [ids?: list<string>]: nothing -> record {
  let some = if $ids == null { "" } else { $"AND col IN \(($ids | each { '?' } | str join ', '))" }
  let rows = try { stor open | query db $"SELECT col, title, body FROM n3_search WHERE target = col AND body NOT LIKE '```diff%' ($some)" -p ($ids | default []) } catch { return {} }
  let none = $ids | default [] | where $it not-in [brand titles] | reduce --fold {} {|id, acc| $acc | insert $id [] }
  $rows | group-by col | items {|col, r| {$col: ($r | each {|t| $"($t.title | str replace -r '^#\d+ ' '')\n($t.body)" })} } | reduce --fold $none {|c, acc| $acc | merge $c }
}

# The threads and stacks that mean most nearly what q says, best first, each
# with the passage that does: [{col, score, text}]. None while n3-vec is
# starting, or without it.
export def near [q: string]: nothing -> list<record> {
  if not (on) { return [] }
  try { http get --unix-socket (socket) --max-time 2sec $"http://localhost/find?q=($q | url encode --all)" | from json } catch { [] }
}

# The keep actor (n3 #4403) keeps the fold for whoever starts later. It holds
# it, as of the last event, in the one row of the in-memory table n3_board,
# which the server's routes read (n3 #2824; fold.nu board folds the events
# since). It saves the whole in-memory SQLite, with the drawn columns
# (actors/columns.nu) and search's index (actors/search.nu), as a snapshot
# every actor starts from (n3 #3776): once those two agree on every column,
# when anything changed since the last one, and at most once a minute.
# serve.nu fills in N3_DIR.
use N3_DIR/fold.nu
let kept = fold kept
{
  start: ($kept.at? | default "first")
  pulse: 2000
  # saved is the event and the fingerprints the snapshot on disk ends at
  initial: {
    b: ($kept.b? | default (fold empty)) at: $kept.at? live: false when: null
    saved: (if $kept == null { null } else { try { {at: $kept.at prints: (open (fold snapshot) | fold agreed)} } catch { null } })
    snap: (fold snapshot) fold_v: (fold version)
  }
  run: {|frame, s|
    # A replayed event is only folded. This comes before the closure below,
    # which holds the state: with a second holder, each fold copies the board.
    let takes = fold takes $frame.topic
    if $takes and not $s.live { return {next: ($s | update b { fold step $frame } | update at $frame.id)} }
    # A write can meet the snapshot as actors/columns.nu loads it. The next
    # pulse finds the row behind, and writes it again.
    let put = {|b, at|
      try {
        stor open | query db "CREATE TABLE IF NOT EXISTS n3_board (one INTEGER PRIMARY KEY, at TEXT, b TEXT, fold TEXT)" | ignore
        stor open | query db "INSERT OR REPLACE INTO n3_board (one, at, b, fold) VALUES (1, ?, ?, ?)" -p [$at ($b | to json -r) $s.fold_v] | ignore
      } catch { null }
    }
    # A start with nothing new since its snapshot counts as just saved.
    if $frame.topic == "xs.threshold" { return {next: ($s | merge {live: true when: (if $s.saved != null and $s.saved.at == $s.at { date now })})} }
    if $takes {
      let b = $s.b | fold step $frame
      do $put $b $frame.id
      return {next: ($s | merge {b: $b at: $frame.id})}
    }
    if $frame.topic != "xs.pulse" or not $s.live or $s.at == null { return {next: $s} }
    if (try { stor open | query db "SELECT at FROM n3_board" | get 0.at } catch { null }) != $s.at { do $put $s.b $s.at }
    if $s.snap == null or ($s.when != null and (date now) - $s.when < 1min) { return {next: $s} }
    let now = {at: $s.at prints: (try { stor open | fold agreed } catch { null })}
    if $now.prints == null or $now == $s.saved { return {next: $s} }
    # It is written beside its file and moved over it, so a start never reads
    # one half written. A save that fails is tried again.
    try {
      mkdir ($s.snap | path dirname)
      let tmp = $"($s.snap).tmp"
      rm -f $tmp
      stor export --file-name $tmp | ignore
      mv -f $tmp $s.snap
      {next: ($s | merge {saved: $now when: (date now)})}
    } catch { {next: $s} }
  }
}

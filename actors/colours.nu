# The colours actor (n3 #3216) colours each diff on the board once. It follows
# actors/columns.nu: an n3.cols frame names the columns just drawn, and any diff
# in them it hasn't coloured (rows.nu) goes in the store as an n3.rows frame,
# {diff, v}, diff the hash of its text, its rows the content. The table n3_rows
# has where each is, for the cards sent after (rows.nu drawn). It then
# announces the cards they are in with an n3.cols frame of its own, marked
# coloured, which a page follows as any other. serve.nu fills in N3_DIR.
use N3_DIR/rows.nu
use N3_DIR/columns.nu
# A change to how rows.nu or the plugin draws rows takes another number, and
# every diff is coloured again.
const DRAWN = 1
{
  start: "first"
  initial: {v: $DRAWN live: false made: false}
  run: {|frame, s|
    if $frame.topic not-in ["n3.rows" "n3.cols" "xs.threshold"] { return {next: $s} }
    # xs.threshold has no meta
    let m = $frame.meta? | default {}
    if not $s.made {
      stor open | query db "DROP TABLE IF EXISTS n3_rows" | ignore
      stor open | query db "CREATE TABLE n3_rows (id TEXT PRIMARY KEY, cas TEXT)" | ignore
    }
    let s = $s | update made true
    let keep = {|id, cas| stor open | query db "INSERT OR REPLACE INTO n3_rows VALUES (?, ?)" -p [$id $cas] | ignore }
    if $frame.topic == "n3.rows" {
      if $m.v == $s.v { do $keep $m.diff $frame.hash }
      return {next: $s}
    }
    let s = if $frame.topic == "xs.threshold" { $s | update live true } else { $s }
    if not $s.live or ($m.coloured? | default false) or not (rows on) { return {next: $s} }
    let all = $frame.topic == "xs.threshold" or ($m.all? | default false)
    # before the first columns are drawn there is no n3_cols, and the frame
    # that says they are comes after
    let ids = if $all { try { stor open | query db "SELECT id FROM n3_cols WHERE kind IN ('task', 'stack') AND html LIKE '%<figure class=\"diff\"%' ORDER BY ms DESC" | get id } catch { [] } } else { $m.ids? | default [] }
    # what this step coloured: a diff can stand in several cards
    mut fresh = []
    for col in $ids {
      let row = stor open | query db "SELECT html, parts FROM n3_cols WHERE id = ?" -p [$col] | get 0?
      if $row == null or '<figure class="diff"' not-in $row.html { continue }
      let cut = columns cutter $row.html
      let few = $m.cards? | default {} | get -o $col
      mut done = []
      for c in ($row.parts | from json | get cards | where {|c| $few == null or $c.id in $few }) {
        let diffs = do $cut $c | rows diffs
        for d in $diffs {
          if (stor open | query db "SELECT 1 FROM n3_rows WHERE id = ?" -p [$d.id] | is-not-empty) { continue }
          let html = try { rows draw $d.diff --quiet=$d.quiet } catch { null }
          if $html != null {
            $html | .append n3.rows --meta {diff: $d.id v: $s.v} | ignore
            $fresh = $fresh | append $d.id
          }
          # an actor's append answers nothing, so the content's hash is worked
          # out; a diff that stays plain isn't tried again while the board runs
          do $keep $d.id (if $html == null { "" } else { $"sha256-($html | hash sha256 --binary | encode base64)" })
        }
        let now = $fresh
        if ($diffs.id? | default [] | any {|i| $i in $now }) { $done = $done | append $c.id }
      }
      if ($done | is-not-empty) { .append n3.cols --ttl ephemeral --meta {ids: [$col] cards: {$col: $done} coloured: true} | ignore }
    }
    {next: $s}
  }
}

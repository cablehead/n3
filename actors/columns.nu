# The columns actor (n3 #791) keeps every column of the board drawn, in the
# in-memory SQLite table n3_cols, so a page never folds the store or draws the
# whole board itself. Once live (xs.threshold), it draws every column that
# isn't yet as its fingerprint says, and keeps what each is drawn from. After
# each event it fingerprints the columns drawn from something the event changed
# (columns.nu stale) and redraws those whose fingerprint changed, drawing only
# their cards that changed. It announces them
# with an ephemeral n3.cols frame, {ids, cards, prints} or {all: true}: cards
# has, by column, the ids of the cards that changed, for each column where only
# they and the head did, and prints each column's fingerprint, null for one that
# is gone.
#
# That frame is where the work splits (n3 #4403). /sse follows it to send each
# open page just those columns, and actors/search.nu to index them.
# actors/keep.nu follows the events themselves, and keeps the fold. xs sends a
# frame once the step that appended it is done, so a page waits for all this
# step does: what a page doesn't need belongs in a follower, not here.
#
# serve.nu fills in N3_DIR.
use N3_DIR/fold.nu
use N3_DIR/view.nu
use N3_DIR/columns.nu
use N3_DIR/markdown.nu [drawer]
# A row's fingerprint begins with a hash of the drawing code, so a change to
# that draws every column again, as does another version of what draws the
# diagrams. Documents are drawn by the renders in types/
# and local/types/.
let draw_v = [fold.nu columns.nu view.nu area.nu squarify.nu markdown.nu diff.nu search.nu actors/columns.nu templates/column.html templates/doc_card.html templates/cards.html] | each {|f| open --raw ("N3_DIR" | path join $f) } | append (glob "N3_DIR/{types,local/types}/**/*.nu" | sort | each {|f| open --raw $f }) | append (drawer) | str join | hash md5
# It starts from the snapshot actors/keep.nu saved, loading its tables. One
# that fails to load is treated as none: the fold starts over, and every
# column is drawn again.
let kept = fold kept
let loaded = if $kept == null { null } else { try { stor import --file-name (fold snapshot) | ignore; $kept } catch { null } }
{
  start: ($loaded.at? | default "first")
  # The closure sees none of the lets above, so what it needs is in its state.
  initial: {b: ($loaded.b? | default (fold empty)) live: false prints: {} from: {} draw_v: $draw_v}
  run: {|frame, s|
    # A replayed event is only folded. This comes before the closure below,
    # which holds the state: with a second holder, each fold copies the board.
    let takes = fold takes $frame.topic
    if $takes and not $s.live { return {next: ($s | update b { fold step $frame })} }
    # Draws the columns ids names, or every one, and answers the cards that
    # changed in each.
    let put = {|b, ids, prints|
      let t = {col: (.mj compile "N3_DIR/templates/column.html") doc: (.mj compile "N3_DIR/templates/doc_card.html")}
      let drawn = if $ids == null { columns rows $b $t.col $t.doc } else {
        let only = $ids | where $it not-in [brand titles]
        let was = $only | each {|id| stor open | query db "SELECT id, html, parts FROM n3_cols WHERE id = ?" -p [$id] } | flatten | reduce --fold {} {|r, acc| $acc | insert $r.id {html: $r.html parts: ($r.parts | from json)} }
        columns rows $b $t.col $t.doc --only $only --was $was
      }
      let rows = $drawn | append {id: brand kind: brand ms: 0 tags: [] html: ($b.brand.css? | default "") meta: ($b.brand | default {} | reject -o css)} | append (columns titles-row $b) | where {|r| $ids == null or $r.id in $ids }
      if $ids != null { for id in ($ids | where $it not-in ($rows | get id)) { stor delete --table-name n3_cols --where-clause $"id = '($id)'" | ignore } }
      # Each row is replaced in one statement, by the index on its id: deleted
      # and then inserted, it was missing from a page drawn in between, as when
      # a link opens a thread as a card lands in it (n3 #8110).
      for r in $rows { stor open | query db "INSERT OR REPLACE INTO n3_cols (id, kind, ms, tags, html, meta, parts, print) VALUES (?, ?, ?, ?, ?, ?, ?, ?)" -p [$r.id $r.kind $r.ms ($r.tags | to json -r) $r.html ($r.meta | to json -r) ($r.parts? | to json -r) $"($s.draw_v)($prints | get -o $r.id)"] | ignore }
      $drawn | where cards != null | reduce --fold {} {|r, acc| $acc | insert $r.id $r.cards }
    }
    if $frame.topic == "xs.threshold" {
      let prints = columns prints $s.b
      # The fingerprints the loaded rows were drawn at, or none when any was
      # drawn by other code.
      let was = try { stor open | query db "SELECT id, print FROM n3_cols" } catch { [] }
      if ($was | is-empty) or ($was | any {|r| not ($r.print | str starts-with $s.draw_v) }) {
        try { stor delete --table-name n3_cols | ignore } catch { null }
        stor create --table-name n3_cols --columns {id: str kind: str ms: int tags: str html: str meta: str parts: str print: str} | ignore
        stor open | query db "CREATE UNIQUE INDEX IF NOT EXISTS n3_cols_id ON n3_cols (id)" | ignore
        do $put $s.b null $prints | ignore
      } else {
        let ids = columns changed ($was | reduce --fold {} {|r, acc| $acc | insert $r.id ($r.print | str substring 32..) }) $prints
        if ($ids | is-not-empty) { do $put $s.b $ids $prints | ignore }
      }
      .append n3.cols --ttl ephemeral --meta {all: true} | ignore
      for q in ($s.b.cards | values | where re == "" | where {|q| ($s.b.titles? | default {} | get -o ($q.id | into string)) == null }) {
        let k = $q.id | into string
        let ask = try { columns title-ask $s.b $k } catch { null }
        if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ""} | ignore }
      }
      return {next: ($s | merge {live: true prints: $prints from: (columns uses $s.b)})}
    }
    if not $takes { return {next: $s} }
    let b = $s.b | fold step $frame
    let stale = columns stale $s.b $b $s.from
    let now = columns prints $b --only $stale
    let ids = columns changed $s.prints $now $stale
    let from = $s.from | reject -o ...$stale | merge (columns uses $b --only $stale)
    let prints = $ids | reduce --fold $s.prints {|k, acc| if ($now | get -o $k) == null { $acc | reject $k } else { $acc | upsert $k ($now | get $k) } }
    if ($ids | is-not-empty) {
      let cards = do $put $b $ids $now
      .append n3.cols --ttl ephemeral --meta {ids: $ids cards: $cards prints: ($ids | reduce --fold {} {|k, acc| let p = $now | get -o $k; $acc | insert $k (if $p == null { null } else { $"($s.draw_v)($p)" }) })} | ignore
    }
    # A thread that gets a settled card is named again (n3
    # #1365). Naming never stops the columns: an ask that fails is skipped.
    let k = try { columns settled $b $frame } catch { null }
    let ask = if $k == null { null } else { try { columns title-ask $b $k } catch { null } }
    if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ($b.titles? | default {} | get -o $k | default "")} | ignore }
    # A new thread tagged by its first word is offered the board's other tags
    # (n3 #3310).
    let t = if $frame.topic == "n3.request" and $frame.meta.re? == null { try { columns tags-ask $b $k } catch { null } } else { null }
    if $t != null { $t.ask | .append n3.tags.want --ttl ephemeral --meta {task: $k tags: $t.tags} | ignore }
    {next: ($s | merge {b: $b prints: $prints from: $from})}
  }
}

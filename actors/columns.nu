# The columns actor (n3 #791): keeps every column of the board drawn, in
# the in-memory SQLite table n3_cols (columns.nu says what a row holds),
# so a page never folds the store or draws the whole board itself.
#
# It reads the store from the start, folding each frame as /sse used to.
# Once live (xs.threshold), it draws every column, then after each event
# redraws only the columns whose fingerprint changed, and announces them
# with an ephemeral n3.cols frame, {ids} or {all: true}, which /sse follows
# to send each open page just those columns. serve.nu fills in N3_DIR.
use N3_DIR/fold.nu
use N3_DIR/view.nu
use N3_DIR/columns.nu
{
  start: "first"
  run: {|frame, state|
    let s = $state | default {b: (fold empty) live: false prints: {}}
    let tpl = {|| {col: (.mj compile "N3_DIR/templates/column.html") doc: (.mj compile "N3_DIR/templates/doc_card.html")} }
    # write rows: each replaces the row with its id; the brand is a row too
    let put = {|b, ids|
      let t = do $tpl
      let rows = if $ids == null { columns rows $b $t.col $t.doc } else { columns rows $b $t.col $t.doc --only ($ids | where $it not-in [brand titles]) }
      let rows = $rows | append {id: brand kind: brand ms: 0 tags: [] html: ($b.brand.css? | default "") meta: ($b.brand | default {} | reject -o css)} | append (columns titles-row $b)
      for id in ($rows | get id) { stor delete --table-name n3_cols --where-clause $"id = '($id)'" | ignore }
      if $ids != null { for id in ($ids | where $it not-in ($rows | get id)) { stor delete --table-name n3_cols --where-clause $"id = '($id)'" | ignore } }
      for r in $rows { stor insert --table-name n3_cols --data-record ($r | update tags { to json -r } | update meta { to json -r }) | ignore }
    }
    let with_brand = {|b| columns prints $b | insert brand ($b.brand | to json -r | hash md5) | insert titles ($b.titles? | default {} | to json -r | hash md5) }
    if $frame.topic == "xs.threshold" {
      try { stor delete --table-name n3_cols | ignore } catch { null }
      stor create --table-name n3_cols --columns {id: str kind: str ms: int tags: str html: str meta: str} | ignore
      do $put $s.b null
      .append n3.cols --ttl ephemeral --meta {all: true} | ignore
      # and each thread in no document that has no name yet is named
      for q in ($s.b.cards | values | where re == "" | where {|q| ($s.b.titles? | default {} | get -o ($q.id | into string)) == null }) {
        let k = $q.id | into string
        let ask = try { columns title-ask $s.b $k } catch { null }
        if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ""} | ignore }
      }
      return {next: ($s | update live true | update prints (do $with_brand $s.b))}
    }
    if not ($frame.topic | str starts-with "n3.") or $frame.topic in [n3.cols n3.upload n3.title.want n3.telemetry] { return {next: $s} }
    let b = $s.b | fold step $frame
    if not $s.live { return {next: ($s | update b $b)} }
    let prints = do $with_brand $b
    let ids = columns changed $s.prints $prints
    if ($ids | is-not-empty) {
      do $put $b $ids
      .append n3.cols --ttl ephemeral --meta {ids: $ids} | ignore
    }
    # a thread in no document that got a settled card is named again, by
    # the namer actor (n3 #1365)
    # naming never stops the columns: an ask that fails is skipped
    let k = try { columns settled $b $frame } catch { null }
    let ask = if $k == null { null } else { try { columns title-ask $b $k } catch { null } }
    if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ($b.titles? | default {} | get -o $k | default "")} | ignore }
    {next: {b: $b live: true prints: $prints}}
  }
}

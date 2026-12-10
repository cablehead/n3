# The columns actor (n3 #791): keeps every column of the board drawn, in
# the in-memory SQLite table n3_cols (columns.nu says what a row holds),
# so a page never folds the store or draws the whole board itself. It also
# keeps search's index current, redoing each column it redraws (search.nu).
#
# It reads the store from the start, folding each frame as /sse used to.
# Once live (xs.threshold), it draws every column, then after each event
# redraws only the columns whose fingerprint changed, and announces them
# with an ephemeral n3.cols frame, {ids} or {all: true}, which /sse follows
# to send each open page just those columns. serve.nu fills in N3_DIR.
use N3_DIR/fold.nu
use N3_DIR/view.nu
use N3_DIR/columns.nu
use N3_DIR/search.nu
# Its fold, kept (n3 #2824): in n3_board for the server's routes, as of the
# frame it last folded, at; and, once it has read the store, in a file named
# for the store's first frame, so the next start begins from it and reads
# only the frames after at. A file from another fold.nu, or whose frame isn't
# in this store (a copy made before it), is not used.
let kept = try { "N3_DIR/local/fold" | path join $"(.cat --limit 1 | get 0.id).json" } catch { null }
let version = open --raw N3_DIR/fold.nu | hash md5
let saved = try { let k = open $kept; if $k.fold != $version { null } else { .get $k.at | ignore; $k } } catch { null }
{
  start: ($saved.at? | default "first")
  # the closure sees none of the lets above, so what it needs is in its state
  initial: {b: ($saved.b? | default (fold empty)) live: false prints: {} at: $saved.at? kept: $kept version: $version}
  run: {|frame, s|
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
      search index $s.b
      .append n3.cols --ttl ephemeral --meta {all: true} | ignore
      try { stor delete --table-name n3_board | ignore } catch { null }
      stor create --table-name n3_board --columns {at: str b: str} | ignore
      if $s.at? != null {
        stor insert --table-name n3_board --data-record {at: $s.at b: ($s.b | to json -r)} | ignore
        if $s.kept != null { try { mkdir ($s.kept | path dirname); {fold: $s.version at: $s.at b: $s.b} | to json -r | save -f $s.kept } catch { null } }
      }
      # and each thread in no document that has no name yet is named
      for q in ($s.b.cards | values | where re == "" | where {|q| ($s.b.titles? | default {} | get -o ($q.id | into string)) == null }) {
        let k = $q.id | into string
        let ask = try { columns title-ask $s.b $k } catch { null }
        if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ""} | ignore }
      }
      return {next: ($s | update live true | update prints (do $with_brand $s.b))}
    }
    if not ($frame.topic | str starts-with "n3.") or $frame.topic in [n3.cols n3.upload n3.title.want n3.tags.want n3.telemetry] { return {next: $s} }
    let b = $s.b | fold step $frame
    if not $s.live { return {next: ($s | update b $b | update at $frame.id)} }
    let row = {at: $frame.id b: ($b | to json -r)}
    if $s.at == null { stor insert --table-name n3_board --data-record $row } else { stor update --table-name n3_board --update-record $row } | ignore
    let prints = do $with_brand $b
    let ids = columns changed $s.prints $prints
    if ($ids | is-not-empty) {
      do $put $b $ids
      search index $b $ids
      .append n3.cols --ttl ephemeral --meta {ids: $ids} | ignore
    }
    # a thread in no document that got a settled card is named again, by
    # the namer actor (n3 #1365)
    # naming never stops the columns: an ask that fails is skipped
    let k = try { columns settled $b $frame } catch { null }
    let ask = if $k == null { null } else { try { columns title-ask $b $k } catch { null } }
    if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ($b.titles? | default {} | get -o $k | default "")} | ignore }
    # and a new thread tagged by its first word is offered the board's
    # other tags (n3 #3310)
    let t = if $frame.topic == "n3.request" and $frame.meta.re? == null { try { columns tags-ask $b $k } catch { null } } else { null }
    if $t != null { $t.ask | .append n3.tags.want --ttl ephemeral --meta {task: $k tags: $t.tags} | ignore }
    {next: ($s | merge {b: $b prints: $prints at: $frame.id})}
  }
}

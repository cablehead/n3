# The columns actor (n3 #791) keeps every column of the board drawn, in the
# in-memory SQLite table n3_cols, so a page never folds the store or draws the
# whole board itself. It keeps search's index current too, redoing each column
# it redraws (search.nu). Once live (xs.threshold), it draws every column,
# then after each event fingerprints the columns the event can reach
# (columns.nu reach) and redraws those whose fingerprint changed, drawing only
# their cards that changed. It announces them with an ephemeral n3.cols
# frame, {ids, cards} or {all: true}: cards has, by column, the ids of the
# cards that changed, for each column where only they and the head did.
# /sse follows that frame to send each open page just those. serve.nu
# fills in N3_DIR.
use N3_DIR/fold.nu
use N3_DIR/view.nu
use N3_DIR/columns.nu
use N3_DIR/search.nu
# Its fold is kept (n3 #2824) in n3_board for the server's routes, as of the
# frame it last folded. The whole in-memory SQLite is saved as a snapshot
# (n3 #3776), in a file named for the store's first frame: once it has read
# the store, then at most once a minute while it runs. A start loads the
# snapshot and reads only the frames after it, so it redraws only the columns
# those frames changed. A start that found no frame to fold after it, with
# the same drawing code, leaves the file as it was. A snapshot from another
# fold.nu, or whose frame isn't in this store, is not used. One from other
# drawing code keeps its fold, and every column is drawn again.
# The snapshot folder is the one the board's starter names in N3_LOCAL
# (clanker start names this host's local folder), read from the server's own
# environment as the actor starts, not filled in when it was registered. A
# copy of a store shares its first frame, and starts with the actor its
# original registered, so a folder filled in then would have the copy save
# over its original's snapshot. A board started without N3_LOCAL keeps none.
let snap = if ($env.N3_LOCAL? | is-empty) { null } else { try { $env.N3_LOCAL | path join snapshot $"(.cat --limit 1 | get 0.id).db" } catch { null } }
let fold_v = open --raw N3_DIR/fold.nu | hash md5
# Documents are drawn by the renders in types/ and local/types/, so a change
# to one draws every column again.
let draw_v = [fold.nu columns.nu view.nu area.nu squarify.nu markdown.nu diff.nu search.nu actors/columns.nu templates/column.html templates/doc_card.html templates/cards.html] | each {|f| open --raw ("N3_DIR" | path join $f) } | append (glob "N3_DIR/{types,local/types}/**/*.nu" | sort | each {|f| open --raw $f }) | str join | hash md5
let saved = try { let k = open $snap | query db "select at, fold, draw from n3_board" | get 0; if $k.fold != $fold_v { null } else { .get $k.at | ignore; $k } } catch { null }
# A snapshot that fails to load is treated as none: the fold starts over, and
# every column is drawn again.
let loaded = if $saved == null { null } else {
  try {
    stor import --file-name $snap | ignore
    if $saved.draw != $draw_v { for t in [n3_cols n3_search] { stor open | query db $"DROP TABLE IF EXISTS ($t)" | ignore } }
    let r = stor open | query db "select b, prints from n3_board" | get 0
    {at: $saved.at b: ($r.b | from json) prints: (if $saved.draw == $draw_v { $r.prints | from json } else { null })}
  } catch { null }
}
{
  start: ($loaded.at? | default "first")
  # The closure sees none of the lets above, so what it needs is in its state.
  # Its prints are null until it has columns drawn by this code.
  initial: {
    b: ($loaded.b? | default (fold empty)) live: false at: $loaded.at? prints: $loaded.prints? saved: (date now) kept: $loaded.at?
    snap: $snap fold_v: $fold_v draw_v: $draw_v
  }
  run: {|frame, s|
    let tpl = {|| {col: (.mj compile "N3_DIR/templates/column.html") doc: (.mj compile "N3_DIR/templates/doc_card.html")} }
    # Draws the columns ids names, or every one, and answers the cards that
    # changed in each.
    let put = {|b, ids|
      let t = do $tpl
      let drawn = if $ids == null { columns rows $b $t.col $t.doc } else {
        let only = $ids | where $it not-in [brand titles]
        let was = $only | each {|id| stor open | query db "SELECT id, html, parts FROM n3_cols WHERE id = ?" -p [$id] } | flatten | reduce --fold {} {|r, acc| $acc | insert $r.id {html: $r.html parts: ($r.parts | from json)} }
        columns rows $b $t.col $t.doc --only $only --was $was
      }
      let rows = $drawn | append {id: brand kind: brand ms: 0 tags: [] html: ($b.brand.css? | default "") meta: ($b.brand | default {} | reject -o css)} | append (columns titles-row $b)
      if $ids != null { for id in ($ids | where $it not-in ($rows | get id)) { stor delete --table-name n3_cols --where-clause $"id = '($id)'" | ignore } }
      # Each row is replaced in one statement, by the index on its id: deleted
      # and then inserted, it was missing from a page drawn in between, as when
      # a link opens a thread as a card lands in it (n3 #8110).
      for r in $rows { stor open | query db "INSERT OR REPLACE INTO n3_cols (id, kind, ms, tags, html, meta, parts) VALUES (?, ?, ?, ?, ?, ?, ?)" -p [$r.id $r.kind $r.ms ($r.tags | to json -r) $r.html ($r.meta | to json -r) ($r.parts? | to json -r)] | ignore }
      $drawn | where cards != null | reduce --fold {} {|r, acc| $acc | insert $r.id $r.cards }
    }
    # The fold as of the frame at, in the one row the routes read.
    let keep = {|b, at, fresh|
      let row = {at: $at b: ($b | to json -r)}
      if $fresh { stor insert --table-name n3_board --data-record ($row | merge {prints: "" fold: $s.fold_v draw: $s.draw_v}) } else { stor update --table-name n3_board --update-record $row } | ignore
    }
    # The snapshot is written beside its file and moved over it, so a start
    # never reads one half written. A save that fails never stops the columns.
    let save = {|s, prints|
      if $s.snap == null or $s.at == null { return }
      try {
        stor update --table-name n3_board --update-record {prints: ($prints | to json -r)} | ignore
        mkdir ($s.snap | path dirname)
        let tmp = $"($s.snap).tmp"
        rm -f $tmp
        stor export --file-name $tmp | ignore
        mv -f $tmp $s.snap
      } catch { null }
    }
    if $frame.topic == "xs.threshold" {
      let prints = columns prints $s.b
      if $s.prints == null {
        try { stor delete --table-name n3_cols | ignore } catch { null }
        stor create --table-name n3_cols --columns {id: str kind: str ms: int tags: str html: str meta: str parts: str} | ignore
        stor open | query db "CREATE UNIQUE INDEX IF NOT EXISTS n3_cols_id ON n3_cols (id)" | ignore
        do $put $s.b null | ignore
        search index $s.b
      } else {
        let ids = columns changed $s.prints $prints
        if ($ids | is-not-empty) { do $put $s.b $ids | ignore; search index $s.b $ids }
      }
      .append n3.cols --ttl ephemeral --meta {all: true} | ignore
      try { stor delete --table-name n3_board | ignore } catch { null }
      stor create --table-name n3_board --columns {at: str b: str prints: str fold: str draw: str} | ignore
      if $s.at? != null {
        do $keep $s.b $s.at true
        # kept is the frame the loaded snapshot ends at, and prints are null
        # when it came from other drawing code
        if $s.prints == null or $s.at != $s.kept { do $save $s $prints }
      }
      for q in ($s.b.cards | values | where re == "" | where {|q| ($s.b.titles? | default {} | get -o ($q.id | into string)) == null }) {
        let k = $q.id | into string
        let ask = try { columns title-ask $s.b $k } catch { null }
        if $ask != null { $ask | .append n3.title.want --ttl ephemeral --meta {task: $k old: ""} | ignore }
      }
      return {next: ($s | merge {live: true prints: $prints saved: (date now)})}
    }
    if not ($frame.topic | str starts-with "n3.") or $frame.topic in [n3.cols n3.upload n3.title.want n3.tags.want n3.telemetry n3.repo] or ($frame.topic | str starts-with "n3.pr.") { return {next: $s} }
    let b = $s.b | fold step $frame
    if not $s.live { return {next: ($s | update b $b | update at $frame.id)} }
    # xs sends what a step appends once the step is done, so the open pages
    # wait for all of it. A file marked viewed changes no words, so search has
    # nothing to read again, and the fold is kept with the next frame or
    # snapshot: until then a route folds the mark itself (fold.nu board). That
    # halves the wait for a mark in a big pull request (n3 #4403).
    let viewed = $frame.topic == "n3.viewed"
    if not $viewed { do $keep $b $frame.id ($s.at == null) }
    let reach = columns reach $s.b $b $frame
    let now = columns prints $b --only $reach
    let ids = columns changed $s.prints $now $reach
    let prints = $ids | reduce --fold $s.prints {|k, acc| if ($now | get -o $k) == null { $acc | reject $k } else { $acc | upsert $k ($now | get $k) } }
    if ($ids | is-not-empty) {
      let cards = do $put $b $ids
      if not $viewed { search index $b $ids }
      .append n3.cols --ttl ephemeral --meta {ids: $ids cards: $cards} | ignore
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
    let s = $s | merge {b: $b prints: $prints at: $frame.id}
    if ((date now) - $s.saved) < 1min { return {next: $s} }
    if $viewed { do $keep $b $frame.id false }
    do $save $s $prints
    {next: ($s | update saved (date now))}
  }
}

# n3: n2's columns page on plain http-nu, its state in the xs store
# http-nu opens. The page is n2's own templates (templates/), fed from
# the store's frames, folded (fold.nu) into what n2's server gives them
# (view.nu).
#
#   http-nu --datastar --services --tls cert.pem --store ./store 127.0.0.1:3093 serve.nu
use http-nu/datastar *
use fold.nu
use fold.nu [board]
use view.nu
use design.nu
use diff.nu
use columns.nu
use penstar/penstar.nu
use iphone/iphone.nu

const DIR = path self .
const TPL = path self ./templates
let page_tpl = .mj compile ($TPL | path join niri.html)
let column_tpl = .mj compile ($TPL | path join column.html)
let glance_tpl = .mj compile ($TPL | path join stacks_glance.html)
let doc_card_tpl = .mj compile ($TPL | path join doc_card.html)
let experiment_tpl = .mj compile ($TPL | path join experiment.html)
let tabs_tpl = .mj compile ($TPL | path join tabs.html)
let design_tpl = .mj compile ($TPL | path join design.html)
let diff_tpl = .mj compile ($TPL | path join stack_diff.html)

# The notify actor (actors/notify.nu), registered with the store when its
# script changes, with this machine's deno and n3's push sender filled in;
# http-nu runs it when started with --services
let notify = open --raw ($DIR | path join actors notify.nu) | str replace -a "N3_DIR" $DIR | str replace -a "DENO" (which deno | get 0?.path | default "deno") | str replace -a "SEND" ($DIR | path join tools push send.ts)
let registered = .cat -T xs.actor.n3notify.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $registered != $notify { $notify | .append xs.actor.n3notify.create | ignore }
# the stash actor (actors/stash.nu): ends a stash when its condition is met
let stash = open --raw ($DIR | path join actors stash.nu)
let stash_registered = .cat -T xs.actor.n3stash.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $stash_registered != $stash { $stash | .append xs.actor.n3stash.create | ignore }
# the columns actor (actors/columns.nu, n3 #791): keeps every column of the
# board drawn, in SQLite, and announces which an event changed
let columns_actor = open --raw ($DIR | path join actors columns.nu) | str replace -a "N3_DIR" $DIR
let columns_registered = .cat -T xs.actor.n3cols.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $columns_registered != $columns_actor { $columns_actor | .append xs.actor.n3cols.create | ignore }
# the namer actor (actors/namer.nu, n3 #1365): names a thread in no
# document, with this host's namer command
let namer_actor = open --raw ($DIR | path join actors namer.nu) | str replace -a "NAMER" ($env.N3_NAMER? | default ($DIR | path join local bin n3-namer))
let namer_registered = .cat -T xs.actor.n3namer.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $namer_registered != $namer_actor { $namer_actor | .append xs.actor.n3namer.create | ignore }

# the proofread action (actions/proofread.nu, n3 #1414): Haiku lightly
# copy-edits a draft, streaming the edit, through this host's claude CLI
let proofread_action = open --raw ($DIR | path join actions proofread.nu) | str replace -a "HAIKU" ($env.N3_HAIKU? | default ($env.HOME | path join .local bin claude))
let proofread_registered = .cat -T xs.action.proofread.create | last | if $in == null { "" } else { .cas $in.hash | into string }
if $proofread_registered != $proofread_action { $proofread_action | .append xs.action.proofread.create | ignore }

# What a write made (n3 #1362): the number the fold gave the card, clip or
# stack that frame f made, read after the append, so another write in
# between can't take it
def made [f: record]: nothing -> any {
  let b = board
  [($b.cards | values) ($b.clips | values) ($b.stacks | values)] | flatten | where {|x| ($x.frame? | default "") == $f.id } | get 0?.id
}
def now [] { date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }
# what changed from a to b, as a unified diff without its file lines
def text-diff [a: string, b: string]: nothing -> string {
  let fa = mktemp -t n3diff.XXXXXX; let fb = mktemp -t n3diff.XXXXXX
  $a | save -f $fa; $b | save -f $fb
  let d = ^diff -U2 $fa $fb | complete | get stdout | lines | skip 2 | where {|l| not ($l | str starts-with '\') } | str join "\n"
  rm -f $fa $fb
  $d
}
# the stylesheets' version: a hash of what they load as this server started, so
# a page asks for it again after a change lands; /sse sends the link, so an
# open page takes up a new stylesheet when it reconnects (n3 #1454)
# the static/ cache-buster: what the pages load from www/ that changes
let CSS_REV = [common.css web.css ios.css send-files.js conn.js cards.js] | each {|f| open --raw ($DIR | path join www $f) } | str join | hash md5 | str substring 0..<8
def css-link []: nothing -> string { $'<link id="common-css" rel="stylesheet" href="/static/common.css?v=($CSS_REV)"><link id="web-css" rel="stylesheet" href="/static/web.css?v=($CSS_REV)">' }
# a new id each start, as n2's boot id: a page on an old stream reopens it
let BOOT = random chars --length 8
# The board is a filter of tags, from the address: ?f=nushell,-cleared,-stashed
# (a leading - is "not"); with none given, not cleared and not stashed
def filter-of [q: any]: nothing -> list {
  let q = $q | default "-cleared,-stashed" | into string
  $q | split row "," | each { str trim | str downcase } | where $it not-in ["" "-"] | each {|x| if ($x | str starts-with "-") { {tag: ($x | str substring 1..) not: true} } else { {tag: $x not: false} } }
}
# a filter as an address writes it, the usual when there is none
def filter-key [q: any]: nothing -> string { filter-of $q | each {|x| if $x.not { $'-($x.tag)' } else { $x.tag } } | str join ',' }
def fits [tags: list, f: list]: nothing -> bool { $f | all {|x| ($x.tag in $tags) != $x.not } }
# Board window (n3 #3831): a page draws in full only the columns near your
# focus, AROUND on either side, a double-width one counting as two; each
# other column comes as its own element with nothing in it (far), so the
# row keeps its width and its order. A page's focus is the column you're on,
# by its data-thread, "3060" or "s212".
const AROUND = 5
def near [ids: list, focus: string, wide: list]: nothing -> list {
  # /212 names document 212, whose column is s212 (a thread and a document
  # never share a number), matched here, as a page can load before it's drawn
  let i = $ids | enumerate | where {|e| $e.item == $focus or $e.item == $"s($focus)" } | get 0?.index | default 0
  let side = {|xs| $xs | reduce --fold {room: $AROUND ids: []} {|x, acc| let w = if $x in $wide { 2 } else { 1 }; if $acc.room >= $w { {room: ($acc.room - $w) ids: ($acc.ids | append $x)} } else { $acc | update room 0 } } | get ids }
  do $side ($ids | take $i | reverse) | append ($ids | skip $i | first 1) | append (do $side ($ids | skip ($i + 1)))
}
# a column far from your focus: its element, its attributes and its name
# (a document's, or a thread's first line, for the menus that list
# columns), and nothing in it
def far [r: record]: nothing -> string {
  let open = $r.html | str trim | parse -r '^(?<t><section[^>]*)>' | get 0?.t
  if $open == null { return $r.html }
  let name = if $r.kind == stack { $r.meta.name? } else { $r.meta.ask? } | default "" | str replace -a '&' '&amp;' | str replace -a '"' '&quot;' | str replace -a '<' '&lt;'
  $"($open | str replace -r 'niri-col([ \"])' 'niri-col far$1') data-name=\"($name)\"></section>"
}
# a page's focus from its path: /3060/3141 is thread 3060, /212/3233
# document 212; none, or one not on the board, is the newest column
def focus-of [path: string]: nothing -> string {
  $path | parse -r '^/(?<n>\d+)' | get 0?.n | default ""
}
# The board for a filter, from its rows (columns.nu): the columns it lets
# through, most recently changed first; the tabs (n3 #635), one per
# document shown with how many of the threads shown are in it, and one per
# thread in no document, newest first; and the
# counts, of every thread not cleared
def board-view [rows: list, f: list, --around: any]: nothing -> record {
  let cs = $rows | where kind in [task stack] | where {|r| fits $r.tags $f } | sort-by ms --reverse
  # with --around {focus wide}, only the columns near the focus in full
  let near = if $around == null { null } else { near ($cs | get id) $around.focus $around.wide }
  let full = $cs
  let cs = if $near == null { $cs } else { $cs | each {|r| if $r.id in $near { $r } else { $r | update html (far $r) } } }
  let shown = $cs | where kind == task
  # a document's tab is as recent as the newest of its columns: its own and
  # its threads' (n3 #1436)
  let tabs = $cs | where kind == stack | each {|s| let mine = $shown | where {|t| $s.id in $t.meta.stacks }; {id: $s.id name: $s.meta.name short: $s.meta.short n: ($mine | length) ms: ($mine | get ms | append $s.ms | math max)} }
  # and a tab for each thread shown that is in no document, named (n3 #1365)
  let titles = $rows | where id == titles | get 0?.meta | default {}
  let tabs = $tabs | append ($shown | where {|t| $t.meta.stacks? | default [] | is-empty } | each {|t| let name = $titles | get -o $t.id | default ($t.meta.ask? | default $t.id); {id: $t.id name: $name short: $name n: 0 ms: $t.ms} }) | sort-by ms --reverse
  {
    rows: $cs full: $full near: $near
    counts: (view counts ($rows | where kind == task | where {|t| not $t.meta.cleared } | each {|t| {lane: $t.meta.lane} }))
    # no rows at all: the columns actor is still reading the store, after a start
    cols: (if ($rows | is-empty) { '<div id="niri-cols"><p class="sv-help" id="starting">Reading the board.</p></div>' } else if ($cs | is-empty) { '<div id="niri-cols"><p class="sv-help">No open threads.</p></div>' } else { $"<div id=\"niri-cols\">($cs | get html | str join "\n")</div>" })
    tabs: ({tabs: $tabs focus: ($f | where {|x| not $x.not and $x.tag =~ '^s?\d+$' } | get 0?.tag | default '')} | .mj render $tabs_tpl)
  }
}
# the rows the columns actor keeps (n3_cols); none until it has drawn them,
# and then its n3.cols {all: true} sends each open page the whole board
def live-rows []: nothing -> list {
  try { stor open | query db "select * from n3_cols" } catch { [] } | each {|r| $r | update tags { from json } | update meta { from json } }
}
# a made-up board drawn whole, for /design's stories
def cols [b: record, f: list, --around: any]: nothing -> record { board-view (columns rows $b $column_tpl $doc_card_tpl | append (columns titles-row $b)) $f --around $around }
# a document's name for each s<n>, for the filter chip
# what a filter term names: a document by its name, a thread by its title
def names-of [rows: list]: nothing -> record { $rows | where kind == stack | reduce --fold ($rows | where id == titles | get 0?.meta | default {}) {|r, acc| $acc | upsert $r.id $r.meta.name } }
# The patches that bring a page's columns from was (their ids) to rows
# (in order now), for the columns in ids, which an event changed. One still
# shown is morphed in place, and the page puts its columns in order by
# data-ms, so one whose time changed slides into its place (n3 #933: a
# move sent as a remove and an insert lost the column). One new to the page
# goes before the column now after it, or to the end; one no longer shown
# is removed.
def patches [rows: list, was: list, ids: list]: nothing -> list {
  let now = $rows | get id
  let gone = $ids | where {|i| $i in $was and $i not-in $now } | each {|i| "" | to datastar-patch-elements --selector $"#nc-($i)" --mode remove }
  let placed = $now | enumerate | where {|e| $e.item in $ids } | reverse | each {|e|
    let html = $rows | get $e.index | get html
    let next = $now | get -o ($e.index + 1)
    if $e.item in $was { $html | to datastar-patch-elements } else if $next == null { $html | to datastar-patch-elements --selector "#niri-cols" --mode append } else { $html | to datastar-patch-elements --selector $"#nc-($next)" --mode before }
  }
  $gone | append $placed
}
# Find stack's search (n3 #505, #518): every card's and clip's text in an
# in-memory FTS5 table in stor, rebuilt whenever the board has changed since
# (about 16 ms for n3's ~500 cards). A thread's row is its root's id; a
# clip's is its stack's, as s<id>.
def search-index [b: record] {
  let key = [($b.cards | values | select id text cleared) ($b.clips | values | select id hash) ($b.stacks | values | select -o id name clips dropped)] | to json -r | hash md5
  let have = try { stor open | query db "SELECT v FROM search_key" | get 0?.v } catch { null }
  if $have == $key { return }
  stor open | query db "DROP TABLE IF EXISTS search" | ignore
  stor open | query db "DROP TABLE IF EXISTS search_key" | ignore
  stor open | query db "CREATE VIRTUAL TABLE search USING fts5(target UNINDEXED, body)" | ignore
  stor open | query db "CREATE TABLE search_key (v TEXT)" | ignore
  for c in ($b.cards | values) {
    let t = if $c.re == "" { $c.id } else { $c.re }
    stor open | query db "INSERT INTO search VALUES (?, ?)" -p [($t | into string) $c.text] | ignore
  }
  for st in ($b.stacks | values) {
    stor open | query db "INSERT INTO search VALUES (?, ?)" -p [$"s($st.id)" $st.name] | ignore
    for i in $st.clips {
      let c = $b.clips | get -o ($i | into string)
      if $c != null { stor open | query db "INSERT INTO search VALUES (?, ?)" -p [$"s($st.id)" (.cas $c.hash | into string)] | ignore }
    }
    # every older version of its clips, and every version of the clips it
    # dropped (n3 #1173): s<doc>@<clip>.<version>, s<doc>!<clip>.<version>
    let kept = $st.clips | each {|i| {i: $i mark: "@" old: true} }
    let gone = $st.dropped? | default [] | each {|i| {i: $i mark: "!" old: false} }
    for k in ($kept | append $gone) {
      let c = $b.clips | get -o ($k.i | into string)
      if $c == null { continue }
      let vs = $c.versions? | default [] | enumerate
      let vs = if $k.old { $vs | drop 1 } else { $vs }
      for v in $vs { stor open | query db "INSERT INTO search VALUES (?, ?)" -p [$"s($st.id)($k.mark)($c.id).($v.index + 1)" (.cas $v.item.hash | into string)] | ignore }
    }
  }
  stor open | query db "INSERT INTO search_key VALUES (?)" -p [$key] | ignore
}
# a search: each word, at least two letters, matched as a word's start, all
# of them needed; the best-ranked passage per thread or stack, best first.
# Its rank is SQLite's (bm25) weighed by how recently the thread or document
# last changed (n3 #4188): from 1.5 times for one changed now, through 1 at a
# week old, to half for one long untouched. With a filter (f, as filter-of
# reads it), only the threads and documents it shows.
const RECENT = 7
def search [b: record, q: string, --f: any]: nothing -> list {
  let words = $q | parse -r '(?<w>[\p{L}\p{N}]{2,})' | get w
  if ($words | is-empty) { return [] }
  search-index $b
  let fts = $words | each {|w| $'"($w)"*' } | str join " "
  let rows = live-rows | reduce --fold {} {|r, acc| $acc | insert $r.id {ms: $r.ms tags: $r.tags} }
  let now = (date now | into int) // 1_000_000
  stor open | query db "SELECT target, snippet(search, 1, '', '', '...', 12) AS snip, bm25(search) AS rank FROM search WHERE search MATCH ? ORDER BY rank LIMIT 1000" -p [$fts]
  # a document's rows (n3 #1177): one for its text, as it stands when the
  # words are in it now, else at the newest older version that had them;
  # and one more when a clip it dropped matches, the best such clip
  | insert doc {|r| $r.target | parse -r '^(?<d>s\d+)[@!]' | get 0?.d | default $r.target }
  | where {|r| $f == null or (($rows | get -o $r.doc) != null and (fits ($rows | get $r.doc).tags $f)) }
  | update rank {|r| let ms = $rows | get -o $r.doc | get -o ms | default 0; $r.rank * (0.5 + 2 ** (-1 * ($now - $ms) / 86_400_000 / $RECENT)) }
  | sort-by rank
  | insert kind {|r| if ($r.target | str contains "!") { "!" } else { "" } }
  | insert key {|r| $"($r.doc)($r.kind)" }
  | group-by --to-table key | first 20
  | each {|g|
    let d = $g.items.0.doc
    let now = $g.items | where target == $d | get 0?
    if $now != null { $now | select target snip } else {
      let old = $g.items | each {|r| $r.target | parse -r '^s\d+(?<m>[@!])(?<c>\d+)\.(?<v>\d+)$' | get 0 | merge {snip: $r.snip} }
      # a version: the newest that matched; a dropped clip: the best match's newest
      let pick = if $g.items.0.kind == "!" { let c = $old.0.c; $old | where c == $c | sort-by {|x| $x.v | into int } | last } else { $old | sort-by {|x| $x.v | into int } | last }
      {target: $d snip: $pick.snip clip: ($pick.c | into int) version: ($pick.v | into int) dropped: ($pick.m == "!")}
    }
  }
  | each {|r|
    if ($r.target | str starts-with "s") {
      let st = $b.stacks | get -o ($r.target | str substring 1..)
      let was = if $r.clip? == null { "" } else if $r.dropped { ", in a dropped clip" } else { ", words since removed" }
      {target: $r.target title: $"Document ($st.name? | default '')($was)" snippet: ($r.snip | str replace -a "\n" " ") gone: ("stashed" in (columns own-tags $b $r.target))} | merge (if $r.clip? == null { {} } else { $r | select clip version dropped })
    } else {
      let c = $b.cards | get -o $r.target
      {target: $r.target title: $"#($r.target) ($c.text? | default '' | lines | get 0? | default '' | str substring 0..<80)" snippet: ($r.snip | str replace -a "\n" " ") gone: ($c.cleared? | default false)}
    }
  }
}
# the counts at the top, from the threads cols already built (n3 #746); each
# links the first column with its status, as a place (n3 #3191)
def glance [v: record]: nothing -> string {
  let tasks = $v.rows | where kind == task
  {counts: $v.counts first: ([needs finished moving] | reduce --fold {} {|k, acc| $acc | insert $k ($tasks | where {|r| $r.meta.lane? == $k } | get 0?.id | default "") })} | .mj render $glance_tpl
}
# the filter, as one chip in the top bar (n3 #631): named for how it differs
# from the usual board (not cleared, not stashed), "Open" when it doesn't;
# clicking it opens the Actions menu's Filter mode, which changes it
def chips [f: list, names: record]: nothing -> string {
  let terms = $f | each {|x| if $x.not { $"-($x.tag)" } else { $x.tag } }
  let say = {|g| if $g =~ '^s?\d+$' { $names | get -o $g | default $g } else { $g } }
  # what differs: each term beyond the usual, and each usual one left out
  let extra = $terms | where $it not-in [-cleared -stashed] | each {|x| if ($x | str starts-with "-") { $"not (do $say ($x | str substring 1..))" } else { do $say $x } }
  let dropped = [cleared stashed] | where {|g| $"-($g)" not-in $terms and $g not-in $terms }
  let label = if ($terms | is-empty) { "All" } else { $extra | append $dropped | if ($in | is-empty) { "Open" } else { str join ", " } }
  $'<span id="filter-chips" class="filter-chips" data-f="($terms | str join "," | view esc-html)"><button type="button" class="chip" id="filter-add" title="the filter: change it">($label | view esc-html)<span aria-hidden="true">▾</span></button></span>'
}
# /design (n3 #635): a component's stories, each a made-up board drawn by
# the code that draws the live one. A story's ids start far past any real
# card's, so what one of its buttons sends is about no card, and the board
# ignores it (n3 #806).
def design-page [b: record, slug: string, --bare]: nothing -> string {
  let entry = $design.CATALOG | where slug == $slug | first
  let stories = if $slug == "filter" {
    $design.FILTERS | each {|x| {label: $"($x.label): `/?f=($x.q)`" html: $'<div class="bar">(chips (filter-of $x.q) ($b.stacks | values | reduce --fold {} {|t, acc| $acc | insert $"s($t.id)" $t.name }))</div>'} }
  } else {
    design stories $slug | enumerate | each {|e|
      if ($e.item.html? != null) { {label: $e.item.label html: $e.item.html} } else if ($e.item.diff? != null) { {label: $e.item.label html: (diff-html $e.item.diff.a $e.item.diff.b)} } else {
        let d = design board (900000 + ($e.index + 1) * 1000) (do $e.item.frames (900000 + ($e.index + 1) * 1000))
        let v = cols $d (if $e.item.focus? == null { [] } else { filter-of (do $e.item.focus (900000 + ($e.index + 1) * 1000)) }) --around (if $e.item.around? == null { null } else { {focus: (do $e.item.around (900000 + ($e.index + 1) * 1000)) wide: []} })
        # a story with pick: head shows its document as you see it with the head picked (n3 #2698)
        let cols = if ($e.item.pick? | default "") == "head" { $v.cols | str replace -r 'class="((?:[^"]* )?niri-col)([ "])' 'class="$1 here$2' | str replace 'class="stack-head"' 'class="stack-head picked"' } else { $v.cols }
        # phone: a thread alone, as the iPhone page draws it (n3 #2475);
        # home: what the iPhone opens to, searched for home.q (n3 #3886)
        let html = if $e.item.phone? != null { $'<div class="phone-frame">(iphone draw $d (do $e.item.phone (900000 + ($e.index + 1) * 1000)) --sheet=($e.item.sheet? | default false))</div>' } else if $e.item.home? != null { $'<div class="phone-frame">(iphone home $d {|q| search $d $q } ($e.item.home.q? | default ""))</div>' } else if $e.item.compose? != null { $'<div class="phone-frame">(if $e.item.compose == follow { iphone follow 1 --open } else { iphone compose --open })</div>' } else if ($e.item.part? | default "") == "tabs" { $'<div class="bar">($v.tabs)</div>' } else { ($e.item.controls? | default "") + $cols }
        {label: $e.item.label html: $html}
      }
    }
  }
  {
    title: $"n3 design: ($entry.title)" description: $entry.desc current: "/design/" rev: $CSS_REV pages: [] nav_rev: "" brand: "n3"
    brand_css: ($b.brand.css? | default "") brand_pick: (if $b.brand?.hue? == null { null } else { $b.brand | select hue chroma } | to json -r) own_stream: true datastar: $DATASTAR_JS_PATH icons: (view icons) sid: "" page_script: ""
    glance: "" brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a> <a href=\"/design/\">design</a>" disk: "" rename_area: "" rename_box: ""
    catalog: ($design.CATALOG) slug: $slug entry: $entry stories: $stories bare: $bare
    slugs: ($design.CATALOG | get slug | to json -r) slug_js: ($slug | to json -r)
  } | .mj render $design_tpl
}
# two documents compared, as the diff page and /design draw them
def diff-html [a: record, b: record]: nothing -> string { $'<div class="stack-diff">(diff cards $a $b {|c| {c: $c} | .mj render $doc_card_tpl } | str join)</div>' }
def diff-page [b: record, ia: int, ib: int]: nothing -> string {
  let a = diff side $b $ia
  let z = diff side $b $ib
  if $a == null or $z == null { return null }
  {
    title: $"n3: ($a.name) and ($z.name)" description: "two documents compared" current: "" rev: $CSS_REV pages: [] nav_rev: "" brand: "n3"
    brand_css: ($b.brand.css? | default "") brand_pick: (if $b.brand?.hue? == null { null } else { $b.brand | select hue chroma } | to json -r) own_stream: true datastar: $DATASTAR_JS_PATH icons: (view icons) sid: "" page_script: ""
    glance: "" brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a>" disk: "" rename_area: "" rename_box: ""
    a: $a b: $z cards: (diff-html $a $z)
  } | .mj render $diff_tpl
}
def page [fq: any = null, path: string = "/"]: nothing -> string {
  let f = filter-of $fq
  let rows = live-rows
  let at = focus-of $path
  let v = board-view $rows $f --around {focus: $at wide: []}
  # the page's own stream, which its focus reports name (POST /view/<id>)
  let vid = random int 100000000..999999999
  let brand = $rows | where kind == brand | get 0? | default {html: "" meta: {}}
  let name = $brand.meta.name? | default "n3"
  {
    title: $name description: "" current: "/" rev: $CSS_REV pages: [] nav_rev: "" brand: $name
    brand_css: $brand.html brand_pick: (if $brand.meta.hue? == null { null } else { $brand.meta | select hue chroma } | to json -r) own_stream: false datastar: $DATASTAR_JS_PATH icons: (view icons) sid: "" page_script: "/static/push.js"
    glance: (glance $v) request_area: (view busy-area input) request_box: (view send-box input "/request?focus=" "New request")
    brand_link: $"<a id=\"brand-name\" href=\"/\" class=\"brand\">($name)</a>" disk: "" rename_area: "" rename_box: ""
    live: $v.cols tabs_html: $v.tabs sse: $"/sse?f=(filter-key $fq | url encode)&v=($vid)&at=($at | url encode)" view: $vid around: $AROUND filter_html: (chips $f (names-of $rows))
  } | .mj render $page_tpl
}
# the brand's style element, as every page's stream patches it in (n2's
# brand-style): empty for stellar's own colours
def brand-style [rows: list]: nothing -> string { $"<style id=\"brand-css\">($rows | where kind == brand | get 0?.html | default '')</style>" }
# what the brand control may save, as n2 checks it: only neutral colours
const BRAND_CSS = '^:root \{ (--neutral-\d{1,2}(-on|-dim)?: #[0-9a-f]{6}; )+\} :root\.dark \{ (--neutral-\d{1,2}(-on|-dim)?: #[0-9a-f]{6}; )+\}$'
def signals [req: record]: string -> record { let r = $in; if ($r | is-empty) { {} } else { $r | from datastar-signals $req | default {} } }
def ok [] { null | metadata set { merge {'http.response': {status: 204}} } }
# the pictures and files sent with a box: <sig>_images, their URLs, space apart
# The record button's takes (tools/n3-rec): the whole screen as screen.mp4,
# and every key, pointer move, click and scroll in events.jsonl, in a
# folder of takes/ named for when it started. takes/current names the take
# running now. N3_REC is the command that starts one into a folder.
const TAKES = path self takes
# A multipart/form-data body (RFC 7578) as its parts: each part's field
# name, file name (empty for a plain field), type and bytes.
def form-parts [body: binary, ctype: string]: nothing -> list {
  let boundary = $ctype | parse -r 'boundary="?(?<b>[^";]+)"?' | get 0?.b
  if $boundary == null { return [] }
  let delim = $"--($boundary)" | into binary
  let at = $body | bytes index-of --all $delim
  $at | window 2 | each {|w|
    let part = $body | bytes at (($w.0 + ($delim | bytes length) + 2))..<($w.1 - 2)
    let split = $part | bytes index-of 0x[0d0a0d0a]
    if $split < 0 { return null }
    let head = $part | bytes at ..<$split | decode utf-8
    let disp = $head | lines | where {|l| $l =~ '(?i)^content-disposition:' } | get 0? | default ""
    {
      name: ($disp | parse -r '\bname="(?<v>[^"]*)"' | get 0?.v | default "")
      filename: ($disp | parse -r 'filename="(?<v>[^"]*)"' | get 0?.v | default "")
      type: ($head | lines | where {|l| $l =~ '(?i)^content-type:' } | get 0? | default "" | str replace -r '(?i)^content-type:\s*' '' | str trim)
      data: ($part | bytes at ($split + 4)..)
    }
  } | compact
}
# Each page load and each live stream, one line apiece in local/access.log:
# the time, the method and path, the user agent, and the last event's id when
# a stream opens again (Last-Event-ID). Every request reaches the
# board from 127.0.0.1 (pai-sho forwards a peer's), so the user agent is what
# tells the devices apart.
const ACCESS = path self local/access.log
def access [req: record] {
  let q = $req.query | url build-query
  let path = if ($q | is-empty) { $req.path } else { $"($req.path)?($q)" }
  let ua = $req.headers | get -o user-agent | default "-"
  let last = $req.headers | get -o last-event-id | if $in == null { "" } else { $" last-event-id=($in)" }
  try { mkdir ($ACCESS | path dirname); $"(date now | format date '%Y-%m-%dT%H:%M:%S%z') ($req.method) ($path)($last) ($ua)\n" | save --append $ACCESS }
}
# the browser that sent a request (n3 #4166): its user agent, recorded with
# each request, follow-up, answer and edit, as the access log keeps it
def ua-of [req: record]: nothing -> string { $req.headers | get -o user-agent | default "" }
def rec-running []: nothing -> bool { $TAKES | path join current | path exists }
def proc-alive [pid: string]: nothing -> bool { $pid != "" and (^ps -p $pid | complete).exit_code == 0 }
def rec-toggle []: nothing -> record {
  let cur = $TAKES | path join current
  if (rec-running) {
    let stamp = open --raw $cur | str trim
    let d = $TAKES | path join $stamp
    rm $cur
    let pid = try { open --raw ($d | path join pid) | str trim } catch { "" }
    if (proc-alive $pid) { ^kill -TERM $pid }
    # the video is whole once the recorder has exited
    for _ in 1..600 { if not (proc-alive $pid) { break }; sleep 100ms }
    let files = [screen.mp4 events.jsonl] | where {|f| $d | path join $f | path exists } | each {|f| {url: $"/takes/($stamp)/($f)" name: $"($stamp)-($f)" size: (ls ($d | path join $f) | get 0.size | into int)} }
    {recording: false files: $files}
  } else {
    let stamp = date now | format date "%Y-%m-%d-%H-%M-%S"
    let d = $TAKES | path join $stamp
    mkdir $d
    let rec = $env.N3_REC? | default ($DIR | path join tools n3-rec start.sh)
    ^sh -c '"$0" "$1" > "$1/start.log" 2>&1 &' $rec $d
    # it has started once it says "recording", and failed once it exits
    # without saying so (a permission macOS hasn't given it yet)
    let log = $d | path join log
    for _ in 1..300 {
      let said = try { open --raw $log } catch { "" }
      if ($said | str contains "recording") { $stamp | save $cur; return {recording: true} }
      let pid = try { open --raw ($d | path join pid) | str trim } catch { "" }
      if $pid != "" and not (proc-alive $pid) { return {recording: false error: ($said | str trim)} }
      sleep 100ms
    }
    {recording: false error: "The recorder didn't start within 30 seconds."}
  }
}

# An old address's place, as a path (n3 #3191): /?at=, the Penstar's /?s=
# and /?t=, /requests/ and /stacks/N/; null for any other address. The
# filter stays, and the browser carries what was after # across.
def old-place [req: record]: nothing -> any {
  let q = $req.query
  let f = if ($q.f? | default "") == "" { "" } else { $"?f=($q.f)" }
  let sn = $req.path | parse -r '^/stacks/(?<n>\d+)/?$' | get 0?.n
  if $sn != null { return $"/($sn)($f)" }
  if $req.path == "/requests/" { return $"/($f)" }
  if $req.path != "/" { return null }
  let at = $q.at? | default ($q.s? | default ($q.t? | default "")) | parse -r '^(?<k>[ks]?)(?<n>\d+)$' | get 0?
  if $at == null { return null }
  if $at.k != "k" { return $"/($at.n)($f)" }
  # a card in its thread; a clip in the first document holding it
  let b = board
  let c = $b.cards | get -o $at.n
  let col = if $c != null { if $c.re == "" { $at.n } else { $c.re } } else { $b.stacks | values | where {|s| ($at.n | into int) in $s.clips } | get 0?.id }
  if $col == null { $"/($f)" } else { $"/($col)/($at.n)($f)" }
}

def images [s: record, sig: string]: nothing -> list { $s | get -o $"($sig)_images" | default "" | split row " " | where {|u| ($u | str starts-with "/uploads/") or ($u | str starts-with "/takes/") } }

{|req|
  let body = $in
  let raw = try { $body | default "" | if ($in | describe) == binary { decode utf-8 } else { into string } } catch { "" }
  let id = $req.path | parse -r '^/[a-z]+/(?<id>\d+)$' | get 0?.id
  let to = if $req.method == "GET" { old-place $req } else { null }
  if $to != null { access $req; return (null | metadata set { merge {'http.response': {status: 302 headers: {location: $to}}} }) }
  # the Penstar and an iPhone each get n3 of their own (penstar/, iphone/);
  # what they have no route for comes on to the board's routes below
  if (penstar is-penstar $req) {
    let r = penstar route $req
    if $r != null { access $req; return $r }
  }
  if (iphone is-iphone $req) {
    let r = iphone route $req {|| live-rows } $CSS_REV {|q| search (board) $q }
    if $r != null { access $req; return $r }
  }
  # a place on the board (n3 #3191): /<stack> or /<stack>/<clip>, a thread
  # or a document and a card or clip in it, the filter in ?f=
  if $req.method == "GET" and $req.path =~ '^/(\d+(/\d+)?)?$' { access $req; return (page ($req.query | get -o f) $req.path) }
  match [$req.method ($req.path | str replace -r '/\d+$' '/:id')] {
    # the board's old addresses: in cards' "sent from" links, and the stream
    # a page opened before they moved
    ["GET" "/prototypes/niri/sse"] => { null | metadata set { merge {'http.response': {status: 301 headers: {location: ($"/sse?($req.query | url build-query)" | str replace -r '\?$' '')}}} } }
    ["GET" "/prototypes/niri/"] => { null | metadata set { merge {'http.response': {status: 301 headers: {location: ($"/?($req.query | url build-query)" | str replace -r '\?$' '')}}} } }
    # an experiment, experiments/<id>.nu: a playground page. Its main gets
    # the live board's columns on stdin, {cols}, and prints the page's body
    ["GET" $x] if ($x | str starts-with "/experiments/") => {
      let id = $x | str replace "/experiments/" "" | str trim -c "/"
      let f = $DIR | path join experiments $"($id).nu"
      if ($id !~ '^[0-9a-z]{25}$') or not ($f | path exists) { return ("No such experiment" | metadata set { merge {'http.response': {status: 404}} }) }
      let rows = live-rows
      let body = {cols: (board-view $rows (filter-of null)).cols} | to json | ^nu --stdin $f
      {title: $"experiment ($id)" rev: $CSS_REV brand_css: ($rows | where kind == brand | get 0?.html | default "") body: $body} | .mj render $experiment_tpl
    }
    ["GET" "/design"] | ["GET" "/design/"] => { null | metadata set { merge {'http.response': {status: 302 headers: {location: $"/design/($design.CATALOG | first | get slug)"}}} } }
    ["GET" $d] if ($req.path | str starts-with "/design/") => {
      let slug = $req.path | str replace "/design/" "" | str trim -c "/"
      if $slug not-in ($design.CATALOG | get slug) { return ("No such component" | metadata set { merge {'http.response': {status: 404}} }) }
      # ?bare: only the stories, for a clip to show in a frame (n3 #1534)
      if ($req.query.bare? != null) { design-page (board) $slug --bare } else { design-page (board) $slug }
    }
    # the columns and the counts on each change, and the heartbeat's echo
    # (base.html: the page POSTs /heartbeat and reads it back here), first
    # a beat of its own the moment the stream opens
    ["GET" "/sse"] => {
      access $req
      let fk = filter-key ($req.query | get -o f)
      let vid = $req.query | get -o v | default "" | into string
      let first = live-rows
      let at = $req.query | get -o at | default "" | into string
      let v = board-view $first (filter-of $fk) --around {focus: $at wide: []}
      let whole = {|v, rows, fk| [(css-link | to datastar-patch-elements) ($v.tabs | to datastar-patch-elements) ($v.cols | to datastar-patch-elements) (glance $v | to datastar-patch-elements) (brand-style $rows | to datastar-patch-elements) (chips (filter-of $fk) (names-of $rows) | to datastar-patch-elements)] }
      # then, on each change the columns actor announces, only what changed;
      # and on each move of the page's focus (POST /view), the columns that
      # came near, in full, and those that went far, emptied, from the
      # columns the stream last read (n3 #3831); and on a new filter in the
      # page's report, the board for it, drawn around the focus (n3 #4243)
      null | interleave {
        null | interleave { .cat --follow --new | where topic == "n3.cols" | each {|fr| {cols: ($fr.meta? | default {})} } } { .bus sub "n3.view" | where {|e| ($e.value.v? | default "") == $vid } | each {|e| {view: $e.value} } }
        | generate {|ev, st|
        if $ev.view? != null {
          # a report older than the last one taken came in late: it changes nothing
          if $ev.view.seq <= $st.seq { return {out: [] next: $st} }
          let st = $st | merge {focus: $ev.view.focus wide: $ev.view.wide seq: $ev.view.seq}
          if $ev.view.f? != null and $ev.view.f != $st.fk {
            let rows = live-rows
            let v = board-view $rows (filter-of $ev.view.f) --around {focus: $st.focus wide: $st.wide}
            return {out: (do $whole $v $rows $ev.view.f) next: ($st | merge {fk: $ev.view.f order: ($v.rows | get id) full: $v.full near: $v.near})}
          }
          let ids = $st.full | get id
          let near = near $ids $st.focus $st.wide
          let moved = $near | where $it not-in $st.near | append ($st.near | where $it not-in $near)
          let rows = $st.full | each {|r| if $r.id in $moved and $r.id not-in $near { $r | update html (far $r) } else { $r } }
          return {out: (patches $rows $ids $moved) next: ($st | update near $near)}
        }
        let rows = live-rows
        let v = board-view $rows (filter-of $st.fk) --around {focus: $st.focus wide: $st.wide}
        let order = $v.rows | get id
        let moved = $v.near | where $it not-in $st.near | append ($st.near | where {|x| $x not-in $v.near and $x in $order })
        let ids = $ev.cols.ids? | default [] | append $moved | uniq
        let out = if ($ev.cols.all? | default false) or ($st.order | is-empty) or ($order | is-empty) { do $whole $v $rows $st.fk } else {
          patches $v.rows $st.order $ids | append [($v.tabs | to datastar-patch-elements) (glance $v | to datastar-patch-elements)] | append (if "brand" in $ids { [(brand-style $rows | to datastar-patch-elements)] } else { [] })
        }
        {out: $out next: ($st | merge {order: $order full: $v.full near: $v.near})}
      } {order: ($v.rows | get id) full: $v.full near: $v.near focus: $at wide: [] seq: 0 fk: $fk} | prepend [(do $whole $v $first $fk)] | view settled
      } { .bus sub "n3.beat" | each {|e| {beat: ($e.value.n? | default "")} | to datastar-patch-signals } }
      | prepend ({beat: $"open:($BOOT)"} | to datastar-patch-signals) | to sse
    }
    # where a page's focus is, which columns it draws double width, and its
    # filter (f, as its address has it, null for the usual): its stream
    # (/sse?v=<id>) fills in the columns near it (n3 #3831), and redraws the
    # board for a new filter (n3 #4243)
    ["POST" "/view/:id"] => {
      let m = $raw | from json
      {v: ($req.path | parse -r '/(?<id>\d+)$' | get 0.id) focus: ($m.focus? | default "" | into string) wide: ($m.wide? | default [] | each { into string }) seq: ($m.seq? | default 0 | into int) f: (if "f" in ($m | columns) { filter-key $m.f } else { null })} | .bus pub "n3.view"
      ok
    }
    # a draft, proofread (n3 #1414): the call goes to the proofread action,
    # and the edit streams back as lines of JSON, {text} for each piece as
    # Haiku writes it, then {done, text} with the whole edit, or {error}
    ["POST" "/proofread"] => {
      let text = $raw | from json | get -o text | default ""
      if ($text | str trim) == "" { return ({error: "nothing to proofread"} | to json -r | metadata set { merge {'http.response': {status: 400}} }) }
      let call = $text | .append proofread.call | get id
      # the pulse lets the follow notice, within half a second, that the
      # stream has ended, so it stops too
      .cat --follow --pulse 500 --after $call
      | where {|f| ($f.topic == "proofread.recv" and $f.meta?.call? == $call) or ($f.topic in [proofread.turn proofread.error] and ($f.meta?.frame_id? | default ($f.meta?.call_id? | default "")) == $call) }
      # a piece goes out and the stream goes on; the whole edit, or an
      # error, goes out last, and ends the stream
      | each {|f|
          match $f.topic {
            "proofread.recv" => { [(({text: $f.meta.text} | to json -r) + "\n")] }
            "proofread.turn" => { [(({done: true, text: ($f.meta.text? | default "")} | to json -r) + "\n") END] }
            _ => { [(({error: ($f.meta | to json -r)} | to json -r) + "\n") END] }
          }
        }
      | flatten
      | take until {|l| $l == END }
      | metadata set { merge {'http.response': {headers: {content-type: "application/x-ndjson" cache-control: "no-store"}}} }
    }
    ["POST" "/heartbeat"] => {
      let m = $raw | from json
      {n: ($m | get -o n | default "" | into string)} | .bus pub "n3.beat"
      # the page's telemetry (n3 #1780), kept in the store when the beat has
      # something to measure: an H or L, a pause between frames over 100 ms,
      # or the page's load (n3 #3831)
      let t = $m.t?
      if ($t | describe | str starts-with "record") and (($t.nav? | default [] | is-not-empty) or ($t.gap? | default 0) > 100 or $t.load? != null) { .append n3.telemetry --meta $t | ignore }
      # the page's diagnostics (n3 #2726): its stream's events since its last beat
      let log = $m.log? | default []
      if ($log | is-not-empty) {
        try { mkdir ($DIR | path join local); $log | each {|x| $"($x.t) ($m.page? | default '?') ($x.e)\n" } | str join | save --append ($DIR | path join local client.log) }
      }
      null | metadata set { merge {'http.response': {status: 204}} }
    }
    # the stream a Penstar page holds open, saying when the board changes
    # what it shows (penstar.nu, live)
    ["GET" "/penstar/sse"] => { access $req; penstar live ($req.query | get -o at | default "/") ($req.query | get -o after | default "") }
    # an iPhone's page holds its thread, or its home's list, open (iphone.nu, live)
    ["GET" "/iphone/sse"] => { access $req; iphone live ($req.query | get -o at | default "") $BOOT }
    # the iPhone home's search (iphone.nu, found)
    ["GET" "/iphone/search"] => { access $req; iphone found $req {|q| search (board) $q } }
    # the Penstar's stream test, a count once a second (penstar.nu, /count)
    ["GET" "/count/sse"] => {
      access $req
      generate {|i| if $i > 1 { sleep 1sec }; {out: {id: ($i | into string) data: ($i mod 100 | fill -a r -c '0' -w 2)} next: ($i + 1)} } 1 | to sse
    }
    ["GET" "/ping"] | ["HEAD" "/ping"] => { null | metadata set { merge {'http.response': {status: 204 headers: {'cache-control': 'no-store'}}} } }
    ["GET" $f] if ($f | str starts-with "/static/") => { .static ($DIR | path join www) ($req.path | str replace "/static/" "/") }
    ["POST" "/request"] => {
      let s = $raw | signals $req
      let text = $s.input? | default "" | str trim
      # about=1: the request joins the document its focus is in (Follow up in a document's Cmd+U menu)
      let f = if $text != "" { .append n3.request --meta {text: $text page: ($req.query.page? | default "") focus: ($req.query.focus? | default "") about: (($req.query.about? | default "") == "1") images: (images $s input) ua: (ua-of $req) at: (now)} } else { null }
      # input_made: the thread it made, which the iPhone's box opens (n3 #4078)
      {input: "" input_images: "" input_busy: false input_made: (if $f == null { "" } else { made $f | default "" | into string })} | to datastar-patch-signals | to sse
    }
    # Fork (n3 #3222): a new thread from the card or clip id, forked in the
    # stack ?in=, answered with its id. A clip's fork is in a document that
    # holds it, the one it was forked in when that does.
    ["POST" "/fork/:id"] => {
      let b = board
      if ($b.cards | get -o $id) == null and ($b.clips | get -o $id) == null { return ("No such card or clip" | metadata set { merge {'http.response': {status: 404}} }) }
      let docs = if ($b.clips | get -o $id) == null { [] } else { $b.stacks | values | where {|s| ($id | into int) in $s.clips } | get id | each { into string } }
      let doc = if ($req.query.in? | default "") in $docs { $req.query.in } else { $docs | get 0? }
      let f = .append n3.fork --meta ({from: ($id | into int) at: (now)} | if $doc != null { insert focus $"/($doc)/($id)" } else { $in })
      {id: (made $f)} | to json
    }
    ["POST" "/followup/:id"] => {
      let s = $raw | signals $req
      let text = $s | get -o $"fu($id)" | default "" | str trim
      # an annotation (n3 #1390): your marked-up copy of one of the thread's
      # cards, filed beside it as what changed; the card stays as it was
      let from = $s | get -o $"fu($id)_from" | default "" | into string | parse -r '^(?<n>\d+)$' | get 0?.n
      let card = if $from == null { null } else { (board).cards | get -o $from }
      let meta = if $card == null { {text: $text} } else { {text: $"Annotated card #($from)." diff: (text-diff $card.text $text) from: ($from | into int)} }
      if $text != "" { .append n3.request --meta ($meta | merge {re: ($id | into int) images: (images $s $"fu($id)") ua: (ua-of $req) at: (now)}) | ignore }
      # the box empties once its text is taken, as the request box does: left
      # in it, the text came back with the box after the answer, the pencil
      # counted it unsent, and it could be sent twice (n3 #394); and the box
      # is free again, as the request box is once its text is taken: a thread
      # still moving redraws with nothing that frees it (n3 #4074)
      {$"fu($id)": "" $"fu($id)_images": "" $"fu($id)_busy": false} | to datastar-patch-signals | to sse
    }
    ["POST" "/answer/:id"] => {
      let s = $raw | signals $req
      let c = (board).cards | get -o $id
      let i = $req.query.c? | if $in == null { null } else { into int }
      let typed = $s | get -o $"ans($id)" | default "" | str trim
      if $c != null and $c.answer == "" {
        let pick = if $i == null { $typed } else if $typed == "" { $c.choices | get $i } else { $"($c.choices | get $i)\n($typed)" }
        .append n3.answer --meta {card: ($id | into int) answer: $pick images: (images $s $"ans($id)") ua: (ua-of $req) at: (now)} | ignore
      }
      ok
    }
    ["POST" "/clear/:id"] => { .append n3.clear --meta {task: ($id | into int) undo: ($req.query.undo? == "1")} | ignore; ok }
    # the record button: POST /rec starts a take, or stops the one running
    # and answers its files; GET /rec says whether one runs
    ["GET" "/rec"] => { {recording: (rec-running)} | to json }
    ["POST" "/rec"] => { rec-toggle | to json }
    ["GET" $t] if ($t | str starts-with "/takes/") => { .static $TAKES ($req.path | str replace "/takes/" "/") }
    # a picture or file sent with a box, kept in the store: its frame's
    # content, named in its meta, and fetched back by the frame's id
    # The share target in www/manifest.webmanifest: a share from another app
    # (pai-sho's share sheet, or a browser's) lands in the Shared stack with
    # its words, and its files attached as uploads (n3 #3307).
    ["POST" "/share"] => {
      # a body whose bytes all read as text (a shared text file) arrives as a string
      let parts = form-parts ($body | default "" | into binary) ($req.headers | get -o content-type | default "")
      let urls = $parts | where {|p| $p.filename != "" and ($p.data | bytes length) > 0 } | each {|p|
        let name = $p.filename | str replace -a -r '[^A-Za-z0-9._-]' '_'
        let f = $p.data | .append n3.upload --meta {name: $name type: (if $p.type == "" { "application/octet-stream" } else { $p.type })}
        $"/uploads/($f.id)/($name)"
      }
      let words = $parts | where {|p| $p.filename == "" and $p.name in [title text url] } | each {|p| $p.data | decode utf-8 | str trim } | where $it != "" | str join "\n"
      let names = $parts | where filename != "" | get filename | str join ", "
      let text = if $words != "" { $words } else if $names != "" { $"Shared ($names)" } else { "" }
      if $text == "" and ($urls | is-empty) { return ("nothing shared" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.share --meta {text: $text images: $urls at: (now)} | ignore
      {ok: true files: ($urls | length)} | to json
    }
    ["POST" "/upload"] => {
      let name = $req.query.name? | default "file" | str replace -a -r '[^A-Za-z0-9._-]' '_'
      let f = $body | .append n3.upload --meta {name: $name type: ($req.headers | get -o content-type | default "application/octet-stream")}
      {url: $"/uploads/($f.id)/($name)"} | to json
    }
    ["GET" $u] if ($u | str starts-with "/uploads/") => {
      let fid = $u | split row "/" | get 2
      let f = .cat -T n3.upload | where id == $fid | get 0?
      if $f == null { return ("no such upload" | metadata set { merge {'http.response': {status: 404}} }) }
      let head = {content-type: $f.meta.type cache-control: "max-age=31536000, immutable" accept-ranges: bytes}
      # a byte range, as Safari asks before it plays a video (n3 #1113)
      let range = $req.headers | get -o range | default "" | parse -r '^bytes=(?<a>\d*)-(?<b>\d*)$' | get 0?
      if $range == null { return (.cas $f.hash | metadata set { merge {'http.response': {headers: $head}} }) }
      let data = .cas $f.hash | into binary
      let size = $data | bytes length
      let a = if $range.a == "" { [($size - ($range.b | into int)) 0] | math max } else { $range.a | into int }
      let b = if $range.a == "" or $range.b == "" { $size - 1 } else { [($range.b | into int) ($size - 1)] | math min }
      if $a >= $size or $a > $b { return ("" | metadata set { merge {'http.response': {status: 416 headers: {content-range: $"bytes */($size)"}}} }) }
      $data | bytes at $a..$b | metadata set { merge {'http.response': {status: 206 headers: ($head | insert content-range $"bytes ($a)-($b)/($size)")}} }
    }
    # the engine's side: its answers, and its cards' changes
    ["POST" "/respond/:id"] => {
      let b = $raw | from json
      let f = .append n3.respond --meta ($b | select -o text status steps choices | merge {task: ($id | into int) at: (now)})
      {id: (made $f)} | to json
    }
    # a task joined to a stack, {stack}, or taken out of one, {stack, out:
    # true}; a task can be in several
    ["POST" "/tasks/:id"] => {
      let s = try { $raw | from json } catch { {} }
      if ((board).cards | get -o $id) == null or ("stack" not-in ($s | columns)) { return ("A task and {stack}" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.task --meta {task: ($id | into int) stack: ($s.stack | default "" | into string) out: ($s.out? | default false)} | ignore
      {id: $id stack: $s.stack} | to json
    }
    # the engine's update of its card; with {to}, the card moves to the
    # thread of card to, a thread's first card with all of it (n3 #2921)
    ["POST" "/cards/:id"] => {
      let m = $raw | from json
      if ($m.to? | default null) != null { .append n3.move --meta {card: ($id | into int) to: ($m.to | into int)} | ignore } else { .append n3.card --meta ($m | merge {id: ($id | into int)}) | ignore }
      {ok: true id: $id} | to json
    }
    ["GET" "/cards.json"] => { (board).cards | values | sort-by id | to json }
    # clips and stacks, as n2's: POST /clips {type?, text, stack?} makes a
    # clip and answers its id; POST /clips/<id> {clip_text} saves its text
    # over (the stack's edit) and answers it drawn; POST /stacks {name,
    # clips} makes a stack (or adds to the one with that name); POST
    # /stacks/<id> {name?, clips?} changes one
    ["POST" "/clips"] => {
      let b = $raw | from json
      let text = $b.text? | default ""
      if ($text | str trim | is-empty) { return ("A clip needs text" | metadata set { merge {'http.response': {status: 400}} }) }
      let f = $text | .append n3.clip --meta {type: ($b.type? | default "Markdown") stack: ($b.stack? | default null) source: ($b.source? | default null) at: (now)}
      {id: (made $f | into string)} | to json
    }
    # An edit of a clip starts a thread of its own in each of the clip's
    # stacks, holding what changed, so it reaches the engine whatever
    # became of the thread the clip came from (n3 #255). The engine's own
    # updates pass quiet, and upkeep passes still too, which leaves the
    # clip's stacks where they were among the most recent (n3 #4081).
    ["POST" "/clips/:id"] => {
      let b = $raw | from json
      let text = $b | get -o clip_text | default ""
      let clip = (board).clips | get -o $id
      if ($text | str trim | is-empty) or $clip == null { return ("No such clip, or no text" | metadata set { merge {'http.response': {status: 400}} }) }
      let old = .cas $clip.hash
      let src = $b | get -o source
      $text | .append n3.clip.update --meta ({id: ($id | into int) at: (now)} | if $src != null { insert source $src } else { $in } | if ($b.still? | default false) { insert still true } else { $in }) | ignore
      if not ($b.quiet? | default false) and $old != $text {
        let ss = (board).stacks | values | where {|s| ($id | into int) in $s.clips }
        let d = text-diff $old $text
        let where = $ss | each {|s| $"\"($s.name)\"" } | str join ", " | if $in == "" { "" } else { $" in ($in)" }
        let tid = made (.append n3.request --meta {text: $"Edited clip #($id)($where)." diff: $d page: (if ($ss | is-empty) { "" } else { $"/stacks/($ss.0.id)/" }) images: [] ua: (ua-of $req) at: (now)})
        for s in $ss { .append n3.task --meta {task: $tid stack: ($s.id | into string) out: false} | ignore }
      }
      $text | view clip-html ($clip.type? | default '')
    }
    ["POST" "/stacks"] => {
      let b = $raw | from json
      let name = $b.name? | default "" | str trim
      if $name == "" { return ("A stack needs a name" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.stack --meta ({name: $name clips: ($b.clips? | default [] | each { into int }) task: ($b.task? | default null) at: (now)} | if $b.of?.diff? != null { insert of {diff: ($b.of.diff | each { into int })} } else { $in }) | ignore
      let s = (board).stacks | values | where {|s| ($s.name | str downcase) == ($name | str downcase) } | get 0
      {id: ($s.id | into string)} | to json
    }
    ["POST" "/stacks/:id"] => {
      let b = $raw | from json
      if ((board).stacks | get -o $id) == null { return ("No such stack" | metadata set { merge {'http.response': {status: 404}} }) }
      # {drop: <clip>}, Drop clip (n3 #3770): only the clip taken out, an
      # impulse the fold turns into the document's clips
      if $b.drop? != null {
        .append n3.stack.drop --meta {id: ($id | into int) clip: ($b.drop | into int) at: (now)} | ignore
      } else {
        .append n3.stack.update --meta ($b | select -o name clips | merge {id: ($id | into int) at: (now)}) | ignore
      }
      {id: $id} | to json
    }
    # Bookmark (n3 #4134): the clip to the top of the Bookmarks document
    ["POST" "/bookmark/:id"] => {
      if ((board).clips | get -o $id) == null { return ("No such clip" | metadata set { merge {'http.response': {status: 404}} }) }
      .append n3.bookmark --meta {clip: ($id | into int) at: (now)} | ignore
      ok
    }
    # the brand control's save (n2's POST /brand): kept as a frame
    ["POST" "/brand"] => {
      let b = try { $raw | from json } catch { null }
      if not ($b | describe | str starts-with "record") { return ("Not a JSON object" | metadata set { merge {'http.response': {status: 400}} }) }
      if ($b.reset? | default false) { .append n3.brand --meta {reset: true} | ignore; return (ok) }
      # this installation's name, shown in the top bar and the tab (n3 #1285)
      if $b.name? != null {
        let name = $b.name | into string | str trim
        if ($name | is-empty) or ($name | str length) > 40 or $name =~ '[<>&"]' { return ("A name: 1 to 40 characters, no < > & or quotes" | metadata set { merge {'http.response': {status: 400}} }) }
        .append n3.brand --meta {name: $name} | ignore
        return (ok)
      }
      if (($b.hue? | describe) not-in [int float]) or (($b.chroma? | describe) not-in [int float]) or $b.hue < 0 or $b.hue > 360 or $b.chroma < 0 or $b.chroma > 0.06 or not (($b.css? | default "") =~ $BRAND_CSS) {
        return ("Not a brand: hue 0..360, chroma 0..0.06, and the control's own CSS" | metadata set { merge {'http.response': {status: 400}} })
      }
      .append n3.brand --meta ($b | select hue chroma css) | ignore
      ok
    }
    # Web Push: the service worker at the top, so it covers the whole page;
    # n3's public key for subscribing; and each browser's subscription,
    # kept as a frame for the notify actor
    ["GET" "/sw.js"] => { open --raw ($DIR | path join www sw.js) | metadata set { merge {'http.response': {headers: {content-type: "text/javascript" cache-control: "no-cache"}}} } }
    ["GET" "/push/key"] => { open ($DIR | path join vapid.json) | get publicKey }
    ["POST" "/push/subscribe"] => {
      let s = try { $raw | from json } catch { {} }
      if ($s.endpoint? | default "" | str starts-with "https://") and ($s.keys?.p256dh? != null) and ($s.keys?.auth? != null) { .append n3.push.subscribe --meta {endpoint: $s.endpoint keys: ($s.keys | select p256dh auth)} | ignore }
      ok
    }
    ["POST" "/push/unsubscribe"] => {
      let s = try { $raw | from json } catch { {} }
      if ($s.endpoint? | default "") != "" { .append n3.push.unsubscribe --meta {endpoint: $s.endpoint} | ignore }
      ok
    }
    # what keeps a thread off the page (n3 #531): cleared, or every stack it's
    # stashed; a link to it brings it back by undoing that. A document's id
    # answers {stack}: the page opens it (n3 #3191)
    ["GET" "/reach/:id"] => {
      let b = board
      if ($b.stacks | get -o $id) != null { return ({stack: $id} | to json -r) }
      let c = $b.cards | get -o $id
      if $c == null { return ({} | to json -r) }
      let root = if $c.re == "" { $c } else { $b.cards | get -o $c.re }
      {thread: ($root.id | into string) card: ($c.id | into string) cleared: $root.cleared stashed: (view stacks-of $b $root | where {|s| "stashed" in (columns own-tags $b $s) })} | to json -r
    }
    # tags (n3 #541): put one on or take it off a thread or document,
    # POST /tag {target: "411" or "s334", tag, on}; and every tag in use
    # a tag on or off; Sleep and Wake send theirs in the address, the page's
    # menu as JSON (n3 #804)
    ["POST" "/tag"] => {
      let m = try { $raw | from json } catch { {} } | default {} | merge $req.query | upsert on {|x| ($x.on? | default true | into string) != "false" }
      if ($m.target? | default "" | into string) == "" or ($m.tag? | default "" | str trim) == "" { return ("A tag needs a target and a tag" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.tag --meta ({target: ($m.target | into string) tag: ($m.tag | str trim | str downcase) on: ($m.on? | default true) at: (now)} | merge ([until after note] | where {|k| ($m | get -o $k) != null } | reduce --fold {} {|k, acc| $acc | insert $k ($m | get $k) })) | ignore
      ok
    }
    ["GET" "/tags.json"] => { let b = board; $b.tags? | default {} | values | flatten | append [stashed cleared] | uniq | sort | to json -r }
    ["GET" "/search"] => { search (board) ($req.query.q? | default "") --f (if ($req.query.f? == null) { null } else { filter-of $req.query.f }) | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} } }
    ["GET" $d] if ($req.path =~ '^/diff/\d+/\d+/?$') => {
      let ids = $req.path | parse -r '^/diff/(?<a>\d+)/(?<b>\d+)' | first
      let html = diff-page (board) ($ids.a | into int) ($ids.b | into int)
      if $html == null { "No such document" | metadata set { merge {'http.response': {status: 404}} } } else { $html }
    }
    ["GET" "/stacks.json"] => { (board).stacks | values | sort-by id | to json }
    # a clip's versions, each drawn, oldest first, for stepping back through
    # them (n3 #1108): all at once, so each step after the first is instant
    ["GET" $p] if ($req.path =~ '^/clips/\d+/versions/$') => {
      let clip = (board).clips | get -o ($req.path | parse -r '^/clips/(?<c>\d+)/' | get 0.c)
      if $clip == null { return ("No such clip" | metadata set { merge {'http.response': {status: 404}} }) }
      1..($clip.versions? | default [] | length) | each {|n| $clip | view clip-version $n } | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    ["GET" "/clips.json"] => {
      let only = $req.query.only? | default "" | split row "," | where $it != ""
      (board).clips | values | where {|c| ($only | is-empty) or (($c.id | into string) in $only) } | each {|c| $c | insert text (.cas $c.hash | into string) } | to json
    }
    # what n2's pages ask of every server, which n3 has no part of
    _ => { "No such page" | metadata set { merge {'http.response': {status: 404}} } }
  }
}

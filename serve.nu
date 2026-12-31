# n3's server. http-nu runs it on the xs store it opens. fold.nu folds the
# store's frames into the board, and view.nu and templates/ draw it.
#
#   http-nu --datastar-rocket --services --tls cert.pem --store ./store 127.0.0.1:3093 serve.nu
#
# --datastar-rocket serves Datastar with Rocket, which nu_plugin_ghostty's
# terminal element is built on; the pages name it "datastar" in an import
# map (templates/base.html).
use http-nu/datastar *
use fold.nu
use fold.nu [board]
use view.nu
use design.nu
use diff.nu
use rows.nu
use markdown.nu [diff-figure]
use columns.nu
use search.nu
use shapes.nu
use types
use markdown.nu [diff-file]
use penstar/penstar.nu
use iphone/iphone.nu
use terminal.nu
use acts.nu
use menu.nu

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
# The board's terminals, when http-nu loaded nu_plugin_ghostty (terminal.nu).
let TERM_ON = terminal on
# The clanker's terminal, the board's last column (n3 #6918), or why the
# board has none, where the plugin it loaded is too old (terminal.nu).
let CLANKER_COL = terminal shown
let TERM_LACK = terminal outdated
if $TERM_ON { terminal follow }
# The plugin's element, <ghostty-term>, and its stylesheet, which the board
# serves at /ghostty/<name>, as the plugin it runs was built with them.
let TERM_FILES = if $TERM_ON { terminal files } else { [] }

# A board that never held anything starts with one stack, so a newcomer
# has a stack to read, select and ask about (n3 #8097). These are the frames
# that give out the board's first number, so once any was written, the
# stack never comes back, cleared or not. The document takes number 1. Neither
# frame is a request, so the clanker is asked nothing. N3_EMPTY=1 leaves a new
# board empty, as the contract's are.
if ($env.N3_EMPTY? | is-empty) and ([n3.request n3.fork n3.share n3.clip n3.stack] | all {|t| .cat -T $t --limit 1 | is-empty }) {
  let text = open --raw ($DIR | path join templates getting-started.md) | if $TERM_ON { $in + (open --raw ($DIR | path join templates getting-started-terminal.md)) } else { $in }
  $text | .append n3.clip --meta {type: "Markdown" at: (now)} | ignore
  .append n3.stack --meta {name: "Getting started" clips: [1] at: (now)} | ignore
}

# Each actor, service and action is registered with the store only when its
# script has changed. http-nu runs them only when it is started with --services.
# One that stopped on an error stays stopped through a restart, and so does one
# the store called invalid, as it does when the board stops while that one is
# starting (n3 #4403). Either is registered again, which starts it (n3 #4977).
def register [name: string, file: string, fill: record = {}] {
  let script = $fill | items {|k, v| [$k $v] } | reduce --fold (open --raw ($DIR | path join $file)) {|x, t| $t | str replace -a $x.0 $x.1 }
  let made = .cat -T $"xs.($name).create" | last
  let failed = [fin.error invalid] | each {|end| .cat -T $"xs.($name).($end)" | last | get id? | default "" } | math max
  if $made == null or (.cas $made.hash | into string) != $script or $failed > $made.id { $script | .append $"xs.($name).create" | ignore }
}
register actor.n3notify actors/notify.nu {N3_DIR: $DIR DENO: (which deno | get 0?.path | default "deno") SEND: ($DIR | path join tools push send.ts)}
register actor.n3stash actors/stash.nu
register actor.n3cols actors/columns.nu {N3_DIR: $DIR}
register actor.n3namer actors/namer.nu {NAMER: ($env.N3_NAMER? | default ($DIR | path join local bin n3-namer))}
register actor.n3search actors/search.nu {N3_DIR: $DIR}
register actor.n3keep actors/keep.nu {N3_DIR: $DIR}
register service.n3pulls services/pulls.nu {N3_DIR: $DIR}
register service.n3meaning services/meaning.nu {N3_DIR: $DIR}
register action.proofread actions/proofread.nu {HAIKU: ($env.N3_HAIKU? | default ($env.HOME | path join .local bin claude))}

# The id the fold gave the card, document or stack that frame f made. It is
# found by its frame, not taken as the newest id, because another write can
# land between the append and this read (n3 #1362).
def made [f: record]: nothing -> any {
  let b = board
  [($b.cards | values) ($b.clips | values) ($b.stacks | values)] | flatten | where {|x| ($x.frame? | default "") == $f.id } | get 0?.id
}
def now [] { date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }
def text-diff [a: string, b: string]: nothing -> string {
  let fa = mktemp -t n3diff.XXXXXX; let fb = mktemp -t n3diff.XXXXXX
  $a | save -f $fa; $b | save -f $fb
  let d = ^diff -U2 $fa $fb | complete | get stdout | lines | skip 2 | where {|l| not ($l | str starts-with '\') } | str join "\n"
  rm -f $fa $fb
  $d
}
# With <sig>_from beside its text, a follow-up is the person's marked-up copy
# of that card or document, an annotation (n3 #1390). It is filed as what
# changed, and the card or document stays as it was. Null for any other.
def annotation [s: record, sig: string]: nothing -> any {
  let id = $s | get -o $"($sig)_from" | default "" | into string | parse -r '^(?<n>\d+)$' | get 0?.n
  let c = if $id == null { null } else { board | fold item $id }
  if $c == null { return null }
  let card = $c.kind? != null
  let was = if $card { $c.text } else { .cas $c.hash | into string }
  let file = if $card { null } else { $was | diff-file }
  let what = if $card { $"card #($id)" } else if $file == null { $"document #($id)" } else { $"document #($id), the diff of ($file.path)" }
  {text: $"Annotated ($what)." diff: (text-diff $was ($s | get $sig)) from: ($id | into int)}
}
# A hash of the files in www/ that pages load, taken as the server starts.
# It goes in their addresses, so a browser fetches them again after a change.
# /sse sends the stylesheet links too, so an open page takes up a new
# stylesheet when it reconnects (n3 #1454).
let CSS_REV = [common.css web.css ios.css send-files.js conn.js cards.js sleep.js chess.js ink-crop.js term.js vim.js] | each {|f| open --raw ($DIR | path join www $f) } | append ($TERM_FILES | get body) | str join | hash md5 | str substring 0..<8
# The terminal element's stylesheet goes before the board's own, whose rules
# for it (www/common.css) give it the board's font and colours.
let TERM_CSS = if $TERM_ON { $'<link rel="stylesheet" href="/ghostty/ghostty-term.css?v=($CSS_REV)">' } else { "" }
def css-link []: nothing -> string { $'<link id="common-css" rel="stylesheet" href="/static/common.css?v=($CSS_REV)"><link id="web-css" rel="stylesheet" href="/static/web.css?v=($CSS_REV)">' }
let BOOT = random chars --length 8
def filter-of [q: any]: nothing -> list {
  let q = $q | default "-cleared,-stashed" | into string
  $q | split row "," | each { str trim | str downcase } | where $it not-in ["" "-"] | each {|x| if ($x | str starts-with "-") { {tag: ($x | str substring 1..) not: true} } else { {tag: $x not: false} } }
}
def filter-key [q: any]: nothing -> string { filter-of $q | each {|x| if $x.not { $'-($x.tag)' } else { $x.tag } } | str join ',' }
# A page draws in full only the columns near the one in the middle of its
# window, AROUND on each side, a double-width column counting as two. Every
# other column is sent empty, so the row keeps its width and its order
# (n3 #3831).
const AROUND = 5
def near [ids: list, focus: string, wide: list, was: list = []]: nothing -> list {
  # The address /212 names stack 212, whose column is s212. A thread and
  # a stack never share a number, so either form matches. A focus that
  # has left the row, as a Clear takes it, keeps its place in the row as it
  # was, where the column that takes its place now stands, so the redraw
  # doesn't empty the column you land on (n3 #5266).
  let at = {|xs| $xs | enumerate | where {|e| $e.item == $focus or $e.item == $"s($focus)" } | get 0?.index }
  let i = do $at $ids | default ([(do $at $was | default 0) (($ids | length) - 1)] | math min | [$in 0] | math max)
  let side = {|xs| $xs | reduce --fold {room: $AROUND ids: []} {|x, acc| let w = if $x in $wide { 2 } else { 1 }; if $acc.room >= $w { {room: ($acc.room - $w) ids: ($acc.ids | append $x)} } else { $acc | update room 0 } } | get ids }
  do $side ($ids | take $i | reverse) | append ($ids | skip $i | first 1) | append (do $side ($ids | skip ($i + 1)))
}
def far [r: record]: nothing -> string {
  let open = $r.html | str trim | parse -r '^(?<t><section[^>]*)>' | get 0?.t
  if $open == null { return $r.html }
  let name = if $r.kind == stack { $r.meta.name? } else { $r.meta.ask? } | default "" | str replace -a '&' '&amp;' | str replace -a '"' '&quot;' | str replace -a '<' '&lt;'
  $"($open | str replace -r 'niri-col([ \"])' 'niri-col far$1') data-name=\"($name)\"></section>"
}
# A stack of more than DOCS documents is sent the same way: in full only the
# documents near what its column shows, which the page reports, and every other
# one empty at its guessed height (n3 #4094). want has, by column, the ids
# the page reported. A page that hasn't yet is at the document its address
# names, given as its id alone, or at the stack's foot, where a column opens.
# Null is a column sent whole.
const DOCS = 24
def docs-of [r: record, want: record]: nothing -> any {
  if $r.kind != stack or $r.parts? == null { return null }
  let ids = $r.parts | from json | get cards.id
  if ($ids | length) <= $DOCS or "" in $ids { return null }
  let w = $want | get -o $r.id | default []
  if ($w | describe) == string {
    let i = $ids | enumerate | where item == $w | get 0?.index
    if $i != null { return ($ids | skip ([0 ($i - 6)] | math max) | first 13) }
  } else {
    let near = $ids | where $it in $w
    if ($near | is-not-empty) { return $near }
  }
  $ids | last 12
}
def far-doc [c: record]: nothing -> string { $'<section class="thread doc-card" data-tall="($c.tall)"><div id="c-($c.id)" class="card response far" style="--tall:($c.tall)px"></div></section>' }
# A drawn column with only docs in full, all of them when null.
def with-docs [r: record, docs: any]: nothing -> string {
  if $docs == null { return $r.html }
  let html = $r.html
  let cards = $r.parts | from json | get cards
  let from = $cards | first | get at
  let to = $cards | last | $in.at + $in.len
  let cut = columns cutter $html
  [($html | str substring 0..<$from)] | append ($cards | each {|c| if $c.id in $docs { do $cut $c } else { far-doc $c } }) | append ($html | str substring $to..) | str join
}
# The documents a page's address says it is at: {s212: "215"} for /212/215.
def docs-at [path: string]: nothing -> record {
  $path | parse -r '^/(?<n>\d+)/(?<d>\d+)' | get 0? | if $in == null { {} } else { {$"s($in.n)": $in.d} }
}
def focus-of [path: string]: nothing -> string {
  $path | parse -r '^/(?<n>\d+)' | get 0?.n | default ""
}
# The board a page draws, read from a table of drawn columns, n3_cols unless
# another is named (n3 #4243). SQLite picks the columns the filter shows,
# newest first, so only those rows come back to Nushell. The rest of the
# board comes back as small answers: the lanes the head counts, the
# stacks' names, and the brand and thread names rows.
def board-rows [f: list, --table: string = "n3_cols"]: nothing -> record {
  let q = {|sql, p| try { stor open | query db $sql -p $p } catch { [] } }
  let parse = {|r| $r | update tags { from json } | update meta { from json } }
  let fits = $f | each {|x| $"EXISTS \(SELECT 1 FROM json_each\(tags\) WHERE value = ?\) = (if $x.not { 0 } else { 1 })" }
  let where = ["kind IN ('task', 'stack')"] | append $fits | str join " AND "
  {
    f: $f
    shown: (do $q $"SELECT * FROM ($table) WHERE ($where) ORDER BY ms DESC, rowid DESC" ($f | get tag) | each $parse)
    empty: (do $q $"SELECT 1 FROM ($table) LIMIT 1" [] | is-empty)
    lanes: (do $q $"SELECT json_extract\(meta, '$.lane'\) AS lane FROM ($table) WHERE kind = 'task' AND NOT COALESCE\(json_extract\(meta, '$.cleared'\), 0\)" [])
    names: (do $q $"SELECT id, json_extract\(meta, '$.name'\) AS name FROM ($table) WHERE kind = 'stack'" [] | reduce --fold {} {|r, acc| $acc | upsert $r.id $r.name })
    extra: (do $q $"SELECT * FROM ($table) WHERE id IN \('brand', 'titles'\)" [] | each $parse)
  }
}
# tail goes at the end of the row: the clanker's column (terminal.nu), which
# the page lays out after every other column (web.css).
def board-view [r: record, --around: any, --tail: string = ""]: nothing -> record {
  let cs = $r.shown
  let near = if $around == null { null } else { near ($cs | get id) $around.focus $around.wide ($around.was? | default []) }
  let full = $cs
  let want = $around.docs? | default {}
  let cs = if $near == null { $cs } else { $cs | each {|r| if $r.id in $near { $r | insert docs (docs-of $r $want) } else { $r | update html (far $r) } } }
  let shown = $cs | where kind == task
  let tabs = $cs | where kind == stack | each {|s| let mine = $shown | where {|t| $s.id in $t.meta.stacks }; {id: $s.id name: $s.meta.name short: $s.meta.short n: ($mine | length) ms: ($mine | get ms | append $s.ms | math max)} }
  let titles = $r.extra | where id == titles | get 0?.meta | default {}
  let tabs = $tabs | append ($shown | where {|t| $t.meta.stacks? | default [] | is-empty } | each {|t| let name = $titles | get -o $t.id | default ($t.meta.ask? | default $t.id); {id: $t.id name: $name short: $name n: 0 ms: $t.ms} }) | sort-by ms --reverse
  {
    rows: $cs full: $full near: $near
    counts: (view counts $r.lanes)
    # No rows at all means the columns actor is still reading the store after a start.
    cols: (if $r.empty { '<div id="niri-cols"><p class="sv-help" id="starting">Reading the board.</p></div>' } else if ($cs | is-empty) { $'<div id="niri-cols"><p class="sv-help">No open threads.</p>($tail)</div>' } else { $"<div id=\"niri-cols\">($cs | each {|r| with-docs $r $r.docs? } | str join "\n")($tail)</div>" })
    tabs: ({tabs: $tabs focus: ($r.f | where {|x| not $x.not and $x.tag =~ '^s?\d+$' } | get 0?.tag | default '')} | .mj render $tabs_tpl)
  }
}
# Empty until the columns actor has drawn the board after a start. It then
# sends n3.cols {all: true}, and each open page gets the whole board.
def live-rows []: nothing -> list {
  try { stor open | query db "select * from n3_cols" } catch { [] } | each {|r| $r | update tags { from json } | update meta { from json } }
}
# A made-up board, as /design draws, is put in a table of its own and read
# the same way, then the table is dropped.
def cols [b: record, f: list, --around: any, --tail: string = ""]: nothing -> record {
  let t = $"n3_cols_(random chars --length 12 | str downcase)"
  stor create --table-name $t --columns {id: str kind: str ms: int tags: str html: str meta: str} | ignore
  for r in (columns rows $b $column_tpl $doc_card_tpl | reject parts cards | append (columns titles-row $b)) { stor insert --table-name $t --data-record ($r | update tags { to json -r } | update meta { to json -r }) | ignore }
  let v = board-view (board-rows $f --table $t) --around $around --tail $tail
  stor open | query db $"DROP TABLE ($t)" | ignore
  $v
}
def names-of [r: record]: nothing -> record { $r.extra | where id == titles | get 0?.meta | default {} | merge $r.names }
# One of a stack's documents, in full or empty as row's docs say. It is drawn
# in a section around its card.
def doc-patch [row: record, c: record]: nothing -> record {
  if $row.docs? == null or $c.id in $row.docs { $row.html | str substring $c.at..<($c.at + $c.len) } else { far-doc $c }
  | to datastar-patch-elements --selector $"#nc-($row.id) .doc-card:has\(> #c-($c.id)\)"
}
# A column still shown is morphed in place, and the page sorts its columns
# by data-ms, so a column whose time changed slides to its new place. A move
# sent as a remove and an insert lost the column (n3 #933).
# cards has, by column, the cards that changed where only they and the head
# did (actors/columns.nu), and such a column is sent as those. A card can stand
# in two columns, so each is found within its own.
def patches [rows: list, was: list, ids: list, cards: record = {}]: nothing -> list {
  let now = $rows | get id
  let gone = $ids | where {|i| $i in $was and $i not-in $now } | each {|i| "" | to datastar-patch-elements --selector $"#nc-($i)" --mode remove }
  let placed = $now | enumerate | where {|e| $e.item in $ids } | reverse | each {|e|
    let row = $rows | get $e.index
    let html = $row.html
    let few = $cards | get -o $e.item
    if $few != null and $e.item in $was {
      let parts = $row.parts | from json
      let cut = columns cutter $html
      return ($parts.cards | where id in $few | each {|c|
        if ($e.item | str starts-with "s") { doc-patch $row $c } else { do $cut $c | to datastar-patch-elements --selector $"#nc-($e.item) #c-($c.id)" }
      } | prepend (do $cut $parts.head | to datastar-patch-elements))
    }
    let html = with-docs $row $row.docs?
    let next = $now | get -o ($e.index + 1)
    [(if $e.item in $was { $html | to datastar-patch-elements } else if $next == null { $html | to datastar-patch-elements --selector "#niri-cols" --mode append } else { $html | to datastar-patch-elements --selector $"#nc-($next)" --mode before })]
  }
  $placed | reduce --fold $gone {|xs, acc| $acc | append $xs }
}
def glance [v: record]: nothing -> string {
  let tasks = $v.rows | where kind == task
  {counts: $v.counts first: ([needs finished moving] | reduce --fold {} {|k, acc| $acc | insert $k ($tasks | where {|r| $r.meta.lane? == $k } | get 0?.id | default "") })} | .mj render $glance_tpl
}
def chips [f: list, names: record]: nothing -> string {
  let terms = $f | each {|x| if $x.not { $"-($x.tag)" } else { $x.tag } }
  $'<span id="filter-chips" class="filter-chips" data-f="($terms | str join "," | view esc-html)"><button type="button" class="chip" id="filter-add" data-menu="filter" title="the filter: change it">(chip-label $f $names | view esc-html)<span aria-hidden="true">▾</span></button></span>'
}
# What the filter chip says: All, Open for the usual board, or its terms.
def chip-label [f: list, names: record]: nothing -> string {
  let terms = $f | each {|x| if $x.not { $"-($x.tag)" } else { $x.tag } }
  let say = {|g| if $g =~ '^s?\d+$' { $names | get -o $g | default $g } else { $g } }
  let extra = $terms | where $it not-in [-cleared -stashed] | each {|x| if ($x | str starts-with "-") { $"not (do $say ($x | str substring 1..))" } else { do $say $x } }
  let dropped = [cleared stashed] | where {|g| $"-($g)" not-in $terms and $g not-in $terms }
  if ($terms | is-empty) { "All" } else { $extra | append $dropped | if ($in | is-empty) { "Open" } else { str join ", " } }
}
# The columns a filter shows, in the board's order, as Find stack lists them.
def menu-cols [f: list]: nothing -> list {
  let b = board
  board-rows $f | get shown | each {|r| if $r.kind == stack { {id: $r.id name: $"Stack ($r.meta.name? | default '')"} } else {
    {id: $r.id name: $"#($r.id) ($b.cards | get -o $r.id | get -o text | default '' | str replace -a -r '\s+' ' ' | str trim | acts cut)"}
  } }
}
# A story's ids start at 900000, far past any real card's, so what a
# button in a story sends names no card, and the board ignores it (n3 #806).
def design-page [b: record, slug: string, --bare]: nothing -> string {
  let entry = $design.CATALOG | where slug == $slug | first
  let stories = if $slug == "filter" {
    $design.FILTERS | each {|x| {label: $"($x.label): `/?f=($x.q)`" html: $'<div class="bar">(chips (filter-of $x.q) ($b.stacks | values | reduce --fold {} {|t, acc| $acc | insert $"s($t.id)" $t.name }))</div>'} }
  } else {
    design stories $slug | enumerate | each {|e|
      if ($e.item.html? != null) { {label: $e.item.label html: $e.item.html} } else if ($e.item.diff? != null) { {label: $e.item.label html: (diff-html $e.item.diff.a $e.item.diff.b)} } else {
        let d = design board (900000 + ($e.index + 1) * 1000) (do $e.item.frames (900000 + ($e.index + 1) * 1000))
        let v = cols $d (if $e.item.focus? == null { [] } else { filter-of (do $e.item.focus (900000 + ($e.index + 1) * 1000)) }) --around (if $e.item.around? == null { null } else { {focus: (do $e.item.around (900000 + ($e.index + 1) * 1000)) wide: []} }) --tail ($e.item.tail? | default "")
        let cols = if ($e.item.pick? | default "") == "head" { $v.cols | str replace -r 'class="((?:[^"]* )?niri-col)([ "])' 'class="$1 here whole$2' | str replace 'class="stack-head"' 'class="stack-head picked"' } else { $v.cols }
        # A Penstar story with `ink` stands in for Pai Sho, which offers Fast
        # ink, on or off (n3 #5849).
        let ink = if $e.item.ink? == null { "" } else { "<script>window.paisho = {ink: () => Promise.resolve(" + ($e.item.ink | into string) + "), strokes: () => Promise.resolve([])};</script>" }
        # One with `tap` taps what it names a moment after the page loads, to
        # show what a tap opens; a tap at the next frame never came in a frame
        # below the fold (n3 #5845).
        let ink = if $e.item.tap? == null { $ink } else { $ink + "<script>addEventListener('load', () => setTimeout(() => document.querySelector('" + $e.item.tap + "')?.click(), 300));</script>" }
        # One with `page` turns to the page it names, as a frame has no
        # address to keep it; past the last, it stops there (n3 #5888).
        let ink = if $e.item.page? == null { $ink } else { $ink + "<script>addEventListener('load', () => setTimeout(() => { for (let i = 1; i < " + ($e.item.page | into string) + "; i++) document.dispatchEvent(new KeyboardEvent('keydown', {key: 'ArrowRight'})); }, 300));</script>" }
        let html = if $e.item.phone? != null { $'<div class="phone-frame">(iphone draw $d (do $e.item.phone (900000 + ($e.index + 1) * 1000)) --sheet=($e.item.sheet? | default false) --item (if $e.item.item? == null { '' } else { do $e.item.item (900000 + ($e.index + 1) * 1000) | into string }) --pick ($e.item.pick? | default ''))</div>' } else if $e.item.home? != null { $'<div class="phone-frame">(iphone home $d {|q| search find-in $d $q } ($e.item.home.q? | default ""))</div>' } else if $e.item.penstar? != null { $'<div class="penstar-frame"><iframe title="the Penstar" srcdoc="(penstar draw $d (do $e.item.penstar (900000 + ($e.index + 1) * 1000)) --still --search {|q| search find-in $d $q } | str replace '<head>' $'<head>($ink)' | view esc-html)"></iframe></div>' } else if $e.item.compose? != null { $'<div class="phone-frame">(if $e.item.compose == follow { iphone follow 1 --open } else { iphone compose --open })</div>' } else if ($e.item.part? | default "") == "tabs" { $'<div class="bar">(if $e.item.drafts? == null { $v.tabs } else { do $e.item.drafts (900000 + ($e.index + 1) * 1000) | reduce --fold $v.tabs {|id, h| $h | str replace $'data-id="($id)"' $'data-id="($id)" data-draft' } })</div>' } else if $e.item.menu? != null { $'<div id="niri-menu" data-from="file" style="inline-size: 28rem">(menu draw $d (menu state (do $e.item.menu (900000 + ($e.index + 1) * 1000))) {} | get rows)</div>' } else { ($e.item.controls? | default "") + $cols + ($e.item.after? | default "") }
        {label: $e.item.label html: $html}
      }
    }
  }
  {
    title: $"n3 design: ($entry.title)" description: $entry.desc current: "/design/" rev: $CSS_REV pages: [] nav_rev: "" brand: "n3"
    brand_css: ($b.brand.css? | default "") brand_pick: (if $b.brand?.hue? == null { null } else { $b.brand | select hue chroma } | to json -r) own_stream: true datastar: $DATASTAR_ROCKET_JS_PATH icons: (view icons) sid: "" page_script: "" term_css: $TERM_CSS
    glance: "" brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a> <a href=\"/design/\">design</a>" local_bar: (local-bar) rename_area: "" rename_box: ""
    catalog: ($design.CATALOG) slug: $slug entry: $entry stories: $stories bare: $bare
    slugs: ($design.CATALOG | get slug | to json -r) slug_js: ($slug | to json -r)
  } | .mj render $design_tpl
}
def diff-html [a: record, b: record]: nothing -> string { $'<div class="stack-diff">(diff cards $a $b {|c| {c: $c} | .mj render $doc_card_tpl } | str join)</div>' }
def diff-page [b: record, ia: int, ib: int]: nothing -> string {
  let a = diff side $b $ia
  let z = diff side $b $ib
  if $a == null or $z == null { return null }
  {
    title: $"n3: ($a.name) and ($z.name)" description: "two stacks compared" current: "" rev: $CSS_REV pages: [] nav_rev: "" brand: "n3"
    brand_css: ($b.brand.css? | default "") brand_pick: (if $b.brand?.hue? == null { null } else { $b.brand | select hue chroma } | to json -r) own_stream: true datastar: $DATASTAR_ROCKET_JS_PATH icons: (view icons) sid: "" page_script: "" term_css: $TERM_CSS
    glance: "" brand_link: "<a id=\"brand-name\" href=\"/\" class=\"brand\">n3</a>" local_bar: (local-bar) rename_area: "" rename_box: ""
    a: $a b: $z cards: (diff-html $a $z)
  } | .mj render $diff_tpl
}
# This host's own pills in the top bar, beside the connection's status: the
# newest frame on n3.local-bar, appended by a script under local/ with
# --meta {pills: [{text, title}]}. A host with no such script draws an empty
# slot. The stream sends the slot again on each new frame.
def local-bar [frame?: record]: nothing -> string {
  let last = if $frame == null { .last n3.local-bar } else { $frame }
  let pills = if $last == null { [] } else { $last.meta?.pills? | default [] }
  let inner = $pills | each {|p| $'<span class="local-pill" title="($p.title? | default "" | into string | view esc-html)">($p.text? | default "" | into string | view esc-html)</span>' } | str join
  $'<span id="local-bar" class="local-bar">($inner)</span>'
}
def page [fq: any = null, path: string = "/"]: nothing -> string {
  let f = filter-of $fq
  let r = board-rows $f
  let at = focus-of $path
  let v = board-view $r --around {focus: $at wide: [] docs: (docs-at $path)} --tail $CLANKER_COL
  # The id of this page's stream, which its focus reports name (POST /view/<id>),
  # and its reports of the terminals it shows (POST /term/shows/<id>).
  let vid = random int 100000000..999999999
  let brand = $r.extra | where kind == brand | get 0? | default {html: "" meta: {}}
  let name = $brand.meta.name? | default "n3"
  {
    title: $name description: "" current: "/" rev: $CSS_REV pages: [] nav_rev: "" brand: $name
    brand_css: $brand.html brand_pick: (if $brand.meta.hue? == null { null } else { $brand.meta | select hue chroma } | to json -r) own_stream: false datastar: $DATASTAR_ROCKET_JS_PATH icons: (view icons) sid: "" page_script: "/static/push.js" term_css: $TERM_CSS
    glance: (glance $v) request_area: (view busy-area input) request_box: (view send-box input "/request?focus=" "New request")
    brand_link: $"<a id=\"brand-name\" href=\"/\" class=\"brand\">($name)</a>" local_bar: (local-bar) rename_area: "" rename_box: ""
    live: $v.cols tabs_html: $v.tabs sse: $"/sse?f=(filter-key $fq | url encode)&v=($vid)&at=($path | url encode)" view: $vid around: $AROUND filter_html: (chips $f (names-of $r))
    term: $TERM_ON
  } | .mj render $page_tpl
}
def brand-style [r: record]: nothing -> string { $"<style id=\"brand-css\">($r.extra | where kind == brand | get 0?.html | default '')</style>" }
# The only CSS the brand control may save: neutral colours, light and dark.
const BRAND_CSS = '^:root \{ (--neutral-\d{1,2}(-on|-dim)?: #[0-9a-f]{6}; )+\} :root\.dark \{ (--neutral-\d{1,2}(-on|-dim)?: #[0-9a-f]{6}; )+\}$'
def signals [req: record]: string -> record { let r = $in; if ($r | is-empty) { {} } else { $r | from datastar-signals $req | default {} } }
def ok [] { null | metadata set { merge {'http.response': {status: 204}} } }
# A post whose shape is wrong: 400, with each problem (n3 #4975).
def refused [problems: list<string>] { {error: "refused: its shape is wrong" problems: $problems} | to json -r | metadata set { merge {'http.response': {status: 400 headers: {content-type: application/json}}} } }
# The record button's takes (tools/n3-rec). Each is a folder of takes/ named
# for when it started, with the screen in screen.mp4 and every key, pointer
# move, click and scroll in events.jsonl. takes/current names the take
# running now. N3_REC is the command that starts one into a folder.
const TAKES = path self takes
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
def ua-of [req: record]: nothing -> string { $req.headers | get -o user-agent | default "" }
# Which of the board's terminals a /term address names (terminal.nu).
def term-of [req: record]: nothing -> string { if ($req.path | str starts-with "/term/clanker/") { terminal clanker-name } else { "quake" } }

# Recent… (n3 #2873) lists the changes made on the board's pages, newest
# first, each with an undo. A page's change is a frame whose user agent is a
# browser's: the clanker changes the board with curl and nu, and its actors
# write frames with none. A thread's Bring back also tags it not cleared, as
# older threads were cleared by tag, so that tag is left out as the same change.
const UNDOABLE = [n3.clear n3.tag n3.stack.drop n3.clip.update]
def thread-name [b: record, k: string]: nothing -> string {
  if ($k | str starts-with "s") { return $"stack “($b.stacks | get -o ($k | str substring 1..) | get -o name | default $k)”" }
  let t = $b.titles? | default {} | get -o $k | default ($b.cards | get -o $k | get -o text | default "" | lines | get 0? | default "" | str substring --grapheme-clusters 0..39)
  $"#($k) “($t)”"
}
def change-label [b: record, f: record]: nothing -> string {
  let m = $f.meta
  match $f.topic {
    "n3.clear" => { let x = thread-name $b ($m.task | into string); if ($m.undo? | default false) { $"Brought back ($x)" } else { $"Cleared ($x)" } }
    "n3.tag" => {
      let x = thread-name $b ($m.target | into string)
      let on = $m.on? | default true
      match $m.tag {
        "stashed" => (if $on { $"Stashed ($x)" } else { $"Unstashed ($x)" })
        "cleared" => (if $on { $"Cleared ($x)" } else { $"Brought back ($x)" })
        _ => (if $on { $"Tagged ($x) ($m.tag)" } else { $"Took the tag ($m.tag) off ($x)" })
      }
    }
    "n3.stack.drop" => { let k = if ($b.clips | get -o ($m.clip | into string)) == null { "card" } else { "document" }; let x = thread-name $b (if ($b.stacks | get -o ($m.id | into string)) == null { $m.id | into string } else { $"s($m.id)" }); if ($m.undo? | default false) { $"Put ($k) #($m.clip) back in ($x)" } else { $"Dropped ($k) #($m.clip) from ($x)" } }
    "n3.clip.update" => {
      let x = [...($b.stacks | values | insert key { $"s($in.id)" }) ...($b.cards | values | where re == "" | insert key { $in.id | into string })] | where {|s| ($m.id | into int) in ($s.clips? | default [] | each { into int }) } | get 0?.key | if $in == null { "" } else { $" in (thread-name $b $in)" }
      if $m.undid? == null { $"Edited document #($m.id)($x)" } else { $"Took back an edit of document #($m.id)($x)" }
    }
    _ => $f.topic
  }
}
def recent [b: record, n: int]: nothing -> list<record> {
  let fs = $UNDOABLE | each {|t| .cat -T $t | last 200 } | flatten
    | where {|f| ($f.meta.ua? | default "") starts-with "Mozilla/" }
    | where {|f| not ($f.topic == "n3.tag" and $f.meta.tag? == "cleared" and not ($f.meta.target | into string | str starts-with "s")) }
    | sort-by id --reverse | first $n
  # Newest first, an undo that still stands marks the change it undid as
  # undone; an undo itself undone marks nothing.
  let undone = $fs | reduce --fold [] {|f, acc| if $f.id not-in $acc and $f.meta.undid? != null { $acc | append $f.meta.undid } else { $acc } }
  $fs | each {|f| {frame: $f.id what: (change-label $b $f) ago: (if $f.meta.at? == null { "" } else { view ago-text ($f.meta.at | into datetime | into int | $in // 1000000) }) undone: ($f.id in $undone)} }
}
# An undo writes the change that reverses one, marked with the frame it undid.
# An edit is undone by the document's text before it, which tells the clanker
# nothing, as the clanker's own rewrites don't.
def undo [f: record, ua: string]: nothing -> nothing {
  let m = $f.meta
  let mark = {undid: $f.id ua: $ua at: (now)}
  match $f.topic {
    "n3.clear" => { .append n3.clear --meta ({task: $m.task undo: (not ($m.undo? | default false))} | merge $mark) | ignore }
    "n3.tag" => { .append n3.tag --meta ({target: $m.target tag: $m.tag on: (not ($m.on? | default true))} | merge $mark) | ignore }
    "n3.stack.drop" => { .append n3.stack.drop --meta ({id: $m.id clip: $m.clip undo: (not ($m.undo? | default false))} | merge $mark) | ignore }
    "n3.clip.update" => {
      let before = .cat -T n3.clip.update | where {|x| $x.id < $f.id and $x.meta.id == $m.id } | last
      let hash = if $before != null { $before.hash } else { (board).clips | get -o ($m.id | into string) | get -o frame | if $in == null { null } else { (.get $in).hash } }
      if $hash != null { .cas $hash | .append n3.clip.update --meta ({id: $m.id} | merge $mark) | ignore }
    }
  }
}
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
    # The video is whole only once the recorder has exited.
    for _ in 1..600 { if not (proc-alive $pid) { break }; sleep 100ms }
    let files = [screen.mp4 events.jsonl] | where {|f| $d | path join $f | path exists } | each {|f| {url: $"/takes/($stamp)/($f)" name: $"($stamp)-($f)" size: (ls ($d | path join $f) | get 0.size | into int)} }
    {recording: false files: $files}
  } else {
    let stamp = date now | format date "%Y-%m-%d-%H-%M-%S"
    let d = $TAKES | path join $stamp
    mkdir $d
    let rec = $env.N3_REC? | default ($DIR | path join tools n3-rec start.sh)
    ^sh -c '"$0" "$1" > "$1/start.log" 2>&1 &' $rec $d
    # The recorder has started once its log says "recording". It exits
    # without saying so when it fails, as when macOS hasn't given it a
    # permission yet.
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

# The board's address for an old one: /?at=, the Penstar's /?s= and /?t=,
# /requests/ and /stacks/N/ (n3 #3191). The browser carries what was after
# # across by itself.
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
  let b = board
  let c = $b.cards | get -o $at.n
  let col = if $c != null { if $c.re == "" { $at.n } else { $c.re } } else { $b.stacks | values | where {|s| ($at.n | into int) in $s.clips } | get 0?.id }
  if $col == null { $"/($f)" } else { $"/($col)/($at.n)($f)" }
}

def images [s: record, sig: string]: nothing -> list { $s | get -o $"($sig)_images" | default "" | split row " " | where {|u| ($u | str starts-with "/uploads/") or ($u | str starts-with "/takes/") } }

# POST /eval runs the Nushell it is sent and answers with its value, so n3
# can be a machine's whole front door (n3 #5800). POST /eval takes the script
# as its body; POST /eval?c=<script> takes the script in the query and hands
# it the body as its input, so content arrives without being escaped into a
# script. It runs with the board's own rights, so it is off unless N3_EVAL=1,
# for a host where reaching the port already means that much trust. Off, it
# is the board's 404.
let EVAL_ON = ($env.N3_EVAL? | default "") == "1"

{|req|
  let body = $in
  let raw = try { $body | default "" | if ($in | describe) == binary { decode utf-8 } else { into string } } catch { "" }
  if $EVAL_ON and $req.method == "POST" and $req.path == "/eval" {
    let c = $req.query | get -o c | default ""
    return (if ($c | is-empty) { .run $raw } else { $raw | .run $c })
  }
  let id = $req.path | parse -r '^/[a-z]+/(?<id>\d+)$' | get 0?.id
  let to = if $req.method == "GET" { old-place $req } else { null }
  if $to != null { return (null | metadata set { merge {'http.response': {status: 302 headers: {location: $to}}} }) }
  # The Penstar and the iPhone have pages of their own (penstar/, iphone/).
  # A request they have no route for falls through to the board's routes.
  if (penstar is-penstar $req) {
    let r = penstar route $req {|b| recent $b 30 } --search {|q| search find $q }
    if $r != null { return $r }
  }
  if (iphone is-iphone $req) {
    let r = iphone route $req {|| live-rows } $CSS_REV {|q| search find $q }
    if $r != null { return $r }
  }
  if $req.method == "GET" and $req.path =~ '^/(\d+(/\d+)?)?$' { return (page ($req.query | get -o f) $req.path) }
  match [$req.method ($req.path | str replace -r '/\d+$' '/:id')] {
    # Old addresses, still in cards' "sent from" links and in pages opened
    # before the board moved.
    ["GET" "/prototypes/niri/sse"] => { null | metadata set { merge {'http.response': {status: 301 headers: {location: ($"/sse?($req.query | url build-query)" | str replace -r '\?$' '')}}} } }
    ["GET" "/prototypes/niri/"] => { null | metadata set { merge {'http.response': {status: 301 headers: {location: ($"/?($req.query | url build-query)" | str replace -r '\?$' '')}}} } }
    # An experiment, experiments/<id>.nu, is a playground page. Its main
    # gets the live board's columns on stdin as {cols}, and prints the
    # page's body.
    ["GET" $x] if ($x | str starts-with "/experiments/") => {
      let id = $x | str replace "/experiments/" "" | str trim -c "/"
      let f = $DIR | path join experiments $"($id).nu"
      if ($id !~ '^[0-9a-z]{25}$') or not ($f | path exists) { return ("No such experiment" | metadata set { merge {'http.response': {status: 404}} }) }
      let r = board-rows (filter-of null)
      let body = {cols: (board-view $r).cols} | to json | ^nu --stdin $f
      {title: $"experiment ($id)" rev: $CSS_REV brand_css: ($r.extra | where kind == brand | get 0?.html | default "") body: $body} | .mj render $experiment_tpl
    }
    ["GET" "/design"] | ["GET" "/design/"] => { null | metadata set { merge {'http.response': {status: 302 headers: {location: $"/design/($design.CATALOG | first | get slug)"}}} } }
    ["GET" $d] if ($req.path | str starts-with "/design/") => {
      let slug = $req.path | str replace "/design/" "" | str trim -c "/"
      if $slug not-in ($design.CATALOG | get slug) { return ("No such component" | metadata set { merge {'http.response': {status: 404}} }) }
      # ?bare draws only the stories, for a document to show in a frame (n3 #1534).
      if ($req.query.bare? != null) { design-page (board) $slug --bare } else { design-page (board) $slug }
    }
    # A page POSTs /heartbeat and reads its beat back on this stream
    # (base.html). The stream sends a beat of its own the moment it opens.
    ["GET" "/sse"] => {
      let fk = filter-key ($req.query | get -o f)
      let vid = $req.query | get -o v | default "" | into string
      let path = $req.query | get -o at | default "" | into string
      let at = focus-of $path
      let docs = docs-at $path
      # The chips go first: they hold the filter the page's keys read (F,
      # Esc, Shift-click on a tab), so a key pressed as the columns change
      # already reads the new filter. WebKit can hold the end of a burst for
      # the settle 50 ms on, and chips sent last were read after the columns.
      let whole = {|v, rows, fk| [(css-link | to datastar-patch-elements) (chips (filter-of $fk) (names-of $rows) | to datastar-patch-elements) ($v.tabs | to datastar-patch-elements) ($v.cols | to datastar-patch-elements) (glance $v | to datastar-patch-elements) (brand-style $rows | to datastar-patch-elements)] }
      # The whole board goes out at xs.threshold, once the stream hears of every
      # change: read any sooner, it missed one that landed in between (n3 #9438).
      # After it, the stream sends only what changed. A move
      # of the page's focus (POST /view) sends the columns that came near in
      # full, and empties those that went far, from the columns the stream
      # last read (n3 #3831). A new filter in the page's report sends the
      # board for it, drawn around the focus (n3 #4243).
      let term = if $TERM_ON { [{ terminal ticks $vid | each { to datastar-patch-signals } }] } else { [] }
      null | interleave {
        null | interleave { .cat --follow --last 1 -T n3.cols | each {|fr| {cols: ($fr.meta? | default {})} } } { .bus sub "n3.view" | where {|e| ($e.value.v? | default "") == $vid } | each {|e| {view: $e.value} } }
        | generate {|ev, st|
        if $ev.view? != null {
          # A report older than the last one taken came in late, and changes nothing.
          if $ev.view.seq <= $st.seq { return {out: [] next: $st} }
          let had = $st.docs
          let st = $st | merge {focus: $ev.view.focus wide: $ev.view.wide docs: ($had | merge $ev.view.docs) seq: $ev.view.seq}
          if $ev.view.f? != null and $ev.view.f != $st.fk {
            let rows = board-rows (filter-of $ev.view.f)
            let v = board-view $rows --around {focus: $st.focus wide: $st.wide docs: $st.docs} --tail $CLANKER_COL
            return {out: (do $whole $v $rows $ev.view.f) next: ($st | merge {fk: $ev.view.f order: ($v.rows | get id) full: $v.full near: $v.near})}
          }
          let ids = $st.full | get id
          let near = near $ids $st.focus $st.wide
          let moved = $near | where $it not-in $st.near | append ($st.near | where $it not-in $near)
          let rows = $st.full | each {|r| if $r.id not-in $moved { $r } else if $r.id in $near { $r | insert docs (docs-of $r $st.docs) } else { $r | update html (far $r) } }
          # In a stack the page already has, only the documents that came near
          # or went far are sent.
          let docs = $st.full | where {|r| $r.id in $near and $r.id not-in $moved and ($ev.view.docs | get -o $r.id) != null } | each {|r|
            let now = docs-of $r $st.docs
            if $now == null { return [] }
            let was = docs-of $r $had
            let r = $r | insert docs $now
            $r.parts | from json | get cards | where {|c| ($c.id in $now) != ($c.id in $was) } | each {|c| doc-patch $r $c }
          } | flatten
          return {out: (patches $rows $ids $moved | append $docs) next: ($st | update near $near)}
        }
        let rows = board-rows (filter-of $st.fk)
        let v = board-view $rows --around {focus: $st.focus wide: $st.wide docs: $st.docs was: $st.order} --tail $CLANKER_COL
        let order = $v.rows | get id
        let moved = $v.near | where $it not-in $st.near | append ($st.near | where {|x| $x not-in $v.near and $x in $order })
        let ids = $ev.cols.ids? | default [] | append $moved | uniq
        let out = if ($ev.cols.all? | default false) or ($st.order | is-empty) or ($order | is-empty) { do $whole $v $rows $st.fk } else {
          # Only a column the page already has in full takes its cards alone.
          let cards = $ev.cols.cards? | default {} | items {|k, c| {k: $k c: $c} } | where {|x| $x.k in $v.near and $x.k in $st.near } | reduce --fold {} {|x, acc| $acc | insert $x.k $x.c }
          patches $v.rows $st.order $ids $cards | append [($v.tabs | to datastar-patch-elements) (glance $v | to datastar-patch-elements)] | append (if "brand" in $ids { [(brand-style $rows | to datastar-patch-elements)] } else { [] })
        }
        # A focus that left the row, as a Clear takes it, hands its place to
        # the column now standing there. A second redraw before the page
        # reports where it landed, as the Clear's follow-up for the clanker
        # makes, then keeps the same place instead of drawing around the
        # newest column and emptying the one landed on (n3 #5266, #5845).
        let at = {|xs| $xs | enumerate | where {|e| $e.item == $st.focus or $e.item == $"s($st.focus)" } | get 0?.index }
        let focus = if $st.focus == "" or (do $at $order) != null { $st.focus } else {
          let i = do $at $st.order
          if $i == null or ($order | is-empty) { $st.focus } else { $order | get ([$i (($order | length) - 1)] | math min) }
        }
        {out: $out next: ($st | merge {order: $order full: $v.full near: $v.near focus: $focus})}
      } {order: [] full: [] near: [] focus: $at wide: [] docs: $docs seq: 0 fk: $fk} | view settled
      } { .bus sub "n3.beat" | each {|e| {beat: ($e.value.n? | default "")} | to datastar-patch-signals } } { .cat --follow --new | where topic == "n3.local-bar" | each {|fr| local-bar $fr | to datastar-patch-elements } } ...$term {
        # The Actions menu's rows for this page (POST /menu): a draw older
        # than the last one sent came in late, and is dropped.
        # They sit in the menu's slot in a column, which a column's redraw
        # leaves alone (data-ignore-morph), so they replace what is there.
        .bus sub "n3.menu" | where {|e| ($e.value.v? | default "") == $vid } | generate {|e, last| if $e.value.seq < $last { {next: $last} } else {
          {out: [($e.value.head | to datastar-patch-elements --selector "#menu-head" --mode replace) ($e.value.rows | to datastar-patch-elements --selector "#menu-rows" --mode replace)] next: $e.value.seq}
        } } 0 | view settled
      }
      | prepend ({beat: $"open:($BOOT)"} | to datastar-patch-signals) | to sse
    }
    # f is the filter as the page's address has it, null for the usual one.
    ["POST" "/view/:id"] => {
      let m = $raw | from json
      {v: ($req.path | parse -r '/(?<id>\d+)$' | get 0.id) focus: ($m.focus? | default "" | into string) wide: ($m.wide? | default [] | each { into string }) docs: ($m.docs? | default {}) seq: ($m.seq? | default 0 | into int) f: (if "f" in ($m | columns) { filter-key $m.f } else { null })} | .bus pub "n3.view"
      ok
    }
    # The board's terminals (terminal.nu): /term is the drop-down's, the
    # person's own (n3 #5693), and /term/clanker the clanker's, the board's
    # last column (n3 #6918). Opening one starts its program when none runs;
    # the page asks for its rows and posts its keys.
    ["POST" "/term/open"] | ["POST" "/term/clanker/open"] => {
      if $TERM_LACK != "" { return ($TERM_LACK | metadata set { merge {'http.response': {status: 409}} }) }
      if not $TERM_ON { return ("No terminal on this board" | metadata set { merge {'http.response': {status: 404}} }) }
      terminal start (term-of $req) | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    # Which of the terminals page v shows: its stream sends the ticks of
    # those (terminal.nu ticks).
    ["POST" "/term/shows/:id"] => {
      let m = $raw | from json
      {v: ($req.path | parse -r '/(?<id>\d+)$' | get 0.id) quake: ($m.quake? | default false) clanker: ($m.clanker? | default false) seq: ($m.seq? | default 0 | into int)} | .bus pub "n3.termview"
      ok
    }
    ["GET" "/term/win"] | ["GET" "/term/clanker/win"] => {
      if $TERM_LACK != "" { return ($TERM_LACK | metadata set { merge {'http.response': {status: 409}} }) }
      let w = if $TERM_ON { terminal window (term-of $req) $req.query } else { null }
      if $w == null { return ("No terminal" | metadata set { merge {'http.response': {status: 404}} }) }
      $w | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json" cache-control: "no-store"}}} }
    }
    ["POST" "/term/input"] | ["POST" "/term/clanker/input"] => {
      if $TERM_ON { terminal input (term-of $req) ($raw | into string) | ignore }
      ok
    }
    # The Actions menu (menu.nu): the page posts what is picked and typed,
    # and its stream patches in the rows drawn for it. Proofread sends your
    # words to the proofread action (n3 #1414), and its edit streams into
    # the menu as it comes.
    ["POST" "/menu/:id"] => {
      let s = menu state ($raw | from json)
      let x = {
        recent: {|b| recent $b 30 }
        find: {|q, f| search find $q --f (if $f == null { null } else { filter-of $f }) }
        hidden: {|q, f| if $f == null { [] } else { search find $q --f (filter-of $f) --hidden } }
        cols: {|f| menu-cols (filter-of $f) }
        names: {|| names-of (board-rows (filter-of null)) }
        chip: {|f| let f = filter-of $f; chip-label $f (names-of (board-rows $f)) }
      }
      let tell = {|proof| {v: $id seq: $s.seq} | merge (menu draw (board) $s $x $proof) | .bus pub "n3.menu" }
      if not $s.proof or $s.words == "" { do $tell null; return (ok) }
      do $tell {edit: "" done: false}
      let call = $s.words | .append proofread.call | get id
      let t0 = date now
      mut edit = ""
      # The pulse lets the follow notice a stalled action, and stop.
      for f in (.cat --follow --pulse 500 --after $call) {
        if $f.topic == "proofread.recv" and $f.meta?.call? == $call {
          $edit = $edit + $f.meta.text
          do $tell {edit: $edit done: false}
        } else if $f.topic in [proofread.turn proofread.error] and ($f.meta?.frame_id? | default ($f.meta?.call_id? | default "")) == $call {
          do $tell (if $f.topic == "proofread.turn" { {edit: ($f.meta.text? | default "" | if $in == "" { $edit } else { $in }) done: true} } else { {edit: "Proofread failed" done: true} })
          break
        } else if ((date now) - $t0) > 2min {
          do $tell {edit: "Proofread failed" done: true}
          break
        }
      }
      ok
    }
    # A diff the page shows, plain in its column, with its code coloured
    # (rows.nu). Every copy of it on the page is replaced.
    ["POST" "/diff-rows"] => {
      let q = $raw | from json
      let id = $q.id? | default "" | into string
      # a diff with whitespace changes left out names its document (types/diff)
      let clip = if $q.clip? == null { null } else { (board).clips | get -o ($q.clip | into string) }
      let html = if $id !~ '^df-[0-9a-f]{32}$' { null } else if $clip != null { $clip | rows draw-quiet } else { rows draw ($q.diff? | default "" | into string) }
      if $html == null { return (null | metadata set { merge {'http.response': {status: 204}} }) }
      let n = {|k| $html | split row $'<div class="row ($k)">' | length | $in - 1 }
      # the coloured rows leave out the file's header, so what copy takes comes with them
      let raw = $q.diff? | default "" | into string | view esc-html | str replace -a "\n" "&#10;"
      diff-figure $id (do $n add) (do $n del) $html $" data-raw=\"($raw)\"" | to datastar-patch-elements --selector $"[id=\"($id)\"]" --mode replace | to sse
    }
    ["POST" "/heartbeat"] => {
      let m = $raw | from json
      {n: ($m | get -o n | default "" | into string)} | .bus pub "n3.beat"
      let t = $m.t?
      if ($t | describe | str starts-with "record") and (($t.nav? | default [] | is-not-empty) or ($t.gap? | default 0) > 100 or $t.load? != null) { .append n3.telemetry --meta $t | ignore }
      let log = $m.log? | default []
      if ($log | is-not-empty) {
        let local = $env.N3_LOCAL? | default ($DIR | path join local)
        try { mkdir $local; $log | each {|x| $"($x.t) ($m.page? | default '?') ($x.e)\n" } | str join | save --append ($local | path join client.log) }
      }
      null | metadata set { merge {'http.response': {status: 204}} }
    }
    ["GET" "/penstar/sse"] => { penstar live ($req.query | get -o at | default "/") ($req.query | get -o after | default "") }
    ["GET" "/iphone/sse"] => { iphone live ($req.query | get -o at | default "") $BOOT ($req.query | get -o v | default "") }
    ["GET" "/iphone/search"] => { iphone found $req {|q| search find $q } }
    # The Penstar's test of a stream: a count, once a second.
    ["GET" "/count/sse"] => {
      generate {|i| if $i > 1 { sleep 1sec }; {out: {id: ($i | into string) data: ($i mod 100 | fill -a r -c '0' -w 2)} next: ($i + 1)} } 1 | to sse
    }
    ["GET" "/ping"] | ["HEAD" "/ping"] => { null | metadata set { merge {'http.response': {status: 204 headers: {'cache-control': 'no-store'}}} } }
    ["GET" $f] if ($f | str starts-with "/static/") => { .static ($DIR | path join www) ($req.path | str replace "/static/" "/") }
    # The terminal element's files, from the plugin (terminal.nu files).
    ["GET" $f] if ($f | str starts-with "/ghostty/") => {
      let file = $TERM_FILES | where name == ($f | str replace "/ghostty/" "") | get 0?
      if $file == null { return ("No such file" | metadata set { merge {'http.response': {status: 404}} }) }
      $file.body | metadata set { merge {'http.response': {headers: {content-type: $file.type}}} }
    }
    ["POST" "/request"] => {
      let s = $raw | signals $req
      let text = $s.input? | default "" | str trim
      # about=1, from Follow up in a stack's Cmd+U menu, puts the request in the stack its focus is in.
      # on=1 makes it a conversation about what its focus names, which stands first in it (n3 #3073).
      # input_cover, from the Penstar's Send, is its page cropped to the ink (n3 #5824).
      let cover = $s.input_cover? | default "" | into string | parse -r '^(?<u>/uploads/\S+)$' | get 0?.u
      let f = if $text != "" { .append n3.request --meta ({text: $text page: ($req.query.page? | default "") focus: ($req.query.focus? | default "") about: (($req.query.about? | default "") == "1") on: (($req.query.on? | default "") == "1") images: (images $s input) ua: (ua-of $req) wake: true at: (now)} | if $cover != null { insert cover $cover } else { $in }) } else { null }
      # input_made is the thread the request made, which the iPhone's box opens (n3 #4078).
      {input: "" input_images: "" input_busy: false input_made: (if $f == null { "" } else { made $f | default "" | into string })} | to datastar-patch-signals | to sse
    }
    ["POST" "/fork/:id"] => {
      let b = board
      if ($b.cards | get -o $id) == null and ($b.clips | get -o $id) == null { return ("No such card or document" | metadata set { merge {'http.response': {status: 404}} }) }
      # in names the column it was picked in, a stack's or a thread's
      let lists = $b.stacks | values | append ($b.cards | values | where re == "") | where {|s| ($id | into int) in ($s.clips? | default [] | each { into int }) } | get id | each { into string }
      let at = if ($req.query.in? | default "") in $lists { $req.query.in } else { $lists | get 0? | default "" }
      let r = acts do-it $b fork {target: (if $at in $b.stacks { $"s($at)" } else { $at }) item: $id} (ua-of $req)
      if $r.error? != null { return ($r.error | metadata set { merge {'http.response': {status: 400}} }) }
      {id: $r.go} | to json
    }
    ["POST" "/followup/:id"] => {
      let s = $raw | signals $req
      let text = $s | get -o $"fu($id)" | default "" | str trim
      let meta = annotation $s $"fu($id)" | default {text: $text}
      if $text != "" { .append n3.request --meta ($meta | merge {re: ($id | into int) images: (images $s $"fu($id)") ua: (ua-of $req) wake: true at: (now)}) | ignore }
      # The box is emptied and freed once its text is taken. Text left in it
      # came back with the box after the answer, the pencil counted it
      # unsent, and it could be sent twice (n3 #394). A thread still moving
      # redraws with nothing that frees the box (n3 #4074).
      {$"fu($id)": "" $"fu($id)_images": "" $"fu($id)_busy": false} | to datastar-patch-signals | to sse
    }
    ["POST" "/answer/:id"] => {
      let s = $raw | signals $req
      let c = (board).cards | get -o $id
      let i = $req.query.c? | if $in == null { null } else { into int }
      let typed = $s | get -o $"ans($id)" | default "" | str trim
      if $c != null and $c.answer == "" {
        let pick = if $i == null { $typed } else if $typed == "" { $c.choices | get $i } else { $"($c.choices | get $i)\n($typed)" }
        .append n3.answer --meta {card: ($id | into int) answer: $pick images: (images $s $"ans($id)") ua: (ua-of $req) wake: true at: (now)} | ignore
      }
      ok
    }
    # Clear clears a thread at once, and asks the clanker to settle it with
    # the follow-up "Clear if settled." (n3 #5845). The clanker appends the
    # settled card, which leaves the thread cleared, or brings the thread
    # back with an ask about what is still open. A thread whose last card is
    # already its settled card has nothing to ask, as when the clanker clears
    # a thread it just settled; Bring back and Undo ask nothing either.
    ["POST" "/clear/:id"] => {
      let undo = $req.query.undo? == "1"
      .append n3.clear --meta {task: ($id | into int) undo: $undo ua: (ua-of $req) at: (now)} | ignore
      if not $undo {
        let b = board
        let q = $b.cards | get -o $id
        let last = if $q == null { null } else { [$q] | append (fold own $b $q) | last }
        if $last != null and not ($last.kind == response and $last.status == settled) {
          .append n3.request --meta {text: "Clear if settled." re: ($id | into int) ua: (ua-of $req) at: (now)} | ignore
        }
      }
      ok
    }
    ["POST" $u] if ($req.path =~ '^/undo/[0-9a-z]+$') => {
      let f = try { .get ($req.path | str substring 6..) } catch { null }
      if $f == null or $f.topic not-in $UNDOABLE { return ("No such change" | metadata set { merge {'http.response': {status: 404}} }) }
      undo $f (ua-of $req)
      ok
    }
    ["GET" "/rec"] => { {recording: (rec-running)} | to json }
    ["POST" "/rec"] => { rec-toggle | to json }
    ["GET" $t] if ($t | str starts-with "/takes/") => { .static $TAKES ($req.path | str replace "/takes/" "/") }
    # The share target that www/manifest.webmanifest names (n3 #3307).
    ["POST" "/share"] => {
      # A body whose bytes all read as text, such as a shared text file, arrives as a string.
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
      .append n3.share --meta {text: $text images: $urls wake: true at: (now)} | ignore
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
      # Safari asks for a byte range before it plays a video (n3 #1113).
      let range = $req.headers | get -o range | default "" | parse -r '^bytes=(?<a>\d*)-(?<b>\d*)$' | get 0?
      if $range == null { return (.cas $f.hash | metadata set { merge {'http.response': {headers: $head}} }) }
      let data = .cas $f.hash | into binary
      let size = $data | bytes length
      let a = if $range.a == "" { [($size - ($range.b | into int)) 0] | math max } else { $range.a | into int }
      let b = if $range.a == "" or $range.b == "" { $size - 1 } else { [($range.b | into int) ($size - 1)] | math min }
      if $a >= $size or $a > $b { return ("" | metadata set { merge {'http.response': {status: 416 headers: {content-range: $"bytes */($size)"}}} }) }
      $data | bytes at $a..$b | metadata set { merge {'http.response': {status: 206 headers: ($head | insert content-range $"bytes ($a)-($b)/($size)")}} }
    }
    # A card is checked for its shape before it's appended, and one the fold
    # couldn't read is refused with what's wrong, so it never reaches the
    # store (n3 #4975).
    ["POST" "/respond/:id"] => {
      let b = try { $raw | from json } catch { null }
      let bad = $b | shapes card
      if ($bad | is-not-empty) { return (refused $bad) }
      # A settled card finishes a clear, so it leaves the thread cleared.
      let f = .append n3.respond --meta ($b | merge {task: ($id | into int) wake: (($b.status? | default "") != "settled") at: (now)})
      {id: (made $f)} | to json
    }
    # A thread's fold (n3 #6731). GET says where a fold of it would end now,
    # and whether its fold is behind that: {turns, upto, folded, clip, due}.
    # POST {text} folds every turn before the latest into a document in the
    # thread's list, made on its first fold and rewritten quietly after that. A
    # thread folds from its third turn, and the Shared stack never.
    ["GET" "/folds/:id"] => {
      let b = board
      let c = $b.cards | get -o $id
      if $c == null { return ("No such card" | metadata set { merge {'http.response': {status: 404}} }) }
      let q = if $c.re == "" { $c } else { $b.cards | get $c.re }
      let rs = fold own $b $q
      let upto = if ($q.shared? | default false) { null } else { fold fold-upto $q $rs }
      let folded = $q.fold?.upto?
      {task: $q.id turns: (fold turns $q $rs | length) upto: $upto folded: $folded clip: $q.fold?.clip? due: ($upto != null and $folded != $upto)} | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    ["POST" "/folds/:id"] => {
      let m = try { $raw | from json } catch { null }
      let text = if ($m | describe | str starts-with "record") { $m.text? | default "" } else { "" }
      if ($text | describe) != "string" or ($text | str trim | is-empty) { return ("A fold needs {text}, its Markdown" | metadata set { merge {'http.response': {status: 400}} }) }
      let b = board
      let c = $b.cards | get -o $id
      if $c == null { return ("No such card" | metadata set { merge {'http.response': {status: 404}} }) }
      let q = if $c.re == "" { $c } else { $b.cards | get $c.re }
      if ($q.shared? | default false) { return ("The Shared stack doesn't fold" | metadata set { merge {'http.response': {status: 400}} }) }
      let rs = fold own $b $q
      let upto = fold fold-upto $q $rs
      if $upto == null { return ($"A thread folds from its third turn, and #($q.id) has (fold turns $q $rs | length)" | metadata set { merge {'http.response': {status: 400}} }) }
      let at = now
      let was = $q.fold?.clip?
      let clip = if $was == null { made ($text | .append n3.clip --meta {type: Markdown source: $q.id at: $at}) } else { $was }
      if $was != null and (.cas ($b.clips | get ($was | into string) | get hash)) != $text {
        $text | .append n3.clip.update --meta {id: $was source: $q.id at: $at} | ignore
      }
      .append n3.fold --meta {task: $q.id clip: $clip upto: $upto at: $at} | ignore
      {task: $q.id clip: $clip upto: $upto} | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    ["POST" "/tasks/:id"] => {
      let s = try { $raw | from json } catch { {} }
      if ((board).cards | get -o $id) == null or ("stack" not-in ($s | columns)) { return ("A task and {stack}" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.task --meta {task: ($id | into int) stack: ($s.stack | default "" | into string) out: ($s.out? | default false)} | ignore
      {id: $id stack: $s.stack} | to json
    }
    # With {to}, the card moves to the thread of card to. A thread's first
    # card takes the whole thread with it (n3 #2921).
    ["POST" "/cards/:id"] => {
      let m = try { $raw | from json } catch { null }
      if ($m | describe | str starts-with "record") and ($m.to? | default null) != null { .append n3.move --meta {card: ($id | into int) to: ($m.to | into int)} | ignore; return ({ok: true id: $id} | to json) }
      let bad = $m | shapes update
      if ($bad | is-not-empty) { return (refused $bad) }
      .append n3.card --meta ($m | merge {id: ($id | into int)}) | ignore
      {ok: true id: $id} | to json
    }
    ["GET" "/cards.json"] => { (board).cards | values | sort-by id | to json }
    ["POST" "/clips"] => {
      let b = $raw | from json
      let text = $b.text? | default ""
      if ($text | str trim | is-empty) { return ("A document needs text" | metadata set { merge {'http.response': {status: 400}} }) }
      let f = $text | .append n3.clip --meta {type: ($b.type? | default "Markdown") stack: ($b.stack? | default null) source: ($b.source? | default null) wake: true at: (now)}
      {id: (made $f | into string)} | to json
    }
    # An edit of a document starts a thread in each of the document's stacks,
    # holding what changed, so it reaches the clanker whatever became of the
    # thread the document came from (n3 #255). The clanker's own rewrites pass
    # quiet. Upkeep passes still too, which leaves the document's stacks where
    # they were among the most recent (n3 #4081).
    ["POST" "/clips/:id"] => {
      let b = $raw | from json
      let text = $b | get -o clip_text | default ""
      let clip = (board).clips | get -o $id
      if ($text | str trim | is-empty) or $clip == null { return ("No such document, or no text" | metadata set { merge {'http.response': {status: 400}} }) }
      let old = .cas $clip.hash
      let src = $b | get -o source
      let type = $b | get -o type
      if $type != null and (shapes type-problems $type | is-not-empty) { return (shapes type-problems $type | first | metadata set { merge {'http.response': {status: 400}} }) }
      $text | .append n3.clip.update --meta ({id: ($id | into int) ua: (ua-of $req) at: (now)} | if $src != null { insert source $src } else { $in } | if $type != null { insert type $type } else { $in } | if ($b.still? | default false) { insert still true } else { insert wake true }) | ignore
      if not ($b.quiet? | default false) and $old != $text {
        let bd = board
        let ss = $bd.stacks | values | where {|s| ($id | into int) in $s.clips }
        let d = text-diff $old $text
        # An edit of a thread's fold is a follow-up in that thread, so the
        # conversation stays in one place (n3 #6731).
        let folds = $bd.cards | values | where {|q| $q.re == "" and $q.fold?.clip? == ($id | into int) }
        for q in $folds {
          .append n3.request --meta {text: $"Edited the fold, document #($id)." diff: $d re: $q.id images: [] ua: (ua-of $req) wake: true at: (now)} | ignore
        }
        if ($ss | is-not-empty) or ($folds | is-empty) {
          let where = $ss | each {|s| $"\"($s.name)\"" } | str join ", " | if $in == "" { "" } else { $" in ($in)" }
          let tid = made (.append n3.request --meta {text: $"Edited document #($id)($where)." diff: $d page: (if ($ss | is-empty) { "" } else { $"/stacks/($ss.0.id)/" }) images: [] ua: (ua-of $req) wake: true at: (now)})
          for s in $ss { .append n3.task --meta {task: $tid stack: ($s.id | into string) out: false} | ignore }
        }
      }
      $clip | upsert text $text | types draw
    }
    ["POST" "/stacks"] => {
      let b = $raw | from json
      let name = $b.name? | default "" | str trim
      if $name == "" { return ("A stack needs a name" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.stack --meta ({name: $name clips: ($b.clips? | default [] | each { into int }) task: ($b.task? | default null) wake: true at: (now)} | if $b.of?.diff? != null { insert of {diff: ($b.of.diff | each { into int })} } else { $in }) | ignore
      let s = (board).stacks | values | where {|s| ($s.name | str downcase) == ($name | str downcase) } | get 0
      {id: ($s.id | into string)} | to json
    }
    ["POST" "/stacks/:id"] => {
      let b = $raw | from json
      if ((board).stacks | get -o $id) == null { return ("No such stack" | metadata set { merge {'http.response': {status: 404}} }) }
      # Drop document sends only the document taken out, and the fold works out the
      # stack's documents from it (n3 #3770).
      if $b.drop? != null {
        .append n3.stack.drop --meta {id: ($id | into int) clip: ($b.drop | into int) ua: (ua-of $req) at: (now)} | ignore
      } else {
        .append n3.stack.update --meta ($b | select -o name clips | merge {id: ($id | into int) wake: true at: (now)}) | ignore
      }
      {id: $id} | to json
    }
    ["POST" "/brand"] => {
      let b = try { $raw | from json } catch { null }
      if not ($b | describe | str starts-with "record") { return ("Not a JSON object" | metadata set { merge {'http.response': {status: 400}} }) }
      if ($b.reset? | default false) { .append n3.brand --meta {reset: true} | ignore; return (ok) }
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
    # The service worker is served from the top of the site, so it covers
    # every page.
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
    # What keeps a thread or stack off the page, so a link or a search hit
    # can bring it back (n3 #531, #8110): each stack to act on, with the action
    # that undoes it. A stack's tag hides a thread only when every stack
    # the thread is in has it (columns.nu's thread-tags).
    ["GET" "/reach/:id"] => {
      let b = board
      let undo = {stashed: unstash cleared: back}
      let own = {|k| columns own-tags $b $k | where $it in [stashed cleared] | each {|g| {target: $k act: ($undo | get $g)} } }
      if ($b.stacks | get -o $id) != null { return ({stack: $id hid: (do $own $"s($id)")} | to json -r) }
      let c = $b.cards | get -o $id
      if $c == null { return ({} | to json -r) }
      let root = if $c.re == "" { $c } else { $b.cards | get -o $c.re }
      let stacks = fold stacks-of $b $root
      let by = [stashed cleared] | where {|g| ($stacks | is-not-empty) and ($stacks | all {|s| $g in (columns own-tags $b $s) }) }
      let hid = do $own ($root.id | into string) | append ($by | each {|g| $stacks | each {|s| {target: $s act: ($undo | get $g)} } } | flatten)
      {thread: ($root.id | into string) card: ($c.id | into string) hid: $hid} | to json -r
    }
    # The render a document is drawn with (types/), by name: one frame, and every
    # view of the document follows. An empty name is its type's default again.
    ["POST" "/render"] => {
      let m = try { $raw | from json } catch { {} } | default {}
      let clip = (board).clips | get -o ($m.clip? | default "" | into string)
      if $clip == null or ($m.render? | describe) not-in [string nothing] { return ("A render needs a document and a render's name" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.render --meta {clip: $clip.id render: ($m.render? | default "" | str trim) ua: (ua-of $req) at: (now)} | ignore
      ok
    }
    # A file's diff marked viewed or not, and opened or collapsed: whichever
    # of the two is sent, on the text the page showed.
    ["POST" "/viewed"] => {
      let m = try { $raw | from json } catch { {} } | default {}
      # The page sends the text's hash, so of the board only the document's
      # number is looked up, and the rest isn't read (n3 #4403).
      let id = $m.clip? | default "" | into string
      let known = $m.hash? != null and $id =~ '^\d+$' and (try { stor open | query db "SELECT json_extract(b, ?) AS id FROM n3_board" -p [$'$.clips."($id)".id'] | get 0.id } catch { null }) != null
      let clip = if $known { {id: ($id | into int) hash: $m.hash} } else { (board).clips | get -o $id }
      let set = $m | select -o viewed open | transpose k v | where v != null
      if $clip == null or ($set | is-empty) or ($set | any {|s| ($s.v | describe) != "bool" }) { return ("A mark needs a document, and viewed or open, true or false" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.viewed --meta ({clip: $clip.id hash: ($m.hash? | default $clip.hash)} | merge ($set | reduce --fold {} {|s, acc| $acc | insert $s.k $s.v }) | merge {ua: (ua-of $req) at: (now)}) | ignore
      ok
    }
    # Where a repository's clone is, a pull request to follow, or both, as
    # {repo, folder?, number?, thread?, try?, note?, scheduled?}. The pulls
    # service does the rest (pulls.nu).
    ["POST" "/pulls"] => {
      let m = try { $raw | from json } catch { null }
      let bad = $m | shapes pull
      if ($bad | is-not-empty) { return (refused $bad) }
      if $m.number? != null {
        let known = .cat -T n3.pr.follow | any {|f| $f.meta.repo == $m.repo and $f.meta.number == $m.number }
        if ($m.thread? == null and not $known) or ($m.thread? != null and ((board).cards | get -o ($m.thread | into string)) == null) { return (refused ["the first time, a pull request needs the thread that made it"]) }
      }
      if $m.folder? != null { .append n3.repo --meta {repo: $m.repo folder: ($m.folder | path expand)} | ignore }
      if $m.number? != null { .append n3.pr.follow --meta ($m | reject -o folder) | ignore }
      ok
    }
    # Sleep and Wake send their tag in the address, and the page's menu sends
    # JSON, so both are read (n3 #804).
    ["POST" "/tag"] => {
      let m = try { $raw | from json } catch { {} } | default {} | merge $req.query | upsert on {|x| ($x.on? | default true | into string) != "false" }
      if ($m.target? | default "" | into string) == "" or ($m.tag? | default "" | str trim) == "" { return ("A tag needs a target and a tag" | metadata set { merge {'http.response': {status: 400}} }) }
      .append n3.tag --meta ({target: ($m.target | into string) tag: ($m.tag | str trim | str downcase) on: ($m.on? | default true) ua: (ua-of $req) at: (now)} | merge ([until after note] | where {|k| ($m | get -o $k) != null } | reduce --fold {} {|k, acc| $acc | insert $k ($m | get $k) })) | ignore
      ok
    }
    # Every action on a stack, one list for every device (acts.nu, n3
    # #5757): the rows for a target and the item picked in it, or with pick,
    # the rows to pick from for that action.
    ["GET" "/acts.json"] => {
      let q = $req.query
      let b = board
      let rows = if ($q.pick? | default "") == "" { acts list $b ($q.target? | default "") ($q.item? | default null) } else { acts picks $b $q.pick ($q.target? | default "") ($q.item? | default null) --recent {|| recent $b 30 } }
      $rows | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    # Each device posts what was picked here, and acts.nu does it. Recent
    # undoes the change picked, as /undo does.
    ["POST" $a] if ($req.path =~ '^/acts/[a-z]+$') => {
      let name = $req.path | str substring 6..
      let m = try { $raw | from json } catch { {} } | default {}
      let no = {|e| {error: $e} | to json -r | metadata set { merge {'http.response': {status: 400 headers: {content-type: "application/json"}}} } }
      if $name == "recent" {
        let f = try { .get ($m.to? | default "" | into string) } catch { null }
        if $f == null or $f.topic not-in $UNDOABLE { return (do $no "No such change") }
        undo $f (ua-of $req)
        return ({} | to json -r)
      }
      let r = acts do-it (board) $name $m (ua-of $req)
      if $r.error? != null { return (do $no $r.error) }
      $r | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    # A follow-up in a stack, from the iPhone's box, starts a thread in it.
    ["POST" $f] if ($req.path =~ '^/followup/s\d+$') => {
      let k = $req.path | str substring 10..
      let s = $raw | signals $req
      let text = $s | get -o $"fu($k)" | default "" | str trim
      # An annotation starts a thread in the stack, as a follow-up does,
      # and names the version marked up.
      let mark = if $text == "" { null } else { annotation $s $"fu($k)" }
      if $mark != null {
        let vs = (board).clips | get -o ($mark.from | into string) | get -o versions | default [] | length
        .append n3.request --meta ($mark | merge {focus: $"/($k | str substring 1..)/($mark.from)(if $vs > 0 { $'@($vs)' } else { '' })" about: true on: true images: [] ua: (ua-of $req) wake: true at: (now)}) | ignore
      } else if $text != "" { acts do-it (board) followup {target: $k words: $text images: (images $s $"fu($k)")} (ua-of $req) | ignore }
      {$"fu($k)": "" $"fu($k)_images": "" $"fu($k)_busy": false} | to datastar-patch-signals | to sse
    }
    ["GET" "/search"] => { search find ($req.query.q? | default "") --f (if ($req.query.f? == null) { null } else { filter-of $req.query.f }) | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} } }
    ["GET" $d] if ($req.path =~ '^/diff/\d+/\d+/?$') => {
      let ids = $req.path | parse -r '^/diff/(?<a>\d+)/(?<b>\d+)' | first
      let html = diff-page (board) ($ids.a | into int) ($ids.b | into int)
      if $html == null { "No such stack" | metadata set { merge {'http.response': {status: 404}} } } else { $html }
    }
    ["GET" "/stacks.json"] => { (board).stacks | values | sort-by id | to json }
    # Every version, drawn, all at once, so each step back after the first
    # is instant (n3 #1108).
    ["GET" $p] if ($req.path =~ '^/clips/\d+/versions/$') => {
      let clip = (board).clips | get -o ($req.path | parse -r '^/clips/(?<c>\d+)/' | get 0.c)
      if $clip == null { return ("No such document" | metadata set { merge {'http.response': {status: 404}} }) }
      1..($clip.versions? | default [] | length) | each {|n| $clip | view clip-version $n } | to json -r | metadata set { merge {'http.response': {headers: {content-type: "application/json"}}} }
    }
    ["GET" "/clips.json"] => {
      let only = $req.query.only? | default "" | split row "," | where $it != ""
      (board).clips | values | where {|c| ($only | is-empty) or (($c.id | into string) in $only) } | each {|c| $c | insert text (.cas $c.hash | into string) } | to json
    }
    _ => { "No such page" | metadata set { merge {'http.response': {status: 404}} } }
  }
}

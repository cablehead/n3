# A diff's lines with their code coloured, drawn by nu_plugin_diff. Each diff is
# coloured once, by actors/colours.nu, and kept in the store under the diff's own
# hash. A column holds each diff as its text (markdown.nu diff-html), and its
# rows, about 12 times as long, are put in as a card is sent (drawn): the
# coloured ones, or plain ones until there are any. The board has the plugin only when http-nu loaded it,
# which clanker start does when this host has it (N3_DIFF, or
# local/nu_plugin_diff), and without it a diff stays plain. clanker start
# leaves out a plugin older than --ignore-whitespace (v0.3.0), as this file's
# calls don't parse against its commands, and the board wouldn't start.

use fold.nu
use markdown.nu [diff-rows]

# A longer diff stays plain: its coloured rows would be over 2 MB.
const MOST = 3000

export def on []: nothing -> bool { scope commands | where name == "diff open" | is-not-empty }

# The diff's lines, or null where they stay plain: no plugin, not a diff, or
# too long a one. With --quiet, spaces alone aren't marked as changed words.
export def draw [d: string, --quiet]: nothing -> any {
  if not (on) or $d !~ '^(diff --git |--- |@@ )' { return null }
  let h = $d | diff open --name $"n3-($d | hash md5)"
  # the plugin reads the diff on a thread of its own
  mut i = $h | diff info
  for _ in 1..5000 { if $i.loaded { break }; sleep 2ms; $i = $h | diff info }
  if not $i.loaded or $i.files == 0 or $i.rows > $MOST { return null }
  let html = $h | diff window 0 ($i.total + 1) | in-flow
  if $quiet { $html | str replace -a -r '<span class="dw">(\s+)</span>' '$1' } else { $html }
}

# The plugin places each file and row for a window that scrolls over the
# whole diff. Here they follow one another, so their places and ids go.
def in-flow []: record -> string {
  $in.html
  | str replace -a -r '<section [^>]*><div class="vhead"><span class="path">([^<]*)</span>.*?</div><div class="vrows"[^>]*>' '<div class="file">$1</div>'
  | str replace -a '</div></section>' ''
  | str replace -a -r '<div id="r[0-9-]+" ' '<div '
}

# Whether the board can leave whitespace out of a document's diff: it has the
# plugin, and both texts of the file, which pulls.nu keeps (n3.sides, n3
# #2674).
export def sided []: record -> bool { ($in | fold sides) != null and (on) }

# A file compared by the plugin from its two texts, whitespace left out. It
# keeps what it compared under the texts' hash, so they are read once.
def compared []: record -> any {
  let sides = $in | fold sides
  let name = $"n3-w-($sides.cas)"
  let open = diff get $name
  # a handle can't be compared, only described
  if ($open | describe) != "nothing" { return $open }
  [($sides.file? | default { .cas $sides.cas | into string | from json })] | diff open --name $name --ignore-whitespace
}

# The lines of a file's diff, from its two texts, as git writes them: each
# hunk's header with the last line before it that starts at the margin, which
# is most often the function it is in, and a mark where a text ends without a
# newline.
export def between [old: string, new: string]: nothing -> list<string> {
  let was = $old | lines
  let ends = {old: (if $old ends-with "\n" { 0 } else { $was | length }) new: (if $new ends-with "\n" { 0 } else { $new | lines | length })}
  diff hunks $old $new | each {|h|
    let above = $was | take ([($h.old_start - 1) 0] | math max) | reverse | where {|l| $l =~ '^[A-Za-z_$]' } | get 0? | default "" | str substring --utf-8-bytes 0..79 | str trim --right
    let rows = $h.rows | each {|r|
      let last = if $r.kind == add { $r.new == $ends.new } else { $r.old == $ends.old }
      [$"({context: ' ', add: '+', delete: '-'} | get $r.kind)($r.text)" ...(if $last { ['\ No newline at end of file'] } else { [] })]
    } | flatten
    [($"($h.header) ($above)" | str trim --right) ...$rows]
  } | flatten
}

# A document's diff with whitespace left out, written as its own is: its header,
# then what still differs. Null where the board can't tell.
export def quiet []: record -> any {
  let c = $in
  if not ($c | sided) { return null }
  let rows = $c | compared | diff hunks | get hunks | flatten | each {|h| $h.rows | each {|r| $"({context: ' ', add: '+', delete: '-'} | get $r.kind)($r.text)" } | prepend $h.header } | flatten
  $c.text | lines | take until {|l| $l | str starts-with "@@" } | append $rows | append "```" | str join "\n"
}

# The figures of diffs in a card's HTML, each split from the next at FIG.
const FIG = '<figure class="diff" '
# Where a figure's rows go
const ROWS = "<pre><code></code></pre>"

# The diffs in a drawn card or column whose rows can be coloured, {id, diff,
# quiet}: quiet is one with whitespace changes left out
# (types/diff/ignore-whitespace.nu).
export def diffs []: string -> list<record<id: string, diff: string, quiet: bool>> {
  $in | split row $FIG | skip 1 | each { diff-of } | compact
}
def diff-of []: string -> any {
  let f = $in
  let p = $f | str substring 0..<($f | str index-of ">") | parse -r '^id="df-(?<id>[0-9a-f]{32})" data-raw="(?<raw>[^"]*)"(?<quiet> data-quiet)?' | get 0?
  if $p != null { {id: $p.id quiet: ($p.quiet != "") diff: ($p.raw | str replace -a "&#10;" "\n" | str replace -a "&quot;" '"' | str replace -a "&gt;" ">" | str replace -a "&lt;" "<" | str replace -a "&amp;" "&")} }
}

# A drawn card, or several, with the rows of each diff in it. n3_rows has where
# the store keeps the coloured ones, and a diff not in it gets plain ones.
export def drawn []: string -> string {
  let html = $in
  if $FIG not-in $html { return $html }
  $html | split row $FIG | enumerate | each {|f|
    let d = if $f.index == 0 { null } else { $f.item | diff-of }
    if $d == null or $ROWS not-in $f.item { return $f.item }
    let at = try { stor open | query db "SELECT cas FROM n3_rows WHERE id = ? AND cas <> ''" -p [$d.id] | get 0?.cas } catch { null }
    let rows = if $at == null { diff-rows $d.diff } else { .cas $at | into string }
    let a = $f.item | split row --number 2 $ROWS
    $"($a.0)<pre><code>($rows)</code></pre>($a.1)"
  } | str join $FIG
}

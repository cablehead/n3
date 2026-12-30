# A diff's lines with their code coloured, drawn by nu_plugin_diff. A column
# holds each diff plain (markdown.nu diff-html), as colours make its HTML
# about 12 times as long and the columns are drawn before anyone looks at
# them. As a diff comes into view, the page posts it here and puts what comes
# back in its place. The board has the plugin only when http-nu loaded it,
# which clanker start does when this host has it (N3_DIFF, or
# local/nu_plugin_diff), and without it a diff stays plain. clanker start
# leaves out a plugin older than --ignore-whitespace (v0.3.0), as this file's
# calls don't parse against its commands, and the board wouldn't start.

use fold.nu

# A longer diff stays plain: its coloured rows would be over 2 MB.
const MOST = 3000

export def on []: nothing -> bool { scope commands | where name == "diff open" | is-not-empty }

# The diff's lines, or null where they stay plain: no plugin, not a diff, or
# too long a one.
export def draw [d: string]: nothing -> any {
  if not (on) or $d !~ '^(diff --git |--- |@@ )' { return null }
  let h = $d | diff open --name $"n3-($d | hash md5)"
  # the plugin reads the diff on a thread of its own
  mut i = $h | diff info
  for _ in 1..500 { if $i.loaded { break }; sleep 2ms; $i = $h | diff info }
  if not $i.loaded or $i.files == 0 or $i.rows > $MOST { return null }
  $h | diff window 0 ($i.total + 1) | in-flow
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
# plugin, and both texts of the file, which clanker pr sends (n3.sides, n3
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

# That diff's lines, coloured, or null where they stay plain.
export def draw-quiet []: record -> any {
  let c = $in
  if not ($c | sided) { return null }
  let h = $c | compared
  let f = $h | diff files | get 0?
  if $f == null or $f.rows > $MOST { return null }
  # a row is 20 px, and a file's header 40
  $h | diff window 0 ($f.rows * 20 + 48) | in-flow
}

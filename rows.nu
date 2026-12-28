# A diff's lines with their code coloured, drawn by nu_plugin_diff. A column
# holds each diff plain (markdown.nu diff-html), as colours make its HTML
# about 12 times as long and the columns are drawn before anyone looks at
# them. As a diff comes into view, the page posts it here and puts what comes
# back in its place. The board has the plugin only when http-nu loaded it,
# which engine start does when this host has it (N3_DIFF, or
# local/nu_plugin_diff), and without it a diff stays plain. engine start
# leaves out a plugin older than --ignore-whitespace (v0.3.0), as this file's
# calls don't parse against its commands, and the board wouldn't start.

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

# A PR's files with whitespace left out (n3 #2674). engine pr sends both texts
# of its files, and an n3.sides frame holds them as diff open takes them, so
# the plugin compares them itself. It keeps what it compared under the frame's
# hash, so the texts are read once.
def compared [sides: record]: nothing -> any {
  let name = $"n3-w-($sides.cas)"
  let open = diff get $name
  # a handle can't be compared, only described
  if ($open | describe) != "nothing" { return $open }
  $sides.files? | default { .cas $sides.cas | into string | from json } | diff open --name $name --ignore-whitespace
}

# The diffs of those clips with whitespace left out, by the clip's id, each
# written as its own diff is: its header, then what still differs.
export def quiet [clips: list<record<id: int, text: string, sides: record>>]: nothing -> record {
  if not (on) { return {} }
  $clips | group-by {|c| $c.sides.cas } | values | each {|cs|
    let files = try { compared $cs.0.sides | diff hunks } catch { [] }
    $cs | each {|c|
      let f = $files | where path == $c.sides.path | get 0?
      if $f == null { return null }
      let rows = $f.hunks | each {|h| $h.rows | each {|r| $"({context: ' ', add: '+', delete: '-'} | get $r.kind)($r.text)" } | prepend $h.header } | flatten
      {id: ($c.id | into string) text: ($c.text | lines | take until {|l| $l | str starts-with "@@" } | append $rows | append "```" | str join "\n")}
    }
  } | flatten | compact | reduce --fold {} {|c, acc| $acc | insert $c.id $c.text }
}

# One such diff's lines, coloured, or null where they stay plain.
export def draw-quiet [sides: record]: nothing -> any {
  if not (on) { return null }
  let h = compared $sides
  let f = $h | diff files | where path == $sides.path | get 0?
  if $f == null or $f.rows > $MOST { return null }
  # a row is 20 px, and a file's header 40
  $h | diff window 0 ($f.rows * 20 + 48) --file $f.path | in-flow
}

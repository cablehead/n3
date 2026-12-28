# A diff's lines with their code coloured, drawn by nu_plugin_diff. A column
# holds each diff plain (markdown.nu diff-html), as colours make its HTML
# about 12 times as long and the columns are drawn before anyone looks at
# them. As a diff comes into view, the page posts it here and puts what comes
# back in its place. The board has the plugin only when http-nu loaded it,
# which engine start does when this host has it (N3_DIFF, or
# local/nu_plugin_diff), and without it a diff stays plain.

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
  # The plugin places each file and row for a window that scrolls over the
  # whole diff. Here they follow one another, so their places and ids go.
  $h | diff window 0 ($i.total + 1) | get html
  | str replace -a -r '<section [^>]*><div class="vhead"><span class="path">([^<]*)</span>.*?</div><div class="vrows"[^>]*>' '<div class="file">$1</div>'
  | str replace -a '</div></section>' ''
  | str replace -a -r '<div id="r[0-9-]+" ' '<div '
}

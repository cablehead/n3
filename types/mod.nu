# A document's types. A type is a folder of renders, and a render is a file
# holding one closure: the document in, its HTML out. Every type has a default
# render. Each render file is named in main below, since source reads its
# file as this one is read. A host's own types are in local/types/mod.nu,
# whose local-types returns a record shaped as main's, merged over it;
# without that file, none.nu stands in.
#
#   use types
#   {text: "**Hi**" type: html} | types draw          # its default render
#   {text: "**Hi**" type: html} | types draw source   # source, unless the document names one
const LOCAL = if (path self ../local/types/mod.nu | path exists) { path self ../local/types/mod.nu } else { path self none.nu }
use $LOCAL local-types
use ../markdown.nu [diff-file]

# Each type's renders, by name.
export def main []: nothing -> record {
  {
    markdown: {default: (source markdown/default.nu) source: (source markdown/source.nu)}
    html: {default: (source html/default.nu) source: (source html/source.nu)}
    files: {default: (source files/default.nu) source: (source markdown/source.nu)}
    diff: {default: (source markdown/default.nu) ignore-whitespace: (source diff/ignore-whitespace.nu) source: (source markdown/source.nu)}
  } | merge deep (local-types)
}

# A document's type. Markdown that is one file's diff is a diff, as clanker pr
# wrote each file before the type, and a type with no folder is Markdown, as
# "" is.
export def kind []: record -> string {
  let c = $in
  let t = $c.type? | default "" | str downcase
  let t = if $t in (main | columns) { $t } else { "markdown" }
  if $t == markdown and ($c.text | diff-file) != null { "diff" } else { $t }
}

# A document drawn: {text, type?, render?}. The render is the one the document
# names, else the one `want` names, else its type's default. A render its
# type lacks draws the default.
export def draw [want: string = ""]: record -> string {
  let c = $in
  let t = main | get ($c | kind)
  let name = [($c.render? | default "") $want] | where $it != "" | get 0? | default "default"
  # A render that fails draws the default too, so one bad render never
  # stops the board drawing. Not `default $t.default`: default runs a
  # closure it is handed.
  let r = $t | get -o $name
  if $r == null or $name == "default" { return (do $t.default $c) }
  try { do $r $c } catch { do $t.default $c }
}

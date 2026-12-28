# A file's diff with whitespace changes left out (rows.nu), or its whole
# diff where the board can't tell them. Its data-quiet is the document whose
# coloured lines the page asks for (markdown.nu).
use ../../markdown.nu [md-html diff-file]
use ../../rows.nu
{|clip|
  let left = $clip | rows quiet
  if $left == null { return ($clip.text | md-html) }
  let file = $left | diff-file
  if $file.added + $file.removed == 0 { return "<p>Only whitespace changed in this file.</p>" }
  $left | md-html | str replace '<figure class="diff" ' $'<figure class="diff" data-quiet="($clip.id)" '
}

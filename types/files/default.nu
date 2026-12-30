# The files of the stack the document stands in (view.nu), as a treemap: a box
# for each, sized by its lines added and removed, beside the others of its
# area and in its area's colour, and a link to its diff. It is drawn twice,
# the files still to view and all of them, and its switch shows one
# (common.css).
use ../../area.nu
use ../../markdown.nu [md-html esc-html]
use ../../squarify.nu
{|clip|
  let files = $clip.files? | default [] | each {|f| $f | insert area (area $f.path "top folder") | insert n ($f.added + $f.removed) | insert name ($f.path | path basename) }
  # a name more than one file has comes with its folder
  let twice = $files.name | uniq --repeated
  let files = $files | each {|f| if $f.name in $twice { $f | update name ($f.path | path split | last 2 | str join "/") } else { $f } }
  let areas = $files | group-by area --to-table | insert n {|a| $a.items.n | math sum } | sort-by -r n | enumerate | each {|a| $a.item | insert k ($a.index mod 12 + 1) }
  let map = {|says, fs|
    let boxes = $areas | each {|a| let items = $a.items | where path in $fs.path; {k: $a.k items: $items n: ($items.n | append 0 | math sum)} } | where n > 0 | sort-by -r n
      | squarify 0.0 0.0 160.0 90.0 | each {|a| $a.items | sort-by -r n | squarify $a.x $a.y $a.w $a.h | insert k $a.k } | flatten
    let html = $boxes | each {|b|
      let at = [[x ($b.x / 1.6)] [y ($b.y / 0.9)] [w ($b.w / 1.6)] [h ($b.h / 0.9)]] | each {|p| $"--($p.0): ($p.1 | math round --precision 3)" } | str join "; "
      $'<a href="($b.href)" class="tm-leaf k($b.k)"(if $b.viewed { " data-viewed" } else { "" }) style="($at)" title="($b.path | esc-html): +($b.added) &minus;($b.removed)(if $b.viewed { ", viewed" } else { "" })"><span class="tm-name">($b.name | esc-html)</span><span class="tm-value">($b.n)</span></a>'
    } | str join
    let key = $areas | where {|a| $a.items | any {|f| $f.path in $fs.path } } | each {|a| $'<li class="k($a.k)">($a.area | esc-html)</li>' } | str join
    $'<figure class="diagram"><div class="treemap" role="group" aria-label="($says)" style="--tm-aspect: 16 / 9">($html)</div></figure><ul>($key)</ul>'
  }
  let left = $files | where not viewed
  let rest = if ($left | is-empty) { "<p>You have viewed every file.</p>" } else { do $map "the files still to view" $left }
  let pick = {|value, says, on| $'<label><input type="radio" name="files-($clip.id)" value="($value)"(if $on { " checked" } else { "" })> ($says)</label>' }
  $"($clip.text | md-html)<div class=\"file-map\"><p>(do $pick left $'Still to view: ($left | length)' true) (do $pick all $'All: ($files | length)' false)</p><div>($rest)</div><div>(do $map 'all the files' $files)</div></div>"
}

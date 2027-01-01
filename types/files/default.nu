# The files of the stack the document stands in (view.nu), as a treemap: a box
# for each, sized by its lines added and removed, and a link to its diff. The
# files of an area sit in a box of their own, under its name and its lines, in
# its colour (n3 #4109). It is drawn twice, the files still to view and all
# of them, and its switch shows one (common.css).
use ../../area.nu
use ../../markdown.nu [md-html esc-html]
use ../../squarify.nu
{|clip|
  let files = $clip.files? | default [] | each {|f| $f | insert area (area $f.path "top folder") | insert n ($f.added + $f.removed) | insert name ($f.path | path basename) }
  # a name more than one file has comes with its folder
  let twice = $files.name | uniq --repeated
  let files = $files | each {|f| if $f.name in $twice { $f | update name ($f.path | path split | last 2 | str join "/") } else { $f } }
  # what a file's box says, written once for the two maps
  let files = $files | each {|f|
    let path = $f.path | esc-html
    $f | insert html $' title="($path): +($f.added) &minus;($f.removed)(if $f.viewed { ", viewed" } else { "" })"><span class="tm-name">($f.name | esc-html)</span><span class="tm-value">($f.n)</span></a>'
  }
  let areas = $files | group-by area --to-table | insert n {|a| $a.items.n | math sum } | sort-by -r n | enumerate | each {|a| $a.item | insert k ($a.index mod 12 + 1) }
  let map = {|says, all|
    # where a box stands in the one it was placed in, of width $w and height $h, in percent
    let at = {|b, w, h| let p = [($b.x / $w * 100) ($b.y / $h * 100) ($b.w / $w * 100) ($b.h / $h * 100)] | math round --precision 3; $"--x: ($p.0); --y: ($p.1); --w: ($p.2); --h: ($p.3)" }
    let shown = $areas | each {|a| let items = $a.items | where {|f| $all or not $f.viewed } | insert k $a.k; {area: $a.area items: $items n: ($items.n | append 0 | math sum)} } | where n > 0
    # Areas with under a twentieth of the lines share a box, as their names
    # wouldn't fit over boxes of their own.
    let small = $shown | where n < ($shown.n | append 0 | math sum) / 20
    let shown = if ($small | length) < 2 { $shown } else { $shown | where area not-in $small.area | append {area: $"($small | length) smaller areas" items: ($small.items | flatten) n: ($small.n | math sum)} }
    let html = $shown | sort-by -r n | squarify 0.0 0.0 160.0 120.0 | each {|a|
      let boxes = $a.items | sort-by -r n | squarify 0.0 0.0 $a.w $a.h | each {|b|
        $'<a href="($b.href)" class="tm-leaf k($b.k)"(if $b.viewed { " data-viewed" } else { "" }) style="(do $at $b $a.w $a.h)"($b.html)'
      } | str join
      $'<div class="tm-area" role="group" aria-label="($a.area | esc-html)" style="(do $at $a 160.0 120.0)"><div class="tm-section" title="($a.area | esc-html): ($a.n)"><span class="tm-name"><span>($a.area | esc-html)</span></span><span class="tm-value">($a.n)</span></div><div class="tm-files">($boxes)</div></div>'
    } | str join
    $'<figure class="diagram"><div class="treemap" role="group" aria-label="($says)" style="--tm-aspect: 4 / 3">($html)</div></figure>'
  }
  let left = $files | where not viewed
  let rest = if ($left | is-empty) { "<p>You have viewed every file.</p>" } else { do $map "the files still to view" false }
  let pick = {|value, says, on| $'<label><input type="radio" name="files-($clip.id)" value="($value)"(if $on { " checked" } else { "" })> ($says)</label>' }
  $"($clip.text | md-html)<div class=\"file-map\"><p>(do $pick left $'Still to view: ($left | length)' true) (do $pick all $'All: ($files | length)' false)</p><div class=\"map-left\">($rest)</div><div class=\"map-all\">(do $map 'all the files' true)</div></div>"
}

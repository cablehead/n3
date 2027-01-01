# Boxes for a treemap: each item's n, the most first, as a share of the box at
# x, y, w, h, in rows along its shorter side, each row holding items while
# they keep its boxes nearer to square.
export def main [x: float, y: float, w: float, h: float]: list<record> -> list<record> {
  let items = $in
  if ($items | is-empty) { return [] }
  let ns = $items.n
  let count = $ns | length
  mut left = $ns | math sum
  mut at = {x: $x y: $y w: $w h: $h}
  mut i = 0
  mut out = []
  while $i < $count {
    let side = [$at.w $at.h] | math min
    # what a line count is worth in depth, along the longer side
    let deep = $at.w * $at.h / $left / $side
    let most = $ns | get $i
    mut j = $i
    mut sum = 0
    mut worst = 1.0e300
    while $j < $count {
      let n = $ns | get $j
      let s = $sum + $n
      # The least square box of a row is its largest or its smallest.
      let a = $most * $side / ($s * $s * $deep)
      let b = $s * $s * $deep / ($n * $side)
      let r = if $a > $b { $a } else { $b }
      if $r > $worst { break }
      $sum = $s
      $worst = $r
      $j += 1
    }
    let d = $sum * $deep
    mut along = 0.0
    for k in $i..<$j {
      let long = ($ns | get $k) / $sum * $side
      $out ++= [(if $at.w >= $at.h { {x: $at.x y: ($at.y + $along) w: $d h: $long} } else { {x: ($at.x + $along) y: $at.y w: $long h: $d} })]
      $along += $long
    }
    $at = if $at.w >= $at.h { $at | merge {x: ($at.x + $d) w: ($at.w - $d)} } else { $at | merge {y: ($at.y + $d) h: ($at.h - $d)} }
    $left -= $sum
    $i = $j
  }
  $items | zip $out | each {|p| $p.0 | merge $p.1 }
}

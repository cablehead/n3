# Boxes for a treemap: each item's n, the most first, as a share of the box at
# x, y, w, h, in rows along its shorter side, each row holding items while
# they keep its boxes nearer to square.
export def main [x: float, y: float, w: float, h: float]: list<record> -> list<record> {
  let items = $in
  if ($items | is-empty) { return [] }
  let total = $items.n | math sum
  let side = [$w $h] | math min
  # the least square box of a row, as its longer side over its shorter
  let worst = {|ns|
    let sum = $ns | math sum
    let deep = $sum * $w * $h / $total / $side
    $ns | each {|n| let long = $n / $sum * $side; [($long / $deep) ($deep / $long)] | math max } | math max
  }
  let ns = $items.n
  let count = 1..($ns | length) | reduce --fold {k: 0 at: null} {|k, acc|
    if $acc.k < $k - 1 { return $acc }
    let r = do $worst ($ns | first $k)
    if $acc.at == null or $r <= $acc.at { {k: $k at: $r} } else { $acc }
  } | get k
  let row = $items | first $count
  let sum = $row.n | math sum
  let deep = $sum * $w * $h / $total / $side
  let placed = $row | reduce --fold {at: 0.0 out: []} {|i, acc|
    let long = $i.n / $sum * $side
    let box = if $w >= $h { {x: $x y: ($y + $acc.at) w: $deep h: $long} } else { {x: ($x + $acc.at) y: $y w: $long h: $deep} }
    {at: ($acc.at + $long) out: ($acc.out | append ($i | merge $box))}
  } | get out
  let rest = $items | skip $count
  if ($rest | is-empty) { return $placed }
  $placed | append (if $w >= $h { $rest | main ($x + $deep) $y ($w - $deep) $h } else { $rest | main $x ($y + $deep) $w ($h - $deep) })
}

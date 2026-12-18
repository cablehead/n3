# Chess positions for a card's chess fence (markdown.nu chess-game, n3 #5856): a
# FEN read into a position, and moves in SAN played on it, each checked as a
# legal move. A board is 64 squares, a8 first and h1 last, each "" or a piece
# as FEN writes it: K Q R B N P for white, k q r b n p for black.

export const START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
const FILES = "abcdefgh"
const KNIGHT = [[1 2] [2 1] [2 -1] [1 -2] [-1 -2] [-2 -1] [-2 1] [-1 2]]
const KING = [[1 0] [1 1] [0 1] [-1 1] [-1 0] [-1 -1] [0 -1] [1 -1]]
const ROOK = [[1 0] [-1 0] [0 1] [0 -1]]
const BISHOP = [[1 1] [1 -1] [-1 1] [-1 -1]]

# The square at file f and row r (row 0 is rank 8), or -1 off the board.
def at [f: int, r: int]: nothing -> int { if $f < 0 or $f > 7 or $r < 0 or $r > 7 { -1 } else { $r * 8 + $f } }
export def square [i: int]: nothing -> string { $"($FILES | str substring ($i mod 8)..($i mod 8))(8 - ($i // 8))" }
def index [name: string]: nothing -> int { (8 - ($name | str substring 1..1 | into int)) * 8 + ($FILES | str index-of ($name | str substring 0..0)) }
const UP = {K: K Q: Q R: R B: B N: N P: P k: K q: Q r: R b: B n: N p: P}
const DOWN = {K: k Q: q R: r B: b N: n P: p k: k q: q r: r b: b n: n p: p}
def color [p: string]: nothing -> string { if $p == "" { "" } else if ($UP | get $p) == $p { "w" } else { "b" } }
def own [p: string, c: string]: nothing -> string { if $c == "w" { $UP | get $p } else { $DOWN | get $p } }
def other [c: string]: nothing -> string { if $c == "w" { "b" } else { "w" } }

# A position from a FEN, or null when it isn't one. The fields after the
# pieces may be left out: white to move, no castling, no en passant.
export def read [fen: string]: nothing -> any {
  try {
    let parts = $fen | str trim | split row -r '\s+'
    let rows = $parts.0 | split row "/"
    let board = $rows | each {|r| $r | split chars | each {|c| if $c =~ '^[1-8]$' { 1..($c | into int) | each { "" } } else { [$c] } } | flatten }
    if ($board | length) != 8 or not ($board | all {|r| ($r | length) == 8 and ($r | all {|c| $c == "" or ($c in [K Q R B N P k q r b n p]) }) }) { return null }
    let turn = $parts.1? | default "w"
    if $turn not-in [w b] { return null }
    let castle = $parts.2? | default "-"
    let ep = $parts.3? | default "-"
    {board: ($board | flatten) turn: $turn castle: (if $castle == "-" { "" } else { $castle }) ep: (if $ep =~ '^[a-h][36]$' { index $ep } else { -1 }) half: ($parts.4? | default "0" | into int) full: ($parts.5? | default "1" | into int)}
  } catch { null }
}

export def fen [s: record]: nothing -> string {
  let rows = 0..7 | each {|r|
    let run = $s.board | skip ($r * 8) | first 8 | reduce --fold {out: "" n: 0} {|c, acc| if $c == "" { $acc | update n ($acc.n + 1) } else { {out: $"($acc.out)(if $acc.n > 0 { $acc.n } else { '' })($c)" n: 0} } }
    $"($run.out)(if $run.n > 0 { $run.n } else { '' })"
  }
  $"($rows | str join '/') ($s.turn) (if $s.castle == '' { '-' } else { $s.castle }) (if $s.ep < 0 { '-' } else { square $s.ep }) ($s.half) ($s.full)"
}

# The first piece along a direction from file f, row r, or "".
def ray [b: list, f: int, r: int, d: list]: nothing -> string {
  mut x = $f + $d.0
  mut y = $r + $d.1
  while $x >= 0 and $x <= 7 and $y >= 0 and $y <= 7 {
    let p = $b | get ($y * 8 + $x)
    if $p != "" { return $p }
    $x += $d.0
    $y += $d.1
  }
  ""
}

# Whether a piece of colour `by` attacks square i.
def attacked [b: list, i: int, by: string]: nothing -> bool {
  let f = $i mod 8
  let r = $i // 8
  let hits = {|ds, p| $ds | any {|d| let j = at ($f + $d.0) ($r + $d.1); $j >= 0 and ($b | get $j) == $p } }
  if (do $hits $KNIGHT (own n $by)) or (do $hits $KING (own k $by)) { return true }
  # A white pawn takes towards rank 8, so it attacks from the row below.
  let pr = if $by == "w" { $r + 1 } else { $r - 1 }
  if ([-1 1] | any {|df| let j = at ($f + $df) $pr; $j >= 0 and ($b | get $j) == (own p $by) }) { return true }
  let straight = [(own r $by) (own q $by)]
  let diagonal = [(own b $by) (own q $by)]
  ($ROOK | any {|d| (ray $b $f $r $d) in $straight }) or ($BISHOP | any {|d| (ray $b $f $r $d) in $diagonal })
}

# Whether piece p (not a pawn) on square i moves to square j, its path clear.
def reaches [b: list, p: string, i: int, j: int]: nothing -> bool {
  let df = ($j mod 8) - ($i mod 8)
  let dr = ($j // 8) - ($i // 8)
  let t = $UP | get $p
  if $i == $j { return false }
  if $t == "N" { return (([($df | math abs) ($dr | math abs)] | sort) == [1 2]) }
  if $t == "K" { return (($df | math abs) <= 1 and ($dr | math abs) <= 1) }
  let straight = $df == 0 or $dr == 0
  let diagonal = ($df | math abs) == ($dr | math abs)
  if not (($t == "R" and $straight) or ($t == "B" and $diagonal) or ($t == "Q" and ($straight or $diagonal))) { return false }
  let sf = if $df > 0 { 1 } else if $df < 0 { -1 } else { 0 }
  let sr = if $dr > 0 { 1 } else if $dr < 0 { -1 } else { 0 }
  let n = [($df | math abs) ($dr | math abs)] | math max
  if $n <= 1 { return true }
  seq 1 ($n - 1) | all {|k| ($b | get ((($i // 8) + $k * $sr) * 8 + ($i mod 8) + $k * $sf)) == "" }
}

# The position after move m: {from, to, promo, castle (K, Q or ""), ep}.
def apply [s: record, m: record]: nothing -> record {
  let p = $s.board | get $m.from
  let took = ($s.board | get $m.to) != "" or $m.ep
  # One update per statement: nu 0.116 refuses a list's second update in the
  # same let or mut ("expected record, table or matrix").
  mut b = $s.board | update $m.to (if $m.promo == "" { $p } else { own $m.promo $s.turn })
  $b = ($b | update $m.from "")
  # En passant takes the pawn beside the one that moved.
  if $m.ep { $b = ($b | update (($m.from // 8) * 8 + ($m.to mod 8)) "") }
  if $m.castle != "" {
    let row = ($m.from // 8) * 8
    let rf = if $m.castle == "K" { 7 } else { 0 }
    let rt = if $m.castle == "K" { 5 } else { 3 }
    $b = ($b | update ($row + $rt) ($b | get ($row + $rf)))
    $b = ($b | update ($row + $rf) "")
  }
  # A king's move loses both castlings, and a rook's move from its corner,
  # or a capture on it, loses that side's.
  mut c = $s.castle
  if $p == "K" { $c = ($c | str replace -a -r '[KQ]' '') }
  if $p == "k" { $c = ($c | str replace -a -r '[kq]' '') }
  for x in [[63 K] [56 Q] [7 k] [0 q]] { if $m.from == $x.0 or $m.to == $x.0 { $c = ($c | str replace $x.1 '') } }
  let pawn = ($UP | get $p) == "P"
  let two = $pawn and ((($m.to // 8) - ($m.from // 8)) | math abs) == 2
  {board: $b turn: (other $s.turn) castle: $c ep: (if $two { ($m.from + $m.to) // 2 } else { -1 }) half: (if $pawn or $took { 0 } else { $s.half + 1 }) full: (if $s.turn == "b" { $s.full + 1 } else { $s.full })}
}

# Whether move m leaves the mover's own king safe.
def safe [s: record, m: record]: nothing -> bool {
  let n = apply $s $m
  let k = $n.board | enumerate | where item == (own k $s.turn) | get 0?.index
  $k == null or not (attacked $n.board $k $n.turn)
}

# The move a SAN names in position s, or null when it names no legal move or
# more than one. A piece that two could make, written without the file or
# rank that tells them apart, is the one that isn't pinned to its king.
export def resolve [s: record, san: string]: nothing -> any {
  let t = $san | str replace -r '[+#!?]+$' '' | str replace -a '0' 'O'
  let home = if $s.turn == "w" { 56 } else { 0 }
  if $t in ["O-O" "O-O-O"] {
    let side = if $t == "O-O" { "K" } else { "Q" }
    if not ($s.castle | str contains (own $side $s.turn)) or ($s.board | get ($home + 4)) != (own k $s.turn) or ($s.board | get ($home + (if $side == "K" { 7 } else { 0 }))) != (own r $s.turn) { return null }
    let empty = if $side == "K" { [5 6] } else { [1 2 3] }
    let crossed = if $side == "K" { [4 5 6] } else { [4 3 2] }
    if not ($empty | all {|f| ($s.board | get ($home + $f)) == "" }) or ($crossed | any {|f| attacked $s.board ($home + $f) (other $s.turn) }) { return null }
    return {from: ($home + 4) to: ($home + (if $side == "K" { 6 } else { 2 })) promo: "" castle: $side ep: false}
  }
  let m = $t | parse -r '^(?<p>[KQRBN]?)(?<ff>[a-h]?)(?<fr>[1-8]?)(?<x>x?)(?<to>[a-h][1-8])=?(?<promo>[QRBN]?)$' | get 0?
  if $m == null { return null }
  let to = index $m.to
  let target = $s.board | get $to
  if $target != "" and (color $target) == $s.turn { return null }
  let moves = if $m.p == "" {
    # A pawn: from the row behind its square, or two behind on its first move.
    let back = if $s.turn == "w" { 1 } else { -1 }
    let pawn = own p $s.turn
    let tf = $to mod 8
    let tr = $to // 8
    let last = if $s.turn == "w" { 0 } else { 7 }
    if ($tr == $last) != ($m.promo != "") { return null }
    if $m.x == "x" {
      if $m.ff == "" { return null }
      let ff = $FILES | str index-of $m.ff
      let from = at $ff ($tr + $back)
      let ep = $target == "" and $to == $s.ep
      if (($ff - $tf) | math abs) != 1 or $from < 0 or ($s.board | get $from) != $pawn or ($target == "" and not $ep) { return null }
      [{from: $from to: $to promo: $m.promo castle: "" ep: $ep}]
    } else {
      let one = at $tf ($tr + $back)
      let two = at $tf ($tr + 2 * $back)
      let first = if $s.turn == "w" { 6 } else { 1 }
      if $target != "" or ($m.ff != "" and $m.ff != ($m.to | str substring 0..0)) or $one < 0 { return null }
      if ($s.board | get $one) == $pawn { [{from: $one to: $to promo: $m.promo castle: "" ep: false}] } else if ($s.board | get $one) == "" and $two >= 0 and ($two // 8) == $first and ($s.board | get $two) == $pawn { [{from: $two to: $to promo: "" castle: "" ep: false}] } else { [] }
    }
  } else {
    if $m.promo != "" { return null }
    let p = own $m.p $s.turn
    $s.board | enumerate | where item == $p | get index
    | where {|i| ($m.ff == "" or ($i mod 8) == ($FILES | str index-of $m.ff)) and ($m.fr == "" or (8 - ($i // 8)) == ($m.fr | into int)) }
    | where {|i| reaches $s.board $p $i $to }
    | each {|i| {from: $i to: $to promo: "" castle: "" ep: false} }
  }
  let legal = $moves | where {|x| safe $s $x }
  if ($legal | length) == 1 { $legal.0 } else { null }
}

# The moves of a move list: its SANs, without move numbers, comments,
# numbered annotations or the result.
export def sans [text: string]: nothing -> list<string> {
  $text | str replace -a -r '\{[^}]*\}' ' ' | str replace -a -r '\$\d+' ' ' | str replace -a -r '\d+\.(\.\.)?' ' '
  | split row -r '\s+' | where {|w| $w != "" and $w not-in ["1-0" "0-1" "1/2-1/2" "*"] }
}

# The comments in a move list, PGN's, in braces, each with the ply it
# follows: 1 for a comment after the first move, 0 for one before any move
# (n3 #6202). Two comments after one move are one, in turn. A ply counts the
# words `sans` keeps.
export def notes [text: string]: nothing -> list<record<ply: int, text: string>> {
  $text | parse --regex '(?<c>\{[^}]*\})|(?<w>[^\s{}]+)'
  | reduce --fold {ply: 0, out: []} {|t, acc|
    if $t.c != null {
      let said = $t.c | str substring 1..<(($t.c | str length) - 1) | str trim | str replace -a -r '\s+' ' '
      if $said == "" { return $acc }
      let last = $acc.out | last
      if $last != null and $last.ply == $acc.ply {
        $acc | update out ($acc.out | drop | append {ply: $acc.ply, text: $"($last.text) ($said)"})
      } else {
        $acc | update out ($acc.out | append {ply: $acc.ply, text: $said})
      }
    } else {
      let w = $t.w | str replace -a -r '\$\d+' '' | str replace -r '^\d+\.(\.\.)?' ''
      if $w == "" or $w in ["1-0" "0-1" "1/2-1/2" "*"] { $acc } else { $acc | update ply ($acc.ply + 1) }
    }
  }
  | get out
}

# A move's name as a game is written, 7.Bxe4 for white's and 7...Nxe4 for
# black's, without its check, mate or ! and ? marks, so a link can name a
# move however it was written (n3 #6202).
export def move-name [before: record, san: string]: nothing -> string {
  $"($before.full)(if $before.turn == 'w' { '.' } else { '...' })($san | str replace -r '[+#!?]+$' '')"
}

# A name written for a move, as move-name writes it: spaces dropped, its
# marks dropped, 7. Bxe4+ and 7.Bxe4 alike.
export def name-of [written: string]: nothing -> string {
  $written | str replace -a -r '\s+' '' | str replace -r '[+#!?]+$' ''
}

# Every position of a game, the start first; or, when a move can't be
# played, no positions and the move that couldn't.
export def play [start: record, moves: list<string>]: nothing -> record {
  mut s = $start
  mut out = [$start]
  for san in $moves {
    let m = resolve $s $san
    if $m == null { return {positions: null failed: $san} }
    $s = (apply $s $m)
    $out = ($out | append $s)
  }
  {positions: $out failed: null}
}

# A card's chess fence read (n3 #5856, #6202): its first line may be a
# position as FEN, and a line that starts with a move number or a comment is
# moves; any other line is the caption. A fence with no moves is a position,
# the one game state in `positions`. Each move has its SAN, its name as a
# link names it (move-name), and the game state after it; a comment has the
# ply it follows. Null when the fence is neither a position nor a game whose
# every move can be played.
export def fence [src: string]: nothing -> any {
  let lines = $src | lines | each { str trim } | where $it != ""
  let first = read ($lines | get 0? | default "")
  let rest = if $first == null { $lines } else { $lines | skip 1 }
  let moves = $rest | where $it =~ '^(\d+\.|\{)'
  let caption = $rest | where $it !~ '^(\d+\.|\{)' | str join " "
  if ($moves | is-empty) {
    return (if $first == null { null } else { {positions: [$first] sans: [] names: [] notes: [] caption: $caption} })
  }
  let text = $moves | str join " "
  let sans = sans $text
  let game = play ($first | default (read $START)) $sans
  if $game.positions == null or ($sans | is-empty) { return null }
  let names = $sans | enumerate | each {|e| move-name ($game.positions | get $e.index) $e.item }
  {positions: $game.positions sans: $sans names: $names notes: (notes $text) caption: $caption}
}

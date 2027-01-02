# A document's Markdown drawn as HTML, with what n3 adds to Markdown: diff,
# chess and mermaid fences, links to a game's moves, and videos. The
# markdown and html types draw with it (types/).
use chess.nu

export def esc-html []: string -> string { str replace -a '&' '&amp;' | str replace -a '<' '&lt;' | str replace -a '>' '&gt;' | str replace -a '"' '&quot;' }

# A diff as a figure: its counts, and its text in data-raw, which its rows are put
# in from as it is sent (rows.nu drawn), so a column of diffs stays small. Copy
# takes that text, as the rows leave out the file's header.
export def diff-html [
  d: string
  --plain # its lines are in it, coloured by kind: what changed in a diff has two marks on a line, which the rows set apart
]: nothing -> string {
  let ks = $d | lines | kinds
  let added = $ks | where $it == added | length
  let removed = $ks | where $it == removed | length
  let body = if $plain { $d | lines | zip $ks | each {|p| $"<span class=\"($p.1)\">($p.0 | esc-html)</span>" } | str join } else { "" }
  let raw = if $plain { "" } else { $" data-raw=\"($d | esc-html | str replace -a "\n" "&#10;")\"" }
  $"<figure class=\"diff\" id=\"df-($d | hash md5)\"($raw)><figcaption><span class=\"added\">+($added)</span> <span class=\"removed\">&minus;($removed)</span></figcaption><pre><code>($body)</code></pre></figure>"
}

# What each line of a diff is. The header above a file's first hunk is told by
# its place, as a removed line can start with --- too.
def kinds []: list<string> -> list<string> {
  generate {|l, head = true|
    let head = if ($l | str starts-with "@@") { false } else { $head or ($l | str starts-with "diff ") }
    let k = if ($l | str starts-with "@@") { "hunk" } else if $head and $l =~ '^(diff |index |--- |\+\+\+ |(new|deleted|old) |(similarity|dissimilarity|rename|copy) )' { "file" } else if ($l | str starts-with "+") { "added" } else if ($l | str starts-with "-") { "removed" } else { "" }
    {out: $k next: $head}
  }
}

# A diff's lines, each a row of its line numbers, its sign and its code, as
# nu_plugin_diff draws them, so the coloured ones take their place and nothing
# moves.
export def diff-rows [d: string]: nothing -> string {
  let lines = $d | lines
  let row = {|kind, was, now, sign, code| $'<div class="row ($kind)"><div class="no">($was)</div><div class="no">($now)</div><div class="sign">($sign)</div><div class="code">($code | esc-html)</div></div>' }
  $lines | zip ($lines | kinds) | generate {|p, n|
    let l = $p.0
    let up = {|k| if ($n | get $k) == null { null } else { ($n | get $k) + 1 } }
    match $p.1 {
      "file" => { {out: (if ($l | str starts-with "diff --git ") or ($l | str starts-with "+++ ") and ($lines.0 | str starts-with "--- ") { $'<div class="file">($l | str replace -r "^.* b/" "" | esc-html)</div>' } else { "" }) next: $n} }
      "hunk" => {
        let at = $l | parse -r '^@@ -(?<old>\d+)(,\d+)? \+(?<new>\d+)' | get 0?
        {out: (do $row hunk-header "" "" "" $l) next: {old: (if $at != null { $at.old | into int }) new: (if $at != null { $at.new | into int })}}
      }
      "added" => { {out: (do $row add "" $n.new "+" ($l | str substring 1..)) next: {old: $n.old new: (do $up new)}} }
      "removed" => { {out: (do $row del $n.old "" "-" ($l | str substring 1..)) next: {old: (do $up old) new: $n.new}} }
      _ => {
        if ($l | str starts-with '\') or $n.old == null { {out: (do $row (if ($l | str starts-with '\') { "meta" } else { "ctx" }) "" "" "" $l) next: $n} } else {
          {out: (do $row ctx $n.old $n.new "" ($l | str substring 1..)) next: {old: (do $up old) new: (do $up new)}}
        }
      }
    }
  } {old: null new: null} | str join
}

# The one file a document's text is the diff of, as pulls.nu writes a document for
# each file: its path, and the lines its hunks add and remove. Null for any
# other text.
export def diff-file []: string -> any {
  let text = $in
  if not ($text | str starts-with "```diff\ndiff --git ") { return null }
  let ls = $text | str trim --right | lines
  if ($ls | last) != "```" or ($ls | where {|l| $l == "```" or ($l | str starts-with "diff --git ") } | length) != 2 { return null }
  let path = $ls.1 | parse -r '^diff --git a/\S+ b/(?<p>\S+)' | get 0?.p
  if $path == null { return null }
  # The header's ---/+++ lines come before the first hunk.
  let body = $ls | skip until {|l| $l | str starts-with "@@" }
  {path: $path added: ($body | where {|l| $l | str starts-with "+" } | length) removed: ($body | where {|l| $l | str starts-with "-" } | length)}
}

# A ```chess fence (n3 #5856) draws a board, read by chess fence: a
# position, or a game played from it or from the start. A game draws every
# position, the last one shown, and its Back, Forward and moves step through
# them (www/chess.js). A comment in braces after a move, as PGN writes one,
# shows under the board while that move's position does, after the move's
# name, and its move is marked in the list (n3 #6202). The pieces are the
# chess glyphs, each with U+FE0E so no browser draws a pawn as an emoji. A
# fence that isn't a position, or holds a move that can't be played, shows
# as its source.
const CHESS_GLYPHS = {K: "♔" Q: "♕" R: "♖" B: "♗" N: "♘" P: "♙" k: "♚" q: "♛" r: "♜" b: "♝" n: "♞" p: "♟"}
def board-html [s: record, --hidden]: nothing -> string {
  let squares = 0..7 | each {|r|
    let row = 0..7 | each {|f|
      let p = $s.board | get ($r * 8 + $f)
      let piece = if $p == "" { "" } else { $"<i class=\"(if $p in [K Q R B N P] { 'w' } else { 'b' })\" data-p=\"($p)\">($CHESS_GLYPHS | get $p)\u{FE0E}</i>" }
      $"<span class=\"sq(if ($f + $r) mod 2 == 1 { ' dark' } else { '' })\">($piece)</span>"
    }
    $"<b>(8 - $r)</b>($row | str join '')"
  }
  let files = [a b c d e f g h] | each { $"<b>($in)</b>" } | str join ""
  let label = $"(chess fen $s | split row ' ' | first), (if $s.turn == 'w' { 'White' } else { 'Black' }) to move"
  $"<div class=\"board\"(if $hidden { ' hidden' } else { '' }) role=\"img\" aria-label=\"($label | esc-html)\">($squares | str join '')<b></b>($files)</div>"
}
# A fence drawn, with the name of each of its moves (chess move-name), the
# first move's first, for the links in its card to find (md-html). `game` is
# its index among the card's fences.
def chess-game [src: string, game: int]: nothing -> record<html: string, names: list<string>> {
  let f = chess fence $src
  if $f == null { return {html: $"<pre>($src | esc-html)</pre>" names: []} }
  let caption = $f.caption | if $in == "" or $in =~ '[.!?:]$' { $in } else { $in + "." } | esc-html
  if ($f.sans | is-empty) {
    return {html: $"<figure class=\"chess\">(board-html $f.positions.0)(if $caption == '' { '' } else { $'<figcaption>($caption)</figcaption>' })</figure>" names: []}
  }
  let sans = $f.sans
  let n = $sans | length
  let notes = $f.notes
  let noted = $notes | get ply
  let boards = $f.positions | enumerate | each {|e| board-html $e.item --hidden=($e.index != $n) } | str join ""
  # Each move is a button, numbered as a game is written: 1.e4 e5 2.Nf3, or
  # 4...Nf6 for a game that starts with black's move.
  let plies = $sans | enumerate | each {|e|
    let before = $f.positions | get $e.index
    let num = if $before.turn == "w" { $"($before.full)." } else if $e.index == 0 { $"($before.full)..." } else { "" }
    $"<button type=\"button\" data-ply=\"($e.index + 1)\"(if ($e.index + 1) in $noted { ' data-noted' } else { '' })(if $e.index + 1 == $n { ' aria-current="step"' } else { '' })>($num)($e.item | esc-html)</button>"
  } | str join " "
  # A game with comments names the move shown under its board, with that
  # move's comment if it has one. Every position's line sits in one place,
  # which keeps the tallest one's height, so stepping through never moves
  # Back and Forward, or a Penstar page's flow.
  let said = if ($notes | is-empty) { "" } else {
    let ps = 0..$n | each {|i|
      let name = if $i == 0 { "Start" } else {
        let before = $f.positions | get ($i - 1)
        $"($before.full)(if $before.turn == 'w' { '.' } else { '...' })($sans | get ($i - 1))"
      }
      let c = $notes | where ply == $i | get 0?.text
      $"<p data-note-ply=\"($i)\"(if $i == $n { ' data-shown' } else { '' })><b>($name | esc-html)</b>(if $c == null { '' } else { ' ' + ($c | esc-html) })</p>"
    } | str join ""
    $"<div class=\"notes\" aria-live=\"polite\">($ps)</div>"
  }
  let step = "<div class=\"step\"><button type=\"button\" class=\"back\">Back</button><button type=\"button\" class=\"fwd\" disabled>Forward</button></div>"
  let start = $"<button type=\"button\" data-ply=\"0\"(if 0 in $noted { ' data-noted' } else { '' })>Start</button>"
  {html: $"<chess-moves data-game=\"($game)\" data-ignore-morph><figure class=\"chess\">($boards)($said)($step)<figcaption>(if $caption == '' { '' } else { $caption + ' ' })<span class=\"moves\">($start) ($plies)</span></figcaption></figure></chess-moves>" names: $f.names}
}

# A link in a card's text whose target names a move, [7.Bxe4](#7.Bxe4) or
# [23...Kb7](#23...Kb7), steps a game of the same card to it (www/chess.js):
# the nearest game above the link with that move, or else the nearest below.
# It is marked with the game and the move's ply; a link naming no move of
# the card's games stays as written. `parts` is the card's HTML cut at its
# fences, so part i comes before game i (n3 #6202).
def move-links [parts: list<string>, games: list<record>]: nothing -> list<string> {
  $parts | enumerate | each {|p|
    let order = ($games | enumerate | where index < $p.index | get index | reverse) ++ ($games | enumerate | where index >= $p.index | get index)
    $p.item | parse --regex 'href="#(?<t>\d+\.[^"]*)"' | get t | uniq | reduce --fold $p.item {|t, html|
      let name = chess name-of ($t | url decode)
      let hit = $order | each {|g| {g: $g ply: (($games | get $g).names | enumerate | where item == $name | get 0?.index)} } | where ply != null | get 0?
      if $hit == null { $html } else { $html | str replace -a $'href="#($t)"' $'href="#($t)" data-game="($hit.g)" data-move-ply="($hit.ply + 1)"' }
    }
  }
}

# A document may hold HTML of its own (--trusted), since only the person and the
# clanker write documents (n3 #340).
export def md-html [--trusted]: string -> string {
  let src = $in
  # A diff or a chess fence inside a longer one (```` or ~~~) is shown as
  # written, so a card can show how to write one.
  let kept = $src | parse --regex '(?ms)^(?<f>(````+|~~~+)[^\n]*\n.*?\n\2[ \t]*$)' | get f
  let src = $kept | enumerate | reduce --fold $src {|k, acc| $acc | str replace $k.item $"N3KEEP($k.index)K" }
  # A fence opens and closes at a line's start. Inside, every line of a diff
  # starts with its mark, so a fence in the text it shows can't end it.
  let diffs = $src | parse --regex '(?ms)^```diff\n(?<d>.*?)\n```$' | get d
  let src = $diffs | enumerate | reduce --fold $src {|d, acc| $acc | str replace $"```diff\n($d.item)\n```" $"N3DIFF($d.index)" }
  let boards = $src | parse --regex '(?ms)^```chess\n(?<d>.*?)\n```$' | get d
  let src = $boards | enumerate | reduce --fold $src {|d, acc| $acc | str replace $"```chess\n($d.item)\n```" $"\n\nN3CHESS($d.index)\n\n" }
  let src = $kept | enumerate | reduce --fold $src {|k, acc| $acc | str replace $"N3KEEP($k.index)K" $k.item }
  let html = $src | md-mermaid $trusted
  let html = $diffs | enumerate | reduce --fold $html {|d, acc| $acc | str replace $"<p>N3DIFF($d.index)</p>" (diff-html $d.item) }
  let games = $boards | enumerate | each {|d| chess-game $d.item $d.index }
  let cut = $html | split row -r '<p>N3CHESS\d+</p>'
  let html = if ($games | is-empty) { $html } else if ($cut | length) != ($games | length) + 1 {
    $games | enumerate | reduce --fold $html {|g, acc| $acc | str replace $"<p>N3CHESS($g.index)</p>" $g.item.html }
  } else {
    move-links $cut $games | enumerate | each {|p| $p.item + ($games | get -o $p.index | get -o html | default "") } | str join ""
  }
  # A picture whose file is a video plays where it sits, with a link to
  # download it (n3 #1133).
  $html | str replace -a -r '(?:<p>)?<img src="([^"]+\.(?:mp4|webm|mov))"[^>]*>(?:</p>)?' (video-html '$1')
}

# A redraw leaves the player alone (data-ignore-morph), as its state is the
# player's own (n3 #1875). templates/cards.html draws the same player for a
# video sent with a request.
export def video-html [url: string]: nothing -> string {
  $"<figure class=\"video\"><media-controller data-ignore-morph><video slot=\"media\" src=\"($url)#t=0.1\" playsinline preload=\"metadata\"></video><media-control-bar><media-play-button></media-play-button><media-time-range></media-time-range><media-time-display showduration></media-time-display><media-fullscreen-button></media-fullscreen-button></media-control-bar></media-controller><figcaption><a href=\"($url)\" download>download</a></figcaption></figure>"
}

# The version of nu_plugin_mermaid the board loaded, or "" where it has none.
# The columns are drawn again when it changes (actors/columns.nu).
export def drawer []: nothing -> string { plugin list | where name == mermaid | get version | str join }

# A ```mermaid fence in a card's Markdown becomes an SVG, or a treemap's HTML,
# drawn on the server by nu_plugin_mermaid. Without it, or where it can't draw
# one, the diagram shows as its source.
def md-mermaid [trusted: bool]: string -> string {
  let chunks = $in | split row "```mermaid"
  let diagrams = $chunks | skip 1 | each {|c| $c | split row "```" | first | str trim }
  let rests = $chunks | skip 1 | each {|c| $c | split row "```" | skip 1 | str join "```" }
  let md = $rests | enumerate | reduce --fold ($chunks | first) {|r, acc| $"($acc)\n\nN3DIAGRAM($r.index)\n\n($r.item)" }
  let draws = ($diagrams | is-not-empty) and (drawer) != ""
  let drawn = if $trusted { {__html: $md} | .md } else { $md | .md }
  $diagrams | enumerate | reduce --fold ($drawn | get __html) {|d, html|
    let drawing = if not $draws { null } else { try { $d.item | mermaid --id $"d-($d.item | hash md5 | str substring 0..<10)" } catch { null } }
    # Mermaid draws at width 100% with its own width as a max-width. The
    # diagram takes that width as its own, so it can sit beside another (n3
    # #2761), and common.css shrinks it to fit a narrower card.
    let svg = $drawing | default "" | str replace -r '^<svg([^>]*?) width="100%"([^>]*?) style="max-width: ([\d.]+)px;"' '<svg$1 width="$3"$2'
    let out = if $svg != "" { $"<figure class=\"diagram\">($svg)</figure>" } else { $"<pre>($d.item | esc-html)</pre>" }
    $html | str replace $"<p>N3DIAGRAM($d.index)</p>" $out
  }
}

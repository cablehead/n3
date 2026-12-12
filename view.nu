# What the board's templates need, built from the folded board.
use http-nu/html [ICONIFY SCRIPT-ICONIFY]
use fold.nu
use chess.nu
const HERE = path self .

export def esc-html []: string -> string { str replace -a '&' '&amp;' | str replace -a '<' '&lt;' | str replace -a '>' '&gt;' | str replace -a '"' '&quot;' }

export def send-box [sig: string, url: string, placeholder: string, --label: string = "Send", --area]: nothing -> string {
  let busy = $"($sig)_busy"
  let submit = "$" + $sig + ".trim() && ($" + $busy + " = true, @post('" + $url + "'))"
  let images = $"($sig)_images"
  let chips = $"<div class=\"send-chips\" data-ignore-morph data-effect=\"$($images) === '' && el.dispatchEvent\(new CustomEvent\('n3-chips-clear', {bubbles: true}\)\)\"></div><input type=\"hidden\" data-bind:($images)>"
  let words = $"data-bind:($sig) data-attr:disabled=\"$($busy)\" autocapitalize=\"off\" autocorrect=\"off\" autocomplete=\"off\" placeholder=\"($placeholder)\" aria-label=\"($placeholder)\""
  let field = if $area { $"<textarea ($words)></textarea>" } else { $"<input ($words)>" }
  $"<form class=\"send-box\" data-signals:($sig)__ifmissing=\"''\" data-signals:($images)__ifmissing=\"''\" data-on:submit=\"($submit)\">($chips)($field)<button type=\"submit\" data-attr:disabled=\"$($busy)\">($label)</button></form>"
}
export def busy-area [...sigs: string]: nothing -> string {
  let defs = $sigs | each {|s| $"data-signals:($s)_busy=\"false\"" } | str join " "
  let any = $sigs | each {|s| $"$($s)_busy" } | str join " || "
  $"($defs) data-class:busy=\"($any)\""
}
def reset-signals [values: record]: nothing -> string {
  let pairs = $values | transpose k v | each {|r| $"($r.k): ($r.v | to json -r | str replace -a '"' "'")" } | str join ", "
  $"data-signals=\"{($pairs)}\""
}
def act [label: string, --on: string, --show: string, --prevent]: nothing -> string {
  let show_attr = if $show == null { "" } else { $" data-show=\"($show)\"" }
  $"<button type=\"button\" class=\"act\"($show_attr) data-on:click(if $prevent { '__prevent' } else { '' })=\"($on)\">($label)</button>"
}
def ms-of [at: string]: nothing -> int { try { $at | into datetime | into int | $in // 1000000 } catch { 0 } }
export def ago-text [ms: int]: nothing -> string {
  let s = [0 ((((date now | into int) // 1000000) - $ms) // 1000)] | math max
  if $s < 60 { $"($s)s ago" } else if $s < 3600 { $"($s // 60)m ago" } else if $s < 86400 { $"($s // 3600)h ago" } else { $"($s // 86400)d (($s // 3600) mod 24)h ago" }
}

# A ```mermaid fence in a card's Markdown becomes an SVG, or a treemap's HTML,
# drawn on the server by tools/n3-mermaid (built to bin/) or the program
# N3_MERMAID names.
def diff-html [d: string]: nothing -> string {
  let lines = $d | lines
  let kind = {|l|
    if ($l | str starts-with "+++") or ($l | str starts-with "---") or ($l | str starts-with "diff ") or ($l | str starts-with "index ") { "file" } else if ($l | str starts-with "@@") { "hunk" } else if ($l | str starts-with "+") { "added" } else if ($l | str starts-with "-") { "removed" } else { "" }
  }
  let ks = $lines | each {|l| do $kind $l }
  let body = $lines | zip $ks | each {|p| $"<span class=\"($p.1)\">($p.0 | esc-html)</span>" } | str join ""
  $"<figure class=\"diff\"><figcaption><span class=\"added\">+($ks | where $it == added | length)</span> <span class=\"removed\">&minus;($ks | where $it == removed | length)</span></figcaption><pre><code>($body)</code></pre></figure>"
}

# A ```chess fence (n3 #5856) draws a board. Its first line may be a
# position as FEN. A line that starts with a move number is moves, in SAN,
# played from that position or from the start; any other line is the
# caption. A fence of moves draws every position of the game, the last one
# shown, and its Back, Forward and moves step through them (www/chess.js).
# The pieces are the chess glyphs, each with U+FE0E so no browser draws a
# pawn as an emoji. A fence that isn't a position, or holds a move that
# can't be played, shows as its source.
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
def chess-html [src: string]: nothing -> string {
  let source = $"<pre>($src | esc-html)</pre>"
  let lines = $src | lines | each { str trim } | where $it != ""
  let first = chess read ($lines | get 0? | default "")
  let rest = if $first == null { $lines } else { $lines | skip 1 }
  let moves = $rest | where $it =~ '^\d+\.'
  let caption = $rest | where $it !~ '^\d+\.' | str join " " | if $in == "" or $in =~ '[.!?:]$' { $in } else { $in + "." } | esc-html
  if ($moves | is-empty) {
    if $first == null { return $source }
    return $"<figure class=\"chess\">(board-html $first)(if $caption == '' { '' } else { $'<figcaption>($caption)</figcaption>' })</figure>"
  }
  let sans = chess sans ($moves | str join " ")
  let game = chess play ($first | default (chess read $chess.START)) $sans
  if $game.positions == null or ($sans | is-empty) { return $source }
  let n = $sans | length
  let boards = $game.positions | enumerate | each {|e| board-html $e.item --hidden=($e.index != $n) } | str join ""
  # Each move is a button, numbered as a game is written: 1.e4 e5 2.Nf3, or
  # 4...Nf6 for a game that starts with black's move.
  let plies = $sans | enumerate | each {|e|
    let before = $game.positions | get $e.index
    let num = if $before.turn == "w" { $"($before.full)." } else if $e.index == 0 { $"($before.full)..." } else { "" }
    $"<button type=\"button\" data-ply=\"($e.index + 1)\"(if $e.index + 1 == $n { ' aria-current="step"' } else { '' })>($num)($e.item | esc-html)</button>"
  } | str join " "
  let step = "<div class=\"step\"><button type=\"button\" class=\"back\">Back</button><button type=\"button\" class=\"fwd\" disabled>Forward</button></div>"
  $"<chess-moves data-ignore-morph><figure class=\"chess\">($boards)($step)<figcaption>(if $caption == '' { '' } else { $caption + ' ' })<span class=\"moves\"><button type=\"button\" data-ply=\"0\">Start</button> ($plies)</span></figcaption></figure></chess-moves>"
}

# A clip may hold HTML of its own (--trusted), since only the person and the
# engine write clips (n3 #340).
def md-html [--trusted]: string -> string {
  let src = $in
  # A fence opens and closes at a line's start. Inside, every line of a diff
  # starts with its mark, so a fence in the text it shows can't end it.
  let diffs = $src | parse --regex '(?ms)^```diff\n(?<d>.*?)\n```$' | get d
  let src = $diffs | enumerate | reduce --fold $src {|d, acc| $acc | str replace $"```diff\n($d.item)\n```" $"N3DIFF($d.index)" }
  # A chess fence inside a longer one (```` or ~~~) is shown as written, so a
  # card can show how to write one.
  let kept = $src | parse --regex '(?ms)^(?<f>(````+|~~~+)[^\n]*\n.*?\n\2[ \t]*$)' | get f
  let src = $kept | enumerate | reduce --fold $src {|k, acc| $acc | str replace $k.item $"N3KEEP($k.index)K" }
  let boards = $src | parse --regex '(?ms)^```chess\n(?<d>.*?)\n```$' | get d
  let src = $boards | enumerate | reduce --fold $src {|d, acc| $acc | str replace $"```chess\n($d.item)\n```" $"\n\nN3CHESS($d.index)\n\n" }
  let src = $kept | enumerate | reduce --fold $src {|k, acc| $acc | str replace $"N3KEEP($k.index)K" $k.item }
  let html = $src | md-mermaid $trusted
  let html = $diffs | enumerate | reduce --fold $html {|d, acc| $acc | str replace $"<p>N3DIFF($d.index)</p>" (diff-html $d.item) }
  let html = $boards | enumerate | reduce --fold $html {|d, acc| $acc | str replace $"<p>N3CHESS($d.index)</p>" (chess-html $d.item) }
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

def md-mermaid [trusted: bool]: string -> string {
  let chunks = $in | split row "```mermaid"
  let diagrams = $chunks | skip 1 | each {|c| $c | split row "```" | first | str trim }
  let rests = $chunks | skip 1 | each {|c| $c | split row "```" | skip 1 | str join "```" }
  let md = $rests | enumerate | reduce --fold ($chunks | first) {|r, acc| $"($acc)\n\nN3DIAGRAM($r.index)\n\n($r.item)" }
  let mermaid = $env.N3_MERMAID? | default ($HERE | path join bin n3-mermaid)
  let drawn = if $trusted { {__html: $md} | .md } else { $md | .md }
  $diagrams | enumerate | reduce --fold ($drawn | get __html) {|d, html|
    # With no drawer installed, the diagram shows as its source.
    let run = if ($mermaid | path exists) { do { $d.item | ^$mermaid $"d-($d.item | hash md5 | str substring 0..<10)" } | complete } else { {exit_code: 1 stdout: ""} }
    # Mermaid draws at width 100% with its own width as a max-width. The
    # diagram takes that width as its own, so it can sit beside another (n3
    # #2761), and common.css shrinks it to fit a narrower card.
    let svg = $run.stdout | str replace -r '^<svg([^>]*?) width="100%"([^>]*?) style="max-width: ([\d.]+)px;"' '<svg$1 width="$3"$2'
    let out = if $run.exit_code == 0 and ($svg | str starts-with "<") { $"<figure class=\"diagram\">($svg)</figure>" } else { $"<pre>($d.item | esc-html)</pre>" }
    $html | str replace $"<p>N3DIAGRAM($d.index)</p>" $out
  }
}

# An old request's page: the column and card picked then, as ?column=<task or
# s<stack>>#c-<card>.
def sent-from [page: string]: nothing -> record {
  let col = $page | parse -r '[?&]column=(?<c>s?\d+)' | get 0?.c
  let card = $page | parse -r '#c-(?<n>\d+)$' | get 0?.n
  let stack = $page | parse -r '^/stacks/(?<n>\d+)/' | get 0?.n
  let col = if $col == null and $stack != null { $"s($stack)" } else { $col }
  if $col == null { return {page: ""} }
  let is_stack = $col | str starts-with "s"
  let what = if $is_stack { $"document #($col)" } else { $"#($col)" }
  {
    page: $page
    page_href: $"/($col | str replace 's' '')(if $card == null { '' } else { $'/($card)' })"
    page_label: (if $card == null or $card == ($col | str replace "s" "") { $what } else { $"($what), (if $is_stack { 'clip' } else { 'card' }) #($card)" })
  }
}

# An older focus path put a thread's document first:
# /<document>/<thread>/<card> (n3 #1392).
def focus-from [c: record]: nothing -> record {
  {page: $c.focus page_label: $c.focus page_href: ($c.focus | str replace -r '@\d+$' '' | str replace -r '^/\d+(/\d+/\d+)$' '$1')}
}

export def stacks-of [b: record, q: record, --depth: int = 0]: nothing -> list {
  # An old request's page counts its document only when it was sent from that
  # document's own column. From a thread's column it was N, which joins no
  # document (n3 #1404).
  let col = $q.page? | default "" | parse -r '[?&]column=(?<c>s?\d+)' | get 0?.c
  let sn = $q.page? | default "" | parse -r '^/stacks/(?<n>\d+)/' | get 0?.n
  let page = if $sn != null and ($col == null or $col == $"s($sn)") { $sn } else { null }
  # A new thread joins the document it was forked from. One started with N
  # only notes what had focus (n3 #1392).
  let about = if ($q.about? | default false) and $q.focus_doc? != null { [$q.focus_doc] } else { [] }
  let own = [$page] | compact | append $about | append ($q.stacks? | default [])
  let src = if $depth > 3 or $q.from? == null { null } else { $b.cards | get -o ($q.from | into string) }
  let root = if $src == null { null } else if $src.re == "" { $src } else { $b.cards | get -o $src.re }
  let inherited = if $root == null { [] } else { stacks-of $b $root --depth ($depth + 1) | each { str replace -r '^s' '' } }
  let out = $q.out? | default []
  $own | append $inherited | uniq | where $it not-in $out | each {|s| $"s($s)" }
}

def card-view [c: record, edit?: record]: nothing -> record {
  let ms = ms-of $c.at
  let body = if $c.kind == response { {html: ($c.text | clip-html ($c.type? | default ''))} } else if ($c.diff? | default "") != "" { {html: $"<p>($c.text | esc-html)</p>(diff-html $c.diff)"} } else { {text_html: ($c.text | esc-html)} }
  $c | merge $body | merge {
    ms: $ms ago: (ago-text $ms) steps_done: ($c.steps | where done | length)
    uploads: ($c.images? | default [] | append ($c.answer_images? | default []) | each {|u| let name = $u | path basename; {url: $u name: $name size: "" kind: (if ($name | str downcase) =~ '\.(png|jpe?g|gif|webp)$' { "image" } else if ($name | str downcase) =~ '\.(mp4|webm|mov)$' { "video" } else { "file" })} })
    raw: ($c.text | esc-html | str replace -a "\n" "&#10;")
    picked: ($c.answer | split row "\n" | first) note: ($c.answer | split row "\n" | skip 1 | str join "\n" | str trim)
  }
  | merge (if ($c.focus? | default "") != "" { focus-from $c } else { sent-from $c.page })
  | if $c.text == "" and $c.from? != null { insert noun fork } else if $edit != null { insert edit $edit } else { $in }
}

# Your answer to an ask is a card of its own right after it (n3 #1482). It is
# drawn from the ask, so it takes no id of its own.
def answer-view [c: record]: nothing -> record {
  let at = $c.answered_at? | default $c.at
  let ms = ms-of $at
  let picked = $c.answer | split row "\n" | first
  {
    id: $"a($c.id)" kind: request re: $c.re noun: answer label: $"#($c.id)" href: $"#c-($c.id)" unstored: true
    text: "" text_html: "" at: $at ms: $ms ago: (ago-text $ms) status: "" steps: [] steps_done: 0 page: "" choices: []
    raw: ($c.answer | esc-html | str replace -a "\n" "&#10;")
    answer_of: {choices: $c.choices picked: $picked note: ($c.answer | split row "\n" | skip 1 | str join "\n" | str trim) answer: $c.answer}
    uploads: ($c.answer_images? | default [] | each {|u| let name = $u | path basename; {url: $u name: $name size: "" kind: (if ($name | str downcase) =~ '\.(png|jpe?g|gif|webp)$' { "image" } else { "file" })} })
  }
}

# A fork's context (n3 #3222): the stack it was forked from, up to the card or
# clip it was forked from, after that stack's own context when it is a fork
# too.
export def forked [b: record, q: record, --depth: int = 0]: nothing -> record {
  let from = $q.from? | default "" | into string
  let doc = if ($b.clips | get -o $from) == null { null } else { $b.stacks | get -o ($q.focus_doc? | default "" | into string) }
  if $doc != null {
    let cs = $doc.clips | take until {|i| ($i | into string) == $from } | append ($from | into int) | each {|i| $b.clips | get -o ($i | into string) } | compact
    return {before: $cs from_href: $"/($doc.id)/($from)" from_label: $"($doc.name), clip #($from)" page: ""}
  }
  let src = $b.cards | get -o $from
  if $src == null or $depth > 3 { return {before: []} }
  let root = if $src.re == "" { $src } else { $b.cards | get -o $src.re }
  let cs = $b.cards | values | where {|c| ($c.id == $root.id or $c.re == ($root.id | into string)) and $c.id <= $src.id } | sort-by id
  {before: ((forked $b $root --depth ($depth + 1)).before | append $cs) from_href: $"/($root.id)/($from)" from_label: $"#($root.id), card #($from)"}
}

export def threads [--all, --only: list<string>]: record -> list {
  let b = $in
  $b | fold tasks | where {|t| $all or not $t.request.cleared } | where {|t| $only == null or ($t.request.id | into string) in $only } | each {|t|
    let id = $t.request.id
    let fork = forked $b $t.request
    let finished = $t.lane in [finished snoozed] and not ($t.asleep and $t.ask_lane == needs)
    let asking = $t.ask_lane == needs
    # A follow-up can be sent while a card is in flight, and waits for the
    # engine (n3 #1404).
    let moving = $t.lane == "moving"
    let edit = if $finished or $asking { {url: $"/followup/($id)" sig: $"fu($id)"} } else { null }
    let latest = $t.responses | last | default $t.request
    # An answer is the thread's newest moment too, so the column comes to the
    # front when you answer, as with a follow-up (n3 #1482).
    let answered = $t.responses | where {|c| ($c.choices | is-not-empty) and $c.answer != "" } | get -o answered_at | compact | each {|a| ms-of $a }
    let ms = [(ms-of $latest.at)] | append $answered | math max
    let at = {|k, label| act $label --show $"$sleep($id)_open && !$sleep($id)_busy" --on $"$sleep($id)_busy = true; @post\('/tag?target=($id)&tag=stashed&' + window.n3Sleep.query\('($k)'\)\)" --prevent }
    {
      request: (card-view $t.request $edit | merge ($fork | reject before)) responses: ($t.responses | each {|c| let v = card-view $c $edit; if ($c.choices | is-not-empty) and $c.answer != "" { [$v (answer-view $c)] } else { [$v] } } | flatten)
      before: ($fork.before | each {|c| if $c.kind? == null { clip-card $c } else { card-view $c } })
      lane: $t.lane asleep: $t.asleep asleep_ask: ($t.asleep and $t.ask_lane == needs) class: "" class_line: "" stacks: (stacks-of $b $t.request) stack: (stacks-of $b $t.request | str join " ")
      stack_links: (stacks-of $b $t.request | each {|k| let n = $k | str substring 1..; {id: $n name: ($b.stacks | get -o $n | get -o name | default $k)} })
      since_ms: $ms
      area: (if $finished or $asking { [(busy-area $"sleep($id)" $"wake($id)") (reset-signals {$"wake($id)_busy": false $"sleep($id)_open": false})] | str join " " } else { "" })
      acts: (if $finished or $asking { {
        # It names its action, and the page's one list of actions runs it (n3
        # #1167).
        foot_clear: "<button type=\"button\" class=\"act\" data-action=\"clear\">clear</button>"
        foot_sleep: (if $t.asleep { act "wake" --show $"!$wake($id)_busy" --on $"$wake($id)_busy = true; @post\('/tag?target=($id)&tag=stashed&on=false'\)" --prevent } else { [(act "sleep" --on $"$sleep($id)_open = !$sleep($id)_open" --prevent) (do $at morning "until morning") (do $at monday "until Monday") (do $at hours "for 2 hours")] | str join "" })
      } } else { {} })
    }
  }
}

def clip-card [c: record]: nothing -> record {
  # A made-up clip on /design carries its text; a stored one is read from the
  # store.
  let text = if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string }
  {
    id: ($c.id | into string) kind: response noun: clip status: done at: "" label: $"#($c.id)" href: $"#c-($c.id)"
    ver: ($c.versions? | default [] | length | if $in > 1 { {of: $in url: $"/clips/($c.id)/versions/"} } else { null })
    edit: {url: $"/clips/($c.id)" sig: clip_text mode: save}
    page: (if $c.source? == null { "" } else { $"/($c.source)" })
    page_href: (if $c.source? == null { "" } else { $"/($c.source)" })
    page_label: (if $c.source? == null { "" } else { $"#($c.source)" })
    # Only a clip made as html, such as a PR's status, draws its HTML. Any
    # other shows HTML as text, as examples in a clip must (n3 #15110).
    html: ($text | clip-html ($c.type? | default '')) raw: ($text | esc-html | str replace -a "\n" "&#10;")
  }
}

# A thread's card in a document is drawn as a clip with its thread as its
# source. A card is history, so it has no edit (n3 #5123).
def card-clip [c: record]: nothing -> record {
  let t = if $c.re == "" { $c.id } else { $c.re }
  clip-card {id: $c.id text: $c.text type: ($c.type? | default '') source: $t} | reject edit | merge {noun: (if ($c.choices? | default [] | is-not-empty) { "ask" } else { $c.kind })}
}

export def stacks [doc_card: closure, --only: list<string>]: record -> list {
  let b = $in
  $b.stacks | values | where {|s| $only == null or ($s.id | into string) in $only } | each {|s|
    let cs = $s.clips | each {|i| $b | fold item $i } | compact
    {id: ($s.id | into string) name: $s.name n: ($cs | length) ms: (ms-of $s.at) clips: ($cs | each {|c| do $doc_card (if $c.kind? == null { clip-card $c } else { card-clip $c }) })}
  }
}

# One version of a clip, n counting from 1: its text, what changed from the
# version before, and the thread that made it. A version on /design carries
# its text; a stored one carries its hash.
export def clip-version [n: int]: record -> record {
  let c = $in
  let vs = $c.versions? | default []
  let text = {|v| if $v.text? != null { $v.text } else { .cas $v.hash | default "" | into string } }
  let v = $vs | get ($n - 1)
  let now = do $text $v
  let was = if $n > 1 { do $text ($vs | get ($n - 2)) } else { null }
  let d = if $was == null { "" } else {
    let a = mktemp -t n3ver.XXXXXX; let z = mktemp -t n3ver.XXXXXX
    $was | save -f $a; $now | save -f $z
    let d = ^diff -U2 $a $z | complete | get stdout | lines | skip 2 | where {|l| not ($l | str starts-with '\') } | str join "\n"
    rm -f $a $z; $d
  }
  let by = if $v.source? == null { "" } else { $" by <a href=\"/($v.source)\">#($v.source)</a>" }
  let when = try { $v.at | into datetime | format date "%b %-d, %H:%M" } catch { "" }
  let made = if $by == "" and $when == "" { "" } else { $", made($by)(if $when == '' { '' } else { $' on ($when)' })" }
  let note = $"<p class=\"ver-note\">Version ($n) of ($vs | length)($made)</p>"
  let many = $d | lines | where {|l| $l =~ '^[+-]' } | length
  let changes = if $d == "" { "" } else { $"<details class=\"ver-changes\"(if $many <= 8 { ' open' } else { '' })><summary>What changed from version ($n - 1)</summary>(diff-html $d)</details>" }
  {n: $n of: ($vs | length) html: ($now | clip-html ($c.type? | default '')) changes: $changes note: $note}
}

export def clip-html [type: string = '']: string -> string { if $type == 'html' { md-html --trusted } else { md-html } }

export def counts [ts: list]: nothing -> record {
  {needs: ($ts | where lane == needs | length) finished: ($ts | where lane == finished | length) moving: ($ts | where lane == moving | length) snoozed: ($ts | where lane == snoozed | length)}
}

export def icons []: nothing -> record {
  {
    script: (SCRIPT-ICONIFY | get __html)
    bell_off: (ICONIFY "lucide:bell-off" {width: "15" height: "15" class: "when-off"} | get __html)
    bell: (ICONIFY "lucide:bell" {width: "15" height: "15" class: "when-on"} | get __html)
    sun: (ICONIFY "lucide:sun" {width: "15" height: "15" class: "when-dark"} | get __html)
    send: (ICONIFY "lucide:send" {width: "15" height: "15"} | get __html)
    moon: (ICONIFY "lucide:moon" {width: "15" height: "15" class: "when-light"} | get __html)
    pencil: (ICONIFY "lucide:pencil-line" {width: "15" height: "15"} | get __html)
    pulse: (ICONIFY "lucide:activity" {width: "15" height: "15"} | get __html)
    record: (ICONIFY "lucide:circle-dot" {width: "15" height: "15"} | get __html)
  }
}

# Settings (n3 #1799). sections: [{name, rows: [{name, html}]}], each row's
# html its control, drawn as given.
export def settings [sections: list]: nothing -> string {
  let cards = $sections | each {|s|
    let rows = $s.rows | each {|r| $'<dt>($r.name | esc-html)</dt><dd>($r.html)</dd>' } | str join
    $'<section class="card"><div class="card-head"><span>($s.name | esc-html)</span></div><dl>($rows)</dl></section>'
  } | str join
  $'<div class="settings">($cards)</div>'
}

# Each burst of a stream is followed 50 ms later by a comment the page
# ignores. WebKit leaves the end of a burst unread until more comes down the
# stream, so the last columns of a slide waited for the next heartbeat, up to
# 3 s (n3 #4017).
export def settled []: any -> any {
  each {|burst| if ($burst | is-empty) { [] } else { $burst | append {settle: true} } }
  | flatten
  | each {|e| if ($e.settle? | default false) { sleep 50ms; {comment: ""} } else { $e } }
}

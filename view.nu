# What n2's columns templates need, built from the folded board: the same
# fields n2's server gives them (serve.nu: threads, base, send-box, act),
# so templates/ is n2's, unchanged.
use http-nu/html [ICONIFY SCRIPT-ICONIFY]
use fold.nu
const HERE = path self .

export def esc-html []: string -> string { str replace -a '&' '&amp;' | str replace -a '<' '&lt;' | str replace -a '>' '&gt;' | str replace -a '"' '&quot;' }

# --area: the words in a textarea, lines and all (the iPhone's new request, n3 #4078)
export def send-box [sig: string, url: string, placeholder: string, --token, --label: string = "Send", --area]: nothing -> string {
  let busy = $"($sig)_busy"
  let post = "@post('" + $url + "')"
  let submit = if $token { "$" + $sig + ".trim() && ($" + $sig + "_token = Math.random().toString(36).slice(2), $" + $busy + " = true, " + $post + ")" } else { "$" + $sig + ".trim() && ($" + $busy + " = true, " + $post + ")" }
  let token_def = if $token { $" data-signals:($sig)_token__ifmissing=\"''\"" } else { "" }
  let images = $"($sig)_images"
  let chips = $"<div class=\"send-chips\" data-ignore-morph data-effect=\"$($images) === '' && el.dispatchEvent\(new CustomEvent\('n3-chips-clear', {bubbles: true}\)\)\"></div><input type=\"hidden\" data-bind:($images)>"
  let words = $"data-bind:($sig) data-attr:disabled=\"$($busy)\" autocapitalize=\"off\" autocorrect=\"off\" autocomplete=\"off\" placeholder=\"($placeholder)\" aria-label=\"($placeholder)\""
  let field = if $area { $"<textarea ($words)></textarea>" } else { $"<input ($words)>" }
  $"<form class=\"send-box\" data-signals:($sig)__ifmissing=\"''\" data-signals:($images)__ifmissing=\"''\"($token_def) data-on:submit=\"($submit)\">($chips)($field)<button type=\"submit\" data-attr:disabled=\"$($busy)\">($label)</button></form>"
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
  if $on != null { $"<button type=\"button\" class=\"act\"($show_attr) data-on:click(if $prevent { '__prevent' } else { '' })=\"($on)\">($label)</button>" } else { $"<span class=\"act\">($label)</span>" }
}
def ms-of [at: string]: nothing -> int { try { $at | into datetime | into int | $in // 1000000 } catch { 0 } }
export def ago-text [ms: int]: nothing -> string {
  let s = [0 ((((date now | into int) // 1000000) - $ms) // 1000)] | math max
  if $s < 60 { $"($s)s ago" } else if $s < 3600 { $"($s // 60)m ago" } else if $s < 86400 { $"($s // 3600)h ago" } else { $"($s // 86400)d (($s // 3600) mod 24)h ago" }
}

# A card's Markdown as n2 draws it: a ```mermaid fence becomes an SVG, or
# a treemap's HTML, drawn on the server by n3-mermaid (tools/n3-mermaid, built to bin/), or
# the program N3_MERMAID names.
# A ```diff fence, drawn: each line marked as added, removed, a hunk's
# head or a file's, and the lines added and removed counted above it
# (n3 #340).
def diff-html [d: string]: nothing -> string {
  let lines = $d | lines
  let kind = {|l|
    if ($l | str starts-with "+++") or ($l | str starts-with "---") or ($l | str starts-with "diff ") or ($l | str starts-with "index ") { "file" } else if ($l | str starts-with "@@") { "hunk" } else if ($l | str starts-with "+") { "added" } else if ($l | str starts-with "-") { "removed" } else { "" }
  }
  let ks = $lines | each {|l| do $kind $l }
  let body = $lines | zip $ks | each {|p| $"<span class=\"($p.1)\">($p.0 | esc-html)</span>" } | str join ""
  $"<figure class=\"diff\"><figcaption><span class=\"added\">+($ks | where $it == added | length)</span> <span class=\"removed\">&minus;($ks | where $it == removed | length)</span></figcaption><pre><code>($body)</code></pre></figure>"
}

# A card's or clip's Markdown, drawn. A clip's may hold HTML of its own
# (--trusted): only the person and the engine write clips (n3 #340).
def md-html [--trusted]: string -> string {
  let src = $in
  # a fence opens and closes at a line's start: inside, every line of a
  # diff starts with its mark, so a fence in the text it shows can't end it
  let diffs = $src | parse --regex '(?ms)^```diff\n(?<d>.*?)\n```$' | get d
  let src = $diffs | enumerate | reduce --fold $src {|d, acc| $acc | str replace $"```diff\n($d.item)\n```" $"N3DIFF($d.index)" }
  let html = $src | md-mermaid $trusted
  let html = $diffs | enumerate | reduce --fold $html {|d, acc| $acc | str replace $"<p>N3DIFF($d.index)</p>" (diff-html $d.item) }
  # a picture whose file is a video plays where it sits, with a link to
  # download it (n3 #1133): ![what it shows](/uploads/<id>/clip.mp4)
  $html | str replace -a -r '(?:<p>)?<img src="([^"]+\.(?:mp4|webm|mov))"[^>]*>(?:</p>)?' (video-html '$1')
}

# A video, as a card or clip shows one: the Mux player (Media Chrome, n3
# #1777) with play, the scrubber, the time and full screen, and a link to
# download it. templates/cards.html draws the same player for a video sent
# with a request. A redraw leaves the player alone (data-ignore-morph), as
# its state is the player's own (n3 #1875).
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
    # no drawer installed: the diagram shows as its source
    let run = if ($mermaid | path exists) { do { $d.item | ^$mermaid $"d-($d.item | hash md5 | str substring 0..<10)" } | complete } else { {exit_code: 1 stdout: ""} }
    # Mermaid draws at width 100% with its own width as a max-width; the
    # diagram takes that width as its own, so it can sit beside another
    # (n3 #2761), and common.css shrinks it to fit a narrower card.
    let svg = $run.stdout | str replace -r '^<svg([^>]*?) width="100%"([^>]*?) style="max-width: ([\d.]+)px;"' '<svg$1 width="$3"$2'
    let out = if $run.exit_code == 0 and ($svg | str starts-with "<") { $"<figure class=\"diagram\">($svg)</figure>" } else { $"<pre>($d.item | esc-html)</pre>" }
    $html | str replace $"<p>N3DIAGRAM($d.index)</p>" $out
  }
}

# Where a request was sent from, as the badge says it: the column and
# card picked then (?column=<task or s<stack>>#c-<card>), linked to that
# column; nothing for a request sent with none picked.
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

# Where a request was sent from, as its focus path (n3 #1392), linked to
# that place (n3 #3191): the path without a clip's @version. An older one
# put a thread's document first, /<document>/<thread>/<card>.
def focus-from [c: record]: nothing -> record {
  {page: $c.focus page_label: $c.focus page_href: ($c.focus | str replace -r '@\d+$' '' | str replace -r '^/\d+(/\d+/\d+)$' '$1')}
}

# The stacks a task is in, as "s<id>": the one it was sent from (its page),
# the ones it was joined to or made, and, for a fork, those of the thread it
# was forked from.
export def stacks-of [b: record, q: record, --depth: int = 0]: nothing -> list {
  # an old request's page: its document counts only when it was sent from
  # that document's own column; from a thread's column it was N, which joins
  # no document (n3 #1404)
  let col = $q.page? | default "" | parse -r '[?&]column=(?<c>s?\d+)' | get 0?.c
  let sn = $q.page? | default "" | parse -r '^/stacks/(?<n>\d+)/' | get 0?.n
  let page = if $sn != null and ($col == null or $col == $"s($sn)") { $sn } else { null }
  # a new thread joins the document it was forked from (Fork); one
  # started with N only notes what had focus (n3 #1392)
  let about = if ($q.about? | default false) and $q.focus_doc? != null { [$q.focus_doc] } else { [] }
  let own = [$page] | compact | append $about | append ($q.stacks? | default [])
  let src = if $depth > 3 or $q.from? == null { null } else { $b.cards | get -o ($q.from | into string) }
  let root = if $src == null { null } else if $src.re == "" { $src } else { $b.cards | get -o $src.re }
  let inherited = if $root == null { [] } else { stacks-of $b $root --depth ($depth + 1) | each { str replace -r '^s' '' } }
  let out = $q.out? | default []
  $own | append $inherited | uniq | where $it not-in $out | each {|s| $"s($s)" }
}

# A card as cards.html draws it.
def card-view [c: record, edit?: record]: nothing -> record {
  let ms = ms-of $c.at
  # a clip's edit carries what changed, drawn under its line (n3 #255)
  let body = if $c.kind == response { {html: ($c.text | md-html)} } else if ($c.diff? | default "") != "" { {html: $"<p>($c.text | esc-html)</p>(diff-html $c.diff)"} } else { {text_html: ($c.text | esc-html)} }
  $c | merge $body | merge {
    ms: $ms ago: (ago-text $ms) steps_done: ($c.steps | where done | length)
    uploads: ($c.images? | default [] | append ($c.answer_images? | default []) | each {|u| let name = $u | path basename; {url: $u name: $name size: "" kind: (if ($name | str downcase) =~ '\.(png|jpe?g|gif|webp)$' { "image" } else if ($name | str downcase) =~ '\.(mp4|webm|mov)$' { "video" } else { "file" })} })
    raw: ($c.text | esc-html | str replace -a "\n" "&#10;")
    picked: ($c.answer | split row "\n" | first) note: ($c.answer | split row "\n" | skip 1 | str join "\n" | str trim)
  }
  # n2's "sent from <page>" badge says what you had picked when you sent
  # it: the column, and the card or clip in it (n3 #122)
  | merge (if ($c.focus? | default "") != "" { focus-from $c } else { sent-from $c.page })
  # an ask waiting on you carries its box; an answered one resets its signals
  | if ($c.choices | is-not-empty) and $c.answer == "" { merge {area: (busy-area $"ans($c.id)") reply_box: (send-box $"ans($c.id)" $"/answer/($c.id)" "Add a note, or say something else")} } else if ($c.choices | is-not-empty) { merge {area: (reset-signals {$"ans($c.id)": "" $"ans($c.id)_images": "" $"ans($c.id)_busy": false $"pick($c.id)": -1})} } else { $in }
  # a fork's first card holds no words: named a fork, with nothing to annotate
  | if $c.text == "" and $c.from? != null { insert noun fork } else if $edit != null { insert edit $edit } else { $in }
}

# Your answer to an ask, as a card of its own right after it (n3 #1482): the
# choices with yours checked, and what you typed. It is drawn from the ask,
# so it takes no id of its own.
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

# A fork's context (n3 #3222), as it is now: the stack it was forked from,
# up to the card or clip it was forked from (a thread up to the card, or a
# document up to the clip), after that stack's own context when it is a
# fork too; and where it forked, linked to that place.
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

# The open tasks as n2's threads gives them to the columns page.
export def threads [--all, --only: list<string>]: record -> list {
  let b = $in
  $b | fold tasks | where {|t| $all or not $t.request.cleared } | where {|t| $only == null or ($t.request.id | into string) in $only } | each {|t|
    let id = $t.request.id
    let fork = forked $b $t.request
    let finished = $t.lane in [finished snoozed] and not ($t.asleep and $t.ask_lane == needs)
    let asking = $t.ask_lane == needs
    # a follow-up can be sent while a card is in flight, queued for the
    # engine (n3 #1404)
    let moving = $t.lane == "moving"
    let edit = if $finished or $asking { {url: $"/followup/($id)" sig: $"fu($id)"} } else { null }
    let latest = $t.responses | last | default $t.request
    # an answer is the thread's newest moment too, so the column comes to the
    # front when you answer, as with a follow-up (n3 #1482)
    let answered = $t.responses | where {|c| ($c.choices | is-not-empty) and $c.answer != "" } | get -o answered_at | compact | each {|a| ms-of $a }
    let ms = [(ms-of $latest.at)] | append $answered | math max
    let at = {|k, label| act $label --show $"$sleep($id)_open && !$sleep($id)_busy" --on $"$sleep($id)_busy = true; @post\('/tag?target=($id)&tag=stashed&' + window.n3Sleep.query\('($k)'\)\)" --prevent }
    {
      request: (card-view $t.request $edit | merge ($fork | reject before)) responses: ($t.responses | each {|c| let v = card-view $c $edit; if ($c.choices | is-not-empty) and $c.answer != "" { [$v (answer-view $c)] } else { [$v] } } | flatten)
      before: ($fork.before | each {|c| if $c.kind? == null { clip-card $c } else { card-view $c } })
      lane: $t.lane asleep: $t.asleep asleep_ask: ($t.asleep and $t.ask_lane == needs) class: "" class_line: "" stacks: (stacks-of $b $t.request) stack: (stacks-of $b $t.request | str join " ")
      stack_links: (stacks-of $b $t.request | each {|k| let n = $k | str substring 1..; {id: $n name: ($b.stacks | get -o $n | get -o name | default $k)} })
      since_ms: $ms
      area: (if $finished or $asking or $moving { [(busy-area $"fu($id)" $"sleep($id)" $"wake($id)") (reset-signals {$"wake($id)_busy": false $"sleep($id)_open": false})] | str join " " } else { reset-signals {$"fu($id)": "" $"fu($id)_images": "" $"fu($id)_busy": false} })
      followup_box: (if $finished or $moving { send-box $"fu($id)" $"/followup/($id)" "Follow up on this" } else { "" })
      acts: (if $finished or $asking { {
        foot_follow: (if $finished { act "follow up" } else { "" })
        # it names its action; the page's one list of actions runs it (n3 #1167)
        foot_clear: "<button type=\"button\" class=\"act\" data-action=\"clear\">clear</button>"
        foot_sleep: (if $t.asleep { act "wake" --show $"!$wake($id)_busy" --on $"$wake($id)_busy = true; @post\('/tag?target=($id)&tag=stashed&on=false'\)" --prevent } else { [(act "sleep" --on $"$sleep($id)_open = !$sleep($id)_open" --prevent) (do $at morning "until morning") (do $at monday "until Monday") (do $at hours "for 2 hours")] | str join "" })
      } } else if $moving { {foot_follow: (act "follow up")} } else { {} })
    }
  }
}

# A clip as n2 draws one in a stack (serve.nu: doc-card-html): a card
# labelled with its number, its text read from the store, edited in place.
def clip-card [c: record]: nothing -> record {
  # a made-up clip (/design) carries its text; a stored one is read from the store
  let text = if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string }
  {
    id: ($c.id | into string) kind: response noun: clip status: done at: "" label: $"#($c.id)" href: $"#c-($c.id)"
    # its versions, when it has more than one: [ and ] step through them (n3 #1108)
    ver: ($c.versions? | default [] | length | if $in > 1 { {of: $in url: $"/clips/($c.id)/versions/"} } else { null })
    edit: {url: $"/clips/($c.id)" sig: clip_text mode: save}
    # where it came from, kept with it, not in its text
    page: (if $c.source? == null { "" } else { $"/($c.source)" })
    page_href: (if $c.source? == null { "" } else { $"/($c.source)" })
    page_label: (if $c.source? == null { "" } else { $"#($c.source)" })
    # only a clip made as html (a PR's status) draws its HTML; any other
    # shows it as text, as examples in a clip must (n3 #15110)
    html: ($text | clip-html ($c.type? | default '')) raw: ($text | esc-html | str replace -a "\n" "&#10;")
  }
}

# The stacks as n2's niri-stacks gives them: each with its clips drawn.
export def stacks [doc_card: closure, --only: list<string>]: record -> list {
  let b = $in
  $b.stacks | values | where {|s| $only == null or ($s.id | into string) in $only } | each {|s|
    let cs = $s.clips | each {|i| $b.clips | get -o ($i | into string) } | compact
    {id: ($s.id | into string) name: $s.name n: ($cs | length) ms: (ms-of $s.at) clips: ($cs | each {|c| do $doc_card (clip-card $c) })}
  }
}

# One version of a clip (n: 1 is the first), drawn as GET
# /clips/<id>/versions/ answers each: its text, then what changed from the
# version before, and the thread that made it. A version carries its text
# (/design) or its hash in the store.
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
  # what changed sits under the text, folded when it is long
  let many = $d | lines | where {|l| $l =~ '^[+-]' } | length
  let changes = if $d == "" { "" } else { $"<details class=\"ver-changes\"(if $many <= 8 { ' open' } else { '' })><summary>What changed from version ($n - 1)</summary>(diff-html $d)</details>" }
  {n: $n of: ($vs | length) html: ($now | clip-html ($c.type? | default '')) changes: $changes note: $note}
}

# A clip's text, drawn, as POST /clips/<id> answers it.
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

# Settings (n3 #1799): one card per section, each setting named on the left
# with its control on the right; the cards wrap two to a row when there's
# room. sections: [{name, rows: [{name, html}]}], each row's html its
# control, drawn as given.
export def settings [sections: list]: nothing -> string {
  let cards = $sections | each {|s|
    let rows = $s.rows | each {|r| $'<dt>($r.name | esc-html)</dt><dd>($r.html)</dd>' } | str join
    $'<section class="card"><div class="card-head"><span>($s.name | esc-html)</span></div><dl>($rows)</dl></section>'
  } | str join
  $'<div class="settings">($cards)</div>'
}

# A stream's bursts, each a list of events, as one stream of events, each
# burst followed 50 ms later by a comment the page ignores. WebKit leaves the
# end of a burst unread until more comes down the stream, so the last
# columns of a slide waited for the next heartbeat, up to 3 s (n3 #4017).
export def settled []: any -> any {
  each {|burst| if ($burst | is-empty) { [] } else { $burst | append {settle: true} } }
  | flatten
  | each {|e| if ($e.settle? | default false) { sleep 50ms; {comment: ""} } else { $e } }
}

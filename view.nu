# What the board's templates need, built from the folded board.
use http-nu/html [ICONIFY SCRIPT-ICONIFY]
use fold.nu
use markdown.nu [diff-html diff-file]
export use markdown.nu [esc-html]
use types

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
def ms-of [at: string]: nothing -> int { try { $at | into datetime | into int | $in // 1000000 } catch { 0 } }
export def ago-text [ms: int]: nothing -> string {
  let s = [0 ((((date now | into int) // 1000000) - $ms) // 1000)] | math max
  if $s < 60 { $"($s)s ago" } else if $s < 3600 { $"($s // 60)m ago" } else if $s < 86400 { $"($s // 3600)h ago" } else { $"($s // 86400)d (($s // 3600) mod 24)h ago" }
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
  let what = if $is_stack { $"stack #($col)" } else { $"#($col)" }
  {
    page: $page
    page_href: $"/($col | str replace 's' '')(if $card == null { '' } else { $'/($card)' })"
    page_label: (if $card == null or $card == ($col | str replace "s" "") { $what } else { $"($what), (if $is_stack { 'document' } else { 'card' }) #($card)" })
  }
}

# An older focus path put a thread's stack first:
# /<stack>/<thread>/<card> (n3 #1392).
def focus-from [c: record]: nothing -> record {
  {page: $c.focus page_label: $c.focus page_href: ($c.focus | str replace -r '@\d+$' '' | str replace -r '^/\d+(/\d+/\d+)$' '$1')}
}

def card-view [c: record, edit?: record]: nothing -> record {
  let ms = ms-of $c.at
  let body = if $c.kind == response { {html: ($c | types draw)} } else if ($c.diff? | default "") != "" { {html: $"<p>($c.text | esc-html)</p>(diff-html --plain=($c.text | str contains ", the diff of ") $c.diff)"} } else { {text_html: ($c.text | esc-html)} }
  $c | merge $body | merge {
    ms: $ms ago: (ago-text $ms) steps_done: ($c.steps | where done | length)
    uploads: ($c.images? | default [] | append ($c.answer_images? | default []) | each {|u| let name = $u | path basename; {url: $u name: $name size: "" kind: (if ($name | str downcase) =~ '\.(png|jpe?g|gif|webp)$' { "image" } else if ($name | str downcase) =~ '\.(mp4|webm|mov)$' { "video" } else { "file" })} })
    raw: ($c.text | esc-html | str replace -a "\n" "&#10;")
    picked: ($c.answer | split row "\n" | first) note: ($c.answer | split row "\n" | skip 1 | str join "\n" | str trim)
  }
  | merge (if ($c.focus? | default "") != "" { focus-from $c } else { sent-from $c.page })
  | if $c.text == "" and $c.from? != null { insert noun fork } else if $edit != null { insert annotate $edit } else { $in }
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
# document it was forked from, after that stack's own context when it is a fork
# too.
export def forked [b: record, q: record, --depth: int = 0]: nothing -> record {
  let from = $q.from? | default "" | into string
  # An annotation of a document is a thread of its own. It holds the marks, and
  # links to the document in place of drawing its stack.
  if ($q.diff? | default "") != "" { return {before: [] from_href: $"/($q.focus_doc? | default '' | if $in == '' { '' } else { $'($in)/' })($from)"} }
  let stack = if ($b.clips | get -o $from) == null { null } else { $b.stacks | get -o ($q.focus_doc? | default "" | into string) }
  if $stack != null {
    let cs = $stack.clips | take until {|i| ($i | into string) == $from } | append ($from | into int) | each {|i| $b.clips | get -o ($i | into string) } | compact
    return {before: $cs from_href: $"/($stack.id)/($from)" from_label: $"($stack.name), document #($from)" page: ""}
  }
  let src = $b.cards | get -o $from
  if $src == null or $depth > 3 { return {before: []} }
  let root = if $src.re == "" { $src } else { $b.cards | get -o $src.re }
  # The thread's list up to the card, as a stack's up to its document.
  let cs = [$root] | append (fold listed $b $root | take until {|c| $c.id == $src.id } | append (if $src.id == $root.id { [] } else { [$src] }))
  {before: ((forked $b $root --depth ($depth + 1)).before | append $cs) from_href: $"/($root.id)/($from)" from_label: $"#($root.id), card #($from)"}
}

export def threads [--all, --only: list<string>]: record -> list {
  let b = $in
  $b | fold tasks --only $only | where {|t| $all or not $t.request.cleared } | each {|t|
    let id = $t.request.id
    let fork = forked $b $t.request
    let finished = $t.lane in [finished snoozed] and not ($t.asleep and $t.ask_lane == needs)
    let asking = $t.ask_lane == needs
    let edit = if $finished or $asking { {url: $"/followup/($id)" sig: $"fu($id)"} } else { null }
    let latest = $t.responses | last | default $t.request
    # An answer is the thread's newest moment too, so the column comes to the
    # front when you answer, as with a follow-up (n3 #1482).
    let answered = $t.responses | where {|c| ($c.choices? | default [] | is-not-empty) and ($c.answer? | default "") != "" } | get -o answered_at | compact | each {|a| ms-of $a }
    let ms = [(ms-of $latest.at)] | append $answered | math max
    let views = {|cs| views $cs $edit }
    let request = card-view $t.request $edit | merge ($fork | reject before)
    let before = $fork.before | each {|c| if $c.kind? == null { clip-card $c $edit } else { card-view $c } }
    {
      request: $request responses: (do $views $t.responses)
      before: $before
      fold: (fold-view $b $t $request $before $edit)
      shown: (if $t.fold == null { [] } else { do $views $t.shown })
      lane: $t.lane asleep: $t.asleep asleep_ask: ($t.asleep and $t.ask_lane == needs) class: "" class_line: "" stacks: (fold stacks-of $b $t.request) stack: (fold stacks-of $b $t.request | str join " ")
      stack_links: (fold stacks-of $b $t.request | each {|k| let n = $k | str substring 1..; {id: $n name: ($b.stacks | get -o $n | get -o name | default $k)} })
      since_ms: $ms
    }
  }
}

# A thread's items as its column draws them: each card, an answered ask
# with your answer after it, and a document added to the thread as a document, as a
# stack draws it (n3 #7081).
def views [cs: list, edit: any]: nothing -> list {
  $cs | each {|c|
    if $c.kind? == null { return [(clip-card $c $edit)] }
    let v = card-view $c $edit
    if ($c.choices | is-not-empty) and $c.answer != "" { [$v (answer-view $c)] } else { [$v] }
  } | flatten
}

# A folded thread's fold (n3 #6731), as its column draws it above the
# latest turn: its stack's documents, each edited in place, and the cards it
# folded, every one as it was sent, which its head shows in their place. A
# thread not folded has none.
def fold-view [b: record, t: record, request: record, before: list, edit: any]: nothing -> any {
  if $t.fold == null { return null }
  let s = $b.stacks | get -o ($t.fold.stack | into string)
  let upto = $t.fold.upto
  let clips = if $s == null { [] } else { $s.clips | each {|i| $b | fold item $i } | compact | where {|c| $c.kind? == null } | each {|c| clip-card $c $edit | merge {noun: fold page: "" page_href: "" page_label: "" no_fork: true} } }
  let cs = $t.responses | first (($t.responses | length) - ($t.shown | length))
  let history = views $cs $edit
  let turns = fold turns $t.request $t.responses | where at <= $upto | length
  {task: ($t.request.id | into string) stack: $t.fold.stack name: ($s.name? | default "") turns: $turns cards: (($cs | length) + 1) clips: $clips history: ($before | append $request | append $history)}
}

# annotate is where the document's marked-up copy goes: its thread, or a new one
# about it in its stack.
def clip-card [c: record, annotate?: any]: nothing -> record {
  # A made-up document on /design carries its text; a stored one is read from the
  # store.
  let text = if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string }
  # A file's diff has a line of its own over it, to mark it viewed and to
  # collapse it. A thread's card (card-clip) has no hash to mark.
  let file = if "hash" in ($c | columns) { $text | diff-file } else { null }
  {
    id: ($c.id | into string) kind: response noun: document status: done at: "" label: $"#($c.id)" href: $"#c-($c.id)"
    ver: ($c.versions? | default [] | length | if $in > 1 { {of: $in url: $"/clips/($c.id)/versions/"} } else { null })
    edit: {url: $"/clips/($c.id)" sig: clip_text}
    annotate: $annotate
    page: (if $c.source? == null { "" } else { $"/($c.source)" })
    page_href: (if $c.source? == null { "" } else { $"/($c.source)" })
    page_label: (if $c.source? == null { "" } else { $"#($c.source)" })
    # A render of its type draws it (types/). By default only a document made
    # as html, such as a PR's status, draws its HTML. Any other shows HTML
    # as text, as examples in a document must (n3 #15110).
    file: (if $file == null { null } else { $file | merge ($c | fold mark) })
    html: ($c | upsert text $text | types draw) raw: ($text | esc-html | str replace -a "\n" "&#10;")
  }
}

# A thread's card in a stack is drawn as a document with its thread as its
# source. A card is history, so it has no edit (n3 #5123),
# and it is annotated in its own thread.
def card-clip [c: record]: nothing -> record {
  let t = if $c.re == "" { $c.id } else { $c.re }
  clip-card {id: $c.id text: $c.text type: ($c.type? | default '') source: $t} | reject edit | merge {noun: (if ($c.choices? | default [] | is-not-empty) { "ask" } else { $c.kind })}
}

export def stacks [doc_card: closure, --only: list<string>]: record -> list {
  let b = $in
  $b.stacks | values | where {|s| $only == null or ($s.id | into string) in $only } | each {|s|
    let cs = $s.clips | each {|i| $b | fold item $i } | compact
    let annotate = {url: $"/followup/s($s.id)" sig: $"fus($s.id)"}
    {id: ($s.id | into string) name: $s.name n: ($cs | length) ms: (ms-of $s.at) clips: ($cs | each {|c| do $doc_card (if $c.kind? == null { clip-card $c $annotate } else { card-clip $c }) })}
  }
}

# One version of a document, n counting from 1: its text, what changed from the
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
  let changes = if $d == "" { "" } else { $"<details class=\"ver-changes\"(if $many <= 8 { ' open' } else { '' })><summary>What changed from version ($n - 1)</summary>(diff-html --plain=(($now | diff-file) != null) $d)</details>" }
  {n: $n of: ($vs | length) html: ($c | upsert text $now | types draw) changes: $changes note: $note}
}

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

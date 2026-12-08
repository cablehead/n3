# Two documents compared (n3 #2716): their clips paired, by heading and
# then by order, and in each changed pair the words taken out and put in,
# marked where they stand. A clip in only one of the two shows whole,
# marked taken out or put in. git diff finds every difference: between
# the clips, the blocks of a pair, and the words of a pair of blocks.
use view.nu [clip-html esc-html]

# How b differs from a, an item at a time: {op: same|del|ins, a?, b?},
# with each item's index on its side. An item is a line to git diff, so
# a newline in one is kept apart as \u{1}.
def seq-diff [a: list<string>, b: list<string>]: nothing -> list<record> {
  let fa = mktemp -t n3diff.XXXXXX
  let fb = mktemp -t n3diff.XXXXXX
  $a | each { str replace -a "\n" "\u{1}" | $in + "\n" } | str join | save -f $fa
  $b | each { str replace -a "\n" "\u{1}" | $in + "\n" } | str join | save -f $fb
  let out = do { ^git diff --no-index --no-color --no-ext-diff -U1000000 $fa $fb } | complete | get stdout
  rm -f $fa $fb
  if ($out | str trim) == "" { return ($a | enumerate | each {|e| {op: same a: $e.index b: $e.index} }) }
  $out | lines | skip until {|l| $l | str starts-with "@@" } | skip 1 | where {|l| not ($l | str starts-with "\\") }
  | reduce --fold {ia: 0 ib: 0 ops: []} {|l, s|
    match ($l | str substring 0..<1) {
      "-" => { $s | update ops { append {op: del a: $s.ia} } | update ia { $in + 1 } }
      "+" => { $s | update ops { append {op: ins b: $s.ib} } | update ib { $in + 1 } }
      _ => { $s | update ops { append {op: same a: $s.ia b: $s.ib} } | update ia { $in + 1 } | update ib { $in + 1 } }
    }
  } | get ops
}

# The ops as pairs: {a, b, same} for an item on both sides, the items of a
# changed run paired in order, and {a} or {b} for one left over.
def pairs [ops: list]: nothing -> list<record> {
  let flush = {|s|
    let n = [($s.dels | length) ($s.inss | length)] | math min
    $s.out | append (if $n == 0 { [] } else { 0..<$n | each {|i| {a: ($s.dels | get $i) b: ($s.inss | get $i) same: false} } })
    | append ($s.dels | skip $n | each {|x| {a: $x} }) | append ($s.inss | skip $n | each {|x| {b: $x} })
  }
  let s = $ops | reduce --fold {out: [] dels: [] inss: []} {|o, s|
    match $o.op {
      "del" => ($s | update dels { append $o.a })
      "ins" => ($s | update inss { append $o.b })
      _ => ({out: ((do $flush $s) | append {a: $o.a b: $o.b same: true}) dels: [] inss: []})
    }
  }
  do $flush $s
}

# A clip's Markdown as blocks: {kind, prefix, text, raw}. A fence or a
# table is one block, kept whole; a heading, a list item, a quote and a
# paragraph have their words compared.
def blocks []: string -> list<record> {
  let push = {|s| if $s.cur == null { $s.out } else { $s.out | append $s.cur } }
  let s = $in | lines | reduce --fold {out: [] cur: null fence: false} {|l, s|
    if $s.fence {
      let cur = $s.cur | update raw { $in + "\n" + $l }
      if ($l | str starts-with "```") { {out: ($s.out | append $cur) cur: null fence: false} } else { $s | update cur $cur }
    } else if ($l | str starts-with "```") {
      {out: (do $push $s) cur: {kind: fence raw: $l} fence: true}
    } else if ($l | str trim) == "" {
      {out: (do $push $s) cur: null fence: false}
    } else if ($l | str starts-with "|") {
      if $s.cur?.kind? == table { $s | update cur.raw { $in + "\n" + $l } } else { {out: (do $push $s) cur: {kind: table raw: $l} fence: false} }
    } else if ($l =~ '^#{1,6} ') {
      {out: ((do $push $s) | append {kind: heading raw: $l}) cur: null fence: false}
    } else if ($l =~ '^\s*([-*+]|\d+\.) ') {
      {out: (do $push $s) cur: {kind: item raw: $l} fence: false}
    } else if ($l | str starts-with ">") {
      if $s.cur?.kind? == quote { $s | update cur.raw { $in + "\n" + $l } } else { {out: (do $push $s) cur: {kind: quote raw: $l} fence: false} }
    } else if $s.cur?.kind? in [para item quote] {
      $s | update cur.raw { $in + "\n" + $l }
    } else {
      {out: (do $push $s) cur: {kind: para raw: $l} fence: false}
    }
  }
  do $push $s | each {|b|
    let prefix = match $b.kind {
      heading => ($b.raw | parse -r '^(?<p>#{1,6} )' | get 0.p)
      item => ($b.raw | parse -r '^(?<p>\s*(?:[-*+]|\d+\.) )' | get 0.p)
      quote => "> "
      _ => ""
    }
    let body = if $b.kind == quote { $b.raw | lines | each { str replace -r '^>\s?' '' } | str join " " } else { $b.raw | str substring ($prefix | str length)..<($b.raw | str length) | lines | each { str trim } | str join " " }
    $b | insert prefix $prefix | insert text $body
  }
}

# Marks, kept as characters Markdown leaves alone, then made tags once
# the Markdown is drawn: a run taken out, and a run put in.
const DEL = ["\u{E000}" "\u{E001}"]
const INS = ["\u{E002}" "\u{E003}"]

def words []: string -> list<string> { parse -r '(?<t>\[[^\]]*\]\([^)]*\)|`[^`]*`|\S+)' | get t }

# Two blocks' words, as one text with the runs taken out and put in marked.
def word-diff [a: string, b: string]: nothing -> string {
  let wa = $a | words
  let wb = $b | words
  seq-diff $wa $wb | chunk-by {|o| $o.op } | each {|run|
    let op = $run.0.op
    let text = $run | each {|o| if $op == ins { $wb | get $o.b } else { $wa | get $o.a } } | str join " "
    match $op { del => $"($DEL.0)($text)($DEL.1)", ins => $"($INS.0)($text)($INS.1)", _ => $text }
  } | str join " "
}

# A clip's text, its words marked against the clip it's paired with, as
# Markdown with the marks, and the blocks kept whole that it puts in place
# of N3DIFFBLOCK<n>.
def clip-diff [a: string, b: string]: nothing -> record {
  let ba = $a | blocks
  let bb = $b | blocks
  let whole = {|blk, side| {md: $"N3DIFFBLOCK" side: $side raw: $blk.raw kind: $blk.kind} }
  let parts = pairs (seq-diff ($ba | get raw) ($bb | get raw)) | each {|p|
    let x = if $p.a? == null { null } else { $ba | get $p.a }
    let y = if $p.b? == null { null } else { $bb | get $p.b }
    let words = [heading item quote para]
    if $p.same? == true {
      [{md: $y.raw kind: $y.kind}]
    } else if $x != null and $y != null and $x.kind == $y.kind and $x.kind in $words {
      [{md: ($y.prefix + (word-diff $x.text $y.text)) kind: $y.kind}]
    } else {
      let gone = if $x == null { [] } else if $x.kind in $words { [{md: ($x.prefix + $DEL.0 + $x.text + $DEL.1) kind: $x.kind}] } else { [(do $whole $x del)] }
      let come = if $y == null { [] } else if $y.kind in $words { [{md: ($y.prefix + $INS.0 + $y.text + $INS.1) kind: $y.kind}] } else { [(do $whole $y ins)] }
      $gone | append $come
    }
  } | flatten
  let kept = $parts | where md == "N3DIFFBLOCK"
  let md = $parts | enumerate | reduce --fold {md: "" n: 0 last: ""} {|e, s|
    let md = if $e.item.md == "N3DIFFBLOCK" { $"N3DIFFBLOCK($s.n)" } else { $e.item.md }
    let sep = if $s.md == "" { "" } else if $s.last == item and $e.item.kind == item { "\n" } else { "\n\n" }
    {md: ($s.md + $sep + $md) n: ($s.n + (if $e.item.md == "N3DIFFBLOCK" { 1 } else { 0 })) last: $e.item.kind}
  } | get md
  {md: $md kept: $kept}
}

# The marks made tags, and each block kept whole drawn in its place.
def marked-html [d: record]: nothing -> string {
  let html = $d.md | clip-html | str replace -a $DEL.0 "<del>" | str replace -a $DEL.1 "</del>" | str replace -a $INS.0 "<ins>" | str replace -a $INS.1 "</ins>"
  $d.kept | enumerate | reduce --fold $html {|e, h|
    $h | str replace $"<p>N3DIFFBLOCK($e.index)</p>" $"<div class=\"diff-block\" data-change=\"($e.item.side)\">($e.item.raw | clip-html)</div>"
  }
}

# Each clip of the two documents, paired: {change: same|changed|added|removed,
# a?, b? (the clips' ids), text (the newer clip's), html}. A clip's key for pairing is its first line,
# its heading where it has one.
# Two clips paired by order alone count as one changed clip only when they
# share at least half the words of the longer; otherwise one was taken out
# and another put in.
export def stack-diff [a: list<record>, b: list<record>]: nothing -> list<record> {
  let key = {|c| $c.text | str trim | lines | get 0? | default "" }
  let alike = {|x, y|
    let wx = $x.text | words | uniq
    let wy = $y.text | words | uniq
    ($wx | where $it in $wy | length) * 2 >= ([($wx | length) ($wy | length)] | math max)
  }
  pairs (seq-diff ($a | each {|c| do $key $c }) ($b | each {|c| do $key $c })) | each {|p|
    if $p.same? == false and not (do $alike ($a | get $p.a) ($b | get $p.b)) { [{a: $p.a} {b: $p.b}] } else { [$p] }
  } | flatten | each {|p|
    let x = if $p.a? == null { null } else { $a | get $p.a }
    let y = if $p.b? == null { null } else { $b | get $p.b }
    if $x == null {
      {change: added b: $y.id text: $y.text html: ($y.text | clip-html)}
    } else if $y == null {
      {change: removed a: $x.id text: $x.text html: ($x.text | clip-html)}
    } else if ($x.text | str trim) == ($y.text | str trim) {
      {change: same a: $x.id b: $y.id text: $y.text html: ($y.text | clip-html)}
    } else {
      {change: changed a: $x.id b: $y.id text: $y.text html: (marked-html (clip-diff $x.text $y.text))}
    }
  }
}

# A document as a comparison reads it, {id, name, clips: [{id, text}]};
# null when there is none. A made-up clip (/design) carries its text.
export def side [b: record, i: any]: nothing -> any {
  let st = $b.stacks | get -o ($i | into string)
  if $st == null { return null }
  let clips = $st.clips | each {|i| $b.clips | get -o ($i | into string) } | compact
  {id: $st.id name: $st.name clips: ($clips | each {|c| {id: $c.id text: (if $c.text? != null { $c.text } else { .cas $c.hash | default "" | into string })} })}
}

# Two documents compared (n3 #2716), as clip cards each drawn by doc: each
# pair of clips with the words taken out struck through and the words put
# in marked, and a clip in only one of them whole, said to be taken out or
# put in. A made-up clip (/design) has an id past any real one.
export def cards [a: record, b: record, doc: closure]: nothing -> list<string> {
  let word = {changed: "changed clip" same: "clip" added: "clip put in" removed: "clip taken out"}
  stack-diff $a.clips $b.clips | each {|p|
    let id = $p.b? | default $p.a?
    let from = if $p.b? == null { $a.id } else { $b.id }
    let raw = $p.text | esc-html | str replace -a "\n" "&#10;"
    let c = {id: ($id | into string) kind: response noun: ($word | get $p.change) status: done at: "" label: $"#($id)" href: $"/stacks/($from)/#c-($id)" html: $p.html raw: $raw}
    $'<div class="clip-diff" data-change="($p.change)">(do $doc $c)</div>'
  }
}

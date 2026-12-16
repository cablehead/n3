# Every action on a stack, one list for every device (n3 #5757). The board's
# Actions menu and the iPhone's Actions sheet draw their rows from `list`,
# and a row that needs something picked draws its choices from `picks`. Each
# device posts what was picked to /acts/<name>, and `do-it` does it, the same
# whichever device sent it. A target is a thread's id, or s<id> for a
# document; an item is a card or a clip picked in it.
#
# A row is {name, label, of, pick}: of is item when it acts on the item
# picked, else stack; pick is "" to run at once, list to pick a row of
# `picks`, words to type (say names what typed words do, value fills the
# box), box for the device's own writing box, and edit for the card's own
# editor. home says the target leaves the list once it's done. Each label is
# written after `label:`, as a string, a $"…" template or an if of them, and
# each say after `say:`, which is how tests/inventory.py reads the rows.
use fold.nu
use columns.nu

# A name cut to fit a row, its cut marked.
def cut []: string -> string { if ($in | str length) > 40 { ($in | str substring 0..<39 | str trim) + "…" } else { $in } }

def now [] { date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }

# What a target and its item are, or null when the target is no stack, or
# the item isn't in it.
export def place [b: record, target: string, item: any = null]: nothing -> any {
  let target = $target | into string
  let i = if ($item | default "" | into string) == "" { null } else { $item | into string }
  if ($target | str starts-with "s") {
    let s = $b.stacks | get -o ($target | str substring 1..)
    if $s == null { return null }
    let clips = $s.clips | each { into int }
    if $i != null and ($i | into int) not-in $clips { return null }
    return {kind: document key: $target id: ($s.id | into string) name: $s.name tags: (columns own-tags $b $target) stack: $s clips: $clips stacks: [] lane: "" marks: true asleep: ("stashed" in (columns own-tags $b $target))
      item: (if $i == null { null } else { {id: $i kind: clip} })}
  }
  let t = $b | fold tasks | where {|t| ($t.request.id | into string) == $target } | get 0?
  if $t == null { return null }
  let own = [$t.request] | append $t.responses | get id | each { into string }
  # A folded thread's fold clip is an item of the thread too (n3 #6731).
  let fs = $t.fold?.stack?
  let folded = if $fs == null { [] } else { $b.stacks | get -o ($fs | into string) | get -o clips | default [] | each { into string } }
  if $i != null and $i not-in $own and $i not-in $folded { return null }
  # A card is annotated while the engine isn't working on its thread, as
  # view.nu draws its annotate; a fork's empty first card never is.
  let c = if $i == null { null } else { $b.cards | get -o $i }
  let marks = ($t.lane in [finished snoozed] or $t.ask_lane? == needs) and not ($c != null and $c.text == "" and $c.from? != null)
  {kind: thread key: $target id: $target name: (columns thread-entry $b $t | get name) tags: (columns own-tags $b $target) lane: $t.lane asleep: $t.asleep marks: $marks
   stacks: (fold stacks-of $b $t.request | each { str substring 1.. }) clips: []
   item: (if $i == null { null } else { {id: $i kind: (if $i in $folded { "fold" } else if $i == $target { "first" } else { "card" })} })}
}

# The rows for a target, and for the item picked in it: the item's first,
# then the stack's.
export def list [b: record, target: string, item: any = null]: nothing -> list {
  let p = place $b $target $item
  if $p == null { return [] }
  let doc = $p.kind == document
  let k = $p.item
  let items = if $k == null { [] } else {
    # A thread's fold is edited, and goes nowhere but its thread: it is
    # added to a document or bookmarked as itself (n3 #6731).
    let fold = $k.kind == fold
    [
      (if $doc or $fold or $p.marks { {name: edit label: (if $doc or $fold { "Edit" } else { "Annotate" }) of: item pick: edit} })
      (if not $fold { {name: fork label: "Fork" of: item pick: ""} })
      # A thread's first card moves and joins a document with its thread,
      # by the stack's rows.
      (if $k.kind not-in [first fold] { {name: move label: "Move to…" of: item pick: list} })
      (if $k.kind != first { {name: add label: "Add to…" of: item pick: list} })
      {name: bookmark label: "Bookmark" of: item pick: ""}
      # A thread's cards are what was said, in the order it was said, so a
      # card isn't dropped from one; Move to takes it to another thread.
      (if $doc { {name: drop label: "Drop clip" of: item pick: ""} })
    ] | compact
  }
  let cleared = "cleared" in $p.tags
  let stashed = "stashed" in $p.tags
  let stack = [
    # An open ask takes your words as a note on a choice instead.
    (if $p.lane != needs { {name: followup label: "Follow up" of: stack pick: box} })
    {name: move label: "Move to…" of: stack pick: list}
    {name: add label: "Add to…" of: stack pick: list}
    # A thread leaves a document it is in; a document is in none, and its
    # clips leave it by Drop clip.
    ...($p.stacks | each {|s| {name: takeout label: $"Take out of ($b.stacks | get -o $s | get -o name | default $'document ($s)')" of: stack pick: "" to: $s} })
    ({name: rename label: "Rename…" of: stack pick: words value: $p.name say: "Rename to “%”"})
    ({name: tag label: "Tag…" of: stack pick: list say: "Tag “%”"})
    (if $stashed { {name: unstash label: (if $p.asleep and not $doc { "Wake" } else { $"Unstash ($p.kind)" }) of: stack pick: ""} } else { {name: stash label: $"Stash ($p.kind)" of: stack pick: "" home: true} })
    # Sleep is a stash with an end (n3 #531), for a thread that isn't being
    # worked on: it wakes at a time, or when another thread finishes.
    (if not ($doc or $stashed or $cleared or $p.lane == moving) { {name: sleep label: "Sleep…" of: stack pick: list home: true} })
    (if $cleared { {name: back label: $"Bring the ($p.kind) back" of: stack pick: ""} } else { {name: clear label: $"Clear ($p.kind)" of: stack pick: "" home: true} })
    {name: recent label: "Recent…" of: stack pick: list}
  ] | compact
  $items | append $stack
}

# The rows to pick from, for a row whose pick is list. Each holds what it
# sends: to, on, until, after, note. recent is the board's own list of
# changes, which serve.nu reads.
export def picks [b: record, name: string, target: string, item: any = null, --recent: closure]: nothing -> list {
  let p = place $b $target $item
  if $p == null { return [] }
  let doc = $p.kind == document
  let k = $p.item
  match $name {
    "move" => {
      if $doc {
        $b.stacks | values | where {|s| ($s.id | into string) != $p.id and $s.of? == null and (fold fold-of $b $s.id) == null } | sort-by at --reverse | each {|s| {label: $"Move to ($s.name)" to: $"s($s.id)"} }
      } else {
        columns by-change $b | where kind == thread and key != $p.key | each {|s| {label: $"Move to #($s.id): ($s.name | cut)" to: $s.id} }
      }
    }
    "add" => {
      let inn = if $k != null { $b.stacks | values | where {|s| ($k.id | into int) in ($s.clips | each { into int }) } | get id | each { into string } } else if $doc { [$p.id] } else { $p.stacks }
      $b.stacks | values | where {|s| ($s.id | into string) not-in $inn and $s.of? == null and (fold fold-of $b $s.id) == null } | sort-by at --reverse | each {|s| {label: $"Add to ($s.name)" to: $"s($s.id)"} }
    }
    "tag" => {
      let own = $p.tags | where $it not-in [stashed cleared]
      let known = $b.tags? | default {} | values | flatten | uniq | where $it not-in [stashed cleared] | where $it not-in $own | sort
      ($own | each {|g| {label: $"Remove ($g)" to: $g on: false} }) | append ($known | each {|g| {label: $"Tag ($g)" to: $g on: true} })
    }
    "sleep" => {
      let now = [{label: $"Stash ($p.kind)"}]
      # A thread the engine is working on, or cleared, has no times: it
      # wakes when the engine answers.
      if $doc or $p.lane == moving { return $now }
      let times = [{sleep: morning label: "Sleep until morning"} {sleep: monday label: "Sleep until Monday"} {sleep: hours label: "Sleep for 2 hours"}]
      let after = $b | fold tasks | where {|t| $t.lane in [moving needs] and ($t.request.id | into string) != $p.id and not $t.request.cleared } | each {|t| let e = columns thread-entry $b $t; {label: $"Until #($e.id) finishes: ($e.name | cut)" after: $e.id} }
      $now | append $times | append $after
    }
    "recent" => { if $recent == null { [] } else { do $recent | each {|r| {label: $r.what note: (if $r.undone { $"($r.ago), undone" } else { $r.ago }) to: $r.frame off: $r.undone} } } }
    _ => []
  }
}

# The id the fold gave the card or stack frame f made.
def made [f: record]: nothing -> any {
  let b = fold board
  [($b.cards | values) ($b.stacks | values)] | flatten | where {|x| ($x.frame? | default "") == $f.id } | get 0?.id
}

# Does the action named, with what was sent in a: {target, item, to, words,
# on, until, after, note, images}. Answers {go} when the page should go
# somewhere after, or {error} when the action doesn't apply.
export def do-it [b: record, name: string, a: record, ua: string]: nothing -> record {
  let p = place $b ($a.target? | default "" | into string) ($a.item? | default null)
  if $p == null { return {error: "No such thread, document, card or clip"} }
  let doc = $p.kind == document
  let k = $p.item
  # Sleep's rows stash, with an end or none.
  let name = if $name == sleep { "stash" } else { $name }
  let have = list $b $p.key ($k | get -o id) | get name
  if $name not-in $have { return {error: $"($name) doesn't apply here"} }
  let at = now
  let to = $a.to? | default "" | into string
  let words = $a.words? | default "" | into string | str trim
  let tag = {|target, g, on| .append n3.tag --meta {target: $target tag: $g on: $on ua: $ua at: $at} | ignore }
  match $name {
    "followup" => {
      if $words == "" { return {error: "A follow-up needs words"} }
      let images = $a.images? | default []
      if $doc {
        .append n3.request --meta {text: $words focus: $"/($p.id)(if $k == null { '' } else { '/' + $k.id })" about: true images: $images ua: $ua wake: true at: $at} | ignore
      } else {
        .append n3.request --meta {text: $words re: ($p.id | into int) images: $images ua: $ua wake: true at: $at} | ignore
      }
      {}
    }
    "move" => {
      if $doc {
        let s = $b.stacks | get -o ($to | str replace -r '^s' '')
        if $s == null or $to == $p.key { return {error: "Move to a document"} }
        let these = if $k == null { $p.clips } else { [($k.id | into int)] }
        .append n3.stack.update --meta {id: $s.id clips: ($s.clips | each { into int } | append ($these | where {|i| $i not-in ($s.clips | each { into int }) })) wake: true at: $at} | ignore
        # Each clip moved is dropped from its own document (n3 #3770), and a
        # document a move leaves empty is cleared.
        for i in $these { .append n3.stack.drop --meta {id: ($p.id | into int) clip: $i ua: $ua at: $at} | ignore }
        if ($p.clips | where $it not-in $these | is-empty) { do $tag $p.key cleared true; return {go: $"s($s.id)"} }
        {}
      } else {
        if ($b.cards | get -o $to) == null or $to == $p.id { return {error: "Move to a thread"} }
        let card = if $k == null or $k.kind == first { $p.id } else { $k.id }
        .append n3.move --meta {card: ($card | into int) to: ($to | into int)} | ignore
        if $card == $p.id { {go: $to} } else { {} }
      }
    }
    "add" => {
      let s = $b.stacks | get -o ($to | str replace -r '^s' '')
      if $s == null { return {error: "Add to a document"} }
      let had = $s.clips | each { into int }
      if $k != null and $k.kind != first {
        .append n3.stack.update --meta {id: $s.id clips: ($had | append ($k.id | into int) | uniq) wake: true at: $at} | ignore
      } else if $doc {
        .append n3.stack.update --meta {id: $s.id clips: ($had | append ($p.clips | where $it not-in $had)) wake: true at: $at} | ignore
      } else {
        .append n3.task --meta {task: ($p.id | into int) stack: ($s.id | into string) out: false} | ignore
      }
      {}
    }
    "fork" => {
      let f = .append n3.fork --meta ({from: ($k.id | into int) at: $at} | if $doc { insert focus $"/($p.id)/($k.id)" } else { $in })
      {go: (made $f | into string)}
    }
    "bookmark" => { .append n3.bookmark --meta {clip: ($k.id | into int) wake: true at: $at} | ignore; {} }
    "drop" => { .append n3.stack.drop --meta {id: ($p.id | into int) clip: ($k.id | into int) ua: $ua at: $at} | ignore; {} }
    "takeout" => {
      if $to not-in $p.stacks { return {error: "The thread isn't in that document"} }
      .append n3.task --meta {task: ($p.id | into int) stack: $to out: true} | ignore
      {}
    }
    "rename" => {
      if $words == "" { return {error: "A name needs words"} }
      if $doc { .append n3.stack.update --meta {id: ($p.id | into int) name: $words wake: true at: $at} | ignore } else { .append n3.title --meta {task: ($p.id | into int) name: $words at: $at} | ignore }
      {}
    }
    "tag" => {
      let g = if $words != "" { $words } else { $to } | str trim | str downcase
      if $g == "" or $g in [stashed cleared] { return {error: "Stash and Clear have rows of their own"} }
      do $tag $p.key $g ($a.on? | default true)
      {}
    }
    "stash" => {
      let end = [until after note] | where {|x| ($a | get -o $x) != null } | reduce --fold {} {|x, acc| $acc | insert $x ($a | get $x) }
      .append n3.tag --meta ({target: $p.key tag: stashed on: true ua: $ua at: $at} | merge $end) | ignore
      {}
    }
    "unstash" => { do $tag $p.key stashed false; {} }
    # Clear asks the engine to settle what it clears (n3 #5845): a thread
    # gets the follow-up "Clear if settled.", unless its last card is
    # already its settled card; a document gets it as a new thread in it,
    # cleared with it at once.
    "clear" => {
      if $doc {
        do $tag $p.key cleared true
        # Like a thread's, it wakes nothing, so the document stays cleared,
        # and its own clear is no change of yours for Recent to list.
        let f = .append n3.request --meta {text: "Clear if settled." focus: $"/($p.id)" about: true ua: $ua at: $at}
        let t = made $f
        if $t != null { .append n3.clear --meta {task: $t undo: false at: $at} | ignore }
      } else {
        .append n3.clear --meta {task: ($p.id | into int) undo: false ua: $ua at: $at} | ignore
        let last = $b.cards | values | where {|c| ($c.id | into string) == $p.id or $c.re == $p.id } | sort-by id | last
        if not ($last.kind == response and $last.status == settled) {
          .append n3.request --meta {text: "Clear if settled." re: ($p.id | into int) ua: $ua at: $at} | ignore
        }
      }
      {}
    }
    "back" => {
      if not $doc { .append n3.clear --meta {task: ($p.id | into int) undo: true ua: $ua at: $at} | ignore }
      do $tag $p.key cleared false
      {}
    }
    _ => {error: $"($name) is done on the page itself"}
  }
}

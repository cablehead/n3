# Every action on a stack, one list for every device (n3 #5757). The board's
# Actions menu and the iPhone's Actions sheet draw their rows from `list`,
# and a row that needs something picked draws its choices from `picks`. Each
# device posts what was picked to /acts/<name>, and `do-it` does it, the same
# whichever device sent it. A target is a thread's id, or s<id> for a
# stack; an item is a card or a document picked in it.
#
# A row is {name, label, of, pick}: of is item when it acts on the item
# picked, else stack; pick is "" to run at once, list to pick a row of
# `picks`, words to type (say names what typed words do, value fills the
# box), box for the device's own writing box, and own for the card's own
# button of the row's name (n3Own, cards.js). home
# says the target leaves the list once it's done. Each label is written
# after `label:`, as a string, a $"…" template or an if of them, and each
# say after `say:`, which is how tests/inventory.py reads the rows.
use fold.nu
use columns.nu
use types
use view.nu [clip-text]
use rows.nu

# A name cut to fit a row, its cut marked.
export def cut []: string -> string { if ($in | str length) > 40 { ($in | str substring 0..<39 | str trim) + "…" } else { $in } }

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
    return {kind: stack key: $target id: ($s.id | into string) name: $s.name tags: (columns own-tags $b $target) stack: $s clips: $clips stacks: [] lane: "" marks: true asleep: ($target in ($b.holds? | default {}))
      item: (if $i == null { null } else { {id: $i kind: clip} })}
  }
  let t = $b | fold tasks | where {|t| ($t.request.id | into string) == $target } | get 0?
  if $t == null { return null }
  let ids = $t.cards | get id | each { into string }
  if $i != null and $i not-in $ids { return null }
  # A card is annotated while the engine isn't working on its thread, as
  # view.nu draws its annotate; a fork's empty first card never is.
  let c = if $i == null { null } else { $b.cards | get -o $i }
  let marks = ($t.lane in [finished snoozed] or $t.ask_lane? == needs) and not ($c != null and $c.text == "" and $c.from? != null)
  {kind: thread key: $target id: $target name: (columns thread-entry $b $t | get name) tags: (columns own-tags $b $target) lane: $t.lane asleep: $t.asleep marks: $marks
   stacks: (fold stacks-of $b $t.request | each { str substring 1.. }) clips: ($ids | into int)
   item: (if $i == null { null } else { {id: $i kind: (if $i == ($t.fold?.clip? | default "" | into string) { "fold" } else if $i == $target { "first" } else if $i in $b.stacks { "stack" } else { "card" })} })}
}

# The rows for a target, and for the item picked in it: the item's first,
# then the stack's.
export def list [b: record, target: string, item: any = null]: nothing -> list {
  let p = place $b $target $item
  if $p == null { return [] }
  let is_stack = $p.kind == stack
  let k = $p.item
  let items = if $k == null { [] } else if $k.kind == stack {
    # A stack a thread is about is worked in its own column.
    [{name: drop label: "Drop stack from this thread" of: item pick: ""}]
  } else {
    # A thread's fold is edited, and goes nowhere but its thread: it is
    # added to a stack or bookmarked as itself (n3 #6731).
    let fold = $k.kind == fold
    [
      (if ($b.clips | get -o $k.id) != null { {name: edit label: "Edit" of: item pick: own} })
      (if $p.marks and not ($is_stack and ($b.clips | get -o $k.id) == null) { {name: annotate label: "Annotate" of: item pick: own} })
      {name: copy label: "Copy" of: item pick: own}
      (if not $fold { {name: fork label: "Fork" of: item pick: ""} })
      # A thread's first card moves and joins a stack with its thread,
      # by the stack's rows.
      (if $k.kind not-in [first fold] { {name: move label: "Move to…" of: item pick: list} })
      (if $k.kind != first { {name: add label: "Add to…" of: item pick: list} })
      {name: bookmark label: "Bookmark" of: item pick: ""}
      # A document is drawn by one of its type's renders (types/), and every
      # view of it follows the one picked.
      (if ($b.clips | get -o $k.id) != null { {name: render label: "Render…" of: item pick: list} })
      # A file's diff has no room in its head for the arrows to its versions.
      ...(if ($b.clips | get -o $k.id | get -o versions | default [] | length) < 2 { [] } else { [{name: before label: "Version before" of: item pick: own} {name: after label: "Version after" of: item pick: own}] })
      # Every stack is a list of ids, so a thread's card drops as a
      # stack's document does (n3 #7081). Its first card goes with the thread.
      (if $k.kind not-in [first fold] { {name: drop label: (if ($b.clips | get -o $k.id) == null { "Drop card" } else { "Drop document" }) of: item pick: ""} })
    ] | compact
  }
  let cleared = "cleared" in $p.tags
  let stashed = "stashed" in $p.tags
  let stack = [
    # An open ask takes your words as a note on a choice instead.
    (if $p.lane != needs { {name: followup label: "Follow up" of: stack pick: box} })
    {name: move label: "Move to…" of: stack pick: list}
    {name: add label: "Add to…" of: stack pick: list}
    # A thread leaves a stack it is in; a stack is in none, and its
    # documents leave it by Drop document.
    ...($p.stacks | each {|s| {name: takeout label: $"Take out of ($b.stacks | get -o $s | get -o name | default $'stack ($s)')" of: stack pick: "" to: $s} })
    # Every document of a stack that offers the render picked is drawn by it.
    (if $is_stack and ($p.clips | any {|i| ($b.clips | get -o ($i | into string)) != null }) { {name: render label: "Render all…" of: stack pick: list} })
    ({name: rename label: "Rename…" of: stack pick: words value: $p.name say: "Rename to “%”"})
    ({name: tag label: "Tag…" of: stack pick: list say: "Tag “%”"})
    (if $stashed { {name: unstash label: (if $p.asleep { "Wake" } else { $"Unstash ($p.kind)" }) of: stack pick: ""} } else { {name: stash label: $"Stash ($p.kind)" of: stack pick: "" home: true} })
    # Sleep is a stash with an end (n3 #531), for a stack, or a thread that
    # isn't being worked on: it wakes at a time, or when a thread finishes.
    (if not ($stashed or $cleared or $p.lane == moving) { {name: sleep label: "Sleep…" of: stack pick: list home: true} })
    (if $cleared { {name: back label: $"Bring the ($p.kind) back" of: stack pick: ""} } else { {name: clear label: $"Clear ($p.kind)" of: stack pick: "" home: true} })
    {name: recent label: "Recent…" of: stack pick: list}
  ] | compact
  $items | append $stack
}

# The few rows the dots on a file's diff open under them on the board: what
# is done to the file at once, then its renders, each to pick there.
const SHORT = [annotate copy fork bookmark render]
export def short [b: record, target: string, item: any = null]: nothing -> list {
  list $b $target $item | where {|r| $r.of == item and $r.name in $SHORT } | each {|r| if $r.pick == list { $r | insert picks (picks $b $r.name $target $item) } else { $r } }
}

# The rows to pick from, for a row whose pick is list. Each holds what it
# sends: to, on, until, after, note. recent is the board's own list of
# changes, which serve.nu reads.
export def picks [b: record, name: string, target: string, item: any = null, --recent: closure]: nothing -> list {
  let p = place $b $target $item
  if $p == null { return [] }
  let is_stack = $p.kind == stack
  let k = $p.item
  match $name {
    # An item moves or is added to any stack or thread (n3
    # #7081); a whole stack moves to one of its own kind.
    "move" if $k != null => { targets $b $p $k | each {|s| {label: $"Move to ($s.name)" to: $s.to} } }
    "add" if $k != null => { targets $b $p $k | each {|s| {label: $"Add to ($s.name)" to: $s.to} } }
    "move" => {
      if $is_stack {
        $b.stacks | values | where {|s| ($s.id | into string) != $p.id and $s.of? == null } | sort-by at --reverse | each {|s| {label: $"Move to ($s.name)" to: $"s($s.id)"} }
      } else {
        columns by-change $b | where kind == thread and key != $p.key | each {|s| {label: $"Move to #($s.id): ($s.name | cut)" to: $s.id} }
      }
    }
    "add" => {
      let inn = if $is_stack { [$p.id] } else { $p.stacks }
      $b.stacks | values | where {|s| ($s.id | into string) not-in $inn and $s.of? == null } | sort-by at --reverse | each {|s| {label: $"Add to ($s.name)" to: $"s($s.id)"} }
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
      if $p.lane == moving { return $now }
      let times = [{sleep: morning label: "Sleep until morning"} {sleep: monday label: "Sleep until Monday"} {sleep: hours label: "Sleep for 2 hours"}]
      let after = $b | fold tasks | where {|t| $t.lane in [moving needs] and ($t.request.id | into string) != $p.id and not $t.request.cleared } | each {|t| let e = columns thread-entry $b $t; {label: $"Until #($e.id) finishes: ($e.name | cut)" after: $e.id} }
      $now | append $times | append $after
    }
    "render" => {
      let cs = rendered $b $p
      $cs | get offers | flatten | uniq | where $it != default | sort | prepend default | each {|r|
        {label: $"Render (if $k == null { 'all ' } else { '' })as ($r)" to: $r} | if ($cs | where {|c| $r in $c.offers } | all {|c| $c.now == $r }) { insert note "now" | insert off true } else { $in }
      }
    }
    "recent" => { if $recent == null { [] } else { do $recent | each {|r| {label: $r.what note: (if $r.undone { $"($r.ago), undone" } else { $r.ago }) to: $r.frame off: $r.undone} } } }
    _ => []
  }
}

# The document picked, or every document of the stack, with the renders its type
# offers, and the one it is drawn by now. Whitespace is
# ignored only where the board has the file's two texts, and a plugin that
# can (rows.nu).
def rendered [b: record, p: record]: nothing -> list<record<id: int, offers: list<string>, now: string>> {
  let all = types
  $p.item.id? | default $p.clips | append [] | each {|i| $b.clips | get -o ($i | into string) } | compact | each {|c|
    let t = $all | get ($c | upsert text (clip-text $c) | types kind)
    let offers = $t | columns | where {|r| $r != ignore-whitespace or ($c | rows sided) }
    {id: $c.id offers: $offers now: (if $c.render? in $offers { $c.render } else { "default" })}
  }
}

# The stacks an item can go to: every stack and thread but those that
# list it already, newest first.
def targets [b: record, p: record, k: record]: nothing -> list {
  let i = $k.id | into int
  let stacks = $b.stacks | values | where {|s| $i not-in ($s.clips | each { into int }) and $s.of? == null } | each {|s| {name: $s.name to: $"s($s.id)" ms: (columns ms-at $s.at)} }
  let threads = columns by-change $b | where kind == thread | where {|t| $i not-in ($b.cards | get $t.key | get -o clips | default [] | each { into int }) } | each {|t| {name: $"#($t.id): ($t.name | cut)" to: $t.key ms: $t.ms} }
  $stacks | append $threads | sort-by ms --reverse | reject ms
}

# The id the fold gave the card or stack frame f made.
def made [f: record]: nothing -> any {
  let b = fold board
  [($b.cards | values) ($b.stacks | values)] | flatten | where {|x| ($x.frame? | default "") == $f.id } | get 0?.id
}

# A stack's list by its key, s<id> for a stack or a thread's id: {id,
# is_stack, clips}, or null when it is neither (n3 #7081).
def list-of [b: record, key: string]: nothing -> any {
  if ($key | str starts-with "s") {
    let s = $b.stacks | get -o ($key | str substring 1..)
    if $s == null { null } else { {id: $s.id is_stack: true clips: ($s.clips | each { into int })} }
  } else {
    let q = $b.cards | get -o $key
    if $q == null or $q.re != "" { null } else { {id: $q.id is_stack: false clips: ($q.clips? | default [] | each { into int })} }
  }
}

# Does the action named, with what was sent in a: {target, item, to, words,
# on, until, after, note, images}. Answers {go} when the page should go
# somewhere after, or {error} when the action doesn't apply.
export def do-it [b: record, name: string, a: record, ua: string]: nothing -> record {
  let p = place $b ($a.target? | default "" | into string) ($a.item? | default null)
  if $p == null { return {error: "No such thread, stack, card or document"} }
  let is_stack = $p.kind == stack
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
      # In a stack it starts a conversation about the document picked, at the
      # version on show, or about the stack (n3 #3073).
      if $is_stack {
        let vs = if $k == null { 0 } else { $b.clips | get -o $k.id | get -o versions | default [] | length }
        .append n3.request --meta {text: $words focus: $"/($p.id)(if $k == null { '' } else { '/' + $k.id })(if $vs > 0 { $'@($vs)' } else { '' })" about: true on: true images: $images ua: $ua wake: true at: $at} | ignore
      } else {
        .append n3.request --meta {text: $words re: ($p.id | into int) images: $images ua: $ua wake: true at: $at} | ignore
      }
      {}
    }
    # An item goes into the other stack's list, and out of this one's, as
    # one list of ids to another (n3 #7081). A thread's own card moving to
    # another thread becomes that thread's, as n3.move makes it.
    "move" if $k != null => {
      let t = list-of $b $to
      if $t == null or $to == $p.key { return {error: "Move to a stack or a thread"} }
      let c = $b.cards | get -o $k.id
      if not ($t.is_stack) and not $is_stack and $c != null and $c.re == $p.id {
        .append n3.move --meta {card: ($k.id | into int) to: ($to | into int)} | ignore
        return {}
      }
      .append n3.stack.update --meta {id: ($t.id | into int) clips: ($t.clips | append ($k.id | into int) | uniq) wake: true at: $at} | ignore
      .append n3.stack.drop --meta {id: ($p.id | into int) clip: ($k.id | into int) ua: $ua at: $at} | ignore
      if $is_stack and ($p.clips | where $it != ($k.id | into int) | is-empty) { do $tag $p.key cleared true; return {go: $to} }
      {}
    }
    "move" => {
      if $is_stack {
        let s = $b.stacks | get -o ($to | str replace -r '^s' '')
        if $s == null or $to == $p.key { return {error: "Move to a stack"} }
        let these = if $k == null { $p.clips } else { [($k.id | into int)] }
        .append n3.stack.update --meta {id: $s.id clips: ($s.clips | each { into int } | append ($these | where {|i| $i not-in ($s.clips | each { into int }) })) wake: true at: $at} | ignore
        # Each document moved is dropped from its own stack (n3 #3770), and a
        # stack a move leaves empty is cleared.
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
    "add" if $k != null => {
      let t = list-of $b $to
      if $t == null { return {error: "Add to a stack or a thread"} }
      .append n3.stack.update --meta {id: ($t.id | into int) clips: ($t.clips | append ($k.id | into int) | uniq) wake: true at: $at} | ignore
      {}
    }
    "add" => {
      let s = $b.stacks | get -o ($to | str replace -r '^s' '')
      if $s == null { return {error: "Add to a stack"} }
      let had = $s.clips | each { into int }
      if $is_stack {
        .append n3.stack.update --meta {id: $s.id clips: ($had | append ($p.clips | where $it not-in $had)) wake: true at: $at} | ignore
      } else {
        .append n3.task --meta {task: ($p.id | into int) stack: ($s.id | into string) out: false} | ignore
      }
      {}
    }
    # A fork of a stack is another stack, holding the same documents up to the
    # one picked, and a fork of a thread another thread (n3 #3073).
    "fork" => {
      if $is_stack {
        let name = 1.. | each {|n| $"Fork of ($p.name)(if $n == 1 { '' } else { $' ($n)' })" } | where {|x| ($x | str downcase) not-in $b.names } | first
        let f = .append n3.stack --meta {name: $name clips: ($p.clips | take until {|i| $i == ($k.id | into int) } | append ($k.id | into int)) at: $at}
        return {go: $"s(made $f)"}
      }
      let f = .append n3.fork --meta {from: ($k.id | into int) focus: $"/($p.id)/($k.id)" at: $at}
      {go: (made $f | into string)}
    }
    "bookmark" => { .append n3.bookmark --meta {clip: ($k.id | into int) wake: true at: $at} | ignore; {} }
    # default is the type's own, which the frame names as "".
    "render" => {
      let cs = rendered $b $p | where {|c| $to in $c.offers }
      if ($cs | is-empty) { return {error: "Pick one of the renders offered"} }
      for c in ($cs | where now != $to) { .append n3.render --meta {clip: $c.id render: (if $to == default { "" } else { $to }) ua: $ua at: $at} | ignore }
      {}
    }
    "drop" => { .append n3.stack.drop --meta {id: ($p.id | into int) clip: ($k.id | into int) ua: $ua at: $at} | ignore; {} }
    "takeout" => {
      if $to not-in $p.stacks { return {error: "The thread isn't in that stack"} }
      .append n3.task --meta {task: ($p.id | into int) stack: $to out: true} | ignore
      {}
    }
    "rename" => {
      if $words == "" { return {error: "A name needs words"} }
      if $is_stack { .append n3.stack.update --meta {id: ($p.id | into int) name: $words wake: true at: $at} | ignore } else { .append n3.title --meta {task: ($p.id | into int) name: $words typed: true at: $at} | ignore }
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
    # already its settled card; a stack gets it as a new thread in it,
    # cleared with it at once.
    "clear" => {
      if $is_stack {
        do $tag $p.key cleared true
        # Like a thread's, it wakes nothing, so the stack stays cleared,
        # and its own clear is no change of yours for Recent to list.
        let f = .append n3.request --meta {text: "Clear if settled." focus: $"/($p.id)" about: true ua: $ua at: $at}
        let t = made $f
        if $t != null { .append n3.clear --meta {task: $t undo: false at: $at} | ignore }
      } else {
        .append n3.clear --meta {task: ($p.id | into int) undo: false ua: $ua at: $at} | ignore
        let q = $b.cards | get $p.id
        let last = [$q] | append (fold own $b $q) | last
        if not ($last.kind == response and $last.status == settled) {
          .append n3.request --meta {text: "Clear if settled." re: ($p.id | into int) ua: $ua at: $at} | ignore
        }
      }
      {}
    }
    "back" => {
      if not $is_stack { .append n3.clear --meta {task: ($p.id | into int) undo: true ua: $ua at: $at} | ignore }
      do $tag $p.key cleared false
      {}
    }
    _ => {error: $"($name) is done on the page itself"}
  }
}

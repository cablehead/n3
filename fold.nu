# The board as one value, folded from the store's frames, oldest first.
# Every write is one frame on an n3.* topic; its meta is the event. Each
# card gets the next number, as n2's cards do, so the page's ids and
# signal names stay as n2's are.
#
#   n3.request  {text, re?, page?, from?, at}  a new task, or a follow-up
#               (re); from: the card a new task was forked from
#   n3.respond  {task, text, status?, steps?, choices?, card, at}  card:
#               the id the response gets as a card (n3 #661)
#   n3.card     {id, text?, status?, steps?}   the engine updates its card
#   n3.answer   {card, answer}
#   n3.clear    {task, undo?}
#   n3.sleep    {task, until}  /  n3.wake {task}: read as stashing until
#               a time, and unstashing (n3 #531)
#   n3.task     {task, stack, out?}  joins a task to a stack, or takes it
#                              out (out: true); a task can be in several
#
# Clips and stacks, kept as Stacks2 keeps them in xs: a clip's text is its
# frame's content, in the CAS, and a change to it is a new frame whose
# content is the new text; a stack's changes are frames of their own,
# merged over it; ids are the board's next number, as cards'.
#
#   n3.clip         {type, stack?, source?, at}  content: the text; source:
#                                       the task it was made from
#   n3.clip.update  {id, at}            content: the new text
#   n3.stack        {name, clips, task?, at}  task: the thread that made it,
#                                       which is in it; a stack named as one already is,
#                                       that one (Stacks2: one name, one stack)
#   n3.stack.update {id, name?, clips?, closed?, at}
#   n3.brand        {hue, chroma, css} the colours picked with the page's
#                   brand control, or {reset: true} for stellar's own

export def empty [] { {n: 0 cards: {} clips: {} stacks: {} names: {} brand: null tags: {} holds: {}} }

def named [name: string]: record -> any {
  let b = $in
  let id = $b.names | get -o ($name | str trim | str downcase)
  if $id == null { null } else { $b.stacks | get -o ($id | into string) }
}
def put-stack [s: record]: record -> record { let b = $in; $b | update stacks ($b.stacks | upsert ($s.id | into string) $s) | update names ($b.names | upsert ($s.name | str trim | str downcase) $s.id) }

def put [c: record]: record -> record { let b = $in; $b | update cards ($b.cards | upsert ($c.id | into string) $c) }
def card [id]: record -> any { $in.cards | get -o ($id | into string) }

export def step [f: record]: record -> record {
  let b = $in
  let m = $f.meta? | default {}
  let new = {|kind, re| {id: ($b.n + 1) kind: $kind re: ($re | default "" | into string) text: ($m.text? | default "") at: ($m.at? | default "") status: ($m.status? | default "") steps: ($m.steps? | default []) choices: ($m.choices? | default []) answer: "" cleared: false page: ($m.page? | default "") images: ($m.images? | default []) from: ($m.from? | default null) diff: ($m.diff? | default "")} }
  match $f.topic {
    "n3.request" => { $b | update n { $in + 1 } | put (do $new request $m.re?) }
    "n3.respond" => {
      if ($b | card $m.task) == null { return $b }
      # an answer, an ask or a snooze closes the task's cards still in flight,
      # as on n2
      let b = if ($m.status? | default "") == "in-flight" { $b } else {
        $b.cards | values | where {|c| $c.re == ($m.task | into string) and $c.status == "in-flight" } | reduce --fold $b {|c, acc| $acc | put ($c | update status done) }
      }
      $b | update n { $in + 1 } | put (do $new response $m.task)
    }
    "n3.card" => {
      let c = $b | card $m.id
      if $c == null { return $b }
      $b | put ($c | merge ($m | select -o text status steps | transpose k v | where v != null | transpose -rd | default {}))
    }
    "n3.answer" => { let c = $b | card $m.card; if $c == null or $c.answer != "" { return $b }; $b | put ($c | update answer $m.answer | upsert answer_images ($m.images? | default [])) }
    "n3.clear" => { let c = $b | card $m.task; if $c == null { return $b }; $b | put ($c | update cleared (not ($m.undo? | default false))) }
    # Sleep, before it was a stash with a time (n3 #531)
    "n3.sleep" => { $b | step {topic: "n3.tag" meta: {target: ($m.task | into string) tag: stashed on: true until: $m.until}} }
    "n3.wake" => { $b | step {topic: "n3.tag" meta: {target: ($m.task | into string) tag: stashed on: false}} }
    "n3.task" => {
      let c = $b | card $m.task
      let s = $m.stack? | default "" | into string | str replace -r '^s' ''
      if $c == null or $s == "" { return $b }
      let have = $c.stacks? | default []
      $b | put ($c | upsert stacks (if ($m.out? | default false) { $have | where $it != $s } else { $have | append $s | uniq }))
    }
    "n3.clip" => {
      let id = $b.n + 1
      let b = $b | update n $id | update clips { upsert ($id | into string) {id: $id type: ($m.type? | default "Markdown") hash: $f.hash at: ($m.at? | default "") source: ($m.source? | default null)} }
      let s = $b.stacks | get -o ($m.stack? | default "" | into string)
      if $s == null { $b } else { $b | put-stack ($s | update clips { append $id } | update at ($m.at? | default $s.at)) }
    }
    "n3.clip.update" => {
      let k = $m.id | into string
      let c = $b.clips | get -o $k
      if $c == null { return $b }
      let b = $b | update clips { upsert $k ($c | merge {hash: $f.hash at: ($m.at? | default $c.at) source: ($m.source? | default ($c.source? | default null))}) }
      # the stacks holding it moved too
      $b.stacks | values | where {|s| $c.id in $s.clips } | reduce --fold $b {|s, acc| $acc | put-stack ($s | update at ($m.at? | default $s.at)) }
    }
    "n3.stack" => {
      let name = $m.name? | default "" | str trim
      if $name == "" { return $b }
      let clips = $m.clips? | default [] | each { into int } | where {|i| ($b.clips | get -o ($i | into string)) != null }
      let same = $b | named $name
      if $same != null { return ($b | put-stack ($same | update clips { append $clips | uniq } | update at ($m.at? | default $same.at))) }
      let id = $b.n + 1
      let b = $b | update n $id | put-stack {id: $id name: $name clips: $clips closed: false at: ($m.at? | default "")}
      # the thread it was made in is in it from the start
      let t = if $m.task? == null { null } else { $b | card $m.task }
      if $t == null { $b } else { $b | put ($t | upsert stacks (($t.stacks? | default []) | append ($id | into string) | uniq)) }
    }
    "n3.brand" => { $b | update brand (if ($m.reset? | default false) { null } else { $m | select hue chroma css }) }
    # a tag put on or taken off a thread ("411") or a document ("s334")
    # (n3 #541); stashed and cleared are tags like any other. A stash can say
    # what ends it (n3 #531): until, a time in ms; after, a task finishing;
    # note, those in words. Without either, it lasts until taken off.
    "n3.tag" => {
      let k = $m.target? | default "" | into string
      let tag = $m.tag? | default "" | str trim | str downcase
      if $k == "" or $tag == "" { return $b }
      let on = $m.on? | default true
      let now = $b.tags? | default {} | get -o $k | default [] | where $it != $tag
      let b = $b | upsert tags {|x| $x.tags? | default {} | upsert $k (if $on { $now | append $tag } else { $now }) }
      if $tag != "stashed" { return $b }
      let until = $m.until? | default "" | into string
      let after = $m.after? | default "" | into string
      if $on and ($until != "" or $after != "") {
        # last: the thread's newest card, so a newer one ends the stash too
        let last = $b.cards | values | where {|c| $c.re == $k or ($c.id | into string) == $k } | get id | append 0 | math max
        $b | upsert holds {|x| $x.holds? | default {} | upsert $k {until: $until after: $after note: ($m.note? | default "") last: $last} }
      } else {
        $b | upsert holds {|x| $x.holds? | default {} | reject -o $k }
      }
    }
    "n3.stack.update" => {
      let s = $b.stacks | get -o ($m.id | into string)
      if $s == null { return $b }
      let s = $s | merge ($m | select -o name clips closed | transpose k v | where v != null | transpose -rd | default {}) | update at ($m.at? | default $s.at)
      let names = $b.names | transpose k v | where v != $s.id | reduce --fold {} {|r, acc| $acc | insert $r.k $r.v }
      $b | update names $names | put-stack ($s | update clips { each { into int } })
    }
    _ => $b
  }
}

# The tasks, each with its cards, and where each stands (n2's lanes):
# needs (an ask not answered), finished, snoozed, moving.
# Whether a stash with a condition still holds (n3 #531): its time hasn't
# come, the task it waits on hasn't finished, and its thread has no newer
# card. A stash without a condition is no hold: false.
export def held [k: string]: record -> bool {
  let b = $in
  let h = $b.holds? | default {} | get -o $k
  if $h == null { return false }
  let now = date now | into int | $in // 1_000_000
  if $h.until != "" and ($h.until | into int) <= $now { return false }
  let newest = $b.cards | values | where {|c| $c.re == $k or ($c.id | into string) == $k } | get id | append 0 | math max
  if $newest > $h.last { return false }
  if $h.after != "" {
    let w = $b.cards | get -o $h.after
    let last = $b.cards | values | where re == $h.after | sort-by id | last
    let done = $w == null or $w.cleared or ($last != null and $last.kind == response and $last.status in ["done" ""] and ($last.choices | is-empty))
    if $done { return false }
  }
  true
}

export def tasks []: record -> list {
  let b = $in
  let all = $b.cards | values
  let by = $all | where re != "" | group-by re
  $all | where kind == request and re == "" | each {|q|
    let rs = $by | get -o ($q.id | into string) | default [] | sort-by id
    let last = $rs | last
    let asleep = $b | held ($q.id | into string)
    let lane = if $last == null { "moving" } else if ($last.choices | is-not-empty) and $last.answer == "" { "needs" } else if $last.kind == response and $last.status in ["done" ""] and ($last.choices | is-empty) { "finished" } else if $last.kind == response and $last.status == snoozed { "snoozed" } else { "moving" }
    {request: $q responses: $rs lane: (if $asleep { "snoozed" } else { $lane }) ask_lane: $lane asleep: $asleep}
  }
}

# What waits for the engine, as n2's /pending lists it.
export def pending []: record -> list {
  $in | tasks | where not $it.request.cleared and not $it.asleep | each {|t|
    let last = $t.responses | last
    if $last == null { {type: request id: ($t.request.id | into string) text: $t.request.text at: $t.request.at images: ($t.request.images? | default [])} | if $t.request.from != null { insert from ($t.request.from | into string) } else { $in } } else if $last.kind == request { {type: followup id: ($last.id | into string) re: ($t.request.id | into string) text: $last.text at: $last.at images: ($last.images? | default [])} } else if ($last.choices | is-not-empty) and $last.answer != "" { {type: answer id: ($last.id | into string) re: ($t.request.id | into string) answer: $last.answer at: $last.at images: ($last.answer_images? | default [])} }
  } | compact
}

# The board as one value, folded from the store's frames, oldest first.
# Every write is one frame on an n3.* topic; its meta is the event. Each
# card gets the next number, as n2's cards do, so the page's ids and
# signal names stay as n2's are.
#
#   n3.request  {text, re?, page?, at}    a new task, or a follow-up (re)
#   n3.respond  {task, text, status?, steps?, choices?, at}
#   n3.card     {id, text?, status?, steps?}   the engine updates its card
#   n3.answer   {card, answer}
#   n3.clear    {task, undo?}
#   n3.sleep    {task, until}  /  n3.wake {task}

export def empty [] { {n: 0 cards: {} sleeps: {}} }

def put [c: record]: record -> record { let b = $in; $b | update cards ($b.cards | upsert ($c.id | into string) $c) }
def card [id]: record -> any { $in.cards | get -o ($id | into string) }

export def step [f: record]: record -> record {
  let b = $in
  let m = $f.meta? | default {}
  let new = {|kind, re| {id: ($b.n + 1) kind: $kind re: ($re | default "" | into string) text: ($m.text? | default "") at: ($m.at? | default "") status: ($m.status? | default "") steps: ($m.steps? | default []) choices: ($m.choices? | default []) answer: "" cleared: false page: ($m.page? | default "") images: ($m.images? | default [])} }
  match $f.topic {
    "n3.request" => { $b | update n { $in + 1 } | put (do $new request $m.re?) }
    "n3.respond" => { if ($b | card $m.task) == null { return $b }; $b | update n { $in + 1 } | put (do $new response $m.task) }
    "n3.card" => {
      let c = $b | card $m.id
      if $c == null { return $b }
      $b | put ($c | merge ($m | select -o text status steps | transpose k v | where v != null | transpose -rd | default {}))
    }
    "n3.answer" => { let c = $b | card $m.card; if $c == null or $c.answer != "" { return $b }; $b | put ($c | update answer $m.answer | upsert answer_images ($m.images? | default [])) }
    "n3.clear" => { let c = $b | card $m.task; if $c == null { return $b }; $b | put ($c | update cleared (not ($m.undo? | default false))) }
    "n3.sleep" => { $b | update sleeps { upsert ($m.task | into string) {until: $m.until last: ($b.cards | values | where re == ($m.task | into string) | get id | append ($m.task | into int) | math max)} } }
    "n3.wake" => { $b | update sleeps { reject -o ($m.task | into string) } }
    _ => $b
  }
}

# The tasks, each with its cards, and where each stands (n2's lanes):
# needs (an ask not answered), finished, snoozed, moving.
export def tasks []: record -> list {
  let b = $in
  let all = $b.cards | values
  let by = $all | where re != "" | group-by re
  $all | where kind == request and re == "" | each {|q|
    let rs = $by | get -o ($q.id | into string) | default [] | sort-by id
    let last = $rs | last
    let sl = $b.sleeps | get -o ($q.id | into string)
    let asleep = $sl != null and ($last == null or $last.id <= $sl.last)
    let lane = if $last == null { "moving" } else if ($last.choices | is-not-empty) and $last.answer == "" { "needs" } else if $last.kind == response and $last.status in ["done" ""] and ($last.choices | is-empty) { "finished" } else if $last.kind == response and $last.status == snoozed { "snoozed" } else { "moving" }
    {request: $q responses: $rs lane: (if $asleep { "snoozed" } else { $lane }) ask_lane: $lane asleep: $asleep}
  }
}

# What waits for the engine, as n2's /pending lists it.
export def pending []: record -> list {
  $in | tasks | where not $it.request.cleared and not $it.asleep | each {|t|
    let last = $t.responses | last
    if $last == null { {type: request id: ($t.request.id | into string) text: $t.request.text at: $t.request.at images: ($t.request.images? | default [])} } else if $last.kind == request { {type: followup id: ($last.id | into string) re: ($t.request.id | into string) text: $last.text at: $last.at images: ($last.images? | default [])} } else if ($last.choices | is-not-empty) and $last.answer != "" { {type: answer id: ($last.id | into string) re: ($t.request.id | into string) answer: $last.answer at: $last.at images: ($last.answer_images? | default [])} }
  } | compact
}

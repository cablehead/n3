# The board as one value, folded from the store's frames, oldest first.
# Every write is a frame on an n3.* topic; its meta is the whole event.
#
#   n3.task    {text}                       a new task; its id is the frame's
#   n3.card    {task, by, text, choices?}   a card in a task: you or the engine
#   n3.answer  {card, answer}               a pick on an ask
#   n3.clear   {task}                       the task leaves the board

export def empty [] { {tasks: {} order: []} }

export def step [frame: record]: record -> record {
  let b = $in
  let m = $frame.meta? | default {}
  let at = $frame.id
  match $frame.topic {
    "n3.task" => {
      let t = {id: $frame.id text: $m.text cards: [{id: $frame.id by: you text: $m.text choices: [] answer: null}] cleared: false at: $at}
      $b | update tasks ($b.tasks | insert $frame.id $t) | update order ($b.order | prepend $frame.id)
    }
    "n3.card" => {
      if $m.task not-in $b.tasks { return $b }
      let c = {id: $frame.id by: $m.by text: $m.text choices: ($m.choices? | default []) answer: null}
      let t = $b.tasks | get $m.task | update cards { append $c } | update at $at
      $b | update tasks ($b.tasks | upsert $m.task $t) | update order ($b.order | where $it != $m.task | prepend $m.task)
    }
    "n3.answer" => {
      let task = $b.tasks | values | where {|t| $m.card in ($t.cards | get id) } | get 0?.id
      if $task == null { return $b }
      let t = $b.tasks | get $task | update cards { each {|c| if $c.id == $m.card { $c | update answer $m.answer } else { $c } } }
      $b | update tasks ($b.tasks | upsert $task $t)
    }
    "n3.clear" => {
      if $m.task not-in $b.tasks { return $b }
      $b | update tasks ($b.tasks | upsert $m.task ($b.tasks | get $m.task | update cleared true))
    }
    _ => $b
  }
}

# The open tasks, newest change first, as the page draws them.
export def open []: record -> list {
  let b = $in
  $b.order | each {|id| $b.tasks | get $id } | where not cleared
}

# What waits for the engine: an open task whose last card is yours, or an
# ask you have answered since.
export def pending []: record -> list {
  $in | open | each {|t|
    let last = $t.cards | last
    if $last.by == "you" {
      {type: (if ($t.cards | length) == 1 { "request" } else { "followup" }) id: $last.id task: $t.id text: $last.text}
    } else if ($last.answer != null) {
      {type: answer id: $last.id task: $t.id text: $last.answer}
    }
  } | compact
}

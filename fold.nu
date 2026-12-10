# The board as one value, folded from the store's frames, oldest first.
# Every write is one frame on an n3.* topic; its meta is the event. Each
# card gets the next number, as n2's cards do, so the page's ids and
# signal names stay as n2's are. Each card, clip and stack keeps the id of
# the frame that made it, so a write can read its number from the fold
# after appending (serve.nu's made, n3 #1362).
#
#   n3.request  {text, re?, page?, focus?, about?, from?, at}  a new task, or
#               a follow-up; a new task whose text starts with a word and a
#               colon ("family: ...") carries that word as a tag (n3 #3310);
#               focus is what had focus when it was sent, as
#               /<document>/<clip>@<version> or /<document>/<thread>/<card>;
#               about, that it joins the document its focus is in (a
#               fork's, or an old Fork's from a document's clip); from: the
#               card an old task was forked from
#   n3.share    {text, images, at}  a share from another app's share sheet
#               (POST /share): a card in the Shared stack, a thread of its own
#               whose first card is marked shared; the engine is never handed
#               it, and Move to sends a share on to a thread
#   n3.fork     {from, focus?, at}  a new thread from the card or clip from,
#               its first card holding no words, only from; a clip's has
#               focus, /<document>/<clip>, and joins that document
#   n3.respond  {task, text, status?, steps?, choices?, card?, at}  card:
#               the id the response gets as a card, on frames from before
#               the fold kept each card's frame (n3 #661, #1362)
#   n3.card     {id, text?, status?, steps?}   the engine updates its card
#   n3.answer   {card, answer}
#   n3.clear    {task, undo?}
#   n3.sleep    {task, until}  /  n3.wake {task}: read as stashing until
#               a time, and unstashing (n3 #531)
#   n3.task     {task, stack, out?}  joins a task to a stack, or takes it
#                              out (out: true); a task can be in several
#   n3.move     {card, to}  the card goes to the thread of card to; a
#               thread's first card takes the whole thread, and its
#               documents (n3 #2921). Each card keeps its id, so a thread's
#               cards stay in the order they were sent.
#
# Clips and stacks, kept as Stacks2 keeps them in xs: a clip's text is its
# frame's content, in the CAS, and a change to it is a new frame whose
# content is the new text; a stack's changes are frames of their own,
# merged over it; ids are the board's next number, as cards'.
#
#   n3.clip         {type, stack?, source?, at}  content: the text; source:
#                                       the task it was made from
#   n3.clip.update  {id, at}            content: the new text
#   n3.stack        {name, clips, task?, of?, at}  task: the thread that made it,
#                                       which is in it; a stack named as one already is,
#                                       that one (Stacks2: one name, one stack)
#   n3.stack.update {id, name?, clips?, at}; closed?, from before tags, is
#                   read as stashing the document (n3 #808)
#   n3.stack.drop   {id, clip, at}     Drop clip: that one clip out of the
#                                       document, kept as dropped (n3 #3770)
#   n3.brand        {hue, chroma, css} the colours picked with the page's
#                   brand control, or {reset: true} for stellar's own

export def empty [] { {n: 0 cards: {} clips: {} stacks: {} names: {} brand: null tags: {} holds: {} titles: {}} }

def named [name: string]: record -> any {
  let b = $in
  let id = $b.names | get -o ($name | str trim | str downcase)
  if $id == null { null } else { $b.stacks | get -o ($id | into string) }
}
def put-stack [s: record]: record -> record { let b = $in; $b | update stacks ($b.stacks | upsert ($s.id | into string) $s) | update names ($b.names | upsert ($s.name | str trim | str downcase) $s.id) }

# The document a focus path (/1324/1349@3, n3 #1392) starts in, or null:
# its first part, when that is a document
def focus-doc [b: record, focus: string]: nothing -> any {
  let first = $focus | parse -r '^/(?<n>\d+)' | get 0?.n
  if $first != null and ($b.stacks | get -o $first) != null { $first } else { null }
}
def put [c: record]: record -> record { let b = $in; $b | update cards ($b.cards | upsert ($c.id | into string) $c) }
def card [id]: record -> any { $in.cards | get -o ($id | into string) }
# the thread a card is in: its first card's id, as a card's re names it
def thread-of [c: record]: nothing -> string { if $c.re == "" { $c.id | into string } else { $c.re } }

# each clip's thread joins the stack the clip is put in, however it got
# there, unless the thread was taken out of it (n3 #1538, #1664)
def join-sources [k: string, ids: list]: record -> record {
  let b = $in
  $ids | reduce --fold $b {|i, acc|
    let src = $acc.clips | get -o ($i | into string) | get -o source
    let t = if $src == null { null } else { $acc | card $src }
    if $t == null or $k in ($t.out? | default []) { $acc } else { $acc | put ($t | upsert stacks ($t.stacks? | default [] | append $k | uniq)) }
  }
}

# The word a request starts with before a colon, lowercased, or null; not
# a URL's scheme or a time, and not stashed or cleared, which do more than tag
export def word [text: string]: nothing -> any {
  let w = $text | parse -r '^(?<w>[A-Za-z][A-Za-z0-9_-]{0,23}):(?:\s|$)' | get 0?.w
  if $w == null { return null }
  let w = $w | str downcase
  if $w in [stashed cleared] { null } else { $w }
}

export def step [f: record]: record -> record {
  let b = $in
  let m = $f.meta? | default {}
  let new = {|kind, re| {id: ($b.n + 1) frame: ($f.id? | default "") kind: $kind re: ($re | default "" | into string) text: ($m.text? | default "") at: ($m.at? | default "") status: ($m.status? | default "") steps: ($m.steps? | default []) choices: ($m.choices? | default []) answer: "" cleared: false page: ($m.page? | default "") images: ($m.images? | default []) from: ($m.from? | default null) diff: ($m.diff? | default "") focus: ($m.focus? | default "") about: ($m.about? | default false) focus_doc: (focus-doc $b ($m.focus? | default "")) ua: ($m.ua? | default "")} }
  match $f.topic {
    # a follow-up to a task that doesn't exist is ignored, as /design's made-up
    # cards send (n3 #806)
    # a follow-up or a response sent to a card goes to its thread, which is
    # another than it was sent to once the card has moved (n3 #2921)
    "n3.request" => {
      if $m.re? == null {
        let w = word ($m.text? | default "")
        let b = $b | update n { $in + 1 } | put (do $new request null)
        return (if $w == null { $b } else { $b | upsert tags {|x| $x.tags? | default {} | upsert ($b.n | into string) [$w] } })
      }
      let r = $b | card $m.re
      if $r == null { return $b }
      $b | update n { $in + 1 } | put (do $new request (thread-of $r))
    }
    "n3.respond" => {
      let r = $b | card $m.task
      if $r == null { return $b }
      let m = $m | update task (thread-of $r)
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
    # a share waits in the Shared stack, which a first share makes; a share
    # brings the stack back when it was cleared
    "n3.share" => {
      let root = $b.shared? | default "" | into string
      let have = $root != "" and ($b | card $root) != null
      let b = if $have { $b } else { $b | update n { $in + 1 } | put (do $new request null | merge {text: "Shared" shared: true images: []}) | upsert shared ($b.n + 1 | into string) }
      let r = $b | card $b.shared
      $b | put ($r | update cleared false) | update n { $in + 1 } | put (do $new request $b.shared | update id ($b.n + 1) | insert share true)
    }
    # a fork is a request with no words yet, and nothing for the engine
    "n3.fork" => { $b | step {topic: "n3.request" id: ($f.id? | default "") meta: ($m | reject -o re text | insert about true)} }
    "n3.answer" => { let c = $b | card $m.card; if $c == null or $c.answer != "" { return $b }; $b | put ($c | update answer $m.answer | upsert answer_images ($m.images? | default []) | upsert answer_ua ($m.ua? | default "") | upsert answered_at ($m.at? | default $c.at)) }
    "n3.clear" => { let c = $b | card $m.task; if $c == null { return $b }; $b | put ($c | update cleared (not ($m.undo? | default false))) }
    # Sleep, before it was a stash with a time (n3 #531)
    "n3.sleep" => { $b | step {topic: "n3.tag" meta: {target: ($m.task | into string) tag: stashed on: true until: $m.until}} }
    "n3.wake" => { $b | step {topic: "n3.tag" meta: {target: ($m.task | into string) tag: stashed on: false}} }
    "n3.move" => {
      let c = $b | card $m.card
      let to = $b | card $m.to
      if $c == null or $to == null { return $b }
      let from = thread-of $c
      let to = thread-of $to
      if $from == $to { return $b }
      if $c.re != "" { return ($b | put ($c | update re $to)) }
      let b = $b.cards | values | where {|x| (thread-of $x) == $from } | reduce --fold $b {|x, acc| $acc | put ($x | update re $to) }
      let t = $b | card $to
      $b | put ($t | upsert stacks ($t.stacks? | default [] | append ($c.stacks? | default []) | uniq))
    }
    "n3.task" => {
      let c = $b | card $m.task
      let s = $m.stack? | default "" | into string | str replace -r '^s' ''
      if $c == null or $s == "" { return $b }
      # a thread taken out of a document stays out of it, even the one it
      # was sent from (n3 #843); put back in, it's in again
      let have = $c.stacks? | default []
      let out = $c.out? | default []
      if ($m.out? | default false) { $b | put ($c | upsert stacks ($have | where $it != $s) | upsert out ($out | append $s | uniq)) } else { $b | put ($c | upsert stacks ($have | append $s | uniq) | upsert out ($out | where $it != $s)) }
    }
    "n3.clip" => {
      let id = $b.n + 1
      let b = $b | update n $id | update clips { upsert ($id | into string) {id: $id frame: ($f.id? | default "") type: ($m.type? | default "Markdown") hash: $f.hash at: ($m.at? | default "") source: ($m.source? | default null) versions: [{hash: $f.hash at: ($m.at? | default "") source: ($m.source? | default null)}]} }
      let s = $b.stacks | get -o ($m.stack? | default "" | into string)
      if $s == null { return $b }
      $b | put-stack ($s | update clips { append $id } | update at ($m.at? | default $s.at)) | join-sources ($s.id | into string) [$id]
    }
    "n3.clip.update" => {
      let k = $m.id | into string
      let c = $b.clips | get -o $k
      if $c == null { return $b }
      # every version stays, oldest first, so the clip can be stepped back
      # through (n3 #1108)
      let v = {hash: $f.hash at: ($m.at? | default $c.at) source: ($m.source? | default null)}
      let b = $b | update clips { upsert $k ($c | merge {hash: $f.hash at: ($m.at? | default $c.at) source: ($m.source? | default ($c.source? | default null)) versions: ($c.versions? | default [] | append $v)}) }
      # the stacks holding it moved too, unless the rewrite was upkeep
      if ($m.still? | default false) { return $b }
      $b.stacks | values | where {|s| $c.id in $s.clips } | reduce --fold $b {|s, acc| $acc | put-stack ($s | update at ($m.at? | default $s.at)) }
    }
    "n3.stack" => {
      let name = $m.name? | default "" | str trim
      if $name == "" { return $b }
      let clips = $m.clips? | default [] | each { into int } | where {|i| ($b.clips | get -o ($i | into string)) != null }
      let same = $b | named $name
      if $same != null { return ($b | put-stack ($same | update clips { append $clips | uniq } | update at ($m.at? | default $same.at)) | join-sources ($same.id | into string) ($clips | where $it not-in $same.clips)) }
      let id = $b.n + 1
      # of: {diff: [a, b]}, a projected document, drawn as two others compared (n3 #2669)
      let b = $b | update n $id | put-stack ({id: $id frame: ($f.id? | default "") name: $name clips: $clips at: ($m.at? | default "")} | if $m.of? != null { insert of $m.of } else { $in }) | join-sources ($id | into string) $clips
      # the thread it was made in is in it from the start
      let t = if $m.task? == null { null } else { $b | card $m.task }
      if $t == null { $b } else { $b | put ($t | upsert stacks (($t.stacks? | default []) | append ($id | into string) | uniq)) }
    }
    # the host's brand: its colour, and its name (n3 #1285), each kept when
    # the other changes; a reset takes the colour back to stellar's own
    "n3.brand" => {
      let was = $b.brand | default {}
      let named = if $was.name? == null { {} } else { {name: $was.name} }
      let next = if ($m.reset? | default false) { $named } else if $m.name? != null { $was | upsert name $m.name } else { $named | merge ($m | select hue chroma css) }
      $b | update brand (if ($next | is-empty) { null } else { $next })
    }
    # a tag put on or taken off a thread ("411") or a document ("s334")
    # (n3 #541); stashed and cleared are tags like any other. A stash can say
    # what ends it (n3 #531): until, a time in ms; after, a task finishing;
    # note, those in words. The stash actor (actors/stash.nu) ends it, with a
    # "stashed off" frame; the board only keeps what to say about it.
    # a thread's name, for its tab when it is in no document (n3 #1365):
    # the namer actor writes it from the thread's cards; the newest wins
    "n3.title" => {
      if ($b | card $m.task) == null or ($m.name? | default "" | str trim) == "" { return $b }
      $b | upsert titles {|x| $x.titles? | default {} | upsert ($m.task | into string) ($m.name | str trim) }
    }
    "n3.tag" => {
      let k = $m.target? | default "" | into string
      let tag = $m.tag? | default "" | str trim | str downcase
      if $k == "" or $tag == "" { return $b }
      # a tag on a thread or document that doesn't exist is ignored (n3 #806)
      if ($k | str starts-with "s") { if ($b.stacks | get -o ($k | str substring 1..)) == null { return $b } } else if ($b | card $k) == null { return $b }
      let on = $m.on? | default true
      let now = $b.tags? | default {} | get -o $k | default [] | where $it != $tag
      let b = $b | upsert tags {|x| $x.tags? | default {} | upsert $k (if $on { $now | append $tag } else { $now }) }
      if $tag != "stashed" { return $b }
      let until = $m.until? | default "" | into string
      let after = $m.after? | default "" | into string
      if $on and ($until != "" or $after != "") {
        # the board keeps only the words; the stash actor keeps when it ends (n3 #802)
        $b | upsert holds {|x| $x.holds? | default {} | upsert $k {note: ($m.note? | default "")} }
      } else {
        $b | upsert holds {|x| $x.holds? | default {} | reject -o $k }
      }
    }
    "n3.stack.update" => {
      let s = $b.stacks | get -o ($m.id | into string)
      if $s == null { return $b }
      let b = if $m.closed? == null { $b } else { $b | step {topic: "n3.tag" meta: {target: $"s($m.id)" tag: stashed on: $m.closed}} }
      let s = $s | merge ([name clips] | where {|k| ($m | get -o $k) != null } | reduce --fold {} {|k, acc| $acc | insert $k ($m | get $k) }) | update at ($m.at? | default $s.at)
      let names = $b.names | transpose k v | where v != $s.id | reduce --fold {} {|r, acc| $acc | insert $r.k $r.v }
      # a clip taken out stays listed as dropped, so search can still find
      # it and the document can put it back (n3 #1172); put back, it isn't
      let was = $b.stacks | get ($m.id | into string) | get clips | each { into int }
      let s = $s | update clips { each { into int } }
      let dropped = $s.dropped? | default [] | append ($was | where $it not-in $s.clips) | uniq | where $it not-in $s.clips
      $b | update names $names | put-stack ($s | upsert dropped $dropped) | join-sources ($s.id | into string) ($s.clips | where $it not-in $was)
    }
    "n3.stack.drop" => {
      let s = $b.stacks | get -o ($m.id | into string)
      if $s == null { return $b }
      let k = $m.clip | into int
      let clips = $s.clips | each { into int }
      if $k not-in $clips { return $b }
      $b | put-stack ($s | update clips ($clips | where $it != $k) | upsert dropped ($s.dropped? | default [] | append $k | uniq) | update at ($m.at? | default $s.at))
    }
    # Bookmark (n3 #4134): the clip to the top of the Bookmarks document,
    # made the first time; one clip, in both documents
    "n3.bookmark" => {
      let k = $m.clip? | default 0 | into int
      if ($b.clips | get -o ($k | into string)) == null { return $b }
      let s = $b | named Bookmarks
      if $s == null { return ($b | step {topic: "n3.stack" meta: {name: Bookmarks clips: [$k] at: $m.at?}}) }
      $b | step {topic: "n3.stack.update" meta: {id: $s.id clips: ([$k] | append ($s.clips | each { into int } | where $it != $k)) at: $m.at?}}
    }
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
    # stashed until something: the snoozed lane, and not the engine's yet
    let asleep = ($q.id | into string) in ($b.holds? | default {})
    # a fork nobody has written in yet waits on no one
    # the Shared stack waits on no one either, and has no finished work for
    # you: a lane of its own, which a (the next thing for you) passes by
    let lane = if ($q.shared? | default false) { "shared" } else if ($last == null and $q.text == "") { "finished" } else if $last == null { "moving" } else if ($last.choices | is-not-empty) and $last.answer == "" { "needs" } else if $last.kind == response and $last.status in ["done" "" "settled"] and ($last.choices | is-empty) { "finished" } else if $last.kind == response and $last.status == snoozed { "snoozed" } else { "moving" }
    {request: $q responses: $rs lane: (if $asleep { "snoozed" } else { $lane }) ask_lane: $lane asleep: $asleep}
  }
}

# The board, folded: the columns actor keeps its fold in n3_board, as of a
# frame (n3 #2824), so this folds only the frames after that one; before the
# actor has one, the whole store
export def board []: nothing -> record {
  let r = try { stor open | query db "select at, b from n3_board" | get 0? } catch { null }
  if $r == null { return (.cat | reduce --fold (empty) {|f, b| $b | step $f }) }
  .cat --after $r.at | reduce --fold ($r.b | from json) {|f, b| $b | step $f }
}

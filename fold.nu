# The board as one value, folded from the store's frames, oldest first.
# Every write is one frame on an n3.* topic, and its meta is the event. Each
# card, document and stack gets the next number, and keeps the id of the frame
# that made it, so a write can find its number in the fold after appending
# (serve.nu's made, n3 #1362).
#
#   n3.request  {text, re?, page?, focus?, about?, on?, from?, cover?, at}  a new
#               task, or a follow-up; a new task whose text starts with a
#               word and a colon ("family: ...") carries that word as a tag (n3 #3310);
#               focus is what had focus when it was sent, as
#               /<stack>/<document>@<version> or /<stack>/<thread>/<card>;
#               about, that it joins the stack its focus is in (a
#               fork's, or an old Fork's from a stack's document); from: the
#               card an old task was forked from; on: the thread is a
#               conversation about the document focus names, or its stack
#               when it names no document, which stands first in the thread's
#               list (n3 #3073); cover: the page the
#               Penstar sent, cropped to its ink, which its list shows for
#               the thread (n3 #5824)
#   n3.share    {text, images, at}  a share from another app's share sheet
#               (POST /share): a card in the Shared stack, a thread of its own
#               whose first card is marked shared; the clanker is never handed
#               it, and Move to sends a share on to a thread
#   n3.fork     {from, focus?, at}  a new thread from the card or document from,
#               its first card holding no words, only from; focus is where
#               it was picked, /<stack or thread>/<document or card>, whose
#               list the fork starts with, and it joins a stack
#   n3.respond  {task, text, type?, status?, steps?, choices?, at}
#               Each frame that adds something new to a thread or stack
#               carries wake: true, and brings it back to the board (wake).
#   n3.card     {id, text?, status?, steps?}   the clanker updates its card
#   n3.answer   {card, answer}
#   n3.clear    {task, undo?}
#   n3.task     {task, stack, out?}  joins a task to a stack, or takes it
#                              out (out: true); a task can be in several
#   n3.fold     {task, clip, upto, at}  the thread's turns up to card upto
#               are folded into the document clip, which stands in the
#               thread's list after upto; the column draws it, then the cards
#               after it (n3 #6731, #3073). An older frame names a stack
#               made to hold the document, which is dropped here.
#   n3.move     {card, to}  the card goes to the thread of card to; a
#               thread's first card takes the whole thread, and its
#               stacks (n3 #2921). Each card keeps its id, so a thread's
#               cards stay in the order they were sent.
#
# Documents and stacks, kept as Stacks2 keeps them in xs: a document's text
# is its frame's content, in the CAS, and a change to it is a new frame
# whose content is the new text; a stack's changes are frames of their own,
# merged over it; ids are the board's next number, as cards'. The store's
# word for a document is clip, and stored frames and old links keep it: so
# do these topics and fields, the routes, the JSON, and the names in the
# code that follow them.
#
#   n3.clip         {type, stack?, source?, at}  content: the text; source:
#                                       the task it was made from
#   n3.clip.update  {id, at, type?}     content: the new text
#   n3.render       {clip, render, at}  the render the document is drawn with
#                                       (types/), "" for its type's default
#   n3.viewed       {clip, hash, viewed?, open?, at}  a file's diff marked
#                                       viewed or not, and opened or collapsed,
#                                       each on its own; hash is the text it was
#                                       done on, and new text starts it afresh
#   n3.sides        {clip, hash, path, at}   content: both texts of the file
#                                       that document is the diff of, as JSON
#                                       {path, old, new}, hash the document's own
#   n3.stack        {name, clips, task?, of?, at}  task: the thread that made it,
#                                       which is in it; a stack named as one
#                                       already is, that one (Stacks2: one name, one stack)
#   n3.stack.update {id, name?, clips?, at}  clips: the stack's list, a
#                   stack's or a thread's (n3 #7081), for an add, a move
#                   or a new order; a document leaves only by a drop
#   n3.stack.drop   {id, clip, undo?, at}  Drop: that one
#                                       document or card out of the stack or
#                                       thread id, kept as
#                                       dropped (n3 #3770, #7081); undo: true
#                                       puts it back where it was
#
# Every stack is an ordered list of ids, and so is a thread (n3 #7081). A
# stack keeps its list in clips, and a thread's first card keeps the
# thread's in clips too, itself among them: the fold adds each card to it as
# the card arrives, and Add to and Drop change it as they change a stack's. A
# fork's list starts as a copy of the list it was forked from, up to the card
# picked (n3 #3073). A card's re still names its own thread's first card, so a
# thread's own cards are told from those of others.
#   undid, on any change: the frame it undoes, written by Recent… (n3 #2873)
#   n3.brand        {hue, chroma, css} the colours picked with the page's
#                   brand control, or {reset: true} for stellar's own

export def empty [] { {n: 0 cards: {} clips: {} stacks: {} names: {} brand: null tags: {} holds: {} titles: {}} }

def named [name: string]: record -> any {
  let b = $in
  let id = $b.names | get -o ($name | str trim | str downcase)
  if $id == null { null } else { $b.stacks | get -o ($id | into string) }
}
def put-stack [s: record]: record -> record { let b = $in; $b | update stacks ($b.stacks | upsert ($s.id | into string) $s) | update names ($b.names | upsert ($s.name | str trim | str downcase) $s.id) }

def focus-stack [b: record, focus: string]: nothing -> any {
  let first = $focus | parse -r '^/(?<n>\d+)' | get 0?.n
  if $first != null and ($b.stacks | get -o $first) != null { $first } else { null }
}
def put [c: record]: record -> record { let b = $in; $b | update cards ($b.cards | upsert ($c.id | into string) $c) }
def card [id]: record -> any { $in.cards | get -o ($id | into string) }
# What a stack lists: a document, or a thread's card, the card itself in both
# its thread and the stack (n3 #5123, the design's document 3233).
export def item [id]: record -> any { let b = $in; let k = $id | into string; $b.clips | get -o $k | default ($b.cards | get -o $k) }
def thread-of [c: record]: nothing -> string { if $c.re == "" { $c.id | into string } else { $c.re } }

# How a file's diff stands: viewed or not, open or collapsed. A mark holds
# only for the text it was made on, so a diff a push changed is open and not
# viewed again.
export def mark []: record -> record<hash: any, viewed: bool, open: bool> {
  let c = $in
  let fresh = {hash: $c.hash? viewed: false open: true}
  if $c.mark? != null and $c.mark.hash == $c.hash? { $c.mark } else { $fresh }
}

# Both texts of the file a document is the diff of, or null where the board has
# none for the document's text as it is now.
export def sides []: record -> any { let c = $in; if $c.sides? != null and $c.sides.hash == $c.hash? { $c.sides } else { null } }

# A thread's list, its items as the fold keeps them, its first card among
# them: its cards, what it was forked from, and what was added to it, less
# what was dropped (n3 #7081).
export def listed [b: record, q: record]: nothing -> list {
  let ids = $q.clips? | default [] | each { into string }
  if ($ids | is-empty) { return [] }
  let cs = $b.cards | select -o ...$ids | values
  # a document or a stack in a thread is no card, so it comes from its own
  if (null not-in $cs) { return $cs }
  $cs | zip $ids | each {|p| $p.0 | default ($b.clips | get -o $p.1) | default ($b.stacks | get -o $p.1 | if $in == null { null } else { insert kind stack }) } | compact
}
# What a conversation is about: the document or card focus names in a stack,
# or the stack. The Shared stack is kept as a thread whose first card only
# names it, so words with no share picked are about nothing in it (n3 #9824).
def about-of [b: record, focus: string]: nothing -> list {
  let p = $focus | parse -r '^/(?<s>\d+)(?:/(?<i>\d+))?' | get 0? | default {s: "" i: ""}
  let shared = $p.s != "" and $p.s == ($b.shared? | default "" | into string)
  let s = if $shared { $b.cards | get -o $p.s } else { $b.stacks | get -o $p.s }
  let i = $p.i | default "" | if $in == "" { null } else { into int }
  if $s == null { [] } else if $i in $s.clips { [$i] } else if $shared { [] } else { [$s.id] }
}
# What a new thread starts with, before its first card: a fork's copy of the
# list it was forked from, up to the card or document picked (n3 #3073). The
# list is the stack's or thread's it was picked in, or else the card's own
# thread's, less its fold, which is rewritten as that thread goes on. An
# annotation's from is only what it marks.
def copied [b: record, q: record]: nothing -> list {
  if $q.from? == null or $q.diff != "" { return [] }
  let i = $q.from | into int
  let src = $b.cards | get -o ($i | into string)
  let at = $q.focus | parse -r '^/(?<n>\d+)' | get 0?.n | default ""
  let lists = [($b.stacks | get -o $at) ($b.cards | get -o $at) (if $src == null { null } else { $b.cards | get -o (thread-of $src) })] | compact | each {|l| $l.clips? | default [] | each { into int } | where $it != $l.fold?.clip? }
  let has = $lists | where {|l| $i in $l } | get 0?
  if $has != null { $has | take until {|x| $x == $i } | append $i } else if $src != null { $lists | last | append $i } else { [$i] }
}
# A thread's own cards after its first, for its turns and its lane.
export def own [b: record, q: record]: nothing -> list { let t = $q.id | into string; listed $b $q | where {|c| $c.re? == $t } }
# A card or document put in a thread's list at its place by number, after the
# thread's first card, so a moved card sits among the thread's cards in the
# order they were sent.
def by-number [l: list, i: int, first: int]: nothing -> list { let l = $l | each { into int } | where $it != $i; let own = $l | take until {|x| $x == $first } | length; let at = $l | enumerate | where {|e| $e.index > $own and $e.item > $i } | get 0?.index | default ($l | length); $l | insert $at $i }
# A folded thread's fold put in its place in the thread's list, after the last
# card it folds.
def fold-in []: record -> record {
  let q = $in
  let i = $q.fold?.clip?
  if $i == null { return $q }
  let l = $q.clips | where $it != $i
  let last = $l | enumerate | where {|e| $e.item <= $q.fold.upto } | last | default {index: -1}
  let at = $l | enumerate | where item == $q.fold.upto | get 0? | default $last | get index
  $q | update clips ($l | insert ($at + 1) $i)
}
def arrive [t: string, i: int]: record -> record { let b = $in; let q = $b | card $t; if $q == null { $b } else { $b | put ($q | upsert clips ($q.clips? | default [] | append $i | uniq)) } }

# What one list does on an add or a drop, for a stack and a thread alike:
# a dropped item keeps its place, for an undo to put it back (n3 #2873).
def list-update [l: record, clips: list]: nothing -> record {
  let clips = $clips | each { into int }
  $l | update clips $clips | upsert dropped ($l.dropped? | default [] | where $it not-in $clips)
}
def list-drop [l: record, k: int, undo: bool]: nothing -> any {
  let clips = $l.clips? | default [] | each { into int }
  if $undo {
    if $k in $clips { return null }
    let i = [($l.places? | default {} | get -o ($k | into string) | default ($clips | length)) ($clips | length)] | math min
    return ($l | upsert clips ($clips | insert $i $k) | upsert dropped ($l.dropped? | default [] | where $it != $k))
  }
  if $k not-in $clips { return null }
  let i = $clips | enumerate | where item == $k | get 0.index
  $l | upsert clips ($clips | where $it != $k) | upsert dropped ($l.dropped? | default [] | append $k | uniq) | upsert places ($l.places? | default {} | upsert ($k | into string) $i)
}

# The stacks a thread is in, as s<n>.
export def stacks-of [b: record, q: record, --depth: int = 0]: nothing -> list {
  # An old request's page counts its stack only when it was sent from that
  # stack's own column. From a thread's column it was N, which joins no
  # stack (n3 #1404).
  let col = $q.page? | default "" | parse -r '[?&]column=(?<c>s?\d+)' | get 0?.c
  let sn = $q.page? | default "" | parse -r '^/stacks/(?<n>\d+)/' | get 0?.n
  let page = if $sn != null and ($col == null or $col == $"s($sn)") { $sn } else { null }
  # A new thread joins the stack it was forked from. One started with N
  # only notes what had focus (n3 #1392).
  let about = if ($q.about? | default false) and $q.focus_doc? != null { [$q.focus_doc] } else { [] }
  let own = [$page] | compact | append $about | append ($q.stacks? | default [])
  let src = if $depth > 3 or $q.from? == null { null } else { $b.cards | get -o ($q.from | into string) }
  let root = if $src == null { null } else if $src.re == "" { $src } else { $b.cards | get -o $src.re }
  let inherited = if $root == null { [] } else { stacks-of $b $root --depth ($depth + 1) | each { str replace -r '^s' '' } }
  let out = $q.out? | default []
  $own | append $inherited | uniq | where $it not-in $out | each {|s| $"s($s)" }
}

# Anything new in a thread or stack brings it back to the board, stashed
# or cleared, and a stash with a set end ends early (n3 #5852). The route
# that writes a frame marks it wake when it is new: a request, a follow-up or
# an answer, a card from the clanker, a document, or an edit. Finishing a clear
# isn't new, neither the board's "Clear if settled." nor the settled card
# that answers it; nor is upkeep, a card's steps ticked (n3.card) or a
# rewrite marked still. Frames from before the mark change nothing, so the
# rule holds from when it began, and the board's past stays as it was.
def woke [m: record]: nothing -> bool { $m.wake? | default false }
def wake [k: string]: record -> record {
  let b = $in | upsert tags {|x| $x.tags? | default {} | if ($in | get -o $k) == null { $in } else { update $k { where $it not-in [stashed cleared] } } } | upsert holds {|x| $x.holds? | default {} | reject -o $k }
  let c = $b | card $k
  if $c == null or not $c.cleared { $b } else { $b | put ($c | update cleared false) }
}
# A thread stashed or cleared with every stack it is in stays hidden with
# them (columns.nu's thread-tags), so those come back too.
def wake-thread [t: string]: record -> record {
  let b = $in | wake $t
  let stacks = stacks-of $b ($b | card $t)
  let hid = [stashed cleared] | any {|g| ($stacks | is-not-empty) and ($stacks | all {|d| $g in ($b.tags? | default {} | get -o $d | default []) }) }
  if $hid { $stacks | reduce --fold $b {|d, acc| $acc | wake $d } } else { $b }
}

# A document's thread joins the stack the document is put in, however it got there,
# unless the thread was taken out of it (n3 #1538, #1664).
def join-sources [k: string, ids: list]: record -> record {
  let b = $in
  $ids | reduce --fold $b {|i, acc|
    # A card's thread is the one it is in.
    let x = $acc | item $i
    let src = if $x == null { null } else if $x.kind? == null { $x.source? } else if $x.re == "" { $x.id } else { $x.re }
    let t = if $src == null { null } else { $acc | card $src }
    if $t == null or $k in ($t.out? | default []) { $acc } else { $acc | put ($t | upsert stacks ($t.stacks? | default [] | append $k | uniq)) }
  }
}

# A request's first word before a colon is a tag (n3 #3310), but not a URL's
# scheme or a time, and not stashed or cleared, which do more than tag.
export def word [text: string]: nothing -> any {
  let w = $text | parse -r '^(?<w>[A-Za-z][A-Za-z0-9_-]{0,23}):(?:\s|$)' | get 0?.w
  if $w == null { return null }
  let w = $w | str downcase
  if $w in [stashed cleared] { null } else { $w }
}

export def step [f: record]: record -> record {
  let b = $in
  let m = $f.meta? | default {}
  let new = {|kind, re| {id: ($b.n + 1) frame: ($f.id? | default "") kind: $kind re: ($re | default "" | into string) text: ($m.text? | default "") type: ($m.type? | default "") at: ($m.at? | default "") status: ($m.status? | default "") steps: ($m.steps? | default []) choices: ($m.choices? | default []) answer: "" cleared: false page: ($m.page? | default "") images: ($m.images? | default []) cover: ($m.cover? | default "") from: ($m.from? | default null) diff: ($m.diff? | default "") focus: ($m.focus? | default "") about: ($m.about? | default false) focus_doc: (focus-stack $b ($m.focus? | default "")) ua: ($m.ua? | default "")} }
  match $f.topic {
    # A follow-up to a thread that doesn't exist is ignored, as /design's
    # made-up cards send them (n3 #806). A follow-up or a response sent to a
    # card goes to the card's thread now, which changes when the card moves
    # (n3 #2921).
    "n3.request" => {
      if $m.re? == null {
        let w = word ($m.text? | default "")
        let q = do $new request null
        let about = if ($m.on? | default false) { about-of $b $q.focus } else { [] }
        let b = $b | update n { $in + 1 } | put ($q | insert clips [...$about ...(copied $b $q) $q.id])
        let b = if (woke $m) { $b | wake-thread ($b.n | into string) } else { $b }
        return (if $w == null { $b } else { $b | upsert tags {|x| $x.tags? | default {} | upsert ($b.n | into string) [$w] } })
      }
      let r = $b | card $m.re
      if $r == null { return $b }
      let b = $b | update n { $in + 1 } | put (do $new request (thread-of $r)) | arrive (thread-of $r) ($b.n + 1)
      if (woke $m) { $b | wake-thread (thread-of $r) } else { $b }
    }
    "n3.respond" => {
      let r = $b | card $m.task
      if $r == null { return $b }
      let m = $m | update task (thread-of $r)
      # An answer, an ask or a snooze closes the thread's cards still in
      # flight.
      let b = if ($m.status? | default "") == "in-flight" { $b } else {
        own $b ($b | card $m.task) | where status == "in-flight" | reduce --fold $b {|c, acc| $acc | put ($c | update status done) }
      }
      let b = $b | update n { $in + 1 } | put (do $new response $m.task) | arrive $m.task ($b.n + 1)
      if (woke $m) { $b | wake-thread $m.task } else { $b }
    }
    "n3.card" => {
      let c = $b | card $m.id
      if $c == null { return $b }
      let set = $m | select -o text status steps | transpose k v | where v != null
      if ($set | is-empty) { return $b }
      $b | put ($c | merge ($set | transpose -rd))
    }
    "n3.share" => {
      let root = $b.shared? | default "" | into string
      let have = $root != "" and ($b | card $root) != null
      let b = if $have { $b } else { $b | update n { $in + 1 } | put (do $new request null | merge {text: "Shared" shared: true images: [] clips: [($b.n + 1)]}) | upsert shared ($b.n + 1 | into string) }
      let r = $b | card $b.shared
      let b = $b | put ($r | update cleared false) | update n { $in + 1 } | put (do $new request $b.shared | update id ($b.n + 1) | insert share true) | arrive $b.shared ($b.n + 1)
      if (woke $m) { $b | wake-thread ($b.shared | into string) } else { $b }
    }
    # A fork is a request with no words yet, and nothing for the clanker.
    "n3.fork" => { $b | step {topic: "n3.request" id: ($f.id? | default "") meta: ($m | reject -o re text | insert about true)} }
    "n3.answer" => { let c = $b | card $m.card; if $c == null or $c.answer != "" { return $b }; $b | put ($c | update answer $m.answer | upsert answer_images ($m.images? | default []) | upsert answer_ua ($m.ua? | default "") | upsert answered_at ($m.at? | default $c.at)) | if (woke $m) { wake-thread (thread-of $c) } else { $in } }
    "n3.clear" => { let c = $b | card $m.task; if $c == null { return $b }; $b | put ($c | update cleared (not ($m.undo? | default false))) }
    # An older first fold came with an empty stack, and its document next.
    "n3.fold" => {
      let c = $b | card $m.task
      if $c == null or $c.re != "" { return $b }
      let s = $b.stacks | get -o ($m.stack? | default "" | into string)
      let b = if $s == null { $b } else { $b | update stacks { reject ($s.id | into string) } | update names { reject -o ($s.name | str downcase) } }
      $b | put ($c | upsert fold {clip: ($m.clip? | default $c.fold?.clip?) upto: ($m.upto | into int)} | fold-in)
    }
    "n3.move" => {
      let c = $b | card $m.card
      let to = $b | card $m.to
      if $c == null or $to == null { return $b }
      let from = thread-of $c
      let to = thread-of $to
      if $from == $to { return $b }
      # The card leaves its thread's list for the other's, among its cards
      # by number (n3 #7081).
      let src = $b | card $from
      let dst = $b | card $to
      if $c.re != "" {
        let b = $b | put ($c | update re $to) | put ($src | upsert clips ($src.clips? | default [] | where $it != $c.id) | upsert dropped ($src.dropped? | default [] | where $it != $c.id))
        return ($b | put ($dst | upsert clips (by-number ($dst.clips? | default []) $c.id $dst.id) | fold-in))
      }
      # A first card takes its whole thread: its list, less what a fork
      # copied and its fold, with what was dropped from it, joins the other's.
      let b = $b.cards | values | where {|x| (thread-of $x) == $from } | reduce --fold $b {|x, acc| $acc | put ($x | update re $to) }
      let list = $src.clips? | default [] | skip until {|i| $i == $c.id } | where $it != $src.fold?.clip? | reduce --fold ($dst.clips? | default []) {|i, acc| by-number $acc $i $dst.id }
      let b = $b | put ($b | card $from | upsert clips [] | upsert dropped [])
      $b | put ($dst | upsert clips $list | upsert dropped ($dst.dropped? | default [] | append ($src.dropped? | default []) | uniq) | upsert stacks ($dst.stacks? | default [] | append ($c.stacks? | default []) | uniq) | fold-in)
    }
    "n3.task" => {
      let c = $b | card $m.task
      let s = $m.stack? | default "" | into string | str replace -r '^s' ''
      if $c == null or $s == "" { return $b }
      # A thread taken out of a stack stays out of it, even the one it was
      # sent from (n3 #843). Put back in, it is in again.
      let have = $c.stacks? | default []
      let out = $c.out? | default []
      if ($m.out? | default false) { $b | put ($c | upsert stacks ($have | where $it != $s) | upsert out ($out | append $s | uniq)) } else { $b | put ($c | upsert stacks ($have | append $s | uniq) | upsert out ($out | where $it != $s)) }
    }
    "n3.clip" => {
      let id = $b.n + 1
      let b = $b | update n $id | update clips { upsert ($id | into string) {id: $id frame: ($f.id? | default "") type: ($m.type? | default "Markdown") hash: $f.hash at: ($m.at? | default "") source: ($m.source? | default null) versions: [{hash: $f.hash at: ($m.at? | default "") source: ($m.source? | default null)}]} }
      let s = $b.stacks | get -o ($m.stack? | default "" | into string)
      if $s == null {
        # the document of an older first fold, whose frame came before it
        let q = if $m.source? == null { null } else { $b | card $m.source }
        return (if $q.fold? != null and $q.fold.clip == null { $b | put ($q | update fold { update clip $id } | fold-in) } else { $b })
      }
      $b | put-stack ($s | update clips { append $id } | update at ($m.at? | default $s.at)) | join-sources ($s.id | into string) [$id] | if (woke $m) { wake $"s($s.id)" } else { $in }
    }
    "n3.clip.update" => {
      let k = $m.id | into string
      let c = $b.clips | get -o $k
      if $c == null { return $b }
      # Every version stays, oldest first, so the document can be stepped back
      # through (n3 #1108).
      let v = {hash: $f.hash at: ($m.at? | default $c.at) source: ($m.source? | default null)}
      # A rewrite may change the document's type, as from Markdown to
      # html (n3 #5128). One that changes only the type makes no version.
      let vs = $c.versions? | default [] | if $m.type? != null and $f.hash != null and $f.hash == $c.hash { $in } else { $in | append $v }
      let b = $b | update clips { upsert $k ($c | merge {type: ($m.type? | default $c.type) hash: $f.hash at: ($m.at? | default $c.at) source: ($m.source? | default ($c.source? | default null)) versions: $vs}) }
      # The stacks holding the document count as changed too, unless the rewrite
      # was upkeep (n3 #4081).
      if ($m.still? | default false) { return $b }
      $b.stacks | values | where {|s| $c.id in $s.clips } | reduce --fold $b {|s, acc| $acc | put-stack ($s | update at ($m.at? | default $s.at)) | if (woke $m) { wake $"s($s.id)" } else { $in } }
    }
    # One frame switches every view of the document, as one tag does.
    "n3.render" => {
      let k = $m.clip? | default "" | into string
      let c = $b.clips | get -o $k
      if $c == null { return $b }
      let r = $m.render? | default "" | into string | str trim
      $b | update clips { upsert $k (if $r == "" { $c | reject -o render } else { $c | upsert render $r }) }
    }
    "n3.viewed" => {
      let k = $m.clip? | default "" | into string
      let c = $b.clips | get -o $k
      if $c == null or $m.hash? != $c.hash { return $b }
      $b | update clips { upsert $k ($c | upsert mark ($c | mark | merge ([viewed open] | where {|x| ($m | get -o $x) != null } | reduce --fold {} {|x, acc| $acc | insert $x ($m | get $x) }))) }
    }
    "n3.sides" => {
      let k = $m.clip | into string
      if ($b.clips | get -o $k) == null { $b } else { $b | update clips { update $k { upsert sides {hash: $m.hash? path: $m.path cas: $f.hash} } } }
    }
    "n3.stack" => {
      let name = $m.name? | default "" | str trim
      if $name == "" { return $b }
      let clips = $m.clips? | default [] | each { into int } | where {|i| ($b | item $i) != null }
      let same = $b | named $name
      if $same != null {
        let added = $clips | where $it not-in $same.clips
        let b = $b | put-stack ($same | update clips { append $clips | uniq } | update at ($m.at? | default $same.at)) | join-sources ($same.id | into string) $added
        return (if (woke $m) and ($added | is-not-empty) { $b | wake $"s($same.id)" } else { $b })
      }
      let id = $b.n + 1
      # of: {diff: [a, b]} is a projected stack, drawn as two others
      # compared (n3 #2669).
      let b = $b | update n $id | put-stack ({id: $id frame: ($f.id? | default "") name: $name clips: $clips at: ($m.at? | default "")} | if $m.of? != null { insert of $m.of } else { $in }) | join-sources ($id | into string) $clips
      let t = if $m.task? == null { null } else { $b | card $m.task }
      if $t == null { $b } else { $b | put ($t | upsert stacks (($t.stacks? | default []) | append ($id | into string) | uniq)) }
    }
    "n3.brand" => {
      let was = $b.brand | default {}
      let named = if $was.name? == null { {} } else { {name: $was.name} }
      let next = if ($m.reset? | default false) { $named } else if $m.name? != null { $was | upsert name $m.name } else { $named | merge ($m | select hue chroma css) }
      $b | update brand (if ($next | is-empty) { null } else { $next })
    }
    # A thread's name (n3 #1365). The namer actor writes it, and the newest
    # wins, but never over one the person typed.
    "n3.title" => {
      if ($b | card $m.task) == null or ($m.name? | default "" | str trim) == "" { return $b }
      if not ($m.typed? | default false) and ($m.task | into string) in ($b.typed? | default []) { return $b }
      $b | upsert titles {|x| $x.titles? | default {} | upsert ($m.task | into string) ($m.name | str trim) } | if ($m.typed? | default false) { upsert typed {|x| $x.typed? | default [] | append ($m.task | into string) | uniq } } else { $in }
    }
    # Stashed and cleared are tags like any other (n3 #541). A stash can say
    # what ends it (n3 #531): until, a time in ms; after, a thread finishing;
    # note, in words. The stash actor (actors/stash.nu) ends it with a
    # "stashed off" frame.
    "n3.tag" => {
      let k = $m.target? | default "" | into string
      let tag = $m.tag? | default "" | str trim | str downcase
      if $k == "" or $tag == "" { return $b }
      # A tag on a thread or stack that doesn't exist is ignored (n3 #806).
      if ($k | str starts-with "s") { if ($b.stacks | get -o ($k | str substring 1..)) == null { return $b } } else if ($b | card $k) == null { return $b }
      let on = $m.on? | default true
      let now = $b.tags? | default {} | get -o $k | default [] | where $it != $tag
      let b = $b | upsert tags {|x| $x.tags? | default {} | upsert $k (if $on { $now | append $tag } else { $now }) }
      if $tag != "stashed" { return $b }
      let until = $m.until? | default "" | into string
      let after = $m.after? | default "" | into string
      if $on and ($until != "" or $after != "") {
        # The board keeps only the words; the stash actor keeps when the stash
        # ends (n3 #802).
        $b | upsert holds {|x| $x.holds? | default {} | upsert $k {note: ($m.note? | default "")} }
      } else {
        $b | upsert holds {|x| $x.holds? | default {} | reject -o $k }
      }
    }
    "n3.stack.update" => {
      let s = $b.stacks | get -o ($m.id | into string)
      # A thread's list changes as a stack's does (n3 #7081). A thread's
      # name is its title, which n3.title writes.
      if $s == null {
        let q = $b | card $m.id
        if $q == null or $q.re != "" or $m.clips? == null { return $b }
        let clips = $m.clips | each { into int } | where {|i| $i in ($q.clips? | default []) or ($b | item $i) != null }
        # A frame from before a thread's first card was in its list names
        # what comes after it.
        let clips = if $q.id in $clips { $clips } else { $q.clips? | default [] | take until {|i| $i == $q.id } | append $q.id | append $clips | uniq }
        let added = $clips | where $it not-in ($q.clips? | default [])
        let b = $b | put (list-update $q $clips | fold-in)
        return (if (woke $m) and ($added | is-not-empty) { $b | wake-thread ($q.id | into string) } else { $b })
      }
      let s = $s | merge ([name clips] | where {|k| ($m | get -o $k) != null } | reduce --fold {} {|k, acc| $acc | insert $k ($m | get $k) }) | update at ($m.at? | default $s.at)
      let names = $b.names | transpose k v | where v != $s.id | reduce --fold {} {|r, acc| $acc | insert $r.k $r.v }
      # A dropped document put back is no longer dropped (n3 #1326).
      let was = $b.stacks | get ($m.id | into string) | get clips | each { into int }
      let s = $s | update clips { each { into int } }
      let added = $s.clips | where $it not-in $was
      let b = $b | update names $names | put-stack (list-update $s $s.clips) | join-sources ($s.id | into string) $added
      if (woke $m) and ($added | is-not-empty) { $b | wake $"s($s.id)" } else { $b }
    }
    # A drop takes one document or card out of a stack's or a thread's list
    # (n3 #7081), and its undo (n3 #2873) puts it back where it was. A
    # thread's first card goes with its thread.
    "n3.stack.drop" => {
      let s = $b.stacks | get -o ($m.id | into string)
      let q = if $s == null { $b | card $m.id } else { null }
      if $s == null and ($q == null or $q.re != "" or $q.id == ($m.clip | into int)) { return $b }
      let l = list-drop ($s | default $q) ($m.clip | into int) ($m.undo? | default false)
      if $l == null { $b } else if $s != null { $b | put-stack ($l | update at ($m.at? | default $s.at)) } else { $b | put ($l | fold-in) }
    }
    # A bookmark puts the document itself, not a copy, at the top of the Bookmarks
    # stack (n3 #4134). A thread's card goes in as itself too, as Add to
    # puts one in a stack (n3 #5123, #5757).
    "n3.bookmark" => {
      let k = $m.clip? | default 0 | into int
      if ($b | item $k) == null { return $b }
      let s = $b | named Bookmarks
      if $s == null { return ($b | step {topic: "n3.stack" meta: {name: Bookmarks clips: [$k] at: $m.at? wake: (woke $m)}}) }
      $b | step {topic: "n3.stack.update" meta: {id: $s.id clips: ([$k] | append ($s.clips | each { into int } | where $it != $k)) at: $m.at? wake: (woke $m)}}
    }
    _ => $b
  }
}

# A thread's turns (n3 #6731). Each starts with a card of the person's: the
# request, a follow-up, or what they picked or typed on an ask. It holds the
# clanker's cards after that, up to the person's next. A fork's first card
# holds no words: it starts none when the person's words come next, and
# does when the clanker answered the fork itself. A turn is {at}: the card
# it starts with, or for an answer, the ask it answers.
export def turns [q: record, rs: list]: nothing -> list {
  let cs = [$q] | append $rs | sort-by id
  let wordless = $q.text == "" and $q.from? != null and ($cs | get 1?.kind?) == request
  # A document added to the thread is no turn of anyone's (n3 #7081).
  $cs | where {|c|
    if $c.kind? == request { not ($wordless and $c.id == $q.id) } else { ($c.choices? | default [] | is-not-empty) and ($c.answer? | default "") != "" }
  } | each {|c| {at: $c.id} }
}

# How many of a thread's latest turns stay out of its fold (n3 #5091).
export const OPEN_TURNS = 2

# Where a fold of the thread ends now: the last card before its latest two
# turns. A turn that starts with an answer keeps the ask it answers, drawn
# with the answer under it. A thread folds from its fourth turn, so this is
# null before then.
export def fold-upto [q: record, rs: list]: nothing -> any {
  let ts = turns $q $rs
  if ($ts | length) < $OPEN_TURNS + 2 { return null }
  [$q] | append $rs | where id < ($ts | last $OPEN_TURNS | first | get at) | get id | math max
}

# Each thread's lane: needs (an ask not answered), finished, snoozed or
# moving. cards is what it lists, and responses its own cards after its
# first, which alone give its lane. A folded thread carries its fold, {clip,
# upto}, clip its document, among its cards (n3 #6731).
# --only: the threads to give, by id, when a page draws a few of them.
export def tasks [--only: list<string>]: record -> list {
  let b = $in
  let qs = if $only == null { $b.cards | values | where kind == request and re == "" } else { $b.cards | select -o ...$only | values | compact | where kind == request and re == "" }
  $qs | each {|q|
    let cs = listed $b $q
    let rs = own $b $q
    let last = $rs | last
    let asleep = ($q.id | into string) in ($b.holds? | default {})
    # A fork nobody has written in yet waits on no one. Nor does the Shared
    # stack, which has a lane of its own that the next thing for you passes
    # by.
    let lane = if ($q.shared? | default false) { "shared" } else if ($last == null and $q.text == "") { "finished" } else if $last == null { "moving" } else if ($last.choices | is-not-empty) and $last.answer == "" { "needs" } else if $last.kind == response and $last.status in ["done" "" "settled"] and ($last.choices | is-empty) { "finished" } else if $last.kind == response and $last.status == snoozed { "snoozed" } else { "moving" }
    let fold = if $q.fold?.clip? == null { null } else { $q.fold }
    {request: $q cards: $cs responses: $rs lane: (if $asleep { "snoozed" } else { $lane }) ask_lane: $lane asleep: $asleep fold: $fold}
  }
}

# The topics whose frames change the board. The others under n3. are asks,
# notes between its parts, and what the pull request service keeps.
export def takes [topic: string]: nothing -> bool {
  ($topic | str starts-with "n3.") and $topic not-in [n3.cols n3.found n3.upload n3.title.want n3.tags.want n3.telemetry n3.repo n3.rows] and not ($topic | str starts-with "n3.pr.")
}

# The board's snapshot (actors/keep.nu), which the actors that fold the store
# start from, reading only the events after it. It is in the local folder the
# board's starter names in N3_LOCAL (clanker start names this host's), in a
# file named for the store's first frame. A copy of a store shares that frame,
# and starts with the actors its original registered, so the folder is read
# from the server's environment as an actor starts: filled in when it was
# registered, it would have the copy save over its original's. A board
# started without N3_LOCAL has none.
export def snapshot []: nothing -> any {
  if ($env.N3_LOCAL? | is-empty) { null } else { try { $env.N3_LOCAL | path join snapshot $"(.cat --limit 1 | get 0.id).db" } catch { null } }
}
const SELF = path self
export def version []: nothing -> string { open --raw $SELF | hash md5 }
# The fold in the snapshot and the frame it ends at, or null when there is
# none, it was folded by another fold.nu, or its frame isn't in this store.
export def kept []: nothing -> any {
  try { let k = open (snapshot) | query db "SELECT at, b, fold FROM n3_board" | get 0; if $k.fold != (version) { null } else { .get $k.at | ignore; {at: $k.at b: ($k.b | from json)} } } catch { null }
}
# A hash of the fingerprints a database's columns are drawn and indexed at,
# or null while any is not indexed as drawn.
export def agreed []: any -> any {
  let db = $in
  let of = {|t| $db | query db $"SELECT id, print FROM ($t) ORDER BY id" | to json -r | hash md5 }
  let drawn = do $of n3_cols
  if $drawn == (do $of n3_found) { $drawn } else { null }
}

# The keep actor keeps its fold in n3_board, as of a frame (n3 #2824), so
# this folds only the frames after that one. Before the actor has one, it
# folds the whole store.
export def board []: nothing -> record {
  let r = try { stor open | query db "select at, b from n3_board" | get 0? } catch { null }
  if $r == null { return (.cat | reduce --fold (empty) {|f, b| $b | step $f }) }
  .cat --after $r.at | reduce --fold ($r.b | from json) {|f, b| $b | step $f }
}

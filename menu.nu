# The board's Actions menu (Cmd+U, n2 #11996), drawn here. The page posts
# what is picked and what is typed to /menu/<view>, and the view's stream
# patches the rows in (serve.nu). The page keeps no rows of its own: each row
# names, in data-do, the control of the page it works, and carries what that
# control sends; a row marked data-typed sends what is in the box too.
#
# What you type is a note: alone, the first row sends it; on a choice, it
# goes with the choice. With no ask, it searches the rows. The menu's modes
# list one action's choices (pick), a file's few actions (file), the board's
# filter (filter), the stacks (find) and the changes made on the board's pages
# (recent).
use acts.nu
use fold.nu

# The keys of the rows the board has a key for, as niri.html's ACTIONS
# names them, shown at the row's right, as Figma's menu does (n2 #12875).
const KEYS = {"Tag…": "T" "Wake": "W" "Clear thread": "C" "Clear stack": "C" "Stash thread": "S" "Stash stack": "S"
  "Version before": "[" "Version after": "]" "New thread": "N" "Find stack…": "/" "Recent…": "R" "Keyboard shortcuts": "?"}

def esc []: any -> string { into string | str replace -a '&' '&amp;' | str replace -a '<' '&lt;' | str replace -a '>' '&gt;' | str replace -a '"' '&quot;' }

# What the page posts: the column you're on and the card or document picked in
# it, what is typed, and the mode with the action it picks for.
export def state [m: record]: nothing -> record {
  let str = {|k| $m | get -o $k | default "" | into string }
  {target: (do $str target) item: (do $str item) card: (do $str card) words: (do $str words | str trim) mode: (do $str mode)
   pick: (do $str pick) of: (do $str of) f: ($m.f? | default null) proof: ($m.proof? | default false) seq: ($m.seq? | default 0 | into int)}
}

# The menu's heading and rows, {head, rows}, each the element the stream
# puts in place of the page's.
# x holds what the server reads beyond the board: recent, find, cols and
# names, each a closure. proof is the proofread edit so far, when Proofread
# was picked: {edit, done}.
export def draw [b: record, s: record, x: record, proof?: record]: nothing -> record {
  let p = if $s.target == "" { null } else { acts place $b $s.target (if $s.item == "" { null } else { $s.item }) }
  let m = if $proof != null { proofread $s $proof } else { match $s.mode {
    "pick" => { pick $b $s $p $x }
    "file" => { file $b $s }
    "filter" => { filter $b $s $x }
    "recent" => { recent $b $s $x }
    "find" => { find $b $s $x }
    _ => { actions $b $s $p }
  } }
  let rows = $m.rows | enumerate | each {|e| row $e.item ($e.index == $m.sel) } | str join
  {head: (if ($m.head? | default "") == "" { '<p id="menu-head" hidden></p>' } else { $'<p id="menu-head">($m.head | esc)</p>' })
   rows: $'<div id="menu-rows" class="choices" role="listbox" data-seq="($s.seq)">($rows)</div>'}
}

def row [r: record, picked: bool]: nothing -> string {
  if ($r.head? | default "") != "" { return $'<p class="menu-head">($r.head | esc)</p>' }
  if ($r.line? | default false) { return "<hr>" }
  let data = $r.data? | default {} | items {|k, v| if $v == null { "" } else { $' data-($k)="(if ($v | describe | str starts-with "record") { $v | to json -r } else { $v } | esc)"' } } | str join
  let attrs = (if $r.do? == null { "" } else { $' data-do="($r.do)"' }) + (if ($r.keep? | default false) { " data-keep" } else { "" }) + (if ($r.typed? | default false) { " data-typed" } else { "" }) + $data
  let text = if ($r.note? | default "") == "" { $r.label | esc } else { $'<span class="lbl">($r.label | esc)<small>($r.note | esc)</small></span>' }
  let ks = [$r.key? (if $picked { "↵" })] | compact
  let keys = if ($ks | is-empty) { "" } else { $"<span>($ks | each {|k| $'<kbd>($k | esc)</kbd>' } | str join)</span>" }
  $'<button type="button" class="(if $picked { "choice picked" } else { "choice" })" role="option"($attrs)>($text)($keys)</button>'
}

def hit [t: string, l: string]: nothing -> bool { $t != "" and ($l | str downcase | str contains ($t | str downcase)) }
def first-run [rows: list]: nothing -> int { $rows | enumerate | where {|e| $e.item.do? != null } | get 0?.index | default 0 }

# Proofread (n3 #1414): your words go to the proofread action, and its edit
# streams into the menu. Enter puts the edit in the box in place of yours,
# and Keep mine leaves yours.
def proofread [s: record, proof: record]: nothing -> record {
  let edit = if $proof.edit == "" { "…" } else { $proof.edit }
  let take = {label: $edit do: put keep: true data: {put: (if $proof.done { $proof.edit })}}
  {rows: [{head: (if $proof.done { "Proofread" } else { "Proofreading…" })} $take {label: "Keep mine" do: unproof keep: true}] sel: 1}
}

# Move to…, Add to…, Tag…, Sleep… and Rename… (n3 #5757) each list the
# server's rows to pick from, or take the words typed: the same rows the
# iPhone's sheet shows (acts.nu). What you type narrows the rows, and where
# words of your own do something, a row sends them.
def pick [b: record, s: record, p: any, x: record]: nothing -> record {
  if $p == null { return {rows: [{head: "Nothing to pick"}] sel: 0} }
  let item = if $s.of == item { $s.item } else { "" }
  # S opens Stash and the sleep times as a list (n3 #5542), whatever the
  # column's rows are.
  let r = acts list $b $s.target (if $item == "" { null } else { $item }) | where {|r| $r.name == $s.pick and $r.of == $s.of } | get 0?
    | default (if $s.pick == sleep { {name: sleep label: "Sleep…" of: stack pick: list} })
  if $r == null { return {rows: [{head: "Nothing to pick"}] sel: 0} }
  let t = $s.words
  let is_stack = $p.kind == stack
  let what = if $item != "" { $"(if $is_stack { 'document' } else { 'card' }) #($item)" } else if $is_stack { $"stack ($p.name)" | str trim } else { $"thread #($s.target)" }
  let whole = if $is_stack and $item == "" { $p.name } else { $what }
  let head = match $r.name {
    "move" => $"Move ($whole) to a (if $is_stack { 'stack' } else { 'thread' })"
    "add" => $"Add ($whole) to a stack"
    "tag" => $"Tag (if $is_stack { 'stack' } else { $what })"
    "rename" => $"Rename ($what)"
    "sleep" => $"(if $is_stack or $p.lane == moving { 'Stash' } else { 'Stash or sleep' }) ($what)"
    _ => ($r.label | str replace -r '…$' '')
  }
  let body = {target: $s.target} | merge (if $r.of == item { {item: $item} } else { {} })
  let picks = if $r.pick == words { [] } else { acts picks $b $r.name $s.target (if $item == "" { null } else { $item }) --recent {|| do $x.recent $b } }
  let say = $r.say? | default ""
  let own = if $say != "" and $t != "" and $t != ($r.value? | default "") and not ($picks | any {|c| ($c.to? | default "") == ($t | str downcase) }) {
    [{label: ($r.say | str replace "%" ($t | acts cut)) do: act typed: true data: {name: $r.name body: $body}}]
  } else { [] }
  let rows = if $r.pick == words { $own } else {
    $own | append ($picks | where {|c| $t == "" or (hit $t $c.label) } | each {|c| pick-row $r.name $body $c })
  }
  let rows = if ($rows | is-not-empty) { $rows } else { [{head: (if $t != "" { "Nothing matches" } else if $r.pick == words { "Type the new name" } else { "Nothing to pick" })}] }
  {rows: $rows sel: (first-run $rows) head: $head}
}

# A row to pick from (acts picks), and what it sends.
def pick-row [name: string, body: record, c: record]: nothing -> record {
  {label: $c.label note: ($c.note? | default "") do: (if ($c.off? | default false) { null } else { "act" })
   data: {name: $name body: ($body | merge ({to: $c.to? on: $c.on? after: $c.after?} | compact)) sleep: $c.sleep?}}
}

# The dots on a file's diff open these under them (n3 #2674): what is done to
# the file at once, then the renders it offers, with no box to type in.
def file [b: record, s: record]: nothing -> record {
  let own = item-rows (acts list $b $s.target $s.item) $s | where name in [annotate copy fork bookmark]
  let renders = acts picks $b render $s.target $s.item | each {|c| pick-row render {target: $s.target item: $s.item} $c }
  {rows: ($own | append {line: true} | append $renders) sel: 0}
}

# Filter… changes the board's filter. The address carries it, so Back undoes
# a change (n3 #541). A tag picked on the usual board shows its stashed
# threads too (n3 #2673).
def filter [b: record, s: record, x: record]: nothing -> record {
  let t = $s.words
  let now = $s.f | default "" | split row "," | where $it != ""
  let names = do $x.names
  let named = {|y| let g = $y | str replace -r '^-' ''; let d = if $g =~ '^s?\d+$' { $names | get -o $g | default (if ($g | str starts-with "s") { $"stack ($g | str substring 1..)" } else { $"thread #($g)" }) } else { $g }; if ($y | str starts-with "-") { $"not ($d)" } else { $d } }
  let usual = ($now | length) == 2 and "-cleared" in $now and "-stashed" in $now
  let known = $b.tags? | default {} | values | flatten | append [stashed cleared] | uniq | sort
  let to = {|f| {f: ($f | str join ",")} }
  let rows = $now | where {|y| $t == "" or (hit $t (do $named $y)) } | each {|y| {label: $"Take off: (do $named $y)" do: filter data: (do $to ($now | where $it != $y))} }
    | append (if $usual { [] } else { [{label: "Back to the usual board" do: filter}] })
    | append ($known | where {|g| $g not-in $now and $"-($g)" not-in $now and ($t == "" or (hit $t $g)) } | each {|g| [
      {label: $"Only tagged ($g)" do: filter data: (do $to ($now | where {|y| not ($usual and $y == "-stashed") } | append $g))}
      {label: $"Hide ($g)" do: filter data: (do $to ($now | append $"-($g)"))}
    ] } | flatten)
  {rows: $rows sel: 0 head: $"Filter: (do $x.chip $s.f)"}
}

# Recent… (n3 #2873): the changes made on the board's pages, newest first,
# as the server lists them from the store. A row undoes its change, and the
# list is drawn again.
def recent [b: record, s: record, x: record]: nothing -> record {
  let t = $s.words
  let l = do $x.recent $b
  let rows = if ($l | is-empty) { [{head: "No changes made on the board yet"}] } else {
    $l | where {|r| $t == "" or (hit $t $r.what) } | each {|r| {label: $r.what note: (if $r.undone { $"($r.ago), undone" } else { $r.ago }) keep: true do: (if $r.undone { null } else { "undo" }) data: {frame: $r.frame}} }
  }
  {rows: $rows sel: ($rows | enumerate | where {|e| $e.item.do? != null } | get 0?.index | default 0) head: "Recent: pick a change to undo it"}
}

# Find stack… (n3 #197, #518): with nothing typed, the columns as they sit;
# typed, the search over every thread and stack, ranked, each with the
# passage that matched: first what the filter shows, then what it hides
# (n3 #822, #4188, #8271).
def find [b: record, s: record, x: record]: nothing -> record {
  let rows = if ($s.words | parse -r '(?<w>[\p{L}\p{N}]{2,})' | is-empty) {
    do $x.cols $s.f | each {|c| {label: $c.name do: go data: {to: $c.id}} }
  } else {
    let found = {|h|
      let gone = (if ($h.gone? | default false) { if ($h.target | str starts-with "s") { "stashed: " } else { "cleared: " } } else { "" }) + (if ($h.dropped? | default false) { "put back: " } else { "" })
      {label: ($gone + $h.title) note: (if ($h.ago? | default "") == "" { $h.snippet } else { $"($h.ago): ($h.snippet)" }) do: reach data: {hit: ($h | reject -o title snippet ago)}}
    }
    let hidden = do $x.hidden $s.words $s.f | each $found
    do $x.find $s.words $s.f | each $found | append (if ($hidden | is-empty) { [] } else { [{head: "Hidden by the filter"}] | append $hidden })
  }
  {rows: $rows sel: (first-run $rows) head: "Find stack"}
}

# The column's actions, and the picked card's or document's, are the server's
# rows (acts.nu); the menu has its own follow-up and Recent.
def actions [b: record, s: record, p: any]: nothing -> record {
  let t = $s.words
  let cut = $t | acts cut
  let th = if $p != null and $p.kind == thread { $b | fold tasks --only [$s.target] | get 0? } else { null }
  # The column's open ask, if it has one: a choice answers it, with what you
  # typed as its note. Only the column's last card can be one: an older ask
  # nobody answered was passed by, and what you type follows up at the end
  # (n3 #6122, #6731).
  let last = if $th == null { null } else { $th.responses | last }
  let ask = if $last != null and ($last.choices? | default [] | is-not-empty) and ($last.answer? | default "") == "" { $last } else { null }
  let chs = if $ask == null { [] } else { $ask.choices | enumerate }
  let answer = {|i| {card: $ask.id c: $i} }
  # Once you type, Enter sends your words and nothing else (n3 #982): the
  # rows that send them come first, and a row your words name (a choice, an
  # action, a squash merge) runs only when you pick it.
  let named = $chs | where {|e| hit $t $e.item } | each {|e| {label: $e.item do: answer data: (do $answer $e.index)} }
  let sent = if $ask == null { [] } else {
    (if $t != "" { [{label: $"Send “($cut)”" send: true do: say typed: true data: {card: $ask.id}}] } else { [] })
    | append ($chs | each {|e| {label: ($e.item + (if $t == "" { "" } else { $" + “($cut)”" })) do: answer typed: true data: (do $answer $e.index)} })
  }
  # A thread takes a follow-up when it's finished or moving. A stack and
  # the Shared stack take none: Follow up there starts a new thread, its
  # place the picked document or share (n3 #7081).
  let fu = $th != null and (($th.lane in [finished snoozed] and not ($th.asleep and $th.ask_lane? == needs)) or $th.lane == moving)
  let shared = $p != null and ($p.kind == stack or $p.lane == shared)
  let follow = if $t != "" and ($chs | is-empty) and ($fu or $shared) {
    [(if $fu { {label: $"Follow up “($cut)”" send: true do: followup typed: true data: {to: $s.target}} } else { {label: $"Follow up “($cut)”" send: true do: ask typed: true} })]
  } else if $t != "" and $p == null {
    # On a board with no columns, what you type starts a thread (n3 #8097).
    [{label: $"New thread “($cut)”" send: true do: ask typed: true}]
  } else { [] }
  let list = if $p == null { [] } else { acts list $b $s.target (if $s.item == "" { null } else { $s.item }) }
  # Move to… and Add to… act on the card or document picked, when there is one,
  # and on the column when not. Render all… stays, as the document's own row
  # draws that document alone.
  let mine = item-rows $list $s
  let stack = $list | where {|r| $r.of == stack and $r.pick != box and $r.name != recent and ($r.name == render or $r.name not-in ($mine | each { get name })) } | each {|r| act-row $r $s }
  # A PR's stack offers its squash merge first, from any of its documents,
  # sent to the clanker as a thread in the stack, as Fork is (n3 #343).
  # Its status document says which PR and where it stands. While its checks run
  # it offers the merge for when they pass (n3 #405); with a check failed,
  # neither. What you type goes with it, as a note on a choice does (n3
  # #411), in a row after Follow up, so Enter never merges (n3 #982).
  let pr = if $p != null and $p.kind == stack { squash $b $p } else { null }
  let pr_typed = if $pr != null and $t != "" { [{label: $"($pr) + “($cut)”" do: ask typed: true data: {words: $pr}}] } else { [] }
  let stack = if $pr != null and $t == "" { [{label: $pr do: ask data: {words: $pr}}] | append $stack } else { $stack }
  # The rows that work the page itself: a thread's stacks, each a row
  # that goes to it (n3 #389), then those that act on no one thing (rest).
  # New thread is a stack's own row, as it makes a thread in it.
  let stacks = if $th == null { [] } else { $p.stacks | each {|d| {label: $"Go to stack ($b.stacks | get -o $d | get -o name | default $d)" do: go data: {to: $"s($d)"}} } }
  let page = $stacks | append [
    {label: "New thread" do: new rest: ($p == null or $p.kind != stack)}
    {label: "Filter…" do: mode data: {mode: filter} keep: true rest: true}
    {label: "Find stack…" do: mode data: {mode: find} keep: true rest: true}
    {label: "Recent…" do: mode data: {mode: recent} keep: true rest: true}
    {label: "Keyboard shortcuts" do: keys rest: true}
  ]
  let acts = $stack | append $page | each {|r| if $r.key? == null and ($KEYS | get -o $r.label) != null { $r | upsert key ($KEYS | get $r.label) } else { $r } }
  let rows = if $t != "" {
    $sent | append $follow | append $pr_typed | append $named | append ($mine | append $acts | where {|r| hit $t $r.label })
  } else {
    # Grouped, nearest first (n3 #478, #487): the picked document or card, then
    # its stack or thread, each headed by its name, then the rows that
    # act on no one thing. The ask's choices come first, under its question,
    # as they answer what you'd type in the box (n3 #500).
    let own = if $s.card == "" or ($mine | is-empty) { [] } else { [{head: $"(if $p != null and $p.kind == stack { 'Document' } else { 'Card' }) #($s.card)"}] | append $mine }
    let col = $acts | where {|r| not ($r.rest? | default false) }
    let col = if ($col | is-empty) { [] } else { [{head: (if $p.kind == stack { $"Stack ($p.name)" } else { $"Thread #($s.target)" })}] | append $col }
    $sent | append $own | append $col | append {line: true} | append ($acts | where {|r| $r.rest? | default false })
  }
  let rows = if $t == "" { $rows } else { $rows | append [{line: true} {label: $"Proofread “($cut)”" do: proof keep: true}] }
  # Typed, Enter sends your words or, where nothing would send them, runs
  # nothing until you pick a row (n3 #982).
  let sel = if $t != "" { $rows | enumerate | where {|e| $e.item.send? | default false } | get 0?.index | default (-1) } else { first-run $rows }
  # The question is the ask's last bold words, a link in them by its name alone
  # (n3 #87).
  let q = if $ask == null { "" } else { $ask.text | str replace -ar '!?\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)' '$1' | parse -r '\*\*(?<q>[^*]+)\*\*' | get -o q | last | default "" | str trim }
  {rows: $rows sel: $sel head: (if $q == "" { "" } else { $"#($s.target) asks: ($q)" })}
}

# The rows of the card or document picked. Cmd+Enter opens the first of Edit
# and Annotate, as on the card.
def item-rows [list: list, s: record]: nothing -> list {
  $list | where {|r| $r.of == item and $r.pick != box } | each {|r| act-row $r $s } | enumerate | each {|e| if $e.index == 0 and $e.item.name in [edit annotate] { $e.item | update key "⌘↵" } else { $e.item } }
}

# A row of the server's list: one that needs something picked opens its
# rows (pick), Edit, Copy and Fork work the picked card's own buttons, Clear fades
# the column at once, and the rest post what was picked to /acts/<name>.
def act-row [r: record, s: record]: nothing -> record {
  let pick = $r.pick in [list words]
  let body = {target: $s.target} | merge (if $r.of == item { {item: $s.item} } else { {} }) | merge (if $r.to? == null { {} } else { {to: $r.to} })
  let d = if $r.pick == own or $r.name == fork { {do: own data: {name: $r.name}} } else if $pick { {do: pick data: {name: $r.name of: $r.of value: ($r.value? | default null)}} } else if $r.name == clear { {do: clear} } else { {do: act data: {name: $r.name body: $body}} }
  {name: $r.name label: $r.label key: ($KEYS | get -o $r.label) keep: $pick} | merge $d
}

# A PR stack's squash merge row, from its status document's <p data-pr
# data-state data-checks> (clanker.nu), or null.
def squash [b: record, p: record]: nothing -> any {
  let st = $p.clips | each {|i| $b | fold item $i | if $in == null { "" } else if $in.text? != null { $in.text } else { .cas $in.hash | default "" | into string } | parse -r '<p data-pr="(?<pr>[^"]+)" data-state="open" data-checks="(?<checks>green|running)"(?<rest>[^>]*)>' } | flatten | where {|m| $m.rest !~ 'data-scheduled' } | get 0?
  if $st == null { null } else if $st.checks == green { $"Squash merge ($st.pr)" } else { $"Squash merge ($st.pr) when its checks pass" }
}

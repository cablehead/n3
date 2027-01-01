# Pull requests on the stream (n3 #9338). Four kinds of frame:
#
#   n3.repo        {repo, folder}: where a repository's clone is on this machine
#   n3.pr.follow   {repo, number, thread, try?, note?, scheduled?}: follow a pull
#                  request, and later any of the last three again to change it
#   n3.pr.changed  {repo, number, title, state, head, checks, ...}, with the
#                  description as its content: what GitHub says now, or
#                  {repo, number, problem}: why it can't be asked
#   n3.pr.stack    {repo, number, stack, status, description, areas, map, files, from,
#                  commits, made}: the documents drawn, the frames they were
#                  drawn from, the commits the files were, and by path what
#                  each file's diff was made of, {of, added, removed}
#
# POST /pulls writes the first two. The service (services/pulls.nu) folds all
# four, asks GitHub, and writes the last two. Nothing else is kept.
#
# A pull request's stack (n3 #329, #2650, #5714) holds a status document, with
# where to try it, its state, its lines and its checks; its description; a
# table of the lines added and removed by area; a map of its files; and a
# document for each file's diff, which each area links to its first of. The
# thread that made it goes in the stack. The status document's
# <p data-pr data-state data-checks> is what the Actions menu reads to offer
# its squash merge (n3 #343, #405), and with data-scheduled, a merge waiting on
# the checks, it offers no second one (n3 #471).
use fold.nu
use area.nu
use rows.nu

# How the table of lines by area starts
const AREAS = "## Lines by area\n\n<table>"
# the map of the files, drawn by its type (types/files) from the stack it is in
const MAP = {text: "## Files by lines changed" type: files}

# Follows the stream for as long as the board runs. Each minute (N3_PULLS_PULSE,
# in ms), and at once for a pull request just followed, it asks GitHub.
export def follow [] {
  let every = $env.N3_PULLS_PULSE? | default 60000 | into int
  .cat --follow --pulse $every -T [n3.repo n3.pr.follow n3.pr.changed n3.pr.stack] | generate {|f, s = {live: false repos: {} prs: {}}|
    let s = $s | step $f | if $f.topic == "xs.threshold" { update live true } else { $in }
    if not $s.live { return {next: $s} }
    let s = if $f.topic in [xs.threshold xs.pulse n3.pr.follow] { $s | ask } else { $s }
    {next: ($s.prs | values | where {|p| $p.heard != "" and $p.followed != "" and ($s | sources $p) != $p.from } | reduce --fold $s {|p, s| $s | step (draw $p ($s.repos | get -o $p.repo | get -o folder) ($s | sources $p)) })}
  } | ignore
}

def key [m: record]: nothing -> string { $"($m.repo)#($m.number)" }

# One frame, folded in. The service folds its own as it writes them, so they
# come again from the stream, and an older one than it knows changes nothing.
def step [f: record]: record -> record {
  let s = $in
  let m = $f.meta? | default {}
  if $f.topic == "n3.repo" { return ($s | update repos { upsert $m.repo {folder: $m.folder id: $f.id} }) }
  if not ($f.topic | str starts-with "n3.pr.") { return $s }
  let p = $s.prs | get -o (key $m) | default {repo: $m.repo number: $m.number follow: {} followed: "" asked: "" answer: null hash: "" problem: null heard: "" stack: {} drawn: "" from: []}
  let p = match $f.topic {
    "n3.pr.follow" => { $p | merge {follow: ($p.follow | merge ($m | select -o ...($m | columns | where $it in [thread try note scheduled]))) followed: $f.id} }
    "n3.pr.changed" if $f.id > $p.heard => { $p | merge {heard: $f.id problem: $m.problem?} | if $m.problem? == null { merge {answer: ($m | reject -o service_id) hash: $f.hash} } else { $in } }
    "n3.pr.stack" if $f.id > $p.drawn => { $p | merge {drawn: $f.id from: $m.from stack: ($m | reject -o service_id from error)} }
    _ => $p
  }
  $s | update prs { upsert (key $m) $p }
}

# The frames a stack is drawn from: GitHub's answer, what it is followed with,
# and, while it is open, where its clone is. It is drawn again once they differ.
def sources [p: record]: record -> list {
  let clone = $in.repos | get -o $p.repo | get -o id
  [$p.heard $p.followed (if $p.answer.state? == open { $clone })]
}

# Asks GitHub about every open pull request in one question, and writes down
# each answer that differs from the last. A merged or closed one is asked about
# again only once it is followed again. With no answer, as when the network is
# away, nothing is written and the next pulse asks again.
def ask []: record -> record {
  let s = $in
  let open = $s.prs | values | where {|p| $p.followed != "" and ($p.answer == null or $p.answer.state == open or $p.asked != $p.followed) }
  if ($open | is-empty) { return $s }
  let said = try { answers $open } catch {|e| $open | each { {meta: {problem: $"GitHub's answer couldn't be read: ($e.msg)"} body: ""} } }
  $open | zip $said | reduce --fold $s {|x, s|
    let p = $x.0
    if $x.1 == null { return $s }
    let s = $s | update prs { update (key $p) { update asked $p.followed } }
    let m = $p | select repo number | merge $x.1.meta
    let same = if $m.problem? != null { $m.problem == $p.problem } else { $p.problem == null and $m == $p.answer and (hashed $x.1.body) == $p.hash }
    if $same { $s } else { $s | step ($x.1.body | .append n3.pr.changed --meta $m) }
  }
}

const FIELDS = 'title url state headRefName headRefOid baseRefName baseRefOid body additions deletions
commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100) { nodes {
  ... on CheckRun { name status conclusion } ... on StatusContext { context state }
} } } } } }'

# What GitHub says of each pull request, {meta, body}, or null for no answer
def answers [prs: list]: nothing -> list {
  let problem = {|t| $prs | each { {meta: {problem: $t} body: ""} } }
  if (which gh | is-empty) { return (do $problem "this machine has no gh, which asks GitHub") }
  let ask = $prs | enumerate | each {|p|
    let r = $p.item.repo | split row "/"
    $"p($p.index): repository\(owner: \"($r.0)\", name: \"($r.1)\"\) { pullRequest\(number: ($p.item.number)\) { ($FIELDS) } }"
  } | str join "\n"
  let r = ^gh api graphql -f $"query={ ($ask) }" | complete
  # gh's own exit code for no sign-in, and GitHub's answer to a stale one
  if $r.exit_code == 4 or ($r.stderr | str contains "HTTP 401") { return (do $problem "gh isn't signed in to GitHub here: run gh auth login") }
  let said = try { $r.stdout | from json } catch { {} }
  $prs | enumerate | each {|p|
    let at = $"p($p.index)"
    let v = $said.data? | get -o $at | get -o pullRequest
    if $v == null { return (if ($said.errors? | default [] | any {|e| $e.type? == NOT_FOUND and $e.path?.0? == $at }) { {meta: {problem: "this machine's gh finds no such pull request"} body: ""} }) }
    let checks = $v.commits.nodes.0?.commit.statusCheckRollup?.contexts?.nodes? | default [] | each {|c| check $c }
    {
      meta: {
        title: $v.title url: $v.url state: ($v.state | str lowercase) head: $v.headRefOid base: $v.baseRefOid branch: $v.headRefName into: $v.baseRefName
        added: $v.additions removed: $v.deletions
        checks: {
          passed: ($checks | where res == success | length)
          failed: ($checks | where res == failure | get name)
          running: ($checks | where res in [in_progress queued pending] | get name)
        }
      }
      body: (if ($v.body | str trim | is-empty) { "No description." } else { $v.body })
    }
  }
}

# a check's name and where it stands: success, failure, in_progress, queued
# or pending, from a check run's conclusion or status, or a commit status's
# state
def check [c: record]: nothing -> record {
  let k = $c.conclusion? | default ""
  let res = if $k != "" { $k } else { $c.status? | default ($c.state? | default "") }
  {name: ($c.name? | default ($c.context? | default "")) res: ($res | str lowercase)}
}

def now [] { date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }

# a text's hash, as the store writes it
def hashed [text: string]: nothing -> string { $"sha256-($text | hash sha256 --binary | encode base64)" }

# Puts documents on the board, and answers their ids
def add [docs: list, source: int]: nothing -> list<int> {
  if ($docs | is-empty) { return [] }
  let frames = $docs | each {|d| $d.text | .append n3.clip --meta {type: $d.type source: $source at: (now)} }
  let clips = fold board | get clips | values
  $frames | each {|f| $clips | where frame == $f.id | get 0.id }
}

# Draws a pull request's stack, each part only when what it is drawn from
# changed: its files when its commits do, and of those only the ones they touch.
# It answers the
# frame that says what it drew. The first time, it makes the stack with its
# status alone and says it was drawn from nothing, so the rest is drawn next,
# and a stop between the two makes no second stack. A redraw files no task, and
# brings no cleared stack back. An error is kept in the frame, and the stack is
# drawn again at the next change.
def draw [p: record, folder: any, from: list]: nothing -> record {
  let made = $p.stack.stack? != null
  let m = if not $made { $p | begin } else { try { $p | pages $folder } catch {|e| $p.stack | merge {error: $e.msg} } }
  .append n3.pr.stack --meta ($p | select repo number | merge $m | merge {from: (if $made { $from } else { [] })})
}

def short [p: record]: nothing -> string { $p.repo | split row / | last }
def name [p: record]: nothing -> string { $"(short $p) #($p.number)(if $p.answer == null { '' } else { $' ($p.answer.title)' })" }

def begin []: record -> record {
  let p = $in
  let st = add [{text: (status $p null) type: html}] $p.follow.thread | get 0
  .append n3.stack --meta {name: (name $p) clips: [$st] task: $p.follow.thread wake: true at: (now)} | ignore
  {stack: (fold board | get stacks | values | where {|s| $st in $s.clips } | get 0.id) status: $st files: {}}
}

def pages [folder: any]: record -> record {
  let p = $in
  let was = $p.stack
  let a = $p.answer
  let source = $p.follow.thread
  let short = short $p
  let name = name $p
  # A check that finished changes the status alone, and git isn't asked.
  let commits = [$a.head? $a.base?]
  let diffs = if $a == null or $was.commits? == $commits { {files: null} } else { try { {files: (files $folder $p)} } catch {|e| {files: null lack: $e.msg} } }
  let status = status $p $diffs.lack?
  let b = fold board
  let rewrite = {|id, text|
    let c = $b.clips | get -o ($id | into string)
    if $c != null and $c.hash != (hashed $text) { $text | .append n3.clip.update --meta {id: $id source: $source at: (now)} | ignore }
  }
  do $rewrite $was.status $status
  let desc = if $a == null { null } else { .cas $p.hash | into string | pictures }
  if $desc != null and $was.description? != null { do $rewrite $was.description $desc }

  # each file's document, by its path
  let new = $diffs.files | default [] | where {|f| ($was.files | get -o $f.path) == null }
  let made = $new | get path | zip (add ($new | each {|f| {text: $f.text type: diff} }) $source)
  let ids = $diffs.files | default [] | each {|f| {path: $f.path id: ($was.files | get -o $f.path | default ($made | where $it.0 == $f.path | get 0?.1))} }
  for f in ($diffs.files | default [] | where {|f| $f.path not-in $new.path and $f.text != null }) { do $rewrite ($was.files | get $f.path) $f.text }
  sides ($diffs.files | default []) $ids

  # The table and the map, once there are diffs. A table rewritten in other
  # words is left alone.
  let table = if $diffs.files == null { null } else { areas $was.stack $ids $diffs.files $short }
  let old = if $table == null or $was.areas? == null { null } else { $b.clips | get -o ($was.areas | into string) }
  if $old != null { let t = .cas $old.hash | into string; if ($t | str starts-with $AREAS) and ($t | str ends-with "</table>") { do $rewrite $old.id $table } }
  let parts = [[part text type]; [description $desc Markdown] [areas $table html] [map (if $table != null { $MAP.text }) $MAP.type]] | where {|x| $x.text != null and ($was | get -o $x.part) == null }
  let drawn = $parts | get part | zip (add ($parts | select text type) $source) | reduce --fold $was {|x, acc| $acc | upsert $x.0 $x.1 }

  # The files come last, in the diff's order. A new part goes after the one
  # before it, and one taken out of the stack stays out.
  let s = $b.stacks | get ($was.stack | into string)
  let keep = if $diffs.files == null { $s.clips } else { $s.clips | where {|i| $i not-in ($was.files | values) } }
  let keep = [[status description] [description areas] [areas map]] | where {|x| $x.1 in $parts.part } | reduce --fold $keep {|x, l|
    let at = $l | enumerate | where item == ($drawn | get -o $x.0) | get 0?.index
    $l | insert (if $at == null { $l | length } else { $at + 1 }) ($drawn | get $x.1)
  }
  let clips = $keep | append $ids.id
  if $clips != $s.clips or $s.name != $name { .append n3.stack.update --meta {id: $was.stack name: $name clips: $clips at: (now)} | ignore }
  $drawn | if $diffs.files == null { $in } else {
    upsert files ($ids | reduce --fold {} {|f, r| $r | insert $f.path $f.id })
    | upsert made ($diffs.files | reduce --fold {} {|f, r| $r | insert $f.path ($f | select of added removed) })
    | upsert commits $commits
  }
}

# The status document
def status [p: record, lack: any]: nothing -> string {
  let short = short $p
  let a = $p.answer
  let f = $p.follow
  let scheduled = if $a.state? == open { $f.scheduled? }
  let lines = if $a == null { [] } else {
    let c = $a.checks
    let checks_state = if ($c.failed | is-not-empty) { "failed" } else if ($c.running | is-not-empty) { "running" } else if $c.passed > 0 { "green" } else { "none" }
    let st = {open: st-info merged: st-ok closed: st-none} | get $a.state
    let badges = [
      (if $c.passed > 0 { $'<span class="badge st-ok">($c.passed) passed</span>' })
      (if ($c.failed | is-not-empty) { $'<span class="badge st-error">($c.failed | length) failed</span>' })
      (if ($c.running | is-not-empty) { $'<span class="badge st-info">($c.running | length) running</span>' })
    ] | compact | str join " "
    let names = [
      (if ($c.failed | is-not-empty) { $" Failed: ($c.failed | str join ', ')." })
      (if ($c.running | is-not-empty) { $" Running: ($c.running | str join ', ')." })
    ] | compact | str join ""
    let waiting = if $scheduled == null { "" } else { $' <span class="badge st-info">($scheduled)</span>' }
    let sched = if $scheduled == null { "" } else { " data-scheduled" }
    [
      $'<p data-pr="($short) #($p.number)" data-state="($a.state)" data-checks="($checks_state)"($sched)><span class="badge ($st)">($a.state)</span> <span class="added">+($a.added)</span> <span class="removed">&minus;($a.removed)</span>($waiting)</p>' ""
      $"- Checks: ($badges)($names)"
      $"- Branch: `($a.branch)`, into `($a.into)`"
    ]
  }
  [
    $"**[($short) PR #($p.number)]\(($a.url? | default $'https://github.com/($p.repo)/pull/($p.number)')\)(if $a == null { '' } else { $': ($a.title)' })**" ""
    ...(if ($f.try? | default "") == "" { [] } else { [$"Try it: ($f.try)" ""] })
    ...$lines
    $"- Made in [#($f.thread)]\(/($f.thread)\)"
    ...(if $p.problem == null { [] } else { [$"- Not up to date: ($p.problem)"] })
    ...(if $lack == null { [] } else { [$"- The diffs aren't up to date: ($lack)"] })
    ...(if ($f.note? | default "") == "" { [] } else { [$"- ($f.note)"] })
  ] | str join "\n"
}

# A description with each picture clanker picture published from this board
# shown from the board itself
def pictures []: string -> string {
  let body = $in
  $body | parse -r '(?<gh>https://github\.com/[^/\s]+/[^/\s]+/blob/[^\s)"]+?(?<own>/uploads/(?<id>[0-9a-z]+)/[A-Za-z0-9._-]+)\?raw=true)' | uniq | reduce --fold $body {|p, b|
    if (.cat -T n3.upload | where id == $p.id | is-empty) { $b } else { $b | str replace -a $p.gh $p.own }
  }
}

# The files a pull request changes, each with its diff, the lines that adds and
# removes, and its two texts. Git finds them in the repository's clone, which
# gets the pull request's commits first, and each diff is made from the texts
# (rows.nu between). A file without text, such as a binary one, has only a
# header. One made of the same two texts as last time has no text here, as its
# document has it.
def files [folder: any, p: record]: nothing -> list<record<path: string, of: string, added: int, removed: int, old: any, new: any, text: any>> {
  if $folder == null { error make --unspanned {msg: $"n3 isn't told where ($p.repo)'s clone is on this machine"} }
  if not (rows on) { error make --unspanned {msg: "this board runs without nu_plugin_diff, which makes them"} }
  let head = $p.answer.head
  let base = $p.answer.base
  # What git says goes nowhere, as it can name an address with a key in it
  let got = with-env {GIT_TERMINAL_PROMPT: "0"} { ^git -C $folder -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 fetch --quiet --no-write-fetch-head origin $base $"refs/pull/($p.number)/head" | complete }
  if $got.exit_code != 0 { error make --unspanned {msg: $"git couldn't fetch its commits into ($folder)"} }
  let from = ^git -C $folder merge-base $base $head | str trim
  let text = {|id| if $id =~ '^0+$' { "" } else {
    let blob = ^git -C $folder cat-file blob $id | complete
    if $blob.exit_code == 0 and ($blob.stdout | describe) == "string" and not ($blob.stdout | str contains (char nul)) { $blob.stdout } else { null }
  } }
  let files = ^git -C $folder diff --raw -z -M --abbrev=10 $from $head
    | parse -r ':(?<was>\d+) (?<mode>\d+) (?<a>[0-9a-f]+) (?<b>[0-9a-f]+) (?<how>[A-Z])\d*\x00(?<from>[^\x00]+)\x00(?:(?<to>[^:\x00][^\x00]*)\x00)?'
    | each {|f| {path: ($f.to | default $f.from) of: ($f | to json -r | hash md5) git: $f} }
  $files | each {|f|
    let g = $f.git
    let was = $p.stack.made? | default {} | get -o $f.path
    if $was.of? == $f.of and ($p.stack.files | get -o $f.path) != null { return ($was | merge {path: $f.path old: null new: null text: null}) }
    let f = $f | merge {old: (do $text $g.a) new: (do $text $g.b)}
    let whole = $f.old != null and $f.new != null
    let lines = if $whole { rows between $f.old $f.new } else { [] }
    let a = if $g.how == A { "/dev/null" } else { $"a/($g.from)" }
    let b = if $g.how == D { "/dev/null" } else { $"b/($f.path)" }
    let top = [
      $"diff --git a/($g.from) b/($f.path)"
      ...(if $g.how == A { [$"new file mode ($g.mode)"] } else if $g.how == D { [$"deleted file mode ($g.was)"] } else if $g.was != $g.mode { [$"old mode ($g.was)" $"new mode ($g.mode)"] } else { [] })
      ...(if $g.how == R { [$"rename from ($g.from)" $"rename to ($f.path)"] } else { [] })
      ...(if $g.a == $g.b { [] } else { [$"index ($g.a)..($g.b)(if $g.how in [A D] or $g.was != $g.mode { '' } else { $' ($g.mode)' })"] })
    ]
    let body = if not $whole { [$"Binary files ($a) and ($b) differ"] } else if ($lines | is-empty) { [] } else { [$"--- ($a)" $"+++ ($b)" ...$lines] }
    {
      path: $f.path
      of: $f.of
      added: ($lines | where {|l| $l | str starts-with "+" } | length)
      removed: ($lines | where {|l| $l | str starts-with "-" } | length)
      old: $f.old new: $f.new
      text: $"```diff\n([...$top ...$body] | str join "\n")\n```"
    }
  }
}

# Keeps both texts of each file, for the render that leaves out whitespace
# (rows.nu). Only a file with lines both added and removed can read differently
# without them, so a new, deleted, binary or merely renamed file keeps none, nor
# does one over TEXT_MOST bytes.
const TEXT_MOST = 1_000_000
def sides [files: list, ids: list] {
  let clips = fold board | get clips
  for f in ($files | where {|f| $f.text != null and $f.added > 0 and $f.removed > 0 and ([$f.old $f.new] | all {|t| ($t | str length) <= $TEXT_MOST }) }) {
    let c = $clips | get ($ids | where path == $f.path | get 0.id | into string)
    if $c.sides?.hash? != $c.hash { $f | select path old new | to json -r | .append n3.sides --meta {clip: $c.id hash: $c.hash path: $f.path at: (now)} | ignore }
  }
}

# The table of lines by area: a row for each area, the most lines changed
# first, its name a link to its first file's document, its lines added and
# removed, and a bar of the two (common.css's .line-bar) on the widest row's
# scale; a total under them.
def areas [stack: int, ids: list<record<path: string, id: int>>, files: list, short: string]: nothing -> string {
  # an area's name stays on one line
  let esc = {|t| $t | str replace -a "&" "&amp;" | str replace -a "<" "&lt;" | str replace -a ">" "&gt;" | str replace -a " " "&nbsp;" }
  let rows = $files | where {|f| $f.added + $f.removed > 0 } | each {|f| $f | insert area (area $f.path $short) } | group-by area | items {|area, fs|
    {area: $area added: ($fs.added | math sum) removed: ($fs.removed | math sum) id: ($ids | where path == $fs.0.path | get 0.id)}
  } | insert lines {|r| $r.added + $r.removed } | sort-by area | sort-by -r lines
  let widest = $rows | reduce -f 1 {|r, n| [$n $r.lines] | math max }
  let bar = {|n, kind| if $n == 0 { "" } else { $'<i class="($kind)" style="--n: ($n * 100 / $widest | math round --precision 1)"></i>' } }
  let body = $rows | each {|r|
    $'<tr><td><a href="/($stack)/($r.id)">(do $esc $r.area)</a></td><td class="added" data-value="($r.added)">+($r.added)</td><td class="removed" data-value="($r.removed)">&minus;($r.removed)</td><td><span class="line-bar">(do $bar $r.added added)(do $bar $r.removed removed)</span></td></tr>'
  }
  let head = '<thead><tr><th data-type="string">Area</th><th data-type="int">Added</th><th data-type="int">Removed</th><th></th></tr></thead>'
  let sum = {|k| $rows | reduce -f 0 {|r, n| $n + ($r | get $k) } }
  let total = $'<tfoot><tr><td><b>Total</b></td><td class="added">+(do $sum added)</td><td class="removed">&minus;(do $sum removed)</td><td></td></tr></tfoot>'
  [$"($AREAS)($head)<tbody>" ...$body $"</tbody>($total)</table>"] | str join "\n"
}

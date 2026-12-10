# The engine's commands for n3: run the board, wait on it, read a thread,
# check and post a card, and keep a list of the processes it starts.
# Ported from n2.nu, for n3's routes.
#
#   use engine.nu
#   engine start          the board in the background, unless one answers
#   engine stop           stop what engine start started
#   engine reload         stop, then start: loads an edit to serve.nu
#   engine wait           the next request, follow-up or answer, with its thread
#   engine thread <id>    a card's thread and the reminder, before writing a card
#   engine check <f..>    the card check on card files, one line per break
#   engine answer <id> f  post a finished card once it passes the card check
#   engine spawn          start a long-running process on the engine's list
#   engine stop <pid>     stop a process on that list, if the pid still runs it
#   engine procs          the list, and whether each is still running
#   engine contract       check every promise in contract.json, before a commit
#   engine update [br]    land a branch, and what other hosts pushed: checked, vetted, then pushed
#   engine vet [range]    what a push would leak: paths, Stardust, deny list, board text, media, gitleaks, Haiku
#
# Settings come from the environment:
#
#   N3_PORT   the port (3093)
#   N3_STORE  the xs store (./store, beside this file)
#   N3_TLS    a PEM with the certificate and its key, to serve https;
#             default ~/.config/n3/combined.pem when it exists, else http
#   N3_URL    where the board is reached from here (from the port and TLS)
#   N3_PYTHON a Python with Playwright and its WebKit, for engine contract
#             (~/.local/share/webkit-test/bin/python when it exists)

const here = path self .

export def settings []: nothing -> record {
  let port = $env.N3_PORT? | default 3093 | into int
  let pem = $nu.home-dir | path join .config n3 combined.pem
  let tls = if 'N3_TLS' in $env { $env.N3_TLS } else if ($pem | path exists) { $pem } else { '' }
  let scheme = if ($tls | is-empty) { 'http' } else { 'https' }
  {
    here: $here
    port: $port
    store: ($env.N3_STORE? | default ($here | path join store))
    tls: $tls
    url: ($env.N3_URL? | default $"($scheme)://127.0.0.1:($port)")
    local: ($here | path join local)
  }
}

# Start a command detached from this shell, so it outlives the session that
# started it, output to a log. Its pid. macOS has no setsid command: perl's
# POSIX::setsid does the same there.
def --wrapped detach [log: string, ...cmd: string]: nothing -> int {
  with-env {N3_LOG: $log} { ^sh -c 'if command -v setsid > /dev/null; then set -- setsid "$@"; else set -- perl -MPOSIX -e "POSIX::setsid(); exec @ARGV or die" "$@"; fi; "$@" > "$N3_LOG" 2>&1 < /dev/null & echo $!' sh ...$cmd } | str trim | into int
}

def alive [pid: int]: nothing -> bool { ps | where pid == $pid | is-not-empty }

def answering [s: record]: nothing -> bool {
  try { http head --insecure --max-time 2sec $"($s.url)/ping" | ignore; true } catch { false }
}

# The board in the background, with its services (the notify actor). The
# log and the pid live in local/. A board that already answers is left
# alone; a new one is waited for until it answers.
export def start [] {
  let s = settings
  if (answering $s) { print $"n3 already on ($s.url)"; return }
  mkdir $s.local
  let log = $s.local | path join server.log
  cd $s.here
  let http_nu = which http-nu | get 0?.path | default http-nu
  let tls = if ($s.tls | is-empty) { [] } else { [--tls $s.tls] }
  let pid = detach $log $http_nu --datastar --services ...$tls --store $s.store $"127.0.0.1:($s.port)" serve.nu
  $pid | into string | save -f ($s.local | path join server.pid)
  for _ in 1..60 {
    if (answering $s) { print $"n3 on ($s.url), pid ($pid), log ($log)"; return }
    if not (alive $pid) { break }
    sleep 250ms
  }
  let tail = if ($log | path exists) { open --raw $log | lines | last 20 | str join "\n" } else { '' }
  error make {msg: $"n3 did not come up on ($s.url); the end of ($log):\n($tail)"}
}

export def reload [] { stop; start }

# Stop what engine start started, by its saved pid. With a pid: stop that
# process from the engine's list instead (engine spawn).
export def stop [
  pid?: int  # a process engine procs lists; without one, the board
] {
  let s = settings
  if $pid != null { stop-listed $s $pid; return }
  let file = $s.local | path join server.pid
  if not ($file | path exists) { print "no pid file: the board was not started by engine start"; return }
  let pid = open --raw $file | str trim | into int
  if not (alive $pid) { print $"pid ($pid) not running"; return }
  ^kill $pid
  for _ in 1..40 { if not (alive $pid) { break }; sleep 250ms }
  if (alive $pid) { error make {msg: $"still running after 10s: ($pid)"} }
  rm -f $file
  print $"stopped ($pid)"
}

# ---------------------------------------------------------------- the list

def procs-dir [s: record]: nothing -> string { $s.local | path join procs }

# A process's command line; null once the pid is gone.
def command-of [pid: int]: nothing -> any {
  let r = do { ^ps -ww -o args= -p $pid } | complete
  if $r.exit_code != 0 { return null }
  let line = $r.stdout | str trim
  if ($line | is-empty) { null } else { $line }
}

def group-pids [pgid: int]: nothing -> list<int> {
  ^ps -A -o pid= -o pgid= | lines | each {|l| $l | str trim | split row -r '\s+' } | where {|r| ($r | length) == 2 and ($r.1 | into int) == $pgid } | each {|r| $r.0 | into int }
}

# Start a long-running process for a task (a preview, a scratch server),
# detached, and put it on the engine's list:
#   engine spawn <task> --why "preview of xs #213 on :3068" -- <command...>
# Its output goes to local/procs/<pid>.log. Returns the pid.
export def --wrapped spawn [
  task: string    # the task it is for
  --why: string   # what it is for, in a few words
  ...cmd         # the command, after --
]: nothing -> int {
  let cmd = $cmd | each {|a| $a | into string } | if ($in | first) == '--' { skip 1 } else { $in }
  if ($cmd | is-empty) { error make --unspanned {msg: "engine spawn <task> --why \"...\" -- <command>: no command given"} }
  if ($why | is-empty) { error make --unspanned {msg: "engine spawn needs --why: what the process is for, so the next run knows"} }
  let dir = procs-dir (settings)
  mkdir $dir
  let tmp = $dir | path join $".spawn-(random chars --length 8).log"
  let pid = detach $tmp ...$cmd
  let log = $dir | path join $"($pid).log"
  mv $tmp $log
  mut line = command-of $pid
  for _ in 1..20 {
    if $line == null or not ($line =~ '^(sh -c if command -v setsid|setsid |perl -MPOSIX)') { break }
    sleep 100ms
    $line = command-of $pid
  }
  if $line == null { error make --unspanned {msg: $"($cmd | str join ' ') exited at once, so it is not on the list; its log: ($log)"} }
  {pid: $pid, cmd: $line, task: $task, why: $why, started: (date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%SZ")} | to json | save -f ($dir | path join $"($pid).json")
  print -e $"pid ($pid), log ($log)"
  $pid
}

# Stop a process on the list, only if the pid still runs the command it was
# listed with: SIGTERM to it and the group it leads, SIGKILL after 5s.
def stop-listed [s: record, pid: int] {
  let file = procs-dir $s | path join $"($pid).json"
  if not ($file | path exists) { error make --unspanned {msg: $"pid ($pid) is not on the engine's list \(no local/procs/($pid).json\), so it is not the engine's to stop: nothing was signalled. engine procs lists what is."} }
  let p = open $file
  let now = command-of $pid
  if $now == null { rm -f $file; print $"pid ($pid) \(($p.why)\) had already exited: taken off the list"; return }
  if $now != $p.cmd { error make --unspanned {msg: $"pid ($pid) now runs `($now)`, not `($p.cmd)` as listed: another process has that pid, so nothing was signalled."} }
  let pgid = do { ^ps -o pgid= -p $pid } | complete | get stdout | str trim | into int
  let target = if $pgid == $pid { $"-($pid)" } else { $"($pid)" }
  let left = {|| if $pgid == $pid { group-pids $pid } else { if (command-of $pid) == null { [] } else { [$pid] } } }
  try { ^kill -s TERM -- $target } catch { null }
  for _ in 1..20 { if (do $left | is-empty) { break }; sleep 250ms }
  let killed = do $left
  if ($killed | is-not-empty) {
    try { ^kill -s KILL -- $target } catch { null }
    for _ in 1..20 { if (do $left | is-empty) { break }; sleep 100ms }
  }
  let still = do $left
  if ($still | is-not-empty) { error make --unspanned {msg: $"still running after SIGKILL: ($still | str join ' ')"} }
  rm -f $file
  print $"stopped ($pid) \(($p.why)\)(if ($killed | is-empty) { '' } else { ', with SIGKILL after 5s' }); its log stays at local/procs/($pid).log"
}

export def procs []: nothing -> table {
  let dir = procs-dir (settings)
  if not ($dir | path exists) { return [] }
  ls $dir | where name =~ '\.json$' | get name | each {|f|
    let p = open $f
    let now = command-of $p.pid
    let state = if $now == null { 'gone' } else if $now == $p.cmd { 'running' } else { 'runs something else' }
    {pid: $p.pid, state: $state, task: $p.task, why: $p.why, started: $p.started, cmd: $p.cmd}
  } | sort-by started
}

# ------------------------------------------------------------- the waiting

# The engine follows the board's own stream of events, from a cursor: the
# id of the last event it was handed, kept in local/cursor-<port> (n3 #812). Each
# wait reads on from just after it, so nothing is seen twice and nothing
# needs skipping. A request, a follow-up or an answer is the engine's.
def next-event [s: record]: nothing -> record {
  let file = $s.local | path join $"cursor-($s.port)"
  let sock = $s.store | path join sock
  # no cursor yet: start from the newest event, so only what comes next counts
  let cursor = if ($file | path exists) { open --raw $file | str trim } else {
    ^curl -s --max-time 5 --unix-socket $sock "http://localhost/?last=1" | from json | get id
  }
  let ev = ^python3 -I -c '
import json, subprocess, sys, time
sock, cursor = sys.argv[1], sys.argv[2]
# the stream ends when the board restarts (engine reload): follow it again
while True:
    p = subprocess.Popen(["curl", "-sN", "--unix-socket", sock, f"http://localhost/?follow=true&after={cursor}"], stdout=subprocess.PIPE)
    for line in p.stdout:
        try: f = json.loads(line)
        except Exception: continue
        if f.get("topic") in ("n3.request", "n3.answer"):
            print(json.dumps(f), flush=True); p.kill(); sys.exit(0)
    time.sleep(1)
' $sock $cursor | from json
  $ev.id | save -f $file
  $ev
}

# Wait for the board: the next request, follow-up or answer after the
# cursor, as one JSON line, then its thread and the reminder. Run it in the
# background, and start it again after each.
export def wait [] {
  let s = settings
  let ev = next-event $s
  let m = $ev.meta? | default {}
  let cards = http get --insecure $"($s.url)/cards.json"
  let item = if $ev.topic == "n3.answer" {
    let c = $cards | where id == ($m.card | into int) | get 0?
    {type: answer id: ($m.card | into string) re: ($c.re? | default "") answer: $m.answer images: ($m.images? | default [])}
  } else {
    let c = $cards | where {|c| $c.kind == request and $c.at == ($m.at? | default "") and $c.text == ($m.text? | default "") } | get 0?
    {type: (if ($m.re? | default null) == null { "request" } else { "followup" }) id: ($c.id? | default "" | into string) re: ($m.re? | default "" | into string) text: ($m.text? | default "") images: ($m.images? | default []) page: ($m.page? | default "")}
  }
  print ($item | to json -r)
  let task = if $item.re != "" { $item.re } else { $item.id }
  if ($task | into string) =~ '^\d+$' {
    print ""
    thread ($task | into int)
  }
}

# ------------------------------------------------------------- the thread

const REMINDER = "
----------------------------------------------------------------------
The card you are about to write is read by the person with only this
thread in front of them. It must be understandable when this is all
they are able to see: every name, file, function, permission, ticket,
term and \"it/this/either\" explained or pointing at something above;
say plainly what was done and what is only a possibility; answer what
they last asked, near the top.
----------------------------------------------------------------------"

# Search the board, as Find stack does (GET /search, search.nu's find):
# the threads and documents with every word, best first, each with its
# best passage. Every one, cleared and stashed too, unless --filter names a
# filter as the board's address writes it (-cleared,-stashed for the usual).
export def search [
  ...words: string
  --filter (-f): string  # only the threads and documents this filter shows
]: nothing -> list {
  let s = settings
  let f = if $filter == null { "" } else { $"&f=($filter | url encode)" }
  http get --insecure $"($s.url)/search?q=($words | str join ' ' | url encode)($f)" | each {|h| {thread: $h.target title: $h.title passage: $h.snippet} }
}

# A card's thread, then the reminder: the request and every card after it,
# oldest first, each in full. A fork (from) names the card or clip it came from.
export def thread [
  task: int
] {
  let s = settings
  let cards = http get --insecure $"($s.url)/cards.json"
  let re = $cards | where id == $task | get 0?.re? | default "" | into string
  let root = if $re =~ '^\d+$' { $re | into int } else { $task }
  let thread = $cards | where {|c| $c.id == $root or ($c.re? | default "" | into string) == ($root | into string) } | sort-by id
  print $"THREAD #($root) \(($thread | length) cards\)"
  for c in $thread {
    print $"\n[(if $c.kind == request { 'PERSON' } else { 'ENGINE' }) #($c.id)](if ($c.status? | default '') != '' { $' ($c.status)' } else { '' })"
    if ($c.from? | default null) != null and $c.id == $root { print $"\(forked from (if ($cards | any {|x| $x.id == $c.from }) { 'card' } else { 'clip' }) #($c.from)\)" }
    let at = if ($c.focus? | default "") != "" { $"($c.focus)(if ($c.about? | default false) { ', asked about it' } else { '' })" } else { $c.page? | default "" }
    if $at != "" { print $"\(sent from ($at)\)" }
    if ($c.ua? | default "") != "" { print $"\(sent with ($c.ua)\)" }
    print ($c.text? | default "" | str trim)
    if ($c.diff? | default "") != "" { print $"```diff\n($c.diff)\n```" }
    if ($c.images? | default [] | is-not-empty) { print $"\(attached: ($c.images | str join ' ')\)" }
    if ($c.choices? | default [] | is-not-empty) { print $"\(choices: ($c.choices | str join ' | ')\)" }
    if ($c.answer? | default "" | is-not-empty) { print $"\(the person picked: ($c.answer)\)" }
    if ($c.answer_images? | default [] | is-not-empty) { print $"\(attached to the answer: ($c.answer_images | str join ' ')\)" }
  }
  print $REMINDER
}

# ------------------------------------------------------------ the card check

const COUNT_WORD = '(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|several|a few)'

def card-lines []: string -> list<record<n: int, text: string, fenced: bool>> {
  split row "\n" | enumerate | reduce --fold {fence: false, rows: []} {|l, acc|
    let mark = $l.item | str trim | str starts-with '```'
    {fence: ($acc.fence != $mark), rows: ($acc.rows | append {n: ($l.index + 1), text: $l.item, fenced: ($acc.fence or $mark)})}
  } | get rows
}

def plain []: string -> string {
  str replace --all --regex '\[([^\]]*)\]\([^)]*\)' '$1' | str replace --all --regex '[*_`]' ''
}

# A bare thread, clip, ticket or PR number in prose, not a link.
def bare-codes []: string -> list<record<n: int, code: string>> {
  card-lines
  | where {|l| not $l.fenced and not ($l.text | str starts-with '# ') }
  | each {|l|
    $l.text | str replace --all --regex '\[[^\]]*\]\([^)]*\)' '' | str replace --all --regex '`[^`]*`' '' | str replace --all --regex '<[a-z][^>]*>' ''
    | parse --regex '(?<code>\bHER-\d{3,5}\b|\b(?:PR|[Cc]lip|[Ss]tack|[Dd]ocument) #?\d{2,5}\b|(?<![\w/&])#\d{3,5}\b)'
    | each {|m| {n: $l.n, code: $m.code} }
  }
  | flatten
}

def first-sentence []: string -> string {
  split row "\n" | where {|l| $l !~ '^\s*(?:```|\||>|!|#)' } | str join "\n" | plain | str trim
  | split row --regex '(?<=[.!?:])\s' | first
}

def prose []: string -> list<record<n: int, text: string>> {
  card-lines | each {|l|
    let s = $l.text | str trim --left
    let text = if $l.fenced or ($s | str starts-with '|') or ($s | str starts-with '>') { '' } else {
      $l.text | plain | str replace --regex '^\s*(?:#+|[-+]|\d+\.)\s+' ''
    }
    {n: $l.n, text: $text}
  }
}

def wh-fragments []: string -> list<record<n: int, frag: string>> {
  split row "\n" | enumerate | each {|l|
    let cells = if ($l.item | str trim --left | str starts-with '|') { $l.item | split row '|' } else { [$l.item] }
    $cells | each {|cell|
      $cell | str replace --regex '^\s*(?:#+|///?!?|//|[-*+>|]|\d+\.)?\s*(?:\*\*|__)?' '' | str replace --all --regex '[*_`]' '' | str trim
      | parse --regex '(?:^|(?<=[.!:]\s))(?<frag>(?:What|Where|How|Why|Which|Who)\b[^.?!:\n]*)(?=[.:!\n]|$)'
      | where {|m| ($m.frag | split row --regex '\s+' | where $it != '' | length) >= 2 }
      | each {|m| {n: ($l.index + 1), frag: ($m.frag | str substring 0..<60)} }
    } | flatten
  } | flatten
}

def phrase-cells []: string -> list<record<n: int, cell: string>> {
  card-lines
  | where {|l| not $l.fenced and ($l.text | str trim --left | str starts-with '|') and $l.text !~ '^\s*\|[\s:|-]+$' }
  | each {|l|
    $l.text | str trim | str replace --regex '^\|' '' | str replace --regex '\|$' '' | split row '|'
    | each {|c| $c | str replace --all --regex '`[^`]*`' 'X' | plain | str trim }
    | where {|c| ($c | split row --regex '\s+' | where $it != '' | length) > 4 }
    | each {|c| {n: $l.n, cell: ($c | str substring 0..<50)} }
  } | flatten
}

# A card is made of boundary objects (n3 #1272): its prose, its tables, its
# diagrams. Each kind may have a lint, and the card check runs it on every
# object of that kind in the card; a break names the line it is on.
def card-breaks []: string -> list<string> {
  let text = $in
  if ($text | str trim | is-empty) { return ["empty: a card needs text"] }
  [($text | lint-prose) ($text | lint-tables) ($text | diagrams | each {|d| $d | lint-diagram } | flatten) ($text | lint-pr)] | flatten
}

# prose: whole sentences that say the thing, in plain ASCII
def lint-prose []: string -> list<string> {
  let text = $in
  let opener = $text | first-sentence
  let word = {|re| $re | str replace --all 'WORD' $COUNT_WORD }
  let counted = ($opener =~ (do $word r#'(?i)^(?:WORD|\d+)\b\s+\w'#)) or ($opener =~ (do $word r#'(?i)\bWORD(?:\s+(?:more|other|smaller|bigger|main|real|new|big|key))?\s+(?:things|findings|obstacles|details|points|issues|problems|reasons|gaps|catches|caveats|lessons|takeaways|observations)\b'#))
  let lead_re = do $word r#'(?im)(?:^|(?<=[.!?]\s))(?<lead>WORD\b(?:\s+[\w,'-]+){0,5}?:|WORD\b(?:\s+[\w,'-]+){0,2}?\.)(?=\s|$)'#
  let leads = $text | prose | each {|l|
    $l.text | parse --regex $lead_re | each {|m| {n: $l.n, lead: $m.lead} }
  } | flatten
  [
    (if $counted { [$"counted-opener: the first sentence counts what follows \(\"($opener | str substring 0..<60)\"\); say the thing instead"] } else { [] })
    (if $text =~ '[\x{2013}\x{2014}]' { ["ascii: an em or en dash"] } else { [] })
    ($text | bare-codes | each {|c| $"linked-code: line ($c.n): ($c.code) is not a link; link it and say what, whose, when" })
    ($leads | where {|l| not ($counted and ($opener | str contains ($l.lead | str replace --regex '[.:]+$' ''))) }
      | each {|l| $"counted-lead: line ($l.n): \"($l.lead | str substring 0..<60)\" is only a count; name the items instead" })
    ($text | wh-fragments | each {|w| $"wh-fragment: line ($w.n): \"($w.frag)\" stands in for a noun; name the thing, or ask it as a question" })
  ] | flatten
}

# a table: tabular data, every cell a value
def lint-tables []: string -> list<string> {
  phrase-cells | each {|c| $"table-prose: line ($c.n): \"($c.cell)\" is a phrase; a table is for tabular data, every cell a value, so say it in sentences" }
}

# a pull request's status, <p data-pr data-state> (n3 #1266): its one badge
# is its state's, the first state in this list that holds, the one thing
# between it and merged; /design's pr card page draws the list
const PR_STATES = [
  [state class text say];
  [merged st-info '^merged$' 'merged']
  [closed st-neutral '^closed$' 'closed']
  [draft st-neutral '^draft$' 'draft']
  [conflicts st-error '^conflicts$' 'conflicts']
  [checks-failing st-error '^\d+ checks? failing$' '2 checks failing']
  [checks-running st-neutral '^checks running$' 'checks running']
  [changes-requested st-warn '^changes requested$' 'changes requested']
  [needs-review st-warn '^needs review$' 'needs review']
  [behind st-warn '^behind \S+$' 'behind main']
  [checking st-neutral '^checking$' 'checking']
  [ready st-ok '^ready to merge$' 'ready to merge']
]
def lint-pr []: string -> list<string> {
  $in | lines | enumerate | where {|l| $l.item =~ '<p data-pr=' } | each {|l|
    let state = $l.item | parse -r 'data-state="(?<s>[^"]*)"' | get 0?.s | default ""
    let badges = $l.item | parse -r '<span class="badge (?<c>st-[a-z]+)">(?<t>[^<]*)</span>'
    let want = $PR_STATES | where state == $state | get 0?
    if $want == null {
      [$"pr: line ($l.index + 1): \"($state)\" is not a PR state; data-state is one of ($PR_STATES | get state | str join ', ')"]
    } else if ($badges | length) != 1 {
      [$"pr: line ($l.index + 1): a PR's status has one badge, its state's; this has ($badges | length)"]
    } else if $badges.0.c != $want.class or not ($badges.0.t =~ $want.text) {
      [$"pr: line ($l.index + 1): ($state)'s badge is <span class=\"badge ($want.class)\">($want.say)</span>, not one of class ($badges.0.c) saying \"($badges.0.t)\""]
    } else { [] }
  } | flatten
}

# a card's mermaid diagrams, each with the line its fence opens on
def diagrams []: string -> list<record<n: int, src: string>> {
  let lines = $in | card-lines
  mut rows = []
  mut at = 0  # the line the open diagram's fence is on; 0: none open
  mut src = []
  for l in $lines {
    let t = $l.text | str trim
    if $at == 0 {
      if $t == '```mermaid' { $at = $l.n; $src = [] }
    } else if $t == '```' {
      $rows = ($rows | append {n: $at, src: ($src | str join "\n")})
      $at = 0
    } else {
      $src = ($src | append $l.text)
    }
  }
  $rows
}

# a diagram: one the board's drawer can draw, as the board would draw it
def lint-diagram []: record<n: int, src: string> -> list<string> {
  let d = $in
  let drawer = $env.N3_MERMAID? | default ($here | path join bin n3-mermaid)
  if not ($drawer | path exists) { return [] }
  let run = do { $d.src | ^$drawer check } | complete
  if $run.exit_code == 0 and ($run.stdout | str starts-with "<") { return [] }
  let why = $run.stdout + $run.stderr | lines | where {|l| $l | str trim | is-not-empty } | first | default "no picture"
  [$"diagram: line ($d.n): the board can't draw it: ($why | str substring 0..<120)"]
}

export def check [...cards: path] {
  let found = $cards | each {|f|
    let breaks = try { open --raw $f | card-breaks } catch {|e| [$"unreadable: ($e.msg)"] }
    $breaks | each {|b| print $"($f) ($b)" }
    $breaks | length
  } | math sum
  print $"($cards | length) cards, ($found) breaks"
  if $found > 0 { error make --unspanned {msg: "the card check found breaks"} }
}

# Post a card that isn't in-flight: a done card, an ask (--choices), a
# snooze (--snooze), or a settled card (--settled), which closes a thread by
# saying where each of its tangents went. It runs the card check first and posts nothing while
# the check names a break. n3 itself checks nothing, so this is the check.
export def answer [
  task: string
  file: path
  --choices: list<string> = []   # an ask: these are its choices
  --snooze                       # a wait on something outside: the task goes to Snoozed
  --settled                      # the thread is closed: each tangent closed, or open in a linked thread
] {
  let s = settings
  let text = open --raw $file
  let breaks = $text | card-breaks
  $breaks | each {|b| print $"($file) ($b)" }
  if ($breaks | is-not-empty) { error make {msg: "the card check found breaks; nothing was posted"} }
  let body = if ($choices | is-not-empty) { {text: $text, status: "", choices: $choices} } else if $snooze { {text: $text, status: snoozed} } else if $settled { {text: $text, status: settled} } else { {text: $text, status: done} }
  http post --insecure --content-type application/json $"($s.url)/respond/($task)" $body
}

# Post a clip as answer posts a card: the card check first, and nothing is
# posted while it names a break. A new clip goes in --stack, made from the
# thread --source; with --id it rewrites that clip instead, quietly, as the
# engine's own edits are, so the rewrite files no task in the clip's stacks.
# A rewrite that is upkeep (a count, a progress line) passes --still, and its
# documents keep their place among the most recent (n3 #4081).
export def clip [
  file: path
  --stack: int    # the document a new clip goes in
  --source: int   # the thread the clip was made from
  --id: int       # rewrite this clip
  --html          # the clip is HTML, not Markdown
  --still         # a rewrite that leaves its documents' time as it was
] {
  let s = settings
  let text = open --raw $file
  let breaks = $text | card-breaks
  $breaks | each {|b| print $"($file) ($b)" }
  if ($breaks | is-not-empty) { error make {msg: "the card check found breaks; nothing was posted"} }
  let src = if $source == null { {} } else { {source: $source} }
  if $id != null {
    http post --insecure --content-type application/json $"($s.url)/clips/($id)" ({clip_text: $text quiet: true} | merge $src | if $still { insert still true } else { $in })
  } else {
    http post --insecure --content-type application/json $"($s.url)/clips" ({text: $text type: (if $html { "html" } else { "Markdown" }) stack: $stack} | merge $src)
  }
}

# The contract (contract.json): tests/contract.py checks each promise in
# WebKit on a throwaway n3 with a fresh store (port 3098), and the last on a
# copy of the real store (3099), then stops both. Its stores and logs are
# in local/contract, a short path, as a store's socket needs one.
export def contract [] {
  let s = settings
  let venv = $nu.home-dir | path join .local share webkit-test bin python
  let py = $env.N3_PYTHON? | default (if ($venv | path exists) { $venv } else { "python3" })
  let work = $s.local | path join contract
  mkdir $work
  ^$py -I ($s.here | path join tests contract.py) $s.here $work
}

# Land a change, this host's own or the others' (n3 #917, #1190). Every
# host commits and pushes to the same main on GitHub; nothing reaches the
# running board half done. This host's commits, and a branch's when given
# (one made in a worktree off main), are rebased onto GitHub's main on the
# branch reconcile, in a worktree (local/reconcile), and the contract runs
# there against a copy of the live store. Only when every promise passes
# does main move to it, get pushed, and the board reload. A conflict or a
# failed promise leaves main and the board as they were.
export def update [
  branch?: string  # a branch of this host's change, made off main in a worktree
] {
  let s = settings
  cd $s.here
  if (^git status --porcelain --untracked-files=no | str trim) != "" { error make {msg: "uncommitted changes here: commit them first"} }
  if $branch != null and (do { ^git merge-base --is-ancestor HEAD $branch } | complete | get exit_code) != 0 { error make {msg: $"($branch) isn't built on this host's main: make it off main"} }
  ^git fetch -q origin main
  let behind = ^git rev-list --count HEAD..origin/main | into int
  let ahead = ^git rev-list --count origin/main..HEAD | into int
  if $behind == 0 and $branch == null {
    if $ahead > 0 { ^git push -q origin HEAD:main }
    print $"up to date with GitHub; pushed ($ahead) commit\(s\) of this host's"
    return
  }
  let from = $branch | default "HEAD"
  let mine = ^git rev-list --count $"origin/main..($from)" | into int
  let wt = $s.local | path join reconcile
  if ($wt | path exists) { ^git worktree remove --force $wt }
  ^git worktree add -q -B reconcile $wt $from
  let rebase = do { cd $wt; ^git rebase -q origin/main } | complete
  if $rebase.exit_code != 0 {
    let files = do { cd $wt; ^git diff --name-only --diff-filter=U } | complete | get stdout | lines
    do { cd $wt; ^git rebase --abort } | complete | ignore
    ^git worktree remove --force $wt
    error make {msg: $"($behind) commit\(s\) on GitHub conflict with this host's, in: ($files | str join ', '). Nothing changed here."}
  }
  print $"rebased ($mine) commit\(s\) of this host's onto ($behind) from GitHub; checking the contract"
  let check = do { cd $wt; with-env {N3_REAL_STORE: $s.store} { ^nu -c "use engine.nu; engine contract" } } | complete
  if $check.exit_code != 0 {
    ^git worktree remove --force $wt
    # the failures go in the error itself: a print before an error can be lost
    let failed = $check.stdout | lines | where {|l| $l | str starts-with "FAIL" } | str join "\n"
    # a contract that stopped before its checks prints no FAIL line, only its error
    let failed = if ($failed | is-empty) { $check.stderr | lines | last 1 | str join "" } else { $failed }
    error make {msg: $"a promise failed on the reconciled code, so nothing changed here:\n($failed)"}
  }
  # main takes the verified branch: this host's commits, now on top of
  # GitHub's (main was checked clean above, so --keep loses nothing)
  ^git reset -q --keep reconcile
  ^git worktree remove --force $wt
  ^git push -q origin HEAD:main
  reload
  print $"landed: main is (^git rev-parse --short HEAD | str trim), pushed, and the board reloaded"
}

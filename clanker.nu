# The clanker's commands for n3: run the board, wait on it, read a thread,
# check and post a card, and keep a list of the processes it starts.
#
#   use clanker.nu
#   clanker start          the board in the background, unless one answers
#   clanker stop           stop what clanker start started
#   clanker reload         stop, then start: loads an edit to serve.nu
#   clanker lacks          what the board uses that this machine lacks, and how to get each
#   clanker fetch [part..] download what this machine lacks, or each part named, from its release
#   clanker relaunch <cmd> start the clanker again in its own terminal, the board's last column, which outlives a reload
#                         (--folder <path> starts it there, not in this folder)
#   clanker wait [frame]   the new requests, follow-ups and answers, with their threads,
#                         after the frame of the last one that has a card
#   clanker thread <id>    a card's thread and the reminder, before writing a card
#   clanker inflight       every thread not cleared whose last card is in flight
#   clanker check <f..>    the card check on card files, one line per break
#   {..} | clanker answer <id>   post a card, a record, once it passes the card and shape checks; fold: folds the thread too
#   clanker spawn          start a long-running process on the clanker's list
#   clanker stop <pid>     stop a process on that list, if the pid still runs it
#   clanker procs          the list, and whether each is still running
#   clanker pr <repo> <n>  a pull request's stack: its status, description, lines by area and diffs
#   clanker contract       check every promise in contract.json, before a commit
#   clanker update [br]    land a branch, and what other hosts pushed: checked, vetted, then pushed
#   clanker vet [range]    what a push would leak: paths, Stardust, deny list, board text, media, gitleaks, Haiku
#
# Settings come from the environment:
#
#   N3_PORT   the port (3093)
#   N3_STORE  the xs store (./store, beside this file)
#   N3_TLS    a PEM with the certificate and its key, to serve https;
#             default ~/.config/n3/combined.pem when it exists, else http
#   N3_URL    where the board is reached from here (from the port and TLS)
#   N3_LOCAL  this host's own folder: the board's log and pid, the cursor,
#             the clanker's process list, and the board's snapshot and client
#             log (./local, beside this file)
#   N3_PYTHON a Python with Playwright and its WebKit, for clanker contract
#             (~/.local/share/webkit-test/bin/python when it exists)
#   N3_MERMAID the diagram drawer (./bin/n3-mermaid)
#   N3_RELEASES what clanker fetch downloads, and from where (./releases.json)
#   N3_EVAL   1 to have the board run the Nushell posted to /eval (README,
#             Remote eval); off unless set

const here = path self .

use area.nu
use shapes.nu

export def settings []: nothing -> record {
  let port = $env.N3_PORT? | default 3093 | into int
  let pem = $nu.home-dir | path join .config n3 combined.pem
  let tls = if 'N3_TLS' in $env { $env.N3_TLS } else if ($pem | path exists) { $pem } else { '' }
  let scheme = if ($tls | is-empty) { 'http' } else { 'https' }
  let local = $env.N3_LOCAL? | default ($here | path join local)
  # nu_plugin_ghostty, which gives the board its drop-down terminal (n3
  # #5693), where this host has it: N3_GHOSTTY, or local/nu_plugin_ghostty,
  # a link to the plugin's build. Empty where there is none.
  let plugin = $local | path join nu_plugin_ghostty
  # nu_plugin_diff, which colours the code in a diff (rows.nu), where this
  # host has it: N3_DIFF, or local/nu_plugin_diff. Empty where there is none.
  let diffs = $local | path join nu_plugin_diff
  # nu-plugin-server, which keeps the terminal plugin running across a
  # reload, so the terminal and its shell outlive the board (n3 #5764), where
  # this host has it: N3_PLUGIN_SERVER, or local/nu-plugin-server, the one
  # clanker fetch downloads or a link to a build, or the first on PATH or in
  # ~/.cargo/bin, where cargo install puts it. Empty where there is none.
  let server = $local | path join nu-plugin-server
  # The http-nu the board and the contract run on: N3_HTTP_NU, or
  # local/http-nu, the one clanker fetch downloads or a link to a build this
  # host keeps for n3 alone, or the first on PATH or in ~/.cargo/bin (n3
  # #5662).
  let http_nu = $local | path join http-nu
  # The Python clanker contract runs, with Playwright and its WebKit:
  # N3_PYTHON, or the venv in ~/.local/share/webkit-test, or python3.
  let venv = $nu.home-dir | path join .local share webkit-test bin python
  {
    here: $here
    port: $port
    store: ($env.N3_STORE? | default ($here | path join store))
    tls: $tls
    url: ($env.N3_URL? | default $"($scheme)://127.0.0.1:($port)")
    local: $local
    ghostty: ($env.N3_GHOSTTY? | default (if ($plugin | path exists) { $plugin } else { '' }))
    diff: ($env.N3_DIFF? | default (if ($diffs | path exists) { $diffs } else { '' }))
    plugin_server: ($env.N3_PLUGIN_SERVER? | default (if ($server | path exists) { $server } else { installed nu-plugin-server | default '' }))
    http_nu: ($env.N3_HTTP_NU? | default (if ($http_nu | path exists) { $http_nu } else { installed http-nu | default http-nu }))
    mermaid: ($env.N3_MERMAID? | default ($here | path join bin n3-mermaid))
    python: ($env.N3_PYTHON? | default (if ($venv | path exists) { $venv } else { "python3" }))
  }
}

# A program on PATH, or in ~/.cargo/bin, where cargo install and cargo
# binstall put it, which a new shell's PATH often lacks; null where neither.
def installed [name: string]: nothing -> any {
  let cargo = $nu.home-dir | path join .cargo bin $name
  which $name | get 0?.path | default (if ($cargo | path exists) { $cargo } else { null })
}

# What clanker fetch downloads, and from where (releases.json, or
# N3_RELEASES): each program's GitHub release and its file for each system,
# with that file's sha256. None where the file is missing.
def releases []: nothing -> record {
  let f = $env.N3_RELEASES? | default ($here | path join releases.json)
  if ($f | path exists) { open $f } else { {base: '' parts: {}} }
}

# This machine as the releases name it: darwin-arm64, linux-amd64 or
# linux-arm64, or '' where there are none for it.
def target []: nothing -> string {
  let os = {macos: darwin, linux: linux} | get -o $nu.os-info.name
  let arch = {aarch64: arm64, x86_64: amd64} | get -o $nu.os-info.arch
  if $os == null or $arch == null { '' } else { $"($os)-($arch)" }
}

# Where clanker fetch puts each program: where settings looks for it first.
# A program whose place the environment names (N3_HTTP_NU and the rest) is
# the operator's, and is never downloaded over.
def places [s: record]: nothing -> record {
  {
    http-nu: (if 'N3_HTTP_NU' in $env { '' } else { $s.local | path join http-nu })
    nu_plugin_ghostty: (if 'N3_GHOSTTY' in $env { '' } else { $s.local | path join nu_plugin_ghostty })
    nu_plugin_diff: (if 'N3_DIFF' in $env { '' } else { $s.local | path join nu_plugin_diff })
    nu-plugin-server: (if 'N3_PLUGIN_SERVER' in $env { '' } else { $s.local | path join nu-plugin-server })
    n3-mermaid: (if 'N3_MERMAID' in $env { '' } else { $s.mermaid })
  }
}

# Why the http-nu found won't do for the terminal programs fetched beside
# it, or '' where it will: it bundles another Nushell than releases.json's
# nushell, which nu-plugin-server is built for, and clanker fetch has an
# http-nu that bundles it. Only where it would fetch one.
def stale-http-nu [s: record]: nothing -> string {
  let r = releases
  let wants = $r.nushell? | default ''
  let p = $r.parts | get -o http-nu
  if ($wants | is-empty) or $p == null or ((places $s).http-nu | is-empty) or ($p.sha256 | get -o (target) | is-empty) { return '' }
  let said = do { ^$s.http_nu eval -c 'version | get version' } | complete
  let has = if $said.exit_code == 0 { $said.stdout | str trim | split row . | first 2 | str join . } else { '' }
  if $has == $wants { return '' }
  $"($s.http_nu) bundles Nushell (if ($has | is-empty) { 'too old to say which' } else { $has }), and n3's terminal programs are built for ($wants): clanker start fetches http-nu ($p.tag) into local/"
}

# What the board uses that this machine lacks, each with the line that gets
# it: clanker fetch where its release has a file for this system, and how to
# build or install it besides. The board needs http-nu, and runs without
# the rest: the terminal plugin and nu-plugin-server give it terminals that
# outlive a reload, and n3-mermaid draws its diagrams. clanker contract's
# Python is for changing n3, and clanker contract says how to get it.
export def lacks []: nothing -> table<part: string, needed: bool, fetch: bool, get: string> {
  let s = settings
  let r = releases
  let t = target
  let at = places $s
  let found = {|p| ($p | is-not-empty) and (($p | path exists) or (which $p | is-not-empty)) }
  [
    [part needed have build];
    [http-nu true (do $found $s.http_nu) "eget cablehead/http-nu, or brew install cablehead/tap/http-nu, or cargo binstall http-nu"]
    [nu_plugin_ghostty false (do $found $s.ghostty) "build it with Zig as https://github.com/cablehead/nu_plugin_ghostty says, then link it as local/nu_plugin_ghostty"]
    [nu_plugin_diff false (do $found $s.diff) "build it with Rust as https://github.com/cablehead/nu_plugin_diff says, then link it as local/nu_plugin_diff"]
    [nu-plugin-server false (do $found $s.plugin_server) "with Rust 1.97.1 or later, cargo install --locked --git https://github.com/cablehead/nu-plugin-server nu-plugin-server"]
    [n3-mermaid false ($s.mermaid | path exists) "with Rust 1.95 or later, cd tools/n3-mermaid && cargo build --release && mkdir -p ../../bin && cp target/release/n3-mermaid ../../bin/"]
  ] | where not have | each {|l|
    let p = $r.parts | get -o $l.part
    let fetch = ($at | get $l.part | is-not-empty) and $t != '' and ($p != null) and ($p.sha256 | get -o $t | is-not-empty)
    {part: $l.part, needed: $l.needed, fetch: $fetch, get: (if $fetch { $"clanker fetch ($l.part), or ($l.build)" } else { $l.build })}
  }
}

# Downloads each program the board uses that this machine lacks, or each
# part named, from its GitHub release (releases.json), into its place:
# local/, or bin/ for n3-mermaid. Each file is checked against its sha256
# in releases.json before it is used; one that doesn't match is deleted, and
# nothing replaces what was there. A part with no file for this system, or
# whose place the environment names, is left for its build line in clanker
# lacks. Says what it did with each, one line each.
export def fetch [
  ...parts: string  # http-nu, nu_plugin_ghostty, nu_plugin_diff, nu-plugin-server or n3-mermaid; every part lacked when none
] {
  let s = settings
  let r = releases
  let t = target
  let at = places $s
  let names = if ($parts | is-empty) { lacks | where fetch | get part } else { $parts }
  for name in $names {
    let p = $r.parts | get -o $name
    let dest = $at | get -o $name | default ''
    let sum = if $p == null or $t == '' { '' } else { $p.sha256 | get -o $t | default '' }
    if $p == null or $dest == '' or $sum == '' {
      print $"($name): nothing to fetch, (if $p == null { 'as releases.json names no such part' } else if $dest == '' { 'as the environment names its place' } else { $'as releases.json has no file of it for (if $t == "" { "this system" } else { $t })' })"
      continue
    }
    let file = $p.file | str replace -a '{target}' $t
    let url = $"($r.base)/($p.repo)/releases/download/($p.tag)/($file)"
    let tmp = $"($dest).download"
    mkdir ($dest | path dirname)
    rm -f $tmp
    let got = try { http get --raw --max-time 600sec $url | save -f $tmp; '' } catch {|e| $e.msg }
    if $got != '' { rm -f $tmp; print $"($name): couldn't download ($url): ($got)"; continue }
    let have = open --raw $tmp | hash sha256
    if $have != $sum {
      rm -f $tmp
      print $"($name): refused ($url): its sha256 is ($have), and releases.json expects ($sum)"
      continue
    }
    # a tarball holds the program at `inside`
    let unpack = $"($dest).unpack"
    if ($p.inside? | is-not-empty) {
      rm -rf $unpack; mkdir $unpack
      ^tar -xzf $tmp -C $unpack
      ^mv -f ($unpack | path join $p.inside) $tmp
      rm -rf $unpack
    }
    ^chmod +x $tmp
    ^mv -f $tmp $dest
    print $"($name): fetched ($p.tag) for ($t) to ($dest)"
  }
}

# Starts a command detached from this shell, so it outlives the session that
# started it. macOS has no setsid command, so perl's POSIX::setsid does it
# there.
def --wrapped detach [log: string, ...cmd: string]: nothing -> int {
  with-env {N3_LOG: $log} { ^sh -c 'if command -v setsid > /dev/null; then set -- setsid "$@"; else set -- perl -MPOSIX -e "POSIX::setsid(); exec @ARGV or die" "$@"; fi; "$@" >> "$N3_LOG" 2>&1 < /dev/null & echo $!' sh ...$cmd } | str trim | into int
}

def warn-terminals [s: record]: nothing -> nothing {
  let lack = terminals-lack $s
  if $lack != "" { print $lack }
}

def alive [pid: int]: nothing -> bool { ps | where pid == $pid | is-not-empty }

# What the board says where the plugin it loaded is too old for its
# terminals (terminal.nu outdated), or "" where it isn't.
def terminals-lack [s: record]: nothing -> string {
  let r = try { http get --insecure --allow-errors --full --max-time 5sec $"($s.url)/term/win?top=0&h=1" } catch { return "" }
  if $r.status == 409 { $r.body } else { "" }
}

def answering [s: record]: nothing -> bool {
  try { http head --insecure --max-time 2sec $"($s.url)/ping" | ignore; true } catch { false }
}

export def start [] {
  let s = settings
  # what this machine lacks first (README, Getting started): what the board
  # needs is fetched from its release, and on a new machine the rest too, so
  # one command sets it up. A machine is new to n3 until a board has started
  # here, which makes the local folder.
  let new = not ($s.local | path exists)
  if $new { print "n3 has not run on this machine before: clanker start fetches what it lacks, and CLANKER.md's A new machine says the rest" }
  let want = lacks | where {|l| $l.fetch and ($new or $l.needed) } | get part
  # an http-nu found on a new machine that bundles another Nushell than the
  # terminal programs are built for is replaced by the one they are built
  # with, in local/, which settings looks in first
  let stale = if $new and ('http-nu' not-in $want) { stale-http-nu $s } else { '' }
  if ($stale | is-not-empty) { print $stale }
  let want = $want | append (if ($stale | is-not-empty) { [http-nu] } else { [] })
  if ($want | is-not-empty) { fetch ...$want }
  # what it fetched is found from here on
  let s = settings
  let lack = lacks
  for l in ($lack | where not needed) { print $"n3 runs without ($l.part), which this machine lacks; to get it: ($l.get)" }
  if (answering $s) { print $"n3 already on ($s.url)"; warn-terminals $s; return }
  for l in ($lack | where needed) { error make --unspanned {msg: $"n3 needs ($l.part), which this machine lacks; to get it: ($l.get)"} }
  mkdir $s.local
  let log = $s.local | path join server.log
  cd $s.here
  let tls = if ($s.tls | is-empty) { [] } else { [--tls $s.tls] }
  # a plugin too old to open terminals by name isn't loaded, and the board
  # says so (terminal.nu); what runs in its terminals under nu-plugin-server
  # runs on until clanker fetch replaces it and the board reloads
  let outdated = plugin-outdated $s
  let plugin = if ($s.ghostty | is-empty) or $outdated { [] } else { [--plugin (terminal-plugin $s)] }
  let old_diff = diff-outdated $s
  if $old_diff { print "nu_plugin_diff here is older than n3 needs, so diffs show without their code's colours: clanker fetch nu_plugin_diff, then clanker reload" }
  let plugin = $plugin | append (if ($s.diff | is-empty) or $old_diff { [] } else { [--plugin $s.diff] })
  # One log, local/server.log, as JSON lines: every request, with its
  # headers, so the user agent tells your devices apart (n3 #4163). A start
  # adds to it.
  # The board is told this host's local folder, where it keeps its snapshot
  # and client log. A board started without N3_LOCAL keeps no snapshot.
  let pid = with-env {N3_LOCAL: $s.local N3_GHOSTTY_OUTDATED: (if $outdated { "1" } else { "" })} { detach $log $s.http_nu --datastar-rocket --services --log-format jsonl ...$tls ...$plugin --store $s.store $"127.0.0.1:($s.port)" serve.nu }
  $pid | into string | save -f ($s.local | path join server.pid)
  for _ in 1..60 {
    if (answering $s) { list-terminal $s; print $"n3 on ($s.url), pid ($pid), log ($log)"; warn-terminals $s; return }
    if not (alive $pid) { break }
    sleep 250ms
  }
  let tail = if ($log | path exists) { open --raw $log | lines | last 20 | str join "\n" } else { '' }
  error make {msg: $"n3 did not come up on ($s.url); the end of ($log):\n($tail)"}
}

export def reload [] { stop; start }

# Starts the clanker again in the clanker's terminal, the board's last column,
# so it outlives the terminal it was started in, and every reload of the
# board (README, Getting started; n3 #5764, #6918). It types `cd <this
# folder>; <command>`, or the folder --folder names for a clanker started in
# another one, into that terminal, opening one if none is open, as the
# page does (terminal.nu), and returns once the command runs there. The
# drop-down's terminal is the person's, and it types nothing there. It
# refuses where nu-plugin-server doesn't hold the board's terminals, as an
# clanker in one would end at the next reload, and where something already
# runs in the clanker's terminal, which would take the keys. Run from the
# clanker's terminal, it says the clanker is there already, and types nothing.
# With --pipeline, the command is an adapter in adapters/ or a command that
# speaks the neutral pipeline format, and the line is
# clanker feed | <command> | clanker show (n3 #7098).
export def --wrapped relaunch [
  --folder: path  # the folder to start the clanker in, where it started somewhere other than this one
  --pipeline  # run the command as the adapter of a pipeline, clanker feed | <command> | clanker show (n3 #7098)
  ...command  # the command that starts the clanker, as the person typed it, its flags too
] {
  let command = $command | each { into string }
  let s = settings
  if ($command | is-empty) { error make --unspanned {msg: "clanker relaunch <command>: give the command that starts the clanker"} }
  let command = if $pipeline {
    let first = $command.0
    let cand = $s.here | path join adapters $first
    if (not ($first | str contains '/')) and ($first not-in ['.' '..']) and (($cand | path type) == file) and ((do { ^test -x $cand } | complete | get exit_code) == 0) {
      [$cand] | append ($command | skip 1)
    } else { $command }
  } else { $command }
  let folder = if $folder == null { $s.here } else { $folder | path expand }
  if ($folder | path type) != dir { error make --unspanned {msg: $"clanker relaunch --folder ($folder): no such folder"} }
  let missing = [[nu_plugin_ghostty $s.ghostty] [nu-plugin-server $s.plugin_server]] | where {|m| $m.1 | is-empty } | each { get 0 }
  if ($missing | is-not-empty) {
    error make --unspanned {msg: $"clanker relaunch needs ($missing | str join ' and '), which this machine lacks: without it the clanker's terminal, and a clanker in it, end at the next reload. clanker lacks says how to get it."}
  }
  if not (answering $s) { error make --unspanned {msg: $"no board answers on ($s.url): run clanker start first"} }
  let pidfile = $s.local | path join terminal.sock.pid
  let server = if ($pidfile | path exists) { open --raw $pidfile | str trim | into int } else { 0 }
  if $server == 0 or not (command-of $server | default '' | str ends-with ' --serve') {
    error make --unspanned {msg: "the board loaded its terminals without nu-plugin-server, so a clanker in one would end at the next reload: run clanker reload, then clanker relaunch again"}
  }
  # the clanker's terminal runs its shell under one named n3-clanker
  # (terminal.nu start), the drop-down's doesn't
  let shell = {|| under $server | where args =~ ' n3-(clanker|engine)$' | get 0?.pid }
  # a clanker already in the clanker's terminal has nothing to move
  let sh = do $shell
  if $sh != null and (under $sh | where pid == $nu.pid | is-not-empty) { print "the clanker already runs in the clanker's terminal"; return }
  let cmd = $command | each { shell-word } | str join ' '
  let line = if $pipeline {
    # feed and show run on this folder's clanker.nu, wherever the harness
    # runs, with this board's settings, which the terminal's shell may lack
    let n3 = {|c| [/usr/bin/env $"N3_PORT=($s.port)" $"N3_STORE=($s.store)" $"N3_LOCAL=($s.local)" $"N3_URL=($s.url)" $"N3_TLS=($s.tls)" $nu.current-exe -c $"use ($s.here | path join clanker.nu); clanker ($c)"] | each { shell-word } | str join ' ' }
    $"cd ($folder | shell-word); (do $n3 feed) | ($cmd) | (do $n3 show)"
  } else { $"cd ($folder | shell-word); ($cmd)" }
  let lack = terminals-lack $s
  if $lack != "" { error make --unspanned {msg: $lack} }
  let opened = try { http post --insecure --content-type application/json $"($s.url)/term/clanker/open" {} } catch {
    error make --unspanned {msg: "the board has no terminal: it didn't load nu_plugin_ghostty. Run clanker reload, then clanker relaunch again."}
  }
  let sh = do $shell
  if $sh == null { error make --unspanned {msg: "the board opened the clanker's terminal, but its shell isn't under nu-plugin-server: run clanker reload, then clanker relaunch again"} }
  # depth 1 is the terminal's shell, 2 and on what it runs; nu starts the
  # plugins its config names, which take no keys
  let running = {|| under $sh | where depth > 1 and args !~ 'nu_plugin_' }
  # a new terminal's shell takes keys once it has drawn its prompt: its rows
  # the same for half a second. Before that, nu still prints its banner, and
  # a Ctrl-C would reach it and its sh as a signal.
  if (date now | into int) // 1_000_000 - $opened.started < 15_000 {
    mut last = ''
    for _ in 1..30 {
      let now = term-text $s
      if ($now | str trim | is-not-empty) and $now == $last { break }
      $last = $now
      sleep 500ms
    }
  }
  let before = do $running
  if ($before | is-not-empty) {
    error make --unspanned {msg: $"the clanker's terminal is running `($before.0.args)`, which would take the keys: end it there, then clanker relaunch again"}
  }
  # one frame a line, as the page posts them (terminal.nu input), after a
  # Ctrl-C: the line editor drops what was half typed there and leaves any
  # mode it was in. In vi's normal mode, the line's first letters were read
  # as commands until its s, and `cd /Us` went missing (n3 #6983).
  # Nushell 0.118 drops what arrives in the same read as the Ctrl-C, so the
  # line follows it in a write of its own.
  let type = {|t| http post --insecure --content-type text/plain $"($s.url)/term/clanker/input" ({t: text, s: $t} | to json -r) | ignore }
  do $type (char --integer 3)
  sleep 300ms
  do $type $"($line)\r"
  for _ in 1..60 {
    let now = do $running
    if ($now | is-not-empty) {
      # still running a second on, so it didn't fail at once
      sleep 1sec
      let p = do $running | sort-by depth | get 0?
      if $p == null { break }
      print $"the clanker's terminal runs `($line)`, as pid ($p.pid)"
      print $"its last rows:\n(term-text $s | lines | where {|l| $l | str trim | is-not-empty } | last 8 | str join "\n")"
      return
    }
    sleep 250ms
  }
  error make --unspanned {msg: $"typed `($line)` into the clanker's terminal, but nothing runs there; its last rows:\n(term-text $s | lines | where {|l| $l | str trim | is-not-empty } | last 8 | str join "\n")"}
}

# A word as both nu and sh read it: bare when it is plain, else in single
# quotes, which neither shell lets hold a single quote.
def shell-word []: string -> string {
  let w = $in
  if $w =~ '^[A-Za-z0-9_./:=,+-]+$' { return $w }
  if ($w | str contains "'") { error make --unspanned {msg: $"clanker relaunch can't type ($w) for the terminal's shell: it holds a single quote"} }
  $"'($w)'"
}

# Every process under pid root, each with its depth below it.
def under [root: int]: nothing -> table<pid: int, depth: int, args: string> {
  let all = ^ps -A -o pid= -o ppid= -o args= | lines | parse --regex '^\s*(?<pid>\d+)\s+(?<ppid>\d+)\s+(?<args>.*)$' | into int pid ppid
  mut found = []
  mut level = [$root]
  mut depth = 0
  while ($level | is-not-empty) {
    $depth += 1
    let parents = $level
    let kids = $all | where ppid in $parents
    $found = $found | append ($kids | select pid args | insert depth $depth)
    $level = $kids | get pid
  }
  $found
}

# The clanker's terminal's rows as text, the last 60 of them.
def term-text [s: record]: nothing -> string {
  let at = try { http get --insecure $"($s.url)/term/clanker/win?top=0&h=1" } catch { return "" }
  let top = [0 (($at.total? | default 0) - 60)] | math max
  let w = try { http get --insecure $"($s.url)/term/clanker/win?top=($top)&h=60" } catch { return "" }
  # a row a line, its colours as inline elements
  let text = $w.html? | default "" | str replace --all --regex '<[^>]+>' ''
  $text | parse --regex '&#(?<n>\d+);' | get n | uniq
  | reduce --fold $text {|n, t| $t | str replace --all $"&#($n);" (char --integer ($n | into int)) }
  | str replace --all '&lt;' '<' | str replace --all '&gt;' '>' | str replace --all '&quot;' '"' | str replace --all '&amp;' '&'
}

# Whether this host's plugin is from before terminals were opened by name (n3
# #7703, nu_plugin_ghostty v0.3.0), asked of the plugin itself.
def plugin-outdated [s: record]: nothing -> bool {
  if ($s.ghostty | is-empty) { return false }
  let r = do { ^$s.http_nu eval --plugin $s.ghostty -c 'scope commands | where name == "ghostty open" | is-not-empty' } | complete
  ($r.stdout | str trim) == "false"
}

# Whether this host's nu_plugin_diff is from before --ignore-whitespace
# (v0.3.0), which rows.nu names.
def diff-outdated [s: record]: nothing -> bool {
  if ($s.diff | is-empty) { return false }
  let r = do { ^$s.http_nu eval --plugin $s.diff -c 'scope commands | where name == "diff open" | get signatures | to json | str contains "ignore-whitespace"' } | complete
  ($r.stdout | str trim) == "false"
}

# The terminal plugin as the board loads it. Where this host has
# nu-plugin-server, a script in local/plugins runs the plugin through it: the
# first board starts a server that holds the plugin, and the terminals and
# their shells, so a reload or a stop of the board leaves them running, and
# the next board finds them (n3 #5764). The socket is local/terminal.sock, so
# each board, with a local folder of its own, has terminals of its own. A
# rebuilt plugin, or a rebuilt server, replaces the running server at the
# next start, ending its terminals. Elsewhere, the plugin itself, whose
# terminals end with the board.
def terminal-plugin [s: record]: nothing -> string {
  if ($s.plugin_server | is-empty) { return $s.ghostty }
  let dir = $s.local | path join plugins
  mkdir $dir
  # the script's name is the plugin's: nu takes a plugin's name from its file
  let script = $dir | path join nu_plugin_ghostty
  let q = {|p| $"'($p | str replace -a "'" "'\\''")'" }
  let text = ([
    "#!/bin/sh"
    "# Written by clanker start: the terminal plugin through nu-plugin-server (n3 #5764)."
    $"export NU_PLUGIN_SERVER_SOCKET=(do $q ($s.local | path join terminal.sock))"
    $"exec (do $q $s.plugin_server) (do $q $s.ghostty) \"$@\""
  ] | str join "\n") + "\n"
  if not ($script | path exists) or (open --raw $script) != $text {
    $text | save -f $script
    ^chmod +x $script
  }
  $script
}

# The terminal's server, once the board has started it, goes on the clanker's
# list, so clanker procs shows it and clanker stop <pid> ends it, with its
# terminals. clanker stop without a pid stops only the board.
def list-terminal [s: record] {
  if ($s.plugin_server | is-empty) or ($s.ghostty | is-empty) { return }
  let pidfile = $s.local | path join terminal.sock.pid
  if not ($pidfile | path exists) { return }
  let pid = open --raw $pidfile | str trim | into int
  let dir = procs-dir $s
  let file = $dir | path join $"($pid).json"
  if ($file | path exists) { return }
  let line = command-of $pid
  if $line == null { return }
  mkdir $dir
  {pid: $pid, cmd: $line, task: "board", why: "the board's terminals: nu-plugin-server holding nu_plugin_ghostty", started: (date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%SZ")} | to json | save -f $file
}

export def stop [
  pid?: int  # a process clanker procs lists; without one, the board
] {
  let s = settings
  if $pid != null { stop-listed $s $pid; return }
  let file = $s.local | path join server.pid
  if not ($file | path exists) { print "no pid file: the board was not started by clanker start"; return }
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

def command-of [pid: int]: nothing -> any {
  let r = do { ^ps -ww -o args= -p $pid } | complete
  if $r.exit_code != 0 { return null }
  let line = $r.stdout | str trim
  if ($line | is-empty) { null } else { $line }
}

def group-pids [pgid: int]: nothing -> list<int> {
  ^ps -A -o pid= -o pgid= | lines | each {|l| $l | str trim | split row -r '\s+' } | where {|r| ($r | length) == 2 and ($r.1 | into int) == $pgid } | each {|r| $r.0 | into int }
}

export def --wrapped spawn [
  task: string    # the task it is for
  --why: string   # what it is for, in a few words
  ...cmd         # the command, after --
]: nothing -> int {
  let cmd = $cmd | each {|a| $a | into string } | if ($in | first) == '--' { skip 1 } else { $in }
  if ($cmd | is-empty) { error make --unspanned {msg: "clanker spawn <task> --why \"...\" -- <command>: no command given"} }
  if ($why | is-empty) { error make --unspanned {msg: "clanker spawn needs --why: what the process is for, so the next run knows"} }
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

# Stops a listed process only if the pid still runs the command it was listed
# with: SIGTERM to it and the group it leads, then SIGKILL after 5 s.
def stop-listed [s: record, pid: int] {
  let file = procs-dir $s | path join $"($pid).json"
  if not ($file | path exists) { error make --unspanned {msg: $"pid ($pid) is not on the clanker's list \(no local/procs/($pid).json\), so it is not the clanker's to stop: nothing was signalled. clanker procs lists what is."} }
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

# The clanker reads the board's own stream. It keeps the id of the last frame it
# has seen, the cursor, in local/cursor-<port> (n3 #812), and is handed all the
# events after it together, so a request and the "never mind" after it are read
# as one.
def cursor-file [s: record]: nothing -> string { $s.local | path join $"cursor-($s.port)" }

# With no cursor yet, start from the newest frame, so only what comes next
# counts.
def cursor [s: record]: nothing -> string {
  let file = cursor-file $s
  if not ($file | path exists) {
    ^curl -s --max-time 5 --unix-socket ($s.store | path join sock) "http://localhost/?last=1" | from json | get id | save $file
  }
  open --raw $file | str trim
}

# The board's requests, follow-ups and answers after a frame: every one there
# is, or the next to come when there is none. The store sends xs.threshold
# after the last frame it holds. Each curl runs with a short timeout so a
# killed nu leaves no stray follower, and the loop reconnects after a timeout
# or board restart (clanker reload).
def events-after [s: record, frame: string] {
  loop {
    let t0 = date now
    mut new = []
    mut live = false
    try {
      for l in (^curl -sN --max-time 3 --unix-socket ($s.store | path join sock) $"http://localhost/?follow=true&after=($frame)" | lines) {
        let f = try { $l | from json } catch { continue }
        match ($f.topic? | default "") {
          "n3.request" | "n3.answer" => { $new ++= [$f] }
          "xs.threshold" => { $live = true }
        }
        if $live and ($new | is-not-empty) { break }
      }
    } catch { null }
    if ($new | is-not-empty) { return ($new | each {|ev| event-item $s $ev }) }
    if ((date now) - $t0) < 1sec { sleep 1sec }
  }
}

# What the clanker is handed: each event on a line of its own, then each thread
# they are on, once.
def prompt-of [events: list]: nothing -> string {
  let threads = $events | each {|e| task-of $e } | compact | uniq | each {|t| thread $t }
  [($events | each {|e| $e | to json -r } | str join "\n") ...$threads] | str join "\n\n"
}

# Prints the new events. It never moves the cursor past them itself: the clanker
# names the last one it has a card on when it waits again, so one it was handed
# and did nothing about comes again.
export def wait [
  seen?: string  # the frame of the last event the clanker has a card on
] {
  let s = settings
  if $seen != null {
    if $seen !~ '^[0-9a-z]{25}$' { error make -u {msg: $"($seen) is not a frame's id, which each event clanker wait prints begins with"} }
    $seen | save -f (cursor-file $s)
  }
  print (prompt-of (events-after $s (cursor $s)))
}

# One of the board's events, a request, a follow-up or an answer, as clanker wait
# prints it and clanker feed sends it.
def event-item [s: record, ev: record]: nothing -> record {
  let m = $ev.meta? | default {}
  let cards = http get --insecure $"($s.url)/cards.json"
  if $ev.topic == "n3.answer" {
    let c = $cards | where id == ($m.card | into int) | get 0?
    {frame: $ev.id type: answer id: ($m.card | into string) re: ($c.re? | default "") answer: $m.answer images: ($m.images? | default [])}
  } else {
    let c = $cards | where {|c| $c.kind == request and $c.at == ($m.at? | default "") and $c.text == ($m.text? | default "") } | get 0?
    {frame: $ev.id type: (if ($m.re? | default null) == null { "request" } else { "followup" }) id: ($c.id? | default "" | into string) re: ($m.re? | default "" | into string) text: ($m.text? | default "") images: ($m.images? | default []) page: ($m.page? | default "")}
  }
}
def task-of [item: record]: nothing -> any {
  let task = if $item.re != "" { $item.re } else { $item.id }
  if ($task | into string) =~ '^\d+$' { $task | into int } else { null }
}

# The clanker as a pipeline (n3 #7098): clanker feed hands an adapter the events
# as neutral JSON lines on its standard input, the adapter runs the harness and
# writes neutral JSON lines, and clanker show draws what it does in the clanker's
# terminal and moves the cursor once a turn is done:
#
#   clanker feed | <adapter> | clanker show
#
# adapters/README.md documents the JSON lines in and out. feed follows the
# board's events from the cursor, as clanker wait does, and never ends. It
# never moves the cursor, so whatever the harness didn't finish comes again
# when the pipeline starts again.
export def feed [] {
  let s = settings
  mut seen = cursor $s
  loop {
    let events = events-after $s $seen
    print ({kind: events events: $events prompt: (prompt-of $events)} | to json -r)
    $seen = $events | last | get frame
  }
}

# Draws an adapter's neutral JSON lines in the clanker's terminal: each event
# taken in, each reply's text, each tool it calls, and each summary of its
# context. On done with ok true, the cursor moves past the last taken frame, so
# one turn can answer several events, and an event taken in but never finished
# or whose turn failed comes again. Non-JSON lines are printed verbatim.
export def show [] {
  # the process's own standard input, a line at a time as it comes: nu -c
  # hands a command its standard input only whole, with --stdin
  ^cat | lines | generate {|l, st|
    let d = try { $l | from json } catch { print $l; return {next: $st} }
    if not ($d | describe | str starts-with record) { print $l; return {next: $st} }
    match ($d.kind? | default "") {
      "taken" => {
        for e in $d.events {
          let what = $e.text? | default $e.answer? | into string | str replace -a "\n" " " | str substring 0..<100
          print $"\n── ($e.type) #($e.id)(if $e.re != '' { $' on #($e.re)' } else { '' }): ($what)"
        }
        {next: {last: ($d.events | last | get frame)}}
      }
      "text" => {
        let text = $d.text? | default "" | into string | str trim
        if $text != "" { print $text }
        {next: $st}
      }
      "tool" => {
        let detail = $d.detail? | default "" | into string | str replace -a "\n" " " | str substring 0..<120
        print $"  · ($d.name? | default 'tool')(if $detail != '' { $' ($detail)' } else { '' })"
        {next: $st}
      }
      "compact" => {
        let before = $d.before? | default "?"
        let after = $d.after? | default "?"
        print $"── the context was summarised: ($before) tokens to ($after)"
        {next: $st}
      }
      "done" => {
        let ok = $d.ok? | default true
        if not $ok { print $"── the turn ended: ($d.reason? | default 'error')" }
        if $ok and $st.last != null {
          let file = cursor-file (settings)
          let now = if ($file | path exists) { open --raw $file | str trim } else { "" }
          if $st.last > $now { $st.last | save -f $file }
        }
        {next: {last: null}}
      }
      _ => {next: $st}
    }
  } {last: null} | ignore
}

# ------------------------------------------------------------- the thread
# ------------------------------------------------------------- the thread

const REMINDER = "
----------------------------------------------------------------------
The card you are about to write is read by the person with only this
thread in front of them. It must be understandable when this is all
they are able to see: every name, file, function, permission, ticket,
term and \"it/this/either\" explained or pointing at something above;
say plainly what was done and what is only a possibility. Open on the
question or focus still open where they left the thread, which may be
older than their last message, stated as what is so; then answer it.
----------------------------------------------------------------------"

# Every thread and stack, cleared and stashed too, unless --filter names a
# filter as the board's address writes it (-cleared,-stashed for the usual).
export def search [
  ...words: string
  --filter (-f): string  # only the threads and stacks this filter shows
]: nothing -> list {
  let s = settings
  let f = if $filter == null { "" } else { $"&f=($filter | url encode)" }
  http get --insecure $"($s.url)/search?q=($words | str join ' ' | url encode)($f)" | each {|h| {thread: $h.target title: $h.title passage: $h.snippet} }
}

export def thread [
  task: int
] {
  let s = settings
  mut out = []
  let cards = http get --insecure $"($s.url)/cards.json"
  let re = $cards | where id == $task | get 0?.re? | default "" | into string
  let root = if $re =~ '^\d+$' { $re | into int } else { $task }
  let thread = $cards | where {|c| $c.id == $root or ($c.re? | default "" | into string) == ($root | into string) } | sort-by id
  # A cleared thread says so: a Clear files "Clear if settled." on a thread
  # already cleared, and one brought back since stays on the board (n3 #5845).
  let cleared = $thread | where id == $root | get 0?.cleared? | default false
  $out ++= [$"THREAD #($root) \(($thread | length) cards(if $cleared { ', cleared' } else { '' })\)"]
  # A folded thread names its fold, which its column draws above the latest
  # turn (n3 #6731).
  let due = try { http get --insecure $"($s.url)/folds/($root)" } catch { {folded: null due: false} }
  if $due.folded != null { $out ++= [$"\(folded up to card #($due.folded) into document #($due.clip); its column shows the cards after it\)"] }
  if $due.due { $out ++= [$"\(turn ($due.turns): fold turns 1 to ($due.turns - 1) as part of the answer, with fold: in clanker answer\)"] }
  for c in $thread {
    $out ++= [$"\n[(if $c.kind == request { 'PERSON' } else { 'CLANKER' }) #($c.id)](if ($c.status? | default '') != '' { $' ($c.status)' } else { '' })"]
    if ($c.from? | default null) != null and $c.id == $root and ($c.diff? | default "") == "" { $out ++= [$"\(forked from (if ($cards | any {|x| $x.id == $c.from }) { 'card' } else { 'document' }) #($c.from)\)"] }
    let at = if ($c.focus? | default "") != "" { $"($c.focus)(if ($c.about? | default false) { ', asked about it' } else { '' })" } else { $c.page? | default "" }
    if $at != "" { $out ++= [$"\(sent from ($at)\)"] }
    if ($c.ua? | default "") != "" { $out ++= [$"\(sent with ($c.ua)\)"] }
    $out ++= [($c.text? | default "" | str trim)]
    if ($c.diff? | default "") != "" {
      if ($c.text | str contains ", the diff of ") { $out ++= ["(what they marked up is a diff itself: a line's first mark is the person's, and the second is the file's)"] }
      # The diff can hold fences of its own, so its fence is longer than any.
      let fence = "" | fill -c "`" -w ([3 (1 + ($c.diff | parse -r '(?<t>`{3,})' | get t | each { str length } | append 2 | math max))] | math max)
      $out ++= [$"($fence)diff\n($c.diff)\n($fence)"]
    }
    if ($c.images? | default [] | is-not-empty) { $out ++= [$"\(attached: ($c.images | str join ' ')\)"] }
    if ($c.choices? | default [] | is-not-empty) { $out ++= [$"\(choices: ($c.choices | str join ' | ')\)"] }
    if ($c.answer? | default "" | is-not-empty) { $out ++= [$"\(the person picked: ($c.answer)\)"] }
    if ($c.answer_images? | default [] | is-not-empty) { $out ++= [$"\(attached to the answer: ($c.answer_images | str join ' ')\)"] }
  }
  $out ++= [$REMINDER]
  $out | str join "\n"
}

# Every thread not cleared whose last card is in flight, oldest first: work
# the clanker said it is doing and hasn't answered. The clanker's context can
# be summarised away, but these cards stay, so the clanker reads this list at
# every start and after every summary (n3 #4387).
export def inflight []: nothing -> table {
  let s = settings
  let cards = http get --insecure $"($s.url)/cards.json"
  let open = $cards | where {|c| ($c.re? | default "" | into string) == "" and not ($c.cleared? | default false) } | each {|c| $c.id | into string }
  $cards
  | where {|c| ($c.re? | default "" | into string) in $open }
  | group-by {|c| $c.re | into string }
  | items {|t, cs| $cs | sort-by id | last | insert thread ($t | into int) }
  | where {|c| ($c.status? | default "") == "in-flight" }
  | sort-by id
  | each {|c|
    let steps = $c.steps? | default []
    {thread: $c.thread card: $c.id at: ($c.at? | default "") steps: $"($steps | where done | length) of ($steps | length)" text: ($c.text? | default "" | lines | get 0? | default "" | str substring 0..<120)}
  }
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
# diagrams. The card check runs each kind's lint on every object of that kind,
# and a break names the line it is on.
def card-breaks []: string -> list<string> {
  let text = $in
  if ($text | str trim | is-empty) { return ["empty: a card needs text"] }
  [($text | lint-prose) ($text | lint-tables) ($text | diagrams | each {|d| $d | lint-diagram } | flatten) ($text | lint-code) ($text | lint-pr) ($text | lint-moves)] | flatten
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

# a code block: code, a command or data, in a format it names, so the board can
# colour it (n3 #4106)
def lint-code []: string -> list<string> {
  lines | enumerate | reduce --fold {open: "", bad: []} {|l, acc|
    let m = $l.item | parse --regex '^\s*(?<ticks>`{3,})\s*(?<format>[^\s`]*)\s*$' | get 0?
    if $m == null { $acc } else if $acc.open != "" {
      if $m.format == "" and ($m.ticks | str length) >= ($acc.open | str length) { {open: "", bad: $acc.bad} } else { $acc }
    } else {
      let bad = if $m.format in ["" text txt plain plaintext] { [$"code-format: line ($l.index + 1): this code block names no format; name the code's, such as js, or say it in sentences, a list or a diagram"] } else { [] }
      {open: $m.ticks, bad: ($acc.bad ++ $bad)}
    }
  } | get bad
}

# A pull request's status document, <p data-pr data-state> (n3 #1266), has one
# badge: its state's, the first state in this list that holds, which is the
# one thing between it and merged. /design's pr card page draws the list.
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

# a link to a move, [7.Bxe4](#7.Bxe4): it names a move of one of the card's
# games, which the board steps to (markdown.nu move-links, n3 #6202). The games
# are read by a nu of their own, as clanker update would shadow the update
# chess.nu uses.
def lint-moves []: string -> list<string> {
  let text = $in
  let links = $text | lines | enumerate | each {|l| $l.item | parse --regex '\]\(#(?<t>\d+\.[^)\s]*)\)' | each {|m| {n: ($l.index + 1) t: $m.t} } } | flatten
  if ($links | is-empty) { return [] }
  let read = $"use ($here | path join chess.nu); $in | from json | each {|d| chess fence $d | get -o names | default [] } | flatten | to json"
  let names = $text | parse --regex '(?ms)^```chess\n(?<d>.*?)\n```$' | get d | to json | ^$nu.current-exe --no-config-file --stdin -c $read | from json
  $links | where {|k| (($k.t | url decode | str replace -a -r '\s+' '' | str replace -r '[+#!?]+$' '') not-in $names) }
  | each {|k| $"move-link: line ($k.n): #($k.t) names no move of a game in this card, so the link goes nowhere" }
}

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
  let drawer = (settings).mermaid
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

# A card comes in as a record, so its fields are data from the start and no
# shell splits them (n3 #4975):
#
#   {text: (open --raw card.md), choices: ["Strip over the column", "Beside the controls"]} | clanker answer 2873
#   {text: (open --raw card.md), status: snoozed} | clanker answer 2873
#   {text: (open --raw card.html), type: html} | clanker answer 2873
#   {text: (open --raw card.md), fold: (open --raw fold.md)} | clanker answer 2873
#
# With no status it is done, or an ask when it has choices. Nothing is
# posted while the card check names a break in its text or the shape check a
# problem in its fields; the board refuses a card of the wrong shape too.
#
# A thread folds from its third turn (n3 #6731): every turn before the
# latest goes into the thread's own stack, which its column draws above
# the latest turn. The clanker writes the fold as part of answering, as fold:
# the Markdown of what the thread has settled so far, rewritten whole each
# turn. A card on a thread whose fold is behind its latest turn is refused
# without one, but for a settled card.
export def answer [task: string]: record -> any {
  let given = $in
  let fold = $given.fold? | default null
  let given = $given | reject -o fold
  let card = if "status" in ($given | columns) { $given } else { $given | insert status (if "choices" in ($given | columns) { "" } else { "done" }) }
  let s = settings
  let text = $card.text? | describe
  let hint = if ($text | str starts-with "table") or ($text | str starts-with "list") { ["text came in as a table: read the file with open --raw"] } else { [] }
  let due = try { http get --insecure $"($s.url)/folds/($task)" } catch { {task: $task turns: 0 upto: null folded: null due: false} }
  let folding = if $fold == null {
    if $due.due and $card.status? != "settled" { [$"#($due.task) is on turn ($due.turns): fold turns 1 to ($due.turns - 1) first, as fold: \(open --raw fold.md\) beside text"] } else { [] }
  } else if ($fold | describe) != "string" {
    ["fold came in as a table: read the file with open --raw"]
  } else if $due.upto == null {
    [$"#($due.task) has ($due.turns) turns, and a thread folds from its third"]
  } else { $fold | card-breaks | each {|b| $"fold: ($b)" } }
  let problems = ($card | shapes card) ++ $hint ++ (if $text == "string" { $card.text | card-breaks } else { [] }) ++ $folding
  $problems | each {|p| print $"card for ($task): ($p)" }
  if ($problems | is-not-empty) { error make --unspanned {msg: "the card has problems; nothing was posted"} }
  if $fold != null { http post --insecure --content-type application/json $"($s.url)/folds/($task)" {text: $fold} | ignore }
  http post --insecure --content-type application/json $"($s.url)/respond/($task)" $card
}

# A rewrite (--id) is quiet, as the clanker's own edits are, so it files no
# task in the document's stacks. A rewrite that is upkeep, such as a count or a
# progress line, passes --still, and its stacks keep their place among the
# most recent (n3 #4081).
export def document [
  file: path
  --stack: int    # the stack a new document goes in
  --source: int   # the thread the document was made from
  --id: int       # rewrite this document
  --html          # the document is HTML, not Markdown; with --id, it becomes HTML
  --still         # a rewrite that leaves its stacks' time as it was
] {
  let s = settings
  let text = open --raw $file
  let breaks = $text | card-breaks
  $breaks | each {|b| print $"($file) ($b)" }
  if ($breaks | is-not-empty) { error make {msg: "the card check found breaks; nothing was posted"} }
  let src = if $source == null { {} } else { {source: $source} }
  if $id != null {
    http post --insecure --content-type application/json $"($s.url)/clips/($id)" ({clip_text: $text quiet: true} | merge $src | if $html { insert type html } else { $in } | if $still { insert still true } else { $in })
  } else {
    http post --insecure --content-type application/json $"($s.url)/clips" ({text: $text type: (if $html { "html" } else { "Markdown" }) stack: $stack} | merge $src)
  }
}

# A pull request's stack (n3 #329, #2650, #5714): a status document, with
# where to try it, the PR's state, its lines and its checks; its
# description; a table of the lines added and removed by area; and a document
# for each file's diff, which each area links to its first of. The thread
# that made the
# PR goes in it. This host keeps each PR's stack in local/pr.json, so a
# refresh needs only the PR. The diffs come from a clone of the repository in
# your home folder, and the board makes them with nu_plugin_diff.
#
#   clanker pr owner/name 213 --thread 405 --try "on a preview of its branch"   make it
#   clanker pr owner/name 213              refresh it, as its checks, description or diff change
#   clanker pr owner/name 213 --watch      wait for its checks to finish, then refresh
#   clanker pr owner/name 213 --schedule "merges when its checks pass"
#   clanker pr owner/name 213 --update 334 --description 336   take on a stack made before
#
# The status document's <p data-pr data-state data-checks> is what the board's
# Actions menu reads to offer its squash merge (n3 #343, #405). A merge waiting
# on the checks (--schedule) shows on it, and the menu offers no second one
# (n3 #471), until the PR merges or closes. A refresh rewrites its documents
# quietly: a file's document in place, a new one for a file new to the PR, none
# for a file that left it. A table the clanker rewrote with words of its own
# is left alone, and a treemap of new lines by file, which the table
# replaced, becomes the table.
export def pr [
  repo: string          # the PR's repository, owner/name
  number: int           # the PR's number
  --thread: int         # the thread that made the PR, which goes in its stack
  --try: string         # Markdown for where to try it, which the status leads with
  --note: string        # a last line for the status
  --watch               # wait for the PR's checks to finish, then refresh
  --schedule: string    # a merge waiting on the checks, shown on the status
  --update: int         # a stack made before this host kept it, to take on
  --description: int    # with --update, that stack's description document
] {
  let s = settings
  let short = $repo | split row / | last
  let key = $"($repo)#($number)"
  let book_f = $s.local | path join pr.json
  let book = if ($book_f | path exists) { open $book_f } else { {} }
  if $watch {
    # a PR's checks show up a moment after its push
    sleep 20sec
    ^gh pr checks $number -R $repo --watch --interval 60 | complete | ignore
  }
  let found = if $update != null { pr-adopt $s $update $short $number $description } else { $book | get -o $key | default {} }
  let given = {thread: $thread try: $try note: $note scheduled: $schedule} | pr-set
  let entry = $found | merge $given
  let v = ^gh pr view $number -R $repo --json title,url,state,headRefName,headRefOid,baseRefName,baseRefOid,body,statusCheckRollup,additions,deletions | from json
  let state = $v.state | str lowercase
  # a merge waits on the checks only while the PR is open
  let entry = if $state == open { $entry } else { $entry | reject -o scheduled }
  if ($entry.thread? == null) or ($entry.try? == null) { error make {msg: $"($key) has no stack on this host yet: make one with --thread and --try, or take one on with --update"} }
  let files = pr-files $s $repo $number $v
  let status = pr-status $v $short $number $entry
  let entry = if $entry.stack? == null { pr-make $s $v $short $number $entry $status $files } else { pr-refresh $s $v $short $number $entry $status $files }
  $book | upsert $key $entry | save -f $book_f
  pr-sides $s $entry.stack $files
  let checks = $v.statusCheckRollup | each {|c| pr-check $c } | where res != "" | group-by res | items {|k, l| $"($l | length) ($k)" } | str join ", "
  print $"($short) #($number) ($state)(if $checks == '' { '' } else { $', checks: ($checks)' }): stack ($entry.stack), status ($entry.status), description ($entry.description? | default 'unknown'), areas ($entry.areas? | default 'unknown'), ($files | length) file documents"
}

# Puts a picture on the board, and copies it to a branch of a repository at
# the same path, uploads/<id>/<name>. Returns its address on GitHub, for a pull
# request's description. A page can't show a private repository's pictures, so
# clanker pr points the board's copy of the description at the board's own.
#
#   clanker picture shot.png owner/name                       on its pr-assets branch
#   clanker picture shot.png owner/name --branch pictures     on another, which exists
export def picture [
  file: path                    # the picture
  repo: string                  # the repository, owner/name
  --branch: string = pr-assets  # the branch that holds the pictures
]: nothing -> string {
  let s = settings
  let data = open --raw $file | into binary
  let name = $file | path basename
  let type = {png: image/png jpg: image/jpeg jpeg: image/jpeg gif: image/gif webp: image/webp} | get -o ($name | path parse | get extension | str lowercase)
  if $type == null { error make --unspanned {msg: $"($name) isn't a png, jpg, gif or webp"} }
  let r = http post --insecure --content-type $type $"($s.url)/upload?({name: $name} | url build-query)" $data
  let path = (if ($r | describe) == "string" { $r | from json } else { $r }).url | str trim --left --char "/"
  let put = {message: $"Add ($path)" branch: $branch content: ($data | encode base64)} | to json -r | ^gh api -X PUT $"repos/($repo)/contents/($path)" --input - | complete
  if $put.exit_code != 0 { error make --unspanned {msg: $"($name) is on the board at /($path), but not on ($repo)'s ($branch): ($put.stderr | str trim)"} }
  $"https://github.com/($repo)/blob/($branch)/($path)?raw=true"
}

# a description with each picture clanker picture published from this board
# shown from the board itself
def pr-pictures [s: record]: string -> string {
  let body = $in
  $body | parse -r '(?<gh>https://github\.com/[^/\s]+/[^/\s]+/blob/[^\s)"]+?(?<own>/uploads/[0-9a-z]+/[A-Za-z0-9._-]+)\?raw=true)' | uniq | reduce --fold $body {|p, b|
    if (http get --insecure --full --allow-errors $"($s.url)($p.own)").status == 200 { $b | str replace -a $p.gh $p.own } else { $b }
  }
}

# a check's name and where it stands: success, failure, in_progress, queued
# or pending, from a check run's conclusion or status, or a commit status's
# state
def pr-check [c: record]: nothing -> record {
  let k = $c.conclusion? | default ""
  let res = if $k != "" { $k } else { $c.status? | default ($c.state? | default "") }
  {name: ($c.name? | default ($c.context? | default "")) res: ($res | str lowercase)}
}

def pr-status [v: record, short: string, number: int, entry: record]: nothing -> string {
  let checks = $v.statusCheckRollup | each {|c| pr-check $c }
  let passed = $checks | where res == success | get name
  let failed = $checks | where res == failure | get name
  let running = $checks | where res in [in_progress queued pending] | get name
  let state = $v.state | str lowercase
  let checks_state = if ($failed | is-not-empty) { "failed" } else if ($running | is-not-empty) { "running" } else if ($passed | is-not-empty) { "green" } else { "none" }
  let st = {open: st-info merged: st-ok closed: st-none} | get $state
  let badges = [
    (if ($passed | is-not-empty) { $'<span class="badge st-ok">($passed | length) passed</span>' })
    (if ($failed | is-not-empty) { $'<span class="badge st-error">($failed | length) failed</span>' })
    (if ($running | is-not-empty) { $'<span class="badge st-info">($running | length) running</span>' })
  ] | compact | str join " "
  let names = [
    (if ($failed | is-not-empty) { $" Failed: ($failed | str join ', ')." })
    (if ($running | is-not-empty) { $" Running: ($running | str join ', ')." })
  ] | compact | str join ""
  let waiting = if $entry.scheduled? == null { "" } else { $' <span class="badge st-info">($entry.scheduled)</span>' }
  let sched = if $entry.scheduled? == null { "" } else { " data-scheduled" }
  [
    $"**[($short) PR #($number)]\(($v.url)\): ($v.title)**" ""
    $"Try it: ($entry.try)" ""
    $'<p data-pr="($short) #($number)" data-state="($state)" data-checks="($checks_state)"($sched)><span class="badge ($st)">($state)</span> <span class="added">+($v.additions)</span> <span class="removed">&minus;($v.deletions)</span>($waiting)</p>' ""
    $"- Checks: ($badges)($names)"
    $"- Branch: `($v.headRefName)`, into `($v.baseRefName)`"
    $"- Made in [#($entry.thread)]\(/($entry.thread)\)"
    ...(if ($entry.note? | default "") == "" { [] } else { [$"- ($entry.note)"] })
  ] | str join "\n"
}

# The PR's files, each with its diff, the lines that adds and removes, and its
# two texts. Git finds them in the repository's clone in your home folder,
# which gets the PR's commits first, and the board makes each diff from the
# texts (rows.nu between). A file without text, such as a binary one, has only
# a header.
def pr-files [s: record, repo: string, number: int, v: record]: nothing -> list<record<path: string, added: int, removed: int, old: any, new: any, text: string>> {
  let clone = $nu.home-dir | path join ($repo | split row / | last)
  let origin = ^git -C $clone remote get-url origin | complete | get stdout | str trim | str replace -r '\.git$' ''
  if not ($origin | str ends-with $repo) { error make --unspanned {msg: $"($clone) is not a clone of ($repo), which its pull requests' stacks are made from: gh repo clone ($repo) ($clone)"} }
  ^git -C $clone fetch --quiet --no-write-fetch-head origin $v.baseRefOid $"refs/pull/($number)/head"
  let from = ^git -C $clone merge-base $v.baseRefOid $v.headRefOid | str trim
  let text = {|id| if $id =~ '^0+$' { "" } else {
    let blob = ^git -C $clone cat-file blob $id | complete
    if $blob.exit_code == 0 and ($blob.stdout | describe) == "string" and not ($blob.stdout | str contains (char nul)) { $blob.stdout } else { null }
  } }
  let files = ^git -C $clone diff --raw -z -M --abbrev=10 $from $v.headRefOid
    | parse -r ':(?<was>\d+) (?<mode>\d+) (?<a>[0-9a-f]+) (?<b>[0-9a-f]+) (?<how>[A-Z])\d*\x00(?<from>[^\x00]+)\x00(?:(?<to>[^:\x00][^\x00]*)\x00)?'
    | each {|f| {path: ($f.to | default $f.from) old: (do $text $f.a) new: (do $text $f.b) git: $f} }
  let texts = $files | each {|f| if $f.old == null or $f.new == null { {old: "" new: ""} } else { $f | select old new } }
  let diffs = pr-post $s /diffs {files: $texts}
  let diffs = if ($diffs | describe) == "string" { $diffs | from json } else { $diffs }
  $files | zip $diffs | each {|x|
    let f = $x.0; let g = $f.git
    let a = if $g.how == A { "/dev/null" } else { $"a/($g.from)" }
    let b = if $g.how == D { "/dev/null" } else { $"b/($f.path)" }
    let head = [
      $"diff --git a/($g.from) b/($f.path)"
      ...(if $g.how == A { [$"new file mode ($g.mode)"] } else if $g.how == D { [$"deleted file mode ($g.was)"] } else if $g.was != $g.mode { [$"old mode ($g.was)" $"new mode ($g.mode)"] } else { [] })
      ...(if $g.how == R { [$"rename from ($g.from)" $"rename to ($f.path)"] } else { [] })
      ...(if $g.a == $g.b { [] } else { [$"index ($g.a)..($g.b)(if $g.how in [A D] or $g.was != $g.mode { '' } else { $' ($g.mode)' })"] })
    ]
    let body = if $f.old == null or $f.new == null { [$"Binary files ($a) and ($b) differ"] } else if $x.1 == "" { [] } else { [$"--- ($a)" $"+++ ($b)" $x.1] }
    let lines = $x.1 | lines
    {
      path: $f.path
      added: ($lines | where {|l| $l | str starts-with "+" } | length)
      removed: ($lines | where {|l| $l | str starts-with "-" } | length)
      old: $f.old new: $f.new
      text: $"```diff\n([...$head ...$body] | str join "\n")\n```"
    }
  }
}

# Sends the board both texts of each file it has none for, so it can
# ignore whitespace changes (rows.nu). Only a file with lines both added and
# removed can read differently without them, so a new, deleted, binary or
# merely renamed file sends none, nor does one over PR_TEXT_MOST bytes.
const PR_TEXT_MOST = 1_000_000
def pr-sides [s: record, stack: int, files: list] {
  let order = pr-get $s /stacks.json | where id == $stack | get 0.clips
  let clips = pr-get $s $"/clips.json?only=($order | str join ',')"
  let found = $files | where {|f| $f.added > 0 and $f.removed > 0 and ([$f.old $f.new] | all {|t| ($t | str length) <= $PR_TEXT_MOST }) } | each {|f|
    let c = $clips | where text == $f.text | get 0?
    if $c == null or $c.sides?.hash? == $c.hash { null } else { {clip: $c.id hash: $c.hash path: $f.path old: $f.old new: $f.new} }
  } | compact
  if ($found | is-not-empty) { pr-post $s /sides {files: $found} | ignore }
}

# The table of lines by area: a row for each area, the most lines changed
# first, its name a link to its first file's document, its lines added and
# removed, and a bar of the two (common.css's .line-bar) on the widest row's
# scale; a total under them.
const PR_AREAS = "## Lines by area\n\n<table>"
def pr-areas [stack: int, ids: list<record<path: string, id: int>>, files: list, short: string]: nothing -> string {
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
  [$"($PR_AREAS)($head)<tbody>" ...$body $"</tbody>($total)</table>"] | str join "\n"
}

# the map of the files, drawn by its type (types/files) from the stack it is in
const PR_MAP = {text: "## Files by lines changed" type: files}

# the treemap of new lines by file the table replaced, as the clanker wrote it
const PR_TREEMAP = "## New lines by file\n\n```mermaid\ntreemap-beta\n"

def pr-post [s: record, path: string, body: record]: nothing -> any {
  let r = http post --insecure --content-type application/json $"($s.url)($path)" $body
  if ($r | describe) == "string" and ($r | str starts-with "{") { $r | from json } else { $r }
}

# a new document's id
def pr-clip [s: record, body: record]: nothing -> int { (pr-post $s /clips $body).id | into int }

def pr-get [s: record, path: string]: nothing -> any {
  let r = http get --insecure $"($s.url)($path)"
  if ($r | describe) == "string" { $r | from json } else { $r }
}

def pr-make [s: record, v: record, short: string, number: int, entry: record, status: string, files: list]: nothing -> record {
  let src = $entry.thread
  # the status document draws its badges as HTML
  let st = (pr-clip $s {text: $status source: $src type: html})
  let desc = (pr-clip $s {text: ($v.body | pr-pictures $s) source: $src type: Markdown})
  let ids = $files | each {|f| {path: $f.path id: (pr-clip $s {text: $f.text source: $src type: diff})} }
  let stack = (pr-post $s /stacks {name: $"($short) #($number) ($v.title)" clips: ([$st $desc] ++ $ids.id) task: $src}).id | into int
  let ar = (pr-clip $s {text: (pr-areas $stack $ids $files $short) source: $src type: html})
  let map = (pr-clip $s ($PR_MAP | insert source $src))
  pr-post $s $"/stacks/($stack)" {clips: ([$st $desc $ar $map] ++ $ids.id)} | ignore
  pr-post $s $"/tasks/($src)" {stack: $stack} | ignore
  $entry | merge {stack: $stack status: $st description: $desc areas: $ar map: $map}
}

def pr-refresh [s: record, v: record, short: string, number: int, entry: record, status: string, files: list]: nothing -> record {
  let src = $entry.thread
  let stack = pr-get $s /stacks.json | where id == $entry.stack | get 0
  let order = $stack.clips
  let have = if ($order | is-empty) { [] } else { pr-get $s $"/clips.json?only=($order | str join ',')" | select id text type }
  let text_of = {|id| $have | where id == $id | get 0?.text | default "" }
  let rewrite = {|id, text| if (do $text_of $id) != $text { pr-post $s $"/clips/($id)" {clip_text: $text source: $src quiet: true} | ignore } }
  do $rewrite $entry.status $status
  if $entry.description? != null { do $rewrite $entry.description ($v.body | pr-pictures $s) }
  let name = $"($short) #($number) ($v.title)"
  if $stack.name != $name { pr-post $s $"/stacks/($entry.stack)" {name: $name} | ignore }
  # a document holding one file's diff, by its path
  let diffs = {|t| if ($t | str starts-with "```diff\n") { $t | lines | where {|l| $l | str starts-with "diff --git " } | length } else { 0 } }
  let by_path = $have | where {|c| (do $diffs $c.text) == 1 } | each {|c| {path: ($c.text | parse -r '^```diff\ndiff --git a/\S+ b/(?<p>\S+)' | get 0.p) id: $c.id} }
  let ids = $files | each {|f|
    let had = $by_path | where path == $f.path | get 0?.id
    if $had == null {
      {path: $f.path id: (pr-clip $s {text: $f.text source: $src type: diff})}
    } else {
      # a file's document made before the type becomes one, its marks kept
      let was = $have | where id == $had | get 0
      if $was.text != $f.text or $was.type != diff { pr-post $s $"/clips/($had)" {clip_text: $f.text type: diff source: $src quiet: true still: ($was.text == $f.text)} | ignore }
      {path: $f.path id: $had}
    }
  }
  # the documents that aren't a file's diff keep their order, and the files
  # follow in the diff's order; a document for the whole diff, made before there
  # was one for each file, goes
  let keep = $order | where {|id| (do $diffs (do $text_of $id)) == 0 }
  # the table, or the treemap it replaced in a stack made before it
  let ar = $entry.areas? | default $entry.treemap? | default ($keep | where {|id| let t = do $text_of $id; ($t | str starts-with "## New lines by file") and ($t | str contains "```mermaid\ntreemap-beta") } | get 0?)
  let fresh = pr-areas $entry.stack $ids $files $short
  let generated = {|t|
    let table = ($t | str starts-with $PR_AREAS) and ($t | str ends-with "</table>") and ($t | split row "<table>" | length) == 2
    let treemap = ($t | str starts-with $PR_TREEMAP) and ($t | str ends-with "```") and ($t | split row "```" | length) == 3
    $table or $treemap
  }
  let ar_now = if $ar != null and $ar in $keep { $ar } else { null }
  let made = if $ar_now == null { (pr-clip $s {text: $fresh source: $src type: html}) } else { $ar_now }
  let keep = if $ar_now != null { $keep } else {
    let at = $keep | enumerate | where item == ($entry.description? | default (-1)) | get 0?.index
    $keep | insert (if $at == null { $keep | length } else { $at + 1 }) $made
  }
  if $ar_now != null and (do $text_of $ar_now) != $fresh and (do $generated (do $text_of $ar_now)) { pr-post $s $"/clips/($ar_now)" {clip_text: $fresh type: html source: $src quiet: true} | ignore }
  # a stack made before the map gets it under the table; one you dropped stays out
  let map = $entry.map? | default { (pr-clip $s ($PR_MAP | insert source $src)) }
  let keep = if $entry.map? != null { $keep } else { $keep | insert (($keep | enumerate | where item == $made | get 0.index) + 1) $map }
  if ($keep ++ $ids.id) != $order { pr-post $s $"/stacks/($entry.stack)" {clips: ($keep ++ $ids.id)} | ignore }
  $entry | reject -o treemap | merge {areas: $made map: $map}
}

# a stack made by hand or before this host kept one: its status document, the
# one that names the PR, says where to try it, the thread and the last line
def pr-adopt [s: record, stack: int, short: string, number: int, description: any]: nothing -> record {
  let order = pr-get $s /stacks.json | where id == $stack | get 0.clips
  let clips = pr-get $s $"/clips.json?only=($order | str join ',')"
  let st = $clips | where {|c| $c.text | str contains $'<p data-pr="($short) #($number)"' } | get 0?
  if $st == null { error make {msg: $"stack ($stack) has no status document for ($short) #($number)"} }
  let ls = $st.text | lines
  let made = $ls | enumerate | where {|l| $l.item | str starts-with "- Made in " } | get 0?.index
  let note = if $made == null { null } else { $ls | get -o ($made + 1) | default "" | if ($in | str starts-with "- ") { $in | str substring 2.. } else { null } }
  {
    stack: $stack status: $st.id description: $description thread: $st.source?
    try: ($ls | where {|l| $l | str starts-with "Try it: " } | get 0? | default "" | str replace "Try it: " "")
    note: $note
  } | pr-set
}

# a record without its empty fields
def pr-set []: record -> record {
  $in | items {|k, v| {k: $k v: $v} } | where v != null | reduce -f {} {|f, r| $r | insert $f.k $f.v }
}

# tests/contract.py checks each promise in WebKit on throwaway boards with
# fresh stores, side by side (N3_SHARDS, 4 unless set), and real.store on a
# copy of the real store, then stops them all. Each board takes a free port.
# Its stores and logs are in local/contract, as a store's socket needs a
# short path.
export def contract [] {
  let s = settings
  let py = $s.python
  # The checks run in WebKit through Playwright, which only changing n3
  # needs, so a new machine goes without until someone changes n3 there.
  if (try { do { ^$py -c "import playwright" } | complete | get exit_code } catch { 1 }) != 0 {
    let venv = '~/.local/share/webkit-test'
    let deps = if $nu.os-info.name == linux { $" && sudo ($venv)/bin/python -m playwright install-deps webkit, with python3 and python3-venv from the system's packages first" } else { '' }
    error make --unspanned {msg: $"clanker contract needs a Python with Playwright and its WebKit, N3_PYTHON or ($venv), and ($py) has none. To get it: python3 -m venv ($venv) && ($venv)/bin/pip install playwright && ($venv)/bin/python -m playwright install webkit($deps)"}
  }
  # In the folder being checked, whatever N3_LOCAL says: the clanker's terminal
  # sets it, so two runs in two worktrees shared one folder and wrote over
  # each other's stores (n3 #8110).
  let work = $s.here | path join local contract
  mkdir $work
  rm -f ($work | path join skipped.json)
  # The boards it starts run on the board's own http-nu, and load the
  # terminal's plugin when this host has it.
  let passed = try { with-env {N3_GHOSTTY: $s.ghostty, N3_DIFF: $s.diff, N3_PLUGIN_SERVER: $s.plugin_server, HTTP_NU: $s.http_nu} { ^$py -I ($s.here | path join tests contract.py) $s.here $work }; true } catch { false }
  # Only the host's own run tells its board: clanker update's, or one in the
  # folder the board runs from. A run in a worktree of its own, a fork's
  # test, only prints its skips, so a test never files a task on the live
  # board (n3 #5719).
  if ($env.N3_SKIPPED? != null) or (^git -C $s.here rev-parse --git-dir | str trim) == (^git -C $s.here rev-parse --git-common-dir | str trim) { told $s $work }
  if not $passed { error make {msg: "a promise failed: see the FAIL lines above"} }
}

# Tells this host's board, once, of each check the contract skips for a need
# the host lacks, so its operator knows (n3 #5705). The checks told of are
# kept in local/contract-skipped, or N3_SKIPPED's file when clanker update runs
# the contract in a worktree of its own.
def told [s: record, work: string] {
  let f = $work | path join skipped.json
  if not ($f | path exists) { return }
  let kept = $env.N3_SKIPPED? | default ($s.local | path join contract-skipped)
  let old = if ($kept | path exists) { open --raw $kept | lines } else { [] }
  for k in (open $f | where {|k| $k.id not-in $old }) {
    let text = $"The contract skips ($k.id) on this host: it needs ($k.lacks | each {|n| {gpu: "a GPU", ghostty: "nu_plugin_ghostty", diff: "nu_plugin_diff", plugin-server: "nu-plugin-server"} | get -o $n | default $n } | str join ' and '), which this host lacks. A host with it still checks the promise."
    try {
      http post --insecure --content-type application/json $"($s.url)/request" {input: $text} | ignore
      $"($k.id)\n" | save --append $kept
    } catch { print $"couldn't tell the board that ($k.id) is skipped" }
  }
}

# What a push would add, checked before it reaches GitHub, where n3 is public
# (n3 #1783, #6128): every line, file and commit message the range adds, in
# the repository it runs in. Each break names its commit, where it is, the
# check that caught it and what it caught, with a secret masked. clanker
# update runs it on exactly the commits it is about to push.
export def vet [
  range: string = "origin/main..HEAD"  # the commits a push would add
  --looked: list<string> = []  # pictures and video you have looked at, by path or file name
] {
  let s = settings
  let t0 = date now
  let commits = ^git log --reverse --no-merges --format=%h $range | lines
  if ($commits | is-empty) { print "vet: the push adds no commits"; return }
  let added = vet-added $range
  let files = vet-files $range
  let messages = $commits | each {|c| ^git log -1 --format=%B $c | lines | enumerate | each {|l| {commit: $c at: $"message:($l.index + 1)" text: $l.item} } } | flatten
  let texts = $added | append $messages
  let breaks = [
    (vet-paths $files)
    (vet-stardust $files $texts)
    (vet-deny $s $texts)
    (vet-board $s $texts)
    (vet-media $files $looked)
    (vet-secrets $range $texts)
    (vet-judge $range)
  ] | flatten
  let took = (date now) - $t0 | format duration sec
  if ($breaks | is-empty) {
    print $"vet: ($commits | length) commit\(s\), ($added | length) added lines, ($files | length) files: clean, in ($took)"
    return
  }
  let list = $breaks | each {|b| $"  ($b.commit) ($b.at)  ($b.check): ($b.hit)" } | str join "\n"
  error make {msg: $"the vet found ($breaks | length) break\(s\) in what the push would add:\n($list)"}
}

# Every line the range adds, as {commit, at: "file:line", text}. Unified
# diffs with no context put each hunk's added lines in order from its +start.
def vet-added [range: string]: nothing -> list {
  ^git log -p -U0 --no-color --no-ext-diff --no-renames --reverse --no-merges --format=%x00%h $range
  | split row (char nul) | skip 1 | each {|c|
    let commit = $c | lines | first
    $c | split row "\ndiff --git " | skip 1 | each {|f|
      let hunks = $f | split row "\n@@ "
      # A deleted file has no "+++ b/" line, and a binary file no hunks.
      let file = $hunks.0 | lines | where {|l| $l | str starts-with "+++ b/" } | get 0? | default "" | str substring 6..
      if $file == "" { return [] }
      $hunks | skip 1 | each {|h|
        let ls = $h | lines
        let start = $ls.0 | parse -r '\+(\d+)' | get 0?.capture0 | default "0" | into int
        $ls | skip 1 | where {|l| $l | str starts-with "+" } | enumerate | each {|l| {commit: $commit at: $"($file):($start + $l.index)" text: ($l.item | str substring 1..)} }
      } | flatten
    } | flatten
  } | flatten
}

# Every file the range adds or changes, and whether git counts it binary.
def vet-files [range: string]: nothing -> list {
  ^git log --numstat --no-renames --reverse --no-merges --diff-filter=ACMRT --format=%x00%h $range
  | split row (char nul) | skip 1 | each {|c|
    let ls = $c | lines | where {|l| $l != "" }
    $ls | skip 1 | each {|l| let p = $l | split row "\t"; {commit: $ls.0 path: ($p | skip 2 | str join "\t") binary: ($p.0 == "-")} }
  } | flatten
}

# What stays on this host: its own folder, takes, the store, and anything
# .gitignore covers that was added by force.
def vet-paths [files: list]: nothing -> list {
  if ($files | is-empty) { return [] }
  let ignored = $files.path | uniq | str join "\n" | ^git check-ignore --no-index --stdin | complete | get stdout | lines
  $files | where {|f| (["local/" "takes/" "store/"] | any {|k| $f.path | str starts-with $k }) or $f.path in $ignored }
  | each {|f| {commit: $f.commit at: $f.path check: "stays here" hit: "a path kept on this host"} }
}

# Stardust is licensed: its files never go out, nor the token it runs with.
# The token this host holds is matched by its own text too, so a token of a
# shape not seen before is still caught.
def vet-stardust [files: list, texts: list]: nothing -> list {
  let found = $files | where {|f| $f.path | str lowercase | str contains stardust }
  | each {|f| {commit: $f.commit at: $f.path check: "Stardust" hit: "a Stardust file"} }
  let held = $nu.home-dir | path join .config stardust license
  let own = $env.STARDUST_LICENSE? | default (if ($held | path exists) { open --raw $held | str trim } else { "" })
  let parts = $own | split row "." | where {|x| ($x | str length) >= 40 }
  let shape = '[A-Za-z0-9_-]{2}\.[A-Za-z0-9_-]{6}\.[A-Za-z0-9_-]{200,}\.[A-Za-z0-9_-]{40,}|STARDUST_[A-Z_]*LICENSE\s*[=:]\s*["'']?[A-Za-z0-9_.-]{20,}'
  $found | append ($texts | where {|t| ($t.text =~ $shape) or ($parts | any {|x| $t.text | str contains $x }) }
  | each {|t| {commit: $t.commit at: $t.at check: "Stardust" hit: "a Stardust license token"} })
}

# The deny list is this host's own: names and places that must never go out,
# matched in any case.
def vet-deny [s: record, texts: list]: nothing -> list {
  let f = $s.local | path join deny.txt
  let words = if ($f | path exists) { open --raw $f | lines | str trim | where {|l| $l != "" and not ($l | str starts-with "#") } | str lowercase } else { [] }
  if ($words | is-empty) { print $"vet: the deny list \(($f)\) is empty, so no names were checked against it"; return [] }
  $texts | each {|t|
    let low = $t.text | str lowercase
    $words | where {|w| $low | str contains $w } | each {|w| {commit: $t.commit at: $t.at check: "deny list" hit: $w} }
  } | flatten
}

# The person's own words from the board: what they typed in requests,
# follow-ups and answers, and what they added when editing a document. A line
# long enough to be theirs alone, found whole in what a push adds, is their
# words going public.
def vet-board [s: record, texts: list]: nothing -> list {
  let cards = try { http get --insecure $"($s.url)/cards.json" } catch { null }
  if $cards == null { print $"vet: the board at ($s.url) didn't answer, so your words from it weren't checked"; return [] }
  let flat = {|t| $t | str replace -a -r '\s+' ' ' | str trim }
  let typed = $cards | each {|c|
    let edits = $c.diff? | default "" | into string | lines | where {|l| ($l | str starts-with "+") and not ($l | str starts-with "+++") } | each {|l| $l | str substring 1.. }
    [(if $c.kind == request { $c.text? | default "" } else { "" }) ($c.answer? | default "" | into string)] | each {|t| $t | lines } | flatten | append $edits
  } | flatten | each {|l| do $flat $l } | where {|l| ($l | str length -g) >= 40 } | uniq
  let pushed = $texts | each {|t| do $flat $t.text }
  let all = $pushed | str join "\n"
  $typed | where {|w| $all | str contains $w } | each {|w|
    let t = $texts | zip $pushed | where {|p| $p.1 | str contains $w } | first | get 0
    {commit: $t.commit at: $t.at check: "your words" hit: $"\"($w | str substring -g 0..39)…\""}
  }
}

const MEDIA = [png jpg jpeg gif webp heic heif bmp tif tiff svg pdf mp4 mov m4v webm avi mkv mp3 m4a wav aac]

# A picture or a video can show anything, so each waits until someone has
# looked at it, as does any other file git counts binary.
def vet-media [files: list, looked: list<string>]: nothing -> list {
  $files | where {|f| $f.binary or (($f.path | path parse | get extension | str lowercase) in $MEDIA) }
  | where {|f| $f.path not-in $looked and ($f.path | path basename) not-in $looked }
  | each {|f| {commit: $f.commit at: $f.path check: "picture or video" hit: "not looked at yet: once you have, clanker update --looked [<path>]"} }
}

# The shapes of keys and tokens: GitHub, OpenAI-style, Slack, AWS, private
# keys and Discord bot tokens.
const SECRETS = 'gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{60,}|\bsk-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|\b[MNO][A-Za-z0-9_-]{23,25}\.[A-Za-z0-9_-]{6}\.[A-Za-z0-9_-]{27,38}\b'

# Keys and tokens, by gitleaks where this host has it, and always by their
# shapes, which catch what it misses and stand in on a host without it. Only
# a secret's first four characters are shown.
def vet-secrets [range: string, texts: list]: nothing -> list {
  let mask = {|x| $"($x | str substring 0..3)… \(($x | str length) characters\)" }
  let gl = which gitleaks | get 0?.path | default ($nu.home-dir | path join bin gitleaks)
  let leaks = if ($gl | path exists) {
    let r = ^$gl git $"--log-opts=($range)" --redact --no-banner --report-format json --report-path - --exit-code 0 . | complete
    if $r.exit_code != 0 { error make {msg: $"gitleaks failed: ($r.stderr | str trim | lines | last 2 | str join ' ')"} }
    $r.stdout | from json | default [] | each {|l| {commit: ($l.Commit | str substring 0..6) at: $"($l.File):($l.StartLine)" check: "secret" hit: $"gitleaks ($l.RuleID)"} }
  } else { print "vet: gitleaks isn't installed here, so secrets were checked only by their shapes"; [] }
  let seen = $leaks | each {|l| $"($l.commit) ($l.at)" }
  let own = $texts | where {|t| $t.text =~ $SECRETS } | where {|t| $"($t.commit) ($t.at)" not-in $seen }
  | each {|t| {commit: $t.commit at: $t.at check: "secret" hit: (do $mask ($t.text | parse -r $"\(?<k>($SECRETS)\)" | get 0.k))} }
  $leaks | append $own
}

# Haiku reads what goes out as a person would, for what no pattern names: a
# name, a family detail, a private place. Its doubt stops the push. When it
# can't be asked, the vet says so and goes on.
def vet-judge [range: string]: nothing -> list {
  let claude = which claude | get 0?.path
  if $claude == null { print "vet: there's no claude CLI here, so Haiku didn't read the push"; return [] }
  # Only what the push adds: the removed lines are already public.
  let full = ^git log -p -U0 --no-color --no-ext-diff --reverse --no-merges --format="commit %h%n%B" $range | lines | where {|l| not (($l | str starts-with "-") and not ($l | str starts-with "---")) } | str join "\n"
  # One call reads at most 200,000 characters, and says how much it read.
  let body = if ($full | str length) > 200000 {
    print $"vet: Haiku read the first 200,000 of the push's ($full | str length) characters"
    $full | str substring 0..199999
  } else { $full }
  let ask = $"These commits are about to be pushed to a public GitHub repository, an open-source tool. Their messages and added lines follow.

Look for anything personal or secret: a real person's name, family or health details, a home, school or workplace, an address, a phone number, an email address \(example.com ones are made up and fine\), a private machine's name or address, someone's private message copied in, or a key, token or password. Made-up examples, test data, and the tool's own words about itself are fine.

Reply with one line: clean, if there is nothing, or flag: followed by the commit, the file and what you found, in a few words. A long push may be cut short; judge only what you can read, and never flag it for being cut.

($body)"
  let r = do { cd $nu.temp-dir; $ask | ^$claude -p --model haiku --no-session-persistence --tools "" --strict-mcp-config --setting-sources "" --disable-slash-commands --system-prompt "You check what is about to be published. Reply with only what is asked." } | complete
  if $r.exit_code != 0 { print $"vet: Haiku couldn't be asked \(($r.stderr | str trim | lines | last 1 | str join '')\), so it didn't read the push"; return [] }
  let say = $r.stdout | str trim
  if ($say | str lowercase | str starts-with "clean") { return [] }
  # Its reason may quote what it found, so a secret in it is masked.
  [{commit: "" at: "" check: "Haiku" hit: ($say | lines | first | str replace -a -r $SECRETS "[a secret]")}]
}

# Lands a change, this host's own or the others' (n3 #917, #1190). This host's
# commits, and a branch's when given, are rebased onto GitHub's main on the
# branch reconcile, in a worktree of its own (local/reconcile). The contract
# runs there against a copy of the live store. Only when every promise passes,
# and clanker vet finds nothing in what the push adds, does main move to it,
# get pushed, and the board reload. A conflict, a failed promise or a break
# the vet found leaves main and the board as they were.
export def update [
  branch?: string  # a branch of this host's change, made off main in a worktree
  --looked: list<string> = []  # pictures and video in it you have looked at, for clanker vet
] {
  let s = settings
  cd $s.here
  if (^git status --porcelain --untracked-files=no | str trim) != "" { error make {msg: "uncommitted changes here: commit them first"} }
  if $branch != null and (do { ^git merge-base --is-ancestor HEAD $branch } | complete | get exit_code) != 0 { error make {msg: $"($branch) isn't built on this host's main: make it off main"} }
  ^git fetch -q origin main
  let behind = ^git rev-list --count HEAD..origin/main | into int
  let ahead = ^git rev-list --count origin/main..HEAD | into int
  if $behind == 0 and $branch == null {
    if $ahead > 0 { vet origin/main..HEAD --looked $looked; ^git push -q origin HEAD:main }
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
  let check = do { cd $wt; with-env {N3_REAL_STORE: $s.store, N3_SKIPPED: ($s.local | path join contract-skipped), N3_GHOSTTY: $s.ghostty, N3_DIFF: $s.diff, N3_PLUGIN_SERVER: $s.plugin_server, N3_HTTP_NU: $s.http_nu} { ^nu -c "use clanker.nu; clanker contract" } } | complete
  if $check.exit_code != 0 {
    # The contract's logs are kept before its worktree goes, so the error's
    # "see <log>" still leads to the log (n3 #4268).
    let kept = $s.local | path join update-failed
    rm -rf $kept; mkdir $kept
    glob ($wt | path join local contract "*.log") | each {|f| cp $f $kept } | ignore
    ^git worktree remove --force $wt
    # The failures go in the error itself, as a print before an error can be
    # lost.
    let failed = $check.stdout | lines | where {|l| $l | str starts-with "FAIL" } | str join "\n"
    # A contract that stopped before its checks prints no FAIL line, only its
    # error.
    let failed = if ($failed | is-empty) { $check.stderr | lines | last 1 | str join "" } else { $failed }
    let failed = $failed | str replace -a ($wt | path join local contract) $kept
    error make {msg: $"a promise failed on the reconciled code, so nothing changed here:\n($failed)"}
  }
  # The vet reads exactly the commits the push would add, last, so a break
  # stops it with main and the board as they were.
  let vetted = try { vet origin/main..reconcile --looked $looked; null } catch {|e| $e.msg }
  if $vetted != null {
    ^git worktree remove --force $wt
    error make {msg: $"($vetted)\nNothing changed here."}
  }
  # main takes the verified branch. main was checked clean above, so --keep
  # loses nothing.
  ^git reset -q --keep reconcile
  ^git worktree remove --force $wt
  ^git push -q origin HEAD:main
  # The board reloads through a new nu, which loads clanker.nu as main now
  # has it: this one still runs the clanker.nu it loaded before main moved,
  # and its start would run the board as the old code did (n3 #6990, where
  # it ran without the --datastar-rocket the new pages need).
  ^$nu.current-exe -c "use clanker.nu; clanker reload"
  print $"landed: main is (^git rev-parse --short HEAD | str trim), pushed, and the board reloaded"
}

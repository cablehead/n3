#!/usr/bin/env nu
# A stand-in adapter for the contract: it reads neutral JSON lines of events on
# standard input and writes neutral JSON lines on standard output, as any
# pipeline adapter does (clanker feed | <adapter> | clanker show; n3 #7098).
# For each line it emits taken, replies with each event's id, calls a tool,
# and ends the turn with done, unless N3_FAKE_UNFINISHED is set, when
# it never ends a turn. Its arguments only tell its process apart.
def main [...args: string] {
  ^cat | lines | each { from json } | where kind == events | each {|d|
    let look = if "THREAD #" in $d.prompt { " with its thread" } else { "" }
    [
      {kind: taken, events: $d.events}
      ...($d.events | each {|e| [
        {kind: text, text: $"Answered #($e.id)."}
        {kind: tool, name: Bash, detail: $"look at #($e.id)($look)"}
      ] } | flatten)
      ...(if 'N3_FAKE_UNFINISHED' in $env { [] } else { [{kind: done, ok: true, reason: success}] })
    ] | each {|line| print ($line | to json -r) }
  } | ignore
}

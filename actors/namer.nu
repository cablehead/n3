# The namer actor (n3 #1365): names a thread in no document, for its tab.
# The columns actor asks with an n3.title.want frame each time such a
# thread gets a settled card: its content is what to ask, its meta the
# thread and its name so far. This actor hands the ask to this host's
# namer, a command that reads it on stdin and prints a name, and appends
# the name as an n3.title frame when it changed. serve.nu fills in NAMER:
# N3_NAMER, or local/bin/n3-namer; with neither, threads keep the first
# line of their request.
{
  start: "new"
  topics: ["n3.title.want"]
  run: {|frame, state|
    if not ("NAMER" | path exists) { return {next: null} }
    let r = .cas $frame.hash | ^NAMER | complete
    if $r.exit_code != 0 { return {next: null} }
    let name = $r.stdout | lines | where {|l| $l | str trim | is-not-empty } | first | default "" | str trim | str trim -c '"' | str trim -c '.' | str substring 0..<60
    if $name == "" or $name == ($frame.meta.old? | default "") { return {next: null} }
    .append n3.title --meta {task: ($frame.meta.task | into int) name: $name at: (date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ")} | ignore
    {next: null}
  }
}

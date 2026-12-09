# The namer actor (n3 #1365): names a thread in no document, for its tab,
# and tags a new thread (n3 #3310). The columns actor asks with an
# n3.title.want frame each time such a thread gets a settled card, and with
# an n3.tags.want frame for a new thread its first word tagged: the content
# is what to ask, the meta the thread and its name so far, or the tags it
# may pick from. This actor hands the ask to this host's namer, a command
# that reads it on stdin and prints its answer, and appends the name as an
# n3.title frame when it changed, or each tag picked as an n3.tag frame.
# serve.nu fills in NAMER: N3_NAMER, or local/bin/n3-namer; with neither,
# threads keep the first line of their request, and only their first word
# as a tag.
{
  start: "new"
  topics: ["n3.title.want" "n3.tags.want"]
  run: {|frame, state|
    if not ("NAMER" | path exists) { return {next: null} }
    let r = .cas $frame.hash | ^NAMER | complete
    if $r.exit_code != 0 { return {next: null} }
    let at = date now | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ"
    if $frame.topic == "n3.tags.want" {
      let picked = $r.stdout | str downcase | split row -r '[\s,]+' | each { str trim -c '.' } | where {|t| $t in $frame.meta.tags } | uniq
      for t in $picked { .append n3.tag --meta {target: ($frame.meta.task | into string) tag: $t on: true at: $at} | ignore }
      return {next: null}
    }
    let name = $r.stdout | lines | where {|l| $l | str trim | is-not-empty } | first | default "" | str trim | str trim -c '"' | str trim -c '.' | str substring 0..<60
    if $name == "" or $name == ($frame.meta.old? | default "") { return {next: null} }
    .append n3.title --meta {task: ($frame.meta.task | into int) name: $name at: $at} | ignore
    {next: null}
  }
}

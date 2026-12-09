# The notify actor: on each card the engine posts that leaves a task
# waiting on you (an ask) or finished, it sends a Web Push to every browser
# subscribed (n3.push.subscribe), through tools/push/send.ts, and notes
# what it sent as an n3notify.out frame. It reads the store from the start
# for the subscriptions, and sends only for cards after that (xs.threshold).
# serve.nu fills in N3_DIR, DENO and SEND, and registers it when it changes.
use N3_DIR/fold.nu
{
  start: "first"
  topics: ["n3.respond" "n3.push.subscribe" "n3.push.unsubscribe"]
  run: {|frame, state|
    let state = $state | default {live: false subs: []}
    let m = $frame.meta? | default {}
    match $frame.topic {
      "xs.threshold" => { {next: ($state | update live true)} }
      "n3.push.subscribe" => { {next: ($state | update subs { where endpoint != $m.endpoint | append ($m | select endpoint keys) })} }
      "n3.push.unsubscribe" => { {next: ($state | update subs { where endpoint != $m.endpoint })} }
      "n3.respond" => {
        let what = if ($m.choices? | default [] | is-not-empty) { "waiting on you" } else if ($m.status? | default "") in ["done" "" "settled"] { "finished" } else { null }
        # no Deno on this machine (serve.nu found none): nothing to send with
        if not $state.live or $what == null or ($state.subs | is-empty) or not ("DENO" | path exists) { return {next: $state} }
        let body = $m.text? | default "" | lines | where {|l| $l | str trim | is-not-empty } | first | default "" | str replace -a -r '[*`#>]' '' | str trim
        # a click opens the card itself, at its place (n3 #661, #3191): the
        # one the fold made from this frame (n3 #1362), or the one an older
        # frame named
        let card = if $m.card? != null { $m.card } else { try { fold board | get cards | values | where {|c| ($c.frame? | default "") == $frame.id } | get 0?.id } catch { null } }
        let note = {title: $"n3: #($m.task) ($what)" body: ($body | str substring 0..<160) url: $"/($m.task)(if $card != null { $'/($card)' } else { '' })" tag: $"n3-($m.task)"}
        let sent = {notification: $note subscriptions: $state.subs} | to json -r | ^DENO run --quiet --allow-read --allow-net --allow-env SEND | lines | each { from json }
        # a browser that dropped its subscription answers 404 or 410: forget it
        let gone = $sent | where status in [404 410] | get endpoint
        {out: {task: $m.task what: $what sent: $sent} next: ($state | update subs { where endpoint not-in $gone })}
      }
      _ => { {next: $state} }
    }
  }
}

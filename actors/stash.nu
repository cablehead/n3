# The stash actor (n3 #531): a stash with a condition ends when the
# condition is met, as a frame: "stashed off" for it, with why. The board
# only reacts to that frame, as to any other.
#
#   until  a time, in ms: checked on each pulse
#   after  a task: ends when that task next gets its finished card
#   and a new card in the stashed thread ends its stash too
#
# It reads the store from the start to learn the stashes. What ended while
# it replayed is only marked, and written once it is live (xs.threshold),
# so a stash that ended while n3 was down still comes off.
{
  start: "first"
  pulse: 60000
  topics: ["n3.tag" "n3.sleep" "n3.wake" "n3.request" "n3.respond"]
  run: {|frame, state|
    let s = $state | default {live: false holds: {}}
    let m = $frame.meta? | default {}
    let now = date now | into int | $in // 1_000_000
    # mark a stash ended; once live, write it and forget it
    let end = {|s, k, why|
      if $s.live { .append n3.tag --meta {target: $k tag: stashed on: false why: $why} | ignore; $s | update holds { reject -o $k } } else { $s | update holds { update $k { insert ended $why } } }
    }
    let stash = {|s, k, on, until, after|
      if $on and ($until != "" or $after != "") { $s | update holds { upsert $k {until: $until after: $after} } } else { $s | update holds { reject -o $k } }
    }
    let s = match $frame.topic {
      "xs.threshold" => { $s | update live true }
      "n3.tag" => { if ($m.tag? | default "") != "stashed" { $s } else { do $stash $s ($m.target | into string) ($m.on? | default true) ($m.until? | default "" | into string) ($m.after? | default "" | into string) } }
      "n3.sleep" => { do $stash $s ($m.task | into string) true ($m.until? | default "" | into string) "" }
      "n3.wake" => { $s | update holds { reject -o ($m.task | into string) } }
      "n3.request" => {
        # a follow-up: its task is moving again, and a stash on it ends
        let k = $m.re? | default "" | into string
        if $k != "" and $k in $s.holds { do $end $s $k "a new card" } else { $s }
      }
      "n3.respond" => {
        let k = $m.task | into string
        let done = ($m.status? | default "") in ["done" "" "settled"] and ($m.choices? | default [] | is-empty)
        let s = if $k in $s.holds { do $end $s $k "a new card" } else { $s }
        if not $done { $s } else { $s.holds | transpose k h | where {|r| $r.h.after == $k } | reduce --fold $s {|r, acc| do $end $acc $r.k $"#($k) finished" } }
      }
      _ => { $s }
    }
    # live: write what ended while replaying, and any stash whose time has come
    let s = if not $s.live { $s } else {
      $s.holds | transpose k h | reduce --fold $s {|r, acc|
        let due = if $r.h.until == "" { false } else { ($r.h.until | into int) <= $now }
        if ($r.h.ended? != null) { do $end $acc $r.k $r.h.ended } else if $due { do $end $acc $r.k "its time came" } else { $acc }
      }
    }
    {next: $s}
  }
}

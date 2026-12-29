# Replays a store and checks what the columns actor relies on (columns.nu):
# for each event, columns reach names every column whose fingerprint the event
# changed. It then draws the board in steps, as the actor does, and checks
# that each column comes out as drawn from nothing. Each that doesn't is
# printed as a FAIL line. tests/contract.py runs it on a copy of the real
# store, for the columns.reach promise:
#
#   http-nu eval --datastar --store <copy> tests/reach.nu
#
# N3_LAST, a number, checks only the last so many events. Unset, it checks
# every one, which takes about twenty minutes on a store of 7,500.
use ../fold.nu
use ../columns.nu

const TPL = path self ../templates
let col = .mj compile ($TPL | path join column.html)
let doc = .mj compile ($TPL | path join doc_card.html)
# A label says how long ago as it is drawn, so it is left out.
let still = {|h| $h | str replace -a -r '(<n3-ago[^>]*>)[^<]*' '$1' }

let fs = .cat | where {|f| ($f.topic | str starts-with "n3.") and $f.topic not-in [n3.cols n3.upload n3.title.want n3.tags.want n3.telemetry] }
let skip = [(($fs | length) - ($env.N3_LAST? | default ($fs | length) | into int)) 0] | math max
let b = $fs | first $skip | reduce --fold (fold empty) {|f, b| $b | fold step $f }
let draw = {|b, ids, was| columns rows $b $col $doc --only ($ids | where $it not-in [brand titles]) --was $was | reduce --fold {} {|r, acc| $acc | insert $r.id $r } }
let prints = columns prints $b
let end = $fs | skip $skip | reduce --fold {b: $b prints: $prints drawn: (do $draw $b ($prints | columns) {})} {|f, s|
  let b = $s.b | fold step $f
  let prints = columns prints $b
  let all = columns changed $s.prints $prints
  let reach = columns reach $s.b $b $f
  let missed = $all | where $it not-in $reach
  if ($missed | is-not-empty) { print $"FAIL ($f.topic) ($f.id): it changed ($missed | str join ', '), and reach named ($reach | str join ', ')" }
  # what the actor finds, from only the columns reached
  let found = columns changed $s.prints (columns prints $b --only $reach) $reach
  if ($found | sort) != ($all | sort) { print $"FAIL ($f.topic) ($f.id): the columns reached give ($found | str join ', '), not ($all | str join ', ')" }
  let drawn = if ($all | is-empty) { $s.drawn } else { $s.drawn | reject -o ...$all | merge (do $draw $b $all ($all | reduce --fold {} {|k, acc| let r = $s.drawn | get -o $k; if $r == null { $acc } else { $acc | insert $k $r } })) }
  {b: $b prints: $prints drawn: $drawn}
}

let fresh = do $draw $end.b ($end.prints | columns) {}
for k in ($fresh | columns) {
  if (do $still ($fresh | get $k | get html)) != (do $still ($end.drawn | get -o $k | get -o html | default "")) { print $"FAIL column ($k), drawn in steps, isn't as drawn from nothing" }
}
print $"replayed (($fs | length) - $skip) events and compared ($fresh | columns | length) columns"

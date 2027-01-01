# Replays a store and checks what the columns actor relies on (columns.nu):
# for each event, columns stale names every column whose fingerprint the event
# changed. It then draws the board in steps, as the actor does, and checks
# that each column comes out as drawn from nothing. Each that doesn't is
# printed as a FAIL line. tests/checks.nu runs it on a copy of the real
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

let fs = .cat | where {|f| fold takes $f.topic }
let skip = [(($fs | length) - ($env.N3_LAST? | default ($fs | length) | into int)) 0] | math max
let step = {|b, fs| $fs | reduce --fold $b {|f, b| $b | fold step $f } }
let draw = {|b, ids, was| columns rows $b $col $doc --only ($ids | where $it not-in [brand titles]) --was $was | reduce --fold {} {|r, acc| $acc | insert $r.id $r } }
let all_drawn = {|b| columns prints $b | columns | chunks 100 | par-each --threads 2 {|ids| do $draw $b $ids {} } | into record }
let was = do $step (fold empty) ($fs | first $skip)
let last = $fs | skip $skip

# The columns each event changed, a few runs of events side by side, each from
# the board as its first event found it.
let changed = $last | chunks ([($last | length | $in // 2 + 1) 200] | math min) | generate {|fs, b| {out: {b: $b fs: $fs} next: (do $step $b $fs)} } $was | par-each --keep-order --threads 2 {|run|
  $run.fs | generate {|f, s|
    let b = $s.b | fold step $f
    let prints = columns prints $b
    let all = columns changed $s.prints $prints
    let stale = columns stale $s.b $b $s.from
    let missed = $all | where $it not-in $stale
    if ($missed | is-not-empty) { print $"FAIL ($f.topic) ($f.id): it changed ($missed | str join ', '), and stale named ($stale | str join ', ')" }
    # what the actor finds, from only the stale columns
    let found = columns changed $s.prints (columns prints $b --only $stale) $stale
    if ($found | sort) != ($all | sort) { print $"FAIL ($f.topic) ($f.id): the stale columns give ($found | str join ', '), not ($all | str join ', ')" }
    {out: {f: $f all: $all} next: {b: $b prints: $prints from: ($s.from | reject -o ...$stale | merge (columns uses $b --only $stale))}}
  } {b: $run.b prints: (columns prints $run.b) from: (columns uses $run.b)}
} | flatten

let end = $changed | reduce --fold {b: $was drawn: (do $all_drawn $was)} {|e, s|
  let b = $s.b | fold step $e.f
  let old = $e.all | reduce --fold {} {|k, acc| let r = $s.drawn | get -o $k; if $r == null { $acc } else { $acc | insert $k $r } }
  {b: $b drawn: (if ($e.all | is-empty) { $s.drawn } else { $s.drawn | reject -o ...$e.all | merge (do $draw $b $e.all $old) })}
}

let fresh = do $all_drawn $end.b
for k in ($fresh | columns) {
  if (do $still ($fresh | get $k | get html)) != (do $still ($end.drawn | get -o $k | get -o html | default "")) { print $"FAIL column ($k), drawn in steps, isn't as drawn from nothing" }
}
print $"replayed ($last | length) events and compared ($fresh | columns | length) columns"

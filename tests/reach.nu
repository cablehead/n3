# Replays the end of a store and checks what the columns actor relies on
# (columns.nu): for each event, columns stale names every column whose
# fingerprint the event changed. It draws the board in steps, as the actor
# does, and checks that each column comes out as drawn from nothing. Then it
# draws the Penstar's and the iPhone's page of every thread (n3 #3064). Each
# that doesn't is printed as a FAIL line. tests/checks.nu runs it on a copy of
# the real store, for the columns.reach promise:
#
#   http-nu eval --datastar --store <copy> tests/reach.nu
#
# N3_LAST, a number, checks only the last so many events. Unset, it checks
# every one.
use ../fold.nu
use ../columns.nu
use ../penstar/penstar.nu
use ../iphone/iphone.nu

const TPL = path self ../templates
let col = .mj compile ($TPL | path join column.html)
let doc = .mj compile ($TPL | path join doc_card.html)
# A label says how long ago as it is drawn, so it is left out.
let still = {|h| $h | str replace -a -r '(<n3-ago[^>]*>)[^<]*' '$1' }

let fs = .cat | where {|f| fold takes $f.topic }
let skip = [(($fs | length) - ($env.N3_LAST? | default ($fs | length) | into int)) 0] | math max
let step = {|b, fs| $fs | reduce --fold $b {|f, b| $b | fold step $f } }
# One kind of page after another, as going from one template to the next draws
# each four times slower.
let each = {|on, ids, draw| $ids | par-each --threads 2 {|k| try { do $draw $k } catch {|e| print $"FAIL ($on) ($k): ($e.msg)" } } }
let draw = {|b, ids, was| do $each board ($ids | where $it not-in [brand titles]) {|k| columns rows $b $col $doc --only [$k] --was $was } | flatten | reduce --fold {} {|r, acc| $acc | insert $r.id $r } }
let was = do $step (fold empty) ($fs | first $skip)
let last = $fs | skip $skip

# The columns each event changed. Taking every column's fingerprint is the slow
# part, so it is done once for a run of events: a column no event of the run
# named must come out of it as it went in. The ones named are followed event by
# event.
let ends = $last | chunks 20 | generate {|fs, b| let n = do $step $b $fs; {out: {fs: $fs was: $b b: $n} next: $n} } $was
let prints = [$was] | append $ends.b | par-each --keep-order --threads 2 {|b| columns prints $b }
let changed = $ends | zip ($prints | window 2) | par-each --keep-order --threads 2 {|x|
  let run = $x.0
  let events = $run.fs | generate {|f, s|
    let b = $s.b | fold step $f
    let stale = columns stale $s.b $b $s.from
    {out: {f: $f b: $b stale: $stale} next: {b: $b from: ($s.from | reject -o ...$stale | merge (columns uses $b --only $stale))}}
  } {b: $run.was from: (columns uses $run.was)}
  let named = $events.stale | flatten | uniq
  let missed = columns changed $x.1.0 $x.1.1 | where $it not-in $named
  if ($missed | is-not-empty) { print $"FAIL ($run.fs.topic | uniq | str join ', ') ($run.fs.id | first) to ($run.fs.id | last): they changed ($missed | str join ', '), and stale named none of them" }
  let all = $events | generate {|e, s|
    let prints = columns prints $e.b --only $named
    let all = columns changed $s $prints $named
    let missed = $all | where $it not-in $e.stale
    if ($missed | is-not-empty) { print $"FAIL ($e.f.topic) ($e.f.id): it changed ($missed | str join ', '), and stale named ($e.stale | str join ', ')" }
    {out: {f: $e.f all: $all prints: $prints} next: $prints}
  } (columns prints $run.was --only $named)
  # what the actor finds, from only the stale columns
  let apart = columns changed $x.1.1 ($all | last | get prints) $named
  if ($apart | is-not-empty) { print $"FAIL ($apart | str join ', '): the fingerprint taken alone isn't the one taken with the whole board" }
  $all | select f all
} | flatten

let end = $changed | reduce --fold {b: $was drawn: (do $draw $was ($prints | first | columns) {})} {|e, s|
  let b = $s.b | fold step $e.f
  {b: $b drawn: (if ($e.all | is-empty) { $s.drawn } else { $s.drawn | reject -o ...$e.all | merge (do $draw $b $e.all $s.drawn) })}
}

let all = $prints | last | columns
let fresh = do $draw $end.b $all {}
for k in ($fresh | columns) {
  if (do $still ($fresh | get $k | get html)) != (do $still ($end.drawn | get -o $k | get -o html | default "")) { print $"FAIL column ($k), drawn in steps, isn't as drawn from nothing" }
}

let threads = $end.b.cards | values | where re == "" | get id | into string
do $each Penstar [...$threads ...($end.b.stacks | columns)] {|n| penstar page $end.b $n | ignore } | ignore
do $each iPhone $threads {|n| iphone draw $end.b $n | ignore } | ignore
print $"replayed ($last | length) events, compared ($fresh | columns | length) columns and drew ($threads | length) threads"

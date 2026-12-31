# Every thread and stack in a store, drawn as the board's column, the
# Penstar's page and the iPhone's page draw it, and each that fails printed
# as a FAIL line with why (n3 #3064). The store is folded once, so a store
# of a thousand threads takes seconds, not one fold per page.
# tests/checks.nu runs it on a copy of the real store, for the pages.draw
# promise:
#
#   http-nu eval --datastar --store <copy> tests/draw.nu
use ../fold.nu
use ../columns.nu
use ../penstar/penstar.nu
use ../iphone/iphone.nu

const TPL = path self ../templates
let col = .mj compile ($TPL | path join column.html)
let doc = .mj compile ($TPL | path join doc_card.html)
let b = fold board

let threads = $b.cards | values | where re == "" | get id | each { into string }
let stacks = $b.stacks | columns
# One kind of page after another, as going from one template to the next draws
# each four times slower.
let fails = {|on, cols, draw| $cols | par-each --threads 2 {|c| try { do $draw $c | ignore } catch {|e| $"($on) ($c): ($e.msg)" } } }
let failed = [
  ...(do $fails board [...$threads ...($stacks | each { $"s($in)" })] {|c| columns rows $b $col $doc --only [$c] })
  ...(do $fails Penstar [...$threads ...$stacks] {|n| penstar page $b $n })
  ...(do $fails iPhone $threads {|n| iphone draw $b $n })
]

print $"drew ($threads | length) threads and ($stacks | length) stacks"
$failed | each {|f| print $"FAIL ($f)" } | ignore

# Every thread and stack in a store, drawn as the board's column, the
# Penstar's page and the iPhone's page draw it, and each that fails printed
# as a FAIL line with why (n3 #3064). The store is folded once, so a store
# of a thousand threads takes seconds, not one fold per page.
# tests/contract.py runs it on a copy of the real store, for the pages.draw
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
let draw = {|what, f| try { do $f | ignore; null } catch {|e| $"($what): ($e.msg)" } }
let failed = $threads | par-each --threads 4 {|t| [
  (do $draw $"board thread #($t)" { columns rows $b $col $doc --only [$t] })
  (do $draw $"Penstar thread #($t)" { penstar page $b $t })
  (do $draw $"iPhone thread #($t)" { iphone draw $b $t })
] } | append ($stacks | par-each --threads 4 {|s| [
  (do $draw $"board stack ($s)" { columns rows $b $col $doc --only [$"s($s)"] })
  (do $draw $"Penstar stack ($s)" { penstar page $b $s })
] }) | flatten | compact

print $"drew ($threads | length) threads and ($stacks | length) stacks"
$failed | each {|f| print $"FAIL ($f)" } | ignore

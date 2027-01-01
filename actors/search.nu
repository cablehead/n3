# The search actor (n3 #4403) keeps search's index (search.nu) in step with the
# drawn columns. It follows actors/columns.nu: each n3.cols frame names the
# columns just drawn, and those are indexed again. The table n3_found holds the
# fingerprint each column was indexed at, so a start, or an {all: true} frame,
# indexes only the columns whose fingerprint in n3_cols differs. It then
# announces them with an ephemeral n3.found frame, {ids} or {all: true}, which
# meaning.nu follows. serve.nu fills in N3_DIR.
use N3_DIR/fold.nu
use N3_DIR/search.nu
let kept = fold kept
{
  start: ($kept.at? | default "first")
  initial: {b: ($kept.b? | default (fold empty))}
  run: {|frame, s|
    if (fold takes $frame.topic) { return {next: ($s | update b { fold step $frame })} }
    if $frame.topic not-in ["xs.threshold" "n3.cols"] or ($frame.meta?.coloured? | default false) { return {next: $s} }
    let all = $frame.topic == "xs.threshold" or ($frame.meta.all? | default false)
    if $all { search sync $s.b } else { search follow $s.b $frame.meta.prints }
    .append n3.found --ttl ephemeral --meta (if $all { {all: true} } else { {ids: ($frame.meta.prints | columns)} }) | ignore
    {next: $s}
  }
}

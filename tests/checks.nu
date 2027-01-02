# The checks of contract.json that open no page, each a command named for its
# promise, which fails when the promise is broken. tests/contract.py runs them
# beside the ones that need a browser, each with a board to itself while it
# runs, named as clanker.nu's settings name it (N3_URL, N3_STORE, N3_LOCAL),
# so clanker's own commands work on it too. WORK is the contract's folder.
# clanker contract runs them all, and N3_ONLY=<id>,<id> some.
use ../clanker.nu
use ../fold.nu
use ../squarify.nu
use inventory.nu

const N3 = path self ..
const TESTS = path self .

# The clanker commands each check names, by the check's id.
export def main []: nothing -> record {
  scope commands | where name =~ '^checks \w+\.' | get name | reduce --fold {} {|c, all|
    let said = view source $c | lines | where $it !~ '^\s*#' | str join "\n" | parse --regex '\bclank(?:er)? \$?"?(?<command>[a-z][a-z-]*)'
    $all | insert ($c | str replace "checks " "") ($said.command | uniq)
  }
}

# How a check that failed ends: with why, and the line that says so, on the last
# line it prints.
export def failed [e: record] {
  print --stderr $e.rendered
  let at = $e.rendered | parse --regex '(?<at>checks\.nu:\d+)' | get -o 0.at | default checks.nu
  print $"($e.msg | str replace --all "\n" " ") \(($at)\)"
  exit 1
}

# ------------------------------------------------------------- what they share

# Fails, saying what is broken, unless it is handed true.
def must [what: string]: any -> nothing {
  if $in != true { error make {msg: $what, label: {text: "", span: (metadata $what).span}} }
}

# What the closure answers, once that is something.
def until [what: string, test: closure, --for: duration = 8sec]: nothing -> any {
  let end = (date now) + $for
  loop {
    let got = do $test
    if not ($got == false or ($got | is-empty)) { return $got }
    if (date now) > $end { error make {msg: $what, label: {text: "", span: (metadata $what).span}} }
    sleep 50ms
  }
}

def page [path: string = "/", --ua: string = "n3 contract"]: nothing -> string { http get --raw --headers {user-agent: $ua} $"($env.N3_URL)($path)" }
def ask [path: string]: nothing -> any { page $path | from json }

# A post's whole answer, a refusal too.
def post [path: string, body: any, --ua: string = "n3 contract", --type: string = application/json]: nothing -> record<status: int, body: any> {
  http post --full --allow-errors --raw --content-type $type --headers {user-agent: $ua} $"($env.N3_URL)($path)" $body | select status body
}
def send [path: string, body: any, --ua: string = "n3 contract"]: nothing -> any {
  let r = post $path $body --ua $ua
  if $r.status >= 400 { error make {msg: $"($path) answered ($r.status): ($r.body)", label: {text: "", span: (metadata $path).span}} }
  try { $r.body | from json } catch { $r.body }
}

# The store itself: every frame it holds.
def frames []: nothing -> list { http get --raw --unix-socket ($env.N3_STORE | path join sock) http://localhost/ | lines | each { from json } }

def cards []: nothing -> list { ask /cards.json }
def replies [thread: int]: nothing -> list { cards | where {|c| $"($c.re?)" == $"($thread)" } }
def on-board [col: any, filter?: any]: nothing -> bool { page (if $filter == null { "/" } else { $"/?f=($filter)" }) | str contains $'id="nc-($col)"' }

# A new thread, once its column is drawn, and a card on one.
def request [text: string, --for: duration = 8sec]: nothing -> int {
  send /request {input: $text} | ignore
  let id = until $"request not stored: ($text)" { cards | where text == $text | get -o 0.id }
  until --for $for $"request not drawn: ($text)" { on-board $id $id } | ignore
  $id | into int
}
def respond [thread: any, card: record]: nothing -> int { send $"/respond/($thread)" $card | get id | into int }
def done [thread: any, text: string]: nothing -> int { respond $thread {text: $text, status: done} }
def follow-up [thread: any, text: string, --ua: string = "n3 contract"]: nothing -> nothing { send --ua $ua $"/followup/($thread)" {$"fu($thread)": $text} | ignore }
def document [text: string, more: record = {}]: nothing -> int { send /clips {text: $text, ...$more} | get id | into int }
def stack [name: string, clips: list<int> = [], more: record = {}]: nothing -> int { send /stacks {name: $name, clips: $clips, ...$more} | get id | into int }

# A clanker command in a nu of its own, for what it prints and how it ends.
def clank [command: string]: any -> record<stdout: string, stderr: string, exit_code: int> {
  let r = $in | ^$nu.current-exe --no-config-file -c $"use ($N3)/clanker.nu; clanker ($command)" | complete
  $r | insert said $"($r.stdout)($r.stderr)"
}

def scratch [name: string]: nothing -> string { let d = $env.WORK | path join own $name; mkdir $d; $d }

# A board of the check's own, on a store and local folder made for it, as
# clanker start starts it. It ends with the check, its terminals too.
def own-board [name: string, env_: record, test: closure] {
  let k = port
  let local = scratch $name
  with-env ({N3_PORT: $"($k)", N3_URL: $"http://127.0.0.1:($k)", N3_STORE: $"($local)/store", N3_LOCAL: $local, N3_GHOSTTY: "", N3_HTTP_NU: $env.HTTP_NU} | merge $env_) {
    try { start; do $test } finally { stop }
  }
}
def stop [] { for p in (clanker procs) { clanker stop $p.pid }; clanker stop }

# Stops the boards a contract told to stop left running, their checks cut short.
export def stop-all [] {
  for d in (glob ($env.WORK | path join own ** server.pid) | path dirname) { with-env {N3_LOCAL: $d} { stop } }
}

# clanker start returns once the board answers, which is before it has read
# its store.
def start []: nothing -> nothing { clanker start; drawn }
def drawn []: nothing -> nothing { until --for 60sec "the board started, but never drew its columns" { page | str contains 'id="starting"' | not $in } | ignore }

def runs [pattern: string]: nothing -> list<int> { ^pgrep -f $pattern | complete | get stdout | lines | into int }

# ------------------------------------------------------------------- the board

export def board.draws [] { page | str contains 'id="niri-foot"' | must "the page has no footer" }

export def share.screenshots [] {
  (ask /static/manifest.webmanifest).paisho_screenshots? | must "the manifest doesn't ask for screenshots"
  # Pai Sho reads the page with Android's own user agent, which names the Penstar
  for ua in [
    "Mozilla/5.0 (Linux; Android 14; N10Pro Build/UQ1A.240205.004.B1; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/116.0.0.0 Safari/537.36"
    "Dalvik/2.1.0 (Linux; U; Android 14; N10Pro Build/UQ1A.240205.004.B1)"
  ] {
    let html = page --ua $ua
    ('ul class="covers"' in $html and '<link rel="manifest" href="/static/manifest.webmanifest">' in $html) | must $"the Penstar's page links no manifest for ($ua)"
  }
}

# Pai Sho 0.16 and up puts window.paisho, with a call for each feature the
# manifest names, in a page of n3 it opens (n3 #2949).
export def paisho.ink [] { "ink" in (ask /static/manifest.webmanifest).paisho_features? | must "the manifest doesn't ask Pai Sho for ink" }

export def design.draws [] {
  let slugs = open --raw $"($N3)/design.nu" | parse --regex 'slug: "(?<slug>[^"]+)"' | get slug
  ($slugs | is-not-empty) | must "no /design pages listed"
  let bad = $slugs | par-each --threads 4 {|s| try { page $"/design/($s)" | ignore } catch {|e| $"($s): ($e.msg)" } } | compact
  $bad == [] | must ($bad | str join "; ")
}

export def board.name [] {
  send /brand {name: "Contract host"}
  until "the tab title isn't the new name" { "<title>Contract host</title>" in (page) }
  page | str contains 'id="brand-name" href="/" class="brand">Contract host</a><button type="button" id="brand"' | must "the top bar doesn't show the new name, with the colour square right after it"
  # a colour change keeps the name
  send /brand {hue: 200, chroma: 0.02, css: ":root { --neutral-1: #f4f6f7; } :root.dark { --neutral-1: #101314; }"}
  until "the new colour isn't on the page" { "--neutral-1: #f4f6f7" in (page) }
  "<title>Contract host</title>" in (page) | must "changing the colour lost the name"
  send /brand {reset: true}
}

export def tab.order [] {
  let a = stack "Tab order older stack"
  sleep 1100ms
  let z = stack "Tab order newer stack"
  let t = request "tapir contract: a thread in the older stack"
  send $"/tasks/($t)" {stack: $a}
  until "the thread isn't in the older stack" { on-board $t $"s($a)" }
  until "the older stack, with the newest thread, isn't the first of the two tabs" {
    page | split row 'id="stack-tabs"' | last | split row 'id="nav-status"' | first | parse --regex 'data-id="s(?<id>\d+)"' | get id | into int | where $it in [$a $z] | $in == [$a $z]
  }
}

export def card.settled [] {
  let t = request "ibis contract: a thread to settle"
  let k = respond $t {text: "**Settled.**\n\n- one tangent: closed", status: settled}
  until "the settled card isn't drawn as settled" { $'id="c-($k)" class="card response settled' in (page) }
  page | parse --regex ('id="nc-T"[^>]*data-lane="(?<lane>\w+)"' | str replace T $"($t)") | $in.lane == [finished] | must "a settled thread isn't in the finished lane"
}

# The row of a column being redrawn was gone for a moment, so a page drawn
# then opened on another column (n3 #8110).
export def column.kept [] {
  let t = request "ibex contract: a thread opened as its cards land"
  let seen = [
    {|| for i in 1..25 { done $t $"Card ($i). (1..40 | each { 'A line of the card.' } | str join ' ')" }; [] }
    {|| null | generate {|_| let html = page $"/($t)"; {out: ($html | str contains $'id="nc-($t)"'), ...(if "Card 25." in $html { {} } else { {next: 0} })} } 0 }
  ] | par-each {|c| do $c } | flatten
  let missed = $seen | where not $it | length
  $missed == 0 | must $"($missed) of ($seen | length) pages opened as cards landed in the thread came without its column"
}

# What a page's stream sends after the whole board.
export def live.column [] {
  let a = request "a column that changes"
  let z = request "a column that stays"
  # each thread's name is in its head, so the namer's names redraw both columns first
  until "the threads weren't named" { let html = page; [$a $z] | all {|t| $'id="sh-($t)"><b>Named by the contract</b>' in $html } }
  let f = scratch live | path join $"($env.N3_PORT).sse"
  let url = $"($env.N3_URL)/sse?at="
  job spawn { ^curl -sN -o $f $url }
  let sent = {|| if ($f | path exists) { open --raw $f | split row "\n\n" | drop 1 | skip until {|e| 'id="niri-cols"' in $e } } else { [] } }
  until "the stream sent no board" $sent
  send /tag {target: $a, tag: livex}
  until --for 1sec "the changed column didn't arrive within a second" { do $sent | skip 1 | any {|e| $'id="nc-($a)"' in $e } }
  let after = do $sent | skip 1 | str join
  'id="niri-cols"' in $after | not $in | must "the whole board was sent again"
  $'id="nc-($z)"' in $after | not $in | must "a column that didn't change was sent"
}

# ---------------------------------------------------- tags, stacks, documents

export def tag.filter [] {
  let a = request "a tagged task"
  let z = request "an untagged task"
  send /tag {target: $a, tag: contractx}
  until "the tagged thread isn't on the filtered board" { on-board $a contractx }
  on-board $z contractx | not $in | must "the untagged thread is on the filtered board"
}

export def tag.prefix [] {
  let a = request "contractp: a thread tagged by its first word"
  until "a thread that starts contractp: isn't on the board filtered by contractp" { on-board $a contractp }
  let link = request "https://example.com/contractp is a link"
  let time = request "10:30 is a time"
  let word = request "stashed: is a word that does more than tag"
  on-board $link https | not $in | must "a link's scheme became a tag"
  on-board $word | must "a thread that starts stashed: was stashed"
  ask $"/acts.json?target=($time)&pick=tag" | all {|r| $r.to? != "10" } | must "a time became a tag"
}

export def focus.stack [] {
  let a = request "a task in the stack"
  let z = request "a task outside it"
  let s = $"s(stack 'Contract stack' [(document '## Contract stack')] {task: $a})"
  until "the stack's thread isn't in its focus" { on-board $a $s }
  on-board $s $s | must "the stack isn't in its own focus"
  on-board $z $s | not $in | must "a thread outside the stack is in its focus"
}

export def clip.joins [] {
  let a = request "eland contract: a thread that adds a document"
  let s = stack "Document joins stack"
  document "## A document from the thread" {stack: $s, source: $"($a)"}
  until "the thread that added a document isn't in the document's stack" { on-board $a $"s($s)" }
  # made on its own, then put in a stack's list of documents (n3 #1664)
  let z = request "eland contract: a thread whose document is put in a stack later"
  let later = stack "Document joins later"
  send $"/stacks/($later)" {clips: [(document "## A document placed afterwards" {source: $"($z)"})]}
  until "the thread whose document was put in a stack's list isn't in that stack" { on-board $z $"s($later)" }
}

export def clip.still [] {
  let c = document "## Count\n\n1 game."
  let s = stack "Upkeep stack" [$c]
  let at = {|| ask /stacks.json | where id == $s | get 0.at }
  let was = do $at
  sleep 1100ms
  send $"/clips/($c)" {clip_text: "## Count\n\n2 games.", quiet: true, still: true}
  until "the still rewrite wasn't kept" { "2 games." in (ask $"/clips.json?only=($c)").0.text }
  (do $at) == $was | must $"a still rewrite moved its stack from ($was)"
  send $"/clips/($c)" {clip_text: "## Count\n\n3 games.", quiet: true}
  until "a rewrite that isn't still didn't move its stack" { (do $at) != $was }
}

# Anything new in a stashed or cleared thread or stack brings it back to the
# board; finishing a clear and upkeep don't (n3 #5852).
export def activity.returns [] {
  let gone = {|col, how| until $"the ($how) is still on the board" { not (on-board $col) } }
  let back = {|col, how, what| until --for 15sec $"the ($how) didn't come back with ($what)" { on-board $col } }
  let step = {|done| {steps: [{label: One, done: $done}]} }
  let stash = {|target, more| send /tag {target: $target, tag: stashed, ...$more} }

  # each put away, then sent what leaves it there, all watched at once
  let until_ = request "a thread stashed until later"
  let k = respond $until_ {text: "Working on it.", status: in-flight, ...(do $step false)}
  do $stash $"($until_)" {until: ((date now) + 1hr | into int | $in // 1_000_000), note: "until later"}
  let good = request "a thread stashed for good"
  done $good "Done."
  do $stash $"($good)" {}
  let cleared = request "a thread cleared, then answered again"
  done $cleared "Done."
  send $"/clear/($cleared)" {}
  let doc = document "A document in a stack to stash."
  let id = stack "Activity contract" [$doc]
  let s = $"s($id)"
  until "the new stack isn't on the board" { on-board $s }
  do $stash $s {}
  until "the clear filed no Clear if settled." { replies $cleared | any {|c| $c.text == "Clear if settled." } }
  for x in [[$until_ "stashed thread"] [$good "stashed thread"] [$cleared "cleared thread"] [$s "stashed stack"]] { do $gone $x.0 $"($x.1) ($x.0)" }
  send $"/cards/($k)" (do $step true)
  respond $cleared {text: "Settled.", status: settled}
  send $"/clips/($doc)" {clip_text: "Redrawn as upkeep.", quiet: true, still: true}
  sleep 1500ms
  for x in [[$until_ "ticking a step"] [$cleared "the settled card"] [$s "a still rewrite"]] { on-board $x.0 | not $in | must $"($x.1) brought back what was put away" }

  done $until_ "Something new."
  follow-up $good "one more thing"
  respond $cleared {text: "Working on something new.", status: in-flight, ...(do $step false)}
  send $"/clips/($doc)" {clip_text: "Edited for real."}
  do $back $until_ "stashed thread" "the clanker's new card"
  do $back $good "stashed thread" "a follow-up"
  do $back $cleared "cleared thread" "the clanker's in-flight card"
  do $back $s "stashed stack" "an edit"
  send /tag {target: $s, tag: cleared}
  do $gone $s "cleared stack"
  document "A new document in the cleared stack." {stack: $id}
  do $back $s "cleared stack" "a new document"
}

# Find stack reads only the last 20 versions of a document (n3 #5600).
export def find.last20 [] {
  let c = document "## Versions\n\nzebucontract"
  let s = $"s(stack 'A document of many versions' [$c])"
  for n in 2..21 { send $"/clips/($c)" {clip_text: $"## Versions\n\nversion ($n) ({5: yakcontract, 21: ibexcontract} | get -o $'($n)')", quiet: true} }
  let found = {|word| ask $"/search?q=($word)" | any {|h| $h.target == $s } }
  # the index takes in the edits as the columns actor redraws, the newest
  # version first and then the rest, oldest first
  until "version 21 of 21 wasn't found" { do $found ibexcontract }
  until "version 5 of 21 wasn't found" { do $found yakcontract }
  do $found zebucontract | not $in | must "version 1 of 21 was found"
}

# Writes at once each get the number the fold gave what they made, read after
# the append, so none takes another's (n3 #1362).
export def numbers.made [] {
  let words = 1..12 | each {|i| $"written at the same moment ($i)" }
  let t = request "a thread answered several times at once"
  let made = $words | par-each --threads 12 {|w| {words: $w, document: (document $w), card: (respond $t {text: $w, status: in-flight})} }
  let documents = ask $"/clips.json?only=($made.document | str join ',')"
  let cards = replies $t
  for m in $made {
    ($documents | where id == $m.document | get text | each { str trim }) == [$m.words] | must $"POST /clips answered ($m.document) for ($m.words), which isn't what it holds"
    ($cards | where id == $m.card | get text) == [$m.words] | must $"POST /respond answered ($m.card) for ($m.words), which isn't what it holds"
  }
}

# Each request records the browser that sent it, and clanker thread shows it
# (n3 #4166).
export def request.ua [] {
  let ua = $"a test browser (random uuid)"
  let by = {|what, find, field: cell-path = $.ua| (until $"($what) wasn't stored" { cards | where $find | get -o 0 } | get -o $field) == $ua | must $"($what) didn't record its browser" }
  let text = $"a request with its browser (random uuid)"
  send --ua $ua /request {input: $text}
  do $by "the request" {|c| $c.text == $text }
  let t = cards | where text == $text | get 0.id
  follow-up --ua $ua $t "and a follow-up"
  do $by "the follow-up" {|c| $c.text == "and a follow-up" and $"($c.re?)" == $"($t)" }
  let a = respond $t {text: "An ask.", choices: [This That]}
  send --ua $ua $"/answer/($a)?c=0" {}
  do $by "the answer" {|c| $c.id == $a and ($c.answer? | is-not-empty) } $.answer_ua
  # a document's edit records it on the thread the edit files
  let doc = document "## A document to edit from a browser"
  stack "A stack edited from a browser" [$doc]
  send --ua $ua $"/clips/($doc)" {clip_text: "## A document edited from a browser"}
  let edited = {|c| $c.text starts-with $"Edited document #($doc) " }
  do $by "the document's edit" $edited
  for k in [$t (cards | where $edited | get 0.id)] { $"\(sent with ($ua)\)" in (clanker thread $k) | must $"clanker thread ($k) didn't show the browser" }
}

# A card the fold couldn't read is refused before it reaches the store, with
# what's wrong (n3 #4975).
export def card.shape [] {
  let t = request "a task sent cards of the wrong shape"
  let steps = {|done| [{label: Work, done: $done}] }
  let c = respond $t {text: "Working.", status: in-flight, steps: (do $steps false)}
  for bad in [
    [$"/respond/($t)" {text: "Pick one.", status: "", choices: "One Two"} choices]
    [$"/respond/($t)" {text: "Working.", status: in-flight, steps: [{label: Work}]} done]
    [$"/cards/($c)" {choices: [One Two]} choices]
    [$"/cards/($c)" {} "text, status or steps"]
  ] {
    let r = post $bad.0 $bad.1
    ($r.status == 400 and $bad.2 in $r.body) | must $"($bad.0) ($bad.1 | to json -r) wasn't refused with what's wrong: ($r)"
  }
  (replies $t | select id steps) == [{id: $c, steps: (do $steps false)}] | must "a refused card reached the board, or changed the one there"
  # the refusals left the board answering: a later update still applies (n3 #2873)
  send $"/cards/($c)" {steps: (do $steps true)}
  until "an update of the right shape after the refused ones didn't apply" { (replies $t).0.steps == (do $steps true) }
  let ok = respond $t {text: "Pick one.", status: "", choices: [One Two]}
  until "a card of the right shape didn't post" { replies $t | any {|x| $x.id == $ok and $x.choices? == [One Two] } }
}

# ------------------------------------------------------------------- the folds

# A thread folds from its fourth turn, the clanker's answer carrying the fold, a
# document in the thread's own list (n3 #6731, #3073).
export def fold.route [] {
  let t = request "fold route contract"
  let due = {|| ask $"/folds/($t)" }
  let ask_ = respond $t {text: "**Warm light or cool?**", choices: [Warm Cool], status: ""}
  send $"/answer/($ask_)?c=0" {}
  let one = done $t "Warm it is."
  (do $due | select turns due upto) == {turns: 2, due: false, upto: null} | must $"a thread of two turns, a pick the second, is due a fold: (do $due)"
  (post $"/folds/($t)" {text: "## Too soon"}).status == 400 | must "a fold of a thread of two turns wasn't refused"
  follow-up $t "And the base?"
  (do $due | select turns due upto) == {turns: 3, due: false, upto: null} | must $"a thread of three turns is due a fold: (do $due)"
  done $t "An E12."
  follow-up $t "And the wattage?"
  (do $due | select turns due upto folded) == {turns: 4, due: true, upto: $one, folded: null} | must $"on its fourth turn the fold isn't due up to the card before the third, #($one): (do $due)"

  let dir = scratch $"fold-($env.N3_PORT)"
  "**Up to 40 W.** The label inside the shade says so.\n" | save -f $"($dir)/card.md"
  "## Hall fixture bulbs\n\nWarm light, picked. The fixture takes an E12 bulb.\n" | save -f $"($dir)/fold.md"
  "Settled: the bulb is picked.\n" | save -f $"($dir)/settled.md"
  let answer = {|card| clank $"check ($dir)/card.md | ignore; ($card) | clanker answer ($t) | ignore" }
  let n = cards | length
  let r = do $answer $"{text: \(open --raw ($dir)/card.md\)}"
  ($r.exit_code != 0 and "fold turns 1 to 2" in $r.said and (cards | length) == $n) | must $"clanker answer posted a card on a thread due a fold, with none: ($r.said)"
  let r = do $answer $"{text: \(open --raw ($dir)/card.md\), fold: \(open --raw ($dir)/fold.md\)}"
  $r.exit_code == 0 | must $"clanker answer refused a card with its fold: ($r.said)"
  let d = do $due
  ($d.folded == $d.upto and not $d.due) | must $"the fold didn't bring the thread up to date: ($d)"
  replies $t | any {|c| $c.text starts-with "**Up to 40 W.**" } | must "the card that carried the fold wasn't posted"
  let after = {|card| cards | where id == $t | get 0.clips | $in == ($in | where $it != $d.clip | each {|c| if $c == $card { [$c $d.clip] } else { $c } } | flatten) }
  do $after $one | must $"the fold #($d.clip) isn't in the thread's list after the last card it folds, #($one)"
  ask /stacks.json | all {|s| $d.clip not-in $s.clips } | must "the fold is in a stack as well as in its thread"

  # the next fold rewrites the same document, and moves it down the list
  follow-up $t "And an LED one?"
  (do $due).due | must "the fifth turn didn't make the fold due again"
  let m = send $"/folds/($t)" {text: "## Hall fixture bulbs\n\nWarm light, an E12 bulb up to 40 W."}
  ($m.clip == $d.clip and (do $after $m.upto)) | must $"a later fold isn't #($d.clip) after #($m.upto) in the thread's list: ($m)"
  let doc = (ask $"/clips.json?only=($d.clip)").0
  (($doc.versions | length) == 2 and "an E12 bulb up to 40 W" in $doc.text) | must $"the later fold isn't a new version of the document: ($doc)"

  # a fork's wordless first card starts a turn when the clanker answers it, and
  # not when your words come next
  let src = request "fold fork source"
  let k = done $src "An answer to fork."
  for turns in [2 1] {
    let f = (send /acts/fork {target: $"($src)", item: $"($k)"}).go
    if $turns == 2 { done $f "What the fork holds, read." }
    follow-up $f "And then?"
    let n = (ask $"/folds/($f)").turns
    $n == $turns | must $"a fork with ($turns) turns has ($n)"
  }

  # frames from when a fold had a stack of its own fold to the same list, with
  # no stack left
  let old = [
    {topic: n3.request meta: {text: a}} {topic: n3.respond meta: {task: '1' text: b status: done}} {topic: n3.request meta: {text: c re: 1}} {topic: n3.respond meta: {task: '1' text: d status: done}} {topic: n3.request meta: {text: e re: 1}}
    {topic: n3.stack meta: {name: '#1, folded' clips: []}} {topic: n3.fold meta: {task: 1 stack: 6 upto: 4}} {topic: n3.clip hash: h meta: {type: Markdown stack: 6 source: 1}}
    {topic: n3.respond meta: {task: '1' text: f status: done}} {topic: n3.request meta: {text: g re: 1}} {topic: n3.fold meta: {task: 1 stack: 6 upto: 8}}
  ] | reduce --fold (fold empty) {|f, b| $b | fold step $f }
  ([($old.cards | get "1").clips ($old.stacks | columns)] == [[1 2 3 4 5 8 7 9] []]) | must $"an older fold's frames fold to (($old.cards | get '1').clips), with stacks ($old.stacks | columns)"

  # the Shared stack never folds, so a card there is never refused for want of
  # one (n3 #3778)
  for i in 1..4 { http post --content-type multipart/form-data $"($env.N3_URL)/share" {text: $"fold share contract ($i)"} | ignore }
  let root = until "the share wasn't stored" { cards | where text == "fold share contract 4" | get -o 0.re }
  let d = ask $"/folds/($root)"
  ($d.turns >= 4 and $d.upto == null and not $d.due) | must $"the Shared stack is due a fold: ($d)"
  (post $"/folds/($root)" {text: "## Shared"}).status == 400 | must "a fold of the Shared stack wasn't refused"

  # a settled card closes a thread without folding it
  follow-up $t "Clear if settled."
  let r = do $answer $"{text: \(open --raw ($dir)/settled.md\), status: settled}"
  $r.exit_code == 0 | must $"clanker answer refused a settled card for want of a fold: ($r.said)"
}

# Your edit of a fold comes to the clanker as a follow-up in its thread, with
# the diff, and starts no thread in the fold's stack (n3 #6731).
export def fold.edit [] {
  let t = request "fold edit contract"
  for words in ["What wattage does it take?" "And an LED one?" "Where do I buy it?"] { done $t "**Up to 40 W.**"; follow-up $t $words }
  let fold = (send $"/folds/($t)" {text: "## Hall fixture bulbs\n\nThe fixture takes an E12 bulb, up to 40 W."}).clip
  let roots = {|| cards | where {|c| $c.re? | is-empty } | get id }
  let had = do $roots
  let now = "The fixture takes an E12 bulb, up to 40 W. Warm light, for the hall."
  send $"/clips/($fold)" {clip_text: $"## Hall fixture bulbs\n\n($now)"}
  let c = until "the edit of the fold isn't a follow-up in its thread" { replies $t | where text == $"Edited the fold, document #($fold)." | get -o 0 }
  $"+($now)" in $c.diff | must $"the follow-up doesn't carry the edit's diff: ($c.diff)"
  sleep 1sec
  (do $roots) == $had | must "the edit of the fold started a thread"
}

# --------------------------------------------------------- the clanker's commands

# The clanker searches through the board's own search (n3 #4258).
export def find.meaning [] {
  # beside a stand-in n3-vec: a script that keeps what the board gives it, and
  # http-nu answering on the socket (n3 #2862)
  let dir = scratch meaning
  let vec = $"($dir)/n3-vec"
  "#!/bin/sh\nexec cat > \"$3\"\n" | save $vec
  ^chmod +x $vec
  own-board meaning {N3_VEC: $vec, N3_VEC_MODEL: $dir} {
    let finds = {|| (ask "/search?q=feline").target }
    let cat = request "the cat is asleep"
    let both = request "a feline and its supper"
    let word = request "feline feline feline"
    until "n3-vec wasn't given a new thread's words" {
      open --raw $"($dir)/vectors" | lines | each { from json } | get cols | any {|c| $c | get -o $"($cat)" | default [] | any { str contains "the cat is asleep" } }
    }
    until "n3-vec was given the last words without the end of their line, which it waits for" {
      let given = open --raw $"($dir)/vectors"
      ($given | str contains "feline feline feline") and ($given | str ends-with "\n")
    }
    until "without n3-vec's answer, search didn't find by words alone" { (do $finds | sort) == ([$both $word] | each { into string } | sort) }
    let near = [{col: $"($both)", score: 0.9, text: "a feline and its supper"} {col: $"($cat)", score: 0.8, text: "the cat is asleep"}] | to json -r
    let http_nu = $env.HTTP_NU
    job spawn { ^$http_nu $"($dir)/vec.sock" -c $"{|req| r#'($near)'# }" }
    let got = until "search didn't find the thread that means the same" { let got = do $finds; if $"($cat)" in $got { $got } }
    ($got | sort) == ([$both $word $cat] | each { into string } | sort) | must $"search found ($got)"
    $got.0 == $"($both)" | must $"the thread found both ways isn't first: ($got)"
  }
}

# The service that returned was started again each second, each start a frame.
export def find.words [] {
  own-board words {N3_VEC: "", N3_VEC_MODEL: ""} {
    let starts = {|| ^curl -s --unix-socket $"($env.N3_STORE)/sock" "http://localhost/?topic=xs.service.n3meaning.active" | lines | length }
    until "the service that runs n3-vec didn't start" { (do $starts) > 0 }
    sleep 3sec
    (do $starts) == 1 | must $"without n3-vec, its service started (do $starts) times in 3 seconds"
  }
}

export def find.clanker [] {
  let t = request "quokkacontract is the word the clanker finds"
  send $"/clear/($t)" {}
  let hits = until "clanker search found nothing" { clanker search quokkacontract }
  ($hits.thread | into string) == [$"($t)"] | must $"clanker search found ($hits.thread), not only the cleared thread ($t)"
}

# The board keeps the clanker's open promises when the clanker's context
# doesn't (n3 #4387).
export def clanker.inflight [] {
  let working = {text: "Working on it.", status: in-flight, steps: [{label: One, done: true} {label: Two, done: false}]}
  let busy = request "a thread the clanker is working on"
  let answered = request "a thread the clanker has answered"
  let cleared = request "a cleared thread with a card in flight"
  for t in [$busy $answered $cleared] { respond $t $working }
  done $answered "Done."
  send $"/clear/($cleared)" {}
  follow-up $busy "one more thing"
  let rows = until "clanker inflight listed none of the three threads" { clanker inflight | where thread in [$busy $answered $cleared] }
  ($rows | select thread steps) == [{thread: $busy, steps: "1 of 2"}] | must $"clanker inflight listed ($rows | select thread steps), not only ($busy) with 1 of 2 steps"
}

# Words lined up in a code block aren't code (n3 #4106).
export def code.format [] {
  let f = scratch code | path join $"($env.N3_PORT).md"
  let refused = {|| save -f $f; clank $"check ($f)" | get stdout | parse --regex 'code-format: line (?<n>\d+)' | get n }
  ("Here is the call:\n\n```\npress L\n```\n\nAnd again:\n\n```text\npress L\n```\n" | do $refused) == ["3" "9"] | must "a code block with no format, or in plain text, wasn't refused"
  ("Here is the call:\n\n```js\ngo(1)\n```\n\nIts Markdown:\n\n````markdown\n```\npress L\n```\n````\n" | do $refused) == [] | must "a code block that names its format was refused"
}

# clanker vet reads what a push would add before it reaches GitHub (n3 #1783,
# #6128): each check catches its own plant, in a repository of its own, a
# picture once looked at goes through, and a clean push passes. The plants are
# made as the check runs, so this file holds none.
export def clanker.vet [] {
  let words = "the person typed this line on the board, word for word"
  request $words
  let local = scratch $"vet-($env.N3_PORT)"
  let repo = $"($local)/repo"
  let git = {|a| ^git -C $repo -c user.email=n3@example.com -c user.name=n3 ...$a o+e>| ignore }
  mkdir $repo
  "# names that never go out\nquillfeather\n" | save -f $"($local)/deny.txt"
  do $git [init -q -b main]
  "vapid.json\n" | save $"($repo)/.gitignore"
  "a repository\n" | save $"($repo)/README.md"
  do $git [add .]; do $git [commit -q -m "a start"]; do $git [tag start]
  let run = {|n, c| "" | fill --character $c --width $n }
  {
    vapid.json: "{}\n"
    license.nu: $"let l = \"Ab.Cdefgh.(do $run 210 k).(do $run 44 q)\"\n"
    notes.md: "Ask Quillfeather first.\n"
    said.md: $"($words)\n"
    shot.png: 0x[89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da63f8cfc0f01f0005000201a2dd2e1c0000000049454e44ae426082]
    deploy.sh: $"export GH=gh(["p" (random chars --length 36)] | str join "_")\n"
    home.md: "Wombat lives at 9 Wombat Lane.\n"
  } | items {|name, body| $body | save --raw $"($repo)/($name)" }
  do $git [add -f .]; do $git [commit -q -m "one plant for each check"]
  let vet = {|args| cd $repo; with-env {N3_LOCAL: $local} { clank $"vet ($args)" } }
  let r = do $vet "start..HEAD"
  $r.exit_code != 0 | must $"clanker vet passed a push holding a plant for each check: ($r.said)"
  for c in ["vapid.json  stays here" "license.nu:1  Stardust" "notes.md:1  deny list: quillfeather" "said.md:1  your words" "shot.png  picture or video" "deploy.sh:1  secret" "Haiku: flag: a wombat's home address"] {
    $c in $r.said | must $"clanker vet didn't say ($c): ($r.said)"
  }
  let r = do $vet "start..HEAD --looked [shot.png]"
  "picture or video" in $r.said | not $in | must $"clanker vet stopped a picture named with --looked: ($r.said)"
  do $git [checkout -q -b clean start]
  "a repository, and a line more\n" | save -f $"($repo)/README.md"
  do $git [commit -q -a -m "a clean change"]
  let r = do $vet "start..clean"
  ($r.exit_code == 0 and "clean" in $r.said) | must $"clanker vet stopped a clean push: ($r.said)"
}

# clanker wait prints the board's events after the cursor, each a JSON line,
# with their threads, or the next one to come. The cursor moves only to the
# frame it is given, so events the clanker did nothing about come again.
export def clanker.wait [] {
  let cursor = $env.N3_LOCAL | path join $"cursor-($env.N3_PORT)"
  let at = {|| open --raw $cursor | str trim }
  let events = {|r| $r.stdout | lines | take while { $in starts-with '{"frame":' } | each { from json } }
  let c0 = frames | last | get id
  $c0 | save -f $cursor
  let t = request "clanker wait queued event"
  follow-up $t "never mind"
  until "the follow-up wasn't stored" { replies $t }
  let r = clank "wait"
  let got = do $events $r
  ($got | select type id re text) == [{type: request, id: $"($t)", re: "", text: "clanker wait queued event"} {type: followup, id: $"((replies $t).0.id)", re: $"($t)", text: "never mind"}] | must $"clanker wait didn't return the request and its follow-up: ($r.said)"
  ($r.stdout | split row $"THREAD #($t)" | length) == 2 | must $"clanker wait didn't print the thread once: ($r.stdout)"
  (do $at) == $c0 | must "clanker wait moved the cursor past events with no card"
  (clank "wait").stdout == $r.stdout | must "events with no card didn't come again"
  ((clank "wait 9019").exit_code != 0 and (do $at) == $c0) | must "clanker wait took what isn't a frame"
  # and a request that comes once it waits
  let seen = $got | last | get frame
  let both = [{|| do $events (clank $"wait ($seen)") }, {|| sleep 400ms; request "clanker wait live event" }] | par-each --keep-order {|c| do $c }
  ($both.0 | select id text) == [{id: $"($both.1)", text: "clanker wait live event"}] | must $"clanker wait returned ($both.0), not the request that came as it waited"
  (do $at) == $seen | must "clanker wait didn't move the cursor to the frame it was given"
}

# --------------------------------------------------------- the clanker's pipeline

def event [id: any, text: string, re: any = "", frame: string = "f"]: nothing -> record {
  {frame: $frame, type: (if $re == "" { "request" } else { "followup" }), id: $"($id)", re: $"($re)", text: $text}
}
# Events as clanker feed hands them to an adapter: a line, with their prompt.
def fed [...events: record]: nothing -> string {
  {kind: events, events: $events, prompt: ([...($events | each { to json -r }) "" $"THREAD #($events.0.id)"] | str join "\n")} | to json -r
}
def --wrapped adapter [name: string, ...args: string]: string -> record { $in | ^$"($N3)/adapters/($name)" ...$args | complete }

# The clanker as a pipeline (n3 #7098): clanker feed hands the harness all the
# board's events after the cursor as one JSON line, and never moves it; clanker
# show draws what the harness does and moves the cursor past the events a turn
# took in once it ends, so one the harness took in but never finished comes
# again when the pipeline starts again. Stand-ins answer: tests/harness.nu, and
# claude and agy in tests/stand-ins.
export def clanker.pipeline [] {
  let dir = scratch $"pipeline-($env.N3_PORT)"
  $env.N3_LOCAL = $dir
  let cursor = $"($dir)/cursor-($env.N3_PORT)"
  let at = {|| if ($cursor | path exists) { open --raw $cursor | str trim } }
  # what runs feed ends with it, its follower of the board too
  let end = {|job| let from = do $at; job list | where id == $job | get pids | flatten | each {|p| try { kill --quiet $p } }; until --for 10sec "clanker feed's follower outlived it" { runs $"after=($from)" | is-empty } }

  # clanker feed starts the cursor where there is none, at the newest event
  let newest = frames | last | get id
  let job = job spawn { clank "feed" }
  until "clanker feed started no cursor" $at
  # the board may have added an event of its own as feed started
  (do $at) >= $newest | must "clanker feed didn't start the cursor at the newest event"
  do $end $job

  let c0 = do $at
  let pipe = {|out| job spawn { ^$nu.current-exe -n -c $"use ($N3)/clanker.nu; clanker feed" | ^$nu.current-exe -n $"($TESTS)/harness.nu" | ^$nu.current-exe -n -c $"use ($N3)/clanker.nu; clanker show" o+e> $out } }
  let shown = {|out| if ($out | path exists) { open --raw $out } else { "" } }
  # a harness that takes the event in but never ends its turn: the cursor stays
  let job = with-env {N3_FAKE_UNFINISHED: "1"} { do $pipe $"($dir)/one.out" }
  let t = request "a request the pipeline takes in"
  until "clanker show never drew the harness's reply, or feed didn't send the event with its thread" { $"Bash look at #($t) with its thread" in (do $shown $"($dir)/one.out") }
  let out = do $shown $"($dir)/one.out"
  ($"── request #($t): a request the pipeline takes in" in $out and $"Answered #($t)." in $out) | must $"clanker show didn't draw the event the harness took in and its reply: ($out)"
  sleep 1sec
  (do $at) == $c0 | must "the cursor moved though the harness never ended its turn"
  do $end $job
  # started again, the event comes again, with one sent since, in one turn;
  # once it ends the cursor moves past both
  let t2 = request "a request sent while no pipeline ran"
  let job = do $pipe $"($dir)/two.out"
  until "the cursor didn't move once the harness ended its turn" { (do $at) > $c0 }
  let out = do $shown $"($dir)/two.out"
  $out =~ $"\(?s\)── request #($t):.*── request #($t2):.*Answered #($t)\\." | must $"the event the harness never finished, and the one after it, didn't come together: ($out)"
  do $end $job

  # clanker show draws neutral lines, and moves the cursor only on done, past
  # the last event taken in
  let last = "" | fill --character z --width 25
  let lines = [
    {kind: taken, events: [(event 1 x) (event 2 y 1 $last)]}
    {kind: text, text: "A reply."}
    {kind: tool, name: Read, detail: /a/file}
    {kind: compact, before: 40652, after: 13536}
    "plain note"
  ]
  let show = {|...more| [...$lines ...$more] | each { if ($in | describe) == string { $in } else { to json -r } } | to text | clank "show" | get said }
  let was = do $at
  let said = do $show
  for drawn in ["── request #1: x" "── followup #2 on #1: y" "A reply." "· Read /a/file" "40652 tokens to 13536" "plain note"] { $drawn in $said | must $"clanker show didn't draw ($drawn): ($said)" }
  "the turn ended: error_max_turns" in (do $show {kind: done, ok: false, reason: error_max_turns}) | must "clanker show didn't draw a turn that failed"
  (do $at) == $was | must "clanker show moved the cursor with no turn done"
  do $show {kind: done, ok: true, reason: success}
  (do $at) == $last | must $"clanker show didn't move the cursor past the event its turn took in: (do $at)"

  # adapters/claude and adapters/agy translate between the neutral lines and
  # their harness's
  let two = [(event 42 "hello claude") (event 43 "never\nmind" 42)]
  let r = fed ...$two | adapter claude --extra-flag
  ($r.exit_code == 0 and ($r.stdout | from json --objects) == [
    {kind: taken, events: $two}
    {kind: text, text: "Claude reply."}
    {kind: tool, name: Read, detail: /c/file}
    {kind: compact, before: 40652, after: 13536}
    {kind: done, ok: true, reason: completed}
  ]) | must $"adapters/claude gave ($r)"
  # a turn that failed (signed out, no such model) still says success: only is_error tells
  let r = with-env {N3_FAKE_FAILED: api_error} { fed ...$two | adapter claude --extra-flag }
  ($r.stdout | lines | last | from json) == {kind: done, ok: false, reason: api_error} | must $"adapters/claude took a failed turn for a finished one: ($r)"
  # agy takes its events in one at a time, and says a reply and a tool once
  let two = [(event 51 first) (event 52 second 51)]
  let r = $two | each {|e| fed $e } | to text | adapter agy more
  ($r.exit_code == 0 and ($r.stdout | from json --objects) == ($two | each {|e| [
    {kind: taken, events: [$e]}
    {kind: tool, name: run_command, detail: "ls -la"}
    {kind: text, text: $"primary answered #($e.id)."}
    {kind: done, ok: true, reason: success}
  ] } | flatten)) | must $"adapters/agy gave ($r)"
  let r = with-env {N3_FAKE_UNFINISHED: "1"} { fed (event 53 unfinished) | adapter agy }
  ($r.stdout | from json --objects | get kind) == [taken tool text] | must $"adapters/agy ended a turn agy didn't: ($r)"
}

# adapters/agy when a quota runs out: it fails over to the fallback model with
# the event cut short, and returns to the primary after its reset; with neither
# left it posts a snoozed card and sleeps until the first reset; and an error
# that isn't the quota's ends it.
export def agy.quota [] {
  $env.N3_AGY_RESET_BUFFER = "0"
  # a time so many seconds after the next whole one, as agy gives its resets
  let soon = {|s| (date now) + ($s | into duration --unit sec) + 1sec | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%SZ" }
  let out = {|quota, flags, line| with-env {N3_FAKE_OUT: ($quota | to json -r)} { $line | adapter agy ...$flags } }
  let fallback = [--fallback-model claude-sonnet-5-5-high]

  let r = do $out {gemini: (do $soon 1)} $fallback ([(fed (event 101 one)) (fed (event 102 two))] | to text)
  $r.exit_code == 0 | must $"adapters/agy failed as the quota ran out: ($r)"
  let said = $r.stdout | str replace --all --regex '\{"kind":"(tool|taken)".*\n' ''
  $said =~ '(?s)^\{"kind":"done","ok":false,"reason":"quota"\}.*claude-sonnet-5-5-high answered #101\..*"ok":true.*returning to primary.*primary answered #102\.' | must $"adapters/agy didn't fail over, answer the event cut short, and return to the primary: ($r.stdout)"

  let t = request "quota sleep task"
  let reset = do $soon 1
  let r = do $out {gemini: $reset, claude: (do $soon 30)} $fallback (fed (event $t sleep))
  ($r.exit_code == 0 and $r.stdout =~ $"\(?s\)sleeping until.*primary answered #($t)\\.") | must $"with no quota left, adapters/agy didn't sleep, then answer the event: ($r)"
  let card = until "adapters/agy posted no snoozed card on the thread it left" { replies $t | where status == snoozed | get -o 0.text }
  ("quota" in $card and $reset in $card) | must $"the snoozed card doesn't say when the quota resets, ($reset): ($card)"

  # with no fallback it sleeps though the other family has quota
  let r = do $out {gemini: (do $soon 0)} [--fallback-model none] (fed (event 104 none))
  ($r.exit_code == 0 and $r.stdout =~ '(?s)sleeping until.*primary answered #104\.' and "claude-sonnet" not-in $r.stdout) | must $"--fallback-model none didn't sleep until the primary's reset: ($r)"

  let r = do $out {} [...$fallback --bogus] (fed (event 105 bad))
  $r.exit_code == 2 | must $"an error that isn't the quota's didn't end adapters/agy with agy's own status: ($r)"
}

# ----------------------------------------------------------- how a board starts

# POST /eval runs the Nushell it is sent and answers its value, so the board can
# be a machine's whole door, only where N3_EVAL=1 turns it on (n3 #5800). The
# board this check is given runs as it comes.
export def eval.route [] {
  let sent = {|path, body| post --type text/plain $path $body }
  (do $sent /eval "40 + 2").status == 404 | must "/eval didn't answer 404 on a board as it comes"
  own-board eval {N3_EVAL: "1"} {
    (do $sent /eval "40 + 2") == {status: 200, body: "42"} | must "/eval with N3_EVAL=1 didn't run 40 + 2"
    # ?c= takes the script from the address, and the body is its input
    (do $sent $"/eval?({c: 'str upcase'} | url build-query)" hello) == {status: 200, body: HELLO} | must "/eval?c= didn't hand the body to the script"
    # a command's output and exit code come back as the script returns them
    (do $sent /eval "^sh -c 'echo hi; exit 3' | complete").body | from json | $in == {stdout: "hi\n", stderr: "", exit_code: 3} | must "/eval didn't answer a command's output and exit code"
  }
}

# clanker start keeps one log, local/server.log: every request a JSON line with
# its headers, the user agent among them, and a start adds to it (n3 #4163).
export def start.log [] {
  own-board log {} {
    page --ua "ContractLog first"
    clanker reload
    page --ua "ContractLog second"
    until "local/server.log isn't one JSON line a request, with the user agent, kept across a start" {
      let log = open --raw $"($env.N3_LOCAL)/server.log" | lines | each { from json }
      let uas = $log | where message? == request | each { get -o request.headers.user-agent }
      ($log | where message? == started | length) == 2 and "ContractLog first" in $uas and "ContractLog second" in $uas
    }
  }
}

# The actor that draws the columns is started again with the board after an
# error stopped it (n3 #4977), or after the store called it invalid, as when
# the board stopped while the actor was starting (n3 #4403). The board otherwise
# stays blank.
export def start.stopped [] {
  own-board stopped {} {
    let t = request "a thread before its columns stop"
    # the store reads this frame as the actor's end, as it read the error that ended it
    http post --unix-socket $"($env.N3_STORE)/sock" http://localhost/append/xs.actor.n3cols.fin.error ""
    clanker reload
    until "after an error, the board started again without its columns" { on-board $t }
    # the events a stop leaves when the actor was still starting: registered, never active, and invalid
    clanker stop
    ^$env.HTTP_NU eval --store $env.N3_STORE -c r#'
      let script = .cas (.cat -T xs.actor.n3cols.create | last).hash
      .append xs.actor.n3cols.fin.term | ignore
      let made = $script | .append xs.actor.n3cols.create
      .append xs.actor.n3cols.invalid --meta {actor_id: $made.id} | ignore
    '#
    start
    until "after a stop while the actor was starting, the board started again without its columns" { on-board $t }
  }
}

# A board started again begins from its snapshot, the in-memory SQLite saved
# with its fold as of a frame (n3 #2824, #3776).
export def start.kept [] {
  own-board kept {} {
    let began = {|| frames | where topic == xs.actor.n3cols.active | last | get meta.start }
    let from_snapshot = {|what| (do $began | describe) starts-with record | must $"($what), the start didn't begin after the snapshot: (do $began)" }
    let have = {|...ts| until $"threads ($ts) aren't all drawn" { let html = page; $ts | all {|t| $'id="nc-($t)"' in $html } } }
    # A new thread is named as it arrives, by an n3.title event that changes its
    # column. A board stopped before that event lands asks again at its next
    # start, after that start's snapshot, and the column changes again.
    let named = {|words| let t = request $words; until $"thread ($t) was never named" { frames | any {|f| $f.topic == n3.title and $"($f.meta.task?)" == $"($t)" } }; $t }
    let snap = $"($env.N3_LOCAL)/snapshot/(frames | first | get id).db"
    let saved = {|| ls -D $snap | get 0.modified }
    # the board stopped, its snapshot changed, and started again
    let again = {|sql, params = []| clanker stop; open $snap | query db $sql -p $params; let at = do $saved; start; $at }

    let t = do $named "a thread before the second start"
    # the second start reads the whole store, and saves the snapshot once it has
    clanker reload
    until "the second start saved no snapshot" { $snap | path exists }
    let u = do $named "a thread after the second start"
    # a mark put in the first thread's saved column stays: the third start loads
    # the snapshot, reads only the events after it, and doesn't draw that column
    # again
    let marked = do $again "UPDATE n3_cols SET html = replace(html, ?, ?) WHERE id = ?" [$'id="nc-($t)"' $'id="nc-($t)" data-kept' $"($t)"]
    do $from_snapshot "after the snapshot was saved"
    do $have $t $u
    "data-kept" in (page) | must "the third start drew again a column no event since the snapshot changed"
    [$t $u] | all {|x| $x in (cards).id } | must "/cards.json is missing a thread after the third start"
    # the third start had a thread new since the snapshot, so it saves it again
    until "the third start, with a thread new since the snapshot, didn't save it again" { (do $saved) != $marked }
    # a start with nothing new since the snapshot leaves the file as it was. The
    # actor takes the start before any event after it, so once a thread posted
    # after the start is drawn, the start is done.
    clanker stop
    let was = do $saved
    start
    request "a thread after the fourth start"
    (do $saved) == $was | must "the fourth start, with nothing new since the snapshot, saved it again"
    # a snapshot from other drawing code keeps its fold, and every column is drawn again
    do $again "UPDATE n3_cols SET print = 'other code'"
    do $from_snapshot "with other drawing code"
    do $have $t $u
    "data-kept" in (page) | not $in | must "a snapshot from other drawing code kept its drawn columns"
    # one from another fold.nu isn't used: the fold starts over
    do $again "UPDATE n3_board SET fold = 'other code'"
    (do $began) == first | must $"with another fold.nu, the start didn't begin at the first frame: (do $began)"
    do $have $t $u
  }
}

# A diagram shows as its source on a board without nu_plugin_mermaid, whose
# start says how to get it. Once the board has it, the card already there is
# drawn again (n3 #9330).
export def diagram.plugin [] {
  let plugin = $env.N3_MERMAID
  let card = {|kind| $"The flow:\n\n```mermaid\n($kind)\n  A --> B\n```" }
  own-board diagram {N3_MERMAID: ""} {
    let t = request "a thread with a diagram"
    done $t (do $card "flowchart LR")
    until "a board without nu_plugin_mermaid didn't show a diagram as its source" { page | str contains "<pre>flowchart LR" }
    "n3 runs without nu_plugin_mermaid" in (clank start).said | must "clanker start didn't say it runs without nu_plugin_mermaid"
    # the board saves its drawn columns as it starts, so the next starts from them
    clanker reload
    until "the board saved no snapshot" { glob $"($env.N3_LOCAL)/snapshot/*.db" }
    $env.N3_MERMAID = $plugin
    clanker reload
    drawn
    until "once the board had nu_plugin_mermaid, a card already there kept its diagram's source" { page | str contains '<figure class="diagram"><svg id="d-' }
    let file = $"($env.N3_LOCAL)/card.md"
    do $card "stateDiagram-v2" | save $file
    "the board can't draw it: Unsupported diagram type: stateDiagram" in (clank $"check ($file)").said | must "the card check let through a diagram the board can't draw"
  }
}

# clanker start on a new machine downloads what the board lacks from its
# release, and uses it only once its sha256 is the one releases.json keeps; a
# download whose sha256 isn't is deleted, and nothing takes its place (n3
# #5764). A release served here: http-nu as its releases are, a tarball holding
# it in a folder; nu-plugin-server as a script; and nu_plugin_ghostty tampered
# with. The machine is new: its own HOME, local folder and store, and a PATH
# with nu and the system's tools only.
export def setup.fetch [] {
  let dir = scratch fetch
  let host = $nu.os-info
  let target = {macos-aarch64: darwin-arm64, linux-x86_64: linux-amd64, linux-aarch64: linux-arm64} | get -o $"($host.name)-($host.arch)"
  let http_nu = $env.HTTP_NU
  let web = port
  let k = port
  mkdir $"($dir)/bin" $"($dir)/home" $"($dir)/pack/http-nu-v9"
  ^ln -s $nu.current-exe $"($dir)/bin/nu"
  hide-env --ignore-errors N3_HTTP_NU HTTP_NU N3_GHOSTTY N3_PLUGIN_SERVER N3_DIFF N3_MERMAID
  load-env {
    HOME: $"($dir)/home", PATH: [$"($dir)/bin" /usr/bin /bin /usr/sbin /sbin]
    N3_PORT: $"($k)", N3_URL: $"http://127.0.0.1:($k)", N3_STORE: $"($dir)/store", N3_LOCAL: $"($dir)/local", N3_RELEASES: $"($dir)/releases.json"
  }
  if $target == null { return (clanker lacks | all {|l| not $l.fetch } | must "clanker lacks offers to fetch on a system with no release") }

  let served = {|repo, name| let at = $"($dir)/rel/o/($repo)/releases/download/v9"; mkdir $at; $"($at)/($name)" }
  let script = "#!/bin/sh\necho fetched\n"
  cp $http_nu $"($dir)/pack/http-nu-v9/http-nu"
  let tarball = do $served http-nu $"http-nu-v9-($target).tar.gz"
  ^tar -czf $tarball -C $"($dir)/pack" http-nu-v9
  $script | save (do $served nps nu-plugin-server-v9-renamed)
  "#!/bin/sh\necho tampered\n" | save (do $served ghostty $"nu_plugin_ghostty-v9-($target)")
  let part = {|repo, file, sum| {repo: $"o/($repo)", tag: v9, file: $file, sha256: {$target: $sum}} }
  {base: $"http://127.0.0.1:($web)", parts: {
    http-nu: {...(do $part http-nu "http-nu-v9-{target}.tar.gz" (open --raw $tarball | hash sha256)), inside: http-nu-v9/http-nu}
    # a release that names this system its own way
    nu-plugin-server: {...(do $part nps "nu-plugin-server-v9-{target}" ($script | hash sha256)), targets: {$target: renamed}}
    nu_plugin_ghostty: (do $part ghostty "nu_plugin_ghostty-v9-{target}" ($script | hash sha256))
  }} | to json | save $env.N3_RELEASES
  job spawn { ^$http_nu $"127.0.0.1:($web)" -c $"{|req| .static '($dir)/rel' $req.path}" }
  until "the fake release didn't come up" { (try { http get --full --allow-errors $"http://127.0.0.1:($web)/" } | default {}).status? != null }

  let lack = clanker lacks | where part == http-nu | get -o 0
  ($lack.fetch? == true and $lack.get starts-with "clanker fetch http-nu, or ") | must $"clanker lacks doesn't offer clanker fetch for http-nu: ($lack)"
  try {
    let said = (clank "start").said
    for again in [$said (clank "fetch nu_plugin_ghostty").said] {
      ("nu_plugin_ghostty: refused" in $again and (glob $"($dir)/local/nu_plugin_ghostty*") == []) | must $"a download whose sha256 isn't releases.json's was kept, or not refused: ($again)"
    }
    let got = {|part| let f = $"($dir)/local/($part)"; if ($f | path exists) and (^test -x $f | complete).exit_code == 0 { open --raw $f | hash sha256 } }
    (do $got http-nu) == (open --raw $http_nu | hash sha256) | must $"clanker start didn't fetch http-nu into the local folder: ($said)"
    ^ps -ww -o command= -p (open --raw $"($dir)/local/server.pid") | str contains $"($dir)/local/http-nu" | must $"the board doesn't run on the fetched http-nu: ($said)"
    (do $got nu-plugin-server) == ($script | hash sha256) | must $"a new machine's clanker start didn't fetch nu-plugin-server: ($said)"
    "n3 runs without nu_plugin_ghostty" in $said | must $"clanker start didn't say what it runs without: ($said)"
  } finally { clanker stop }
}

# --------------------------------------------------- the clanker's terminal, moved

# A terminal's rows as text, and nu in it at its prompt, which ends "> ", or
# ": " in vi's insert mode.
def term-rows [path: string, query: string = "top=0&h=500"]: nothing -> string {
  (ask $"($path)/win?($query)").html? | default "" | str replace --all --regex '<[^>]+>' '' | str replace --all '&gt;' '>'
}
def prompt [path: string]: nothing -> nothing {
  until --for 15sec $"nu in ($path) never drew its prompt" {
    let c = try { (ask $"($path)/win?top=0&h=1").cursor }
    $c.visible? == true and (term-rows $path $"top=($c.y)&h=1" | str substring 0..<$c.x) =~ '[>:] $'
  } | ignore
}
def keys [path: string, keys: string]: nothing -> nothing { post --type text/plain $"($path)/input" ({t: text, s: $keys} | to json -r) | ignore }
# Ctrl-C there ends what runs.
def interrupt [path: string, pattern: string]: nothing -> nothing {
  keys $path (char --integer 3)
  until --for 10sec $"Ctrl-C typed in ($path) didn't reach what runs there" { runs $pattern | is-empty } | ignore
}
# A number nothing else on this machine sleeps for, which tells a command apart.
def seconds []: nothing -> int { random int 1_000_000..9_999_999 }
def with-terminals []: nothing -> record { {N3_GHOSTTY: $env.N3_GHOSTTY, N3_PLUGIN_SERVER: $env.N3_PLUGIN_SERVER} }

# Through nu-plugin-server, the terminals and what runs in each outlive a
# restart of the board, and the next board finds the same terminals (n3 #5764,
# #6918).
export def term.kept [] {
  own-board terms (with-terminals) {
    let terms = [/term /term/clanker] | each {|path| {path: $path, secs: (seconds), started: (send $"($path)/open" {}).started} }
    ($terms.0.started < $terms.1.started) | must "the clanker's terminal isn't one of its own"
    for t in $terms {
      prompt $t.path
      keys $t.path $"^sleep ($t.secs)\r"
      until --for 10sec $"the command typed in ($t.path) never started" { runs $"sleep ($t.secs)$" }
    }
    clanker reload
    for t in $terms {
      (send $"($t.path)/open" {}).started == $t.started | must $"after the restart the board opened a new ($t.path)"
      runs $"sleep ($t.secs)$" | is-not-empty | must $"the command started in ($t.path) ended with the board"
      $"sleep ($t.secs)" in (term-rows $t.path) | must $"($t.path) after the restart doesn't show what was typed before it"
      interrupt $t.path $"sleep ($t.secs)$"
    }
  }
}

# clanker relaunch starts the clanker again in the clanker's terminal, the
# board's last column, in the n3 folder, and it outlives clanker reload
# (docs/running.md, The clanker's terminal; n3 #5764, #6918).
export def clanker.relaunch [] {
  let secs = seconds
  let sleeps = {|| runs $"sleep ($secs)$" }
  let col = "/term/clanker"
  # its shells' line editor in vi mode, as a person's config may have it
  own-board relaunch {...(with-terminals), N3_TERMINAL: "nu --no-config-file --no-history -e '$env.config.edit_mode = \"vi\"'"} {
    let refused = {|args, why| let r = clank $"relaunch ($args)"; ($r.exit_code != 0 and $why in $r.stderr) | must $"clanker relaunch ($args) wasn't refused, saying ($why): ($r.said)" }
    # The command runs, as the pid relaunch names, in the n3 folder, or the one
    # --folder names, so the line arrived whole, its cd too.
    let ran = {|args, folder|
      let r = clank $"relaunch ($args)"
      let pids = do $sleeps
      ($r.exit_code == 0 and $pids != [] and $"pid ($pids.0)" in $r.stdout) | must $"clanker relaunch ($args) didn't run its command and name its pid ($pids): ($r.said)"
      let cwd = ^lsof -a -p $pids.0 -d cwd -Fn | lines | last | str substring 1.. | path expand
      $cwd == ($folder | path expand) | must $"the command clanker relaunch ($args) typed runs in ($cwd), not ($folder)"
      $pids
    }
    # without nu-plugin-server it refuses, as the clanker would end at the next
    # reload, and clanker lacks says how to get it
    with-env {N3_PLUGIN_SERVER: ""} {
      clanker lacks | any {|l| $l.part == nu-plugin-server and not $l.needed and "cargo install --locked" in $l.get } | must "clanker lacks doesn't name nu-plugin-server and how to get it"
      do $refused $"/bin/sleep ($secs)" nu-plugin-server
    }
    (do $sleeps) == [] | must "clanker relaunch typed the command though it refused"
    # the person's own command in the drop-down, which relaunch leaves be
    let mine = seconds
    let drop = (send /term/open {}).started
    prompt /term
    keys /term $"^sleep ($mine)\r"
    until --for 10sec "the command typed in the drop-down never started" { runs $"sleep ($mine)$" }

    # into a new clanker's terminal, at once, as on a new machine
    let pids = do $ran $"/bin/sleep ($secs)" $N3
    (send $"($col)/open" {}).started != $drop | must "clanker relaunch typed into the drop-down's terminal"
    ($"sleep ($secs)" not-in (term-rows /term) and (runs $"sleep ($mine)$") != []) | must "clanker relaunch typed into the drop-down, or ended what ran there"
    # a second relaunch while it runs is refused, as the command would take the keys
    do $refused "/bin/sleep 1" running
    clanker reload
    (do $sleeps) == $pids | must "the relaunched command didn't outlive clanker reload"
    interrupt $col $"sleep ($secs)$"

    # into a shell whose line editor was left in vi's normal mode, with keys
    # half typed: read as commands there, the line lost its first letters, `cd
    # /Us`, and the command never ran (n3 #6983). nu draws its prompt again only
    # once every part of the line it ran has ended.
    prompt $col
    keys $col "\u{1b}xyz"
    sleep 500ms
    do $ran $"/bin/sleep ($secs)" $N3
    interrupt $col $"sleep ($secs)$"
    # a clanker started in another folder starts again there, with --folder; a
    # folder that isn't one is refused, and nothing is typed
    do $refused $"--folder ($env.N3_LOCAL)/none /bin/sleep ($secs)" "no such folder"
    prompt $col
    do $ran $"--folder ($env.N3_LOCAL) /bin/sleep ($secs)" $env.N3_LOCAL
    interrupt $col $"sleep ($secs)$"

    # --pipeline runs the command as the harness between clanker feed and
    # clanker show, with this board's settings, and a request is answered
    # through it (n3 #7098); a bare name is adapters/<name>
    for p in [
      {args: $"($nu.current-exe) ($TESTS)/harness.nu ($secs)", types: $"($TESTS)/harness.nu", runs: $"harness.nu ($secs)$", says: "Answered"}
      {args: $"agy ($secs)", types: $"($N3)/adapters/agy", runs: $"stand-ins/agy .*($secs)$", says: "primary answered"}
    ] {
      prompt $col
      let r = clank $"relaunch --pipeline ($p.args)"
      ($r.exit_code == 0 and $p.types in $r.stdout) | must $"clanker relaunch --pipeline ($p.args) failed, or didn't type ($p.types): ($r.said)"
      until $"the harness of clanker relaunch --pipeline ($p.args) isn't running" { runs $p.runs }
      let t = request $"a request for the pipeline of ($p.types | path basename)"
      until $"the clanker's terminal didn't show the pipeline's reply, ($p.says) #($t)." { $"($p.says) #($t)." in (term-rows $col) }
      until "the relaunched pipeline didn't move the cursor past the request it answered" { (open --raw $"($env.N3_LOCAL)/cursor-($env.N3_PORT)" | str trim) >= (frames | where topic == n3.request | last | get id) }
      interrupt $col $p.runs
    }
    interrupt /term $"sleep ($mine)$"
  }
}

# ----------------------------------------------------- copies of the real store

export def real.store [] {
  # a thread's column is "thread niri-col", so a store of threads alone has no
  # class that starts with it (n3 #5705)
  page | $in =~ 'class="[^"]*\bniri-col\b' | must "the page has no columns"
  http get --raw --max-time 20sec $"($env.N3_URL)/sse" | lines | any {|l| "niri-col" in $l } | must "the /sse stream sent no columns"
  # the columns actor is still drawing once it has read the whole store; after a
  # change to fold.nu it reads it all again before it draws (n3 #5852)
  request --for 90sec "okapi contract: a new thread on the real store"
  # that one can be drawn with the whole board, this one only as its event
  # comes: 1.4 seconds alone, and over 8 with every check running
  request --for 30sec "okapi contract: another new thread on the real store"
}

# The boxes of a treemap of many files, laid out a row at a time. Laid out by a
# command that called itself for each row, it stopped at Nushell's limit of 50.
export def files.many [] {
  let files = 1..1500 | each {|i| {n: ($i * 37 mod 211 + 1)} } | sort-by -r n
  let boxes = $files | squarify 0.0 0.0 160.0 120.0
  ($boxes.n == $files.n) | must "a treemap lost a file, or changed their order"
  let whole = $boxes | each {|b| $b.w * $b.h } | math sum
  (($whole - 160 * 120 | math abs) < 0.01) | must $"the boxes cover ($whole) of a map of 19200"
  ($boxes | all {|b| $b.x > -0.01 and $b.y > -0.01 and $b.x + $b.w < 160.01 and $b.y + $b.h < 120.01 }) | must "a box stands outside its treemap"
}

# A copy of the real store shares the live store's first event, which names its
# snapshot, and starts with the columns actor the live board registered. It
# keeps its snapshot in the folder it was told, the contract's, and no board here
# writes the live board's (n3 #3776). tests/contract.py copied the live board's
# snapshots to WORK/seeded and to that folder, then the store, by N3_COPIED.
export def real.apart [] {
  let ends = {|f| try { open $f | query db "SELECT at FROM n3_board" | get 0.at } }
  let name = $"(frames | first | get id).db"
  let mine = $"($env.N3_LOCAL)/snapshot/($name)"
  let seeded = $"($env.WORK)/seeded/($name)"
  let written = {|f| if ($f | path exists) { ls -D $f | get 0.modified } }
  # The copy's columns actor takes its start before any event after it, so once
  # a thread posted now is drawn, the start is done.
  request --for 90sec "okapi contract: a thread after the copy's start"
  let all = frames
  # The copy saves its snapshot once its columns are drawn and search has them
  # too, over the copy of the live one it started from, or new when there was
  # none. A start with nothing new since the live board's snapshot leaves the
  # copy of it as it was, and began from it.
  let began = $all | where topic == xs.actor.n3cols.active | last | get meta.start
  until --for 90sec $"the copy of the real store saved no snapshot in the contract's folder, and didn't begin from the one there: it began from ($began)" {
    let saved = do $written $mine
    $saved != null and ($saved != (do $written $seeded) or (try { $began.after }) == (do $ends $seeded))
  } | ignore
  # A start finds its place in the store by the event the snapshot ends at. One
  # that ended at an event the store doesn't keep was never used (n3 #9438).
  ((do $ends $mine) in (frames | get id)) | must "the snapshot ends at an event the store doesn't keep, so no start can use it"
  let live = $env.N3_REAL_STORE | path dirname | path join local snapshot
  if not ($live | path exists) { return }
  # Of what was written there since the store was copied, a copy's save ends at
  # an event of its own, from its start on. The live board's can't, and may end
  # at one from before the copy, where nothing has come since.
  let now = frames
  let start = $now | where topic == xs.start | last | get id
  let own = $now | skip until {|f| $f.id == $start } | get id
  let new = {|f| $f.modified > ($env.N3_COPIED | into datetime) or not ($env.WORK | path join seeded ($f.name | path basename) | path exists) }
  for f in (ls $live | where name ends-with .db | where $new | get name) {
    let at = do $ends $f
    ($at not-in $own) | must $"a board the contract started saved over the live board's snapshot, or a new one beside it, ($f): it ends at ($at)"
  }
}

# tests/reach.nu replays the end of the store and draws every page; run by hand
# without N3_LAST it replays all of it.
export def columns.reach [] {
  let r = with-env {N3_LAST: "100"} { ^$env.HTTP_NU eval --datastar --store ($env.WORK | path join reach) ($TESTS | path join reach.nu) | complete }
  let said = $"($r.stdout)($r.stderr)"
  "replayed " in $said | must $"tests/reach.nu didn't finish: ($said)"
  let fails = $said | lines | where $it =~ "FAIL " | str replace --regex '^.*?FAIL ' ''
  $fails == [] | must $"($fails | length) failed, the first: ($fails | get -o 0)"
}

# --------------------------------------------------------------- the contract itself

# Every item of the board's inventory (tests/inventory.nu) is touched by some
# check, or is on contract.json's list of what no check touches yet. It runs
# last, once every check has, and says what is now touched.
export def inventory.touched []: nothing -> string {
  let every = {requests: [], rows: []} | inventory named $N3 | get items | each {|i| $"($i.kind): ($i.name)" }
  let hit = open ($env.WORK | path join touched.json) | values | flatten | uniq
  let known = open $"($N3)/contract.json" | get untouched
  let new = $every | where $it not-in $hit and $it not-in $known
  $new == [] | must $"no check touches ($new | str join '; ')"
  let gone = $known | where $it not-in $every
  $gone == [] | must $"contract.json's untouched names what the board no longer has: ($gone | str join '; ')"
  let now = $known | where $it in $hit
  if $now == [] { "" } else { $"now touched, so off contract.json's untouched: ($now | str join '; ')" }
}

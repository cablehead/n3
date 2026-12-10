# n3 on an iPhone: its own routes and templates, sized for a phone. serve.nu
# hands this module every request whose user agent is an iPhone's; a request
# it has no route for returns null, and goes on to the board's own routes
# (/ping, /static, ...).
#
# The page shows one thread (n3 #2475): the one its address names, as the
# board's does (/<thread>, or /<thread>/<card>, n3 #3191), or one document
# (/<document>, or /<document>/<clip>, n3 #4162). Its stream redraws it
# whenever the columns actor says it changed. A thread's Actions, at its
# foot, opens a sheet of what can be done to it (n3 #4167). With no thread
# in its address it shows the home (n3 #3886): a search over threads, the
# threads you pinned and the newest requests. New request, in the header
# of every page, opens a box for a new request over the whole screen (n3
# #4078), as a thread's Follow up opens one for a follow-up.
use http-nu/datastar *
use ../fold.nu
use ../view.nu
use ../columns.nu

const TPL = path self templates
const THREAD = path self ../templates/thread.html
const HOME = path self ../templates/phone_home.html
const LIST = path self ../templates/phone_list.html
const RESULTS = path self ../templates/phone_results.html
# how many of the newest requests the home shows
const RECENT = 15

# Safari, and pai-sho's web view, name the iPhone in the user agent. Pai-sho's
# share extension names only itself, so it still gets the board, and its
# manifest.
export def is-iphone [req: record]: nothing -> bool {
  $req.headers | get -o user-agent | default "" | str contains "iPhone"
}

# The thread a path names, /N or /N/M, by its card; or the document, as
# sN, when /N is one (a link to a clip in it is /N/M, n3 #4162); null when
# it names neither.
def thread-of [b: record, path: string]: nothing -> any {
  let p = $path | parse -r '^/(?<n>\d+)(?:/(?<m>\d+))?$' | get 0?
  if $p == null { return null }
  if ($b.stacks | get -o $p.n) != null { return $"s($p.n)" }
  let c = $b.cards | get -o ($p.m? | default "" | if $in == "" { $p.n } else { $in })
  if $c == null { null } else if $c.re == "" { $c.id | into string } else { $c.re | into string }
}

# A card's time, in ms since the epoch
def ms-of [at: string]: nothing -> int { try { $at | into datetime | into int | $in // 1000000 } catch { 0 } }

# A card's words in a line: its first, without Markdown's marks, and a link
# or a picture as its words
def gist [text: string]: nothing -> string {
  let first = $text | lines | where {|l| $l | str trim | is-not-empty } | first | default "" | str replace -a '**' '' | str replace -r '^#+\s*' '' | str replace -ra '!?\[([^\]]*)\]\([^)]*\)' '$1' | str trim
  if ($first | str length) > 140 { $"($first | str substring 0..<139)..." } else { $first }
}

# A thread as the home lists it (phone_summary.html): its name, where it
# stands, its newest card's first line, and when
def summary [b: record, t: record]: nothing -> record {
  let id = $t.request.id | into string
  let latest = $t.responses | last | default $t.request
  let state = if ($t.request.cleared? | default false) { "cleared" } else { match $t.lane { "needs" => "asks you" "moving" => "working" "snoozed" => "snoozed" _ => "done" } }
  # its state in the badge the board uses: amber when it waits on you
  let badge = match $t.lane { "needs" => "needs" "moving" => "flight" _ => "closed" }
  {id: $id title: ($b.titles? | default {} | get -o $id | default (columns first-line $t.request.text)) state: $state badge: $badge lane: $t.lane text: (gist $latest.text) ms: (ms-of $latest.at) ago: (view ago-text (ms-of $latest.at))}
}

# The home's threads (phone_list.html): those you pinned, newest card first,
# then the newest requests, each its first card as the board draws it, with
# that card's time, so the order is the times shown
export def list [b: record]: nothing -> string {
  let open = $b | fold tasks | where {|t| not ($t.request.cleared? | default false) and $t.lane != "shared" and $t.request.text != "" }
  let pinned = $open | where {|t| "pinned" in (columns own-tags $b ($t.request.id | into string)) } | each {|t| summary $b $t } | sort-by ms --reverse
  let recent = $open | sort-by {|t| ms-of $t.request.at } --reverse | first $RECENT | each {|t| summary $b $t }
  let cards = if ($recent | is-empty) { {} } else { $b | view threads --only ($recent | get id) | reduce --fold {} {|t, acc| $acc | insert ($t.request.id | into string) ($t.request | reject -o edit) } }
  {pinned: $pinned recent: ($recent | each {|s| $s | insert card ($cards | get -o $s.id) } | where card != null)} | .mj $LIST
}

# A search's threads (phone_results.html): search, serve.nu's, gives each
# thread or document with all the words; the home lists the threads
export def results [b: record, q: string, search: closure]: nothing -> string {
  let tasks = $b | fold tasks | reduce --fold {} {|t, acc| $acc | insert ($t.request.id | into string) $t }
  let hits = if ($q | str trim | is-empty) { [] } else {
    do $search $q | where {|r| not ($r.target | str starts-with "s") } | each {|r|
      let t = $tasks | get -o $r.target
      if $t == null { null } else { summary $b $t | update text (gist $r.snippet) }
    } | compact
  }
  {q: ($q | str trim) hits: $hits} | .mj $RESULTS
}

# The home: the search, and the threads
export def home [b: record, search: closure, q: string = ""]: nothing -> string {
  {results: (results $b $q $search) list: (list $b)} | .mj $HOME
}

# A box over the whole screen made for writing (n3 #4078): its name
# between Close and Send on its top row, any pictures pasted under them, and
# the words filling the rest. Closed, its words stay for next time. --open
# draws it open, for /design.
def box [id: string, name: string, sig: string, url: string, attrs: list<string>, --open]: nothing -> string {
  let a = [(if $open { "open" } else { "" }) (view busy-area $sig)] | append $attrs | where $it != "" | str join " "
  $"<dialog id=\"($id)\" class=\"phone-compose\" aria-label=\"($name)\" ($a)><header><button type=\"button\" data-close>Close</button><b>($name)</b></header>(view send-box $sig $url $name --area)</dialog>"
}

# New request, from any page's header: sent, it opens the thread it made.
export def compose [--open]: nothing -> string {
  let go = "$input_made && (el.close(), location.href = '/' + $input_made)"
  box compose "New request" input /request ["data-signals:input_made__ifmissing=\"''\"" $"data-effect=\"($go)\""] --open=$open
}

# A thread's Follow up (n3 #4167), from its Actions: sent, it closes on the
# thread, where the follow-up lands as its newest card.
export def follow [id: string, --open]: nothing -> string {
  box $"follow-($id)" "Follow up" $"fu($id)" $"/followup/($id)" ["data-sent-closes"] --open=$open
}

# A thread's actions (n3 #4167): Actions, at its foot, opens them in a sheet
# from the bottom of the screen, as the board's Actions bar holds them.
# Follow up opens its box; Sleep and Clear put the thread away and go home;
# Wake and Bring back undo them where the thread is. --open draws the
# sheet open, for /design.
export def acts [t: record, --open]: nothing -> string {
  let id = $t.request.id
  let b = {|label, attrs| $"<button type=\"button\" ($attrs)>($label)</button>" }
  let follow = if $t.lane in [finished snoozed moving] { do $b "Follow up" $'data-opens="follow-($id)"' }
  let sleep = if $t.lane in [moving cleared] { null } else if $t.asleep { do $b "Wake" $'data-post="/tag?target=($id)&tag=stashed&on=false"' } else {
    [[k label]; [morning "until morning"] [monday "until Monday"] [hours "for 2 hours"]] | each {|s| do $b $"Sleep ($s.label)" $'data-post="/tag?target=($id)&tag=stashed&" data-sleep="($s.k)" data-home' }
  }
  let clear = if $t.lane == cleared { do $b "Bring back" $'data-post="/clear/($id)?undo=1"' } else if $t.lane != moving { do $b "Clear" $'data-post="/clear/($id)" data-home' }
  let rows = [$follow $sleep $clear] | flatten | compact | str join ""
  $'<div class="lone-acts"><button type="button" data-opens="acts-($id)">Actions</button></div><dialog id="acts-($id)" class="phone-sheet" aria-label="Actions" data-preserve-attr="open"(if $open { " open" } else { "" })>($rows)<button type="button" data-close>Cancel</button></dialog>'
}

# The thread, or the document (sN), drawn by templates/thread.html. A phone
# has no editor to annotate a card or edit a clip in, so they carry no edit.
export def draw [b: record, id: any, --sheet]: nothing -> string {
  if ($id | default "" | into string | str starts-with "s") {
    let s = $b | view stacks --only [($id | str substring 1..)] {|c| $c | reject -o edit } | get 0?
    return ({title: $s.name label: $"document #($id)" cards: $s.clips attrs: $'data-doc="($id)"'} | .mj $THREAD)
  }
  let t = if $id == null { null } else { $b | view threads --all --only [($id | into string)] | get 0? }
  if $t == null { return '<main class="thread lone-thread" id="thread"><p class="sv-help">No open threads.</p></main>' }
  let t = $t | update request { reject -o edit } | update responses { each { reject -o edit } } | update before { each { reject -o edit } }
  let title = $b.titles? | default {} | get -o ($id | into string) | default (columns first-line $t.request.text)
  {title: $title label: $"#($id)" cards: ($t.before | append $t.request | append $t.responses) foot: (acts $t --open=$sheet)
   attrs: $'data-thread="($t.request.id)" data-lane="($t.lane)" ($t.area)'} | .mj $THREAD
}

export def route [req: record, rows: closure, rev: string, search: closure]: nothing -> any {
  match [$req.method ($req.path | str replace -r '^/\d+(/\d+)?$' '/')] {
    ["GET" "/"] => {
      let b = fold board
      let id = thread-of $b $req.path
      let brand = do $rows | where kind == brand | get 0?.html | default ""
      let body = if $id == null { home $b $search } else { draw $b $id }
      {thread: $body sse: $"/iphone/sse?at=($id | default '')" datastar: $DATASTAR_JS_PATH rev: $rev brand_css: $brand home: ($id == null)
       compose: (compose) follow: (if $id != null and not ($id | str starts-with "s") { follow $id } else { "" })} | .mj ($TPL | path join index.html)
    }
    _ => null
  }
}

# The streams the page holds open. serve.nu routes them in its own match,
# as it does the Penstar's: a `let` drops a stream's content type, and an
# event stream served as HTML never starts (n3 #3886).

# The thread, then again each time the columns actor redraws it; with no
# thread, the home's threads, each time the board changes; and each
# heartbeat's echo, which the header's status times (n3 #4065).
export def live [at: string, boot: string]: nothing -> any {
  null | interleave {
    if $at == "" {
      .cat --follow --new | where topic == "n3.cols" | each { [(list (fold board) | to datastar-patch-elements)] } | view settled
    } else {
      .cat --follow --new | where topic == "n3.cols" | where {|f| ($f.meta.all? | default false) or ($at in ($f.meta.ids? | default [])) }
      | each { [(draw (fold board) $at | to datastar-patch-elements)] }
      | prepend [[(draw (fold board) $at | to datastar-patch-elements)]]
      | view settled
    }
  } { .bus sub "n3.beat" | each {|e| {beat: ($e.value.n? | default "")} | to datastar-patch-signals } }
  | prepend ({beat: $"open:($boot)"} | to datastar-patch-signals)
  | to sse
}

# The home's search: the threads with every word typed, as summaries.
export def found [req: record, search: closure]: nothing -> any {
  let q = try { $req.query.datastar? | default "{}" | from json | get -o q | default "" } catch { "" }
  [(results (fold board) $q $search | to datastar-patch-elements)] | to sse
}

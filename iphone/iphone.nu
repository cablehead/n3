# n3 on an iPhone: its own routes and templates, sized for a phone. serve.nu
# hands this module every request whose user agent is an iPhone's; a request
# it has no route for returns null, and goes on to the board's own routes
# (/ping, /static, ...).
#
# The page shows one thread (n3 #2475): the one its address names, as the
# board's does (?at=N for a thread, ?at=kN for a card), else the newest
# thread the board shows. Its stream redraws the thread whenever the
# columns actor says it changed.
use http-nu/datastar *
use ../fold.nu
use ../view.nu
use ../columns.nu

const TPL = path self templates
const THREAD = path self ../templates/thread.html

# Safari, and pai-sho's web view, name the iPhone in the user agent. Pai-sho's
# share extension names only itself, so it still gets the board, and its
# manifest.
export def is-iphone [req: record]: nothing -> bool {
  $req.headers | get -o user-agent | default "" | str contains "iPhone"
}

# The thread an address names: at=N or at=kN, a card anywhere in it; else
# the newest thread of rows (the board's columns, as serve.nu keeps them)
# that is not cleared or stashed.
def thread-of [b: record, at: any, rows: list]: nothing -> any {
  let n = $at | default "" | into string | parse -r '^k?(?<n>\d+)$' | get 0?.n
  let c = if $n == null { null } else { $b.cards | get -o $n }
  if $c != null { return (if $c.re == "" { $c.id | into string } else { $c.re | into string }) }
  $rows | where kind == task | where {|r| "cleared" not-in $r.tags and "stashed" not-in $r.tags } | sort-by ms --reverse | get 0?.id
}

# The thread, drawn by templates/thread.html. A phone has no editor to
# annotate a card in, so its cards carry no edit.
export def draw [b: record, id: any]: nothing -> string {
  let t = if $id == null { null } else { $b | view threads --all --only [($id | into string)] | get 0? }
  if $t == null { return '<main class="thread lone-thread" id="thread"><p class="sv-help">No open threads.</p></main>' }
  let t = $t | update request { reject -o edit } | update responses { each { reject -o edit } } | update before { each { reject -o edit } }
  let title = $b.titles? | default {} | get -o ($id | into string) | default (columns first-line $t.request.text)
  {t: $t title: $title} | .mj $THREAD
}

export def route [req: record, rows: closure, rev: string]: nothing -> any {
  match [$req.method $req.path] {
    ["GET" "/"] => {
      let b = fold board
      let rs = do $rows
      let id = thread-of $b ($req.query.at? | default null) $rs
      let brand = $rs | where kind == brand | get 0?.html | default ""
      {thread: (draw $b $id) sse: $"/iphone/sse?at=($id | default '')" datastar: $DATASTAR_JS_PATH rev: $rev brand_css: $brand} | .mj ($TPL | path join index.html)
    }
    # the thread, then again each time the columns actor redraws it
    ["GET" "/iphone/sse"] => {
      let id = $req.query.at? | default "" | if $in == "" { null } else { $in }
      .cat --follow --new | where topic == "n3.cols" | where {|f| $id != null and (($f.meta.all? | default false) or ($id in ($f.meta.ids? | default []))) }
      | each { draw (fold board) $id | to datastar-patch-elements }
      | prepend (draw (fold board) $id | to datastar-patch-elements)
      | to sse
    }
    _ => null
  }
}

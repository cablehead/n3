# n3 on the Penstar eNote 2: its own routes and templates, light enough for
# its e-ink screen and its Chrome 116. serve.nu hands this module every
# request whose user agent is the Penstar's; a request it has no route for
# returns null, and goes on to the board's own routes (/ping, /static, ...).
#
# The page lists the stacks that hold clips, newest first; ?s=<id> opens
# one to read and mark up in ink, a screen at a time (n3 #2979). Send posts
# each marked page as a picture, through the board's own /upload and
# /request.
use ../fold.nu
use ../view.nu

const TPL = path self templates

# The Penstar names itself N10Pro, in its browser and in Pai Sho's web view.
export def is-penstar [req: record]: nothing -> bool {
  $req.headers | get -o user-agent | default "" | str contains "N10Pro"
}

export def route [req: record]: nothing -> any {
  match [$req.method $req.path] {
    ["GET" "/"] => {
      let b = fold board
      let s = $req.query.s? | default "" | parse -r '^(?<n>\d+)$' | get 0?.n
      let stack = if $s == null { null } else { $b.stacks | get -o $s }
      if $stack == null {
        let stacks = $b.stacks | values | where {|s| $s.clips | is-not-empty } | sort-by at --reverse | each {|s| {id: $s.id name: $s.name n: ($s.clips | length)} }
        {stacks: $stacks} | .mj ($TPL | path join index.html)
      } else {
        let clips = $stack.clips | each {|i| $b.clips | get -o ($i | into string) } | compact | each {|c|
          {id: $c.id html: (.cas $c.hash | default "" | into string | view clip-html ($c.type? | default ''))}
        }
        {stack: {id: $stack.id name: $stack.name} clips: $clips} | .mj ($TPL | path join index.html)
      }
    }
    _ => null
  }
}

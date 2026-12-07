# n3 on the Penstar eNote 2: its own routes and templates, light enough for
# its e-ink screen and its Chrome 116. serve.nu hands this module every
# request whose user agent is the Penstar's; a request it has no route for
# returns null, and goes on to the board's own routes (/ping, /static, ...).

const TPL = path self templates

# The Penstar names itself N10Pro, in its browser and in Pai Sho's web view.
export def is-penstar [req: record]: nothing -> bool {
  $req.headers | get -o user-agent | default "" | str contains "N10Pro"
}

export def route [req: record]: nothing -> any {
  match [$req.method $req.path] {
    ["GET" "/"] => { {} | .mj ($TPL | path join index.html) }
    _ => null
  }
}

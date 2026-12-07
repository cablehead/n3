# n3 on an iPhone: its own routes and templates, sized for a phone. serve.nu
# hands this module every request whose user agent is an iPhone's; a request
# it has no route for returns null, and goes on to the board's own routes
# (/ping, /static, ...).

const TPL = path self templates

# Safari, and pai-sho's web view, name the iPhone in the user agent. Pai-sho's
# share extension names only itself, so it still gets the board, and its
# manifest.
export def is-iphone [req: record]: nothing -> bool {
  $req.headers | get -o user-agent | default "" | str contains "iPhone"
}

export def route [req: record]: nothing -> any {
  match [$req.method $req.path] {
    ["GET" "/"] => { {} | .mj ($TPL | path join index.html) }
    _ => null
  }
}

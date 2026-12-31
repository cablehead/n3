#!/usr/bin/env nu
# Everything on the board, read from its code (n3 #5208): each kind of request
# the server answers, each kind of event the store keeps, each clanker command,
# each row of the Actions menu (the page's own, and the server's list of
# actions on a stack, acts.nu) and each key the ? list shows. Each list is read
# from the code itself, so it is complete by construction, and each item can
# say whether a request, frame, command, row or key it is handed is one of its
# own.
#
#     nu tests/inventory.nu N3_DIR [TOUCHED_JSON]
#
# prints the lists as Markdown, each item with the checks that touched it in
# the contract run that wrote TOUCHED_JSON (tests/contract.py writes it to
# WORK_DIR/touched.json).

const LISTS = [
  [kind title];
  [request "Requests the server answers"]
  [event "Kinds of event the store keeps"]
  [command "Clanker commands"]
  [row "Rows of the Actions menu"]
  [key "Keys the ? list shows"]
]

# A file's lines, each with its text and where it is.
def code [n3: path, file: string]: nothing -> table<text: string, at: string> {
  open --raw ($n3 | path join $file) | lines | enumerate | each {|l| {text: $l.item, at: $"($file):($l.index + 1)"} }
}

# The first of the lines that matches.
def line [rx: string]: table -> record { where text =~ $rx | first }

# The lines from the first that matches.
def from-line [rx: string]: table -> table { skip while {|l| $l.text !~ $rx } }

# The arms of the Nushell match on the first of the lines, each
# ["METHOD" "path"] (| ...) with an optional guard, up to the match's closing
# brace at its own indent.
def arms []: table -> list {
  let lines = $in
  let indent = $lines.0.text | parse --regex '^(?<i> *)' | get 0.i
  $lines | skip 1 | take while {|l| $l.text != $"($indent)}" } | each {|l|
    let arm = $l.text | parse --regex ('^' + $indent + '  (?<pats>\[[^\]]*\](?: \| \[[^\]]*\])*)(?: if (?<guard>.+?))? => ') | get -o 0
    if $arm != null {
      let pre = $arm.guard | default "" | parse --regex 'str starts-with "(?<x>[^"]+)"' | get -o 0.x
      let rx = $arm.guard | default "" | parse --regex "=~ '(?<x>[^']+)'" | get -o 0.x
      $arm.pats | parse --regex '\["(?<method>[A-Z]+)" (?:"(?<path>[^"]*)"|\$\w+)\]' | each {|p|
        {method: $p.method} | merge (
          if ($p.path | is-not-empty) { {name: ($p.path | str replace ":id" "N"), own: {path: $p.path}}
          } else if $pre != null { {name: $"($pre)…", own: {prefix: $pre}}
          } else if $rx != null { {name: ($rx | readable), own: {re: $rx}}
          } else { error make {msg: $"($l.at): an arm whose path the inventory can't read"} })
        | insert at $l.at
      }
    } else if $l.text starts-with $"($indent)  _ => " {
      [{method: null, name: "anything else", own: {other: true}, at: $l.at}]
    } else { [] }
  } | flatten
}

# ^/undo/[0-9a-z]+$ reads as /undo/ID, ^/diff/\d+/\d+/?$ as /diff/N/N
def readable []: string -> string {
  str trim --char "^" | str trim --char "$" | str replace --all "/?" "" | str replace --all '\d+' "N" | str replace --all "[0-9a-z]+" "ID"
}

def requests [n3: path]: nothing -> list {
  let s = code $n3 serve.nu
  # old addresses, sent on to where they are now (old-place)
  let old = $s | from-line '^def old-place' | first 20
  let olds = [
    [rx name own];
    ['\^/stacks/' "GET /stacks/N, an old address of a stack" {re: '^/stacks/\d+/?$'}]
    ['"/requests/"' "GET /requests/, the board's old address" {path: "/requests/"}]
    ['\$q\.at\?' "GET /?at=, ?s= or ?t=, the old addresses of a column or card" {path: "/", query: [at s t]}]
  ] | each {|o| {kind: request, name: $o.name, where: ($old | line $o.rx).at, method: GET, old: true, ...$o.own} }
  # the Penstar's and the iPhone's own pages, by the device's user agent
  let devices = [
    [name file ua];
    [Penstar penstar/penstar.nu [N10Pro Supernote]]
    [iPhone iphone/iphone.nu [iPhone]]
  ] | each {|d|
    let route = code $n3 $d.file | from-line '^export def route'
    let actions = if $d.name == Penstar {
      [{kind: request, name: "Penstar GET /N/actions", where: ($route | first 10 | line '/actions\$').at, method: GET, re: '^/\d+/actions$', device: $d.ua}]
    } else { [] }
    $actions | append ($route | from-line 'match \[\$req\.method' | arms | where method != null | each {|a|
      # the device's page of a column or card is its "/"
      let a = if $a.own.path? == "/" { $a | merge {name: "/, /N or /N/M", own: {re: '^/(\d+(/\d+)?)?$'}} } else { $a }
      {kind: request, name: $"($d.name) ($a.method) ($a.name)", where: $a.at, method: $a.method, device: $d.ua, ...$a.own}
    })
  } | flatten
  [
    ...$olds
    ...$devices
    # the Datastar script, with Rocket, which http-nu serves itself
    # (--datastar-rocket), before serve.nu
    {kind: request, name: "GET /datastar-rocket@….js, the Datastar script, which http-nu serves", where: (code $n3 templates/base.html | line 'src="\{\{ datastar \}\}"').at, method: GET, re: '^/datastar-rocket@[^/]+\.js$'}
    {kind: request, name: "GET /, /N or /N/M, the board's page", where: ($s | line 'return \(page ').at, method: GET, re: '^/(\d+(/\d+)?)?$'}
    ...($s | from-line 'match \[\$req\.method \(\$req\.path \| str replace' | arms | each {|a|
      let name = if $a.method == null { "Any other address, which gets No such page" } else { $"($a.method) ($a.name)" }
      {kind: request, name: $name, where: $a.at, method: $a.method, ...$a.own}
    })
  ]
}

# Every topic the fold reads, and every one the code appends, but the store's
# own (xs.*).
def events [n3: path]: nothing -> list {
  let folded = code $n3 fold.nu | where text =~ '^\s*"n3\.[a-z.]+"( \| "n3\.[a-z.]+")* =>'
    | each {|l| $l.text | split row "=>" | first | parse --regex '"(?<topic>n3\.[a-z.]+)"' | insert at $l.at } | flatten
  let appended = glob $"($n3)/**/*.nu" --exclude [**/local/** **/store/** **/tests/** **/.git/** **/node_modules/**]
    | path relative-to $n3 | where $it != design.nu | sort-by {|f| $f | path split | length } {|f| $f }
    | each {|f| code $n3 $f | where text =~ '\.append [a-z]' | each {|l| $l.text | parse --regex '\.append (?<topic>[a-z0-9_]+\.[a-z0-9_.]+)' | insert at $l.at } | flatten } | flatten
    | where topic !~ '^xs\.'
  $folded | append $appended | uniq-by topic | sort-by topic | each {|t| {kind: event, name: $t.topic, where: $t.at, topic: $t.topic} }
}

def commands [n3: path]: nothing -> list {
  code $n3 clanker.nu | each {|l|
    $l.text | parse --regex '^export def (?:--\w+ )*(?<name>[\w-]+)' | each {|c| {kind: command, name: $"clanker ($c.name)", where: $l.at, command: $c.name} }
  } | flatten
}

# A row whose words the code makes as it draws it, by the expression after its
# label, named here as the person would know it, each with how to tell its rows
# from the rest: the row's words, the menu's heading, the heading above the row
# and what was typed. An expression that starts with another comes before it.
def dynamic []: nothing -> table {
  [
    [code name is];
    ['($e.item +' "An ask's choice, from the list under its question" {|r| $r.choice? == true and ($r.typed == "" or $r.label ends-with "”") }]
    ['$"($pr) +' "Squash merge a PR, with what you typed" {|r| $r.label starts-with "Squash merge" and " + “" in $r.label }]
    ['$e.item' "An ask's choice, found by what you typed" {|r| $r.choice? == true and $r.typed != "" and " + “" not-in $r.label }]
    ['$r.what' "Recent: a change to undo" {|r| $r.head starts-with "Recent" }]
    ['$c.name' "Find stack: a column, before you type" {|r| $r.head == "Find stack" and $r.typed == "" }]
    ['($gone' "Find stack: a stack its words found" {|r| $r.head == "Find stack" and $r.typed != "" }]
    ['$edit' "Proofread: take the proofread words" {|r| $r.group starts-with "Proofread" and $r.label != "Keep mine" }]
    ['$pr' "Squash merge a PR" {|r| $r.label starts-with "Squash merge" and " + “" not-in $r.label }]
  ]
}

# The menu draws acts.nu's rows with these, and the inventory reads those rows
# from acts.nu itself.
const SERVER = ['$r.label' '$c.label' '($r.say']

# Nushell in parens, holding strings and parens of its own, six deep; and a
# string, "…" or a $"…" template with code in its parens.
def parens []: nothing -> string {
  0..5 | reduce --fold '\([^()]*\)' {|_, inner| r#'\((?:[^()"']|"(?:\\.|[^"\\])*"|'[^']*'|INNER)*\)'# | str replace INNER $inner }
}
def strings []: nothing -> string { r#'\$"(?:\\.|PARENS|[^"\\(])*"|"(?:\\.|[^"\\])*"'# | str replace PARENS (parens) }

def escaped []: string -> string { str replace --all --regex '[()\[\]{}?*+\-|^$\\.&~# ]' '\$0' }

# The rows the server draws in the menu (menu.nu), and its list of actions on a
# stack (acts.nu): each label, and each say, the row your typed words make. A
# label made as it is drawn reads as … for each part it makes, or thread or
# stack for the stack's kind.
def menu-rows [n3: path]: nothing -> list {
  let dynamic = dynamic
  let parens = parens
  let strings = strings
  # a label is one string or template, or the strings of an expression in parens
  let head = $"^\(?:($strings)|($parens)\)"
  let rows = [acts.nu menu.nu] | each {|f| code $n3 $f } | flatten
    | where text !~ "pick: box"  # the menu's own box, not a row
    | each {|l| $l.text | split row --regex '\b(?=(?:label|say): )' | skip 1 | each {|x|
      let kind = $x | split row ": " | first
      let x = $x | str replace --regex '^\w+: ' ""
      let made = $dynamic | where {|d| $x starts-with $d.code and ($x | str substring ($d.code | str length).. ) !~ '^[\w.]' } | get -o 0
      if ($SERVER | any {|s| $x starts-with $s }) { return [] }
      if $made != null { return [{kind: row, name: $made.name, where: $l.at, dynamic: $made.code}] }
      let its = $x | parse --regex $"\(?<x>($head)\)" | get -o 0.x | default "" | parse --regex $"\(?<s>($strings)\)" | get s | each {|s|
        let own = $s | str replace --regex '^\$?"' "" | str replace --regex '"$' ""
        let code = if $s starts-with "$" { $own | parse --regex $"\(?<!\\\\\)\(?<x>($parens)\)" | get x } else { [] }
        let text = if ($code | is-empty) { [$own] } else { $own | split row --regex $"\(?<!\\\\\)($parens)" }
        let text = if $kind == say { $text | each { split row "%" } | flatten } else { $text }
        if ($text | length) == 1 { return {kind: row, name: $text.0, where: $l.at, label: $text.0} }
        let whole = $kind == label and ($code | all {|c| $c == '($p.kind)' })
        {
          kind: row
          name: ($text | str join (if $whole { "thread or stack" } else { "…" }))
          where: $l.at
          re: $"^($text | each { escaped } | str join (if $whole { '(thread|stack)' } else { '.+' }))$"
        }
      }
      if ($its | is-empty) { error make {msg: $"($l.at): a ($kind) the inventory can't read"} }
      $its
    } | flatten } | flatten
  # a row read the more surely first: words before a pattern, and a pattern
  # with more words of its own before one with fewer
  $rows | group-by name --to-table | each {|g| $g.items.0 | update where ($g.items.where | str join ", ") }
    | sort-by {|r| if $r.label? != null { 0 } else if $r.re? != null { 1 } else { 2 } } {|r| 0 - ($r.re? | default "" | split chars | length) }
}

# Each key the board's list of keys has (ACTIONS), as the ? list names it.
def keys [n3: path]: nothing -> list {
  let js = {|| $'"($in | str replace --all '"' '\"')"' | from json }
  code $n3 templates/niri.html | from-line 'const ACTIONS = \[' | skip 1 | take while {|l| ($l.text | str trim) != "];" } | each {|l|
    $l.text | parse --regex r#'key: '(?<key>(?:[^'\\]|\\.)*)''# | first 1 | each {|k|
      let key = $k.key | do $js
      let label = $l.text | parse --regex r#'label: (?:\(c\) => )?['`](?<x>(?:[^'`\\]|\\.)*)['`]'# | get -o 0.x
      let says = if $label == null { "?" } else { $label | do $js | str replace --all "${kindOf(c)}" "thread or stack" }
      {kind: key, name: $"($key): ($says)", where: $l.at, key: $key}
    }
  } | flatten
}

def everything [n3: path]: nothing -> list {
  [...(requests $n3) ...(events $n3) ...(commands $n3) ...(menu-rows $n3) ...(keys $n3)]
}

# Which item a touch is: the first of its kind that owns it, in the order the
# server or the menu tries them. Many are named in one go, each null when none
# owns it.
def request-of [items: list]: record -> any {
  let r = $in
  # the server's own arms read the path with a last number as :id
  let norm = $r.path | str replace --regex '/\d+$' "/:id"
  for it in $items {
    if $it.method? != null and $it.method != $r.method { continue }
    if $it.device? != null and not ($it.device | any {|d| $d in $r.ua }) { continue }
    if $it.query? != null and not ($it.query | any {|q| $q in $r.query }) { continue }
    if ($it.path? != null and $it.path in [$r.path $norm]) or ($it.prefix? != null and $r.path starts-with $it.prefix) or ($it.re? != null and $r.path =~ $it.re) or $it.other? == true { return $it.name }
  }
}

def row-of [items: list, made: list]: record -> any {
  let r = $in
  $items | where {|it| $it.label? == $r.label } | append ($items | where {|it| $it.re? != null and $r.label =~ $it.re })
    | get -o 0.name | default ($made | where {|d| do $d.is $r } | get -o 0.name)
}

# The inventory, and the name of each request and each row it is handed.
export def named [n3: path]: record<requests: list, rows: list> -> record {
  let said = $in
  let items = everything $n3
  let requests = $items | where kind == request
  let rows = $items | where kind == row
  let codes = dynamic
  let made = $rows | where dynamic? != null | each {|row| $codes | where code == $row.dynamic | first }
  {
    items: $items
    requests: ($said.requests | par-each --keep-order {|r| {name: ($r | request-of $requests)} } | get name)
    rows: ($said.rows | each {|r| {name: ($r | row-of $rows $made)} } | get name)
  }
}

# A section for each list: what no check touches first, with where it is in the
# code, then each touched item with its checks, or how many when there are more
# than a few.
def main [n3: path, touched?: path] {
  let items = everything ($n3 | path expand)
  let by = if $touched == null { [] } else { open $touched | transpose check item | sort-by check | flatten item }
  let found = $items | insert checks {|it| let name = $"($it.kind): ($it.name)"; $by | where item == $name | get check }
  $LISTS | each {|list|
    let its = $found | where kind == $list.kind
    let gaps = $its | where checks == []
    let hit = $its | where checks != []
    [
      $"## ($list.title)\n"
      ...(if ($gaps | is-empty) { [] } else { ["No check touches these:\n" ...($gaps | each {|it| $"- `($it.name)`, at `($it.where)`" }) ""] })
      (if ($gaps | is-empty) { "Every one is touched by a check:\n" } else { "The checks touch these:\n" })
      ...($hit | each {|it| $"- `($it.name)`: (if ($it.checks | length) > 4 { $'($it.checks | length) checks' } else { $it.checks | each {|c| $'`($c)`' } | str join ', ' })" })
      ""
    ]
  } | flatten | str join "\n" | print
}

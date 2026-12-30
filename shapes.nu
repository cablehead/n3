# The shape of a card, checked twice: by `clanker answer` before it posts,
# and by the board's /respond and /cards routes before they append, so a
# card the fold can't read never reaches the store (n3 #4975). Each check
# answers the problems it found, one sentence each, and nothing when the
# card is fine.
#
#   use shapes.nu
#   {text: "Done.", status: done} | shapes card       # a new card: []
#   {choices: "One Two"} | shapes update               # an update: [...]

# The statuses the fold reads: an ask has none, and the others close or
# hold its thread (fold.nu, tasks).
export const STATUSES = ["" "done" "in-flight" "snoozed" "settled"]
const HERE = path self .

# A card's or document's type names a folder of renders, in types/ or this
# host's local/types/ (types/mod.nu), its case ignored.
export def types []: nothing -> list<string> {
  [($HERE | path join types) ($HERE | path join local types)] | where {|d| $d | path exists } | each {|d| ls $d | where type == dir | get name | path basename } | flatten | uniq
}

# record, list, string, bool, ... as Nushell describes a value, with a
# table counted as a list.
def kind []: any -> string {
  let d = $in | describe
  if ($d | str starts-with "record") { "record" } else if ($d | str starts-with "list") or ($d | str starts-with "table") { "list" } else { $d }
}

def text-problems [t: any]: nothing -> list<string> {
  if ($t | kind) != "string" { return ["text must be a string"] }
  if ($t | str trim | is-empty) { return ["text is empty"] }
  []
}

def status-problems [s: any]: nothing -> list<string> {
  if $s in $STATUSES { [] } else { [$"status must be one of done, in-flight, snoozed, settled, or empty for an ask, not ($s | to nuon)"] }
}

export def type-problems [t: any]: nothing -> list<string> {
  let ts = types
  if ($t | kind) == "string" and ($t | str lowercase) in $ts { [] } else { [$"type must be one of ($ts | str join ', '), not ($t | to nuon)"] }
}

# A step is {label, done}: what it is, and whether it's done.
def steps-problems [ss: any]: nothing -> list<string> {
  if ($ss | kind) != "list" { return ["steps must be a list of {label, done}"] }
  $ss | enumerate | each {|e|
    let s = $e.item
    let n = $e.index + 1
    if ($s | kind) != "record" { return [$"step ($n) must be a record {label, done}"] }
    let extra = $s | columns | where $it not-in [label done]
    [
      (if ($s.label? | kind) != "string" or ($s.label? | default "" | str trim | is-empty) { $"step ($n) needs a label" })
      (if ($s.done? | kind) != "bool" { $"step ($n) needs done, true or false" })
      (if ($extra | is-not-empty) { $"step ($n) has fields a step doesn't: ($extra | str join ', ')" })
    ] | compact
  } | flatten
}

# A choice is the label on its button: a list keeps each label whole, where
# a shell split unquoted labels into one button a word (n3 #4975).
def choices-problems [cs: any]: nothing -> list<string> {
  if ($cs | kind) != "list" { return ["choices must be a list of labels"] }
  $cs | enumerate | each {|e|
    if ($e.item | kind) != "string" or ($e.item | str trim | is-empty) { $"choice ($e.index + 1) must be a label of words" }
  } | compact
}

def unknown [c: record, known: list<string>]: nothing -> list<string> {
  let extra = $c | columns | where $it not-in $known
  if ($extra | is-empty) { [] } else { [$"a card has no field ($extra | str join ', ')"] }
}

# A new card, as POST /respond/<task> takes it: text, and any of type,
# status, steps and choices.
export def card []: any -> list<string> {
  let c = $in
  if ($c | kind) != "record" { return ["a card must be a record"] }
  [
    (unknown $c [text type status steps choices])
    (if "text" in ($c | columns) { text-problems $c.text } else { ["a card needs text"] })
    (if "type" in ($c | columns) { type-problems $c.type } else { [] })
    (if "status" in ($c | columns) { status-problems $c.status } else { [] })
    (if "steps" in ($c | columns) { steps-problems $c.steps } else { [] })
    (if "choices" in ($c | columns) { choices-problems $c.choices } else { [] })
  ] | flatten
}

# An update to a card, as POST /cards/<id> takes it: at least one of text,
# status and steps, the only fields an update can change. An update with
# none of them once broke every fold after it (n3 #2873).
export def update []: any -> list<string> {
  let c = $in
  if ($c | kind) != "record" { return ["an update must be a record"] }
  let set = $c | columns | where $it in [text status steps]
  [
    (if "choices" in ($c | columns) { ["an update can't change choices: post a new card"] } else { [] })
    (unknown ($c | reject -o choices) [text status steps])
    (if ($set | is-empty) { ["an update must set text, status or steps"] } else { [] })
    (if "text" in ($c | columns) { text-problems $c.text } else { [] })
    (if "status" in ($c | columns) { status-problems $c.status } else { [] })
    (if "steps" in ($c | columns) { steps-problems $c.steps } else { [] })
  ] | flatten
}

# A repository's clone or a pull request to follow, as POST /pulls takes it.
export def pull []: any -> list<string> {
  let c = $in
  if ($c | kind) != "record" { return ["a pull request must be a record"] }
  let repo = if ($c.repo? | kind) == "string" and $c.repo =~ '^[\w.-]+/[\w.-]+$' { $c.repo } else { null }
  let origin = if $repo == null or ($c.folder? | kind) != "string" { null } else { ^git -C ($c.folder | path expand) remote get-url origin | complete | get stdout | str trim | str replace -r '\.git$' '' }
  let extra = $c | columns | where $it not-in [repo folder number thread try note scheduled]
  [
    (if $repo == null { "repo must be owner/name" })
    (if $c.folder? == null and $c.number? == null { "it needs a number to follow, or the folder of the repository's clone" })
    (if $c.folder? != null and $repo != null and not ($origin | default "" | str ends-with $repo) { $"folder must be a clone of ($repo)" })
    ...([number thread] | each {|k| if ($c | get -o $k) != null and ($c | get $k | kind) != "int" { $"($k) must be a whole number" } })
    ...([try note scheduled] | each {|k| if ($c | get -o $k | kind) not-in [string nothing] { $"($k) must be a string, or null to take it off" } })
    (if ($extra | is-not-empty) { $"a pull request has no field ($extra | str join ', ')" })
  ] | compact
}

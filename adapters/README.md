# Pipeline adapters

An adapter sits between `clanker feed` and `clanker show` so any headless LLM harness can run as the clanker:

```
clanker feed | adapters/<name> [harness flags...] | clanker show
```

`clanker relaunch --pipeline <name> [flags...]` resolves a bare name to an executable in this folder, or runs the command as given when it is a path or another program.

## Input on stdin

`clanker feed` writes one JSON object per line: first every board event the clanker hasn't seen, together, then each as it comes.

```json
{"kind":"events","events":[{"frame":"03hf...","type":"request","id":"7098","re":"","text":"Add adapters",...}],"prompt":"{\"frame\":\"03hf...\",...}\n\nTHREAD #7098 ..."}
```

- `events`: the events, oldest first. Each has the id of its frame in the store (`frame`), its `type` (`request`, `followup` or `answer`), its card's `id`, its thread's first card (`re`, empty for a new request), and its words (`text`, or `answer` for an answer).
- `prompt`: the full text to hand to the harness: the events, a JSON line each, then a blank line, their threads and the reminder.

## Output on stdout

The adapter writes one JSON object per line to `clanker show`, with `kind` set to one of `taken`, `text`, `tool`, `compact`, or `done`. Any non-JSON line is printed verbatim.

```json
{"kind":"taken","events":[{"frame":"03hf...","type":"request","id":"7098","re":"","text":"Add adapters",...}]}
{"kind":"text","text":"Working on it."}
{"kind":"tool","name":"Bash","detail":"git status"}
{"kind":"compact","before":40652,"after":13536}
{"kind":"done","ok":true,"reason":"success"}
```

- `taken`: the harness took these `events` into its active turn, as they came. `clanker show` prints a heading for each.
- `text`: assistant reply text to print.
- `tool`: a tool call with `name` and an optional short `detail`.
- `compact`: a context summary boundary. `before` and `after` are optional token counts or strings.
- `done`: the turn ended. `ok` is a boolean and `reason` is a short status string. `clanker show` moves the cursor past the last event taken in only when `done` arrives with `ok` true, so one never finished or whose turn failed comes again on restart.

## Included adapters

- `adapters/claude`: wraps `claude` (override with `N3_CLAUDE`) with `--print --input-format stream-json --output-format stream-json --verbose --replay-user-messages` and any extra flags passed to the adapter.
- `adapters/agy`: wraps `agy` (override with `N3_AGY`) with `--input-format stream-json --output-format stream-json` and any extra flags passed to the adapter. When the active model's quota runs out, it checks `agy usage --json` and fails over to `--fallback-model` (or `N3_AGY_FALLBACK_MODEL`, default `claude-sonnet-5-5-high`, or `none` to disable), replays any interrupted events, and returns to the primary model once its reset time passes. When no bucket has quota left, it posts a snoozed card on the interrupted task, sleeps until the earliest reset time plus `N3_AGY_RESET_BUFFER` seconds (default `30`), and replays the interrupted events.

## Writing a new adapter

An executable in any language works as long as it flushes stdout after each line and terminates its child process on SIGTERM or stdin EOF.

```nu
#!/usr/bin/env nu
def emit []: record -> nothing { print ($in | to json -r) }

def --wrapped main [...flags: string] {
  ^cat | lines | each { from json } | where kind == events | each {|d|
    {kind: taken, events: $d.events} | emit
    # Hand $d.prompt to your harness, then emit text/tool/compact lines.
    {kind: text, text: $"Received ($d.events | length) events."} | emit
    {kind: done, ok: true, reason: success} | emit
  } | ignore
}
```

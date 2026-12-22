# Pipeline adapters

An adapter sits between `engine feed` and `engine show` so any headless LLM harness can run as the engine:

```
engine feed | adapters/<name> [harness flags...] | engine show
```

`engine relaunch --pipeline <name> [flags...]` resolves a bare name to an executable in this folder, or runs the command as given when it is a path or another program.

## Input on stdin

`engine feed` writes one JSON object per line as board events arrive:

```json
{"kind":"event","frame":"03hf...","type":"request","id":"7098","re":"","text":"Add adapters","prompt":"{\"type\":\"request\",...}\n\nTHREAD #7098 ..."}
```

- `frame`: the store frame id of the event, used by `engine show` to advance the cursor.
- `type`: `request`, `followup`, or `answer`.
- `id`: the card id as a string.
- `re`: the task's root card id for a follow-up or answer, or empty string for a new request.
- `text`: a short display summary of the event.
- `prompt`: the full text to hand to the harness, including the event JSON, its thread, and the reminder.

## Output on stdout

The adapter writes one JSON object per line to `engine show`, with `kind` set to one of `taken`, `text`, `tool`, `compact`, or `done`. Any non-JSON line is printed verbatim.

```json
{"kind":"taken","frame":"03hf...","type":"request","id":"7098","re":"","text":"Add adapters"}
{"kind":"text","text":"Working on it."}
{"kind":"tool","name":"Bash","detail":"git status"}
{"kind":"compact","before":40652,"after":13536}
{"kind":"done","ok":true,"reason":"success"}
```

- `taken`: the harness took this event into its active turn. `engine show` prints a heading and records `frame` as the latest taken frame.
- `text`: assistant reply text to print.
- `tool`: a tool call with `name` and an optional short `detail`.
- `compact`: a context summary boundary. `before` and `after` are optional token counts or strings.
- `done`: the turn ended. `ok` is a boolean and `reason` is a short status string. `engine show` advances the cursor past the last `taken` frame only when `done` arrives with `ok` true, so an event taken in but never finished or whose turn failed comes again on restart.

## Included adapters

- `adapters/claude`: wraps `claude` (override with `N3_CLAUDE`) with `--print --input-format stream-json --output-format stream-json --verbose --replay-user-messages` and any extra flags passed to the adapter.
- `adapters/agy`: wraps `agy` (override with `N3_AGY`) with `--input-format stream-json --output-format stream-json` and any extra flags passed to the adapter. When the active model's quota runs out, it checks `agy usage --json` and fails over to `--fallback-model` (or `N3_AGY_FALLBACK_MODEL`, default `claude-sonnet-5-5-high`, or `none` to disable), replays any interrupted events, and returns to the primary model once its reset time passes. When no bucket has quota left, it posts a snoozed card on the interrupted task, sleeps until the earliest reset time plus `N3_AGY_RESET_BUFFER` seconds (default `30`), and replays the interrupted events.

## Writing a new adapter

An executable in any language works as long as it flushes stdout after each line and terminates its child process on SIGTERM or stdin EOF.

```python
#!/usr/bin/env python3
import json, sys

def emit(obj):
    print(json.dumps(obj), flush=True)

for line in sys.stdin:
    ev = json.loads(line)
    if ev.get("kind") != "event":
        continue
    emit({
        "kind": "taken",
        "frame": ev["frame"],
        "type": ev["type"],
        "id": ev["id"],
        "re": ev["re"],
        "text": ev["text"],
    })
    # Hand ev["prompt"] to your harness, then emit text/tool/compact lines.
    emit({"kind": "text", "text": f"Received #{ev['id']}."})
    emit({"kind": "done", "ok": True, "reason": "success"})
```

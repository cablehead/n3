# A stand-in adapter for the contract: it reads neutral JSON lines of events on
# standard input and writes neutral JSON lines on standard output, as any
# pipeline adapter does (clanker feed | <adapter> | clanker show; n3 #7098).
# For each line it emits taken, replies with each event's id, calls a tool,
# and ends the turn with done, unless N3_FAKE_UNFINISHED is set, when
# it never ends a turn.
import json, os, sys

unfinished = bool(os.environ.get("N3_FAKE_UNFINISHED"))
for line in sys.stdin:
    try: d = json.loads(line)
    except ValueError: continue
    if not isinstance(d, dict) or d.get("kind") != "events": continue
    print(json.dumps({"kind": "taken", "events": d["events"]}), flush=True)
    for e in d["events"]:
        print(json.dumps({"kind": "text", "text": f"Answered #{e['id']}."}), flush=True)
        print(json.dumps({
            "kind": "tool",
            "name": "Bash",
            "detail": f"look at #{e['id']}" + (" with its thread" if "THREAD #" in d["prompt"] else ""),
        }), flush=True)
    if not unfinished:
        print(json.dumps({"kind": "done", "ok": True, "reason": "success"}), flush=True)

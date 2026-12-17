# A stand-in adapter for the contract: it reads neutral event JSON lines on
# standard input and writes neutral JSON lines on standard output, as any
# pipeline adapter does (engine feed | <adapter> | engine show; n3 #7098).
# For each event line it emits taken, replies with the event's id, calls a
# tool, and ends the turn with done, unless N3_FAKE_UNFINISHED is set, when
# it never ends a turn.
import json, os, sys

unfinished = bool(os.environ.get("N3_FAKE_UNFINISHED"))
for line in sys.stdin:
    try: d = json.loads(line)
    except ValueError: continue
    if not isinstance(d, dict) or d.get("kind") != "event": continue
    print(json.dumps({
        "kind": "taken",
        "frame": d.get("frame", ""),
        "type": d.get("type", "request"),
        "id": d.get("id", ""),
        "re": d.get("re", ""),
        "text": d.get("text", ""),
    }), flush=True)
    prompt = d.get("prompt", "")
    print(json.dumps({"kind": "text", "text": f"Answered #{d.get('id')}."}), flush=True)
    print(json.dumps({
        "kind": "tool",
        "name": "Bash",
        "detail": f"look at #{d.get('id')}" + (" with its thread" if "THREAD #" in prompt else ""),
    }), flush=True)
    if not unfinished:
        print(json.dumps({"kind": "done", "ok": True, "reason": "success"}), flush=True)

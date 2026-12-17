# A stand-in for the engine's harness in its headless mode, for the contract:
# it reads JSON lines on standard input and writes JSON lines, as the
# pipeline's harness does (engine feed | harness | engine show; n3 #7098).
# For each user line it echoes the line back as taken in, replies with the
# first line's id, calls a tool, and ends the turn with a result, unless
# N3_FAKE_UNFINISHED is set, when it never ends a turn.
import json, os, sys

unfinished = bool(os.environ.get("N3_FAKE_UNFINISHED"))
for line in sys.stdin:
    try: d = json.loads(line)
    except ValueError: continue
    if d.get("type") != "user": continue
    print(json.dumps({**d, "isReplay": True}), flush=True)
    text = d["message"]["content"]
    first = json.loads(text.splitlines()[0])
    print(json.dumps({"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "text", "text": f"Answered #{first.get('id')}."},
        {"type": "tool_use", "name": "Bash", "input": {"command": "true", "description": f"look at #{first.get('id')}" + (" with its thread" if "THREAD #" in text else "")}}]}}), flush=True)
    if not unfinished:
        print(json.dumps({"type": "result", "subtype": "success", "result": f"Answered #{first.get('id')}."}), flush=True)

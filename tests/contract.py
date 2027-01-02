#!/usr/bin/env python3
"""Check n3's contract (contract.json): each promise, against a throwaway n3 on a
fresh store, and real.store against a copy of the real store. The checks here
open a page, in WebKit; those that don't are in tests/checks.nu. N3_SHARDS
boards (unless set, one for each of the machine's cores, from 4 to 10) run the
checks side by side, each with a fresh store and a browser of its own, taking
the next check from a queue as it finishes the last (n3 #4977). A quarter of
them begin with the checks in Nushell. Each board takes a free port, so two
runs never collide. It starts every server itself and stops them when done.
Never point it at the live board: it sends requests, answers asks and clears
threads.

    python tests/contract.py N3_DIR WORK_DIR

WORK_DIR holds the stores and the servers' logs; its path must stay short,
as an xs store's socket can't be made at a path over about 104 characters
on macOS. The results go to WORK_DIR/results.json, in contract.json's
order, each with the board it ran on, and what each check touched goes to
WORK_DIR/touched.json, which tests/inventory.nu reads.
"""
import base64, collections, concurrent.futures, datetime, glob, json, os, re, shutil, signal, socket, struct, subprocess, sys, threading, time, traceback, urllib.error, urllib.parse, urllib.request, zlib
from html import unescape
from playwright.sync_api import sync_playwright

N3, WORK = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
# the http-nu clanker contract hands it, or the one N3_HTTP_NU names, as
# clanker start reads it, so a run by hand checks the board's own http-nu
HTTP_NU = os.environ.get("HTTP_NU") or os.environ.get("N3_HTTP_NU") or shutil.which("http-nu") or os.path.expanduser("~/bin/http-nu")
SHARDS = int(os.environ.get("N3_SHARDS") or max(4, min(10, os.cpu_count() or 4)))
# the local folder every board the contract starts is told to keep its
# snapshot and client log in, apart from the live board's (n3 #3776)
LOCAL = os.path.join(WORK, "local")
# the live store to copy: this folder's, or N3_REAL_STORE's when the
# contract runs in a worktree, which has none (clanker update)
LIVE = os.environ.get("N3_REAL_STORE") or os.path.join(N3, "store")
# cp that clones a file where it can: -c on a Mac; GNU cp has no -c, and
# refused every copy of the live store with it (n3 #5705)
CLONE = ["cp", "-c"] if sys.platform == "darwin" else ["cp", "--reflink=auto"]
# each board's store, by its port, for the checks that read the store itself
STORES = {}
# what each check touches, for the inventory of the board (n3 #5208): each
# board's log, by its file, with its port and the check that started it, if
# one did; the check running on each thread; when each check ran on each
# board; and what each check's pages and commands did
LOGS, NOW, WINDOWS, TOUCHES, FOLLOWS = {}, threading.local(), [], collections.defaultdict(set), {}


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0)); return s.getsockname()[1]


# A board on a port of its own, free unless given: a board started again
# keeps its port. launch returns at once, so boards start side by side.
def launch(store, log, port=None, env=None, plugin=None):
    port = port or free_port()
    # a copy an earlier run left on the port would answer in this one's place,
    # and every check would fail against its old code (n3 #4074, #4139)
    held = subprocess.run(["lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-t"], capture_output=True, text=True).stdout.split()
    if held: raise RuntimeError(f"port {port} is already held, by pid {', '.join(held)}: a copy an earlier run left?")
    # the drop-down terminal's plugin, where this host has it (clanker.nu's settings)
    plugin = ["--plugin", plugin] if plugin else ["--plugin", os.environ["N3_GHOSTTY"]] if os.environ.get("N3_GHOSTTY") else []
    diffs = (env or {}).get("N3_DIFF", os.environ.get("N3_DIFF"))
    if diffs: plugin = [*plugin, "--plugin", diffs]
    p = subprocess.Popen([HTTP_NU, "--datastar-rocket", "--services", "--log-format", "jsonl", *plugin, "--store", store, f"127.0.0.1:{port}", "serve.nu"],
                         cwd=N3, stdout=open(log, "w"), stderr=subprocess.STDOUT,
                         env={**os.environ, "GH_SAYS": gh_says(port), **(env or {})})
    p.port, p.log, STORES[port] = port, log, store
    LOGS[log] = (port, getattr(NOW, "check", None))
    return p


# The store itself, by its socket: a frame put in it, and those it has
def append(port, topic, meta, body=""):
    subprocess.run(["curl", "-sf", "--unix-socket", os.path.join(STORES[port], "sock"), "-X", "POST", "-H", "xs-meta: " + base64.b64encode(json.dumps(meta).encode()).decode(), "--data-binary", "@-", f"http://l/append/{topic}"], input=body.encode(), capture_output=True, check=True)
def frames(port, topic):
    out = subprocess.run(["curl", "-sf", "--unix-socket", os.path.join(STORES[port], "sock"), f"http://l/?topic={topic}"], capture_output=True, check=True, text=True).stdout
    return [f for f in map(json.loads, out.splitlines()) if f["topic"] == topic]
# a file's two texts, as the pulls service keeps them (pulls.nu)
def sides(port, clip, path, old, new):
    append(port, "n3.sides", {"clip": clip, "hash": json.loads(http(port, f"/clips.json?only={clip}"))[0]["hash"], "path": path}, json.dumps({"path": path, "old": old, "new": new}))


# until it answers with the board drawn, not still reading the store
def ready(p):
    for _ in range(240):
        try:
            if b'id="starting"' not in urllib.request.urlopen(f"http://127.0.0.1:{p.port}/", timeout=30).read(): return p
        except Exception:
            pass
        time.sleep(0.5)
    p.kill(); raise RuntimeError(f"n3 on {p.port} didn't answer; see {p.log}")


def start(store, log, port=None, env=None, plugin=None):
    return ready(launch(store, log, port, env, plugin))


def http(port, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", data=data, method="GET" if body is None else "POST",
                                 headers={"Content-Type": "application/json"} if body is not None else {})
    return urllib.request.urlopen(req, timeout=30).read().decode()


def cards(port):
    return json.loads(http(port, "/cards.json"))


def post_status(port, path, body):
    # a post's status and body, a refusal included
    try:
        return 200, http(port, path, body)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def until(test, what, timeout=8):
    end = time.time() + timeout
    while time.time() < end:
        v = test()
        if v: return v
        time.sleep(0.05)
    raise AssertionError(what() if callable(what) else what)


# a page that navigates: wait for it to load at path, as asking the page
# where it is while it navigates fails
def at(pg, path, what, timeout=8):
    try: pg.wait_for_url(lambda u: urllib.parse.urlparse(u).path == path, timeout=timeout * 1000)
    except Exception: raise AssertionError(what)


def request(port, text, page="", images="", drawn=8):
    http(port, "/request" + (f"?page={urllib.request.quote(page, safe='')}" if page else ""), {"input": text, "input_images": images})
    t = until(lambda: next((str(c["id"]) for c in cards(port) if c["text"] == text and not c.get("re")), None), f"request not stored: {text}")
    # and drawn: /cards.json answers from the fold at once, and the columns
    # actor draws the column a moment later (n3 #2824)
    until(lambda: f'id="nc-{t}"' in http(port, f"/?f={t}"), f"request not drawn: {text}", timeout=drawn)
    return t


def respond(port, task, body):
    return str(json.loads(http(port, f"/respond/{task}", body))["id"])


def on_board(port, col, f=None):
    return f'id="nc-{col}"' in http(port, "/" + (f"?f={f}" if f else ""))


# A page is still once nothing in its columns has changed, moved or
# scrolled for 300 ms, and its fonts are in. One that never is, as a terminal
# writes in it, is taken as it is after 3 s.
STILL = """() => { const box = document.getElementById('niri');
  if (!window.__still) { window.__still = {at: '', since: 0, began: performance.now()}; new MutationObserver(() => { window.__still.since = performance.now(); }).observe(box, {subtree: true, childList: true, attributes: true, characterData: true}); }
  const s = window.__still, at = [...box.querySelectorAll('.niri-col')].map((c) => { const r = c.getBoundingClientRect(), l = c.querySelector(':scope > :is(.stack-clips, .thread-cards)'); return [r.left, r.height, l?.scrollTop, l?.scrollHeight]; }).join();
  if (at !== s.at || document.fonts.status !== 'loaded') { s.at = at; s.since = performance.now(); }
  return performance.now() - s.since > 300 || performance.now() - s.began > 3000; }"""


def page(browser, port, hash=""):
    # a column opens by its address, /N, so the page is drawn around it; an
    # old #col-N link opens around the newest column, the one far away
    m = re.fullmatch(r"(\?[^#]*)?#col-s?(\d+)", hash)
    if m: hash = m.group(2) + (m.group(1) or "")
    pg = browser.new_page(viewport={"width": 1300, "height": 800})
    pg.goto(f"http://127.0.0.1:{port}/{hash}"); pg.wait_for_selector(".niri-col", timeout=15000)
    pg.wait_for_function(STILL, timeout=15000)
    return pg


# the Actions menu is open with the server's rows for what it last posted,
# done sliding
def rows_in(pg):
    pg.wait_for_function("(() => { const m = document.getElementById('niri-menu'); return !m.hidden && m.getAttribute('aria-busy') === 'false' && !m.getAnimations().length; })()", timeout=8000)


def menu_click(pg, starts):
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    ok = pg.evaluate("(s) => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s)); if (r) r.click(); return !!r; }", starts)
    if not ok: raise AssertionError(f"no menu row starting {starts!r}")


# each promise's check, by its id in contract.json; it raises when the promise is broken
def share_target(b, port):
    home = http(port, "/")
    assert '<link rel="manifest" href="/static/manifest.webmanifest">' in home, "the board links no manifest"
    target = json.loads(http(port, "/static/manifest.webmanifest"))["share_target"]
    assert target["method"] == "POST" and target["enctype"] == "multipart/form-data", target
    field = target["params"]["files"][0]["name"]
    # a thread older than the Shared stack, so a column sits to its right
    older = request(port, "a thread older than the Shared stack")
    words = f"shared from the share sheet {time.time()}"
    photo = bytes(range(256)) * 4
    boundary = "n3contract"
    body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"{target['params']['text']}\"\r\n\r\n{words}\r\n"
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"{field}\"; filename=\"IMG_0001.jpeg\"\r\nContent-Type: image/jpeg\r\n\r\n").encode() + photo + f"\r\n--{boundary}--\r\n".encode()
    req = urllib.request.Request(f"http://127.0.0.1:{port}{target['action']}", data=body, method="POST",
                                 headers={"Content-Type": f"multipart/form-data; boundary={boundary}"})
    urllib.request.urlopen(req, timeout=30).read()
    card = until(lambda: next((c for c in cards(port) if c["text"] == words), None), "the share wasn't stored")
    # a share lands in the Shared stack, starting no thread of its own (n3 #3307)
    root = next((c for c in cards(port) if str(c["id"]) == str(card.get("re") or "")), None)
    assert root and root["text"] == "Shared" and root.get("shared"), f"the share isn't a card in the Shared stack: re {card.get('re')!r}"
    images = card.get("images") or []
    assert len(images) == 1 and images[0].endswith("/IMG_0001.jpeg"), images
    assert urllib.request.urlopen(f"http://127.0.0.1:{port}{images[0]}", timeout=30).read() == photo, "the shared file changed on the way"
    # Follow up in the Cmd+U menu, with a share picked, starts a new thread
    # sent from that share, as it does from a stack's document (n3 #7081)
    pg = page(b, port, f"{root['id']}/{card['id']}")
    pg.click(f"#c-{card['id']} .card-head .who"); pg.wait_for_timeout(300)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("heron contract: about this share"); rows_in(pg)
    until(lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.startsWith('Follow up'))"), "the Shared stack's Actions menu offers no Follow up for typed words")
    pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.startsWith('Follow up')).click()")
    a = until(lambda: next((c for c in cards(port) if c["text"] == "heron contract: about this share"), None), "Follow up on a share wasn't stored")
    assert not a.get("re") and a.get("focus") == f"/{root['id']}/{card['id']}", f"Follow up on a share filed re {a.get('re')!r}, focus {a.get('focus')!r}"
    # and the thread starts with that share alone (n3 #9824)
    assert a["clips"] == [card["id"], a["id"]], f"the thread about a share holds {a['clips']}, not the share and the words about it"
    pg.close()
    # on the iPhone, Follow up in a share's own actions does the same, and the
    # thread's Follow up, with no share picked, starts one about none of them
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852}); pg = ctx.new_page()
    pg.goto(f"http://127.0.0.1:{port}/{root['id']}"); pg.wait_for_selector(f"#c-{card['id']}")
    for item, t, want in [(str(card["id"]), "heron contract: from the iPhone", [card["id"]]), ("", "heron contract: about none", [])]:
        pg.evaluate("([t, i]) => { const b = Object.assign(document.createElement('button'), {hidden: true}); b.dataset.acts = t; if (i) b.dataset.item = i; document.querySelector('#thread').append(b); b.click(); b.remove(); }", [str(root["id"]), item])
        until(lambda: pg.evaluate("(() => { const r = [...document.querySelectorAll('.phone-sheet[open] button')].find((e) => e.textContent.trim() === 'Follow up'); r?.click(); return !!r; })()"), f"the iPhone's actions on {item or 'Shared'} hold no Follow up")
        pg.fill(f"#follow-{root['id']} textarea", t); pg.click(f"#follow-{root['id']} button[type=submit]")
        a = until(lambda: next((c for c in cards(port) if c["text"] == t), None), f"{t!r} wasn't stored")
        assert not a.get("re") and a["clips"] == [*want, a["id"]], f"{t!r} filed re {a.get('re')!r}, its thread holding {a['clips']}"
        until(lambda: pg.evaluate(f"!document.querySelector('#follow-{root['id']}').open"), "the box stayed open after it was sent")
    ctx.close()
    # a file whose bytes all read as text, as a shared note's do
    note = f"a note shared as a file {time.time()}\n".encode()
    body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"{field}\"; filename=\"note.txt\"\r\nContent-Type: text/plain\r\n\r\n").encode() + note + f"\r\n--{boundary}--\r\n".encode()
    req = urllib.request.Request(f"http://127.0.0.1:{port}{target['action']}", data=body, method="POST",
                                 headers={"Content-Type": f"multipart/form-data; boundary={boundary}"})
    urllib.request.urlopen(req, timeout=30).read()
    card = until(lambda: next((c for c in cards(port) if c["text"] == "Shared note.txt" and (c.get("images") or [""])[0].endswith("/note.txt")
                               and urllib.request.urlopen(f"http://127.0.0.1:{port}{c['images'][0]}", timeout=30).read() == note), None), "a shared text file wasn't stored")
    assert str(card.get("re")) == str(root["id"]), "a second share started another Shared stack"
    # Move to sends a share on to a thread
    t = request(port, "a thread a share is moved to")
    http(port, f"/cards/{card['id']}", {"to": int(t)})
    until(lambda: next((str(c.get("re")) for c in cards(port) if c["id"] == card["id"]), None) == t, "Move to didn't send the share to the thread")
    # A, to the nearest column that could use you, passes the Shared stack
    # by: it has no finished work for you (n3 #3782)
    done = request(port, "a finished thread beside the Shared stack")
    http(port, f"/respond/{done}", {"text": "Done.", "status": "done"})
    # from the column just right of it, where A looks first
    pg = page(b, port)
    ids = pg.evaluate("[...document.querySelectorAll('.niri-col')].map((c) => c.dataset.thread)")
    pg.close()
    j = ids.index(str(root["id"]))
    assert j + 1 < len(ids), f"no column right of the Shared stack: {ids}"
    start = ids[j + 1]
    pg = page(b, port, start)
    pg.keyboard.press("a"); pg.wait_for_timeout(500)
    went = pg.evaluate("location.pathname"); pg.close()
    assert went.split("/")[1] != str(root["id"]), f"A went from #{start} to the Shared stack ({went})"


PENSTAR_UA = "Mozilla/5.0 (Linux; Android 14; N10Pro Build/UQ1A.240205.004.B1; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/116.0.0.0 Safari/537.36"
SUPERNOTE_UA = "Mozilla/5.0 (Linux; Android 11; Supernote Nomad Build/RQ2A.210505.003; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/109.0.5414.117 Safari/537.36"


# Pai Sho puts window.paisho in the page before its scripts run; a stand-in,
# with Fast ink off, that keeps one stroke while it's on (n3 #2949, #3843)
PAISHO = """window.paisho = {calls: [], on: false, except: null, lines: [[100, 400, 250, 430, 400, 460]],
  ink(on, except) { this.calls.push(on); if (on !== undefined) { this.on = on; if (on) this.except = except; } return Promise.resolve(this.on); },
  strokes() { return Promise.resolve(this.on ? this.lines : []); }};"""


def ink(pg, redraws=False):
    # Fast ink on, then Send; a follow-up is a new card on the thread, which
    # draws itself again with it (n3 #3345)
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    if redraws:
        with pg.expect_navigation(timeout=20000): pg.click("#send")
    else:
        pg.click("#send"); pg.wait_for_function("document.getElementById('at').textContent.startsWith('sent')", timeout=20000)


def penstar_fastink(b, port):
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/new"); pg.wait_for_selector("#doc")
    assert not pg.is_visible("#fastink") and not pg.is_visible("#send"), "Fast ink or Send shows where Pai Sho offers no paisho.ink"
    assert pg.query_selector("canvas") is None and pg.query_selector("#undo") is None, "the page still draws ink of its own"
    ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/new"); pg.wait_for_selector("#fastink", state="visible", timeout=5000)
    assert not pg.is_visible("#send") and not pg.is_visible("#cancel"), "Send or Cancel shows while Fast ink is off"
    pg.click("#fastink")
    until(lambda: pg.is_visible("#send") and pg.is_visible("#cancel") and not pg.is_visible("#fastink"), "a press didn't turn Fast ink on, with Send and Cancel in its place", timeout=4)
    head = pg.evaluate("(() => { const r = document.querySelector('header').getBoundingClientRect(); return {x: r.left, y: r.top, width: r.width, height: r.height}; })()")
    assert pg.evaluate("window.paisho.except") == head, f"Fast ink inks the header: {pg.evaluate('window.paisho.except')} for {head}"
    # Cancel turns it off and sends nothing
    before = len(cards(port))
    pg.click("#cancel")
    until(lambda: pg.evaluate("window.paisho.on") is False and pg.is_visible("#fastink") and not pg.is_visible("#send"), "Cancel didn't turn Fast ink off", timeout=4)
    time.sleep(1); assert len(cards(port)) == before, "Cancel sent the ink"
    # turned off elsewhere (the notification's Turn off): the page shows it when it shows again
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    pg.evaluate("window.paisho.on = false; document.dispatchEvent(new Event('visibilitychange')); null")
    until(lambda: pg.is_visible("#fastink") and not pg.is_visible("#send"), "Fast ink turned off elsewhere still shows Send", timeout=4)
    # a press Pai Sho refuses says why in the header
    pg.evaluate("const ok = window.paisho.ink; window.paisho.ink = function (on, x) { return on ? Promise.reject(new Error('This device has no pen service')) : ok.call(this, on, x); }; null")
    pg.click("#fastink")
    until(lambda: "no pen service" in pg.inner_text("#fastink-why") and pg.is_visible("#fastink"), "a refused press didn't say why", timeout=4)
    ctx.close()


def penstar_page(b, port):
    assert "niri-col" in http(port, "/"), "the board isn't drawn for other browsers"
    for ua in (PENSTAR_UA, SUPERNOTE_UA):
        ctx = b.new_context(user_agent=ua, viewport={"width": 930, "height": 1240})
        pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/")
        assert pg.query_selector(".niri-col") is None and pg.query_selector("ul.covers") is not None, f"the board went to {ua}"
        pg.wait_for_function("document.getElementById('conn').dataset.state === 'live'", timeout=8000)
        ctx.close()


def penstar_count(b, port):
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/count")
    pg.wait_for_function("document.getElementById('n').textContent === '03'", timeout=8000)
    assert pg.evaluate("document.getElementById('n').getBoundingClientRect().height") > 400, "the number doesn't fill the page"
    ctx.close()


def black_png(w, h):
    # a black PNG, w by h, made with the standard library
    chunk = lambda kind, data: len(data).to_bytes(4, "big") + kind + data + zlib.crc32(kind + data).to_bytes(4, "big")
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", w.to_bytes(4, "big") + h.to_bytes(4, "big") + bytes([8, 0, 0, 0, 0]))
            + chunk(b"IDAT", zlib.compress(b"\0" * (w + 1) * h)) + chunk(b"IEND", b""))


def penstar_tables(b, port):
    # a table on the Penstar has no lines and a stripe on every other row (n3 #3080)
    rows = "".join(f"| row {i} | a cell | another cell |\n" for i in range(4))
    c = json.loads(http(port, "/clips", {"text": "## A table\n\n| Name | One | Two |\n|---|---|---|\n" + rows}))["id"]
    s = json.loads(http(port, "/stacks", {"name": "Penstar tables", "clips": [int(c)]}))["id"]
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{s}"); pg.wait_for_selector("#doc table")
    look = pg.evaluate("""(() => { const cs = (e) => getComputedStyle(e); const rs = [...document.querySelectorAll('#doc tbody tr')];
      return {border: cs(document.querySelector('#doc td')).borderTopStyle, a: cs(rs[0]).backgroundColor, b: cs(rs[1]).backgroundColor, c: cs(rs[2]).backgroundColor}; })()""")
    assert look["border"] == "none", f"a table's cells have lines: {look}"
    assert look["a"] != look["b"] and look["a"] == look["c"], f"the rows aren't striped: {look}"
    ctx.close()


def penstar_headings(b, port):
    # In a stack on the Penstar, each document after the first that opens
    # with a heading starts a new page, with no rule above it; a document that
    # opens without one runs on under the document before; a thread's cards run
    # on as before (n3 #6280).
    texts = ["## Saturday morning\n\n- swim bag\n- towel", "Pack a snack for after the pool.",
             "## Saturday afternoon\n\n- lunch\n- the park", "## Sunday\n\n- pancakes"]
    ids = [int(json.loads(http(port, "/clips", {"text": t}))["id"]) for t in texts]
    s = json.loads(http(port, "/stacks", {"name": "Penstar headings", "clips": ids}))["id"]
    t = request(port, "Penstar thread with headings")
    respond(port, t, {"text": "## One\n\nA short card.", "status": "done"})
    respond(port, t, {"text": "## Two\n\nAnother short card.", "status": "done"})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858})
    where = """() => { const P = document.getElementById('pages').getBoundingClientRect();
      return [...document.querySelectorAll('#doc > .clip')].map(c => { const r = c.getClientRects()[0];
        return {page: Math.floor((r.left - P.left + 1) / P.width), rule: getComputedStyle(c).borderTopStyle}; }); }"""
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{s}?p=1"); pg.wait_for_selector("#doc .clip")
    pg.wait_for_function("document.getElementById('at').textContent.startsWith('page ')", timeout=5000)
    seen = pg.evaluate(where)
    # page 0 is the stack's overview (n3 #6080), so its documents start on page 1
    assert [c["page"] for c in seen] == [1, 1, 2, 3], f"a heading doesn't start a page, or a document without one doesn't run on: {seen}"
    assert seen[1]["rule"] == "solid" and seen[2]["rule"] == "none" and seen[3]["rule"] == "none", f"the rules between documents are wrong: {seen}"
    assert pg.inner_text("#at").endswith("of 4"), f"the page bar doesn't count the new pages: {pg.inner_text('#at')}"
    pg.goto(f"http://127.0.0.1:{port}/{t}?p=1"); pg.wait_for_selector("#doc .clip")
    seen = pg.evaluate(where)
    assert all(c["page"] == 0 for c in seen), f"a thread's card with a heading starts a new page: {seen}"
    ctx.close()

def penstar_end(b, port):
    # a JSON block early in a thread: its highlighter marks each closing
    # quote with the class "end", which the pager took for the thread's
    # end, stopping its count at that page (n3 #3975)
    t = request(port, "Penstar thread with code")
    respond(port, t, {"text": "The request reaches me as:\n\n```json\n{\"type\": \"request\", \"id\": \"1\"}\n```", "status": "done"})
    long = " ".join(["Each word of this answer fills the thread past a page."] * 60)
    for i in range(3): respond(port, t, {"text": f"Answer {i}. {long}", "status": "done"})
    last = respond(port, t, {"text": "The last card of the thread.", "status": "done"})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}?p=Infinity"); pg.wait_for_selector("#doc .clip")
    pg.wait_for_function("document.getElementById('at').textContent.startsWith('page ')", timeout=5000)
    at = pg.inner_text("#at"); n = at.split()
    seen = pg.evaluate("""() => { const p = document.getElementById('pages').getBoundingClientRect(), r = [...document.querySelectorAll('#doc .clip')].at(-1).getBoundingClientRect();
      return {x: r.left - p.left, W: p.width, text: [...document.querySelectorAll('#doc .clip')].at(-1).innerText}; }""")
    assert n[1] == n[3] and int(n[3]) >= 3, f"the thread isn't counted to its end: {at}"
    assert 0 <= seen["x"] < seen["W"] and "The last card of the thread." in seen["text"], f"the last page doesn't show the last card: {at} {seen}"
    ctx.close()


def penstar_actions(b, port):
    # A thread or a stack open on the Penstar has Actions in its top bar,
    # opening a page of the server's rows for it (acts.same), then the rows
    # of the card or document at the top of the page shown (n3 #4662, #5757):
    # Rename takes a name in a box; Sleep… lists times, and one puts the
    # thread to sleep and goes back to the list, and Wake brings it back;
    # Fork opens the new thread; Clear and Stash put it away and go back to
    # the list, which leaves it out; Bookmark takes the document at the top of
    # the page shown and goes back to that page.
    t = request(port, "Penstar thread to clear")
    respond(port, t, {"text": "An answer to clear.", "status": "done"})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); home = f"http://127.0.0.1:{port}/"
    rows = lambda: pg.eval_on_selector_all("#flow li > :is(a, button) > span", "els => els.map((e) => e.textContent)")
    tap = lambda label: pg.click(f"#flow li > :is(a, button) > span:text-is('{label}')")
    listed = lambda n: pg.query_selector(f'a[href="/{n}?p=Infinity"]') is not None
    acts = lambda: (pg.click("#actions"), at(pg, f"/{t}/actions", "Actions didn't open the thread's Actions page"))
    pg.goto(f"{home}{t}?p=Infinity"); pg.wait_for_selector("#doc")
    assert pg.is_visible("#actions"), "a thread on the Penstar has no Actions in its top bar"
    acts()
    q = urllib.parse.parse_qs(urllib.parse.urlparse(pg.url).query)
    assert q.get("c") == [t] and q.get("p") == ["1"], f"Actions didn't carry the page shown and the card at its top ({t}): {pg.url}"
    want = [a["label"] for a in acts_of(port, t) if a["of"] == "stack" and a["pick"] != "box"] + [a["label"] for a in acts_of(port, t, t) if a["of"] == "item" and a["pick"] != "own"]
    assert rows() == want and "Clear thread" in want and "Fork" in want, f"the thread's actions: {rows()} {want}"
    # each group is a column of its own, so they fit on one page (n3 #889)
    lefts = pg.eval_on_selector_all("#flow > h2", "els => els.map((e) => Math.round(e.getBoundingClientRect().left))")
    assert len(lefts) == 2 and 0 < lefts[1] - lefts[0] < 930, f"the Actions page's two groups aren't side by side: {lefts}"
    assert pg.inner_text("#at") == "page 1 of 1", f"the Actions page isn't one page: {pg.inner_text('#at')}"
    pg.click("#back"); at(pg, f"/{t}", "Back didn't go back to the thread")
    # Rename's box holds the name, and Save goes back with the new one
    acts(); tap("Rename…")
    until(lambda: pg.input_value("#flow form.words input") != "", "Rename on the Penstar has no box holding the name")
    pg.fill("#flow form.words input", "A thread renamed on the Penstar"); pg.click("#flow form.words button")
    at(pg, f"/{t}", "Save didn't go back to the thread")
    until(lambda: "A thread renamed on the Penstar" in pg.inner_text("header .name"), "Rename on the Penstar didn't rename the thread")
    # Sleep… lists the times; one puts the thread to sleep, off the list
    acts(); tap("Sleep…")
    until(lambda: "Sleep for 2 hours" in rows(), f"Sleep… on the Penstar lists no times: {rows()}")
    tap("Sleep for 2 hours"); at(pg, "/", "Sleep didn't go back to the list")
    until(lambda: not on_board(port, t) and on_board(port, t, "stashed"), "Sleep for 2 hours on the Penstar didn't put the thread to sleep")
    pg.goto(f"{home}{t}/actions?p=1"); tap("Wake"); at(pg, f"/{t}", "Wake didn't go back to the thread")
    until(lambda: on_board(port, t), "Wake on the Penstar didn't bring the thread back")
    # Fork on the card at the top of the page opens the new thread
    acts(); tap("Fork")
    try: pg.wait_for_url(lambda u: re.fullmatch(r"/\d+", urllib.parse.urlparse(u).path) is not None and urllib.parse.urlparse(u).path != f"/{t}", timeout=8000)
    except Exception: raise AssertionError("Fork didn't open the new thread")
    f = urllib.parse.urlparse(pg.url).path[1:]
    assert next(c for c in cards(port) if str(c["id"]) == f).get("from") in (int(t), t), f"the new thread #{f} wasn't forked from #{t}"
    pg.goto(f"{home}{t}?p=Infinity"); pg.wait_for_selector("#doc")
    acts(); tap("Clear thread"); at(pg, "/", "Clear didn't go back to the list")
    until(lambda: next((c for c in cards(port) if str(c["id"]) == t and c.get("cleared")), None), "Clear on the Penstar didn't clear the thread")
    until(lambda: not (pg.reload(), listed(t))[1], "the list still shows the cleared thread")
    # the list redraws itself 300 ms after a change, such as the stack
    # made next, and that reload cancelled the goto when it came late (n3
    # #5705), so the page leaves the list first
    pg.goto("about:blank")
    s = stack(port, "Penstar actions", clips=6)
    pg.goto(f"{home}{s}"); pg.wait_for_selector("#doc")
    pg.keyboard.press("ArrowRight")
    top = pg.evaluate("""() => { const box = document.getElementById('pages').getBoundingClientRect();
      return [...document.querySelectorAll('#doc > .clip')].find((c) => [...c.getClientRects()].some((r) => r.left >= box.left - 1 && r.left < box.right - 1)).id.slice(2); }""")
    pg.click("#actions"); at(pg, f"/{s}/actions", "Actions didn't open the stack's Actions page")
    q = urllib.parse.parse_qs(urllib.parse.urlparse(pg.url).query)
    assert q.get("c") == [top] and q.get("p") == ["2"], f"Actions didn't carry the page shown and the document at its top ({top}): {pg.url}"
    assert "Stash stack" in rows() and rows()[-1] == "Drop document", f"the stack's actions: {rows()}"
    tap("Bookmark"); at(pg, f"/{s}", "Bookmark didn't go back to the stack")
    assert pg.url.endswith("?p=2"), f"Bookmark didn't go back to the page it came from: {pg.url}"
    until(lambda: next((x for x in json.loads(http(port, "/stacks.json")) if x["name"] == "Bookmarks" and str(x["clips"][0]) == top), None), "Bookmark didn't put the document at the top of Bookmarks")
    pg.click("#actions"); at(pg, f"/{s}/actions", "Actions didn't open the stack's Actions page again")
    tap("Stash stack"); at(pg, "/", "Stash didn't go back to the list")
    until(lambda: not (pg.reload(), listed(s))[1], "the list still shows the stashed stack")
    ctx.close()


def penstar_read(b, port):
    for i in range(16): stack(port, f"Penstar list {i}")
    s = stack(port, "Penstar read", clips=6)
    # the thread's request comes with a picture, as tall as a phone's screenshot
    up = urllib.request.Request(f"http://127.0.0.1:{port}/upload?name=sent.png", data=black_png(1200, 1600), headers={"Content-Type": "image/png"})
    t = request(port, "Penstar thread to read", images=json.loads(urllib.request.urlopen(up, timeout=30).read())["url"])
    respond(port, t, {"text": "An answer the Penstar shows.", "status": "done"})
    # an ask you answered reads with your pick (n3 #3064: it broke the thread)
    a = respond(port, t, {"text": "An ask the Penstar shows.", "choices": ["This", "That"]})
    http(port, f"/answer/{a}?c=0", {})
    until(lambda: next((c for c in cards(port) if str(c["id"]) == str(a) and c.get("answer") == "This"), None), "the ask wasn't answered")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); home = f"http://127.0.0.1:{port}/"; pg.goto(home)
    assert pg.query_selector(f'a[href="/{t}?p=Infinity"]') is not None, "the thread isn't listed"
    at = lambda: pg.inner_text("#at")
    def swipe(sel, x0, x1):
        pg.evaluate("""([sel, x0, x1]) => { const el = document.querySelector(sel);
          const ev = (type, x) => el.dispatchEvent(new PointerEvent(type, {pointerType: 'touch', pointerId: 7, isPrimary: true, clientX: x, clientY: 600, bubbles: true}));
          ev('pointerdown', x0); ev('pointermove', (x0 + x1) / 2); ev('pointerup', x1); }""", [sel, x0, x1])
    # the list is in pages: a swipe turns it, even one that starts on a link, which it doesn't open
    assert at().startswith("page 1 of ") and not at().endswith(" 1"), f"the list isn't in pages: {at()}"
    swipe("#pages a", 700, 300); pg.evaluate("document.querySelector('#pages a').click()"); pg.wait_for_timeout(300)
    assert at().startswith("page 2 of ") and pg.url.split("?")[0] == home, f"the swipe didn't turn the list, or opened a link: {at()} {pg.url}"
    assert pg.evaluate("scrollY") == 0, "the list scrolled"
    # the address keeps the page, so a reload opens on it again (n3 #3105)
    pg.reload(); pg.wait_for_function("document.getElementById('at').textContent.startsWith('page 2 of ')", timeout=5000)
    pg.keyboard.press("ArrowLeft"); assert at().startswith("page 1 of "), f"the page key didn't turn the list back: {at()}"
    for _ in range(10):
        if 0 <= pg.evaluate(f"document.querySelector('a[href=\"/{s}?p=Infinity\"]').getBoundingClientRect().left") < 930: break
        pg.keyboard.press("ArrowRight")
    pg.click(f'a[href="/{s}?p=Infinity"]'); pg.wait_for_selector("#doc")
    # a stack opens on its last page, where its newest document is (n3 #4488)
    pg.wait_for_function("() => { const m = document.getElementById('at').textContent.match(/^page (\\d+) of (\\d+)$/); return m && m[1] === m[2] && +m[2] > 1; }", timeout=5000)
    pg.goto(f"http://127.0.0.1:{port}/{s}"); pg.wait_for_selector("#doc")
    assert at().startswith("page 1 of ") and not at().endswith(" 1"), f"the stack isn't in pages: {at()}"
    left = lambda: pg.evaluate("document.querySelector('.clip').getBoundingClientRect().left")
    first = left()
    # a finger's swipe to the left turns to the next page; the page keys turn it too
    swipe("#pages", 700, 300)
    assert at().startswith("page 2 of ") and left() < first, f"the swipe didn't turn the page: {at()}"
    assert pg.evaluate("scrollY") == 0, "the page scrolled"
    pg.keyboard.press("ArrowLeft"); assert at().startswith("page 1 of "), f"the page key didn't turn back: {at()}"
    pg.keyboard.press("ArrowRight"); assert at().startswith("page 2 of "), f"the page key didn't turn the page: {at()}"
    assert pg.url.endswith(f"/{s}?p=2"), f"the address doesn't keep the page: {pg.url}"
    pg.reload(); pg.wait_for_selector("#doc")
    pg.wait_for_function("document.getElementById('at').textContent.startsWith('page 2 of ')", timeout=5000)
    assert not pg.is_visible("#send"), "Send shows with Fast ink off"
    ink(pg)
    c = until(lambda: next((c for c in cards(port) if c["text"] == 'Marked up page 2 of "Penstar read" on the Penstar.'), None), "the marked page wasn't filed")
    assert c.get("page") == f"/stacks/{s}/" and len(c.get("images") or []) == 1, c
    png = urllib.request.urlopen(f"http://127.0.0.1:{port}{c['images'][0]}", timeout=10).read()
    assert png[:8] == b"\x89PNG\r\n\x1a\n" and len(png) > 20000, f"the page's picture is {len(png)} bytes"
    # the columns actor draws the stack a moment after the fold has the card
    until(lambda: f'id="nc-{c["id"]}"' in http(port, f"/?f=s{s}"), "the filed thread didn't join the stack", timeout=15)
    # a thread reads with its answers, and marks on it are a follow-up
    pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc")
    assert "An answer the Penstar shows." in pg.inner_text("#doc"), "the thread's answer isn't shown"
    assert pg.evaluate("[...document.querySelectorAll('#doc ol.choices.closed li.chosen')].map(l => l.textContent.trim())") == ["\u2611 This"], "the thread's answered ask isn't shown with its pick"
    # the picture sent with the request stays on page 1, with its card and the answer (n3 #3325)
    pg.wait_for_function("document.querySelector('#doc img.sent').complete")
    pic = pg.evaluate("""() => { const p = document.getElementById('pages').getBoundingClientRect(), r = document.querySelector('#doc img.sent').getBoundingClientRect();
      return {x: r.left - p.left, y: r.top - p.top, w: r.width, h: r.height, W: p.width, answer: [...document.querySelectorAll('#doc .clip')].at(-1).getBoundingClientRect().left - p.left}; }""")
    assert 0 <= pic["x"] < pic["W"] and 0 <= pic["answer"] < pic["W"] and pic["h"] > 100, f"the picture or the answer isn't on page 1: {pic}"
    ink(pg, redraws=True)
    f = until(lambda: next((c for c in cards(port) if c.get("re") == t and c["text"] == "Marked up page 1 of this thread on the Penstar."), None), "the marked thread wasn't followed up")
    assert len(f.get("images") or []) == 1, f
    # the marked page has the sent picture drawn on it where it sat, not left
    # out; read on a page of its own, as the thread draws itself again with
    # the follow-up (n3 #3345)
    p2 = ctx.new_page(); p2.goto(f"http://127.0.0.1:{port}/new")
    dark = p2.evaluate("""async ([u, x, y, w, h, W]) => { const im = new Image(); im.src = u; await im.decode();
      const s = im.naturalWidth / W, c = document.createElement('canvas');
      c.width = im.naturalWidth; c.height = im.naturalHeight; const g = c.getContext('2d'); g.drawImage(im, 0, 0);
      const d = g.getImageData((x + 8) * s, (y + 8) * s, (w - 16) * s, (h - 16) * s).data;
      let sum = 0; for (let i = 0; i < d.length; i += 4) sum += d[i]; return sum / (d.length / 4); }""", [f["images"][0], pic["x"], pic["y"], pic["w"], pic["h"], pic["W"]])
    assert dark < 40, f"the marked page leaves the sent picture out: its place averages {dark:.0f} of 255"
    ctx.close()


def penstar_new(b, port):
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/")
    pg.click("header a.button:text('New')"); pg.wait_for_selector("#doc")
    assert pg.url == f"http://127.0.0.1:{port}/new" and not pg.is_visible("#send"), f"New didn't open a blank page: {pg.url}"
    ink(pg)
    ctx.close()
    c = until(lambda: next((c for c in cards(port) if c["text"] == "Wrote a new request on the Penstar."), None), "the written page wasn't filed")
    assert c.get("re") in (None, "", 0) and c.get("page") in (None, "") and len(c.get("images") or []) == 1, c
    png = urllib.request.urlopen(f"http://127.0.0.1:{port}{c['images'][0]}", timeout=10).read()
    assert png[:8] == b"\x89PNG\r\n\x1a\n" and c["images"][0].endswith("/new-page-1.png"), c["images"][0]


def penstar_listink(b, port):
    # the list takes Fast ink too, beside New (n3 #5849)
    for i in range(3): request(port, f"Penstar list ink {i}")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector("ul.covers")
    pg.wait_for_selector("#fastink", state="visible", timeout=5000)
    assert pg.is_visible("#new") and not pg.is_visible("#send"), "the list hasn't New with Fast ink beside it"
    pg.click("#fastink")
    until(lambda: pg.is_visible("#send") and pg.is_visible("#cancel") and not pg.is_visible("#new"), "Fast ink on the list didn't put Send and Cancel in place of New", timeout=4)
    pg.click("#send"); pg.wait_for_function("document.getElementById('at').textContent.startsWith('sent')", timeout=20000)
    assert pg.is_visible("#new") and pg.is_visible("#fastink"), "New didn't come back once the ink was sent"
    ctx.close()
    c = until(lambda: next((c for c in cards(port) if c["text"] == "Marked up the main page on the Penstar."), None), "the marked list wasn't filed")
    assert c.get("re") in (None, "", 0) and c.get("page") in (None, "") and len(c.get("images") or []) == 1, c
    png = urllib.request.urlopen(f"http://127.0.0.1:{port}{c['images'][0]}", timeout=10).read()
    # the list's rows are drawn, not only the ink
    assert png[:8] == b"\x89PNG\r\n\x1a\n" and c["images"][0].endswith("/list-page-1.png") and len(png) > 20000, f"{c['images'][0]}: {len(png)} bytes"


def mark_png(w, h, box):
    # a white PNG, w by h, black in box (x0, y0, x1, y1), made with the standard library
    chunk = lambda kind, data: len(data).to_bytes(4, "big") + kind + data + zlib.crc32(kind + data).to_bytes(4, "big")
    x0, y0, x1, y1 = box
    rows = b"".join(b"\0" + (bytes([255] * x0 + [0] * (x1 - x0) + [255] * (w - x1)) if y0 <= y < y1 else b"\xff" * w) for y in range(h))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", w.to_bytes(4, "big") + h.to_bytes(4, "big") + bytes([8, 0, 0, 0, 0]))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def penstar_covers(b, port):
    # the list shows each thread as a cover, nine a page (n3 #5824). Send on
    # New files the page cropped to its ink as the request's cover.
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858}, device_scale_factor=2.75); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/new"); pg.wait_for_selector("#doc")
    seen = max((c["id"] for c in cards(port)), default=0)
    ink(pg)
    inked = until(lambda: next((c for c in cards(port) if c["id"] > seen and c["text"] == "Wrote a new request on the Penstar." and (c.get("cover") or "").endswith("/new-page-1-cover.png")), None), "Send on New filed no cover with its request")
    png = urllib.request.urlopen(f"http://127.0.0.1:{port}{inked['cover']}", timeout=10).read()
    w, h = int.from_bytes(png[16:20], "big"), int.from_bytes(png[20:24], "big")
    # the stroke spans 300 by 60 of the page, so its cover is wide, and at most 560 a side
    assert max(w, h) <= 560 and w > 2 * h, f"the cover is {w} by {h}, not the ink's box"
    # a blank page sent before Send filed covers is cropped as the list draws
    up = urllib.request.Request(f"http://127.0.0.1:{port}/upload?name=new-page-1.png", data=mark_png(1000, 1200, (200, 700, 800, 760)), headers={"content-type": "image/png"})
    old = json.loads(urllib.request.urlopen(up, timeout=10).read())["url"]
    scanned = request(port, f"An old page from the Penstar {time.time()}", images=old)
    typed = [request(port, f"Penstar typed thread {i} {time.time()}") for i in range(9)]
    pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector("ul.covers")
    # nine on the first page, each whole on it
    W, H = pg.evaluate("[document.getElementById('pages').clientWidth, document.getElementById('pages').clientHeight]")
    boxes = pg.evaluate("[...document.querySelectorAll('.covers li')].map((li) => { const r = li.getBoundingClientRect(), p = document.getElementById('pages').getBoundingClientRect(); return [r.left - p.left, r.right - p.left, r.bottom - p.top]; })")
    first = [x for x in boxes if x[1] <= W + 1]
    assert len(first) == 9 and all(x[2] <= H + 1 for x in first), f"the first page of {W} by {H} holds {len(first)} covers: {boxes}"
    # a typed thread's cover is its name, as named under it (the contract's
    # namer may have named it since); its link opens it on its last page
    t = f'.covers a[href="/{typed[-1]}?p=Infinity"]'
    name = pg.inner_text(f"{t} .cap b")
    assert name and pg.inner_text(f"{t} .title") == name, f"a typed thread's cover isn't its name, {name!r}"
    # the cover Send filed, as it is; the old page, cropped to its mark
    assert pg.get_attribute(f'.covers a[href="/{inked["id"]}?p=Infinity"] .face img', "src") == inked["cover"], "the list doesn't show the cover Send filed"
    im = f'.covers a[href="/{scanned}?p=Infinity"] .face img'
    until(lambda: pg.evaluate(f"(() => {{ const i = document.querySelector('{im}'); return i && !i.hasAttribute('data-scan') && i.src.startsWith('blob:') && i.naturalWidth > 0; }})()"), "the old page wasn't cropped as the list drew")
    nw, nh = pg.evaluate(f"[document.querySelector('{im}').naturalWidth, document.querySelector('{im}').naturalHeight]")
    assert max(nw, nh) <= 560 and nw > 2 * nh, f"the old page's cover is {nw} by {nh}, not its mark"


def penstar_zoom(b, port):
    # a tap on a diagram on the Penstar shows it alone over the page, as large
    # as the page holds it, and a second tap puts it back; a swipe still turns
    # the page; with Fast ink on, a tap is ink (n3 #5845)
    if mermaid_drawer() is None: return  # diagrams are drawn only where n3-mermaid is built
    t = request(port, "Penstar diagram to tap")
    long = " ".join(["Each word of this answer fills the thread past a page."] * 60)
    # a tall diagram, drawn bigger upright, short enough for the first page;
    # a wide one turns (penstar.turn)
    flow = "```mermaid\nflowchart TD\n  A[\"Packed\"] --> B{\"Home?\"}\n  B -- yes --> C[\"Delivered\"]\n  B -- no --> D[\"Depot\"]\n```"
    respond(port, t, {"text": f"The flow:\n\n{flow}\n\n{long}", "status": "done"})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc figure.diagram svg")
    pg.wait_for_function("document.getElementById('at').textContent.startsWith('page 1 of ')", timeout=5000)
    # the scale a diagram is drawn at, and the page it sits on
    look = lambda sel: pg.evaluate("""(sel) => { const s = document.querySelector(sel); if (!s) return null;
      const r = s.getBoundingClientRect(), vb = s.viewBox.baseVal, p = document.getElementById('pages').getBoundingClientRect();
      return {scale: Math.min(r.width / vb.width, r.height / vb.height), w: vb.width, h: vb.height, box: [r.left - p.left, r.top - p.top, r.width, r.height], page: [p.width, p.height]}; }""", sel)
    zoomed = lambda: pg.query_selector("#pages > .zoomed") is not None
    before = look("#doc figure.diagram > svg")
    assert before["box"][0] >= 0 and before["box"][0] + before["box"][2] <= before["page"][0], f"the diagram isn't on the first page: {before}"
    pg.click("#doc figure.diagram")
    until(zoomed, "a tap on the diagram opened nothing", timeout=4)
    z = look("#pages > .zoomed > svg")
    assert not pg.query_selector("#pages > .zoomed.turned"), f"a tall diagram tapped open turned: {before} then {z}"
    assert z["box"] == [0, 0, *z["page"]], f"the diagram tapped open doesn't cover the page: {z}"
    assert z["scale"] > before["scale"] * 1.05, f"the diagram tapped open isn't bigger: {before['scale']:.3f} then {z['scale']:.3f}"
    fits = min(z["page"][0] / z["w"], z["page"][1] / z["h"])
    assert abs(z["scale"] - fits) < 0.01, f"the diagram isn't as large as the page holds it: {z['scale']:.3f}, not {fits:.3f}"
    pg.click("#pages > .zoomed")
    until(lambda: not zoomed(), "a second tap didn't put the diagram back", timeout=4)
    # a swipe that starts on the diagram turns the page and opens nothing
    swipe = lambda x, y: (pg.mouse.move(x, y), pg.mouse.down(), pg.mouse.move(x - 250, y, steps=5), pg.mouse.up())
    d = pg.query_selector("#doc figure.diagram").bounding_box()
    swipe(d["x"] + d["width"] / 2, d["y"] + d["height"] / 2)
    until(lambda: pg.inner_text("#at").startswith("page 2 of "), f"a swipe from the diagram didn't turn the page: {pg.inner_text('#at')}", timeout=4)
    assert not zoomed(), "a swipe from the diagram opened it"
    pg.keyboard.press("ArrowLeft"); until(lambda: pg.inner_text("#at").startswith("page 1 of "), "the page didn't turn back", timeout=4)
    # a swipe on the diagram tapped open turns the page and closes it
    pg.click("#doc figure.diagram"); until(zoomed, "a tap on the diagram opened nothing", timeout=4)
    swipe(400, 400)
    until(lambda: pg.inner_text("#at").startswith("page 2 of ") and not zoomed(), f"a swipe on the open diagram didn't turn the page and close it: {pg.inner_text('#at')}", timeout=4)
    pg.keyboard.press("ArrowLeft"); until(lambda: pg.inner_text("#at").startswith("page 1 of "), "the page didn't turn back", timeout=4)
    # with Fast ink on, a tap is ink
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    pg.click("#doc figure.diagram"); pg.wait_for_timeout(300)
    assert not zoomed(), "a tap with Fast ink on opened the diagram"
    pg.click("#cancel")
    ctx.close()


def penstar_turn(b, port):
    # on the Penstar, a wide diagram tapped open turns a quarter turn
    # clockwise over the whole screen, as large as the screen holds it; a
    # second tap puts it back; when the screen turns on its side, it stands
    # upright (n3 #5845)
    if mermaid_drawer() is None: return  # diagrams are drawn only where n3-mermaid is built
    t = request(port, "Penstar wide diagram to tap")
    flow = "```mermaid\nflowchart LR\n  A[\"Placed\"] --> B[\"Packed\"] --> C[\"Out\"] --> D{\"Home?\"}\n  D -- yes --> E[\"Delivered\"]\n  D -- no --> F[\"Depot\"]\n```"
    respond(port, t, {"text": f"The flow:\n\n{flow}", "status": "done"})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc figure.diagram svg")
    # the diagram open: whether it turned, the turn, the box it fills on the
    # screen, and the scale it is drawn at, upright and turned as it could be
    look = lambda: pg.evaluate("""() => { const z = document.querySelector('#pages > .zoomed'); if (!z) return null;
      const s = z.querySelector(':scope > svg'), r = s.getBoundingClientRect(), vb = s.viewBox.baseVal, p = document.getElementById('pages').getBoundingClientRect(), m = new DOMMatrix(getComputedStyle(s).transform);
      const turned = z.classList.contains('turned');
      return {turned, turn: [m.a, m.b, m.c, m.d].map(Math.round), box: [r.left, r.top, r.width, r.height].map(Math.round), screen: [innerWidth, innerHeight], page: [p.left, p.top, p.width, p.height].map(Math.round),
        scale: turned ? Math.min(r.width / vb.height, r.height / vb.width) : Math.min(r.width / vb.width, r.height / vb.height),
        upright: Math.min(p.width / vb.width, p.height / vb.height), sideways: Math.min(innerHeight / vb.width, innerWidth / vb.height)}; }""")
    pg.click("#doc figure.diagram")
    z = until(look, "a tap on the wide diagram opened nothing", timeout=4)
    assert z["sideways"] >= 1.2 * z["upright"], f"the test's diagram isn't wide enough to turn: {z}"
    assert z["turned"], f"the wide diagram tapped open didn't turn: {z}"
    # clockwise: the diagram's left to right runs down the screen
    assert z["turn"] == [0, 1, -1, 0], f"the wide diagram isn't turned a quarter turn clockwise: {z}"
    assert z["box"] == [0, 0, *z["screen"]], f"the turned diagram doesn't cover the whole screen: {z}"
    assert abs(z["scale"] - z["sideways"]) < 0.01, f"the turned diagram isn't as large as the screen holds it: {z}"
    pg.click("#pages > .zoomed")
    until(lambda: look() is None, "a second tap didn't put the turned diagram back", timeout=4)
    # the screen itself turned on its side: the diagram stands upright, over the page
    pg.click("#doc figure.diagram"); until(look, "a tap on the wide diagram opened nothing", timeout=4)
    pg.set_viewport_size({"width": 858, "height": 677})
    z = until(lambda: (z := look()) and not z["turned"] and z, f"the diagram stayed turned when the screen turned: {look()}", timeout=4)
    assert z["box"] == z["page"] and abs(z["scale"] - z["upright"]) < 0.01, f"the diagram isn't upright over the page with the screen turned: {z}"
    pg.set_viewport_size({"width": 677, "height": 858})
    until(lambda: (z := look()) and z["turned"], f"the diagram didn't turn again when the screen turned back: {look()}", timeout=4)
    ctx.close()


def penstar_live(b, port):
    t = request(port, "Penstar thread to watch")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858}, device_scale_factor=2.75); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector("ul.covers")
    # the list draws itself again when a thread arrives
    t2 = request(port, "Penstar thread that arrives")
    pg.wait_for_selector(f'a[href="/{t2}?p=Infinity"]', timeout=10000)
    # changes that come together draw the list once, so the e-ink screen
    # redraws once for a burst. The wait is the page's own (wait_for_timeout),
    # as a sleep hands its events to no listener.
    navs = []; seen = lambda f: navs.append(f.url) if f == pg.main_frame else None
    pg.on("framenavigated", seen)
    for _ in range(10):
        n = len(navs); pg.wait_for_timeout(800)
        if len(navs) == n: break
    navs.clear()
    for i in range(5): http(port, "/clips", {"text": f"## Burst {i}\n\nA change in a burst."}); time.sleep(0.06)
    pg.wait_for_timeout(1500); pg.remove_listener("framenavigated", seen)
    assert len(navs) == 1, f"five changes 60 ms apart drew the list {len(navs)} times"
    # a change just before a tap doesn't draw the list again while the thread
    # tapped is still opening, which would cancel the tap
    def slow(route): time.sleep(1.5); route.continue_()
    pg.route(f"**/{t}?p=Infinity", slow)
    http(port, "/clips", {"text": "## A change before a tap"}); time.sleep(0.1)
    pg.click(f'a[href="/{t}?p=Infinity"]'); at(pg, f"/{t}", "a change on the board just before a tap cancelled opening the thread")
    pg.unroute(f"**/{t}?p=Infinity")
    # an open thread draws itself again when a card arrives, on its last
    # page, where the card is
    pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc")
    for i in range(3): respond(port, t, {"text": f"Filler {i}. " + "Words to fill the page. " * 40, "status": "done"})
    respond(port, t, {"text": "A card that arrives while the thread is open.", "status": "done"})
    pg.wait_for_function("(document.getElementById('doc')?.innerText || '').includes('A card that arrives while the thread is open.')", timeout=10000)
    pg.wait_for_function("(() => { const m = document.getElementById('at').textContent.match(/^page (\\d+) of (\\d+)$/); return m && m[1] === m[2] && +m[2] > 1; })()", timeout=5000)
    # a thread tapped in the list opens on its last page too, at its newest
    # card (n3 #4488)
    pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector("ul.covers")
    pg.click(f'a[href="/{t}?p=Infinity"]'); pg.wait_for_selector("#doc")
    pg.wait_for_function("(() => { const m = document.getElementById('at').textContent.match(/^page (\\d+) of (\\d+)$/); return m && m[1] === m[2] && +m[2] > 1; })()", timeout=5000)
    # with Fast ink on, it says a card arrived and waits; after Send it draws
    # itself again
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    respond(port, t, {"text": "A card that arrives over ink.", "status": "done"})
    pg.wait_for_function("document.getElementById('at').textContent === 'a new card arrived'", timeout=10000)
    assert "A card that arrives over ink." not in pg.inner_text("#doc"), "the thread drew itself again over ink not yet sent"
    pg.click("#send")
    pg.wait_for_function("(document.getElementById('doc')?.innerText || '').includes('A card that arrives over ink.')", timeout=20000)
    ctx.close()


IPHONE_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
SHARE_UA = "PaiShoShare/231 CFNetwork/3896.200.61 Darwin/27.2.0"


def iphone_page(b, port):
    req = urllib.request.Request(f"http://127.0.0.1:{port}/", headers={"User-Agent": SHARE_UA})
    shared = urllib.request.urlopen(req, timeout=30).read().decode()
    assert "niri-col" in shared and 'rel="manifest"' in shared, "pai-sho's share extension didn't get the board and its manifest"
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852})
    t = request(port, "a thread to read on a phone")
    respond(port, t, {"text": "**An answer to read on a phone.**", "status": "done"})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}")
    assert pg.query_selector(".niri-col") is None, "the iPhone got the board"
    assert pg.query_selector('link[rel="manifest"]') is not None, "the iPhone page links no manifest"
    # one thread alone (n3 #2475): its cards, oldest first, and Actions at its foot (n3 #4167)
    texts = pg.eval_on_selector_all("#thread .card", "(cs) => cs.map((c) => c.textContent)")
    assert len(texts) == 2 and "a thread to read on a phone" in texts[0] and "An answer to read on a phone" in texts[1], f"the iPhone page doesn't show the thread: {texts}"
    assert pg.query_selector("#thread .lone-acts [data-acts]") is not None, "the iPhone thread has no Actions at its foot"
    # a card added to the thread reaches the page on its stream (n3 #3886)
    respond(port, t, {"text": "**A second answer, sent while the page is open.**", "status": "done"})
    until(lambda: "A second answer, sent while the page is open" in (pg.evaluate("document.getElementById('thread')?.textContent") or ""), "a new card didn't reach the iPhone page without a reload")
    # a header at the top of every page, scrolled or not, with the way home
    # and the connection's status and round trip (n3 #4064, #4065)
    until(lambda: re.search(r"live\s*\d+ms", pg.evaluate("document.getElementById('conn')?.textContent") or ""), "the iPhone header's status never showed live with its round trip")
    pg.evaluate("scrollTo(0, 0)"); pg.wait_for_timeout(200); pg.evaluate("window.scrollBy(0, 400)"); pg.wait_for_timeout(300)
    head = pg.evaluate("(() => { const h = document.querySelector('.phone-head'), r = h.getBoundingClientRect(); return {top: Math.round(r.top), home: h.querySelector('a[href=\"/\"]') !== null, ms: document.getElementById('conn').textContent}; })()")
    assert head["top"] == 0 and head["home"] and re.search(r"live\s*\d+ms", head["ms"]), f"the iPhone header isn't at the top with the way home and the round trip: {head}"
    # in flight, so nothing but the follow-up's own answer frees its box (n3 #4074)
    respond(port, t, {"text": "Working on it, from the phone's test.", "status": "in-flight"})
    until(lambda: pg.evaluate("document.getElementById('thread')?.dataset.lane") == "moving", "the iPhone thread didn't redraw as moving")
    # Actions opens a sheet of what can be done to it, the board's own list
    # (n3 #5757), with no Sleep while it moves; Follow up gives way to a box
    # over the whole screen, ready for words (n3 #4167)
    pg.click("#thread .lone-acts button")
    until(lambda: pg.evaluate("document.getElementById('acts')?.open && document.querySelectorAll('#acts n3-acts button').length > 2"), "Actions didn't open the thread's sheet on the iPhone")
    rows = pg.eval_on_selector_all("#acts n3-acts button", "(bs) => bs.map((b) => b.textContent)")
    assert rows[0] == "Follow up" and rows[-1] == "Cancel" and "Clear thread" in rows and "Sleep\u2026" not in rows, f"a moving thread's sheet should hold Follow up first, Clear, no Sleep, and Cancel: {rows}"
    pg.click("#acts n3-acts button:first-child")
    box = pg.evaluate(f"(() => {{ const d = document.getElementById('follow-{t}'), r = d.getBoundingClientRect(); return {{open: d.open, sheet: document.getElementById('acts').open, top: Math.round(r.top), h: Math.round(r.height), ih: innerHeight, focus: document.activeElement?.tagName}}; }})()")
    assert box["open"] and not box["sheet"] and box["top"] == 0 and box["h"] == box["ih"] and box["focus"] == "TEXTAREA", f"Follow up didn't open its box over the whole screen, ready for words: {box}"
    # a picture pasted into the box to follow up goes with the words (n3 #3886)
    pg.evaluate("""() => { const png = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='), c => c.charCodeAt(0)); const dt = new DataTransfer(); dt.items.add(new File([png], 'image.png', {type: 'image/png'})); document.querySelector('dialog[id^=follow-] textarea').dispatchEvent(new ClipboardEvent('paste', {clipboardData: dt, bubbles: true, cancelable: true})); }""")
    until(lambda: pg.query_selector(f"#follow-{t} .send-chips .chip img") is not None, "a picture pasted on the iPhone showed no chip")
    text = f"a picture from the phone {time.time()}"
    pg.fill(f"#follow-{t} textarea", text); pg.click(f"#follow-{t} form button[type=submit]")
    until(lambda: not pg.evaluate(f"document.getElementById('follow-{t}').open"), "the follow-up's box didn't close as it sent")
    sent = until(lambda: next((c for c in cards(port) if c["text"] == text), None), "the follow-up with a picture wasn't sent from the iPhone")
    assert sent.get("images"), "the picture pasted on the iPhone didn't go with the follow-up"
    # sent, the box is free again, even in a thread still moving (n3 #4074)
    until(lambda: not pg.evaluate("document.getElementById('thread').classList.contains('busy')"), "the iPhone thread stayed busy after its follow-up was sent")
    # upright, a thread's cards run edge to edge, unframed (n3 #4072)
    edge = pg.evaluate("(() => { const c = document.querySelector('#thread .card.response'), s = getComputedStyle(c), r = c.getBoundingClientRect(); return {border: s.borderLeftWidth, left: Math.round(r.left), right: Math.round(r.right), w: innerWidth}; })()")
    assert edge["border"] == "0px" and edge["left"] == 0 and edge["right"] == edge["w"], f"the iPhone thread's cards aren't edge to edge, unframed: {edge}"
    # the home (n3 #3886, #5964): a search, the pinned threads, then the
    # newest threads and stacks, each a row; the box for a new request is
    # in the header (n3 #4078)
    pinned = request(port, "a thread pinned on the phone")
    http(port, "/tag", {"target": pinned, "tag": "pinned"})
    newest = request(port, "the newest request, on the phone's home")
    respond(port, newest, {"text": "The newest request is answered.", "status": "done"})
    pg.goto(f"http://127.0.0.1:{port}/")
    assert pg.query_selector("#home form.send-box") is None, "the iPhone home still has a box for a new request"
    assert pg.query_selector("#home .phone-search input") is not None, "the iPhone home has no search"
    assert pg.query_selector(f'#home-list a.thread-summary[href="/{pinned}"]') is not None, "the pinned thread isn't on the iPhone home"
    # the asks come before the rest (n3 #6018), so the newest is the first
    # row after the pinned and the asks
    rows = pg.eval_on_selector_all("#home-list a.thread-summary", "(as) => as.map((a) => [a.getAttribute('href'), a.dataset.lane])")
    first = [r for r, lane in rows if r != f"/{pinned}" and lane != "needs"][0]
    assert first == f"/{newest}", f"the newest request isn't the first row after the pinned and the asks on the iPhone home: {rows[:4]}"
    # a tap anywhere on a row opens its thread (n3 #3886)
    pg.click(f'#home-list a.thread-summary[href="/{newest}"] .text')
    at(pg, f"/{newest}", "tapping a row on the iPhone home didn't open its thread")
    # New request, in the header of any page, opens a box over the whole
    # screen, ready for words; Send files them and opens the thread they
    # made (n3 #4078)
    pg.click("#compose-open")
    box = pg.evaluate("(() => { const d = document.getElementById('compose'), r = d.getBoundingClientRect(); return {open: d.open, top: Math.round(r.top), left: Math.round(r.left), w: Math.round(r.width), h: Math.round(r.height), iw: innerWidth, ih: innerHeight, focus: document.activeElement?.tagName}; })()")
    assert box["open"] and box["top"] == 0 and box["left"] == 0 and box["w"] == box["iw"] and box["h"] == box["ih"] and box["focus"] == "TEXTAREA", f"New request didn't open a box over the whole screen, ready for words: {box}"
    words = f"a request written on the phone {time.time()}\nwith a second line"
    pg.fill("#compose textarea", words); pg.click("#compose form button[type=submit]")
    made = until(lambda: next((c for c in cards(port) if c["text"] == words), None), "Send in the phone's box didn't file the request")
    at(pg, f"/{made['id']}", "Send in the phone's box didn't open the thread it made")
    # and records the browser that sent it (n3 #4166)
    assert made.get("ua") == IPHONE_UA, f"the phone's request didn't record its browser: {made.get('ua')!r}"
    # a link to a document (/<stack>/<document>) opens its stack alone, at
    # that document, under the header; a document's edit redraws it (n3 #4162)
    sid = json.loads(http(port, "/stacks", {"name": f"A stack on the phone {time.time()}", "clips": []}))["id"]
    above = [json.loads(http(port, "/clips", {"text": f"a long document {i}\n\n" + "words " * 300, "stack": str(sid)}))["id"] for i in range(3)]
    cid = json.loads(http(port, "/clips", {"text": "the document a link names", "stack": str(sid)}))["id"]
    for i in range(3): http(port, "/clips", {"text": f"a long document after {i}\n\n" + "words " * 300, "stack": str(sid)})
    pg.goto(f"http://127.0.0.1:{port}/{sid}/{cid}")
    until(lambda: pg.evaluate(f"document.querySelector('#thread[data-doc=\"s{sid}\"] #c-{above[0]}') !== null"), "a link to a document didn't open its stack on the phone")
    gap = until(lambda: pg.evaluate(f"(() => {{ const c = document.getElementById('c-{cid}').getBoundingClientRect().top, h = document.querySelector('.phone-head').getBoundingClientRect().bottom; return Math.abs(c - h) < 2 ? 'ok' : null; }})()"), "the phone didn't open the stack at the document the link names")
    http(port, f"/clips/{cid}", {"clip_text": "the document, edited", "quiet": True})
    until(lambda: "the document, edited" in pg.inner_text(f"#c-{cid}"), "a document's edit didn't redraw the stack on the phone")
    ctx.close()
    # a finished thread's sheet holds Follow up, Sleep's three times and
    # Clear; Sleep and Clear put it away and go home (n3 #4167)
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852}, has_touch=True); pg = ctx.new_page()
    t = request(port, "a thread to clear on a phone")
    respond(port, t, {"text": "**Done, with a picture.**\n\n![a picture](/static/design-sample.png)", "status": "done"})
    pg.goto(f"http://127.0.0.1:{port}/{t}")
    # a picture in a card fills the screen when tapped; Back closes it and
    # stays on the thread, as does a tap at the page's own size (n3 #4134)
    pg.click("#thread .card img")
    until(lambda: pg.query_selector(".zoom figure img") is not None, "a tapped picture didn't fill the iPhone's screen")
    pg.go_back(); until(lambda: pg.query_selector(".zoom") is None, "Back didn't close the picture on the iPhone")
    assert pg.evaluate("location.pathname") == f"/{t}", "Back left the thread instead of closing the picture"
    pg.click("#thread .card img"); until(lambda: pg.query_selector(".zoom") is not None, "the picture didn't open again")
    pg.click(".zoom", position={"x": 20, "y": 400}); until(lambda: pg.query_selector(".zoom") is None, "a tap didn't close the picture")
    # the sheet holds the board's own actions (n3 #5757)
    sheet = lambda: pg.eval_on_selector_all("#acts n3-acts button", "(bs) => bs.map((b) => b.textContent)")
    pg.click("#thread .lone-acts button")
    until(lambda: len(sheet()) > 2, "Actions didn't open the finished thread's sheet")
    rows = sheet()
    want = ["Follow up", "Move to\u2026", "Add to\u2026", "Rename\u2026", "Tag\u2026", "Stash thread", "Sleep\u2026", "Clear thread", "Recent\u2026", "Cancel"]
    assert rows == want, f"a finished thread's sheet holds the wrong actions: {rows}"
    pg.click("#acts button:text-is('Cancel')"); until(lambda: not pg.evaluate("document.getElementById('acts').open"), "Cancel didn't close the sheet")
    pg.click("#thread .lone-acts button"); until(lambda: len(sheet()) > 2, "Actions didn't open again"); pg.click("#acts button:text-is('Clear thread')")
    at(pg, "/", "Clear didn't go home on the iPhone")
    until(lambda: next((c for c in cards(port) if str(c["id"]) == t and c.get("cleared")), None), "Clear on the iPhone didn't clear the thread")
    # Sleep puts a thread away too, and goes home
    z = request(port, "a thread to put to sleep on a phone")
    respond(port, z, {"text": "**Done, and put to sleep.**", "status": "done"})
    pg.goto(f"http://127.0.0.1:{port}/{z}")
    pg.click("#thread .lone-acts button"); until(lambda: len(sheet()) > 2, "Actions didn't open the sheet to sleep")
    pg.click("#acts button:text-is('Sleep\u2026')"); until(lambda: "Sleep for 2 hours" in sheet(), "Sleep\u2026 didn't list its times")
    pg.click("#acts button:text-is('Sleep for 2 hours')")
    at(pg, "/", "Sleep didn't go home on the iPhone")
    until(lambda: not on_board(port, z) and on_board(port, z, "stashed"), "Sleep on the iPhone didn't put the thread away")
    ctx.close()

# The board's search index holds target under word. A follower fills the
# index behind the store, and the iPhone's search box asks once, as typing
# stops, so a check types its word once the index has it.
def indexed(port, word, target):
    until(lambda: any(h["target"] == target for h in json.loads(http(port, f"/search?q={word}"))), f"the board's search never indexed {target} under {word}", timeout=30)


def iphone_search(b, port):
    t = request(port, "a thread about quokkaflan, to find on the phone")
    request(port, "a thread about something else")
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/")
    indexed(port, "quokkaflan", str(t))
    pg.fill("#home .phone-search input", "quokkaflan")
    until(lambda: pg.query_selector(f'#results a.thread-summary[href="/{t}"]') is not None, "the search didn't list the thread with the word")
    hits = pg.eval_on_selector_all("#results a.thread-summary", "(as) => as.map((a) => a.getAttribute('href'))")
    assert hits == [f"/{t}"], f"the search listed threads without the word: {hits}"
    text = pg.evaluate(f"document.querySelector('#results a.thread-summary[href=\"/{t}\"]').textContent")
    assert "quokkaflan" in text and pg.query_selector(f'#results a.thread-summary[href="/{t}"] .badge') is not None, f"the summary shows no words or state: {text!r}"
    ctx.close()


def iphone_home_rows(b, port):
    # the home is one list of rows, threads and stacks, the newest change
    # first, each its name, its newest words, where it stands and when; a
    # thread started on the Penstar shows its cover; the search finds a
    # stack (n3 #5964); an ask and a thread being worked on sit at their
    # own time among them, and no open thread is left out (n3 #8046)
    stamp = f"{time.time():.0f}"
    # an ask with more threads after it than the 15 the home once stopped at
    ask = request(port, f"a thread that asks you on the phone {stamp}")
    respond(port, ask, {"text": "An ask on the phone.", "choices": ["This", "That"]})
    for n in range(16): request(port, f"filler {n} on the phone {stamp}")
    older = request(port, f"an older thread on the phone {stamp}")
    up = urllib.request.Request(f"http://127.0.0.1:{port}/upload?name=new-page-1-cover.png", data=mark_png(600, 200, (20, 20, 580, 180)), headers={"content-type": "image/png"})
    cover = json.loads(urllib.request.urlopen(up, timeout=10).read())["url"]
    text = f"Wrote a new request on the Penstar, for the phone {stamp}."
    http(port, "/request", {"input": text, "input_images": cover, "input_cover": cover})
    inked = until(lambda: next((str(c["id"]) for c in cards(port) if c["text"] == text and not c.get("re")), None), "the inked request wasn't stored")
    respond(port, inked, {"text": "The Penstar request is answered.", "status": "done"})
    d = stack(port, f"Phone home wombatfig {stamp}")
    respond(port, older, {"text": "**The newest words** on the older thread.", "status": "done"})
    work = request(port, f"a thread being worked on, on the phone {stamp}")
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/")
    row = lambda x: f'#home-list a.thread-summary[href="/{x}"]'
    until(lambda: all(pg.query_selector(row(x)) is not None for x in (older, inked, d, ask, work)), "the home doesn't list every open thread and the stack")
    hrefs = pg.eval_on_selector_all("#home-list a.thread-summary", "(as) => as.map((a) => a.getAttribute('href'))")
    i = lambda x: hrefs.index(f"/{x}")
    assert i(work) < i(older) < i(d) < i(inked) < i(ask), f"the home isn't in order of the newest change: {work} filed last, then {older} answered, then {d} made, then {inked}, and the ask {ask} before them all: {hrefs[:24]}"
    times = pg.evaluate("""(() => { const all = [...document.querySelector('#home-list').children], recent = all.findIndex((e) => e.matches('h2.phone-label') && e.textContent == 'Recent');
      return all.slice(recent + 1).map((e) => +(e.querySelector('.ago')?.dataset.ms || 0)); })()""")
    assert times == sorted(times, reverse=True), f"a row on the home isn't at its own time: {times}"
    assert [pg.inner_text(f"{row(x)} .badge") for x in (work, ask)] == ["working", "asks you"], "the rows don't say which thread is being worked on and which asks you"
    # a row: its name, its newest words, where it stands and when
    got = pg.evaluate(f"""(() => {{ const a = document.querySelector('{row(older)}');
      return {{text: a.querySelector('.text').textContent, state: a.querySelector('.when .badge').textContent, ago: a.querySelector('.when .ago').textContent}}; }})()""")
    assert got["text"].startswith("The newest words on the older thread") and got["state"] == "done" and (got["ago"].endswith("ago") or got["ago"] == "just now"), f"the row doesn't show its newest words, where it stands and when: {got}"
    doc = pg.evaluate(f"""(() => {{ const a = document.querySelector('{row(d)}');
      return {{name: a.querySelector('.name').textContent, text: a.querySelector('.text').textContent, state: a.querySelector('.when .badge').textContent}}; }})()""")
    assert doc["name"] == f"Phone home wombatfig {stamp}" and doc["state"] == "stack" and doc["text"].startswith("A line of the document."), f"the stack's row isn't its name, its document's words and stack: {doc}"
    # a stack's row is stellar's secondary role and a thread's stays
    # neutral-1 (n3 #6009): each colour against the token drawn on a probe
    paint = pg.evaluate(f"""(() => {{
      const token = (v) => {{ const p = document.createElement('i'); p.style.color = `var(${{v}})`; document.body.append(p); const c = getComputedStyle(p).color; p.remove(); return c; }};
      const bg = (sel) => getComputedStyle(document.querySelector(sel)).backgroundColor, fg = (sel) => getComputedStyle(document.querySelector(sel)).color;
      return {{
        doc: [bg('{row(d)}'), fg('{row(d)} .name'), bg('{row(d)} .badge'), fg('{row(d)} .badge')],
        want: [token('--secondary-2'), token('--secondary-2-on'), token('--secondary-3'), token('--secondary-3-on')],
        thread: bg('{row(older)}'), neutral: token('--neutral-1') }}; }})()""")
    assert paint["doc"] == paint["want"], f"the stack's row isn't secondary-2 with secondary-2-on, its label secondary-3: {paint}"
    assert paint["thread"] == paint["neutral"], f"a thread's row isn't neutral-1: {paint}"
    # the Penstar cover at the right of its thread's row, and none on a typed one
    assert pg.get_attribute(f"{row(inked)} img.cover", "src") == cover, "the inked thread's row doesn't show its cover"
    assert pg.query_selector(f"{row(older)} .cover") is None, "a typed thread's row shows a cover"
    box = pg.evaluate(f"""(() => {{ const a = document.querySelector('{row(inked)}').getBoundingClientRect(), c = document.querySelector('{row(inked)} img.cover').getBoundingClientRect(), n = document.querySelector('{row(inked)} .name').getBoundingClientRect();
      return [a.right - c.right, c.left - n.right, c.width, c.height]; }})()""")
    assert 0 <= box[0] < 40 and box[1] >= 0 and 30 < box[2] < 100 and abs(box[2] - box[3]) < 1, f"the cover isn't small at the row's right: {box}"
    # the search finds the stack
    indexed(port, "wombatfig", f"s{d}")
    pg.fill("#home .phone-search input", "wombatfig")
    until(lambda: pg.query_selector(f'#results a.thread-summary[href="/{d}"]') is not None, "the search didn't find the stack")
    assert pg.inner_text(f'#results a.thread-summary[href="/{d}"] .badge') == "stack", "the search's stack row doesn't say stack"
    assert not pg.is_visible("#home-list"), "the home's list still shows under the search's results"
    pg.fill("#home .phone-search input", "")
    until(lambda: pg.is_visible("#home-list"), "the home's list didn't come back when the search was cleared")
    pg.click(f"{row(work)} .name")
    at(pg, f"/{work}", "tapping a row didn't open its thread")
    ctx.close()


def penstar_covers_docs(b, port):
    # a stack is a cover among the threads, by when each last changed, its
    # name on a pile of sheets and "stack" under it (n3 #5824)
    stamp = f"{time.time():.0f}"
    before = request(port, f"Penstar thread before the stack {stamp}")
    name = f"Penstar stack cover {stamp}"
    d = stack(port, name)
    after = request(port, f"Penstar thread after the stack {stamp}")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector("ul.covers")
    hrefs = pg.eval_on_selector_all(".covers li a", "(as) => as.map((a) => a.getAttribute('href'))")
    i = lambda x: hrefs.index(f"/{x}?p=Infinity")
    assert i(after) < i(d) < i(before), f"the stack isn't among the threads by when each last changed: {hrefs[:5]}"
    a = f'.covers a[href="/{d}?p=Infinity"]'
    assert pg.query_selector(f"{a} .face.stack") is not None and pg.inner_text(f"{a} .face .title") == name, "the stack's cover isn't its name on a pile of sheets"
    assert pg.inner_text(f"{a} .cap b") == name and pg.inner_text(f"{a} .cap small").startswith("stack, "), f"the stack's caption isn't its name and stack: {pg.inner_text(a + ' .cap')!r}"
    assert pg.query_selector("ul.stacks") is None, "the list still has rows of stacks"
    # its caption lines up with the threads' in its row
    tops = pg.evaluate(f"""(() => {{ const li = document.querySelector('{a}').closest('li'), top = li.getBoundingClientRect().top;
      return [...document.querySelectorAll('.covers li')].filter((x) => Math.abs(x.getBoundingClientRect().top - top) < 1).map((x) => Math.round(x.querySelector('.cap').getBoundingClientRect().top)); }})()""")
    assert len(tops) > 1 and len(set(tops)) == 1, f"the stack's caption isn't in line with its row's: {tops}"
    ctx.close()


def table_sort(b, port):
    t = request(port, "a table to sort")
    respond(port, t, {"text": "| tablet | price |\n|---|---|\n| Manta | US$459 |\n| Nomad | US$329 |\n| Move | not found |\n| Scribe | about US$500 |"})
    pg = page(b, port, f"#col-{t}")
    th = f"#nc-{t} th:nth-child(2)"
    until(lambda: pg.query_selector(th) is not None, "the table wasn't drawn")
    order = lambda: pg.evaluate(f"[...document.querySelectorAll('#nc-{t} tbody tr td:first-child')].map(td => td.textContent.trim()).join(',')")
    pg.click(th)
    until(lambda: order() == "Nomad,Manta,Scribe,Move", f"one click didn't sort by price: {order()}")
    pg.click(th)
    until(lambda: order() == "Scribe,Manta,Nomad,Move", f"a second click didn't reverse it: {order()}")
    pg.close()


def table_typed(b, port):
    # a table drawn from Nushell data sorts a number column by each cell's
    # value, as its heading says the column holds numbers (n3 #4391)
    s = json.loads(http(port, "/stacks", {"name": "Typed table", "clips": []}))["id"]
    rows = [("a", "-21.4", "-21"), ("b", "142.2", "+142"), ("c", "-204.1", "-204"), ("d", None, "beyond 800"), ("e", "7.3", "+7")]
    body = "".join(f'<tr><td>{n}</td><td{"" if v is None else f" data-value={chr(34)}{v}{chr(34)}"}>{t}</td></tr>' for n, v, t in rows)
    http(port, "/clips", {"text": f'<table><thead><tr><th data-type="string">pair</th><th data-type="float">Elo</th></tr></thead><tbody>{body}</tbody></table>', "type": "html", "stack": s})
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    th = f"#nc-s{s} th:nth-child(2)"
    until(lambda: pg.query_selector(th) is not None, "the table wasn't drawn")
    order = lambda: pg.evaluate(f"[...document.querySelectorAll('#nc-s{s} tbody tr td:first-child')].map(td => td.textContent.trim()).join(',')")
    pg.click(th)
    until(lambda: order() == "c,a,e,b,d", f"one click didn't sort by value: {order()}")
    pg.click(th)
    until(lambda: order() == "b,e,a,c,d", f"a second click didn't reverse it: {order()}")
    pg.close()


def card_html(b, port):
    # a clanker card posted as HTML draws its HTML, and a Markdown card
    # still escapes it (n3 #4842)
    t = request(port, "a task answered in HTML")
    respond(port, t, {"text": "<p>Drawn <b id=\"drawn\">bold</b></p>", "type": "html", "status": "done"})
    respond(port, t, {"text": "Shown <b id=\"shown\">as text</b>", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    until(lambda: pg.evaluate(f"!!document.querySelector('#nc-{t} b#drawn')"), "the HTML card's HTML wasn't drawn")
    assert not pg.evaluate(f"!!document.querySelector('#nc-{t} b#shown')"), "a Markdown card drew raw HTML"
    assert pg.evaluate(f"(document.querySelector('#nc-{t}').textContent || '').includes('<b id=')"), "a Markdown card didn't show its HTML as text"
    pg.close()


def respond_inflight(b, port):
    t = request(port, "a task in flight")
    respond(port, t, {"text": "Working on it.", "status": "in-flight", "steps": [{"label": "Step one", "done": False}]})
    pg = page(b, port, f"#col-{t}")
    until(lambda: pg.evaluate(f"(document.querySelector('#nc-{t} .card.in-flight')?.textContent || '').includes('Step one')"), "no in-flight card with its step")
    pg.close()


def followup_menu(b, port):
    t = request(port, "a task to follow up")
    respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{t}"); text = f"a follow-up from the menu {time.time()}"
    pg.keyboard.press("ControlOrMeta+k"); pg.wait_for_timeout(500)
    assert pg.evaluate("document.getElementById('niri-menu').hidden"), "Cmd+K opened the Actions menu, which only Cmd+U opens"
    assert pg.evaluate("[...document.querySelectorAll('#niri-foot .nf-menu kbd')].map((k) => k.textContent).join('')") == "\u2318U", "the footer doesn't read Actions \u2318 U"
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type(text); pg.keyboard.press("Enter")
    until(lambda: any(c["text"] == text and str(c.get("re")) == t for c in cards(port)), "no follow-up stored in the thread")
    until(lambda: pg.evaluate(f"(document.getElementById('nc-{t}')?.textContent || '').includes({json.dumps(text)})"), "the follow-up isn't in the thread's column")
    # Once you type, Enter sends your words, even when they name a row (n3 #982)
    respond(port, t, {"text": "Done again.", "status": "done"})
    until(lambda: pg.evaluate(f"(document.getElementById('nc-{t}')?.textContent || '').includes('Done again.') && !!document.querySelector('#nc-{t} .sv-thread-acts[data-follow]')"), "the thread didn't take a follow-up again once answered")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("Rename"); rows_in(pg)
    until(lambda: (pg.evaluate("document.querySelector('#niri-menu .choice.picked')?.textContent || ''")).startswith("Follow up"), "typed words that name a row didn't leave Follow up picked")
    pg.keyboard.press("Enter")
    until(lambda: any(c["text"] == "Rename" and str(c.get("re")) == t for c in cards(port)), "Enter after typing an action's name didn't send the words as a follow-up")
    pg.close()


def menu_room(b, port):
    # The open menu is part of the column you're on, at its foot: the
    # column's cards end where it starts. Closed, it takes no room. Where
    # the column's cards sit as it opens and closes is scroll.rules'.
    t = request(port, "a task with a long thread")
    for i in range(10): respond(port, t, {"text": f"Card {i}. " + "A line to fill the column. " * 30, "status": "done"})
    pg = page(b, port, f"#col-{t}")
    room = """() => { const c = document.querySelector('.niri-col.here'), s = c.querySelector(':scope > :is(.stack-clips, .thread-cards)'), m = document.getElementById('niri-menu');
      return {over: s.getBoundingClientRect().bottom - (m.hidden ? Infinity : m.getBoundingClientRect().top), menu: !m.hidden}; }"""
    pg.keyboard.press("ControlOrMeta+u")
    until(lambda: (lambda r: r["menu"] and abs(r["over"]) < 2)(pg.evaluate(room)), "the open menu covers the column instead of the column's cards ending where it starts")
    assert pg.evaluate("!!document.getElementById('niri-menu').closest('.niri-col.here')"), "the open menu isn't part of the column you're on"
    pg.keyboard.press("Escape")
    until(lambda: pg.evaluate("document.getElementById('niri-menu').offsetHeight") == 0, "closed, the menu still takes room in the column")
    pg.close()


def menu_asks(b, port):
    # a link in the question once showed its whole address (n3 #87)
    t = request(port, "a thread whose ask has a link in bold")
    respond(port, t, {"text": "**An earlier bold.** Then **[Open the form](https://example.com/a_(b)?body=%23%20*long*%0A) now**\n\nDid it open?", "status": "", "choices": ["Yes", "No"]})
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    head = pg.evaluate("document.getElementById('menu-head').textContent")
    assert head == f"#{t} asks: Open the form now", f"the menu's heading isn't the question with its link by name: {head!r}"
    pg.close()


def menu_ghost(b, port):
    # a column that leaves the board fades as a ghost with its ids dropped;
    # the menu waiting in its slot stays behind with its id, which its look
    # hangs on (n3 #4887)
    t = request(port, "a thread the menu opens in, then cleared")
    request(port, "a thread that stays")
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.keyboard.press("Escape"); pg.wait_for_timeout(500)
    http(port, f"/clear/{t}", {})
    until(lambda: not pg.evaluate(f"!!document.querySelector('.niri-col[data-thread=\"{t}\"]:not(.gone)')"), "the cleared column didn't leave")
    pg.wait_for_timeout(800)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    r = pg.evaluate("""() => { const m = document.getElementById('niri-menu'); return m && {hidden: m.hidden, rows: getComputedStyle(m.querySelector('.choices')).flexDirection}; }""")
    assert r is not None, "the menu lost its id with the cleared column, and with it its look"
    assert not r["hidden"] and r["rows"] == "column", f"the menu didn't open as a menu: {r}"
    pg.close()


def menu_slide(b, port):
    t = request(port, "a task with a long thread")
    for i in range(10): respond(port, t, {"text": f"Card {i}. " + "A line to fill the column. " * 30, "status": "done"})
    pg = page(b, port, f"#col-{t}")
    until(lambda: pg.evaluate("!!document.querySelector('.niri-col.here > :is(.stack-clips, .thread-cards)')"), "the thread's column wasn't drawn")
    pg.evaluate("() => { const s = document.querySelector('.niri-col.here > :is(.stack-clips, .thread-cards)'); s.scrollTop = s.scrollHeight; }")
    pg.wait_for_timeout(300)
    # The gap between two cards, which the last card keeps above the menu
    # on every frame (n3 #4774).
    gap = pg.evaluate("() => { const ks = [...document.querySelectorAll('.niri-col.here > .thread-cards > .card')].slice(-2).map((k) => k.getBoundingClientRect()); return ks[1].top - ks[0].bottom; }")
    assert gap > 2, f"the thread's cards have no gap between them to keep: {gap}"
    # Each frame, once it is drawn: the menu's top, the bottom of the
    # column's last card, and the bottom of the menu's last row.
    pg.evaluate("""() => { const m = document.getElementById('niri-menu'); window.F = []; window.go = true;
      const f = () => { if (window.T0) setTimeout(() => { const s = document.querySelector('.niri-col.here > :is(.stack-clips, .thread-cards)'); const last = [...s.children].filter((x) => x.offsetHeight).at(-1);
        if (!m.hidden) window.F.push([m.getBoundingClientRect().top, last.getBoundingClientRect().bottom, m.querySelector('.choices').lastElementChild.getBoundingClientRect().bottom, m.closest('.niri-col').getBoundingClientRect().bottom - m.getBoundingClientRect().bottom]); }, 0);
        if (window.go) requestAnimationFrame(f); }; requestAnimationFrame(f);
      document.addEventListener('keydown', (e) => { if (e.key === 'u' && (e.metaKey || e.ctrlKey)) window.T0 = performance.now(); }, true); }""")
    pg.keyboard.press("ControlOrMeta+u")
    pg.wait_for_timeout(800)
    F = pg.evaluate("window.go = false, window.F")
    tops = [round(a) for a, _, _, _ in F]
    assert len(set(tops)) > 2, f"the menu didn't slide in, its top by frame: {tops}"
    assert all(abs(a - c - gap) < 3 for a, c, _, _ in F), f"the cards didn't ride up with the menu one gap ({round(gap)} px) above it, the gap above the menu by frame: {[round(a - c) for a, c, _, _ in F]}"
    # It rises out of the footer: its rows hold still as its top edge moves,
    # rather than unrolling down from the cards (n3 #4774).
    rows = [round(r) for _, _, r, _ in F]
    assert max(rows) - min(rows) < 3, f"the menu's rows moved as it opened, its last row's bottom by frame: {rows}"
    # It covers the column's padding from the first frame: no gap shows
    # between it and the footer as it rises (n3 #4774).
    gaps = [round(g) for _, _, _, g in F]
    assert max(gaps) < 2, f"a gap showed under the menu as it opened, by frame: {gaps}"
    # Open, it shows its first rows, with the picked one below the search box.
    seen = pg.evaluate("""() => { const m = document.getElementById('niri-menu');
      return {top: m.scrollTop, picked: m.querySelector('.picked').getBoundingClientRect().top, box: m.querySelector('form').getBoundingClientRect().bottom}; }""")
    assert seen["top"] == 0 and seen["picked"] >= seen["box"] - 1, f"the menu opened scrolled, with its picked row under the search box: {seen}"
    size = pg.evaluate("""() => { const c = document.querySelector('.niri-col.here'), s = c.querySelector(':scope > .thread-cards > .card').getBoundingClientRect(), m = document.getElementById('niri-menu').getBoundingClientRect();
      return {w: m.width, cw: s.width, h: m.height, ch: c.getBoundingClientRect().height}; }""")
    assert abs(size["w"] - size["cw"]) < 1, f"the menu isn't as wide as the column's cards: {size}"
    assert size["h"] <= 0.4 * size["ch"] + 1, f"the menu is taller than 40% of the column: {size}"
    # Closing, it slides back down out of the column, and the cards ride
    # down with it.
    pg.evaluate("""() => { const m = document.getElementById('niri-menu'); window.G = []; window.go = true;
      const f = () => { setTimeout(() => { const s = document.querySelector('.niri-col.here > :is(.stack-clips, .thread-cards)'); const last = [...s.children].filter((x) => x.offsetHeight).at(-1);
        if (m.hidden && m.offsetHeight) window.G.push([m.getBoundingClientRect().top, last.getBoundingClientRect().bottom, m.querySelector('.choices').lastElementChild.getBoundingClientRect().bottom, m.closest('.niri-col').getBoundingClientRect().bottom - m.getBoundingClientRect().bottom]); }, 0); if (window.go) requestAnimationFrame(f); }; requestAnimationFrame(f); }""")
    pg.keyboard.press("Escape")
    pg.wait_for_timeout(800)
    G = pg.evaluate("window.go = false, window.G")
    tops = [round(a) for a, _, _, _ in G]
    assert len(set(tops)) > 2 and tops == sorted(tops), f"the menu didn't slide down as it closed, its top by frame: {tops}"
    assert all(abs(a - c - gap) < 3 for a, c, _, _ in G), f"the cards didn't ride down with the menu one gap ({round(gap)} px) above it, the gap above the menu by frame: {[round(a - c) for a, c, _, _ in G]}"
    rows = [round(r) for _, _, r, _ in G]
    assert max(rows) - min(rows) < 3, f"the menu's rows moved as it closed, its last row's bottom by frame: {rows}"
    gaps = [round(g) for _, _, _, g in G]
    assert max(gaps) < 2, f"a gap showed under the menu as it closed, by frame: {gaps}"
    pg.close()


def clear_place(b, port):
    # The column now in the cleared one's place takes over where it stood,
    # rather than being held where it was itself, a column over (n3 #2873).
    ts = [request(port, f"a thread beside the one to clear {k}") for k in range(3)]
    pg = page(b, port, f"#col-{ts[1]}")
    seen = pg.evaluate("document.querySelector('.niri-col.here').getBoundingClientRect().left")
    pg.keyboard.press("c")
    until(lambda: pg.evaluate(f"!document.getElementById('nc-{ts[1]}') && !!document.querySelector('.niri-col.here')"), "the cleared thread stayed, or nothing took its place")
    pg.wait_for_timeout(800)
    now = pg.evaluate("(() => { const c = document.querySelector('.niri-col.here'); return {id: c.dataset.thread, left: c.getBoundingClientRect().left}; })()")
    assert abs(now["left"] - seen) < 2, f"the column that took the cleared one's place sits {round(now['left'] - seen)} px from where the cleared one stood: {now}"
    pg.close()


def clear_fade(b, port):
    # A column you clear fades at once, before the server answers. When it
    # goes, the next column glides into its place, and the cleared one slides
    # under the column beside it, starting with that glide and lasting as
    # long (n3 #4990).
    ts = [request(port, f"a thread beside one to clear and watch {k}") for k in range(3)]
    pg = page(b, port, f"#col-{ts[1]}")
    held = []
    pg.route("**/acts/clear", lambda r: held.append(r))
    pg.evaluate("""() => { new MutationObserver(() => { const g = document.querySelector('.niri-col.gone'), h = document.querySelector('.niri-col.here');
      if (g && h && !window.GA) window.GA = {ghost: g.getAnimations(), here: h.getAnimations(), id: h.dataset.thread}; }).observe(document.getElementById('niri-cols'), {childList: true}); }""")
    pg.keyboard.press("c")
    pg.wait_for_timeout(400)
    assert held, "the Clear never reached the server"
    op = pg.evaluate(f"(() => {{ const c = document.getElementById('nc-{ts[1]}'); return c && +getComputedStyle(c).opacity; }})()")
    assert op is not None and op <= 0.25, f"the column didn't fade while the server hadn't answered, its opacity: {op}"
    held[0].continue_()
    until(lambda: pg.evaluate("!!window.GA"), "the cleared column left no ghost under the columns")
    pg.wait_for_timeout(600)
    seen = pg.evaluate("""() => { const t = (a) => ({start: a.startTime, ms: a.effect.getTiming().duration, from: `${a.effect.getKeyframes()[0].transform ?? ''}`, to: `${a.effect.getKeyframes().at(-1).transform ?? ''}`, fade: 'opacity' in a.effect.getKeyframes()[0]});
      return {ghost: window.GA.ghost.map(t), here: window.GA.here.map(t), id: window.GA.id}; }""")
    glide = next((a for a in seen["here"] if a["from"].startswith("translateX")), None)
    move = next((a for a in seen["ghost"] if a["to"].startswith("translateX")), None)
    assert glide, f"the column that took the cleared one's place didn't glide in: {seen}"
    assert move, f"the cleared column didn't slide as it went: {seen}"
    dx = float(glide["from"][11:].rstrip("px)"))
    assert abs(float(move["to"][11:].rstrip("px)")) + dx) < 1, f"the cleared column slid a different way than the one taking its place: {seen}"
    assert move["start"] is not None and move["start"] == glide["start"] and move["ms"] == glide["ms"], f"the cleared column didn't slide in step with the one taking its place: {seen}"
    assert any(a["fade"] for a in seen["ghost"]), f"the cleared column didn't fade as it went: {seen}"
    pg.close()


def clear_note(b, port):
    # C clears a thread: it leaves the board, and the cleared filter shows
    # it. Under the column you're on, the footer says what was cleared, with
    # Undo beside Actions (n3 #2873, #5437): at once under the column you
    # cleared, as it fades and before the server answers, and once the server
    # takes it away, under the column that takes its place, holding still
    # where that column is going as it glides in. Newer threads put
    # the two further along the row than the page draws around the column
    # you're on, so a redraw that lost its place in the row would empty the
    # column landed on: each frame, the column landed on keeps its cards (n3
    # #5266).
    u = request(port, "a thread the board lands on after a Clear")
    respond(port, u, {"text": "Done. " + "Words to fill the column. " * 300, "status": "done"})
    t = request(port, "a task to clear and bring back")
    respond(port, t, {"text": "Done.", "status": "done"})
    for i in range(7): request(port, f"a newer thread, {i + 1} of 7, ahead of the cleared one")
    pg = page(b, port, f"#col-{t}")
    held = []
    pg.route("**/acts/clear", lambda r: held.append(r))
    beside = """(n) => { const h = document.querySelector('#niri-foot .nf-here'), m = h.querySelector('.nf-menu'), k = m.getBoundingClientRect(), btn = n.querySelector('button'), br = btn?.getBoundingClientRect();
      return {shown: !n.hidden && n.isConnected, beside: n.parentElement === h && n.nextElementSibling === m && !!br?.width && br.right <= k.left && Math.abs(br.top + br.bottom - k.top - k.bottom) < 4,
        hit: !!br?.width && document.elementFromPoint(br.left + br.width / 2, br.top + br.height / 2) === btn}; }"""
    pg.evaluate(f"""() => {{ const n = document.querySelector('.undo-note'), log = window.__frames = [], t0 = performance.now(), beside = {beside}, track = {FOOT_TRACK};
      const tick = () => {{ const c = document.getElementById('nc-{u}'); log.push({{cards: c?.querySelector(':scope > .thread-cards')?.children.length || 0, cleared: !!document.querySelector('#nc-{t}:not(.gone)'), ...beside(n), ...track()}}); if (performance.now() - t0 < 3000) requestAnimationFrame(tick); }};
      requestAnimationFrame(tick); }}""")
    pg.keyboard.press("c")
    pg.wait_for_timeout(400)
    assert held, "the Clear never reached the server"
    at = pg.evaluate(f"() => ({{...({beside})(document.querySelector('.undo-note')), ...({FOOT_TRACK})()}})")
    assert at["shown"] and at["beside"] and at["hit"] and at["here"] == t and abs(at["right"]) <= 1.5, f"Undo isn't beside Actions under the column you cleared, taking a click, before the server answered: {at}"
    held[0].continue_(); pg.unroute("**/acts/clear")
    until(lambda: not pg.evaluate(f"!!document.getElementById('nc-{t}')"), "the thread is still on the board")
    assert on_board(port, t, "cleared"), "the cleared filter doesn't show it"
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == u, "the board didn't land on the column beside the cleared one")
    until(lambda: pg.evaluate("window.__frames.length > 1 && !document.querySelector('#niri-cols > .niri-col.gone')"), "the cleared column's ghost never left")
    pg.wait_for_timeout(600)
    frames = pg.evaluate("window.__frames")
    seen = frames[next(i for i, f in enumerate(frames) if f["shown"]):]
    assert all(f["cards"] for f in frames), f"the column landed on was drawn empty for {sum(1 for f in frames if not f['cards'])} of {len(frames)} frames"
    off = [(f["cleared"], f["here"], f["right"] and round(f["right"])) for f in seen if not (f["shown"] and f["beside"] and f["here"] == (t if f["cleared"] else u) and abs(f["right"]) <= 1.5)]
    assert not off, f"Undo and Actions weren't under the column cleared, then the one landed on, in {len(off)} of {len(seen)} frames (cleared, under, px off): {off[:5]}"
    note = pg.evaluate("() => { const n = document.querySelector('.undo-note'); return {what: n.querySelector('.what')?.textContent, act: n.querySelector('button')?.textContent}; }")
    assert note["what"] == f"Cleared #{t}." and note["act"] == "Undo", f"the footer didn't say what was cleared, with Undo: {note}"
    pg.click(".undo-note button")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == t, "Undo didn't bring the thread back and go to it")
    assert not on_board(port, t, "cleared"), "the thread is still cleared after Undo"
    pg.close()


# Where the footer's items stand against the column you're on: the left edge
# of where you are and the right edge of Actions, less the edges of that
# column's cards. Its place in the row is from offsetLeft, which leaves out a
# glide, so a column gliding into place after a redraw counts where it is
# going (n3 #5437).
FOOT_TRACK = """() => { const f = document.getElementById('niri-foot'), c = document.querySelector('#niri-cols > .niri-col.here');
  if (!c) return {here: null, x: null, left: null, right: null};
  const cs = getComputedStyle(c), row = c.parentElement, l = row.getBoundingClientRect().left + row.clientLeft + c.offsetLeft - row.scrollLeft, p = f.querySelector('.nf-place').getBoundingClientRect(), m = f.querySelector('.nf-menu').getBoundingClientRect();
  return {here: c.dataset.thread, x: Math.round(c.getBoundingClientRect().left), left: p.left - l - parseFloat(cs.paddingLeft), right: l + c.offsetWidth - parseFloat(cs.paddingRight) - m.right}; }"""


def footer_here(b, port):
    # Under the column you're on, the footer has where you are at the left
    # edge of its cards and Actions at their right edge, and they move with
    # it every frame as H and L slide the row (n3 #5437).
    ts = [request(port, f"a column the footer follows {i}") for i in range(4)]
    for t in ts: respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{ts[1]}")
    pg.evaluate(f"""() => {{ const log = window.__frames = [], t0 = performance.now(), track = {FOOT_TRACK};
      const tick = () => {{ log.push(track()); if (performance.now() - t0 < 2600) requestAnimationFrame(tick); }}; requestAnimationFrame(tick); }}""")
    for k in "lhh": pg.keyboard.press(k); pg.wait_for_timeout(700)
    pg.wait_for_timeout(600)
    frames = pg.evaluate("window.__frames")
    assert len({f["here"] for f in frames}) >= 3 and len({(f["here"], f["x"]) for f in frames}) > 6, f"the row didn't slide under the footer: {[(f['here'], f['x']) for f in frames][::10]}"
    off = [(f["here"], f["x"], f["left"] and round(f["left"]), f["right"] and round(f["right"])) for f in frames if f["here"] is None or abs(f["left"]) > 1.5 or abs(f["right"]) > 1.5]
    assert not off, f"the footer's items left the column you're on in {len(off)} of {len(frames)} frames (column, its left, px off at left and right): {off[:5]}"
    # A stack with a long name, cleared: its name gives up its room first,
    # so where you are, Undo and Actions stay whole, within the column.
    name = "A stack whose name runs on " + "and on " * 14 + "past the column"
    t = request(port, "a thread in the stack with a long name")
    s = stack(port, name, task=t)
    respond(port, t, {"text": "Done.", "status": "done"})
    until(lambda: on_board(port, t, f"s{s}"), "the thread isn't in its stack")
    pg.close(); pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("c")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == f"s{s}", "clearing the thread didn't land on its stack")
    pg.wait_for_timeout(400); pg.keyboard.press("c")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") not in (f"s{s}", None), "clearing the stack didn't land on another column")
    pg.wait_for_timeout(800)
    fit = pg.evaluate("""() => { const f = document.getElementById('niri-foot'), c = document.querySelector('#niri-cols > .niri-col.here'), r = c.getBoundingClientRect(), cs = getComputedStyle(c), l = r.left + parseFloat(cs.paddingLeft), rr = r.right - parseFloat(cs.paddingRight);
      const el = (q) => f.querySelector(q), cut = (q) => el(q).scrollWidth > el(q).clientWidth + 1, box = (q) => el(q).getBoundingClientRect();
      return {what: el('.undo-note .what').textContent, shown: !el('.undo-note').hidden, cut: cut('.undo-note .what'), placeCut: cut('.nf-place'),
        within: ['.nf-place', '.undo-note .what', '.undo-note .act', '.nf-menu'].every((q) => box(q).width > 0 && box(q).left >= l - 1 && box(q).right <= rr + 1)}; }""")
    assert fit["shown"] and name in fit["what"], f"the footer didn't name the stack cleared: {fit}"
    assert fit["cut"] and not fit["placeCut"] and fit["within"], f"a long name cleared didn't give up its room first, with where you are, Undo and Actions whole within the column: {fit}"
    pg.close()


# Where the footer's items sit against one column's width centred under the
# column you're on: px off at the left and at the right, both 0 when they
# line up with the cards of a column of the row's width (n3 #5589).
FOOT_ONE = """() => { const f = document.getElementById('niri-foot'), c = document.querySelector('#niri-cols > .niri-col.here');
  if (!c) return {here: null, wide: null, left: null, right: null};
  const cs = getComputedStyle(c), row = c.parentElement, one = parseFloat(getComputedStyle(row).gridAutoColumns), l = row.getBoundingClientRect().left + row.clientLeft + c.offsetLeft - row.scrollLeft, mid = l + c.offsetWidth / 2, p = f.querySelector('.nf-place').getBoundingClientRect(), m = f.querySelector('.nf-menu').getBoundingClientRect();
  return {here: c.dataset.thread, wide: c.offsetWidth > one * 1.5, left: p.left - (mid - one / 2 + parseFloat(cs.paddingLeft)), right: mid + one / 2 - parseFloat(cs.paddingRight) - m.right}; }"""


def footer_wide(b, port):
    # Under a double-width column, the footer's items stay one column wide,
    # centred under it, and stay so in every frame as a Clear glides the
    # wide column into the cleared one's place (n3 #5589).
    ts = [request(port, f"a column for the wide footer {i}") for i in range(3)]
    for t in ts: respond(port, t, {"text": "Done.", "status": "done"})
    here = lambda: pg.evaluate("document.querySelector('#niri-cols > .niri-col.here')?.dataset.thread")
    row = lambda: pg.evaluate("[...document.querySelectorAll('#niri-cols > .niri-col:not(.gone)')].map((c) => c.dataset.thread)")
    pg = page(b, port, f"#col-{ts[0]}")
    order = [t for t in row() if t in ts]
    first, w = order[0], order[1]
    pg.close(); pg = page(b, port, f"#col-{w}")
    pg.keyboard.press("d")
    until(lambda: pg.evaluate(FOOT_ONE)["wide"], "D didn't double the column you're on")
    pg.wait_for_timeout(600)
    at = pg.evaluate(FOOT_ONE)
    assert abs(at["left"]) <= 1.5 and abs(at["right"]) <= 1.5, f"under a double-width column, the footer's items aren't one column wide and centred under it (px off at left and right): {at}"
    pg.keyboard.press("h")
    until(lambda: here() == first, "H didn't move to the column before the wide one")
    pg.wait_for_timeout(700)
    pg.evaluate(f"""() => {{ const log = window.__frames = [], track = {FOOT_ONE};
      const tick = () => {{ log.push(track()); if (!window.__stop) requestAnimationFrame(tick); }}; requestAnimationFrame(tick); }}""")
    pg.keyboard.press("c")
    until(lambda: here() == w and first not in row(), "the Clear didn't land on the wide column")
    pg.wait_for_timeout(1200)
    pg.evaluate("window.__stop = true")
    frames = [f for f in pg.evaluate("window.__frames") if f["here"] == w]
    assert frames, "no frame had the wide column as the one you're on"
    off = [(round(f["left"]), round(f["right"])) for f in frames if abs(f["left"]) > 1.5 or abs(f["right"]) > 1.5]
    assert not off, f"as the wide column glided into place, the footer's items left one column centred under it in {len(off)} of {len(frames)} frames (px off at left and right): {off[:5]}"
    pg.close()


def clear_any(b, port):
    steps = {"text": "Working.", "status": "in-flight", "steps": [{"label": "Work", "done": False}]}
    t, u = request(port, "a task the clanker is working on"), request(port, "another the clanker is working on")
    respond(port, t, steps); respond(port, u, steps)
    pg = page(b, port, f"#col-{t}")
    menu_click(pg, "Clear thread")
    until(lambda: on_board(port, t, "cleared"), "Clear thread didn't clear the waiting thread")
    pg.close()
    pg = page(b, port, f"#col-{u}")
    pg.keyboard.press("c")
    until(lambda: not pg.evaluate(f"!!document.getElementById('nc-{u}')"), "C left the waiting thread on the board")
    assert on_board(port, u, "cleared"), "the cleared filter doesn't show it"
    pg.close()


def clear_settled(b, port):
    asks = lambda t: [c for c in cards(port) if c["text"] == "Clear if settled." and str(c.get("re")) == t]
    root = lambda t: next(c for c in cards(port) if str(c["id"]) == t)
    t = request(port, "a task to clear once settled")
    respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    labels = pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].map((e) => e.textContent.trim())")
    assert not [l for l in labels if l.startswith("Clear if settled")], f"the menu still has a separate Clear if settled: {labels}"
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    pg.keyboard.press("c")
    until(lambda: asks(t), "C cleared the thread but filed no Clear if settled. for the clanker")
    assert root(t)["cleared"], "the follow-up brought the cleared thread back"
    assert len(asks(t)) == 1, f"one Clear filed {len(asks(t))} follow-ups"
    pg.close()
    # the clanker's settled card leaves the thread cleared
    respond(port, t, {"text": "Settled.", "status": "settled"})
    assert root(t)["cleared"], "the settled card brought the thread back"
    # a clear of a thread already settled, as the clanker makes after settling
    # one it was asked in words to clear, and a Bring back, file nothing
    u = request(port, "a task the clanker settled")
    respond(port, u, {"text": "Settled.", "status": "settled"})
    http(port, f"/clear/{u}", {})
    until(lambda: root(u)["cleared"], "the clear didn't clear the settled thread")
    assert not asks(u), "a clear of a settled thread asked the clanker to settle it again"
    http(port, f"/clear/{t}?undo=1", {})
    until(lambda: not root(t)["cleared"], "Bring back didn't bring the thread back")
    assert len(asks(t)) == 1, "Bring back filed a follow-up"


def clear_doc(b, port):
    t = request(port, "a thread in a stack, to clear")
    s = stack(port, "Clear lands here", task=t)
    respond(port, t, {"text": "Done.", "status": "done"})
    until(lambda: on_board(port, t, f"s{s}"), "the thread isn't in its stack")
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("c")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == f"s{s}", "clearing the thread didn't land on its stack")
    pg.close()
    # the same from Clear thread in the Actions menu
    u = request(port, "another thread in the stack, to clear")
    http(port, f"/tasks/{u}", {"stack": int(s)})
    respond(port, u, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{u}")
    menu_click(pg, "Clear thread")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == f"s{s}", "Clear thread in the menu didn't land on its stack")
    pg.close()


def keys_two(b, port):
    request(port, "a thread to show the keys over")
    cols = "(() => { const k = document.getElementById('niri-keys'), rows = [...k.querySelectorAll('tr')]; const xs = [...new Set(rows.map(t => Math.round(t.getBoundingClientRect().left)))]; return {n: xs.length, second: rows[1].getBoundingClientRect().left === rows[0].getBoundingClientRect().left} })()"
    for w, n in [(1300, 2), (500, 1)]:
        pg = page(b, port); pg.set_viewport_size({"width": w, "height": 800}); pg.wait_for_timeout(300)
        pg.keyboard.press("?"); pg.wait_for_timeout(300)
        r = pg.evaluate(cols)
        assert r["n"] == n, f"at {w} wide the keys showed in {r['n']} columns, not {n}"
        assert r["second"], "the second key isn't under the first"
        pg.close()


def mode_tabs(b, port):
    # A tab behind this one still sees the system as it was last evening: a
    # hidden page that sees dark, beside one in view that sees light (n3 #9772).
    c = b.new_context(color_scheme="light")
    old = c.new_page(); old.emulate_media(color_scheme="dark")
    old.add_init_script("Object.defineProperty(document, 'hidden', {get: () => !window.inView})")
    pg = c.new_page()
    for x in (old, pg):
        x.goto(f"http://127.0.0.1:{port}/"); x.wait_for_selector("#mode")
    dark = lambda x: x.evaluate("document.documentElement.classList.contains('dark')")
    pg.click("#mode"); pg.wait_for_timeout(500)
    assert dark(pg), "a tab behind, still dark from last evening, took back the switch to dark"
    # in view again, that tab learns it is light: the choice holds there too
    old.evaluate("window.inView = true"); old.emulate_media(color_scheme="light"); old.wait_for_timeout(500)
    assert dark(pg) and dark(old), "a tab shown again after the system changed dropped the switch"
    # the system really switches: the choice is over, in both
    for x in (pg, old): x.emulate_media(color_scheme="dark"); x.wait_for_timeout(300)
    for x in (pg, old): x.emulate_media(color_scheme="light"); x.wait_for_timeout(300)
    assert not dark(pg) and not dark(old), "the switch outlived the system's own"
    c.close()


def code_colours(b, port):
    for scheme in ["light", "dark"]:
        pg = b.new_page(color_scheme=scheme)
        pg.goto(f"http://127.0.0.1:{port}/design/markdown"); pg.wait_for_selector("pre code.language-js", timeout=15000)
        c = pg.evaluate("""() => { const of = (t) => [...document.querySelectorAll('pre code.language-js span')].find((s) => s.textContent === t), col = (e) => e && getComputedStyle(e).color;
          return {plain: col(document.querySelector('pre code.language-js')), keyword: col(of('const')), string: col(of("'center'")), number: col(of('3'))}; }""")
        assert len({c["plain"], c["keyword"], c["string"], c["number"]}) == 4, f"in {scheme} the code's colours were {c}"
        pg.close()


def stack_projected(b, port):
    # a projected stack draws two others compared, and an edit in either
    # redraws it on an open page (n3 #2669)
    a, z = stack(port, "Projected source"), stack(port, "Projected rewrite")
    p = json.loads(http(port, "/stacks", {"name": "Projected rewrite against source", "clips": [], "of": {"diff": [int(a), int(z)]}}))["id"]
    pg = page(b, port, f"?f=s{p}#col-s{p}")
    col = f"#nc-s{p}"
    pg.wait_for_selector(f"{col} .stack-clips.stack-diff > .clip-diff[data-change=changed] > .doc-card", timeout=15000)
    head = pg.inner_text(f"{col} .stack-head")
    assert "Projected rewrite against Projected source" in head, f"its head doesn't name both stacks: {head!r}"
    x = next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == z)["clips"][0]
    http(port, f"/clips/{x}", {"clip_text": "## Projected rewrite 0\n\nA line put in by an edit.", "quiet": True})
    until(lambda: "A line put in by an edit" in pg.inner_text(col), "an edit in a source didn't redraw the projected stack", timeout=15)
    pg.close()


def telemetry_beat(b, port):
    # follow the fresh store's socket while a page beats
    sock = os.path.join(STORES[port], "sock")
    follow = subprocess.Popen(["curl", "-sN", "--max-time", "12", "--unix-socket", sock, "http://l/?follow=true&new=true"], stdout=subprocess.PIPE, text=True)
    time.sleep(0.5)
    request(port, "a column to move to")
    # a width of its own tells its beats from the last of a page an earlier check closed
    pg = b.new_page(viewport={"width": 1234, "height": 800})
    pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_function(STILL, timeout=15000)
    pg.keyboard.press("l"); pg.wait_for_timeout(200); pg.keyboard.press("h")
    out = follow.communicate()[0]
    pg.close()
    frames = [json.loads(l) for l in out.splitlines() if l.strip().startswith("{")]
    tel = [f for f in frames if f.get("topic") == "n3.telemetry" and f["meta"].get("w") == 1234]
    assert tel, "no n3.telemetry frame came while the page beat"
    m = tel[-1]["meta"]
    assert m.get("w", 0) > 0 and "cols" in m and "nodes" in m, f"the telemetry lacks the page's size or counts: {m}"
    assert any(n["key"] in "hl" for t in tel for n in t["meta"].get("nav", [])), f"no H or L timing came through: {[t['meta'].get('nav') for t in tel]}"
    steps = [n.get("steps") for t in tel for n in t["meta"].get("nav", []) if n.get("steps")]
    assert steps and all(k in steps[0] for k in ["mark", "tabs", "spot", "count", "layout", "slide"]), f"no step timings came through: {steps}"
    assert all(t.get("ttl") != "ephemeral" for t in tel), "a telemetry frame isn't kept"
    load = [t["meta"]["load"] for t in tel if t["meta"].get("load")]
    assert len(load) == 1 and load[0].get("html", 0) > 0 and "bytes" in load[0] and load[0].get("ms", 0) > 0, f"the page's load came {len(load)} times, or without its sizes and time: {load}"
    quiet = [t["meta"] for t in tel if not t["meta"].get("nav") and t["meta"].get("gap", 0) <= 100 and not t["meta"].get("load")]
    assert not quiet, f"a beat with nothing to measure was kept: {quiet}"
    try:
        http(port, "/heartbeat", {"n": "x"})
    except urllib.error.HTTPError as e:
        raise AssertionError(f"a heartbeat with no telemetry answered {e.code}")


def media_vendored(b, port):
    pg = b.new_page()
    pg.goto(f"http://127.0.0.1:{port}/design/")
    ok = pg.evaluate("import('/static/media-chrome.js').then(() => ['media-controller', 'media-play-button', 'media-time-range', 'media-time-display', 'media-fullscreen-button'].every(t => customElements.get(t)))")
    pg.close()
    assert ok, "/static/media-chrome.js didn't define the player's tags"


def experiment_page(b, port):
    request(port, "a column for the experiment to show")
    ids = [f[:-3] for f in os.listdir(os.path.join(N3, "experiments")) if f.endswith(".nu")]
    assert ids, "there is no experiment to open"
    pg = b.new_page()
    pg.goto(f"http://127.0.0.1:{port}/experiments/{ids[0]}"); pg.wait_for_selector("#niri-cols > .niri-col", timeout=15000)
    pg.close()
    try:
        http(port, "/experiments/0000000000000000000000000"); raise AssertionError("an experiment with no file was served")
    except urllib.error.HTTPError as e:
        assert e.code == 404, f"an experiment with no file answered {e.code}"


def scroll_rules(b, port):
    # Your place in a column, and the rules that keep you there (n3 #5276).
    # Place: the picked card when it's on screen above the column's foot,
    # the foot when you're at it, otherwise the card at the top of the view.
    # Keep: D, the window resizing, a card above growing, the row reordering
    # and the menu closing leave your place where it was on screen. Uncover:
    # the menu opening over your place scrolls just enough to show it above
    # the menu. Follow: a new card shows only at the foot.
    # Pick: J or K to a card not all in view brings its top to the top of
    # the view (n3 #3566); a click or a link scrolls as little as it takes to
    # show it. Return: a column drawn again opens where you left it. Each
    # interaction is driven in turn, and every broken one is named.
    t = request(port, "a column whose place is kept")
    ids = [respond(port, t, {"text": f"Card {i}. " + "A line to fill the column. " * 30, "status": "done"}) for i in range(8)]
    for i in range(10): request(port, f"a newer thread, {i + 1} of 10")
    clips = [json.loads(http(port, "/clips", {"text": f"## Document {i}\n\n" + "A line of the document. " * 40}))["id"] for i in range(8)]
    d = json.loads(http(port, "/stacks", {"name": "A stack that moves", "clips": clips}))["id"]
    pg = page(b, port, f"#col-{t}")
    S = f"#nc-{t} > .thread-cards"
    at = lambda k, sel=S: pg.evaluate("""([sel, id]) => { const s = document.querySelector(sel), k = document.getElementById('c-' + id), v = s.getBoundingClientRect(), r = k.getBoundingClientRect();
      return {top: r.top - v.top, room: v.bottom - r.bottom, foot: s.scrollHeight - s.clientHeight - s.scrollTop, y: s.scrollTop}; }""", [sel, k])
    foot = lambda sel=S: pg.evaluate("(sel) => { const s = document.querySelector(sel); return s.scrollHeight - s.clientHeight - s.scrollTop; }", sel)
    def put(k, y, sel=S):
        pg.evaluate("([sel, id, y]) => { const s = document.querySelector(sel), k = document.getElementById('c-' + id); s.scrollTop += k.getBoundingClientRect().top - s.getBoundingClientRect().top - y; }", [sel, k, y])
        pg.wait_for_timeout(300)
    def pick(k, y):
        put(k, y); pg.click(f"#c-{k} .card-head .who"); pg.wait_for_timeout(300)
    def to_foot():
        pg.evaluate("(sel) => { const s = document.querySelector(sel); s.scrollTop = s.scrollHeight; }", S); pg.wait_for_timeout(300)
        k = pg.evaluate(f"[...document.querySelectorAll('#nc-{t} > .thread-cards > .card')].at(-1).id"); pg.click(f"#{k} .card-head .who"); pg.wait_for_timeout(300)
    def link(p):
        pg.evaluate("(p) => { const a = document.createElement('a'); a.href = p; document.body.append(a); a.click(); a.remove(); }", p)
    width = lambda: pg.evaluate(f"document.getElementById('nc-{t}').getBoundingClientRect().width")
    menu = lambda k: pg.evaluate("""(id) => { const m = document.getElementById('niri-menu'), k = id && document.getElementById('c-' + id), s = document.querySelector('.niri-col.here > :is(.stack-clips, .thread-cards)');
      const last = [...s.children].filter((x) => x.offsetHeight).at(-1);
      return {open: !m.hidden, gap: m.getBoundingClientRect().top - (k || last).getBoundingClientRect().bottom, want: k ? parseFloat(getComputedStyle(k).marginTop) : 0, foot: s.scrollHeight - s.clientHeight - s.scrollTop, y: s.scrollTop}; }""", k)
    def shut():
        if pg.evaluate("(() => { const m = document.getElementById('niri-menu'); return !!m && !m.hidden; })()"): pg.keyboard.press("Escape"); pg.wait_for_timeout(500)
    bad = []
    def row(name, f):
        try: f()
        except Exception as e: bad.append(f"{name}: {e}")
        shut()

    def d_keys():
        one = width()
        to_foot()
        for n in (2, 1):
            pg.keyboard.press("d")
            until(lambda: width() > one * 1.9 if n == 2 else abs(width() - one) < 2, "D didn't change the column's width")
            pg.wait_for_timeout(300)
            assert foot() <= 1, f"at the foot, D left the foot by {round(foot())} px"
        pick(ids[3], 150); was = at(ids[3])["top"]
        for n in (2, 1):
            pg.keyboard.press("d")
            until(lambda: width() > one * 1.9 if n == 2 else abs(width() - one) < 2, "D didn't change the column's width")
            pg.wait_for_timeout(300)
            now = at(ids[3])["top"]
            assert abs(now - was) <= 1, f"D moved the picked card from {round(was)} to {round(now)} px below the column's top"
    row("D (Keep)", d_keys)

    def menu_foot():
        to_foot()
        pg.keyboard.press("ControlOrMeta+u")
        until(lambda: (lambda r: r["open"] and r["foot"] < 2 and 0 <= r["gap"] < 30)(menu(None)), f"the menu opened over the foot and the foot didn't stay just above it: {menu(None)}")
        respond(port, t, {"text": "A card that arrives while the menu is open.", "status": "done"})
        until(lambda: pg.evaluate("document.querySelector('.niri-col.here').textContent.includes('arrives while the menu is open')"), "the new card didn't reach the column")
        until(lambda: (lambda r: r["open"] and r["foot"] < 2 and 0 <= r["gap"] < 30)(menu(None)), f"a card that arrived at the foot with the menu open went under it: {menu(None)}")
        pg.keyboard.press("Escape")
        until(lambda: (lambda r: not r["open"] and r["foot"] < 2)(menu(None)), f"the menu closed and the column left its foot: {menu(None)}")
    row("menu over the foot (Uncover, Follow, Keep)", menu_foot)

    def menu_card():
        k = ids[2]
        pg.evaluate("([sel, id]) => { const s = document.querySelector(sel), k = document.getElementById('c-' + id); s.scrollTop += k.getBoundingClientRect().top - s.getBoundingClientRect().top - 100; }", [S, k]); pg.wait_for_timeout(300)
        pg.click(f"#c-{k} .card-head .who")
        pg.evaluate("([sel, id]) => { const s = document.querySelector(sel), k = document.getElementById('c-' + id); s.scrollTop += k.getBoundingClientRect().bottom - s.getBoundingClientRect().bottom + 40; }", [S, k]); pg.wait_for_timeout(300)
        pg.keyboard.press("ControlOrMeta+u")
        until(lambda: (lambda r: r["open"] and abs(r["gap"] - r["want"]) < 2)(menu(k)), f"the menu opened over the picked card, which isn't one gap above it: {menu(k)}")
        # the picked card's top in each frame drawn from before the close
        # until the frame after the menu is hidden and done sliding: how many
        # frames that is depends on the host, so the frames are only asked
        # to reach the menu at rest
        still = "(() => { const m = document.getElementById('niri-menu'); return !m.getAnimations().length; })()"
        until(lambda: pg.evaluate(still), "the menu over the picked card never finished sliding open")
        pg.evaluate(f"""() => {{ const k = document.getElementById('c-{k}'), m = document.getElementById('niri-menu'); window.K = []; window.Kdone = false;
          const f = () => {{ const rest = m.hidden && !m.getAnimations().length; window.K.push([k.getBoundingClientRect().top, rest]);
            if (rest && window.K.filter(([, r]) => r).length > 1) window.Kdone = true; else requestAnimationFrame(f); }}; requestAnimationFrame(f); }}""")
        pg.keyboard.press("ControlOrMeta+u")
        until(lambda: pg.evaluate("window.Kdone"), "the menu over the picked card never finished closing")
        K = [y for y, _ in pg.evaluate("window.K")]
        assert max(K) - min(K) < 1, f"the picked card moved as the menu closed, its top by frame: {[round(x) for x in K]}"
        pg.keyboard.press("ControlOrMeta+u")
        until(lambda: (lambda r: r["open"] and abs(r["gap"] - r["want"]) < 2)(menu(k)), f"opened again, the picked card isn't one gap above the menu: {menu(k)}")
        pg.evaluate("(sel) => document.querySelector(sel).scrollBy(0, 200)", S); pg.wait_for_timeout(300)
        pg.keyboard.type("zz")
        until(lambda: (lambda r: r["open"] and r["gap"] > 100)(menu(k)), f"after a scroll of your own, the menu shrinking moved the picked card: {menu(k)}")
        pg.keyboard.press("Escape"); pg.wait_for_timeout(500)
        pg.evaluate("(sel) => { document.querySelector(sel).scrollTop = 0; }", S); pg.wait_for_timeout(300)
        pg.click(f"#c-{t} .card-head .who"); pg.wait_for_timeout(300)
        pg.keyboard.press("ControlOrMeta+u")
        until(lambda: menu(t)["open"], "the menu didn't open")
        pg.wait_for_timeout(500)
        r = menu(t)
        assert r["y"] == 0 and r["gap"] > 0, f"the menu opened under a picked card it didn't cover, and the column moved: {r}"
    row("menu over a picked card (Uncover, Keep)", menu_card)

    def grows():
        pick(ids[5], 200); was = at(ids[5])["top"]
        http(port, f"/cards/{ids[4]}", {"text": "Card 4, grown. " + "A line to fill the column. " * 90})
        until(lambda: pg.evaluate(f"document.getElementById('c-{ids[4]}').textContent.includes('grown')"), "the card above didn't grow")
        pg.wait_for_timeout(500)
        now = at(ids[5])["top"]
        assert abs(now - was) <= 1, f"a card above grew and the picked card moved from {round(was)} to {round(now)} px below the column's top"
    row("a card above grows (Keep)", grows)

    def resize():
        to_foot()
        pg.set_viewport_size({"width": 1300, "height": 660}); pg.wait_for_timeout(500)
        assert foot() <= 1, f"at the foot, a shorter window left the foot by {round(foot())} px"
        pg.set_viewport_size({"width": 1300, "height": 800}); pg.wait_for_timeout(500)
        assert foot() <= 1, f"at the foot, a taller window left the foot by {round(foot())} px"
        pick(ids[3], 150); was = at(ids[3])["top"]
        pg.set_viewport_size({"width": 1300, "height": 660}); pg.wait_for_timeout(500)
        now = at(ids[3])["top"]
        pg.set_viewport_size({"width": 1300, "height": 800}); pg.wait_for_timeout(500)
        assert abs(now - was) <= 1, f"a shorter window moved the picked card from {round(was)} to {round(now)} px below the column's top"
    row("window resizes (Keep)", resize)

    def new_card():
        to_foot()
        respond(port, t, {"text": "A new card at the foot.", "status": "done"})
        until(lambda: pg.evaluate(f"document.getElementById('nc-{t}').textContent.includes('A new card at the foot')"), "the new card didn't reach the column")
        pg.wait_for_timeout(500)
        assert foot() <= 1, f"at the foot, a new card arrived out of view, {round(foot())} px below"
        pick(ids[3], 150); was = at(ids[3])["top"]
        respond(port, t, {"text": "A new card while you read higher up.", "status": "done"})
        until(lambda: pg.evaluate(f"document.getElementById('nc-{t}').textContent.includes('while you read higher up')"), "the new card didn't reach the column")
        pg.wait_for_timeout(500)
        now = at(ids[3])
        assert abs(now["top"] - was) <= 1 and now["foot"] > 1, f"a new card arrived while you read a picked card above the foot, and the column moved it from {round(was)} to {round(now['top'])} px"
    row("a new card arrives (Follow)", new_card)

    def picks():
        last = pg.evaluate(f"[...document.querySelectorAll('#nc-{t} > .thread-cards > .card')].at(-1).id.slice(2)")
        before = pg.evaluate(f"[...document.querySelectorAll('#nc-{t} > .thread-cards > .card')].at(-2).id.slice(2)")
        h = pg.evaluate("(sel) => document.querySelector(sel).clientHeight", S)
        put(before, 40)
        y = at(before)["y"]
        pg.click(f"#c-{before} .card-head .who"); pg.wait_for_timeout(300)
        assert abs(at(before)["y"] - y) <= 1, "clicking a card in view moved its column"
        if at(last)["room"] >= 0: put(last, h - 60)
        assert at(last)["room"] < 0, "the last card wasn't cut off to start with"
        pg.keyboard.press("j")
        until(lambda: at(last)["room"] >= -1, f"J didn't bring the cut-off last card into view: {at(last)}")
        pg.wait_for_timeout(600)
        r = at(last)
        assert r["foot"] <= 1 or r["top"] > -1 and r["top"] < 40, f"J to the last card stopped short of its top and of the column's foot: {r}"
        y = at(last)["y"]
        pg.keyboard.press("k"); pg.wait_for_timeout(600)
        if at(before)["top"] >= -1: assert abs(at(before)["y"] - y) <= 1, "K to a card already in view moved its column"
        put(ids[3], h - 60); pg.click(f"#c-{ids[2]}", position={"x": 5, "y": 5}, force=True); pg.wait_for_timeout(300)
        put(ids[3], h - 60); pg.keyboard.press("j"); pg.wait_for_timeout(900)
        r = at(ids[3])
        assert -1 < r["top"] < 40 and r["room"] > 40, f"J to a card cut off at the foot didn't bring its top to the top of the view: {r}"
        pg.evaluate("(sel) => { document.querySelector(sel).scrollTop = document.querySelector(sel).scrollHeight; }", S); pg.wait_for_timeout(300)
        link(f"/{t}/{ids[1]}")
        until(lambda: pg.evaluate(f"document.getElementById('c-{ids[1]}').classList.contains('picked')"), "a link to a card didn't pick it")
        pg.wait_for_timeout(800)
        r = at(ids[1])
        assert -1 <= r["top"] < 40, f"a link to a card above the view didn't bring it just into view: {r}"
    row("J, K, click, link (Pick)", picks)

    def back():
        pick(ids[3], 150); was = at(ids[3])["top"]
        far = pg.evaluate(f"(() => {{ const all = [...document.querySelectorAll('#niri-cols > .niri-col:not(.gone)')], i = all.findIndex((c) => c.dataset.thread === '{t}'); return (all[i + 7] || all[i - 7]).dataset.thread; }})()")
        link("/" + far.lstrip("s"))
        until(lambda: pg.evaluate(f"document.getElementById('nc-{t}').classList.contains('far')"), "the column wasn't drawn empty far down the row", timeout=10)
        link(f"/{t}")
        until(lambda: pg.evaluate(f"!!document.querySelector('#nc-{t} > .thread-cards #c-{ids[3]}')"), "the column wasn't drawn again", timeout=10)
        pg.wait_for_timeout(800)
        now = at(ids[3])["top"]
        assert abs(now - was) <= 1, f"drawn again, the column put the card you left {round(was)} px below its top at {round(now)}"
    row("column drawn again (Return)", back)

    def reorder():
        D = f"#nc-s{d} > .stack-clips"
        n = request(port, "a thread newer than the stack")
        until(lambda: pg.evaluate(f"!!document.querySelector('#nc-{n}') && !!document.querySelector('{D}')"), "the newer thread and the stack weren't drawn", timeout=10)
        # The page notes your place when the browser sends the scroll event,
        # a frame after the scroll. A redraw in that frame, as the newer
        # thread's can be, puts back the place noted before it, so the scroll
        # is set again until its event notes 300.
        until(lambda: pg.evaluate("""(sel) => new Promise((ok) => {
          const l = document.querySelector(sel);
          if (l.scrollTop === 300) return ok(true);
          l.addEventListener('scroll', () => requestAnimationFrame(() => ok(l.scrollTop === 300)), {once: true});
          setTimeout(() => ok(false), 1000);
          l.scrollTop = 300;
        })""", D), "the stack doesn't hold a scroll of 300", timeout=10)
        pg.wait_for_timeout(300)
        y = pg.evaluate(f"document.querySelector('{D}').scrollTop")
        assert abs(y - 300) <= 1, f"before its document changed, the stack's scroll went from 300 to {y}"
        http(port, f"/clips/{clips[-1]}", {"clip_text": "## Document 7\n\nIt changed.", "quiet": True})
        until(lambda: pg.evaluate(f"document.querySelector('{D}')?.textContent.includes('It changed')"), "the stack's document didn't change", timeout=10)
        until(lambda: pg.evaluate("document.querySelector('#niri-cols > .niri-col:not(.gone)')?.dataset.thread") == f"s{d}", "the stack with a changed document didn't move to the front", timeout=5)
        pg.wait_for_timeout(800)
        y = pg.evaluate(f"document.querySelector('{D}').scrollTop")
        assert abs(y - 300) <= 1, f"the stack moved to the front, and its scroll went from 300 to {y}"
    row("row reorders (Keep)", reorder)

    pg.close()
    assert not bad, "; ".join(bad)


def keys_tag(b, port):
    # T opens the Actions menu at Tag… for the column you're on, as picking
    # Tag… does, and a tag typed there and picked goes on it (n3 #5540).
    t = request(port, "a thread to tag by its key")
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("t")
    until(lambda: pg.evaluate("() => { const m = document.getElementById('niri-menu'), p = m.querySelector(':scope > p'); return !m.hidden && !p.hidden && p.textContent.trim(); }") == f"Tag thread #{t}", "T didn't open the menu at Tag… for the column you're on")
    assert pg.evaluate("() => document.activeElement === document.querySelector('#niri-menu input:not([type=hidden])')"), "T left the menu's box without the focus"
    # the menu's box is a box: each t typed in it is a letter, not the key
    pg.keyboard.type("contractt"); pg.wait_for_timeout(300)
    assert pg.evaluate("() => document.querySelector('#niri-menu input:not([type=hidden])').value") == "contractt", "a t typed in the menu's box didn't stay a letter"
    until(lambda: pg.evaluate("() => document.querySelector('#niri-menu .choice.picked')?.textContent.includes('contractt')"), "Tag… opened by T doesn't offer the tag typed")
    pg.keyboard.press("Enter")
    until(lambda: on_board(port, t, "contractt"), "the tag picked didn't go on the column")
    pg.close()


def keys_wide(b, port):
    # D doubles the width of the column you're on, it stays wide when
    # redrawn, and D again puts it back (n3 #1063). That your place holds
    # through both is scroll.rules'.
    t = request(port, "a column to widen")
    respond(port, t, {"text": "Card. " + "A line to fill the column. " * 30, "status": "done"})
    pg = page(b, port, f"#col-{t}")
    w = lambda: pg.evaluate(f"document.getElementById('nc-{t}').getBoundingClientRect().width")
    one = w()
    pg.keyboard.press("d")
    until(lambda: w() > one * 1.9, "D didn't double the column")
    respond(port, t, {"text": "A new card redraws the column.", "status": "done"})
    until(lambda: pg.evaluate(f"document.getElementById('nc-{t}').textContent.includes('redraws the column')"), "the column wasn't redrawn")
    assert w() > one * 1.9, "the redrawn column lost its width"
    pg.keyboard.press("d")
    until(lambda: abs(w() - one) < 2, "D again didn't put the width back")
    pg.close()


def keys_escape(b, port):
    # A key that opens the menu straight at a list, or the filter chip, is
    # undone by Escape; a list picked in the open menu steps back to the
    # menu's actions (n3 #5598).
    t = request(port, "a thread whose lists Escape closes")
    respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    hidden = lambda: pg.evaluate("document.getElementById('niri-menu').hidden")
    head = lambda: pg.evaluate("(() => { const p = document.querySelector('#niri-menu > p'); return !p || p.hidden ? '' : p.textContent.trim(); })()")
    # each key straight after the Escape before it, while the closed menu
    # still slides away: its box kept the focus till then, and took the key
    # as typing (n3 #5705)
    for k, says in (("s", "Stash or sleep thread"), ("t", "Tag thread"), ("r", "Recent"), ("/", "Find stack")):
        pg.keyboard.press(k)
        until(lambda: not hidden() and head().startswith(says), f"{k} didn't open its list: {head()!r}")
        pg.keyboard.press("Escape")
        until(hidden, f"Escape didn't close the menu {k} opened at {says}")
    pg.click("#filter-add")
    until(lambda: not hidden() and head().startswith("Filter"), f"the filter chip didn't open Filter…: {head()!r}")
    pg.keyboard.press("Escape")
    until(hidden, "Escape didn't close the Filter… the chip opened")
    pg.wait_for_timeout(300)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("tag"); rows_in(pg); pg.evaluate("(s) => [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s))?.click()", "Tag")
    until(lambda: head().startswith("Tag thread"), f"Tag… picked in the menu didn't open its list: {head()!r}")
    pg.keyboard.press("Escape")
    until(lambda: not hidden() and not head().startswith("Tag"), "Escape in a list picked in the menu didn't go back to its actions")
    pg.keyboard.press("Escape")
    until(hidden, "Escape on the menu's actions didn't close it")
    pg.close()


def find_mid(b, port):
    # / opens Find stack in the middle of the board, over a dimmed board, on
    # a wide window and a narrow one; a press on the dimmed board or Escape
    # closes it, and Cmd+U still opens at the column's foot (n3 #1668).
    t = request(port, "a thread to search from")
    respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    st = """(() => { const m = document.getElementById('niri-menu'), s = document.getElementById('niri-scrim'), r = m.getBoundingClientRect();
      return {open: !m.hidden, mid: m.classList.contains('mid'), slot: !!m.closest('.menu-slot'), scrim: !!s && !s.hidden && getComputedStyle(s).backgroundColor !== 'rgba(0, 0, 0, 0)',
              typing: document.activeElement === m.querySelector('input'), off: Math.abs(r.left - (innerWidth - r.right)), top: r.top / innerHeight, w: innerWidth}; })()"""
    shut = lambda: (lambda x: not x["open"] and not x["scrim"])(pg.evaluate(st))
    for w, h in ((1300, 800), (390, 844)):
        pg.set_viewport_size({"width": w, "height": h})
        pg.keyboard.press("/"); rows_in(pg)
        x = pg.evaluate(st)
        assert x["w"] == w and x["mid"] and not x["slot"] and x["scrim"] and x["typing"], f"/ didn't open Find stack in the middle over a dimmed board at {w}px: {x}"
        assert x["off"] <= 2 and x["top"] < 0.4, f"Find stack isn't centred in the top part of the board at {w}px: {x}"
        pg.mouse.click(4, h // 2)
        until(shut, f"a press on the dimmed board didn't close Find stack at {w}px")
        pg.keyboard.press("/"); rows_in(pg)
        pg.keyboard.press("Escape")
        until(shut, f"Escape didn't close Find stack at {w}px")
    pg.set_viewport_size({"width": 1300, "height": 800})
    # it slides down into place, as the Actions menu slides up
    pg.evaluate("""() => { const m = document.getElementById('niri-menu'); window.SL = null;
      m.addEventListener('transitionrun', (e) => { if (e.target === m && e.propertyName === 'translate') { const a = m.getAnimations().find((x) => x.transitionProperty === 'translate');
        window.SL = {ms: a.effect.getTiming().duration, from: a.effect.getKeyframes()[0].translate, typing: document.activeElement === m.querySelector('input:not([type=hidden])')}; } }); }""")
    pg.keyboard.press("/"); rows_in(pg)
    sl = until(lambda: pg.evaluate("window.SL"), "Find stack didn't slide down as it opened")
    up = pg.evaluate("""() => { const s = document.createElement('div'); s.className = 'menu-slot'; const m = document.createElement('div'); m.id = 'niri-menu'; s.append(m); document.body.append(s);
      const d = parseFloat(getComputedStyle(m).transitionDuration) * 1000; s.remove(); return d; }""")
    assert sl["ms"] == up and "-" in sl["from"] and sl["typing"], f"Find stack's slide isn't down, at the Actions menu's {up} ms, with the typing line in focus: {sl}"
    until(lambda: abs(pg.evaluate(st)["top"] - 0.2) < 0.01, "Find stack didn't settle in its place after its slide")
    pg.keyboard.press("Escape")
    until(shut, "Escape didn't close Find stack after its slide")
    # the typing line is whole from the start, with the server's rows held back
    pg.route("**/menu/**", lambda r: (time.sleep(0.6), r.continue_()))
    pg.keyboard.press("/")
    x = pg.evaluate("""(() => { const m = document.getElementById('niri-menu'), i = m.querySelector('input:not([type=hidden])'), r = m.getBoundingClientRect(), t = i.getBoundingClientRect();
      return {waiting: m.classList.contains('opening') && !m.querySelector('#menu-rows .choice'), menu: r.height, line: t.height, cut: t.bottom - r.bottom}; })()""")
    assert x["waiting"] and x["line"] > 0 and x["cut"] <= 1, f"Find stack cut its typing line short before its rows came: {x}"
    rows_in(pg); pg.keyboard.press("Escape")
    until(shut, "Escape didn't close Find stack after its rows came late")
    pg.unroute("**/menu/**")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    x = pg.evaluate(st)
    assert x["slot"] and not x["mid"] and not x["scrim"], f"Cmd+U didn't open the Actions menu at the column's foot: {x}"
    pg.close()


def menu_server(b, port):
    # The menu's rows are the server's (menu.nu), drawn once: Cmd+U starts
    # the slide at once, a sliver with no rows, and the rows finish it. With
    # the server slow, the sliver flashes after half a second, until they
    # come, and an Enter pressed meanwhile runs the row they light.
    t = request(port, "a thread whose menu the server draws")
    respond(port, t, {"text": "Done.", "status": "done"})
    # each frame from the key on: whether the menu is open, its height, its
    # flash and its rows' words; slow holds back each post of the menu
    watch = """(slow) => { const m = document.getElementById('niri-menu'); window.F = []; window.T0 = undefined; window.go = true;
      if (slow && !window.slowed) { window.slowed = true; const f0 = window.fetch; window.fetch = function (u) { const a = arguments, me = this; return String(u).includes('/menu/') ? new Promise((ok) => setTimeout(() => ok(f0.apply(me, a)), 1500)) : f0.apply(me, a); }; }
      const f = () => { if (window.T0 !== undefined) window.F.push({t: performance.now() - window.T0, open: !m.hidden, h: m.getBoundingClientRect().height, flash: getComputedStyle(m).animationName, rows: [...m.querySelectorAll('#menu-rows .choice')].map((e) => e.textContent).join('|')}); if (window.go) requestAnimationFrame(f); };
      requestAnimationFrame(f); if (!window.keyed) { window.keyed = true; document.addEventListener('keydown', (e) => { if (e.key === 'u' && (e.metaKey || e.ctrlKey)) window.T0 = performance.now(); }, true); } }"""
    drawn = lambda F: [r for i, r in enumerate(x["rows"] for x in F) if r and (i == 0 or r != F[i - 1]["rows"])]
    pg = page(b, port, f"#col-{t}")
    pg.evaluate(watch, False)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.wait_for_timeout(500)
    F = pg.evaluate("window.go = false, window.F")
    assert F and F[0]["open"] and F[0]["h"] > 0 and not F[0]["rows"], f"Cmd+U didn't start the menu's slide at once, before its rows: {F[:2]}"
    wait = [x["h"] for x in F if not x["rows"]]
    assert wait and max(wait) < F[-1]["h"], f"the menu didn't wait for its rows as a sliver: {max(wait or [0])} px, then {F[-1]['h']} px"
    assert len(drawn(F)) == 1 and "Stash thread" in drawn(F)[0], f"the menu didn't draw the server's rows once: {drawn(F)}"
    pg.keyboard.press("Escape"); until(lambda: pg.evaluate("document.getElementById('niri-menu').hidden"), "Escape didn't close the menu")
    pg.wait_for_timeout(300)
    pg.evaluate(watch, True)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.wait_for_timeout(300)
    F = pg.evaluate("window.go = false, window.F")
    early = [x for x in F if x["t"] < 400]
    slow = [x for x in F if 700 < x["t"] < 1400]
    assert early and all(x["open"] and x["h"] > 0 and not x["rows"] and x["flash"] == "none" for x in early), f"the sliver flashed, or wasn't there, before half a second: {early[:3]}"
    assert slow and all(not x["rows"] and x["flash"] == "busy-pulse" for x in slow), f"the sliver didn't flash while the server was slow: {slow[:3]}"
    assert F[-1]["rows"] and F[-1]["flash"] == "none", f"the menu still flashed once its rows came: {F[-1]}"
    assert len(drawn(F)) == 1, f"the slow menu drew its rows more than once: {drawn(F)}"
    pg.keyboard.press("Escape"); until(lambda: pg.evaluate("document.getElementById('niri-menu').hidden"), "Escape didn't close the slow menu")
    pg.wait_for_timeout(300)
    pg.keyboard.press("ControlOrMeta+u"); pg.keyboard.type("heron before the rows"); pg.keyboard.press("Enter")
    until(lambda: any(c["text"] == "heron before the rows" and str(c.get("re")) == t for c in cards(port)), "an Enter pressed before the slow menu's rows came didn't send the follow-up they lit")
    pg.close()


def keys_stash(b, port):
    # S opens a list with Stash first and picked, so S then Enter stashes a
    # stack or a thread; on a stack or a finished thread the Sleep times
    # follow Stash (n3 #5542).
    rows = "[...document.querySelectorAll('#niri-menu .choice')].map((e) => ({text: e.textContent.trim(), picked: e.classList.contains('picked')}))"
    s = stack(port, "S stashes this stack")
    until(lambda: on_board(port, f"s{s}"), "the stack isn't on the board")
    pg = page(b, port, f"#col-s{s}")
    pg.keyboard.press("s"); rows_in(pg)
    r = pg.evaluate(rows)
    assert r and r[0]["text"].startswith("Stash stack") and r[0]["picked"], f"S on a stack didn't open a list with Stash first and picked: {r}"
    assert len(r) > 1 and r[1]["text"].startswith("Sleep "), f"the Sleep times don't follow Stash on a stack: {r}"
    pg.keyboard.press("Enter")
    until(lambda: not on_board(port, f"s{s}"), "S then Enter didn't stash the stack")
    pg.close()
    # A stack sleeps until a thread finishes, as a thread does.
    s = stack(port, "this stack sleeps")
    w = request(port, "a thread the stack waits for")
    until(lambda: on_board(port, f"s{s}"), "the stack isn't on the board")
    http(port, "/acts/sleep", {"target": f"s{s}", "after": w})
    until(lambda: not on_board(port, f"s{s}"), "Sleep didn't take the stack off the board")
    respond(port, w, {"text": "Done.", "status": "done"})
    until(lambda: on_board(port, f"s{s}"), "the stack didn't wake when the thread it waited for finished")
    t = request(port, "a finished thread for S to stash")
    respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    hint = pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Stash thread'))?.querySelector('kbd')?.textContent")
    assert hint == "S", f"the Actions menu's Stash row doesn't show S: {hint!r}"
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    pg.keyboard.press("s"); rows_in(pg)
    r = pg.evaluate(rows)
    assert r and r[0]["text"].startswith("Stash thread") and r[0]["picked"], f"S on a finished thread didn't open a list with Stash first and picked: {r}"
    assert len(r) > 1 and r[1]["text"].startswith("Sleep "), f"the Sleep times don't follow Stash on a finished thread: {r}"
    pg.keyboard.press("Enter")
    until(lambda: not on_board(port, t), "S then Enter didn't stash the finished thread")
    pg.keyboard.press("?"); pg.wait_for_timeout(300)
    said = pg.evaluate("[...document.querySelectorAll('#niri-keys tr')].find((tr) => tr.querySelector('kbd')?.textContent === 'S')?.cells[0].textContent")
    assert said == "Stash, or sleep\u2026", f"the keys list names S {said!r}"
    said = pg.evaluate("[...document.querySelectorAll('#niri-keys tr')].find((tr) => tr.querySelector('kbd')?.textContent === '\u21e7S')?.cells[0].textContent")
    assert said == "Stash at once", f"the keys list names \u21e7S {said!r}"
    pg.close()
    # Shift S stashes at once, with no list (n3 #5570).
    s = stack(port, "Shift S stashes this stack")
    until(lambda: on_board(port, f"s{s}"), "the stack isn't on the board")
    pg = page(b, port, f"#col-s{s}")
    pg.keyboard.press("Shift+S"); pg.wait_for_timeout(400)
    assert pg.evaluate("document.querySelector('#niri-menu').hidden"), "Shift S opened a list"
    until(lambda: not on_board(port, f"s{s}"), "Shift S didn't stash the stack")
    pg.close()


def stream_short(b, port):
    for i in range(3): request(port, f"a thread with its own boxes {i}")
    pg = page(b, port)
    asked = []
    pg.on("request", lambda r: asked.append(r.url) if "/sse" in r.url else None)
    pg.wait_for_timeout(1500)
    pg.evaluate("() => { const el = document.querySelector('[data-init*=\"@get(\"]'); el.setAttribute('data-init', el.getAttribute('data-init')); }")
    until(lambda: (pg.wait_for_timeout(200), len(asked) > 0)[1], "the page didn't ask for its stream again")
    for u in asked:
        sent = urllib.parse.parse_qs(urllib.parse.urlparse(u).query).get("datastar", ["{}"])[0]
        assert json.loads(sent) == {}, f"the stream's address carries signals: {sent[:200]}"
    pg.close()


def stream_diag(b, port):
    request(port, "a thread on the board")
    log = os.path.join(LOCAL, "client.log")
    pg = page(b, port)
    pg.evaluate("() => new Promise((ok) => { const t = setInterval(() => { const d = window.n3Diag || []; if (d.some((x) => x.e.startsWith('stream answered 200'))) { clearInterval(t); ok(true); } }, 200); })")
    def logged():
        try: text = open(log).read()
        except FileNotFoundError: return False
        return "stream answered 200" in text and "stream open" in text
    until(logged, "the page's stream events aren't in local/client.log", timeout=15)
    pg.close()


def new_folds(b, port):
    # N opens the New box; a request sent there is the board's first column,
    # and the box folds once the board has it
    request(port, "a thread already on the board")
    pg = page(b, port)
    first = lambda: pg.evaluate("document.querySelector('#niri-cols > .niri-col:not(.gone) .card .text')?.textContent || ''")
    for i in range(4):
        text = f"a request sent from the New box {i} {time.time()}"
        pg.keyboard.press("n"); pg.wait_for_timeout(300)
        assert pg.evaluate("() => document.activeElement.closest('.request-area') !== null"), "N doesn't open the New box"
        pg.keyboard.type(text); pg.keyboard.press("Enter")
        until(lambda: any(c["text"] == text and not c.get("re") for c in cards(port)), f"request {i} from the New box wasn't stored")
        until(lambda: text in first(), f"request {i} from the New box isn't the board's first column")
        until(lambda: pg.evaluate("() => getComputedStyle(document.querySelector('.sf-row .request-area')).display === 'none'"), f"send {i} left the New box open")
    pg.close()


def tag_zoom(b, port):
    a, s, c = (request(port, f"a {k} task tagged contractz") for k in ("open", "stashed", "cleared"))
    for t in (a, s, c): http(port, "/tag", {"target": t, "tag": "contractz"})
    http(port, "/tag", {"target": s, "tag": "stashed"}); http(port, "/clear/" + c, {})
    until(lambda: not on_board(port, s) and not on_board(port, c), "the stashed and cleared threads are still on the usual board")
    def shows(pg, how):
        pg.wait_for_url(re.compile(r"[?&]f=.*contractz"), timeout=15000); pg.wait_for_selector(f"#nc-{a}", timeout=15000)
        f = urllib.parse.unquote(urllib.parse.urlparse(pg.url).query)
        assert sorted(f.removeprefix("f=").split(",")) == ["-cleared", "contractz"], f"{how} sets the filter {f}"
        # the board is redrawn over the page's stream, a moment after the address changes (n3 #4243)
        until(lambda: pg.locator(f"#nc-{s}").count() == 1, f"{how} doesn't show the stashed thread")
        assert pg.locator(f"#nc-{c}").count() == 0, f"{how} shows the cleared thread"
    pg = page(b, port)
    pg.click(f"#nc-{a} a.badge.tag[href*=contractz]"); shows(pg, "the tag's link")
    pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector(".niri-col", timeout=15000); pg.wait_for_timeout(1200)
    menu_click(pg, "Filter")
    pg.keyboard.type("contractz"); pg.wait_for_timeout(500)
    until(lambda: pg.evaluate("() => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Only tagged contractz')); if (r) r.click(); return !!r; }"), "the Filter menu has no Only tagged contractz: ")
    shows(pg, "Only tagged in the Filter menu")
    pg.close()


def stack(port, name, clips=1, task=None):
    ids = [json.loads(http(port, "/clips", {"text": f"## {name} {i}\n\n" + "A line of the document. " * 40}))["id"] for i in range(clips)]
    body = {"name": name, "clips": ids}
    if task: body["task"] = int(task)
    return str(json.loads(http(port, "/stacks", body))["id"])


def stack_diff(b, port):
    def clip(text): return json.loads(http(port, "/clips", {"text": text}))["id"]
    a = [clip("## Keys\n\nn3 keys each message by its name."), clip("## Open\n\nWhether plural forms get keys of their own.")]
    z = [clip("## Keys\n\nn3 keys each message by a stable id."), clip("## Plurals\n\nEach plural form is a message of its own.")]
    sa = json.loads(http(port, "/stacks", {"name": "Diff contract before", "clips": a}))["id"]
    sz = json.loads(http(port, "/stacks", {"name": "Diff contract after", "clips": z}))["id"]
    pg = b.new_page(viewport={"width": 1300, "height": 900})
    pg.goto(f"http://127.0.0.1:{port}/diff/{sa}/{sz}/")
    got = pg.evaluate("""() => [...document.querySelectorAll('.stack-diff .clip-diff')].map((c) => [c.dataset.change,
      [...c.querySelectorAll('.md del')].map((x) => x.textContent).join('|'), [...c.querySelectorAll('.md ins')].map((x) => x.textContent).join('|')])""")
    assert got == [["changed", "its name.", "a stable id."], ["removed", "", ""], ["added", "", ""]], got
    pg.close()


def focus_still(b, port):
    # The column you're on reaches down to the footer over the margin the
    # others keep, and takes it as room under its cards, so their box stays
    # the same size: a column scrolled to its end used to shift its cards by
    # that margin as the focus came and went (n3 #5710).
    ts = [request(port, f"yak contract: a long thread to move between {i} {time.time()}") for i in range(2)]
    for t in ts:
        for k in range(8): respond(port, t, {"text": f"Card {k}. " + "A card long enough to fill the column. " * 8, "status": "done"})
    pg = page(b, port, f"#col-{ts[0]}")
    tops = lambda: pg.evaluate("(ids) => Object.fromEntries(ids.map((t) => { const cs = document.querySelectorAll(`.niri-col[data-thread=\"${t}\"] .thread-cards > .card`); return [t, cs.length === 9 ? cs[8].getBoundingClientRect().top : null]; }))", ts)
    until(lambda: all(v is not None for v in tops().values()), "the threads' cards weren't drawn")
    assert pg.evaluate(f"(() => {{ const s = document.querySelector('.niri-col[data-thread=\"{ts[0]}\"] .thread-cards'); return s.scrollHeight > s.clientHeight; }})()"), "the thread doesn't fill its column"
    for key, on in (("h", ts[1]), ("l", ts[0])):
        before = tops()
        pg.keyboard.press(key)
        until(lambda: pg.evaluate(f"!!document.querySelector('.niri-col.here[data-thread=\"{on}\"]')"), f"{key} didn't move the focus to the next column")
        pg.wait_for_timeout(600)
        moved = {t: round(a - before[t], 1) for t, a in tops().items() if abs(a - before[t]) > 0.5}
        assert not moved, f"moving the focus with {key} moved the cards of {moved}"
    pg.close()


def focus_inplace(b, port):
    # a filter is a step in the page: its stream redraws the board around the
    # column you're on (n3 #4243)
    a, z = request(port, "a thread in the in-place stack"), request(port, "a thread outside the in-place stack")
    s = stack(port, "In-place focus stack", task=a)
    until(lambda: on_board(port, a, f"s{s}"), "the stack's thread isn't in its focus")
    pg = page(b, port, a)
    pg.evaluate("window.n3SamePage = true")
    shown = lambda: pg.evaluate("[...document.querySelectorAll('.niri-col:not(.gone)')].map((c) => c.dataset.thread)")
    here = lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread")
    pg.keyboard.press("F")
    until(lambda: z not in shown() and a in shown(), f"F didn't redraw the board as the stack's focus: {shown()}")
    assert f"s{s}" in urllib.parse.unquote(pg.url), f"the address didn't take the focus: {pg.url}"
    assert here() == a, f"the column you were on changed to {here()}"
    pg.keyboard.press("Escape")
    until(lambda: z in shown(), "Esc didn't bring back the threads outside the stack")
    assert here() == a, f"after Esc, the column you were on changed to {here()}"
    pg.go_back()
    until(lambda: z not in shown(), "Back didn't bring back the stack's focus")
    assert pg.evaluate("window.n3SamePage === true"), "a new page was loaded"
    pg.close()


def tabs_glide(b, port):
    # the tabs glide as the columns do (n3 #4340): each tab's animations are
    # noted as they start, as one that's over is gone by the time it's looked at
    a, z = request(port, "a thread in the gliding tabs' stack"), request(port, "a thread outside the gliding tabs' stack")
    s = stack(port, "Gliding tabs stack", task=a)
    until(lambda: on_board(port, a, f"s{s}"), "the stack's thread isn't in its focus")
    pg = page(b, port, a)
    pg.evaluate("""(() => { window.n3TabMoves = []; const animate = Element.prototype.animate;
      Element.prototype.animate = function (k, o) { if (this.classList?.contains('stack-tab')) n3TabMoves.push(this.classList.contains('gone') ? 'gone' : this.dataset.id); return animate.call(this, k, o); }; })()""")
    tabs = lambda: pg.evaluate("[...document.querySelectorAll('#stack-tabs .stack-tab[data-id]')].map((t) => t.dataset.id)")
    moves = lambda: pg.evaluate("n3TabMoves")
    until(lambda: z in tabs() and f"s{s}" in tabs(), f"the tabs didn't show the thread and the stack: {tabs()}")
    pg.keyboard.press("F")
    until(lambda: z not in tabs(), f"F didn't take the outside thread's tab away: {tabs()}")
    until(lambda: "gone" in moves(), f"the outside thread's tab didn't fade out where it was: {moves()}")
    pg.evaluate("n3TabMoves = []")
    pg.keyboard.press("Escape")
    until(lambda: z in tabs(), f"Esc didn't bring back the outside thread's tab: {tabs()}")
    until(lambda: z in moves(), f"the outside thread's tab didn't slide in as it came back: {moves()}")
    pg.close()


def tab_focus(b, port):
    t = request(port, "a thread in the tab's stack")
    s = stack(port, "Tab focus stack", task=t)
    pg = page(b, port)
    tab = f'#stack-tabs .stack-tab[data-id="s{s}"]'
    pg.click(tab, modifiers=["Shift"])
    pg.wait_for_url(re.compile(rf"[?&]f=.*s{s}"), timeout=15000)
    pg.wait_for_selector(tab + '[aria-pressed="true"]', timeout=15000)
    pg.click(tab, modifiers=["Shift"])
    pg.wait_for_url(lambda u: f"s{s}" not in u, timeout=15000)
    # a thread in no stack has a tab of its own: Shift-click shows it alone (n3 #2677)
    o, z = request(port, "a thread to focus alone"), request(port, "a thread focus hides")
    tab = f'#stack-tabs .stack-tab[data-id="{o}"]'
    # both tabs first: tabs are newest first, so the second thread's tab
    # arriving between the wait and the click moved this one under the
    # pointer, and a loaded machine timed the check out (n3 #5800)
    pg.wait_for_selector(tab, timeout=15000)
    pg.wait_for_selector(f'#stack-tabs .stack-tab[data-id="{z}"]', timeout=15000)
    pg.click(tab, modifiers=["Shift"])
    terms = lambda u: urllib.parse.unquote(urllib.parse.urlparse(u).query).removeprefix("f=").split(",")
    pg.wait_for_url(lambda u: o in terms(u), timeout=15000)
    pg.wait_for_selector(tab + '[aria-pressed="true"]', timeout=15000)
    shown = lambda: pg.evaluate("[...document.querySelectorAll('#niri-cols > .niri-col:not(.gone)')].map((c) => c.dataset.thread)")
    until(lambda: shown() == [o], f"the thread's focus shows {shown()}, not the thread alone")
    pg.click(tab, modifiers=["Shift"])
    pg.wait_for_url(lambda u: o not in terms(u), timeout=15000)
    until(lambda: z in shown(), "leaving the thread's focus didn't bring the board back")
    pg.close()


def takeout_menu(b, port):
    s = stack(port, "Take-out stack")
    t = request(port, "a task sent from the stack", page=f"/stacks/{s}/")
    until(lambda: on_board(port, t, f"s{s}"), "the thread sent from the stack isn't in it")
    pg = page(b, port, f"#col-{t}")
    menu_click(pg, "Take out of")
    until(lambda: not on_board(port, t, f"s{s}"), "the thread is still in the stack")
    assert on_board(port, t), "the thread left the board"
    pg.close()


def add_menu(b, port):
    s = stack(port, "Add-to stack")
    t = request(port, "a task to add to a stack")
    pg = page(b, port, f"#col-{t}")
    menu_click(pg, "Add to\u2026")
    pg.wait_for_timeout(500); pg.focus("#niri-menu input:not([type=hidden])"); pg.keyboard.type("add-to")
    until(lambda: pg.evaluate("(() => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Add to Add-to stack')); if (r) r.click(); return !!r; })()"), "no row for the stack")
    until(lambda: on_board(port, t, f"s{s}"), "the thread isn't in the stack")
    pg.close()
    # a picked document joins the stack picked, and stays in its own (n3 #2772)
    a = stack(port, "Document's own stack")
    x = next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == a)["clips"][0]
    pg = page(b, port, f"?f=s{a}#col-s{a}")
    pg.click(f"#c-{x} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Add to\u2026")
    pg.wait_for_timeout(500); pg.focus("#niri-menu input:not([type=hidden])"); pg.keyboard.type("add-to")
    until(lambda: pg.evaluate("(() => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Add to Add-to stack')); if (r) r.click(); return !!r; })()"), "no row for the stack, with a document picked")
    clips = lambda i: next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == i)["clips"]
    until(lambda: x in clips(s), f"the document isn't in the stack: {clips(s)}")
    assert x in clips(a), "the document left its own stack"
    pg.close()
    # a stack picked whole adds its documents to the end of the one picked, and keeps them (n3 #2949)
    w = stack(port, "Whole stack added", clips=2)
    ws = clips(w)
    pg = page(b, port, f"?f=s{w}#col-s{w}")
    pg.click(f"#c-{ws[0]} .card-head .who"); pg.wait_for_timeout(200); pg.keyboard.press("k")
    until(lambda: pg.query_selector(f"#nc-s{w} > .stack-head.picked"), "K from the first document didn't pick the stack whole")
    menu_click(pg, "Add to\u2026")
    pg.wait_for_timeout(500); pg.focus("#niri-menu input:not([type=hidden])"); pg.keyboard.type("add-to")
    until(lambda: pg.evaluate("(() => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Add to Add-to stack')); if (r) r.click(); return !!r; })()"), "no row for the stack, with a stack picked whole")
    until(lambda: clips(s)[-2:] == ws, f"the stack's documents aren't at the end of the other: {clips(s)}")
    assert clips(w) == ws, f"the stack added lost its documents: {clips(w)}"
    pg.close()


# Add to… with a thread's card picked puts the card itself in the stack,
# and the stack draws it (n3 #5123)
def doc_card(b, port):
    t = request(port, "a thread whose card a stack takes")
    r = respond(port, t, {"text": "The card a stack holds as well."})
    s = stack(port, "Card-holding stack")
    pg = page(b, port, f"#col-{t}")
    pg.click(f"#c-{r} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Add to\u2026")
    pg.wait_for_timeout(500); pg.focus("#niri-menu input:not([type=hidden])"); pg.keyboard.type("card-holding")
    until(lambda: pg.evaluate("(() => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Add to Card-holding stack')); if (r) r.click(); return !!r; })()"), "no row for the stack, with a card picked")
    clips = lambda i: next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == i)["clips"]
    until(lambda: int(r) in clips(s), f"the card isn't in the stack: {clips(s)}")
    re_of = next(c for c in cards(port) if str(c["id"]) == str(r)).get("re")
    assert str(re_of) == str(t), f"the card left its thread: re is {re_of}"
    pg.close()
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    until(lambda: pg.evaluate("(r) => !!document.querySelector(`#nc-s${r.s} #c-${r.r}`)?.textContent.includes('The card a stack holds as well.')", {"s": s, "r": r}), "the stack doesn't draw the card")
    assert not pg.query_selector(f"#nc-s{s} #c-{r} [data-edit-url]"), "the card has an edit button in the stack"
    assert pg.query_selector(f"#nc-s{s} #c-{r} a[href='/{t}']"), "the card in the stack doesn't link its thread"
    pg.close()


# Move to… sends what's picked to another stack, out of its own (n3 #2921)
def move_menu(b, port):
    def pick_row(pg, starts):
        until(lambda: pg.evaluate("(s) => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s)); if (r) r.click(); return !!r; }", starts), f"no row starting {starts!r}")
    re_of = lambda i: next(c for c in cards(port) if str(c["id"]) == str(i)).get("re")
    a = request(port, "a thread moved whole"); a2 = respond(port, a, {"text": "A card of the thread moved whole."})
    t = request(port, "the thread the cards move to")
    pg = page(b, port, f"#col-{a}")
    # K from the first card picks the thread whole
    pg.click(f"#c-{a} .card-head .who"); pg.wait_for_timeout(200); pg.keyboard.press("k")
    until(lambda: pg.query_selector(f"#nc-{a} > .stack-head.picked"), "K from the first card didn't pick the thread whole")
    menu_click(pg, "Move to"); pick_row(pg, f"Move to #{t}")
    until(lambda: re_of(a) == t and re_of(a2) == t, f"the thread's cards aren't in #{t}: {re_of(a)}, {re_of(a2)}")
    until(lambda: not pg.query_selector(f"#nc-{a}") and pg.query_selector(f"#nc-{t} #c-{a2}"), "the moved thread's column is still on the page, or its cards aren't in the other")
    r = respond(port, a, {"text": "A response sent to the moved thread."})
    until(lambda: re_of(r) == t, "a response sent to the moved thread didn't go to its new one")
    pg.close()
    c = request(port, "a thread one card leaves"); c2 = respond(port, c, {"text": "The card that moves alone."})
    pg = page(b, port, f"#col-{c}")
    pg.click(f"#c-{c2} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Move to"); pick_row(pg, f"Move to #{t}")
    until(lambda: re_of(c2) == t, "the picked card didn't move")
    assert re_of(c) == "" and on_board(port, c), "the thread the card left moved too"
    pg.close()
    s, d = stack(port, "Moved-from stack", clips=2), stack(port, "Moved-to stack")
    clips = lambda i: next(x for x in json.loads(http(port, "/stacks.json")) if str(x["id"]) == i)["clips"]
    x, y = clips(s)
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    pg.click(f"#c-{x} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Move to"); pg.wait_for_timeout(500); pick_row(pg, "Move to Moved-to stack")
    until(lambda: clips(d)[-1:] == [x] and clips(s) == [y], f"the document didn't move: {clips(s)}, {clips(d)}")
    pg.close()
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    pg.click(f"#c-{y} .card-head .who"); pg.wait_for_timeout(200); pg.keyboard.press("k")
    until(lambda: pg.query_selector(f"#nc-s{s} > .stack-head.picked"), "K from the first document didn't pick the stack whole")
    menu_click(pg, "Move to"); pg.wait_for_timeout(500); pick_row(pg, "Move to Moved-to stack")
    until(lambda: clips(d)[-2:] == [x, y] and clips(s) == [], f"the stack's documents didn't move: {clips(s)}, {clips(d)}")
    until(lambda: not on_board(port, f"s{s}"), "the emptied stack is still on the board")
    pg.close()


def paste_menu(b, port):
    t = request(port, "gnu contract: a thread to paste into")
    respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, t)
    shown = lambda: pg.evaluate("(() => { const a = document.querySelector('.sf-row .request-area'); return getComputedStyle(a).display !== 'none' && a.getBoundingClientRect().width > 200; })()")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.evaluate("""() => { const png = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='), c => c.charCodeAt(0)); const dt = new DataTransfer(); dt.items.add(new File([png], 'image.png', {type: 'image/png'})); document.querySelector('#niri-menu input:not([type=hidden])').dispatchEvent(new ClipboardEvent('paste', {clipboardData: dt, bubbles: true, cancelable: true})); }""")
    pg.wait_for_timeout(1500)
    assert not shown(), "the New box opened when the picture was pasted"
    text = f"a picture from the menu {time.time()}"
    pg.keyboard.type(text); pg.wait_for_timeout(300); pg.keyboard.press("Enter")
    sent = until(lambda: next((c for c in cards(port) if c["text"] == text), None), "nothing was sent")
    assert sent.get("images"), "the picture didn't go with it"
    pg.wait_for_timeout(1000)
    assert not shown(), "the New box opened after sending"
    pg.close()


PASTE_PNG = """() => { const png = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='), c => c.charCodeAt(0)); const dt = new DataTransfer(); dt.items.add(new File([png], 'image.png', {type: 'image/png'})); document.querySelector('#niri-menu input:not([type=hidden])').dispatchEvent(new ClipboardEvent('paste', {clipboardData: dt, bubbles: true, cancelable: true})); }"""


def box_one(b, port):
    # The Actions menu is the board's one box for its columns (n3 #2825): no
    # column holds a box or signals of its own, and what the menu sends
    # posts to the column's own address, with the pictures pasted on that
    # column, which wait with its draft until sent.
    a = request(port, "box contract: a finished thread")
    respond(port, a, {"text": "Done.", "status": "done"})
    q = request(port, "box contract: a thread asking")
    k = respond(port, q, {"text": "Which one?", "choices": ["Left", "Right"]})
    pg = page(b, port, a)
    assert pg.evaluate("document.querySelectorAll('.niri-col form.send-box, .niri-col .followup-box').length") == 0, "a column still holds a box of its own"
    pg.evaluate("() => { const d = document.createElement('pre'); d.id = 'sigs'; d.setAttribute('data-json-signals', ''); d.hidden = true; document.body.append(d); }"); pg.wait_for_timeout(500)
    own = [x for x in json.loads(pg.evaluate("document.getElementById('sigs').textContent")) if re.match(r"(fu|ans|pick)\d", x)]
    assert not own, f"the page still has signals for columns' boxes: {own[:6]}"
    posts = []
    pg.on("request", lambda r: posts.append((r.url, r.post_data)) if r.method == "POST" and re.search(r"/(followup|answer)/", r.url) else None)
    here = lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread")
    chips = lambda: pg.evaluate("document.querySelectorAll('#niri-menu .send-chips .chip').length")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.evaluate(PASTE_PNG)
    until(lambda: chips() == 1 and pg.evaluate("!document.querySelector('#niri-menu .send-chips .chip.uploading')"), "the pasted picture didn't show in the menu")
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    until(lambda: pg.evaluate(f"!!document.querySelector('.stack-tab[data-id=\"{a}\"][data-draft]')"), "a picture alone didn't mark its column's tab as holding a draft")
    # the asking thread's menu doesn't show it, and a note and a pick post
    # to the ask's own address
    pg.click(f'#stack-tabs .stack-tab[data-id="{q}"]'); until(lambda: here() == q, f"its tab didn't go to the asking thread: {here()}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    assert chips() == 0, "the picture pasted on one thread showed in another's menu"
    pg.keyboard.type("a note"); rows_in(pg)
    pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.startsWith('Right +')).click()")
    # Playwright hands over the requests seen only while it waits.
    until(lambda: pg.wait_for_timeout(100) or any(f"/answer/{k}?c=1" in u for u, _ in posts), "the pick didn't post to the ask's address")
    body = json.loads(next(d for u, d in posts if f"/answer/{k}?c=1" in u))
    assert body == {f"ans{k}": "a note", f"ans{k}_images": ""}, f"the pick posted {body}"
    until(lambda: next((c for c in cards(port) if str(c["id"]) == k), {}).get("answer") == "Right\na note", "the store didn't get the pick with its note")
    # back on the finished thread, the picture is there, and goes with the
    # follow-up to the thread's address
    pg.click(f'#stack-tabs .stack-tab[data-id="{a}"]'); until(lambda: here() == a, f"its tab didn't go back to the finished thread: {here()}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    until(lambda: chips() == 1, "the picture didn't wait with its column's draft")
    text = f"a follow-up with the picture {time.time()}"
    pg.keyboard.type(text); rows_in(pg)
    pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.startsWith('Follow up')).click()")
    until(lambda: pg.wait_for_timeout(100) or any(f"/followup/{a}" in u for u, _ in posts), "the follow-up didn't post to the thread's address")
    body = json.loads(next(d for u, d in posts if f"/followup/{a}" in u))
    assert body.get(f"fu{a}") == text and body.get(f"fu{a}_images", "").startswith("/uploads/"), f"the follow-up posted {body}"
    sent = until(lambda: next((c for c in cards(port) if c["text"] == text), None), "the follow-up wasn't stored")
    assert sent.get("images") and str(sent.get("re")) == a, f"the follow-up isn't the thread's, with its picture: {sent}"
    until(lambda: pg.evaluate(f"!document.querySelector('.stack-tab[data-id=\"{a}\"][data-draft]')"), "the column's tab still shows a draft once it was sent")
    pg.close()

def keys_head(b, port):
    ids = [json.loads(http(port, "/clips", {"text": f"## Document {i}\n\nA line."}))["id"] for i in range(3)]
    s = str(json.loads(http(port, "/stacks", {"name": "Keys to the head", "clips": [int(i) for i in ids]}))["id"])
    whole(b, port, f"s{s}", [f"c-{i}" for i in ids], f"?f=s{s}#col-s{s}")
    # a thread works the same way: its head is above its first card (n3 #2865)
    t = request(port, "a thread to pick whole")
    rs = [respond(port, t, {"text": f"Card {i}.", "status": "done"}) for i in range(2)]
    whole(b, port, t, [f"c-{x}" for x in [t, *rs]], f"#col-{t}")
    # a stack of one document: J from the head picks that document
    one = json.loads(http(port, "/clips", {"text": "## The only document\n\nA line."}))["id"]
    s1 = str(json.loads(http(port, "/stacks", {"name": "One document to the head", "clips": [int(one)]}))["id"])
    whole(b, port, f"s{s1}", [f"c-{one}"], f"?f=s{s1}#col-s{s1}")


# Shift+K to a column's head; with the head picked, every document or card shows
# as picked; J steps off to the second, and K back on from the first
def whole(b, port, col, ids, at):
    pg = page(b, port, at)
    head = "sh-" + col.removeprefix("s")
    picked = lambda: pg.evaluate(f"document.querySelector('#nc-{col} :is(.card, .stack-head).picked')?.id")
    pg.click(f"#{ids[-1]} .card-head .who"); until(lambda: picked() == ids[-1], f"a click didn't pick the last one in {col}: {picked()}")
    bg = lambda: pg.evaluate(f"getComputedStyle(document.getElementById('nc-{col}')).backgroundColor")
    one = bg()
    pg.keyboard.press("Shift+K"); until(lambda: picked() == head, f"Shift+K didn't pick {col} whole: {picked()}")
    until(lambda: bg() != one, f"{col} picked whole has the background of one card picked: {one}")
    # a redraw from the live stream can drop the column's mark for a moment, until the page marks it again
    looks = lambda: pg.evaluate(f"[...document.querySelectorAll('#nc-{col} :is(.stack-clips > .doc-card, .thread-cards) > .card')].map((k) => [getComputedStyle(k).opacity, getComputedStyle(k).outlineStyle !== 'none'])")
    ring = lambda: pg.evaluate(f"getComputedStyle(document.getElementById('nc-{col}')).outlineStyle")
    until(lambda: ring() == "solid" and all(l == ["1", False] for l in looks()), f"with {col} picked whole, its column's outline is {ring()}, and each card's opacity and outline are {looks()}")
    # a redraw that resets the column's classes, as the stream's first patch can: the marks come back
    pg.evaluate(f"(() => {{ const c = document.getElementById('nc-{col}'); c.classList.remove('here'); c.querySelector('.stack-head').classList.remove('picked'); }})()")
    until(lambda: pg.evaluate(f"document.getElementById('nc-{col}').classList.contains('here')") and picked() == head, f"a redraw that reset the classes left {col} or its head unmarked")
    # J from the head picks the first document or card (n3 #4114)
    pg.keyboard.press("j"); until(lambda: picked() == ids[0], f"J from the head didn't pick the first, in {col}: {picked()}")
    # one card picked is outlined, and the others aren't faded (n3 #4106)
    want = [["1", x == ids[0]] for x in ids]
    until(lambda: looks() == want, f"with the first picked in {col}, each card's opacity and outline are {looks()}")
    if len(ids) > 1:
        pg.keyboard.press("j"); until(lambda: picked() == ids[1], f"J from the first didn't pick the second in {col}: {picked()}")
        pg.keyboard.press("k"); until(lambda: picked() == ids[0], f"K from the second didn't pick the first in {col}: {picked()}")
    pg.keyboard.press("k"); until(lambda: picked() == head, f"K from the first didn't pick {col} whole: {picked()}")
    pg.close()


def annotate(b, port):
    t = request(port, "aardvark contract: a card to annotate")
    k = respond(port, t, {"text": "The first line.\nThe second line.", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    pg.click(f"#c-{k} [data-edit-url]")
    pg.wait_for_selector(f"#c-{k} form n3-vim .cm-content")
    pg.keyboard.type("GA"); pg.keyboard.press("Backspace"); pg.keyboard.type(", which needs a source.")
    pg.keyboard.press("ControlOrMeta+Enter")
    a = until(lambda: next((c for c in cards(port) if c.get("re") == t and c.get("from") == int(k)), None), "the annotation wasn't filed as a follow-up naming the card")
    assert a["text"] == f"Annotated card #{k}." and "+The second line, which needs a source." in a["diff"], f"the annotation was {a}"
    assert next(c for c in cards(port) if str(c["id"]) == k)["text"] == "The first line.\nThe second line.", "the annotated card changed"
    pg.close()
    # a stack's documents, a note and a file's diff: each starts a thread
    diff = "```diff\ndiff --git a/src/peer.rs b/src/peer.rs\nindex 1f2a..9c4d 100644\n--- a/src/peer.rs\n+++ b/src/peer.rs\n@@ -1,3 +1,3 @@\n fn wait() {\n-    sleep(1);\n+    sleep(5);\n }\n```"
    text = "The document's first line.\nIts second line."
    note, file, added = (json.loads(http(port, "/clips", {"text": x}))["id"] for x in (text, diff, "A document added to the thread."))
    s = str(json.loads(http(port, "/stacks", {"name": f"Annotate contract {time.time()}", "clips": [int(note), int(file)]}))["id"])
    stored = lambda k: json.loads(http(port, f"/clips.json?only={k}"))[0]["text"]
    pg = page(b, port, s)
    def mark(k, keys, words):
        if k == file: file_press(pg, k, "dots"); rows_in(pg); pg.keyboard.press("Enter")
        else: pg.click(f"#c-{k} [data-edit-url]:not([data-edit-mode])")
        pg.wait_for_selector(f"#c-{k} > form n3-vim .cm-content")
        pg.keyboard.type(keys); pg.keyboard.type(words); pg.keyboard.press("ControlOrMeta+Enter")
        return until(lambda: next((c for c in cards(port) if c.get("from") == int(k)), None), f"the annotation of document #{k} wasn't filed")
    heads = pg.evaluate(f"[...document.querySelectorAll('#c-{note} .head-right > .act')].map((x) => x.textContent)")
    assert heads[:2] == ["edit", "annotate"], f"a stack's document has {heads}"
    a = mark(note, "GA", " Says who?")
    assert a["re"] == "" and a["text"] == f"Annotated document #{note}." and "+Its second line. Says who?" in a["diff"] and a["focus"] == f"/{s}/{note}@1", f"the document's annotation was {a}"
    assert a["clips"] == [int(note), a["id"]], f"the annotation's thread doesn't start with the document: {a['clips']}"
    until(lambda: on_board(port, str(a["id"]), f"s{s}"), "the annotation's thread isn't in the document's stack")
    d = mark(file, "9GA", " // why 5?")
    assert d["text"] == f"Annotated document #{file}, the diff of src/peer.rs." and "-+    sleep(5);\n++    sleep(5); // why 5?" in d["diff"], f"the diff's annotation was {d}"
    assert stored(note) == text and stored(file) == diff, "an annotated document changed"
    pg.goto(f"http://127.0.0.1:{port}/{d['id']}"); pg.wait_for_selector(f"#c-{d['id']} figure.diff", timeout=15000)
    x = pg.evaluate(f"(() => {{ const c = document.querySelector('#c-{d['id']}'); return {{link: [...c.querySelectorAll('.card-head a')].map((a) => a.getAttribute('href')), added: [...c.querySelectorAll('figure.diff .added')].map((e) => e.textContent), removed: [...c.querySelectorAll('figure.diff .removed')].map((e) => e.textContent), forked: c.textContent.includes('forked')}}; }})()")
    assert f"/{s}/{file}" in x["link"] and not x["forked"], f"the annotation's thread doesn't link to the document: {x}"
    assert "++    sleep(5); // why 5?" in x["added"] and "-+    sleep(5);" in x["removed"], f"the marks on a diff aren't drawn as marks: {x}"
    pg.wait_for_timeout(1000)
    assert pg.evaluate(f"document.querySelector('#c-{d['id']} figure.diff .row')") is None, "the marks on a diff were drawn as coloured rows"
    pg.close()
    # a document added to a thread is annotated as the thread's cards are
    src = json.loads(http(port, "/stacks", {"name": f"Annotate source {time.time()}", "clips": [int(added)]}))["id"]
    http(port, "/acts/add", {"target": f"s{src}", "item": added, "to": t})
    respond(port, t, {"text": "The annotation, answered.", "status": "done"})
    pg = page(b, port, f"#col-{t}")
    e = mark(added, "GA", " Why?")
    assert e["re"] == t and e["text"] == f"Annotated document #{added}.", f"the annotation of a thread's document was {e}"
    pg.close()
    # so is the document a thread is folded into
    t, _, made = folded_thread(port, f"fold annotate {time.time()}"); fold = str(made["clip"])
    pg = page(b, port, f"#col-{t}")
    f = mark(fold, "GA", " Why this?")
    assert str(f["re"]) == t and f["text"] == f"Annotated document #{fold}.", f"the annotation of a fold's document was {f}"
    pg.close()


def edit_vim(b, port):
    text = "The first line.\nThe second line."
    clip = json.loads(http(port, "/clips", {"text": text}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": f"Vim contract {time.time()}", "clips": [int(clip)]}))["id"])
    http(port, "/stacks", {"name": "a column beside it", "clips": [int(json.loads(http(port, "/clips", {"text": "beside"}))["id"])]})
    pg = page(b, port, s)
    box = f"#c-{clip} > form n3-vim"
    opened = lambda: pg.evaluate(f"!document.querySelector('#c-{clip} > form').hidden")
    value = lambda: pg.evaluate(f"document.querySelector('{box}').value")
    stored = lambda: next(c for c in json.loads(http(port, f"/clips.json?only={clip}")) if str(c["id"]) == str(clip))["text"]
    # Escape goes to the board once the editor closes, so the document is picked by its own button each time
    def edit(): pg.click(f"#c-{clip} [data-edit-url]"); pg.wait_for_selector(f"{box} .cm-content")
    def ex(cmd): pg.keyboard.type(cmd); pg.keyboard.press("Enter")
    where = lambda: pg.evaluate("[location.pathname, document.querySelector('.niri-col.here')?.dataset.thread, document.querySelector('#niri-menu').hidden]")
    edit(); at_first = where()
    pg.keyboard.type("ggdd"); assert value() == "The second line.", f"dd left {value()!r}"
    pg.keyboard.type("uuu"); assert value() == text, f"u, past the first change, left {value()!r}"
    pg.keyboard.type("ggwciwopening"); pg.keyboard.press("Escape"); assert value() == "The opening line.\nThe second line.", f"ciw left {value()!r}"
    pg.keyboard.type("Vd"); assert value() == "The second line.", f"V and d left {value()!r}"
    pg.keyboard.type("/line"); pg.keyboard.press("Enter"); pg.keyboard.type("x"); assert value() == "The second ine.", f"a search and x left {value()!r}"
    # Escape, and the board's own keys, stay in the editor
    for k in ["Escape", "Escape", "h", "l", "j", "k", "b", "Shift+H", "Shift+L", "Escape"]: pg.keyboard.press(k)
    pg.wait_for_timeout(300)
    assert opened() and where() == at_first, f"a key typed in the editor reached the board: {at_first} became {where()}"
    ex(":q"); pg.wait_for_timeout(200); assert opened() and "Not saved" in pg.inner_text(box), ":q closed the editor over an unsaved change, or didn't say why not"
    ex(":q!"); until(lambda: not opened(), ":q! didn't close the editor")
    assert stored() == text, f":q! saved the change: {stored()!r}"
    for cmd in (":q", ":wq", ":x"):
        edit(); ex(cmd); until(lambda: not opened(), f"{cmd} didn't close an editor with nothing changed")
    # each way to save
    want = text
    for n, cmd in enumerate((":w", ":wq", ":x", "ControlOrMeta+Enter")):
        edit(); pg.keyboard.type(f"GoSaved {n}."); want += f"\nSaved {n}."
        if cmd[0] == ":": pg.keyboard.press("Escape"); ex(cmd)
        else: pg.keyboard.press(cmd)
        until(lambda: not opened() and stored() == want, f"{cmd} didn't save the document: {stored()!r}")
    # a live update moves the column, and the next key goes where the cursor was, in the same mode
    edit(); pg.keyboard.type("gg0wiA")
    http(port, f"/clips/{clip}", {"clip_text": "Changed elsewhere.", "quiet": True}); request(port, f"a new column beside the editor {time.time()}"); pg.wait_for_timeout(800)
    pg.keyboard.type("B"); assert value().startswith("The ABfirst line."), f"after a live update the editor held {value()!r}"
    pg.keyboard.press("Escape"); ex(":q!"); pg.close()
    # the editor can't load: the plain box, which Escape closes
    pg = b.new_page(viewport={"width": 1300, "height": 800}); pg.route("**/codemirror-vim.js", lambda r: r.abort())
    pg.goto(f"http://127.0.0.1:{port}/{s}"); pg.wait_for_selector(f"#c-{clip} [data-edit-url]"); pg.wait_for_timeout(1200)
    pg.click(f"#c-{clip} [data-edit-url]"); pg.wait_for_selector(f"#c-{clip} > form textarea")
    pg.keyboard.press("Escape"); until(lambda: not opened(), "Escape didn't close the plain box"); pg.close()


def focus_link(b, port):
    clip = json.loads(http(port, "/clips", {"text": "## A document with focus"}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": "Focus link stack", "clips": [int(clip)]}))["id"])
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    pg.click(f"#c-{clip} .card-head .who"); pg.wait_for_timeout(300)
    pg.keyboard.press("n"); pg.wait_for_timeout(400); pg.keyboard.type("lynx contract: started with N"); pg.keyboard.press("Enter")
    n = until(lambda: next((c for c in cards(port) if c["text"] == "lynx contract: started with N"), None), "the N request wasn't stored")
    assert n.get("focus") == f"/{s}/{clip}@1" and not n.get("about"), f"N kept {n.get('focus')!r}, about {n.get('about')!r}"
    assert not on_board(port, str(n["id"]), f"s{s}"), "a thread started with N joined the stack"
    pg.click(f"#c-{clip} .card-head .who"); pg.wait_for_timeout(300)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("lynx contract: asked about it"); rows_in(pg)
    until(lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.startsWith('Follow up'))"), "a stack's Actions menu offers no Follow up for typed words")
    pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.startsWith('Follow up')).click()")
    a = until(lambda: next((c for c in cards(port) if c["text"] == "lynx contract: asked about it"), None), "the stack's Follow up wasn't stored")
    assert a.get("focus") == f"/{s}/{clip}@1" and a.get("about"), f"Follow up kept {a.get('focus')!r}, about {a.get('about')!r}"
    until(lambda: on_board(port, str(a["id"]), f"s{s}"), "a thread started with Follow up in a stack didn't join it")
    pg.close()


def fork_action(b, port):
    here = lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread")
    shown = lambda f: pg.evaluate(f"[...document.querySelectorAll('#nc-{f} .thread-cards > .card')].map((k) => k.id)")
    # a card mid-thread: the fork holds the thread up to it, and waits on no one
    t = request(port, "okapi contract: a thread to fork")
    k = respond(port, t, {"text": "The first answer.", "status": "done"})
    respond(port, t, {"text": "The second answer.", "status": "done"})
    pg = page(b, port, f"{t}/{k}")
    pg.click(f"#nc-{t} #c-{k} .fork-act")
    f = until(lambda: next((str(c["id"]) for c in cards(port) if c.get("from") == int(k) and not c.get("re")), None), "Fork on a card stored no fork")
    until(lambda: here() == f, "Fork didn't go to the fork")
    assert pg.evaluate("location.pathname").startswith(f"/{f}"), f"the fork's address is {pg.evaluate('location.pathname')}"
    assert shown(f) == [f"c-{t}", f"c-{k}", f"c-{f}"], f"the fork holds {shown(f)}"
    assert pg.evaluate(f"document.getElementById('nc-{f}').dataset.lane") == "finished", "a fork nobody wrote in waits on someone"
    pg.go_back()
    until(lambda: here() == t and pg.evaluate("location.pathname") == f"/{t}/{k}", "Back didn't return to the card forked")
    pg.go_forward(); until(lambda: here() == f, "Forward didn't go to the fork again")
    # the first words, from the Actions menu, are a follow-up on the fork;
    # the fork's own frame is not one the clanker reads
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("okapi contract: in this direction"); rows_in(pg); pg.keyboard.press("Enter")
    until(lambda: any(c.get("re") == f and c["text"] == "okapi contract: in this direction" for c in cards(port)), "the first Follow up in the fork wasn't stored on it")
    frames = [json.loads(l) for l in subprocess.run(["curl", "-s", "--unix-socket", os.path.join(STORES[port], "sock"), "http://l/"], capture_output=True, text=True).stdout.splitlines()]
    assert any(x["topic"] == "n3.fork" and x["meta"]["from"] == int(k) for x in frames), "the fork isn't an n3.fork frame"
    assert any(x["topic"] == "n3.request" and x["meta"].get("re") == int(f) and x["meta"]["text"] == "okapi contract: in this direction" for x in frames), "the first words aren't a follow-up on the fork"
    # a card the fork copied is the fork's too: picked there, it has its
    # actions, and what you type goes to the fork (n3 #3073)
    pg.click(f"#nc-{f} #c-{k} .card-head .who")
    until(lambda: pg.evaluate(f"document.querySelector('#nc-{f} .card.picked')?.id") == f"c-{k}" and here() == f, "a click didn't pick the card the fork copied")
    offers = [r["name"] for r in json.loads(http(port, f"/acts.json?target={f}&item={k}"))]
    assert {"fork", "drop", "followup"} <= set(offers), f"a card the fork copied offers {offers}"
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    rows = pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].map((r) => r.textContent.trim())")
    assert any(r.startswith("Drop card") for r in rows), f"the Actions menu on a card the fork copied holds {rows}"
    pg.keyboard.type("okapi contract: about the copied card"); rows_in(pg); pg.keyboard.press("Enter")
    until(lambda: any(c.get("re") == f and c["text"] == "okapi contract: about the copied card" for c in cards(port)), "words typed on a card the fork copied weren't stored on the fork")
    # the copy is the fork's own list: a card dropped from the first thread
    # stays in it, and a fork of the fork starts with all of it
    http(port, "/acts/drop", {"target": t, "item": k})
    until(lambda: f"c-{k}" not in shown(t), "the card wasn't dropped from the first thread")
    own = shown(f); assert own[:3] == [f"c-{t}", f"c-{k}", f"c-{f}"], f"the fork lost a card the first thread dropped: {own}"
    g = json.loads(http(port, "/acts/fork", {"target": f, "item": own[3][2:]}))["go"]
    pg.close(); pg = page(b, port, g)
    until(lambda: shown(g) == own[:4] + [f"c-{g}"], f"a fork of the fork holds {shown(g)}, not {own[:4]} and its own card")
    # a stack's document: the fork is another stack, of the same documents
    ids = [json.loads(http(port, "/clips", {"text": f"## Okapi document {i}"}))["id"] for i in range(3)]
    name = f"Okapi stack {time.time()}"
    s = str(json.loads(http(port, "/stacks", {"name": name, "clips": [int(i) for i in ids]}))["id"])
    pg.close(); pg = page(b, port, f"{s}/{ids[1]}")
    stacks = lambda: {x["name"]: x for x in json.loads(http(port, "/stacks.json"))}
    n = len(cards(port))
    pg.click(f"#nc-s{s} #c-{ids[1]} .fork-act")
    d = until(lambda: stacks().get(f"Fork of {name}"), "Fork on a document made no stack")
    until(lambda: here() == f"s{d['id']}", "Fork on a document didn't go to the new stack")
    assert d["clips"] == [int(i) for i in ids[:2]] and len(cards(port)) == n, f"the document's fork holds {d['clips']}, not {ids[:2]}, or made a card"
    # the second fork of the same stack is one of its own
    http(port, "/acts/fork", {"target": f"s{s}", "item": ids[0]})
    assert stacks()[f"Fork of {name} 2"]["clips"] == [int(ids[0])] and stacks()[f"Fork of {name}"]["clips"] == d["clips"], "a second fork went into the first"
    pg.close()


def about_first(b, port):
    # Follow up on a document or a stack starts a thread with that thing
    # first in it, the thing itself (n3 #3073)
    x, y = (json.loads(http(port, "/clips", {"text": t}))["id"] for t in ("## Quokka tabs\n\nOne per column.", "## Quokka keys\n\nH and L."))
    name = f"Quokka stack {time.time()}"
    s = str(json.loads(http(port, "/stacks", {"name": name, "clips": [int(x), int(y)]}))["id"])
    made = lambda t: until(lambda: next((c for c in cards(port) if c["text"] == t), None), f"{t!r} wasn't stored")
    drawn = lambda pg, t: pg.evaluate(f"[...document.querySelectorAll('#nc-{t} .thread-cards > .card')].map((k) => [k.id, k.querySelector('.text')?.innerText.trim() || ''])")
    pg = page(b, port, f"{s}/{x}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("quokka: when they don't fit?"); rows_in(pg); pg.keyboard.press("Enter")
    q = made("quokka: when they don't fit?"); t = str(q["id"])
    assert q["clips"] == [int(x), q["id"]] and q["focus"] == f"/{s}/{x}@1", f"the question doesn't start with document #{x}, at its version: {q['clips']}, {q['focus']}"
    until(lambda: on_board(port, t, f"s{s}"), "the document's thread isn't in its stack")
    pg.close(); http(port, f"/clips/{x}", {"clip_text": "## Quokka tabs\n\nThey scroll sideways.", "quiet": True})
    pg = page(b, port, t)
    d = until(lambda: (lambda c: c if c and "scroll sideways" in c[0][1] else None)(drawn(pg, t)), "an edit of the document doesn't show in its thread")
    assert [k for k, _ in d] == [f"c-{x}", f"c-{t}"], f"the thread draws {d}"
    head = pg.inner_text(f"#sh-{t}"); said = pg.inner_text(f"#c-{t} .card-head"); lane = pg.evaluate(f"document.getElementById('nc-{t}').dataset.lane")
    assert "1 card" in head and "1 cards" not in head and f"@1" in said and lane == "moving", f"the thread's head says {head!r}, its question {said!r}, its lane {lane}"
    pg.close()
    # the whole stack, by its head: one card, which follows the stack
    pg = page(b, port, f"{s}/{x}")
    pg.keyboard.press("Shift+K"); until(lambda: pg.query_selector(f"#nc-s{s} > .stack-head.picked"), "Shift+K didn't pick the stack")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("quokka: which are built?"); rows_in(pg); pg.keyboard.press("Enter")
    q = made("quokka: which are built?"); w = str(q["id"])
    assert q["clips"] == [int(s), q["id"]], f"the question doesn't start with stack #{s}: {q['clips']}"
    pg.close(); pg = page(b, port, w)
    d = until(lambda: drawn(pg, w), "the stack's thread wasn't drawn")
    assert d[0] == [f"c-{s}", f"{name}, 2 documents"] and len(d) == 2, f"the thread doesn't start with the stack as one card: {d}"
    assert pg.get_attribute(f"#nc-{w} #c-{s} .text a", "href") == f"/{s}", "the stack's card doesn't link to it"
    http(port, "/acts/drop", {"target": f"s{s}", "item": y})
    until(lambda: drawn(pg, w)[0][1] == f"{name}, 1 document", "the stack's card didn't change with the stack")
    acts = [r["name"] for r in acts_of(port, w, s) if r["of"] == "item"]
    assert acts == ["drop"], f"the stack's card in a thread offers {acts}"
    pg.close()
    # something added to the thread leaves the stack's card where it is
    http(port, "/acts/add", {"target": f"s{s}", "item": x, "to": w})
    q = next(c for c in cards(port) if str(c["id"]) == w)
    assert q["clips"] == [int(s), int(w), int(x)], f"Add to left the thread's list {q['clips']}"
    # on the iPhone and the Penstar
    http(port, f"/followup/s{s}", {f"fus{s}": "quokka: from the phone"})
    q = made("quokka: from the phone"); assert q["clips"] == [int(s), q["id"]], f"the iPhone's follow-up on a stack starts with {q['clips']}"
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852}); ph = ctx.new_page(); ph.goto(f"http://127.0.0.1:{port}/{w}")
    assert name in ph.inner_text(f"#thread #c-{s}"), "the iPhone doesn't draw the stack's card"
    ctx.close()
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO); pen = ctx.new_page(); pen.goto(f"http://127.0.0.1:{port}/{w}")
    until(lambda: name in pen.inner_text(f"#doc #c-{s}"), "the Penstar doesn't draw the stack's card")
    ctx.close()
    # with the stack's card picked, the menu's one row for it takes it out of
    # the thread, and leaves the stack
    pg = page(b, port, f"{w}/{s}"); until(lambda: pg.query_selector(f"#nc-{w} #c-{s}"), "the thread doesn't draw the stack's card")
    menu_click(pg, "Drop stack from this thread")
    until(lambda: next(c for c in cards(port) if str(c["id"]) == w)["clips"] == [int(w), int(x)], "Drop stack from this thread didn't take the stack out of it")
    assert next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"] == [int(x)], "Drop stack from this thread changed the stack"
    pg.close()
    # a squash merge is no question about the document picked
    http(port, f"/request?focus=/{s}/{x}@2&about=1", {"input": "quokka: squash merge"})
    q = made("quokka: squash merge"); assert q["clips"] == [q["id"]], f"a request with no on starts with {q['clips']}"


def board_idle(b, port):
    t = request(port, "ibis contract: a thread whose time label ticks")
    respond(port, t, {"text": "An answer, its time label counting seconds.", "status": "done"})
    pg = page(b, port, f"{t}")
    until(lambda: pg.evaluate("!!document.querySelector('.nf-place')?.textContent") and pg.evaluate("document.body.innerText.includes('its time label counting seconds')"), "the thread and its answer weren't drawn")
    pg.wait_for_timeout(3000)
    pg.evaluate("""window.__idle = 0; new MutationObserver((rs) => { window.__idle += rs.length; }).observe(document.querySelector('.nf-place'), {childList: true, subtree: true, characterData: true})""")
    pg.wait_for_timeout(3500)
    n = pg.evaluate("window.__idle")
    assert n == 0, f"the idle board rewrote its place label {n} times in 3.5 s: a time label's tick is setting off the board's redraw"
    # a label counts seconds under a minute, then wakes only when its text
    # changes: one two hours old stays "2h ago", untouched (n3 #3367)
    label = f"#nc-{t} n3-ago"
    first = pg.inner_text(label)
    assert re.fullmatch(r"\d+s ago", first), f"a new card's label reads {first!r}, not seconds"
    until(lambda: pg.inner_text(label) != first, "a label under a minute old didn't count on", timeout=3)
    pg.evaluate("window.__delays = []; const set = window.setTimeout; window.setTimeout = (f, d, ...a) => { if (d >= 1000) window.__delays.push(d); return set(f, d, ...a); }")
    pg.evaluate("document.querySelectorAll('n3-ago').forEach((a) => { a.dataset.ms = Date.now() - 2 * 3600e3 - 5e3; })")
    assert pg.inner_text(label) == "2h ago", f"a label two hours old reads {pg.inner_text(label)!r}"
    pg.evaluate("window.__labels = 0; document.querySelectorAll('n3-ago').forEach((a) => new MutationObserver((rs) => { window.__labels += rs.length; }).observe(a, {childList: true, subtree: true, characterData: true}))")
    pg.wait_for_timeout(3000)
    assert pg.evaluate("window.__labels") == 0, "labels two hours old were rewritten within 3 s"
    # the page's one timer waits one unit of the youngest label, an hour
    # now, and a new label under a minute old pulls it in to a second,
    # as GitHub's relative-time-element does (n3 #3367)
    assert 3600e3 in pg.evaluate("window.__delays"), f"with every label two hours old, the timer doesn't wait an hour: {pg.evaluate('window.__delays')}"
    pg.evaluate("const a = document.createElement('n3-ago'); a.dataset.ms = Date.now(); document.body.append(a)")
    assert pg.evaluate("window.__delays.at(-1)") == 1000, f"a new label under a minute old didn't pull the timer in to a second: {pg.evaluate('window.__delays')}"
    pg.dispatch_event(label, "pointerenter")
    title = pg.evaluate(f"document.querySelector('{label}').title")
    assert title and "T" not in title.split(" ")[0], f"the label's hover title isn't the moment in local time: {title!r}"
    pg.close()


def followup_moving(b, port):
    t = request(port, "heron contract: a thread with a card in flight")
    respond(port, t, {"text": "Working on it.", "status": "in-flight", "steps": [{"label": "A step", "done": False}]})
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("heron contract: one more thing"); rows_in(pg)
    until(lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.startsWith('Follow up'))"), "the Actions menu offers no Follow up while a card is in flight")
    pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.startsWith('Follow up')).click()")
    until(lambda: any(c.get("re") == t and c["text"] == "heron contract: one more thing" for c in cards(port)), "the follow-up sent while a card was in flight wasn't stored")
    pg.close()


def spot_reload(b, port):
    one = request(port, "quokka contract: the first thread")
    two = request(port, "quokka contract: the second thread")
    pg = page(b, port, f"#col-{one}")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == one, "the page didn't open at the first thread")
    pg.click(f"#nc-{two} .card .card-head"); pg.wait_for_timeout(500)
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == two, "a click didn't move to the second thread")
    pg.reload(); pg.wait_for_timeout(1500)
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == two, "a refresh didn't come back to where you were")
    pg.close()


def answer_card(b, port):
    t = request(port, "okapi contract: a thread that asks")
    a = respond(port, t, {"text": "Which one?", "status": "", "choices": ["This", "That"]})
    other = request(port, "okapi contract: a newer thread")
    pg = page(b, port, f"#col-{t}")
    menu_click(pg, "That")
    until(lambda: next((c for c in cards(port) if str(c["id"]) == a), {}).get("answer") == "That", "the store has no answer")
    until(lambda: pg.evaluate(f"(document.getElementById('c-{a}')?.textContent || '').includes('answer submitted')"), "the ask isn't closed")
    until(lambda: pg.evaluate(f"document.querySelector('#c-a{a} .choices.closed li.chosen')?.textContent.includes('That')"), "the answer isn't a card of its own with the pick checked")
    until(lambda: pg.evaluate("document.querySelector('.niri-col')?.dataset.thread") == t, "answering didn't bring the thread's column to the front")
    # words typed in the menu go with the choice picked there, and the
    # answer card shows them under the choices (n2 #5987)
    k = respond(port, t, {"text": "And which of these?", "status": "", "choices": ["Left", "Right"]})
    note = f"okapi contract: a note typed with the pick {time.time()}"
    until(lambda: pg.evaluate(f"!!document.querySelector('#c-{k} .choices .choice')"), "the second ask wasn't drawn")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type(note); rows_in(pg)
    row = "[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.startsWith('Right +'))"
    until(lambda: pg.evaluate(f"!!{row}"), "the menu offers no choice with the words typed")
    pg.evaluate(f"{row}.click()")
    until(lambda: next((c for c in cards(port) if str(c["id"]) == k), {}).get("answer") == f"Right\n{note}", "the store didn't get the pick with the note typed")
    until(lambda: pg.evaluate(f"document.querySelector('#c-a{k} .choices.closed li.chosen')?.textContent.includes('Right')"), "the answer with a note doesn't show the pick checked")
    until(lambda: note in (pg.evaluate(f"document.querySelector('#c-a{k} .typed')?.textContent") or ""), "the answer card doesn't show what was typed")
    pg.close()


def place_path(b, port):
    there = request(port, "ibex contract: the thread a link goes to")
    here = request(port, "ibex contract: the thread with the link")
    k = respond(port, here, {"text": f"See [#{there}](/{there}).", "status": "done"})
    pg = page(b, port, f"{here}")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == here, "the page didn't open at the thread with the link")
    pg.click(f'#c-{k} a[href="/{there}"]'); pg.wait_for_timeout(800)
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == there, "the link didn't go to its thread")
    url = pg.evaluate("location.href")
    assert url.split(str(port), 1)[1].startswith(f"/{there}") and "at=" not in url and "#" not in url, f"the place isn't the address's path: {url}"
    pg.go_back(); pg.wait_for_timeout(800)
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == here, "Back didn't return to the card the link was on")
    until(lambda: pg.evaluate("location.pathname") == f"/{here}/{k}", f"Back's address isn't the card the link was on: {pg.evaluate('location.pathname')}")
    # B is the browser's Back, from the keyboard (n3 #1635)
    pg.go_forward(); pg.wait_for_timeout(800)
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == there, "Forward didn't go to the link's thread again")
    pg.keyboard.press("b"); pg.wait_for_timeout(800)
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == here, "B didn't go back as the browser's Back does")
    # the link opened in a new tab opens at its place, the filter kept in the query
    tab = b.new_page(viewport={"width": 1300, "height": 800})
    tab.goto(f"http://127.0.0.1:{port}/{here}/{k}?f=-cleared,-stashed"); tab.wait_for_selector(".niri-col")
    until(lambda: tab.evaluate("document.querySelector('.card.picked')?.id") == f"c-{k}", "a new tab at a card's path didn't open at the card")
    tab.close(); pg.close()


def place_old(b, port):
    t = request(port, "yak contract: a thread an old link names")
    k = respond(port, t, {"text": "An answer an old link names.", "status": "done"})
    other = request(port, "yak contract: a newer thread")
    for old, want in [(f"requests/#t-{t}", f"/{t}/{t}"), (f"?at=k{k}", f"/{t}/{k}"), (f"#k-{k}", f"/{t}/{k}")]:
        pg = page(b, port, old)
        until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == t, f"/{old} didn't open at its thread")
        until(lambda: pg.evaluate("location.pathname + location.hash") == want, f"/{old} didn't become the path {want}: {pg.evaluate('location.href')}")
        pg.close()
    clip = json.loads(http(port, "/clips", {"text": "## A document an old link names"}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": "Old link stack", "clips": [int(clip)]}))["id"])
    pg = page(b, port, f"stacks/{s}/#c-{clip}")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == f"s{s}", "an old link to a document didn't open its stack")
    until(lambda: pg.evaluate("location.pathname + location.hash") == f"/{s}/{clip}", f"an old link to a document didn't become its path: {pg.evaluate('location.href')}")
    pg.close()
    # an address the board never had is a 404, not some page
    try:
        http(port, "/no/such/place")
        raise AssertionError("/no/such/place answered as if it were a page")
    except urllib.error.HTTPError as e:
        body = e.read().decode()
        assert e.code == 404 and body == "No such page", f"/no/such/place answered {e.code} {body[:80]!r}, not 404 No such page"


def clip_far(b, port):
    # The stack is far along the row, so its column is empty when the link
    # is clicked; once drawn, it opens at the document, not its newest (n3 #4949).
    clips = [json.loads(http(port, "/clips", {"text": f"## Far document {i}\n\n" + "A line of the stack. " * 40}))["id"] for i in range(12)]
    s = str(json.loads(http(port, "/stacks", {"name": "A stack far along the row", "clips": [int(c) for c in clips]}))["id"])
    ts = [request(port, f"a thread that pushes the stack along the row {k}") for k in range(8)]
    here, far = ts[-1], clips[3]
    k = respond(port, here, {"text": f"See [the far document](/{s}/{far}).", "status": "done"})
    pg = page(b, port, f"#col-{here}")
    assert pg.evaluate(f"document.getElementById('nc-s{s}')?.classList.contains('far')"), "the stack's column was drawn, so this checks nothing"
    pg.click(f'#c-{k} a[href="/{s}/{far}"]')
    until(lambda: pg.evaluate(f"""(() => {{ const k = document.querySelector('#nc-s{s} #c-{far}'), c = document.getElementById('nc-s{s}');
      if (!k || !c.classList.contains('here') || !k.classList.contains('picked')) return false;
      const r = k.getBoundingClientRect(), v = c.querySelector('.stack-clips').getBoundingClientRect();
      return r.top < v.bottom && r.bottom > v.top; }})()"""), "a link to a document in a far stack didn't open it at the document")
    assert pg.evaluate("location.pathname") == f"/{s}/{far}", f"the document isn't the place in the address: {pg.evaluate('location.pathname')}"
    pg.close()


def clip_window(b, port):
    # Every guess is short by a lot, as each line wraps more than its length
    # says, so each document changes height as it is drawn (n3 #4094).
    text = lambda i: f"## Long stack document {i}\n\n" + "".join(f"- {'wide ' * (3 + (i * j) % 7)}\n" for j in range(1, 8 + i % 5)) + "\n```\n" + "x\n" * (i % 9) + "```\n"
    make = lambda name, n: str(json.loads(http(port, "/stacks", {"name": name, "clips": [int(json.loads(http(port, "/clips", {"text": text(i)}))["id"]) for i in range(n)]}))["id"])
    small, s = make("A stack sent whole", 24), make("A stack sent in part", 60)
    pg = page(b, port, f"#nc-s{s} .doc-card")
    drawn = lambda i: pg.evaluate(f"(() => {{ const d = [...document.querySelectorAll('#nc-s{i} > .stack-clips > .doc-card > .card')]; return [d.filter((k) => !k.classList.contains('far')).length, d.length]; }})()")
    until(lambda: 0 < drawn(s)[0] < 60 and drawn(s)[1] == 60, lambda: f"a stack of 60 documents wasn't sent with only some of them drawn: {drawn(s)}")
    assert drawn(small) == [24, 24], f"a stack of 24 documents wasn't sent whole: {drawn(small)}"
    pg.wait_for_timeout(600)
    list_of = f"document.querySelector('#nc-s{s} > .stack-clips')"
    blank = lambda: pg.evaluate(f"(() => {{ const s = {list_of}, v = s.getBoundingClientRect(); return [...s.querySelectorAll('.card.far')].filter((k) => {{ const r = k.getBoundingClientRect(); return r.bottom > v.top + 1 && r.top < v.bottom - 1; }}).length; }})()")
    # up from the foot, a third of the view at a time: the document at the
    # top of the view stays where the scroll left it while others fill in
    for _ in range(25):
        k, top, up = pg.evaluate(f"(() => {{ const s = {list_of}, v = s.getBoundingClientRect(); s.scrollBy(0, -v.height / 3); const k = [...s.querySelectorAll('.doc-card > .card')].find((k) => k.getBoundingClientRect().bottom > v.top + 20); return [k.id, k.getBoundingClientRect().top, s.scrollTop]; }})()")
        if up < 5: break
        pg.wait_for_timeout(250)
        until(lambda: blank() == 0, "a document on screen stayed empty")
        now = pg.evaluate(f"document.getElementById('{k}').getBoundingClientRect().top")
        assert abs(now - top) <= 4, f"the document you were reading moved {round(now - top)}px as others were drawn"
    # an update that lands between a scroll and its event keeps the scroll
    k, top = pg.evaluate(f"(() => {{ const s = {list_of}, v = s.getBoundingClientRect(); s.scrollBy(0, 200); const k = [...s.querySelectorAll('.doc-card > .card')].find((k) => k.getBoundingClientRect().bottom > v.top + 20), top = k.getBoundingClientRect().top; const d = s.appendChild(document.createElement('section')); d.className = 'thread doc-card'; Promise.resolve().then(() => d.remove()); return [k.id, top]; }})()")
    pg.wait_for_timeout(500)
    now = pg.evaluate(f"document.getElementById('{k}').getBoundingClientRect().top")
    assert abs(now - top) <= 4, f"a scroll was undone by an update: the document you were reading moved {round(now - top)}px"
    # one that went far is empty, at the height it had
    foot = pg.evaluate(f"(() => {{ const k = [...{list_of}.querySelectorAll('.doc-card > .card')].filter((k) => !k.matches('.far, .picked')).at(-1); return [k.id, k.getBoundingClientRect().height]; }})()")
    pg.evaluate(f"{list_of}.scrollTop = 0")
    until(lambda: pg.evaluate(f"document.getElementById('{foot[0]}').classList.contains('far')"), "a document that went far stayed drawn")
    now = pg.evaluate(f"document.getElementById('{foot[0]}').getBoundingClientRect().height")
    assert abs(now - foot[1]) <= 1, f"an emptied document is {now}px tall, not the {foot[1]}px it was drawn at"
    pg.close()


def clip_link(b, port):
    clips = [json.loads(http(port, "/clips", {"text": f"## Document {i}\n\n" + "A line of the stack. " * 40}))["id"] for i in range(12)]
    s = str(json.loads(http(port, "/stacks", {"name": "A long stack", "clips": [int(c) for c in clips]}))["id"])
    far = clips[-2]
    here = request(port, "gnu contract: the thread with a link to a document")
    k = respond(port, here, {"text": f"See [the document](/{s}/{far}).", "status": "done"})
    pg = page(b, port, f"#col-{here}")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == here, "the page didn't open at the thread with the link")
    at_clip = lambda: pg.evaluate(f"""(() => {{ const k = document.querySelector('#nc-s{s} #c-{far}'), c = document.getElementById('nc-s{s}');
      if (!k || !c || !c.classList.contains('here') || !k.classList.contains('picked')) return false;
      const r = k.getBoundingClientRect(), v = (c.querySelector('.stack-clips') || c).getBoundingClientRect();
      return r.top < v.bottom && r.bottom > v.top; }})()""")
    # the stack is on the board: the link goes to its column, at the document
    pg.click(f'#c-{k} a[href="/{s}/{far}"]'); pg.wait_for_timeout(800)
    until(at_clip, "a link to a document in an open stack didn't go to the document")
    # and its column is in the middle of the window, as far as the row's
    # ends allow, where H and L put one (n3 #4338): bringing the document into
    # view used to scroll the row too, leaving the column at the window's edge
    # The clanker's terminal, where the board has one, ends the row, and the
    # last column goes as far right as keeps it whole (n3 #6918).
    middle = lambda: pg.evaluate(f"""(() => {{ const c = document.getElementById('nc-s{s}'), row = c.parentElement, all = [...row.querySelectorAll('.niri-col:not(.gone)')], gap = parseFloat(getComputedStyle(row).columnGap) || 0, end = row.querySelector(':scope > .clanker-col') || all.at(-1);
      const lo = all[0].offsetLeft - gap, hi = end.offsetLeft + end.offsetWidth + gap - row.clientWidth;
      const want = c === all.at(-1) && c !== end ? c.offsetLeft - gap : c.offsetLeft + (c.offsetWidth - row.clientWidth) / 2;
      return Math.abs(row.scrollLeft - Math.max(lo, Math.min(hi, want))) < 2; }})()""")
    until(middle, "a link to a document didn't put its stack's column in the middle of the window")
    assert pg.evaluate("location.pathname") == f"/{s}/{far}", "the document isn't the place in the address"
    # the stack is closed: the link opens it, at the document
    pg.go_back(); pg.wait_for_timeout(500)
    http(port, "/tag", {"target": f"s{s}", "tag": "stashed", "on": True})
    until(lambda: not pg.evaluate(f"!!document.getElementById('nc-s{s}')"), "the stashed stack stayed on the board")
    pg.click(f'#c-{k} a[href="/{s}/{far}"]')
    until(at_clip, "a link to a document in a closed stack didn't open it at the document")
    # a cleared stack opens too, and so does a thread that is hidden only
    # because its stack is cleared, or cleared along with it (n3 #8110)
    in_doc = request(port, "gnu contract: a thread in a cleared stack")
    http(port, f"/tasks/{in_doc}", {"stack": int(s)})
    until(lambda: on_board(port, in_doc, f"s{s}"), "the thread didn't join the stack")
    k2 = respond(port, here, {"text": f"See [the stack](/{s}) and [its thread](/{in_doc}).", "status": "done"})
    shows = lambda n: pg.evaluate(f"document.querySelector('.niri-col.here')?.dataset.thread") == n
    hidden = lambda n: not pg.evaluate(f"!!document.querySelector('#nc-{n}:not(.gone)')")
    for own, to, want in ((False, s, f"s{s}"), (False, in_doc, in_doc), (True, in_doc, in_doc)):
        pg.goto(f"http://127.0.0.1:{port}/{here}"); until(lambda: shows(here), "the page didn't open at the thread with the links")
        http(port, "/tag", {"target": f"s{s}", "tag": "cleared", "on": True})
        if own: http(port, f"/tag", {"target": in_doc, "tag": "cleared", "on": True})
        until(lambda: hidden(f"s{s}") and hidden(in_doc), "clearing the stack didn't take it and its thread off the board")
        pg.click(f'#c-{k2} a[href="/{to}"]')
        until(lambda: shows(want), f"a link to {want}, hidden by a cleared stack, didn't open it")
    pg.close()


def menu_scroll(b, port):
    for i in range(30): request(port, f"yakcontract number {i}")
    pg = page(b, port)
    pg.keyboard.press("/"); pg.wait_for_timeout(300); pg.keyboard.type("yakcontract"); rows_in(pg)
    until(lambda: pg.evaluate("document.querySelectorAll('#niri-menu .choice').length") >= 20, "Find stack didn't list the threads")
    for _ in range(25): pg.keyboard.press("Control+n")
    pg.wait_for_timeout(300)
    seen = pg.evaluate("""(() => { const m = document.getElementById('niri-menu').getBoundingClientRect(), r = document.querySelector('#niri-menu .choice.picked').getBoundingClientRect(); return r.top >= m.top - 1 && r.bottom <= m.bottom + 1; })()""")
    assert seen, "the picked row went out of view"
    pg.close()


def menu_hover(b, port):
    # The pointer over a row picks nothing: Enter runs the row the keys
    # picked, and a click runs the row clicked (n3 #8235).
    picks = ["Bittern", "Curlew", "Dunlin"]
    row = lambda w: next(r for r in pg.query_selector_all("#niri-menu .choice") if r.text_content().strip().startswith(w)).bounding_box()
    over = lambda w: (lambda r: pg.mouse.move(r["x"] + r["width"] / 2, r["y"] + r["height"] / 2, steps=5))(row(w))
    picked = lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice.picked')].map((e) => e.textContent.trim())")
    answered = lambda t: next((c["answer"] for c in cards(port) if str(c.get("re")) == t and c.get("answer")), None)
    t = request(port, "a thread whose menu the pointer crosses")
    respond(port, t, {"text": "Which bird?", "choices": picks})
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.keyboard.press("Control+n"); before = picked()
    assert len(before) == 1 and before[0].startswith("Curlew"), f"Ctrl+N didn't pick the second choice: {before}"
    for w in ("Dunlin", "Bittern", "Dunlin"): over(w)
    pg.wait_for_timeout(200)
    assert picked() == before, f"moving the pointer over the rows moved the pick from {before} to {picked()}"
    lit = pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].filter((e) => getComputedStyle(e).backgroundColor !== 'rgba(0, 0, 0, 0)').map((e) => e.textContent.trim())")
    assert lit == before, f"the lit rows aren't the picked one alone: {lit}"
    pg.keyboard.press("Enter")
    until(lambda: answered(t), "Enter ran no choice")
    assert answered(t) == "Curlew", f"Enter ran {answered(t)!r}, not the row picked with the keys"
    pg.close()
    t = request(port, "a thread whose menu row is clicked")
    respond(port, t, {"text": "Which bird?", "choices": picks})
    pg = page(b, port, f"#col-{t}")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    over("Dunlin"); pg.mouse.down(); pg.mouse.up()
    until(lambda: answered(t), "a click ran no choice")
    assert answered(t) == "Dunlin", f"a click on Dunlin ran {answered(t)!r}"
    pg.close()


def thread_tab(b, port):
    t = request(port, "kudu contract: a thread in no stack")
    pg = page(b, port)
    until(lambda: pg.evaluate(f"document.querySelector('#stack-tabs .stack-tab[data-id=\"{t}\"]')?.textContent") == "Named by the contract", "the thread in no stack has no tab with the namer's name")
    pg.click(f'#stack-tabs .stack-tab[data-id="{t}"]')
    until(lambda: pg.evaluate(f"document.querySelector('#stack-tabs .stack-tab[data-id=\"{t}\"]')?.hasAttribute('aria-current')"), "the thread's tab isn't marked when you're in its column")
    pg.close()
    # one in a stack is named too, and a name the person typed stays once
    # another card lands (n3 #8648)
    s = json.loads(http(port, "/stacks", {"name": "Kudu names", "clips": []}))["id"]
    http(port, f"/request?focus=/{s}&about=1", {"input": "kudu contract: a thread in a stack"})
    d = until(lambda: next((c for c in cards(port) if c["text"] == "kudu contract: a thread in a stack"), None), "the request in a stack wasn't stored")
    assert str(d.get("focus_doc")) == str(s), f"the thread isn't in stack {s}: {d}"
    d = str(d["id"]); drawn = lambda: http(port, f"/?f={d}")
    until(lambda: "Named by the contract" in drawn(), "the thread in a stack wasn't named")
    http(port, "/acts/rename", {"target": d, "words": "Kudu typed name"})
    until(lambda: "Kudu typed name" in drawn(), "Rename didn't rename the thread")
    respond(port, d, {"text": "Answered again.", "status": "done"})
    until(lambda: "Answered again." in drawn(), "the second answer wasn't drawn")
    pg = page(b, port, f"?f={d}"); pg.wait_for_timeout(2000); pg.close()
    assert "Kudu typed name" in drawn() and "Named by the contract" not in drawn(), "the namer replaced a name the person typed"


def find_fts(b, port):
    t = request(port, "zebracontract is the word to find")
    pg = page(b, port)
    pg.keyboard.press("/"); pg.wait_for_timeout(300); pg.keyboard.type("zebracontract"); rows_in(pg)
    until(lambda: pg.evaluate(f"[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.includes('#{t} '))"), "Find stack didn't list the thread")
    until(lambda: pg.evaluate(f"[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.includes('#{t} ') && /\\d+[smhd] .*ago: /.test(e.textContent))"), "Find stack didn't say how long ago the thread changed")
    pg.close()


def move_light(b, port):
    # A property the column you're on hands down to its cards makes the browser
    # work out every card's style on each move (n3 #4106).
    t = request(port, "a column to move into")
    pg = page(b, port, f"#col-{t}"); pg.wait_for_selector(".niri-col.here .card")
    changed = pg.evaluate("""() => {
      const names = new Set(), go = (o) => { for (const r of o.cssRules) { if (r.selectorText?.includes('.here')) for (const n of r.style) if (n.startsWith('--')) names.add(n); if (r.cssRules) go(r); } };
      for (const s of document.styleSheets) { try { go(s); } catch {} }
      const col = document.querySelector('.niri-col.here'), card = col.querySelector('.card'), read = () => [...names].map((n) => [n, getComputedStyle(card).getPropertyValue(n)]);
      const on = read(); col.classList.remove('here'); const off = read(); col.classList.add('here');
      return on.filter(([, v], i) => v !== off[i][1]).map(([n]) => n); }""")
    assert not changed, f"the column you're on hands its cards {changed}"
    pg.close()


def recent_undo(b, port):
    # Recent… lists the changes made on the board's pages, newest first, and
    # a row undoes its change (n3 #2873)
    t = request(port, "a thread to clear and bring back")
    respond(port, t, {"text": "Done.", "status": "done"})
    s = json.loads(http(port, "/stacks", {"name": "Recent's stack", "clips": []}))["id"]
    cs = [json.loads(http(port, "/clips", {"text": x, "stack": s}))["id"] for x in ("one", "two", "three")]
    clips = lambda: [str(x) for x in next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == str(s))["clips"]]
    cleared = lambda: next(c for c in cards(port) if str(c["id"]) == t)["cleared"]
    # the clanker's changes are made with curl, and aren't listed
    http(port, f"/clips/{cs[0]}", {"clip_text": "the clanker's rewrite", "quiet": True})
    pg = page(b, port, t)
    pg.keyboard.press("c")
    until(cleared, "C didn't clear the thread")
    pg.evaluate("([p, x]) => fetch(p, {method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify(x)})", [f"/stacks/{s}", {"drop": int(cs[1])}])
    until(lambda: str(cs[1]) not in clips(), "the document wasn't dropped")
    rows = lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice .lbl')].map((e) => e.firstChild.textContent)")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("recent"); rows_in(pg); pg.evaluate("(s) => [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s))?.click()", "Recent")
    got = until(lambda: len(rows()) >= 2 and rows(), "Recent… listed no changes")
    assert got[0].startswith(f"Dropped document #{cs[1]}") and got[1].startswith(f"Cleared #{t}"), f"Recent… listed {got}"
    assert not any("Edited" in r for r in got), f"Recent… listed the clanker's rewrite: {got}"
    pg.keyboard.press("Enter")
    until(lambda: clips() == [str(x) for x in cs], f"undoing the drop left the documents as {clips()}")
    pg.keyboard.type(f"Cleared #{t}"); rows_in(pg); pg.keyboard.press("Enter")
    until(lambda: not cleared(), "undoing the clear didn't bring the thread back")
    # Escape leaves Recent… for the menu, and again closes the menu
    shut = lambda: [pg.keyboard.press("Escape") or pg.wait_for_timeout(300) for _ in range(3) if not pg.evaluate("document.getElementById('niri-menu').hidden")]
    shut()
    # R opens Recent… straight from the board (n3 #5594)
    pg.keyboard.press("r")
    until(lambda: pg.evaluate("() => { const m = document.getElementById('niri-menu'), p = m.querySelector(':scope > p'); return !m.hidden && !p.hidden && p.textContent.trim(); }") == "Recent: pick a change to undo it", "R didn't open Recent…")
    # in the middle, over a dimmed board, where it stays as you undo (n3 #3609)
    mid = lambda: pg.evaluate("(() => { const m = document.getElementById('niri-menu'), s = document.getElementById('niri-scrim'), r = m.getBoundingClientRect(); return !m.hidden && m.classList.contains('mid') && !m.closest('.menu-slot') && !s.hidden && Math.abs(r.left + r.width / 2 - innerWidth / 2) < 2; })()")
    closed = lambda: pg.evaluate("document.getElementById('niri-menu').hidden && document.getElementById('niri-scrim').hidden")
    assert mid(), "R didn't open Recent… in the middle over a dimmed board"
    pg.keyboard.press("Escape"); until(closed, "Escape didn't close the Recent… that R opened")
    pg.evaluate("([p, x]) => fetch(p, {method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify(x)})", [f"/stacks/{s}", {"drop": int(cs[2])}])
    until(lambda: str(cs[2]) not in clips(), "the document wasn't dropped")
    pg.keyboard.press("r"); until(lambda: rows() and rows()[0].startswith(f"Dropped document #{cs[2]}"), "R didn't list the drop first")
    rows_in(pg); pg.keyboard.press("Enter"); until(lambda: str(cs[2]) in clips(), "Enter in Recent… didn't undo the drop")
    pg.wait_for_timeout(500); assert mid(), "Recent… left the middle after an undo"
    pg.mouse.click(5, 300); until(closed, "a press on the dimmed board didn't close Recent…")
    pg.keyboard.press("?"); pg.wait_for_timeout(300)
    said = pg.evaluate("[...document.querySelectorAll('#niri-keys tr')].find((tr) => tr.querySelector('kbd')?.textContent === 'R')?.cells[0].textContent")
    assert said == "Recent\u2026", f"the keys list names R {said!r}"
    pg.close()


def drafts_column(b, port):
    # a draft for each column, kept by the page (n3 #2825)
    a, z = request(port, "a thread holding a draft"), request(port, "a thread with an empty box")
    for t in (a, z): respond(port, t, {"text": "Done.", "status": "done"})
    pg = page(b, port, a)
    box = lambda: pg.evaluate("document.querySelector('#niri-menu input:not([type=hidden])').value")
    marked = lambda: pg.evaluate("[...document.querySelectorAll('#stack-tabs .stack-tab[data-draft]')].map((t) => t.dataset.id)")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("words for later"); pg.keyboard.press("Escape")
    until(lambda: a in marked(), f"the draft's tab has no pencil: {marked()}")
    pg.goto(f"http://127.0.0.1:{port}/{z}"); pg.wait_for_selector(".niri-col", timeout=15000); pg.wait_for_timeout(1200)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    assert box() == "", f"another column's menu opened with {box()!r}"
    # words that found a row are a search, not a draft
    pg.keyboard.type("find stack"); rows_in(pg); pg.evaluate("(s) => [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s))?.click()", "Find stack"); pg.wait_for_timeout(300)
    pg.keyboard.press("Escape"); pg.wait_for_timeout(200)
    assert box() == "", f"leaving Find stack brought back {box()!r}"
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    assert z not in marked(), f"the words that found Find stack were kept as a draft: {marked()}"
    until(lambda: a in marked(), f"after a reload the draft's tab has no pencil: {marked()}")
    pg.click("#drafts")
    until(lambda: box() == "words for later", f"the pencil didn't open the menu with the draft: {box()!r}")
    assert pg.evaluate("sessionStorage.getItem('niri-here')") == a, "the pencil didn't go to the draft's column"
    pg.keyboard.press("Enter")
    until(lambda: any(c["text"] == "words for later" and str(c.get("re")) == a for c in cards(port)), "sending the draft didn't follow up on its thread")
    until(lambda: a not in marked(), f"the sent draft's tab still has its pencil: {marked()}")
    # a cleared column takes its draft along, and brings it back (n3 #9603)
    pencil = lambda: pg.evaluate("!document.getElementById('drafts').hidden")
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("a second thought"); pg.keyboard.press("Escape")
    until(pencil, "a second draft didn't show the pencil")
    http(port, f"/clear/{a}", {})
    until(lambda: not pencil(), "the pencil stayed on for a draft whose column was cleared")
    http(port, f"/clear/{a}?undo=1", {})
    until(pencil, "the draft didn't come back with its column")
    pg.close()


def find_filter(b, port):
    # two threads that match alike, the first then cleared (n3 #4188)
    old = request(port, "wombatcontract alpha")
    new = request(port, "wombatcontract gamma")
    http(port, f"/clear/{old}", {})
    until(lambda: next((c for c in cards(port) if str(c["id"]) == old and c.get("cleared")), None), "the first thread didn't clear")
    # The clear files "Clear if settled." on the first thread (n3 #5845), so
    # the second gets a card after it, to be the thread changed last.
    until(lambda: any(str(c.get("re")) == old for c in cards(port)), "the clear filed no follow-up")
    respond(port, new, {"text": "Done.", "status": "done"})
    hits = lambda f: [h["target"] for h in json.loads(http(port, f"/search?q=wombatcontract&f={f}"))]
    until(lambda: hits("-cleared,-stashed") == [new], f"the usual filter's search didn't list only the open thread: {hits('-cleared,-stashed')}")
    until(lambda: hits("") == [new, old], f"with no filter, the thread changed last didn't come first: {hits('')}")
    pg = page(b, port)
    pg.keyboard.press("/"); pg.wait_for_timeout(300); pg.keyboard.type("wombatcontract"); rows_in(pg)
    until(lambda: pg.evaluate(f"[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.includes('#{new} '))"), "Find stack didn't list the open thread")
    # the cleared one, newer now, still comes after it, under a heading (n3 #8271)
    listed = lambda: pg.evaluate("[...document.querySelectorAll('#menu-rows > *')].map((e) => e.textContent.trim())")
    order = lambda *want: (lambda r: len(r) == len(want) and all(w in x for w, x in zip(want, r)))(listed())
    http(port, f"/clear/{old}", {}); respond(port, old, {"text": "Closed.", "status": "settled"})
    until(lambda: hits("") == [old, new], f"the cleared thread isn't the one changed last: {hits('')}")
    pg.keyboard.type(" "); rows_in(pg)
    until(lambda: order(f"#{new} ", "Hidden by the filter", f"cleared: #{old} "), f"Find stack didn't list the hidden thread last, under its heading: {listed()}")
    assert pg.evaluate("document.querySelector('#niri-menu .choice.picked')?.textContent.includes('#%s ')" % new), "Find stack didn't pick the first thread"
    pg.close()
    # on a board filtered by a tag that only a third thread has, both are
    # hidden, and picking the open one goes to it on the usual board
    other = request(port, "wombatcontracttag: another thread")
    until(lambda: on_board(port, other), "the tagged thread isn't on the board")
    pg = page(b, port, "?f=wombatcontracttag")
    pg.keyboard.press("/"); pg.wait_for_timeout(300); pg.keyboard.type("wombatcontract gamma"); rows_in(pg)
    until(lambda: order("Hidden by the filter", f"#{new} "), f"Find stack didn't list the hidden thread alone: {listed()}")
    assert pg.evaluate("document.getElementById('niri-menu').classList.contains('mid')"), "/ didn't list the hidden threads in the middle of the board (find.mid)"
    pg.keyboard.press("Enter")
    until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == new, "picking a thread the tag's filter hides didn't open it")
    assert "f=" not in pg.url, f"the page kept the filter that hides the thread: {pg.url}"
    pg.close()


def find_gone(b, port):
    keep = json.loads(http(port, "/clips", {"text": "## Kept\n\nThis document once said okapicontract."}))["id"]
    drop = json.loads(http(port, "/clips", {"text": "## Dropped\n\nThis document says gnucontract."}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": "Search history stack", "clips": [int(keep), int(drop)]}))["id"])
    http(port, f"/clips/{keep}", {"clip_text": "## Kept\n\nThis document says something else now.", "quiet": True})
    http(port, f"/stacks/{s}", {"drop": int(drop)})
    hits = lambda q: json.loads(http(port, f"/search?q={q}"))
    # the index takes in the edit when the columns actor redraws the
    # stack, a moment after it (n3 #4258), so wait for the old version
    old = until(lambda: next((h for h in hits("okapicontract") if h["target"] == f"s{s}" and h.get("version")), None), "an old version's words weren't found")
    assert old.get("version") == 1 and not old.get("dropped") and "words since removed" in old["title"], f"the old version's row was {old}"
    gone = until(lambda: next((h for h in hits("gnucontract") if h["target"] == f"s{s}" and h.get("dropped")), None), "a dropped document's words weren't found")
    assert gone.get("dropped") and "in a dropped document" in gone["title"], f"the dropped document's row was {gone}"
    pg = page(b, port, f"?f=s{s}")
    pg.keyboard.press("/"); pg.wait_for_timeout(300); pg.keyboard.type("okapicontract"); rows_in(pg)
    until(lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.includes('words since removed'))"), "Find stack didn't list the old version")
    pg.keyboard.press("Enter")
    until(lambda: "okapicontract" in (pg.evaluate(f"document.querySelector('#c-{keep} > .text')?.textContent") or ""), "the hit didn't open the document at its old version")
    pg.close()
    pg = page(b, port, f"?f=s{s}")
    pg.keyboard.press("/"); pg.wait_for_timeout(300); pg.keyboard.type("gnucontract"); rows_in(pg)
    until(lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].some((e) => e.textContent.includes('put back: '))"), "Find stack didn't offer to put the dropped document back")
    pg.keyboard.press("Enter")
    until(lambda: pg.evaluate(f"!!document.querySelector('#nc-s{s} > .stack-clips > .doc-card > #c-{drop}')"), "put back didn't return the document to the stack")
    pg.close()


def drop_clip(b, port):
    keep = json.loads(http(port, "/clips", {"text": "## Kept document"}))["id"]
    drop = json.loads(http(port, "/clips", {"text": "## The document to drop"}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": "Drop a document", "clips": [int(keep), int(drop)]}))["id"])
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    pg.click(f"#c-{drop} .card-head .who"); pg.wait_for_timeout(300)
    # it writes only which document it took out (n3 #3770), as the action every
    # device posts (n3 #5757)
    with pg.expect_request(lambda r: r.method == "POST" and "/acts/" in r.url) as sent:
        menu_click(pg, "Drop document")
    assert sent.value.url.endswith("/acts/drop") and json.loads(sent.value.post_data) == {"target": f"s{s}", "item": str(drop)}, f"Drop document wrote {sent.value.url} {sent.value.post_data}, not the one document"
    until(lambda: pg.evaluate(f"!document.getElementById('c-{drop}')"), "Drop document didn't take the document out of the stack")
    assert pg.evaluate(f"!!document.getElementById('c-{keep}')"), "Drop document took the other document too"
    pg.close()
    # so a document that joined the stack after the page drew it stays
    late = json.loads(http(port, "/clips", {"text": "## A later document", "stack": int(s)}))["id"]
    http(port, f"/stacks/{s}", {"drop": int(keep)})
    st = until(lambda: next((x for x in json.loads(http(port, "/stacks.json")) if str(x["id"]) == s and int(keep) not in x["clips"]), None), "a drop didn't take the document out")
    assert int(late) in st["clips"], "a drop took out a document that joined the stack after it"


def stack_ids(b, port):
    # Every stack is a list of ids (n3 #7081): a thread keeps one as a
    # stack does, so dropping, Add to and Move to run one path for both.
    def pick_row(pg, starts):
        until(lambda: pg.evaluate("(s) => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s)); if (r) r.click(); return !!r; }", starts), f"no row starting {starts!r}")
    listed = lambda t: next(c for c in cards(port) if str(c["id"]) == str(t)).get("clips") or []
    t = request(port, f"a thread a card is dropped from {time.time()}")
    r1 = respond(port, t, {"text": "The card to drop."})
    r2 = respond(port, t, {"text": "The card that stays.", "status": "done"})
    assert listed(t) == [int(t), int(r1), int(r2)], f"the thread doesn't list its cards in the order sent: {listed(t)}"
    # Drop card takes a card out of its thread, as a document out of a stack
    pg = page(b, port, t)
    pg.click(f"#c-{r1} .card-head .who"); pg.wait_for_timeout(300)
    with pg.expect_request(lambda r: r.method == "POST" and "/acts/" in r.url) as sent:
        menu_click(pg, "Drop card")
    assert sent.value.url.endswith("/acts/drop") and json.loads(sent.value.post_data) == {"target": t, "item": r1}, f"Drop card wrote {sent.value.url} {sent.value.post_data}"
    until(lambda: pg.evaluate(f"!document.querySelector('#nc-{t} #c-{r1}')"), "Drop card didn't take the card out of its thread")
    assert pg.evaluate(f"!!document.querySelector('#nc-{t} #c-{r2}')"), "Drop card took the other card too"
    assert listed(t) == [int(t), int(r2)], f"the thread's list still holds the dropped card: {listed(t)}"
    # Recent puts it back where it was
    row = json.loads(http(port, f"/acts.json?target={t}&pick=recent"))[0]
    assert row["label"] == f"Dropped card #{r1} from #{t} \u201c" + row["label"].split("\u201c", 1)[1], f"Recent's newest change isn't the drop: {row['label']!r}"
    http(port, "/acts/recent", {"target": t, "to": row["to"]})
    until(lambda: listed(t) == [int(t), int(r1), int(r2)], f"Recent didn't put the card back in its place: {listed(t)}")
    until(lambda: pg.evaluate(f"!!document.querySelector('#nc-{t} #c-{r1}')"), "the card put back isn't drawn in its thread")
    pg.close()
    # a share drops from Shared as any card does
    words = f"a share to drop {time.time()}"
    boundary = "n3ids"
    body = f"--{boundary}\r\nContent-Disposition: form-data; name=\"text\"\r\n\r\n{words}\r\n--{boundary}--\r\n".encode()
    urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/share", data=body, method="POST", headers={"Content-Type": f"multipart/form-data; boundary={boundary}"}), timeout=30).read()
    share = until(lambda: next((c for c in cards(port) if c["text"] == words), None), "the share wasn't stored")
    shared = str(share["re"])
    assert "drop" in [a["name"] for a in acts_of(port, shared, share["id"])], "a share has no Drop card"
    http(port, "/acts/drop", {"target": shared, "item": str(share["id"])})
    until(lambda: share["id"] not in listed(shared), "Drop card didn't take the share out of Shared")
    # Add to, with a stack's document picked, offers threads too, and the
    # thread draws the document after its cards
    s = stack(port, f"A stack its document leaves {time.time()}", clips=2)
    x, y = next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"]
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    pg.click(f"#c-{x} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Add to"); pg.wait_for_timeout(500); pick_row(pg, f"Add to #{t}")
    until(lambda: listed(t)[-1:] == [x], f"Add to didn't put the document in the thread: {listed(t)}")
    assert x in next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"], "Add to took the document out of its stack"
    pg.close()
    pg = page(b, port, t)
    until(lambda: pg.evaluate(f"!!document.querySelector('#nc-{t} #c-{x}')"), "the thread doesn't draw the document added to it")
    # Move to, with a thread's card picked, offers stacks too: the card
    # leaves its thread's list for the stack's
    pg.click(f"#c-{r2} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Move to"); pg.wait_for_timeout(500); pick_row(pg, "Move to A stack its document leaves")
    doc = lambda: next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"]
    until(lambda: int(r2) in doc() and int(r2) not in listed(t), f"Move to didn't move the card into the stack: {doc()}, {listed(t)}")
    pg.close()


def acts_of(port, target, item=""):
    # the server's one list of actions on a stack, and on a card or document in it
    return json.loads(http(port, f"/acts.json?target={target}&item={item}"))


def menu_labels(pg):
    # the open board menu's rows, without the keys drawn beside them
    return pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].map((e) => { const x = e.cloneNode(true); x.querySelectorAll('kbd').forEach((k) => k.remove()); return x.textContent.trim(); })")


def acts_same(b, port):
    # Every action on a stack is one list the server keeps (acts.nu), and
    # each device draws it (n3 #5757): the board's menu, the iPhone's sheet
    # and the Penstar's Actions page.
    name = f"A stack whose actions every device lists {time.time()}"
    t = request(port, "a thread whose actions every device lists")
    r = respond(port, t, {"text": "A finished answer.", "status": "done"})
    s = stack(port, name, clips=2, task=t)
    x, y = next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"]
    whole = lambda l: [a["label"] for a in l if a["of"] == "stack"]
    own = lambda l: [a["label"] for a in l if a["of"] == "item"]
    th, dc = whole(acts_of(port, t)), whole(acts_of(port, f"s{s}"))
    assert f"Take out of {name}" in th and not any(a.startswith("Take out of") for a in dc), f"Take out of is a thread's in a stack, and a stack's in none: {th} {dc}"
    plain = lambda l, kind: [a.replace(kind, "KIND") for a in l if not a.startswith("Take out of") and a not in ("Sleep…", "Render all…")]
    assert plain(th, "thread") == plain(dc, "stack"), f"a thread and a stack don't have the same actions: {th} {dc}"
    assert own(acts_of(port, t, r)) == ["Annotate", "Copy", "Fork", "Move to…", "Add to…", "Bookmark", "Drop card"], f"a card's own actions: {own(acts_of(port, t, r))}"
    assert own(acts_of(port, t, t)) == ["Annotate", "Copy", "Fork", "Bookmark"], f"a thread's first card moves with its thread: {own(acts_of(port, t, t))}"
    assert own(acts_of(port, f"s{s}", x)) == ["Edit", "Annotate", "Copy", "Follow up", "Fork", "Move to…", "Add to…", "Bookmark", "Render…", "Drop document"], f"a document's own actions: {own(acts_of(port, f's{s}', x))}"
    w = request(port, "a thread the clanker is working on")
    respond(port, w, {"text": "Working.", "status": "in-flight"})
    assert "Annotate" not in own(acts_of(port, w, w)), "a card is annotated while the clanker works on its thread"
    # the board's menu draws the list: Follow up is its box, and Recent its own
    pg = page(b, port, f"#col-{t}")
    pg.click(f"#c-{t} .card-head .who"); pg.wait_for_timeout(200); pg.keyboard.press("k")
    until(lambda: pg.query_selector(f"#nc-{t} > .stack-head.picked"), "K from the first card didn't pick the thread whole")
    pg.keyboard.press("ControlOrMeta+u")
    want = [a for a in th if a not in ("Follow up", "Recent…")]
    until(lambda: all(a in menu_labels(pg) for a in want), f"the board's menu doesn't hold the thread's actions: {want}")
    got = [a for a in menu_labels(pg) if a in want]
    assert got == want, f"the board's menu draws the thread's actions out of order: {got}"
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    # Rename and Bookmark on a thread, as on a stack
    menu_click(pg, "Rename")
    until(lambda: pg.evaluate("document.querySelector('#niri-menu input:not([type=hidden])').value") != "", "Rename on a thread didn't put its name in the box")
    pg.keyboard.press("ControlOrMeta+a"); pg.keyboard.type("A thread renamed from the menu"); pg.wait_for_timeout(200); pg.keyboard.press("Enter")
    until(lambda: "A thread renamed from the menu" in http(port, "/"), "Rename on a thread didn't rename it")
    pg.click(f"#c-{r} .card-head .who"); pg.wait_for_timeout(300)
    with pg.expect_request(lambda q: q.method == "POST" and q.url.endswith("/acts/bookmark")) as sent:
        menu_click(pg, "Bookmark")
    sent.value.response()
    until(lambda: int(r) in next((d for d in json.loads(http(port, "/stacks.json")) if d["name"] == "Bookmarks"), {"clips": []})["clips"], "Bookmark on a thread's card didn't put it in Bookmarks")
    # Annotate opens the picked card's editor, ready for words
    menu_click(pg, "Annotate")
    until(lambda: pg.evaluate(f"(() => {{ const f = document.querySelector('#c-{r} form'); return !!f && !f.hidden && !!f.querySelector('n3-vim')?.contains(document.activeElement); }})()"), "Annotate didn't open the card's editor")
    pg.keyboard.type(":q"); pg.keyboard.press("Enter")
    pg.close()
    # the iPhone's sheet draws the same list
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 844})
    ph = ctx.new_page()
    for k, l in ((t, whole(acts_of(port, t))), (s, dc)):
        ph.goto(f"http://127.0.0.1:{port}/{k}"); ph.click(".lone-acts [data-acts]")
        until(lambda: len(ph.eval_on_selector_all("#acts n3-acts button", "(bs) => bs.map((b) => b.textContent)")) > 2, f"Actions didn't open on the iPhone at /{k}")
        rows = ph.eval_on_selector_all("#acts n3-acts button", "(bs) => bs.map((b) => b.textContent)")
        assert rows == l + ["Cancel"], f"the iPhone's sheet at /{k} isn't the server's list: {rows} {l}"
    ctx.close()
    # the Penstar's Actions page draws it too, the stack's rows, then the
    # rows of the card or document at the top of the page shown, but for Follow
    # up and Annotate or Edit, which the Penstar does in ink on the page
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240})
    pen = ctx.new_page()
    ink = lambda l, of: [a["label"] for a in l if a["of"] == of and a["pick"] not in ("box", "own")]
    for k, key, item in ((t, t, r), (s, f"s{s}", x)):
        pen.goto(f"http://127.0.0.1:{port}/{k}/actions?p=1&c={item}")
        got = pen.evaluate("[...document.querySelectorAll('#flow > ul')].map((u) => [...u.querySelectorAll(':scope > li > :is(a, button) > span')].map((e) => e.textContent))")
        want = [ink(acts_of(port, key), "stack"), ink(acts_of(port, key, item), "item")]
        assert got == want, f"the Penstar's Actions page at /{k} isn't the server's list: {got} {want}"
    ctx.close()
    # Sleep… on the board lists the times, and a time puts the thread to
    # sleep; Wake, in Actions on it under the stashed filter, brings it back
    z = request(port, "a thread put to sleep from the menu")
    respond(port, z, {"text": "Done.", "status": "done"})
    pg = page(b, port, f"#col-{z}")
    menu_click(pg, "Sleep")
    until(lambda: pg.evaluate("(s) => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith(s)); if (r) r.click(); return !!r; }", "Sleep for 2 hours"), "Sleep\u2026 didn't list Sleep for 2 hours")
    until(lambda: not on_board(port, z) and on_board(port, z, "stashed"), "Sleep for 2 hours didn't put the thread to sleep")
    pg.close()
    pg = page(b, port, f"?f=stashed#col-{z}")
    menu_click(pg, "Wake")
    until(lambda: on_board(port, z), "Wake didn't bring the thread back")
    pg.close()


def acts_iphone(b, port):
    # On the iPhone a stack, a card and a document have the board's actions
    # (n3 #5757).
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 844})
    pg = ctx.new_page()
    rows = lambda: pg.eval_on_selector_all("#acts n3-acts button, #acts .acts-head", "(bs) => bs.map((b) => b.textContent)")
    def sheet(sel=".lone-acts [data-acts]"):
        pg.click(sel); until(lambda: pg.evaluate("document.getElementById('acts').open") and len(rows()) > 1, f"{sel} didn't open the sheet")
    def tap(label):
        until(lambda: label in rows(), f"the sheet has no {label!r}: {rows()}")
        pg.click(f"#acts button:text-is('{label}')")
    name = f"A stack tended on a phone {time.time()}"
    s = stack(port, name, clips=2)
    x, y = next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"]
    pg.goto(f"http://127.0.0.1:{port}/{s}")
    # Tag: a box narrows the tags, or makes a new one; Recent undoes it, and
    # stays on its list
    sheet(); tap("Tag…"); pg.fill("#acts input", "phonetag"); tap("Tag “phonetag”")
    until(lambda: on_board(port, f"s{s}", "phonetag"), "Tag on the iPhone didn't tag the stack")
    sheet(); tap("Recent…")
    until(lambda: any("phonetag" in r for r in rows()), f"Recent doesn't list the tag: {rows()}")
    pg.click("#acts button:has-text('phonetag')")
    until(lambda: not on_board(port, f"s{s}", "phonetag"), "a pick in Recent didn't undo the tag")
    assert pg.evaluate("document.getElementById('acts').open") and rows()[0] == "Recent", f"Recent didn't stay open on its list: {rows()}"
    pg.click("#acts button:text-is('Back')"); pg.click("#acts button:text-is('Cancel')")
    # Rename takes the new name in a box
    sheet(); tap("Rename…")
    assert pg.input_value("#acts input") == name, "Rename didn't hold the stack's name"
    # a read of the sheet's rows answered late, after the sheet moved on to
    # the box, draws nothing over it: one held back until the box shows
    held = []
    pg.route("**/acts.json*", lambda r: held.append(r) if not held else r.continue_())
    with pg.expect_request("**/acts.json*"): pg.click("#acts button:text-is('Back')")
    pg.click("#acts button:text-is('Cancel')")
    sheet(); tap("Rename…")
    with pg.expect_event("requestfinished", lambda q: q == held[0].request): held[0].continue_()
    pg.unroute("**/acts.json*")
    pg.evaluate("new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)))")
    assert rows()[:1] == ["Rename"] and pg.query_selector("#acts input"), f"a read answered late drew over Rename's box: the sheet is {rows()}"
    pg.fill("#acts input", name + " renamed"); pg.click("#acts form button")
    until(lambda: next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["name"] == name + " renamed", "Rename on the iPhone didn't rename the stack")
    # a document's own actions; Edit opens its editor, with its versions' arrows
    http(port, f"/clips/{x}", {"clip_text": "## A document with two versions"})
    pg.goto(f"http://127.0.0.1:{port}/{s}")
    sheet(f"#c-{x} .acts-act")
    # the sheet fills after it opens, so its rows are waited for whole
    until(lambda: rows() == [f"#{x}", "Edit", "Annotate", "Copy", "Follow up", "Fork", "Move to…", "Add to…", "Bookmark", "Render…", "Version before", "Version after", "Drop document", "Cancel"], f"a document's sheet: {rows()}")
    tap("Edit")
    until(lambda: pg.evaluate(f"(() => {{ const f = document.querySelector('#c-{x} form'); return !!f && !f.hidden && document.activeElement === f.querySelector('textarea'); }})()"), "Edit didn't open the document's editor, ready for words")
    assert pg.query_selector(f"#c-{x} .ver-step") is not None, "the iPhone's document has no arrows for its versions"
    pg.keyboard.press("Escape")
    # Drop document takes it out
    sheet(f"#c-{y} .acts-act"); tap("Drop document")
    until(lambda: int(y) not in next(d for d in json.loads(http(port, "/stacks.json")) if str(d["id"]) == s)["clips"], "Drop document on the iPhone didn't drop the document")
    # Follow up in a stack starts a thread in it
    words = f"a follow-up in a stack on a phone {time.time()}"
    pg.goto(f"http://127.0.0.1:{port}/{s}")
    sheet(); tap("Follow up")
    until(lambda: pg.evaluate(f"document.getElementById('follow-s{s}')?.open"), "Follow up didn't open its box in the stack")
    pg.fill(f"#follow-s{s} textarea", words); pg.click(f"#follow-s{s} form button[type=submit]")
    fu = until(lambda: next((c for c in cards(port) if c["text"] == words), None), "the follow-up in the stack wasn't sent")
    assert fu.get("focus", "").startswith(f"/{s}") and fu.get("about"), f"the follow-up didn't start a thread in the stack: {fu}"
    # a new request sent from the stack says it was sent from there
    text = f"a request sent from a stack on a phone {time.time()}"
    pg.goto(f"http://127.0.0.1:{port}/{s}")
    pg.click("#compose-open"); pg.fill("#compose textarea", text); pg.click("#compose form button[type=submit]")
    sent = until(lambda: next((c for c in cards(port) if c["text"] == text), None), "the request from the stack wasn't sent")
    assert sent.get("focus", "").startswith(f"/{s}"), f"the request doesn't say it was sent from the stack: {sent.get('focus')!r}"
    at(pg, f"/{sent['id']}", "a request sent on the iPhone didn't go to its thread")
    # a card's own: Fork opens the new thread
    t = request(port, "a thread forked on a phone")
    r = respond(port, t, {"text": "A card to fork.", "status": "done"})
    pg.goto(f"http://127.0.0.1:{port}/{t}")
    sheet(f"#c-{r} .acts-act")
    # the sheet fills after it opens, so its rows are waited for whole
    until(lambda: rows() == [f"#{r}", "Annotate", "Copy", "Fork", "Move to…", "Add to…", "Bookmark", "Drop card", "Cancel"], f"a card's sheet: {rows()}")
    tap("Fork")
    f = until(lambda: next((str(c["id"]) for c in cards(port) if str(c.get("from") or "") == r), None), "Fork on the iPhone made no thread")
    at(pg, f"/{f}", "Fork didn't open the new thread")
    # Move to lists the threads to pick from
    a = request(port, "a thread moved on a phone")
    pg.goto(f"http://127.0.0.1:{port}/{a}")
    sheet(); tap("Move to…")
    tap(until(lambda: next((l for l in rows() if l.startswith(f"Move to #{t}:")), None), f"Move to doesn't list #{t}: {rows()}"))
    until(lambda: str(next(c for c in cards(port) if str(c["id"]) == a).get("re")) == t, "Move to on the iPhone didn't move the thread")
    at(pg, f"/{t}", "Move to on the iPhone didn't go to the thread it moved to")
    # a choice picked on an ask answers it
    q = request(port, "a thread that asks on a phone")
    k = respond(port, q, {"text": "Which one?", "choices": ["This one", "That one"]})
    pg.goto(f"http://127.0.0.1:{port}/{q}")
    pg.click(f"#c-{k} .choice[data-v='This one']")
    until(lambda: (next(c for c in cards(port) if str(c["id"]) == k).get("answer") or "").startswith("This one"), "a choice picked on the iPhone didn't answer the ask")
    ctx.close()


def clear_stack_settled(b, port):
    # Clear on a stack asks the clanker to settle it, as on a thread, and
    # the request it files doesn't bring it back (n3 #5757).
    s = stack(port, f"A stack cleared and settled {time.time()}")
    pg = page(b, port, f"#col-s{s}")
    pg.keyboard.press("c")
    until(lambda: not on_board(port, f"s{s}"), "C didn't clear the stack")
    q = until(lambda: next((c for c in cards(port) if c["text"] == "Clear if settled." and c.get("focus") == f"/{s}"), None), "Clear on a stack filed no Clear if settled.")
    assert q.get("cleared"), "the Clear if settled. thread isn't cleared with its stack"
    pg.wait_for_timeout(1500)
    assert not on_board(port, f"s{s}") and on_board(port, f"s{s}", "cleared"), "the stack came back, or isn't under cleared"
    pg.close()
    pg = page(b, port, f"?f=cleared#col-s{s}")
    menu_click(pg, "Bring the stack back")
    until(lambda: on_board(port, f"s{s}"), "Bring the stack back didn't put it back")
    pg.close()


def bookmark(b, port):
    a = json.loads(http(port, "/clips", {"text": "## A document to come back to"}))["id"]
    c = json.loads(http(port, "/clips", {"text": "## Another document to come back to"}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": f"Reading {time.time()}", "clips": [int(a), int(c)]}))["id"])
    marks = lambda: next((x for x in json.loads(http(port, "/stacks.json")) if x["name"] == "Bookmarks"), None)
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    pg.click(f"#c-{a} .card-head .who"); pg.wait_for_timeout(300)
    with pg.expect_request(lambda r: r.method == "POST" and "/acts/" in r.url) as sent:
        menu_click(pg, "Bookmark")
    assert sent.value.url.endswith("/acts/bookmark") and json.loads(sent.value.post_data).get("item") == str(a), f"Bookmark wrote {sent.value.url} {sent.value.post_data}, not the picked document"
    # the post is answered before the page closes, as a close while it was
    # under way cancelled it on a slow host (n3 #5705)
    sent.value.response()
    pg.close()
    m = until(lambda: marks(), "Bookmark didn't make the Bookmarks stack")
    assert m["clips"] == [int(a)], f"the Bookmarks stack holds {m['clips']}, not the document"
    http(port, "/acts/bookmark", {"target": f"s{s}", "item": c})
    until(lambda: marks()["clips"] == [int(c), int(a)], f"a second bookmark didn't go on top: {marks()['clips']}")
    http(port, "/acts/bookmark", {"target": f"s{s}", "item": a})
    until(lambda: marks()["clips"] == [int(a), int(c)], f"bookmarking a document again didn't move it back to the top: {marks()['clips']}")
    # one document in both: it stays in its own stack
    assert int(a) in next(x for x in json.loads(http(port, "/stacks.json")) if str(x["id"]) == s)["clips"], "Bookmark took the document out of its own stack"
    # leftmost, even after a newer stack
    stack(port, f"Newer than the bookmarks {time.time()}")
    pg = b.new_page(viewport={"width": 1300, "height": 800}); pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector(".niri-col", timeout=15000)
    until(lambda: pg.evaluate("document.querySelector('#niri-cols > .niri-col')?.id") == f"nc-s{m['id']}", "the Bookmarks stack isn't the leftmost column")
    # a thread that comes to the front, new, answered or with a new card,
    # comes in just after it
    asks = request(port, f"a thread with an ask, beside the bookmarks {time.time()}")
    q = respond(port, asks, {"text": "Which one?", "status": "", "choices": ["This", "That"]})
    older = request(port, f"a thread that gets a card, beside the bookmarks {time.time()}")
    new = request(port, f"a new thread, beside the bookmarks {time.time()}")
    two = lambda: pg.evaluate("[...document.querySelectorAll('#niri-cols > .niri-col:not(.gone)')].slice(0, 2).map((c) => c.id)")
    for t, how, go in [(new, "a new thread", lambda: None), (asks, "an answered thread", lambda: http(port, f"/answer/{q}?c=0", {})), (older, "a thread with a new card", lambda: respond(port, older, {"text": "A new card.", "status": "done"}))]:
        go(); until(lambda: two() == [f"nc-s{m['id']}", f"nc-{t}"], f"{how} isn't the first column after Bookmarks: {two()}")
    pg.close()
    # renamed, it's an ordinary stack again, so the checks after this
    # one see the newest column first
    http(port, f"/stacks/{m['id']}", {"name": f"Bookmarks checked {time.time()}"})


def rename_doc(b, port):
    s = stack(port, f"A name to change {time.time()}")
    pg = page(b, port, f"?f=s{s}#col-s{s}")
    menu_click(pg, "Rename")
    box = "#niri-menu input:not([type=hidden])"
    assert pg.input_value(box).startswith("A name to change"), f"Rename didn't put the stack's name in the box: {pg.input_value(box)!r}"
    pg.fill(box, "A changed name"); pg.wait_for_timeout(300); pg.keyboard.press("Enter")
    until(lambda: next((x["name"] for x in json.loads(http(port, "/stacks.json")) if str(x["id"]) == s), None) == "A changed name", "Enter didn't save the new name")
    until(lambda: pg.evaluate(f"document.querySelector('#nc-s{s} .stack-head b')?.textContent.trim()") == "A changed name", "the stack's column doesn't show the new name")
    pg.close()


def stack_title(b, port):
    s = stack(port, "A long stack", clips=12)
    pg = page(b, port, f"#col-s{s}")
    # the stack's column is drawn a moment after the stack is made
    pg.wait_for_selector(f"#nc-s{s} .stack-head", timeout=10000)
    head = lambda: pg.evaluate(f"(() => {{ const c = document.getElementById('nc-s{s}'); return Math.round(c.querySelector('.stack-head').getBoundingClientRect().top - c.getBoundingClientRect().top); }})()")
    top = head()
    pg.evaluate(f"(() => {{ const c = document.getElementById('nc-s{s}'); const sc = c.querySelector('.stack-clips') || c; sc.scrollTop = 0; }})()"); pg.wait_for_timeout(300)
    at0 = head()
    pg.evaluate(f"(() => {{ const c = document.getElementById('nc-s{s}'); const sc = c.querySelector('.stack-clips') || c; sc.scrollTop = sc.scrollHeight / 2; }})()"); pg.wait_for_timeout(300)
    assert head() == at0 == top, f"the title moved: {top}, {at0}, {head()} px from the column's top"
    # the scroll bar has the column's padding to itself, beside the cards
    # (n3 #4230)
    t = request(port, "a thread's scroll bar"); pg.wait_for_selector(f"#nc-{t} .card", timeout=10000)
    for col in (f"s{s}", t):
        edge, gap = pg.evaluate(f"(() => {{ const c = document.getElementById('nc-{col}'), l = c.querySelector(':scope > :is(.stack-clips, .thread-cards)'), r = (e) => e.getBoundingClientRect().right; return [r(c) - r(l), r(l) - Math.max(...[...l.querySelectorAll('.card')].map(r))]; }})()")
        assert abs(edge) < 1 and gap > 9, f"{col}'s cards scroll in a box {edge} px from the column's edge, with {gap} px beside the cards"
    pg.close()


# reads a page's stream, looking at at, apart from any page: got fills with
# (when it came, its lines) for each event after the whole board
def follow_sse(port, at=""):
    import threading
    got, ready = [], threading.Event()
    def read():
        r = urllib.request.urlopen(f"http://127.0.0.1:{port}/sse?at={at}", timeout=30); ev = []
        while True:
            line = r.readline().decode()
            if not line: return
            if line.strip(): ev.append(line.rstrip("\n")); continue
            if ev and ready.is_set(): got.append((time.time(), ev))
            if any('id="niri-cols"' in l for l in ev): ready.set()
            ev = []
    threading.Thread(target=read, daemon=True).start()
    until(ready.is_set, "the stream sent no board")
    return got


def live_card(b, port):
    # one file stands in two stacks, and a tick on it reaches both on an open
    # page, each as that file and the stack's head, with no other file
    diff = lambda p: f"```diff\ndiff --git a/{p} b/{p}\n--- a/{p}\n+++ b/{p}\n@@ -1 +1 @@\n-old\n+new\n```"
    a, z = [int(json.loads(http(port, "/clips", {"text": diff(f"src/{x}.rs")}))["id"]) for x in ("ticked", "still")]
    s, t = [json.loads(http(port, "/stacks", {"name": n, "clips": [a, z]}))["id"] for n in ("Ticked here", "Ticked there")]
    until(lambda: all(f'id="sh-s{x}"' in h or f'id="sh-{x}"' in h for h in [http(port, f"/{t}")] for x in (s, t)), "the stacks weren't drawn")
    pg = page(b, port, f"{t}")
    ticked = lambda x: pg.locator(f"#nc-s{x} #c-{a} > .file-line input").is_checked() and pg.inner_text(f"#sh-{x} .files-viewed") == "1 of 2 files viewed"
    got = follow_sse(port, t)
    was = json.loads(http(port, f"/clips.json?only={a}"))[0]["hash"]
    http(port, "/viewed", {"clip": a, "hash": was, "viewed": True, "open": False})
    until(lambda: ticked(s) and ticked(t), "the tick didn't show in both stacks")
    until(lambda: sum(f'id="sh-{x}"' in "".join(ev) for x in (s, t) for _, ev in got) >= 2, "the stream didn't send both heads")
    sent = "\n".join(l for _, ev in got for l in ev)
    times = sent.count(f'id="c-{a}"')
    assert times == 2, f"the ticked file was sent {times} times, not once for each stack"
    assert f'id="c-{z}"' not in sent, "a file that wasn't ticked was sent"
    assert not any(f'id="nc-s{x}"' in sent for x in (s, t)), "a whole column was sent for a tick"
    pg.close()


def live_move(b, port):
    a = request(port, "a thread that moves to the front")
    z = request(port, "a newer thread")
    # its own threads and stack alone, by a tag of its own: another
    # check's stack, made a moment later on the same board, would come
    # first (n3 #7098)
    tag = f"livemove{os.getpid()}"
    for t in (a, z): http(port, "/tag", {"target": t, "tag": tag})
    pg = page(b, port, f"?f={tag},-cleared,-stashed#col-{z}")
    first = lambda: pg.evaluate("document.querySelector('#niri-cols > .niri-col:not(.gone)')?.dataset.thread")
    until(lambda: first() == z, f"the newer thread isn't first when the page opens: {first()}")
    pg.evaluate("window.__dup = 0; setInterval(() => { const ids = [...document.querySelectorAll('[id^=nc-]')].map(e => e.id); if (ids.length !== new Set(ids).size) window.__dup++; }, 16)")
    respond(port, a, {"text": "A new card.", "status": "done"})
    until(lambda: first() == a, "the thread with the new card didn't move to the front", timeout=5)
    pg.wait_for_timeout(800)
    n = pg.evaluate(f"document.querySelectorAll('#niri-cols > .niri-col:not(.gone)[data-thread=\"{a}\"]').length")
    assert n == 1, f"the thread is on the page {n} times"
    assert pg.evaluate("window.__dup") == 0, "two columns had the same id"
    # a stack moves to the front when a document in it changes; that it keeps
    # the place you scrolled it to (n3 #3252) is scroll.rules'
    clips = [json.loads(http(port, "/clips", {"text": f"## Document {i}\n\n" + "A line of the document. " * 40}))["id"] for i in range(8)]
    s = json.loads(http(port, "/stacks", {"name": "A stack that moves", "clips": clips}))["id"]
    http(port, "/tag", {"target": f"s{s}", "tag": tag})
    until(lambda: pg.evaluate(f"!!document.querySelector('#nc-s{s} .stack-clips')"), "the stack wasn't drawn")
    # request() finds its thread by the text, so a text scroll.rules sends too
    # tagged scroll.rules' thread when both ran on one board
    http(port, "/tag", {"target": request(port, "a thread newer than the stack that moves"), "tag": tag})
    until(lambda: first() != f"s{s}", f"a thread newer than the stack isn't first: {first()}")
    http(port, f"/clips/{clips[-1]}", {"clip_text": "## Document 7\n\nIt changed.", "quiet": True})
    until(lambda: first() == f"s{s}", "the stack with a changed document didn't move to the front", timeout=5)
    pg.close()


def row_still(b, port):
    # the column you're reading holds still while a thread comes to the
    # front, off to the left of the window, and when it's cleared (n3 #3640)
    o = request(port, "the oldest thread, last in the row")
    # with it, the row is longer than the window even on a board with no
    # terminal: a row that fits has no edge to stop at
    m = request(port, "a thread between them")
    a = request(port, "an older thread that gets a new card")
    z = request(port, "the thread being read")
    # its own threads alone, by a tag of its own: another check's stack,
    # made a moment later on the same board, would come first (n3 #7098)
    tag = f"rowstill{os.getpid()}"
    for t in (o, m, a, z): http(port, "/tag", {"target": t, "tag": tag})
    pg = page(b, port, f"?f={tag},-cleared,-stashed#col-{z}")
    first = lambda: pg.evaluate("document.querySelector('#niri-cols > .niri-col:not(.gone)')?.dataset.thread")
    until(lambda: first() == z, f"the thread being read isn't first when the page opens: {first()}")
    pg.wait_for_timeout(800)
    left = f"Math.round(document.querySelector('#nc-{z}').getBoundingClientRect().left)"
    gap = pg.evaluate("parseFloat(getComputedStyle(document.getElementById('niri-cols')).columnGap)")
    x = pg.evaluate(left)
    assert abs(x - gap) <= 2, f"the first column sits at {x}, not at the window's left edge at {gap}"
    pg.evaluate(f"window.__xs = new Set(); (function f() {{ window.__xs.add({left}); requestAnimationFrame(f); }})()")
    respond(port, a, {"text": "A new card.", "status": "done"})
    until(lambda: first() == a, "the thread with the new card didn't move to the front", timeout=5)
    pg.wait_for_timeout(800)
    http(port, f"/clear/{a}", {})
    until(lambda: first() == z, "the cleared thread is still first", timeout=5)
    pg.wait_for_timeout(800)
    xs = sorted(pg.evaluate("[...window.__xs]"))
    assert xs[0] >= x - 2 and xs[-1] <= x + 2, f"the column being read moved, between {xs[0]} and {xs[-1]}, from {x}"
    # Shift+L goes to the last column and stops it at the window's right
    # edge, and Shift+H the first at its left (n3 #3690). Where the board has
    # the clanker's terminal, after the last column, the terminal stops at the
    # edge, with the last column whole beside it (n3 #6918).
    here = lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread")
    last = lambda: pg.evaluate("[...document.querySelectorAll('#niri-cols > .niri-col:not(.gone)')].at(-1).dataset.thread")
    pg.keyboard.press("Shift+L")
    until(lambda: here() == last(), "Shift+L didn't go to the last column")
    right = "[Math.round((document.getElementById('clanker-col') || document.querySelector('.niri-col.here')).getBoundingClientRect().right), innerWidth, Math.round(document.querySelector('.niri-col.here').getBoundingClientRect().left)]"
    try: until(lambda: abs((lambda v: v[0] - (v[1] - gap))(pg.evaluate(right))) <= 2 and pg.evaluate(right)[2] >= 0, "", timeout=4)
    except AssertionError: y, w, x0 = pg.evaluate(right); raise AssertionError(f"the row ends at {y}, not at the window's right edge at {w - gap}, or the last column starts off screen, at {x0}")
    pg.keyboard.press("Shift+H")
    until(lambda: here() == str(z), "Shift+H didn't go back to the first column")
    try: until(lambda: abs(pg.evaluate(left) - gap) <= 2, "", timeout=4)
    except AssertionError: raise AssertionError(f"after Shift+H the first column sits at {pg.evaluate(left)}, not at the window's left edge at {gap}")
    pg.close()


def rec_take(b, port):
    # tests/rec.sh stands in for the recorder, so the test records no screen
    request(port, "a thread to record over")
    pg = page(b, port)
    pressed = lambda: pg.evaluate("document.getElementById('rec-btn').getAttribute('aria-pressed')") == "true"
    pg.click("#rec-btn")
    until(pressed, "the record button didn't show a take running")
    assert pg.evaluate("getComputedStyle(document.getElementById('rec-btn')).animationName") == "rec-flash", "the record button doesn't flash while a take runs"
    assert json.loads(http(port, "/rec"))["recording"], "the server doesn't know a take is running"
    pg.reload(); pg.wait_for_selector(".niri-col", timeout=15000)
    until(pressed, "a reload lost the running take")
    pg.click("#rec-btn")
    until(lambda: not pressed(), "the record button didn't stop")
    held = lambda: pg.evaluate("document.querySelector('.request-area form.send-box input[type=hidden]')?.value || ''")
    pg.fill(".request-area form.send-box input:not([type=hidden])", "Watch this take.")
    pg.press(".request-area form.send-box input:not([type=hidden])", "Enter")
    t = until(lambda: next((c for c in cards(port) if c["text"] == "Watch this take."), None), "the take wasn't sent")
    urls = t.get("images") or []
    video = next((u for u in urls if u.endswith("screen.mp4")), None)
    events = next((u for u in urls if u.endswith("events.jsonl")), None)
    assert video and events, f"the take sent {urls}"
    got = [json.loads(l) for l in http(port, events).splitlines()]
    assert got[1]["type"] == "key" and got[1]["key"] == "j", f"the events were {got}"
    pg2 = page(b, port, f"#col-{t['id']}")
    until(lambda: pg2.evaluate(f"!!document.querySelector('.niri-col[data-thread=\"{t['id']}\"] video')"), "the take's video isn't drawn as a player")
    pg2.close(); pg.close()


def video_keys(b, port):
    # the /design take: www/design-take/screen.mp4, with its key log beside it
    pg = b.new_page(viewport={"width": 1400, "height": 900})
    pg.goto(f"http://127.0.0.1:{port}/design/attachments"); pg.wait_for_selector("figure.video video", timeout=15000)
    v = pg.locator("figure.video video").last.element_handle()
    caps = lambda: pg.evaluate("(v) => [...v.closest('media-controller').querySelectorAll('.keycaps > .keycap')].map((k) => k.textContent)", v)
    # each cap as it drops in, with the video's time then, as a cap shows for
    # only 0.75 s; the video pauses as Command-U drops in, so a cap shows
    # when it is paused. past(t) counts the frames drawn since the video
    # passed t: the caps are drawn a frame at a time, so by the third, the
    # caps for the keys up to t have dropped in.
    pg.evaluate("""(v) => { window.capsDropped = []; window.capFrames = {};
      new MutationObserver((ms) => { for (const m of ms) for (const k of m.addedNodes) if (k.classList?.contains('keycap')) {
        window.capsDropped.push([k.textContent, v.currentTime]); if (k.textContent === '\u2318U') v.pause(); } }).observe(v.closest('media-controller'), {childList: true, subtree: true});
      (function count() { for (const t of [0.5, 2.3]) if (v.currentTime >= t) window.capFrames[t] = (window.capFrames[t] || 0) + 1; requestAnimationFrame(count); })();
      v.muted = true; v.play(); }""", v)
    past = lambda t: pg.evaluate(f"(window.capFrames[{t}] || 0) >= 3")
    dropped = lambda: pg.evaluate("window.capsDropped")
    until(lambda: past(0.5), "the take didn't play to its first key, l at 0.5s")
    first = dropped()[:1]
    assert first and first[0][0] == "l", f"the take's first key, l at 0.5s, didn't drop in as a key cap: the caps dropped in as {dropped()}"
    assert first[0][1] >= 0.45, f"a key cap came before its key was pressed, at {first[0][1]}s"
    until(lambda: past(2.3), "the take didn't play to Command-U, at 2.3s")
    assert "\u2318U" in [k for k, _ in dropped()], f"Command-U didn't show as one cap, \u2318U: the caps dropped in as {dropped()}"
    until(lambda: pg.evaluate("(v) => v.paused && v.closest('media-controller').querySelector('.keycaps').classList.contains('paused')", v), "the take's row of caps didn't take the pause")
    pg.wait_for_timeout(1000)
    assert "\u2318U" in caps(), "pausing didn't hold the key caps"
    pg.evaluate("(v) => { v.currentTime = 0.2; }", v)
    until(lambda: caps() == [], "a seek didn't clear the key caps")
    pg.close()


def video_inline(b, port):
    data = open(os.path.join(N3, "www", "design-take", "screen.mp4"), "rb").read()
    req = urllib.request.Request(f"http://127.0.0.1:{port}/upload?name=clip.mp4", data=data, method="POST", headers={"Content-Type": "video/mp4"})
    url = json.loads(urllib.request.urlopen(req, timeout=30).read())["url"]
    text = "Watch this recording."
    http(port, "/request", {"input": text, "input_images": url})
    t = until(lambda: next((str(c["id"]) for c in cards(port) if c["text"] == text), None), "request not stored")
    pg = page(b, port, f"#col-{t}")
    sel = f'.niri-col[data-thread="{t}"] video'
    until(lambda: pg.evaluate(f"!!document.querySelector('{sel}')"), "the video isn't drawn as a player")
    assert pg.evaluate(f"!!document.querySelector('.niri-col[data-thread=\"{t}\"] media-controller media-play-button') && !!customElements.get('media-controller')"), "the video isn't in the Mux player"
    # play() can leave its promise unsettled where the browser can't play the
    # file, and evaluate has no timeout of its own, so the wait gives up after
    # 5 seconds rather than holding its board for good (n3 #5680)
    said, played = pg.evaluate("""async (s) => { const v = document.querySelector(s); v.muted = true;
      const said = await Promise.race([v.play().then(() => 'played', (e) => `refused it: ${e.name}`), new Promise((r) => setTimeout(() => r('gave no answer in 5 s'), 5000))]);
      await new Promise((r) => setTimeout(r, 800)); return [said, v.currentTime]; }""", sel)
    assert played > 0.2, f"the video didn't play: play() {said}, and it reached {played}s"
    assert pg.evaluate(f"!!document.querySelector('.niri-col[data-thread=\"{t}\"] figure.video a[download]')"), "the sent video has no download link"
    # the clanker shows one in a card's Markdown the same way
    respond(port, t, {"text": f"Here it is zoomed.\n\n![the footer, zoomed]({url})", "status": "done"})
    until(lambda: pg.evaluate(f"document.querySelectorAll('.niri-col[data-thread=\"{t}\"] .text.md figure.video video').length") == 1, "a video in a card's Markdown isn't a player")
    assert pg.evaluate(f"!!document.querySelector('.niri-col[data-thread=\"{t}\"] .text.md figure.video a[download]')"), "a video in a card's Markdown has no download link"
    # a redraw of the column leaves the player as it was: still paused, and
    # its play button still plays (n3 #1875)
    first = f'.niri-col[data-thread="{t}"] figure.video'
    until(lambda: pg.evaluate(f"document.querySelector('{first} media-play-button')?.hasAttribute('mediapaused')"), "the player doesn't know the video is paused")
    respond(port, t, {"text": "A new card redraws the column.", "status": "done"}); pg.wait_for_timeout(2000)
    until(lambda: pg.evaluate(f"document.querySelector('{first} media-play-button')?.hasAttribute('mediapaused')"), "after a redraw, the player no longer knows the video is paused")
    pg.evaluate(f"document.querySelector('{first} video').muted = true")
    pg.click(f"{first} media-play-button"); pg.wait_for_timeout(1200)
    assert pg.evaluate(f"document.querySelector('{first} video').currentTime") > 0.3, "after a redraw, the player's play button didn't play the video"
    pg.close()


def clip_retype(b, port):
    # A Markdown document rewritten as html draws its HTML, as a badge in a
    # note does (n3 #5128).
    text = "## Reads\n\n<span class=\"retyped\">AA</span> and 9V."
    c = json.loads(http(port, "/clips", {"text": text}))["id"]
    s = json.loads(http(port, "/stacks", {"name": "A note to retype", "clips": [int(c)]}))["id"]
    pg = page(b, port, f"#col-s{s}")
    until(lambda: pg.evaluate(f"!!document.querySelector('#c-{c}') && document.querySelector('#c-{c}').textContent.includes('<span')"), "a Markdown document's HTML wasn't shown as text")
    http(port, f"/clips/{c}", {"clip_text": text, "quiet": True, "type": "html"})
    until(lambda: pg.evaluate(f"!!document.querySelector('#c-{c} span.retyped')"), "a document rewritten as html didn't draw its HTML")
    assert json.loads(http(port, f"/clips.json?only={c}"))[0].get("type") == "html", "the document's type didn't become html"
    pg.close()


def clip_types(b, port):
    # A document is drawn by a render of its type (types/): the one it names,
    # set by one POST /render that every view follows, else its type's
    # default, as is a name its type lacks. A card's type is any type with a
    # folder, and /design/types draws every render of every type.
    c = json.loads(http(port, "/clips", {"text": "## Kinds\n\n<span class=\"typed\">AA</span> and 9V.", "type": "html"}))["id"]
    s = json.loads(http(port, "/stacks", {"name": "A document drawn two ways", "clips": [int(c)]}))["id"]
    pg = page(b, port, f"#col-s{s}")
    drawn = f"!!document.querySelector('#c-{c} > .text span.typed')"
    shown = f"(document.querySelector('#c-{c} > .text pre code')?.textContent || '').includes('<span class=\"typed\">AA</span>')"
    named = lambda: json.loads(http(port, f"/clips.json?only={c}"))[0].get("render")
    until(lambda: pg.evaluate(drawn), "an html document didn't draw its HTML by its default render")
    http(port, "/render", {"clip": int(c), "render": "source"})
    until(lambda: pg.evaluate(shown) and not pg.evaluate(drawn), "the source render didn't show the document's text as written")
    assert named() == "source", f"the document names {named()!r} as its render, not source"
    assert '<span class="typed">' in json.loads(http(port, f"/clips.json?only={c}"))[0]["text"], "a render changed the document's text"
    http(port, "/render", {"clip": int(c), "render": "nosuch"})
    until(lambda: pg.evaluate(drawn), "a render its type lacks didn't draw the default")
    http(port, "/render", {"clip": int(c), "render": "source"})
    until(lambda: pg.evaluate(shown), "the source render didn't come back")
    http(port, "/render", {"clip": int(c), "render": ""})
    until(lambda: pg.evaluate(drawn), "an empty render's name didn't bring the default back")
    assert named() is None, f"the document still names {named()!r} as its render"
    # Render… in the Actions menu lists the type's renders, the one drawn
    # marked now, and one click switches it, as POST /render does.
    pg.click(f"#c-{c} .card-head .who"); pg.wait_for_timeout(300)
    menu_click(pg, "Render\u2026")
    row = lambda r: f"[...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Render as {r}'))"
    until(lambda: pg.evaluate(f"!!({row('default')}) && ({row('default')}).textContent.includes('now') && !({row('source')}).textContent.includes('now')"), "Render… didn't list default, marked now, and source")
    with pg.expect_request(lambda q: q.method == "POST" and "/acts/" in q.url) as sent:
        pg.evaluate(f"({row('source')}).click()")
    assert sent.value.url.endswith("/acts/render") and json.loads(sent.value.post_data) == {"target": f"s{s}", "item": str(c), "to": "source"}, f"Render as source wrote {sent.value.url} {sent.value.post_data}"
    until(lambda: pg.evaluate(shown) and not pg.evaluate(drawn), "Render as source in the menu didn't switch the document")
    assert named() == "source", f"the menu's Render as source named {named()!r}"
    http(port, "/render", {"clip": int(c), "render": ""})
    code, _ = post_status(port, "/render", {"clip": 999999, "render": "source"})
    assert code == 400, f"a render for no document answered {code}"
    pg.close()
    t = request(port, "a task answered in a type with no folder")
    code, answer = post_status(port, f"/respond/{t}", {"text": "Hi.", "type": "pdf", "status": "done"})
    assert code == 400 and "markdown" in answer and "html" in answer, f"a card of a type with no folder wasn't refused, naming the types: {code} {answer}"
    respond(port, t, {"text": "Hi.", "type": "Markdown", "status": "done"})
    labels = re.findall(r'<p class="label">([^<]*)', http(port, "/design/types"))
    want = [f"{d}, {os.path.splitext(f)[0]}" for d in sorted(os.listdir(os.path.join(N3, "types"))) if os.path.isdir(os.path.join(N3, "types", d)) for f in os.listdir(os.path.join(N3, "types", d)) if f.endswith(".nu")]
    missing = [w for w in want if not any(l.startswith(w) for l in labels)]
    assert want and not missing, f"/design/types draws no story for {missing} among {labels}"


# a file's own controls, in the one row over its diff (cards.html)
def file_press(p, c, what): p.locator(f"#c-{c} > .file-line " + {"arrow": "[aria-expanded]", "viewed": "input", "dots": ".acts-act"}[what]).click()


def clip_viewed(b, port):
    # A file's diff in a stack is marked viewed, and opened or collapsed,
    # each on its own, kept by the board, so every page shows the same; a
    # mark is for the diff it was made on.
    diff = lambda p, line: f"```diff\ndiff --git a/{p} b/{p}\n--- a/{p}\n+++ b/{p}\n@@ -1,2 +1,2 @@\n-old\n--- gone\n+{line}\n```"
    long = "backend/burrow/src/browse/framework/render/toolbar/page_header.rs"
    a, z, note, w = [int(json.loads(http(port, "/clips", {"text": x}))["id"]) for x in (diff("src/wombat.rs", "dig"), diff("src/tunnel.rs", "deep"), "Notes, and\n\n" + diff("src/no.rs", "no"), diff(long, "first"))]
    http(port, f"/clips/{w}", {"clip_text": diff(long, "second"), "quiet": True})
    s = json.loads(http(port, "/stacks", {"name": "Diffs to look over", "clips": [a, z, note, w]}))["id"]
    pg = page(b, port, f"#col-s{s}")
    look = lambda p, c: p.evaluate("""(c) => { const k = document.querySelector(`#c-${c}`), l = k?.querySelector(':scope > .file-line'), t = k?.querySelector(':scope > .text'); return l && {path: l.querySelector('.file-path').textContent, counts: [...l.querySelectorAll('.file-counts > span')].map((x) => x.textContent), viewed: l.querySelector('input').checked, open: t.getClientRects().length > 0 && l.querySelector('[aria-expanded]').getAttribute('aria-expanded') === 'true'}; }""", c)
    stands = lambda p, c, viewed, opened, what: until(lambda: (lambda v: v and v["viewed"] == viewed and v["open"] == opened)(look(p, c)), what)
    until(lambda: look(pg, a), "a file's diff has no head of its own")
    got = look(pg, a)
    assert got == {"path": "src/wombat.rs", "counts": ["+1", "\u22122"], "viewed": False, "open": True}, f"a file's diff starts as {got}"
    # one row, a long path cut from the left, on the board and the iPhone
    row = lambda p, c: p.evaluate("""(c) => { const l = document.querySelector(`#c-${c} > .file-line`), f = l.querySelector('.file-path'), y = [...l.children].filter((x) => x.getClientRects().length).map((x) => { const r = x.getBoundingClientRect(); return (r.top + r.bottom) / 2; }), n = f.querySelector('bdi').getBoundingClientRect(), o = f.getBoundingClientRect();
      return {level: Math.max(...y) - Math.min(...y) < 3, over: l.scrollWidth > l.clientWidth, cut: n.left < o.left - 1, end: Math.abs(n.right - o.right) < 2, title: f.title, high: l.getBoundingClientRect().height}; }""", c)
    v = row(pg, a); assert v["level"] and not v["over"] and not v["cut"] and v["title"] == "src/wombat.rs", f"a file's head isn't one row: {v}"
    # the box is as tall as the word's capital, on its line, and nearer the
    # word than the counts (n3 #3690)
    box = pg.evaluate("""(c) => { const l = document.querySelector(`#c-${c} > .file-line`), w = l.querySelector('label'), i = w.querySelector('input'), at = w.appendChild(document.createElement('i')), r = document.createRange(); r.selectNode(i.nextSibling);
      const q = i.getBoundingClientRect(), v = {tall: q.height / parseFloat(getComputedStyle(w).fontSize), foot: q.bottom - at.getBoundingClientRect().bottom, word: r.getBoundingClientRect().left - q.right, counts: q.left - l.querySelector('.file-counts').getBoundingClientRect().right}; at.remove(); return v; }""", a)
    assert abs(box["tall"] - 0.7) < 0.05 and abs(box["foot"]) < 0.6 and 0 < box["word"] < box["counts"] / 1.5, f"the Viewed box isn't level with its word, or is far from it: {box}"
    assert look(pg, note) is None, "a note with a diff in it got a file's head"
    # the stack's head counts its files, not its note, and those viewed
    counted = lambda says: until(lambda: pg.locator(f"#sh-{s} .files-viewed").all_inner_texts() == [says], f"the stack's head doesn't say {says}")
    counted("0 of 3 files viewed")
    file_press(pg, a, "viewed"); stands(pg, a, True, False, "Viewed didn't mark the file and collapse it"); counted("1 of 3 files viewed")
    picked = lambda: pg.evaluate("[...document.querySelectorAll('.niri-col.here .card.picked')].map((k) => k.id)")
    file_press(pg, z, "viewed"); until(lambda: picked() == [f"c-{z}"], "Viewed didn't pick its file"); stands(pg, z, True, False, "Viewed didn't mark the second file")
    file_press(pg, z, "viewed"); stands(pg, z, False, False, "unchecking Viewed did more than take the mark off"); file_press(pg, z, "arrow"); stands(pg, z, False, True, "the second file didn't open again")
    stands(pg, z, False, True, "marking one file viewed changed another")
    file_press(pg, a, "arrow"); stands(pg, a, True, True, "a viewed file didn't open and stay viewed")
    file_press(pg, z, "arrow"); stands(pg, z, False, False, "a file not viewed didn't collapse without being marked")
    file_press(pg, a, "viewed"); stands(pg, a, False, True, "unchecking Viewed didn't take the mark off and leave the file open"); counted("0 of 3 files viewed")
    file_press(pg, a, "viewed"); stands(pg, a, True, False, "the file couldn't be marked again")
    # a click fades the diff before the server answers, pulses it after a
    # second, and folds it up when the answer comes; a refused one lifts it
    file_press(pg, z, "arrow"); stands(pg, z, False, True, "the second file didn't open"); pg.wait_for_timeout(500)
    held = []; pg.route("**/viewed", lambda route: held.append(route))
    shade = lambda: pg.evaluate("(c) => { const k = document.querySelector(`#c-${c}`), t = k.querySelector(':scope > .text'); return [+getComputedStyle(t).opacity, +getComputedStyle(k.querySelector('.file-line')).opacity, t.offsetHeight]; }", z)
    full = shade()[2]
    file_press(pg, z, "viewed"); pg.wait_for_timeout(300)
    v = shade(); assert abs(v[0] - 0.2) < 0.02 and v[1] == 1 and v[2] == full, f"a click on Viewed didn't fade the diff alone, before the server answered: {v}"
    pg.wait_for_timeout(1200)
    v = [(pg.wait_for_timeout(90), shade()[0])[1] for _ in range(12)]; assert max(v) > 0.33 and min(v) < 0.27, f"the faded diff didn't pulse after a second without an answer: {v}"
    held.pop().fulfill(status=500, body="no"); until(lambda: shade()[0] == 1, "a click the server refused left the diff faded")
    stands(pg, z, False, True, "a click the server refused changed the file")
    # the fold is read from the move it was given: a loaded machine draws few of its frames
    pg.evaluate("(c) => { window.H = []; const t = document.querySelector(`#c-${c} > .text`), was = t.animate; t.animate = function (k, o) { if (k.height) H.push([k.height.map(parseFloat), o.duration, t.hidden]); return was.call(this, k, o); }; }", z)
    file_press(pg, z, "viewed"); until(lambda: held, "Viewed posted nothing"); held.pop().continue_(); stands(pg, z, True, False, "Viewed didn't collapse the file once the server answered")
    until(lambda: shade()[2] == 0, "the collapsed diff kept its height")
    folds = pg.evaluate("H"); assert len(folds) == 1 and folds[0][0] == [full, 0] and folds[0][1] > 0 and folds[0][2], f"the diff didn't fold up from its height, {full}, when the answer came: {folds}"
    pg.unroute("**/viewed"); file_press(pg, z, "viewed"); stands(pg, z, False, False, "unchecking Viewed did more than take the mark off")
    # its dots pick it, whichever was picked, so Cmd+U holds all its actions
    file_press(pg, w, "dots"); rows_in(pg); pg.keyboard.press("Escape"); pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    menu = pg.locator("#niri-menu").inner_text()
    assert f"Document #{w}" in menu and all(x in menu for x in ("Edit", "Annotate", "Copy", "Fork", "Version before", "Version after")), f"Cmd+U after the dots opened {menu!r}"
    pg.locator("#niri-menu .choice", has_text="Version before").click()
    until(lambda: "Version 1 of 2" in pg.locator(f"#c-{w} > .text").inner_text(), "Version before didn't show the version before")
    menu_click(pg, "Version after")
    until(lambda: "Version 1 of 2" not in pg.locator(f"#c-{w} > .text").inner_text(), "Version after didn't put the newest back")
    menu_click(pg, "Edit")
    until(lambda: pg.locator(f"#c-{w} > form :is(textarea, n3-vim)").count() == 1, "Edit didn't open the document's editor")
    again = page(b, port, f"#col-s{s}")
    stands(again, a, True, False, "a new page didn't show the file viewed and collapsed"); stands(again, z, False, False, "a new page didn't show the other file collapsed")
    again.close()
    ph = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 800}).new_page(); ph.goto(f"http://127.0.0.1:{port}/{s}")
    stands(ph, a, True, False, "the iPhone didn't show the file viewed and collapsed")
    v = row(ph, w); assert v["level"] and not v["over"] and v["cut"] and v["end"] and v["title"] == long and v["high"] < 48, f"a long path didn't keep the file's head to one row, its name showing: {v}"
    # the dots open the document's own actions, with its number
    file_press(ph, w, "dots"); until(lambda: ph.locator("dialog.phone-sheet[open] .acts-head", has_text=f"#{w}").count() == 1, "the dots on the iPhone didn't open the actions on that document")
    until(lambda: {"Edit", "Annotate", "Copy", "Fork", "Version before", "Version after", "Render\u2026"} <= set(ph.locator("dialog.phone-sheet[open] button").all_text_contents()), "the dots' sheet lacks one of the document's actions")
    ph.locator("dialog.phone-sheet[open] button", has_text="Version before").click()
    until(lambda: "Version 1 of 2" in ph.locator(f"#c-{w} > .text").inner_text(), "Version before on the iPhone didn't show the version before")
    file_press(ph, a, "arrow"); stands(ph, a, True, True, "Open on the iPhone didn't open the file"); stands(pg, a, True, True, "a file opened on the iPhone stayed collapsed on the board")
    ph.context.close()
    # a push rewrites the document: a changed diff starts afresh, and one that
    # didn't change keeps its mark
    was = json.loads(http(port, f"/clips.json?only={a}"))[0]["hash"]
    http(port, f"/clips/{a}", {"clip_text": diff("src/wombat.rs", "dig deeper"), "quiet": True})
    stands(pg, a, False, True, "a changed diff kept its viewed mark"); stands(pg, z, False, False, "a diff that didn't change lost how it stood")
    # a click made on the old diff, arriving late, marks nothing
    http(port, "/viewed", {"clip": a, "hash": was, "viewed": True, "open": False}); pg.wait_for_timeout(800)
    stands(pg, a, False, True, "a mark made on the old diff was put on the new one")
    code, _ = post_status(port, "/viewed", {"clip": a, "viewed": "yes"})
    assert code == 400, f"a mark that is neither true nor false answered {code}"
    pg.close()


def clip_sticky(b, port):
    # The head of a file's diff stays in view for as long as the file does.
    diff = lambda p: f"```diff\ndiff --git a/{p} b/{p}\n--- a/{p}\n+++ b/{p}\n@@ -0,0 +1,120 @@\n" + "\n".join(f"+line {n}" for n in range(120)) + "\n```"
    # where a file's head stands under the top of what scrolls, and what is drawn at its middle
    look = lambda p, c: p.evaluate("""(c) => { const k = document.querySelector(`#c-${c}`), l = k?.querySelector(':scope > .file-line'); if (!l) return null;
      let s = k.parentElement; while (s && !(s.scrollHeight > s.clientHeight && /auto|scroll/.test(getComputedStyle(s).overflowY))) s = s.parentElement;
      const r = l.getBoundingClientRect(), t = s && s !== document.documentElement && s !== document.body ? s.getBoundingClientRect().top : document.querySelector('.phone-head')?.getBoundingClientRect().bottom ?? 0, at = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      return {y: Math.round(r.top - t), card: Math.round(k.getBoundingClientRect().top - t), on: !!at && l.contains(at), open: !k.querySelector(':scope > .text').hidden}; }""", c)
    down = lambda p, c, dy: p.evaluate("""([c, dy]) => { const k = document.querySelector(`#c-${c}`); let s = k.parentElement; while (s && !(s.scrollHeight > s.clientHeight && /auto|scroll/.test(getComputedStyle(s).overflowY))) s = s.parentElement;
      s ??= document.scrollingElement; const t = s === document.scrollingElement ? 0 : s.getBoundingClientRect().top; s.scrollBy({top: k.getBoundingClientRect().top - t + dy, behavior: 'instant'}); }""", [c, dy])
    for where in ("the board", "the iPhone"):
        # files of its own, as a file collapsed on one page collapses on the other
        a, z = [int(json.loads(http(port, "/clips", {"text": diff(p)}))["id"]) for p in ("src/wombat.rs", "src/tunnel.rs")]
        s = json.loads(http(port, "/stacks", {"name": f"Long diffs on {where}", "clips": [a, z]}))["id"]
        if where == "the board": pg = page(b, port, f"#col-s{s}")
        else: pg = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 800}).new_page(); pg.goto(f"http://127.0.0.1:{port}/{s}")
        until(lambda: look(pg, z), f"{where} drew no head over a file's diff")
        down(pg, a, 700)
        v = until(lambda: (lambda v: v["y"] == 0 and v)(look(pg, a)), f"on {where} a file's head didn't stay at the top of the view")
        assert v["on"] and v["card"] < -600, f"on {where} the diff was drawn over the file's line: {v}"
        down(pg, z, 700)
        v = until(lambda: (lambda v: v["y"] == 0 and v)(look(pg, z)), f"on {where} the next file's head didn't take the top")
        assert v["on"] and look(pg, a)["y"] < 0, f"on {where} the first file's head stayed past its file"
        file_press(pg, z, "arrow")
        until(lambda: not look(pg, z)["open"], f"on {where} the file didn't collapse")
        until(lambda: 0 <= look(pg, z)["card"] < 700, f"on {where} collapsing a file from partway down left it out of view")
        file_press(pg, z, "arrow"); until(lambda: look(pg, z)["open"], f"on {where} the file didn't open again")
    pg.context.close()


def diff_colours(b, port):
    diff = lambda p, n: f"```diff\ndiff --git a/{p} b/{p}\n--- a/{p}\n+++ b/{p}\n@@ -1,3 +1,2 @@\n fn depth() {{\n-    let dig = 1;\n--- gone\n+    let dig = {n};\n```"
    def made(k):
        a, z = [int(json.loads(http(k, "/clips", {"text": t}))["id"]) for t in (diff("src/burrow.rs", 2), diff("src/nest.rs", 5))]
        return a, z, json.loads(http(k, "/stacks", {"name": "Diffs in colour", "clips": [a, z]}))["id"]
    look = lambda p, c: p.evaluate("""(c) => { const f = document.querySelector(`#c-${c} > .text figure.diff`); if (!f) return null;
      const col = (e) => e && getComputedStyle(e).color, back = (e) => e && getComputedStyle(e).backgroundColor, add = f.querySelector('.row.add');
      return {rows: f.querySelectorAll('.row').length, text: f.querySelector('code').textContent, removed: f.querySelectorAll('code :is(.row.del, .removed)').length, keyword: col(add?.querySelector('.storage')), plain: col(add?.querySelector('.code')),
              words: [...f.querySelectorAll('.dw')].map((w) => w.textContent), marked: !!add && back(add.querySelector('.dw')) !== back(add), no: [...(add?.querySelectorAll('.no') ?? [])].map((n) => n.textContent)}; }""", c)
    def coloured(p, c, n, what):
        v = until(lambda: (lambda v: v and v["words"] and f"let dig = {n};" in v["text"] and v)(look(p, c)), what)
        assert v["keyword"] != v["plain"] and v["words"] == ["1", str(n)] and v["marked"] and v["no"] == ["", "2"] and v["removed"] == 2 and "-- gone" in v["text"], f"{what}: {v}"
    a, z, s = made(port)
    http(port, "/viewed", {"clip": z, "hash": json.loads(http(port, f"/clips.json?only={z}"))[0]["hash"], "open": False})
    pg = page(b, port, f"#col-s{s}")
    coloured(pg, a, 2, "a diff in view didn't show its code in colour")
    file_press(pg, z, "arrow")
    coloured(pg, z, 5, "an opened file's diff wasn't coloured")
    # Open redrew the column; a mark redraws it again
    pg.evaluate("(c) => { document.querySelector(`#c-${c} figure.diff`).n3kept = true; }", a)
    file_press(pg, z, "viewed")
    until(lambda: pg.evaluate(f"!!document.querySelector('#c-{z} .file-line input[checked]')"), "the mark didn't redraw the column")
    coloured(pg, a, 2, "a redraw of the column took the colour off a diff")
    assert pg.evaluate("(c) => !!document.querySelector(`#c-${c} figure.diff`).n3kept", a), "a redraw of the column drew a diff that didn't change again"
    http(port, f"/clips/{a}", {"clip_text": diff("src/burrow.rs", 3), "quiet": True})
    coloured(pg, a, 3, "a changed diff didn't show its new code in colour")
    pg.evaluate(f"n3Own(document.querySelector('#c-{a}'), 'before')")
    coloured(pg, a, 2, "the version before didn't show its code in colour")
    pg.close()
    ph = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 800}).new_page(); ph.goto(f"http://127.0.0.1:{port}/{s}")
    coloured(ph, a, 3, "the iPhone didn't show a diff's code in colour")
    ph.context.close()
    store = os.path.join(WORK, "plaindiff"); shutil.rmtree(store, ignore_errors=True)
    p = start(store, os.path.join(WORK, "plaindiff.log"), env={"N3_DIFF": ""}); k = p.port
    try:
        a, _, s = made(k)
        pg = page(b, k, f"#col-s{s}")
        until(lambda: look(pg, a), "a board without nu_plugin_diff didn't draw a diff"); pg.wait_for_timeout(1000)
        v = look(pg, a)
        assert v["rows"] == 5 and v["keyword"] is None and v["no"] == ["", "2"] and v["removed"] == 2 and "let dig = 2;" in v["text"], f"a board without nu_plugin_diff drew a diff as {v}"
        # nor does it offer to ignore whitespace, with both texts there
        sides(k, a, "src/burrow.rs", "a\n", " a\n")
        offers = [r["label"] for r in json.loads(http(k, f"/acts.json?pick=render&target=s{s}&item={a}"))]
        assert offers == ["Render as default", "Render as source"], f"a board without nu_plugin_diff offers {offers}"
        pg.close()
    finally: p.terminate(); p.wait()


def dots_menu(b, port):
    # The dots on a file's diff open the board's menu under them, at the
    # file's few actions (n3 #2674).
    diff = lambda p, n: f"```diff\ndiff --git a/{p} b/{p}\n--- a/{p}\n+++ b/{p}\n@@ -1 +1,{n} @@\n-old\n" + "\n".join(f"+line {i}" for i in range(n)) + "\n```"
    a, z = [int(json.loads(http(port, "/clips", {"text": diff(p, n), "type": "diff"}))["id"]) for p, n in (("src/den.rs", 14), ("src/dune.rs", 60))]
    sides(port, a, "src/den.rs", "a\n", " a\nb\n")
    s = json.loads(http(port, "/stacks", {"name": "Files with dots", "clips": [a, z]}))["id"]
    pg = page(b, port, f"#col-s{s}"); pg.set_viewport_size({"width": 1400, "height": 900})
    look = lambda: pg.evaluate("""() => { const m = document.getElementById('niri-menu'), q = (x) => m.querySelector(x), r = m.getBoundingClientRect(), l = q('.picked')?.getBoundingClientRect(), on = document.activeElement;
      return {open: !m.hidden, box: [r.left, r.top, r.right, r.bottom], rows: [...m.querySelectorAll('.choice')].map((x) => (x.querySelector('.lbl') || x).firstChild.textContent + (x.dataset.do ? '' : ' *')), lit: q('.picked')?.firstChild.textContent, above: l && l.top - r.top,
              typing: q('.send-box').offsetHeight, over: [[r.left + 9, r.top + 9], [r.right - 9, r.bottom - 9]].every(([x, y]) => m.contains(document.elementFromPoint(x, y))), long: m.scrollHeight > m.clientHeight, dots: on.matches('.acts-act') ? on.closest('.card').id : null}; }""")
    at = lambda c: pg.evaluate("(c) => { const r = (x) => document.querySelector(`#nc-s%s #c-${c} > .file-line${x}`).getBoundingClientRect(); return [r(' .acts-act').right, r('').top, r('').bottom]; }" % s, c)
    opened = lambda c: (file_press(pg, c, "dots"), rows_in(pg))
    closed = lambda c, what: until(lambda: (lambda v: not v["open"] and v["dots"] == f"c-{c}")(look()), what)
    few = ["Annotate", "Copy", "Fork", "Bookmark"]
    opened(z); v = look()
    assert v["rows"] == [*few, "Render as default *", "Render as source"] and v["lit"] == "Annotate" and not v["typing"], f"the dots' menu holds {v}"
    file_press(pg, z, "dots"); closed(z, "the dots pressed again didn't close the menu")
    # another file's dots move the menu there, with that file's rows
    opened(z); opened(a); v = look(); right, _, foot = at(a)
    assert v["rows"][4:] == ["Render as default *", "Render as ignore-whitespace", "Render as source"], f"a file with both its texts offers {v['rows']}"
    assert abs(v["box"][2] - right) < 2 and abs(v["box"][1] - foot) < 8 and v["over"], f"the menu isn't under the dots, over everything: {v}, the dots end at {right}, {foot}"
    assert abs(v["above"]) < 1, f"{v['above']} px of the menu shows above its first row"
    pg.keyboard.press("Escape"); closed(a, "Escape didn't close the menu and go back to the dots")
    opened(a); pg.mouse.click(*pg.evaluate(f"(() => {{ const r = document.querySelector('#nc-s{s} .stack-head').getBoundingClientRect(); return [r.left + 5, r.top + 5]; }})()")); closed(a, "a press elsewhere didn't close the menu and go back to the dots")
    # the arrows and Enter pick a render, marked from then on
    opened(a); pg.keyboard.press("ArrowUp"); pg.keyboard.press("ArrowUp"); pg.keyboard.press("Enter"); closed(a, "a picked render didn't close the menu")
    until(lambda: json.loads(http(port, f"/clips.json?only={a}"))[0].get("render") == "ignore-whitespace", "the render picked wasn't kept")
    opened(a); assert look()["rows"][4:] == ["Render as default", "Render as ignore-whitespace *", "Render as source"], f"the menu marks {look()['rows']}"
    # a column redrawn under it leaves it open where it was
    http(port, f"/clips/{z}", {"clip_text": diff("src/dune.rs", 61), "type": "diff", "quiet": True})
    until(lambda: "+61" in pg.locator(f"#c-{z} > .file-line").inner_text(), "the column wasn't redrawn")
    v = look(); assert v["open"] and abs(v["box"][2] - at(a)[0]) < 2, f"a redraw moved or closed the menu: {v}"
    pg.keyboard.press("Escape")
    # with the same file in two columns, it acts on the card whose dots were
    # pressed
    f = json.loads(http(port, "/acts/fork", {"target": f"s{s}", "item": str(z)}))["go"]
    for col in (f, f"s{s}"):
        d = pg.locator(f"#nc-{col} #c-{z} > .file-line .acts-act"); d.wait_for(); d.click(); rows_in(pg)
        # the column can still be sliding into view, and the menu trails the
        # dots by a frame until it stops
        off = "(e) => Math.abs(document.getElementById('niri-menu').getBoundingClientRect().right - e.getBoundingClientRect().right)"
        until(lambda: pg.evaluate(off, d.element_handle()) < 2, f"the menu isn't at the dots in {col}")
        pg.keyboard.press("Enter")
        until(lambda: pg.evaluate(f"document.querySelector('#nc-{col} #c-{z} > form n3-vim')?.contains(document.activeElement)"), f"Annotate from the dots in {col} didn't open that card's editor")
        pg.keyboard.type(":q"); pg.keyboard.press("Enter"); until(lambda: not pg.locator(f"#nc-{col} n3-vim").count(), ":q didn't close the editor")
    http(port, "/acts/clear", {"target": f}); until(lambda: not pg.locator(f"#nc-{f}").count(), "the fork wasn't cleared")
    # Cmd+U opens the whole menu in its place, with its box
    opened(z); pg.keyboard.press("Escape"); pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); v = look()
    assert v["typing"] and "Edit" in v["rows"] and pg.locator(f"#nc-s{s} #niri-menu").count(), f"Cmd+U after the dots opened {v}"
    pg.keyboard.press("Escape")
    # over the dots where the window ends under them, and scrolling where
    # there's room on neither side, never past the window's edges
    def near(high, y):
        pg.set_viewport_size({"width": 1400, "height": high}); pg.wait_for_timeout(500)
        until(lambda: abs(pg.evaluate("""([c, y]) => { const k = document.querySelector(`#c-${c}`); let s = k.parentElement; while (s && !(s.scrollHeight > s.clientHeight && /auto|scroll/.test(getComputedStyle(s).overflowY))) s = s.parentElement; s?.scrollBy({top: k.getBoundingClientRect().top - y, behavior: 'instant'}); return k.getBoundingClientRect().top; }""", [z, y]) - y) < 3, f"the second file's row didn't come to {y}")
        opened(z); v = look(); row = at(z); pg.keyboard.press("Escape"); return v, row
    http(port, "/acts/render", {"target": f"s{s}", "item": str(a), "to": "default"})
    until(lambda: "+14" in pg.locator(f"#c-{a} > .file-line").inner_text(), "the first file wasn't drawn by default again")
    v, row = near(660, 500)
    assert v["box"][3] <= row[1] + 8 and v["box"][1] >= 0 and not v["long"], f"the menu at {v['box']} isn't over its row at {row[1]}, in a window 660 high"
    v, row = near(400, 180)
    assert abs(v["box"][1] - row[2]) < 8 and v["box"][3] <= 400 and v["long"], f"the menu at {v['box']} doesn't fit under its row, in a window 400 high"
    pg.set_viewport_size({"width": 1400, "height": 900}); pg.close()


def quote_copy(b, port):
    # A quote's copy button takes its words (n3 #10433).
    a = int(json.loads(http(port, "/clips", {"text": "Send this:\n\n> The **heron** book I returned on [Tuesday](/1) still shows as out, and the desk was closed when I came back.\n>\n> Could you check?\n\nDone."}))["id"])
    s = json.loads(http(port, "/stacks", {"name": "A quote to copy", "clips": [a]}))["id"]
    pg = page(b, port, f"#col-s{s}")
    ph = b.new_context(viewport={"width": 800, "height": 1100}, has_touch=True, is_mobile=True).new_page(); ph.goto(f"http://127.0.0.1:{port}/{s}")
    for p, on in ((pg, "the board"), (ph, "a touch screen")):
        quote = p.locator(f"#c-{a} blockquote"); button = quote.locator(":scope > button"); button.wait_for(state="attached")
        p.evaluate("navigator.clipboard ??= {}; navigator.clipboard.writeText = (t) => { window.n3Took = t; return Promise.resolve(); }")
        over = quote.evaluate("(q) => { const b = q.querySelector('button').getBoundingClientRect(), r = document.createRange(); return [...q.querySelectorAll('p')].some((x) => { r.selectNodeContents(x); return [...r.getClientRects()].some((c) => c.right > b.left && c.left < b.right && c.bottom > b.top && c.top < b.bottom); }); }")
        assert not over, f"on {on}, the copy button covers the quote's words"
        if p is pg: quote.hover()
        button.click(); got = p.evaluate("window.n3Took")
        assert got == "The heron book I returned on Tuesday still shows as out, and the desk was closed when I came back.\n\nCould you check?", f"copy on {on} took {got!r}"
    ph.context.close(); pg.close()


def diff_copy(b, port):
    # A diff's copy button takes the patch, which its coloured rows don't show
    # whole (n3 #9074).
    patch = 'diff --git a/src/wren.rs b/src/wren.rs\nindex 1f2a..9c4d 100644\n--- a/src/wren.rs\n+++ b/src/wren.rs\n@@ -1,3 +1,3 @@\n fn nest() {\n-    let a = "<b>";\n+    let a = "&amp;";\n }\n'
    body = f"```diff\n{patch}```"
    a, n = [int(json.loads(http(port, "/clips", {"text": x}))["id"]) for x in (body, "A note.\n\n" + body)]
    s = json.loads(http(port, "/stacks", {"name": "Diffs to copy", "clips": [a, n]}))["id"]
    pg = page(b, port, f"#col-s{s}")
    for c in (a, n):
        fig = pg.locator(f"#c-{c} figure.diff"); button = pg.locator(f"#c-{a} > .file-line > .patch-act") if c == a else fig.locator(":scope > button")
        until(lambda: fig.locator(".row .storage").count(), "the diff wasn't coloured"); button.wait_for(state="attached")
        pg.evaluate("navigator.clipboard.writeText = (t) => { window.n3Took = t; return Promise.resolve(); }")
        fig.hover(); button.click()
        got = pg.evaluate("window.n3Took"); assert got == patch, f"copy on a coloured diff took {got!r}"
        assert button.get_attribute("aria-label") == "copied" and not pg.locator(".zoom").count(), "a press on copy opened the diff, or didn't say it was copied"
    assert not pg.locator(f"#c-{a} figure > button").count(), "a file's diff has a second copy button, over its lines"
    # collapsed, and on the iPhone
    file_press(pg, a, "arrow"); until(lambda: pg.locator(f"#c-{a} > .text[hidden]").count(), "the file didn't collapse")
    ph = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 800}).new_page(); ph.goto(f"http://127.0.0.1:{port}/{s}")
    for p, on in ((pg, "a collapsed file"), (ph, "the iPhone")):
        button = p.locator(f"#c-{a} > .file-line > .patch-act"); button.wait_for()
        p.evaluate("window.n3Took = null; navigator.clipboard ??= {}; navigator.clipboard.writeText = (t) => { window.n3Took = t; return Promise.resolve(); }")
        button.click(); got = p.evaluate("window.n3Took"); assert got == patch, f"copy on {on} took {got!r}"
    ph.context.close()
    # a diff inside a longer fence stays as written, for a comment to paste
    note = int(json.loads(http(port, "/clips", {"text": f"````text\nA comment:\n\n{body}\n````"}))["id"])
    http(port, f"/stacks/{s}", {"clips": [a, n, note]})
    code = pg.locator(f"#c-{note} pre"); code.wait_for()
    assert code.text_content().strip() == f"A comment:\n\n{body}", f"a diff inside a longer fence drew as {code.text_content()!r}"
    pg.close()


def diff_edges(b, port):
    # A file's diff runs to the edges of its card, with no box of its own; a
    # diff written in a card keeps its box (n3 #2674).
    body = "```diff\ndiff --git a/src/lark.rs b/src/lark.rs\n--- a/src/lark.rs\n+++ b/src/lark.rs\n@@ -1 +1 @@\n-old\n+new\n```"
    a, n = [int(json.loads(http(port, "/clips", {"text": x}))["id"]) for x in (body, "A note.\n\n" + body)]
    s = json.loads(http(port, "/stacks", {"name": "Diffs to the edge", "clips": [a, n]}))["id"]
    boxes = """(c) => { const k = document.querySelector(`#c-${c}`), f = k.querySelector('figure.diff'), p = f.querySelector('pre'), l = f.querySelector('.added:not(figcaption *), .add'), q = getComputedStyle(p), kc = getComputedStyle(k), r = (e) => e.getBoundingClientRect(), bl = parseFloat(kc.borderLeftWidth), bb = parseFloat(kc.borderBottomWidth);
      return {left: r(l).left - r(k).left - bl, right: r(k).right - bl - r(l).right, foot: r(k).bottom - bb - r(l).bottom, head: k.querySelector('.file-line') ? r(p).top - r(k.querySelector('.file-line')).bottom : null, border: parseFloat(q.borderTopWidth), pad: parseFloat(q.paddingLeft), clip: kc.overflowX}; }"""
    ph = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 800}).new_page(); ph.goto(f"http://127.0.0.1:{port}/{s}")
    pg = page(b, port, f"#col-s{s}")
    for p, on in ((pg, "the board"), (ph, "the iPhone")):
        until(lambda: p.locator(f"#c-{a} figure.diff").count(), f"no diff on {on}"); p.wait_for_timeout(1200)
        v = p.evaluate(boxes, a); assert all(abs(v[x]) < 1.5 for x in ("left", "right", "foot", "head")) and v["border"] == 0 and v["clip"] == "clip", f"a file's diff doesn't run to its card's edges on {on}: {v}"
        v = p.evaluate(boxes, n); assert v["border"] > 0 and v["pad"] > 0 and v["left"] > 8, f"a diff written in a card lost its box on {on}: {v}"
        # a click on it opens nothing, and one on a card's diff fills the window
        line = lambda c: p.locator(f"#c-{c} figure.diff :is(.added:not(figcaption *), .add)").first
        line(a).click(); p.wait_for_timeout(300)
        assert p.locator(".zoom").count() == 0, f"a click on a file's diff opened it over the page on {on}"
        line(n).click(); until(lambda: p.locator(".zoom > figure.diff").count() == 1, f"a click on a diff written in a card didn't open it on {on}")
    pg.close(); ph.context.close()


def diff_whitespace(b, port):
    # A render draws a file's diff with whitespace ignored, and Render all…
    # draws every file of a stack so, or back (n3 #2674).
    diff = lambda p, body: f"```diff\ndiff --git a/{p} b/{p}\n--- a/{p}\n+++ b/{p}\n{body}\n```"
    old, new = "fn dig() {\n    let depth = 1;\n    go(depth);\n}\n", "fn dig() {\n    if soft {\n        let depth = 1;\n        go(depth, 2);\n    }\n}\n"
    dig = diff("src/dig.rs", "@@ -1,4 +1,6 @@\n fn dig() {\n-    let depth = 1;\n-    go(depth);\n+    if soft {\n+        let depth = 1;\n+        go(depth, 2);\n+    }\n }")
    a, z, n = [int(json.loads(http(port, "/clips", {"text": x}))["id"]) for x in (dig, diff("src/nest.rs", "@@ -1 +1 @@\n-a\n+  a"), diff("src/no.rs", "@@ -1 +1 @@\n-b\n+  b"))]
    note = int(json.loads(http(port, "/clips", {"text": "A note."}))["id"])
    s = json.loads(http(port, "/stacks", {"name": "Diffs with whitespace changes", "clips": [a, z, n, note]}))["id"]
    clip = lambda c: json.loads(http(port, f"/clips.json?only={c}"))[0]
    pg = page(b, port, f"#col-s{s}")
    look = lambda p, c: p.evaluate("""(c) => { const k = document.querySelector(`#c-${c}`); if (!k) return null; const f = k.querySelector('figure.diff');
      return {counts: [...k.querySelectorAll('.file-counts > span')].map((x) => x.textContent).join(' '), says: k.querySelector(':scope > .text').innerText.trim(), viewed: k.querySelector('.file-line input').checked,
              rows: [...(f?.querySelectorAll('.row:not(.hunk-header)') ?? [])].map((r) => [[...r.classList].find((x) => x != 'row'), ...[...r.querySelectorAll('.no')].map((x) => x.textContent), r.querySelector('.code').textContent]), words: [...(f?.querySelectorAll('.dw') ?? [])].map((x) => x.textContent)}; }""", c)
    ig = "ignore-whitespace"
    offers = lambda c="": [r["label"] for r in json.loads(http(port, f"/acts.json?pick=render&target=s{s}&item={c}"))]
    named = lambda: [clip(c).get("render") for c in (a, z, n, note)]
    def all_as(r):
        menu_click(pg, "Render all\u2026"); row = pg.locator("#niri-menu .choice", has_text=f"Render all as {r}"); row.wait_for(); row.click()
    until(lambda: look(pg, a), "the stack didn't draw")
    assert offers(a) == ["Render as default", "Render as source"] and offers() == ["Render all as default", "Render all as source"], f"files the board has no texts for offer {offers(a)}, {offers()}"
    sides(port, a, "src/dig.rs", old, new); sides(port, z, "src/nest.rs", "a\n", "  a\n")
    assert offers(a) == ["Render as default", f"Render as {ig}", "Render as source"] and offers() == ["Render all as default", f"Render all as {ig}", "Render all as source"] and offers(n) == ["Render as default", "Render as source"], f"a file with its texts offers {offers(a)}, its stack {offers()}, and one without {offers(n)}"
    until(lambda: len(look(pg, a)["rows"]) == 8, "the whole diff isn't drawn by default")
    http(port, "/viewed", {"clip": a, "hash": clip(a)["hash"], "viewed": True, "open": True})
    until(lambda: look(pg, a)["viewed"], "the file isn't marked viewed")
    all_as(ig)
    left = [["ctx", "1", "1", "fn dig() {"], ["add", "", "2", "    if soft {"], ["ctx", "2", "3", "        let depth = 1;"], ["del", "3", "", "    go(depth);"], ["add", "", "4", "        go(depth, 2);"], ["add", "", "5", "    }"], ["ctx", "4", "6", "}"]]
    hidden = lambda p: until(lambda: (lambda v: v and v["rows"] == left and v["words"] and v)(look(p, a)), "a line that was only indented isn't drawn as no change")
    v = hidden(pg)
    assert v["counts"] == "+3 \u22121" and v["viewed"], f"with whitespace ignored the file has {v['counts']}, viewed {v['viewed']}"
    assert all(w.strip() for w in v["words"]), f"indentation is marked as changed: {v['words']}"
    # each file is redrawn on its own, so the second can come after the first
    until(lambda: (lambda v: v["counts"] == "+0 \u22120" and v["says"] == "Only whitespace changed in this file.")(look(pg, z)), f"a file with only whitespace changes says {look(pg, z)}")
    v = look(pg, n); assert v["counts"] == "+1 \u22121" and named() == [ig, ig, None, None], f"a file that doesn't offer the render was changed: {v}, {named()}"
    assert clip(a)["text"] == dig and pg.locator(f"#c-{a} .copy-act").get_attribute("data-raw") == dig, "ignoring whitespace changed what the document holds, or what copy takes"
    again = page(b, port, f"#col-s{s}"); hidden(again); again.close()
    ph = b.new_context(user_agent=IPHONE_UA, viewport={"width": 390, "height": 800}).new_page(); ph.goto(f"http://127.0.0.1:{port}/{s}")
    hidden(ph); ph.click(".lone-acts [data-acts]")
    for label in ("Render all\u2026", "Render all as default"): x = ph.locator("dialog.phone-sheet[open] button", has_text=label); x.wait_for(); x.click()
    until(lambda: look(ph, a)["counts"] == "+4 \u22122" and look(ph, a)["viewed"], "Render all as default on the iPhone didn't draw the whole diff")
    until(lambda: len(look(pg, a)["rows"]) == 8 and look(pg, z)["counts"] == "+1 \u22121", "the board didn't follow the iPhone's Render all")
    ph.context.close()
    # a push changes the diff, and the texts sent with the old one aren't its
    assert named() == [None] * 4, f"Render all as default left {named()}"
    # one file alone, by its dots
    file_press(pg, a, "dots"); rows_in(pg); pg.locator("#niri-menu .choice", has_text=ig).click()
    hidden(pg); assert named() == [ig, None, None, None], f"one file's render set {named()}"
    http(port, f"/clips/{a}", {"clip_text": diff("src/dig.rs", "@@ -1 +1 @@\n-c\n+  c"), "quiet": True})
    until(lambda: look(pg, a)["counts"] == "+1 \u22121", "a changed diff was drawn from the old one's texts")
    pg.close()


def clip_versions(b, port):
    c = json.loads(http(port, "/clips", {"text": "## Keys\n\nThe first version."}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": "Versions stack", "clips": [int(c)]}))["id"])
    for t in ["## Keys\n\nThe second version.", "## Keys\n\nThe third version."]:
        http(port, f"/clips/{c}", {"clip_text": t, "quiet": True})
    pg = page(b, port, f"?f=s{s}#c-{c}")
    card = f"#c-{c}"
    until(lambda: pg.evaluate(f"document.querySelector('{card} .ver-label')?.textContent") == "version 3 of 3", "the document's header doesn't say version 3 of 3")
    pg.click(f"{card} .card-head .who"); pg.wait_for_timeout(300)
    shows = lambda: pg.evaluate(f"[document.querySelector('{card} .ver-label').textContent, document.querySelector('{card} > .text').textContent]")
    pg.keyboard.press("["); pg.keyboard.press("[")
    until(lambda: shows()[0] == "version 1 of 3" and "The first version." in shows()[1], f"[ [ didn't step back to the first version: {shows()}")
    pg.wait_for_timeout(1500)
    assert "The first version." in shows()[1], f"a redraw put the newest back: {shows()}"
    pg.keyboard.press("]"); pg.keyboard.press("]")
    until(lambda: shows()[0] == "version 3 of 3" and "The third version." in shows()[1], f"] ] didn't step forward to the newest: {shows()}")
    pg.close()


def settings_wrap(b, port):
    pg = b.new_page(viewport={"width": 1600, "height": 900})
    pg.goto(f"http://127.0.0.1:{port}/design/settings"); pg.wait_for_selector(".settings > .card")
    r = pg.evaluate("""(() => { const cs = [...document.querySelectorAll('.settings > .card')].map(c => c.getBoundingClientRect());
      const dt = document.querySelector('.settings dt').getBoundingClientRect(), dd = document.querySelector('.settings dd').getBoundingClientRect();
      return {cards: cs.length, row: Math.abs(cs[0].top - cs[1].top) < 2, beside: dd.left > dt.right && Math.abs(dd.top - dt.top) < 12}; })()""")
    pg.close()
    assert r["cards"] >= 3, f"settings drew {r['cards']} cards"
    assert r["row"], "the first two settings cards aren't side by side on a wide page"
    assert r["beside"], "a setting's control isn't beside its name"


def proofread(b, port):
    # tests/haiku.sh stands in for Haiku: a fixed edit, in three pieces
    request(port, "a thread to proofread in")
    pg = page(b, port)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.keyboard.type("i think this are good"); rows_in(pg)
    pg.click('#niri-menu .choice:has-text("Proofread")')
    rows = lambda: pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].map(b => b.textContent)")
    until(lambda: any(r.startswith("an edit") for r in rows()), "no edit came into the menu")
    until(lambda: any(r.startswith("an edit streamed in pieces.") for r in rows()) and pg.evaluate("[...document.querySelectorAll('#niri-menu .menu-head')].some(h => h.textContent === 'Proofread')"), "the whole edit didn't arrive")
    pg.keyboard.press("Enter"); pg.wait_for_timeout(300)
    box = pg.evaluate("document.querySelector('#niri-menu input:not([type=hidden])').value")
    assert box == "an edit streamed in pieces.", f"Enter didn't put the edit in the box: {box!r}"
    pg.close()


def mermaid_drawer():
    """n3-mermaid as this host built it: N3_MERMAID, else bin/ here or in the
    checkout this worktree belongs to; None where it isn't built."""
    if os.environ.get("N3_MERMAID"): return os.environ["N3_MERMAID"]
    common = subprocess.run(["git", "-C", N3, "rev-parse", "--path-format=absolute", "--git-common-dir"], capture_output=True, text=True).stdout.strip()
    for root in [N3, os.path.dirname(common)] if common else [N3]:
        p = os.path.join(root, "bin", "n3-mermaid")
        if os.path.exists(p): return p
    return None


def treemap_draws(b, port):
    drawer = mermaid_drawer()
    if drawer is None: return  # diagrams are drawn only where n3-mermaid is built
    src = 'treemap-beta\n"Server"\n    "sync.rs": 310\n    "store.rs": 140\n"Tests"\n    "sync_tests.rs": 420\n'
    run = subprocess.run([drawer, "d-tm"], input=src, capture_output=True, text=True)
    html = run.stdout
    assert html.startswith('<div class="treemap"'), f"the drawer drew no HTML treemap: {run.stderr.strip()[:200]}"
    assert 'class="tm-leaf k1"' in html and 'class="tm-leaf k2"' in html, "a box isn't marked with its section"
    ctx = b.new_context(viewport={"width": 480, "height": 800}); pg = ctx.new_page()
    pg.set_content(f'<link rel="stylesheet" href="http://127.0.0.1:{port}/static/stellar.css"><link rel="stylesheet" href="http://127.0.0.1:{port}/static/common.css"><figure class="diagram">{html}</figure>')
    pg.wait_for_load_state("load")
    got = pg.evaluate("""() => {
      const as = (v, prop) => { const d = document.createElement('div'); d.style[prop] = v; document.body.appendChild(d); const c = getComputedStyle(d)[prop]; d.remove(); return c; };
      const leaf = document.querySelector('.treemap > .tm-leaf.k2'), name = leaf.querySelector('.tm-name');
      return {box: getComputedStyle(leaf).backgroundColor, palette: as('var(--chart-qualitative-2)', 'backgroundColor'),
              words: getComputedStyle(name).color, on: as('var(--chart-qualitative-2-on)', 'color'),
              size: getComputedStyle(name).fontSize, card: as('var(--font-size--1)', 'fontSize'), shown: name.getBoundingClientRect().width > 0};
    }""")
    ctx.close()
    assert got["box"] == got["palette"], f"a box in the second section isn't the palette's second colour: {got}"
    assert got["words"] == got["on"], f"a box's words aren't the colour drawn on it: {got}"
    assert got["size"] == got["card"] and got["shown"], f"a box's words aren't the card's own text size in a narrow column: {got}"


# a pie's slices and legend, and a bar chart's bars, take the chart palette
# in order, and their words the page's text colour: n3-mermaid leaves a
# chart's colours to common.css, with no !important (n3 #780)
def chart_palette(b, port):
    drawer = mermaid_drawer()
    if drawer is None: return  # diagrams are drawn only where n3-mermaid is built
    pie = subprocess.run([drawer, "d-pie"], input='pie title Pets\n  "Dogs": 386\n  "Cats": 85\n  "Rats": 15\n', capture_output=True, text=True).stdout
    bar = subprocess.run([drawer, "d-bar"], input='xychart-beta\n  title "Sales"\n  x-axis [jan, feb]\n  bar [30, 60]\n', capture_output=True, text=True).stdout
    assert pie.startswith("<svg") and bar.startswith("<svg"), "the drawer drew no pie or bar chart"
    for f in ("common.css", "web.css", "ios.css"):
        assert "!important" not in open(os.path.join(N3, "www", f)).read(), f"{f} has an !important"
    ctx = b.new_context(viewport={"width": 900, "height": 900}); pg = ctx.new_page()
    pg.set_content(f'<link rel="stylesheet" href="http://127.0.0.1:{port}/static/stellar.css"><link rel="stylesheet" href="http://127.0.0.1:{port}/static/common.css"><figure class="diagram">{pie}</figure><figure class="diagram">{bar}</figure>')
    pg.wait_for_load_state("load")
    got = pg.evaluate("""() => {
      const as = (v) => { const d = document.createElementNS('http://www.w3.org/2000/svg', 'rect'); d.style.fill = v; document.querySelector('svg').appendChild(d); const c = getComputedStyle(d).fill; d.remove(); return c; };
      const fill = (q) => getComputedStyle(document.querySelector(q)).fill;
      return {slice2: fill('#d-pie .pieCircle:nth-of-type(2)'), swatch2: fill('#d-pie .legend:nth-child(2 of .legend) rect'), p2: as('var(--chart-qualitative-2)'),
              opacity: getComputedStyle(document.querySelector('#d-pie .pieCircle')).opacity,
              title: fill('#d-pie .pieTitleText'), legend: fill('#d-pie .legend text'), text: as('var(--neutral-1-on)'),
              bar: fill('#d-bar .bar-plot-0 rect'), p1: as('var(--chart-qualitative-1)')};
    }""")
    ctx.close()
    assert got["slice2"] == got["p2"] and got["swatch2"] == got["p2"], f"the pie's second slice or swatch isn't the palette's second colour: {got}"
    assert got["opacity"] == "1", f"the pie's slices are see-through: {got}"
    assert got["title"] == got["text"] and got["legend"] == got["text"], f"the pie's words aren't the page's text colour: {got}"
    assert got["bar"] == got["p1"], f"the bar chart's bars aren't the palette's first colour: {got}"
# Board window (n3 #3831): the page draws in full only the columns within 5
# of the middle of the screen; each other keeps its place, empty, with its
# name for the menus, and fills in as you move near it
def board_window(b, port):
    for i in range(14): request(port, f"Window thread {i}?")
    pg = page(b, port)
    st = lambda: pg.evaluate("""() => { const all = [...document.querySelectorAll('.niri-col')], h = all.findIndex((c) => c.classList.contains('here'));
      return {here: h, far: all.map((c) => c.classList.contains('far')), named: all.filter((c) => c.classList.contains('far')).every((c) => c.dataset.name && !c.children.length)}; }""")
    s = st()
    assert any(s["far"]) and s["named"], f"no column far from the middle of the screen is drawn empty with its name: {s}"
    assert not s["far"][s["here"]], f"the column you're on is empty: {s}"
    for i in range(s["far"].index(True) - s["here"] + 2): pg.keyboard.press("l"); pg.wait_for_timeout(80)
    until(lambda: (lambda s: not s["far"][s["here"]] and s["far"][0])(st()), "moving along didn't fill the column you moved to, and empty the newest", timeout=5)
    pg.close()


def view_gap(b, port):
    # a middle of the window on the strip between two columns counts as the
    # column after it; it fell back to the column you were on, which emptied
    # the columns on screen, and a video in one of them flashed (n3 #4362)
    for i in range(16): request(port, f"Gap thread {i}?")
    pg = page(b, port)
    pg.keyboard.press("Shift+H"); pg.wait_for_timeout(1500)
    pg.evaluate("""() => { window.__posts = []; const f0 = window.fetch;
      window.fetch = function (u, o) { if (String(u).includes('/view/')) window.__posts.push(JSON.parse(o.body).focus); return f0.apply(this, arguments); }; }""")
    got = pg.evaluate("""() => { const row = document.getElementById('niri-cols'), all = [...row.querySelectorAll('.niri-col')], a = all[8], z = all[9];
      row.scrollLeft = (a.offsetLeft + a.offsetWidth + z.offsetLeft) / 2 - row.clientWidth / 2;
      return {first: all[0].dataset.thread, after: z.dataset.thread, strip: z.offsetLeft - a.offsetLeft - a.offsetWidth}; }""")
    pg.wait_for_timeout(800)
    posts = pg.evaluate("window.__posts")
    pg.close()
    assert got["strip"] > 0, f"the columns have no strip between them to land on: {got}"
    assert posts and posts[-1] == got["after"] and got["first"] not in posts, f"a middle on the strip reported {posts}, not the column after it, {got['after']}"


def board_slide(b, port):
    # Shift L across the row reports where it stops, once, as it starts
    # (n3 #3927); before, it reported each column it passed, at most every
    # 40 ms, and their fills landed mid-slide
    for i in range(16): request(port, f"Slide thread {i}?")
    pg = page(b, port)
    pg.keyboard.press("Shift+H"); pg.wait_for_timeout(1500)
    pg.evaluate("""() => { window.__posts = []; const f0 = window.fetch; window.__t0 = performance.now();
      window.fetch = function (u, o) { if (String(u).includes('/view/')) window.__posts.push([Math.round(performance.now() - window.__t0), JSON.parse(o.body).focus]); return f0.apply(this, arguments); }; }""")
    # a slide past more columns than the stream fills either side of where
    # it stops jumps to the edge of those first, and slides the rest (n3 #4017)
    pg.evaluate("""() => { const row = document.getElementById('niri-cols'); window.__first = null;
      row.addEventListener('scroll', () => { if (window.__first !== null) return; const all = [...row.querySelectorAll('.niri-col')], mid = row.scrollLeft + row.clientWidth / 2;
        window.__first = all.length - 1 - all.findIndex((c) => c.offsetLeft <= mid && mid < c.offsetLeft + c.offsetWidth); }); }""")
    pg.keyboard.press("Shift+L"); pg.wait_for_timeout(2500)
    got = pg.evaluate("""() => { const row = document.getElementById('niri-cols'), all = [...row.querySelectorAll('.niri-col')], mid = row.scrollLeft + row.clientWidth / 2;
      return {posts: window.__posts, middle: all.find((c) => c.offsetLeft <= mid && mid < c.offsetLeft + c.offsetWidth)?.dataset.thread, moved: row.scrollLeft, first: window.__first, around: +document.getElementById('niri').dataset.around}; }""")
    pg.close()
    assert len(got["posts"]) == 1 and got["posts"][0][1] == got["middle"] and got["posts"][0][0] < 100, f"Shift L didn't report once, as it started, the column it stopped on: {got}"
    assert got["around"] > 0 and got["first"] is not None and got["first"] <= got["around"], f"Shift L didn't jump to {got['around']} columns from the end before sliding: its first scroll was {got['first']} columns from it"
    # the stream ends each burst with a comment 50 ms later, as WebKit
    # leaves a burst's end unread until more comes (n3 #4017)
    v, seen, posted = str(int(time.time() * 1000)), [], []
    def follow():
        with urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/sse?v={v}&at=", headers={"Accept": "text/event-stream", "datastar-request": "true"}), timeout=10) as r:
            for line in r:
                seen.append((time.time(), line))
                if posted and line.startswith(b":") and any(b"niri-col" in l for t, l in seen if t > posted[0]): return
    th = threading.Thread(target=follow, daemon=True); th.start()
    until(lambda: any(b"niri-col" in l for _, l in seen), "the stream drew no columns")
    time.sleep(0.5)
    ids = re.findall(r'id="nc-(s?\d+)"', b"".join(l for _, l in list(seen)).decode(errors="replace"))
    posted.append(time.time()); http(port, f"/view/{v}", {"focus": ids[-1], "wide": [], "seq": 1})
    th.join(5)
    after = [(t, l) for t, l in list(seen) if t > posted[0]]
    patched = [t for t, l in after if b"niri-col" in l]
    comment = [t for t, l in after if l.startswith(b":")]
    assert patched and comment and comment[-1] - patched[-1] >= 0.04, f"the stream didn't end the burst of columns with a comment 50 ms later: {len(patched)} lines of columns, comments at {[round(t - patched[-1], 3) for t in comment] if patched else comment}"


def visuals_row(b, port):
    if mermaid_drawer() is None: return  # diagrams are drawn only where n3-mermaid is built
    t = request(port, "How are the two stacks laid out?")
    fence = lambda src: "```mermaid\n" + src + "\n```"
    respond(port, t, {"text": "Each stack is a column:\n\n" + fence('flowchart TB\n  A["Routes"] --> B["Links"]') + "\n\n" + fence('flowchart TB\n  C["Brand"] --> D["Link types"]')
                      + "\n\nNew lines by file:\n\n" + fence('treemap-beta\n"Daemon"\n  "peer.rs": 222\n"Tests"\n  "live.rs": 179')})
    pg = page(b, port, f"{t}")
    got = pg.evaluate("""(t) => {
      const figs = [...document.querySelectorAll(`#nc-${t} .text.md figure.diagram`)];
      return figs.map((f) => { const r = f.getBoundingClientRect(), p = f.parentElement.getBoundingClientRect(); return {top: Math.round(r.top), left: Math.round(r.left), w: Math.round(r.width), pw: Math.round(p.width), treemap: !!f.querySelector('.treemap')}; });
    }""", t)
    pg.close()
    assert len(got) == 3, f"the card doesn't show two diagrams and a treemap: {got}"
    a, c, tm = got
    assert a["top"] == c["top"] and c["left"] > a["left"] + a["w"] - 1, f"the two diagrams aren't side by side: {got}"
    assert tm["treemap"] and tm["w"] >= tm["pw"] - 1, f"the treemap doesn't fill the line: {got}"


# a chess fence of moves (n3 #5856): a game with a capture, an en passant, a
# promotion and both sides castling. Every position is drawn, one shown at a
# time, the last first; Back, Forward and a tap on a move step through them,
# the move shown marked in the caption, on the board and on the Penstar. On
# the Penstar a tap while Fast ink is on is ink, and a swipe that starts on
# the board turns the page.
def chess_moves(b, port):
    game = "1.e4 a6 2.e5 d5 3.exd6 Nf6 4.dxc7 e6 5.cxb8=Q Rxb8 6.Nf3 Be7 7.Be2 O-O 8.O-O b5"
    # the pieces after each move the check stops at, a8 first, from python-chess
    want = {0: "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR",
            5: "rnbqkbnr.pp.ppppp..P............................PPPP.PPPRNBQKBNR",
            6: "rnbqkb.r.pp.ppppp..P.n..........................PPPP.PPPRNBQKBNR",
            9: "rQbqkb.r.p...pppp...pn..........................PPPP.PPPRNBQKBNR",
            15: ".rbq.rk..p..bpppp...pn.......................N..PPPPBPPPRNBQ.RK.",
            16: ".rbq.rk.....bpppp...pn...p...................N..PPPPBPPPRNBQ.RK."}
    t = request(port, "Show me a game.")
    respond(port, t, {"text": "A game:\n\n```chess\n" + game + "\nA test game\n```\n\n```chess\n1.e4 e5 2.Ke3\n```"})
    for i in range(3): respond(port, t, {"text": "\n\n".join(f"A long card {i}, paragraph {k}, so the Penstar's thread runs to a second page." for k in range(12)), "status": "done"})
    read = """(g) => { const b = [...g.querySelectorAll('.board')], i = b.findIndex((x) => !x.hidden);
      return {n: b.length, shown: b.filter((x) => !x.hidden).length, i, pieces: [...b[i].querySelectorAll('.sq')].map((q) => q.querySelector('i')?.dataset.p || '.').join(''),
              current: [...g.querySelectorAll('[aria-current]')].map((m) => m.textContent), back: g.querySelector('.back').disabled, fwd: g.querySelector('.fwd').disabled,
              caption: g.querySelector('figcaption').textContent}; }"""
    def walk(pg, where):
        g = pg.locator("chess-moves").first
        r = g.evaluate(read)
        assert r["n"] == 17 and r["shown"] == 1, f"{where}: the game doesn't draw its 17 positions, one shown: {r}"
        assert r["caption"].startswith("A test game. Start 1.e4 a6 2.e5 d5 3.exd6") and "5.cxb8=Q Rxb8" in r["caption"] and "to move" not in r["caption"], f"{where}: the caption is {r['caption']!r}"
        for tap, i, move, why in [(None, 16, "b5", "it doesn't open on the last position"), (".back", 15, "8.O-O", "Back doesn't go to white castling"),
                                  ("[data-ply='5']", 5, "3.exd6", "a tap on the en passant doesn't show it"), (".fwd", 6, "Nf6", "Forward doesn't step on"),
                                  ("[data-ply='9']", 9, "5.cxb8=Q", "a tap on the promotion doesn't show it"), ("[data-ply='0']", 0, "Start", "Start doesn't show the start")]:
            if tap: g.locator(tap).click()
            r = g.evaluate(read)
            assert r["i"] == i and r["pieces"] == want[i] and r["current"] == [move], f"{where}: {why}: {r}"
            assert r["back"] == (i == 0) and r["fwd"] == (i == 16), f"{where}: Back and Forward aren't greyed at the ends only: {r}"
        assert pg.locator("pre", has_text="1.e4 e5 2.Ke3").count() == 1, f"{where}: a game with a move that can't be played doesn't show as its source"
        return g
    pg = page(b, port, f"{t}")
    errors = []; pg.on("pageerror", lambda e: errors.append(str(e)))
    walk(pg, "the board")
    # a redraw of the card keeps the position you stepped to
    respond(port, t, {"text": "One more card.", "status": "done"})
    until(lambda: pg.evaluate(f"(document.querySelector('#nc-{t}')?.textContent || '').includes('One more card.')"), "the board didn't draw the next card")
    assert pg.locator("chess-moves").first.evaluate(read)["i"] == 0, "a redraw of the board lost the position stepped to"
    pg.close()
    assert not errors, errors
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc chess-moves")
    g = walk(pg, "the Penstar")
    at = lambda: pg.inner_text("#at")
    assert at().startswith("page 1 of ") and not at().endswith(" 1"), f"the thread isn't in pages on the Penstar: {at()}"
    big = g.locator(".back").evaluate("(e) => { const r = e.getBoundingClientRect(); return [r.width, r.height]; }")
    assert big[0] >= 80 and big[1] >= 40, f"Back is too small for the pen: {big}"
    # with Fast ink on, a tap on the board's buttons is ink
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    g.locator("[data-ply='16']").click()
    assert g.evaluate(read)["i"] == 0, "a tap while Fast ink is on stepped the game"
    pg.click("#cancel"); pg.wait_for_selector("#fastink", state="visible", timeout=4000)
    g.locator("[data-ply='16']").click()
    assert g.evaluate(read)["i"] == 16, "a tap with Fast ink off didn't step the game"
    pg.evaluate("""() => { const el = document.querySelector('#doc chess-moves .board:not([hidden])'), y = el.getBoundingClientRect().top + 40;
      const ev = (type, x) => el.dispatchEvent(new PointerEvent(type, {pointerType: 'touch', pointerId: 7, isPrimary: true, clientX: x, clientY: y, bubbles: true}));
      ev('pointerdown', 500); ev('pointermove', 350); ev('pointerup', 200); }""")
    assert at().startswith("page 2 of "), f"a swipe that starts on the board didn't turn the page: {at()}"
    ctx.close()


# a game on the iPhone (n3 #5856): the board fills its card's width, its
# squares and pieces grown with it, with Back and Forward under it, and the
# page doesn't scroll sideways; a single position keeps its size, and on the
# board a game is drawn the size of a position
def chess_phone(b, port):
    fen = "r1bqkbnr/pppp1ppp/2n5/8/3NP3/8/PPP2PPP/RNBQKB1R b KQkq - 0 4"
    t = request(port, "Show me a game on the phone.")
    respond(port, t, {"text": "A game:\n\n```chess\n1.e4 e5 2.Nf3 Nc6 3.d4 exd4 4.Nxd4\nThe Scotch\n```\n\nAnd a position:\n\n```chess\n" + fen + "\nThe Scotch\n```", "status": "done"})
    read = """(sel) => { const r = (e) => e.getBoundingClientRect();
      return [...document.querySelectorAll(sel + ' figure.chess')].map((f) => { const bd = f.querySelector('.board:not([hidden])'), c = r(f.closest('.card')), x = r(bd);
        return {game: !!f.closest('chess-moves'), w: x.width, h: x.height, card: c.width, glyph: parseFloat(getComputedStyle(bd.querySelector('.sq > i')).fontSize),
                sq: r(bd.querySelector('.sq')).width, step: f.querySelector('.step') ? r(f.querySelector('.step')).top - x.bottom : null, sw: document.documentElement.scrollWidth, iw: innerWidth}; }); }"""
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#thread chess-moves figure.chess"); pg.wait_for_timeout(500)
    game, pos = pg.evaluate(read, "#thread")
    assert game["game"] and not pos["game"], f"the card doesn't draw a game and then a position: {game}, {pos}"
    assert game["w"] >= 0.9 * game["card"], f"the game's board doesn't fill its card on the iPhone: {game['w']:.0f} of {game['card']:.0f}"
    assert abs(game["w"] - game["h"]) <= 2 and game["sq"] >= 40, f"the game's squares didn't grow with the board: {game}"
    assert game["glyph"] >= 1.5 * pos["glyph"], f"the game's pieces didn't grow with its squares: {game['glyph']} against {pos['glyph']}"
    assert 0 <= game["step"] <= 40, f"Back and Forward aren't under the board: {game['step']}"
    assert game["sw"] <= game["iw"], f"the iPhone page scrolls sideways: {game['sw']} wide in {game['iw']}"
    assert pos["w"] < 0.6 * pos["card"], f"a single position grew on the iPhone: {pos['w']:.0f} of {pos['card']:.0f}"
    ctx.close()
    pg = page(b, port, f"{t}")
    game, pos = pg.evaluate(read, f"#nc-{t} .text.md")
    pg.close()
    assert abs(game["w"] - pos["w"]) <= 1, f"on the board a game isn't the size of a position: {game['w']:.0f} and {pos['w']:.0f}"


# a game's comments, and links to its moves (n3 #6202): a comment in braces
# after a move shows under the board while that move's position does, after
# the move's name, and the move is underlined in the list; every comment has
# one place, so Back and Forward stay put. A link in the card's text naming a
# move ([3...d5](#3...d5)) steps the nearest game above it that has the move,
# or else the nearest below, brings its board into view and shows its
# comment, on the board, the iPhone and the Penstar, where it turns to the
# board's page, and while Fast ink is on is ink; a link naming no move is
# left as it was.
def chess_notes(b, port):
    petrov = "1.e4 e5 2.Nf3 Nf6 {The Petrov.} 3.Nc3 d5 {Rare, about 1 game in 20.} 4.exd5 Nxd5"
    filler = "\n\n".join(f"Paragraph {k}, so the card runs on past its first game." for k in range(14))
    t = request(port, "Show me a game with comments.")
    respond(port, t, {"text": f"Before the games, [3...d5](#3...d5) is a link to the first.\n\n```chess\n{petrov}\nThe Petrov\n```\n\n{filler}\n\n```chess\n1.e4 e5 2.Nf3 Nc6 3.Bb5 a6\nThe Spanish\n```\n\n"
                                "| move | why |\n|---|---|\n| [2...Nf6](#2...Nf6) | the opening |\n| [3...d5](#3...d5) | out of book |\n| [1.e4](#1.e4) | the second game |\n| [9.Qh5](#9.Qh5) | no such move |", "status": "done"})
    read = """(g) => { const bd = g.querySelector('.board:not([hidden])'), r = bd.getBoundingClientRect(), mid = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      return {i: [...g.querySelectorAll('.board')].indexOf(bd), on: [...g.querySelectorAll('.notes > p')].filter((p) => getComputedStyle(p).visibility === 'visible').map((p) => p.textContent),
              current: [...g.querySelectorAll('[aria-current]')].map((m) => m.textContent), noted: [...g.querySelectorAll('[data-noted]')].map((m) => m.textContent),
              step: Math.round(g.querySelector('.step').getBoundingClientRect().top - r.bottom), seen: !!mid && bd.contains(mid), hash: location.hash,
              at: [Math.round(r.top), Math.round(r.bottom), innerHeight], over: mid ? (mid.id || mid.className || mid.nodeName) : null}; }"""
    # On the board a redraw can land while the board slides into view, as
    # when the stream fills a column the row moved next to: the slide still
    # runs to the end (n3 #5757).
    redraw = "() => { const x = document.createElement('i'); document.querySelector('.niri-col').append(x); x.remove(); }"
    def walk(pg, games, links, where, seen=True):
        g0, g1 = games.nth(0), games.nth(1)
        r = g0.evaluate(read)
        assert r["i"] == 8 and r["on"] == ["4...Nxd5"] and r["noted"] == ["Nf6", "d5"], f"{where}: the game doesn't open on its last move, named under the board, with its commented moves marked: {r}"
        step = r["step"]
        assert [links.nth(k).get_attribute("data-game") for k in range(4)] == ["0", "0", "0", "1"] and links.nth(4).get_attribute("data-move-ply") is None, \
            f"{where}: the links don't each name the nearest game with their move: {[links.nth(k).get_attribute('data-game') for k in range(5)]}"
        for k, game, i, note, move in [(2, g0, 6, "3...d5 Rare, about 1 game in 20.", "d5"), (3, g1, 1, "", "1.e4"), (1, g0, 4, "2...Nf6 The Petrov.", "Nf6"), (0, g0, 6, "3...d5 Rare, about 1 game in 20.", "d5")]:
            links.nth(k).click()
            if where == "the board": pg.evaluate(redraw)
            try: r = until(lambda: (lambda r: r if r["i"] == i and (r["seen"] or not seen) else None)(game.evaluate(read)), "")
            except AssertionError: r = game.evaluate(read)
            assert r["i"] == i and r["current"] == [move] and r["hash"] == "", f"{where}: link {k} didn't step its game to {move}: {r}"
            assert r["seen"] or not seen, f"{where}: link {k} didn't bring the board into view: {r}"
            if note: assert r["on"] == [note] and r["step"] == step, f"{where}: link {k} didn't show its comment in its place: {r}, Back and Forward were {step} under the board"
        assert g1.evaluate(read)["i"] == 1, f"{where}: a link stepped the wrong game"
        g0.locator(".back").click()
        r = g0.evaluate(read)
        assert r["i"] == 5 and r["on"] == ["3.Nc3"] and r["step"] == step, f"{where}: Back after a link doesn't show the move before, named, with Back and Forward in place: {r}"
    pg = page(b, port, f"{t}")
    errors = []; pg.on("pageerror", lambda e: errors.append(str(e)))
    walk(pg, pg.locator(f"#nc-{t} chess-moves"), pg.locator(f"#nc-{t} a[href^='#']"), "the board")
    # a second link clicked while the first's slide runs: the column ends where
    # one click alone puts it, redraws and all (n3 #9772)
    ends = pg.evaluate("""async () => { const ls = [...document.querySelectorAll(".niri-col a[href^='#']")].filter((a) => a.dataset.game), wait = (ms) => new Promise((r) => setTimeout(r, ms)), ends = [];
      for (const gap of [1000, 0, 50, 100]) { ls[3].click(); await wait(gap); ls[1].click();
        for (let n = 0; n < 24; n++) { const x = document.createElement('i'); document.querySelector('.niri-col').append(x); x.remove(); await wait(50); }
        ends.push(Math.round(document.querySelector('.niri-col chess-moves .board:not([hidden])').getBoundingClientRect().top)); }
      return ends; }""")
    assert len(set(ends)) == 1, f"the board: a link clicked while another's slide runs left its board short of the middle: {ends}"
    pg.close()
    assert not errors, errors
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#thread chess-moves"); pg.wait_for_timeout(500)
    walk(pg, pg.locator("#thread chess-moves"), pg.locator("#thread a[href^='#']"), "the iPhone")
    ctx.close()
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc chess-moves"); pg.wait_for_timeout(500)
    at = lambda: pg.inner_text("#at")
    games, links = pg.locator("#doc chess-moves"), pg.locator("#doc a[href^='#']")
    assert at().startswith("page 1 of ") and not at().endswith(" 1"), f"the card isn't in pages on the Penstar: {at()}"
    last = int(at().split(" of ")[1])
    for _ in range(last): pg.keyboard.press("PageDown")
    assert at() == f"page {last} of {last}", f"the page keys didn't turn to the last page: {at()}"
    links.nth(2).click()
    until(lambda: at() == "page 1 of " + str(last), f"a link to a move didn't turn to its board's page: {at()}")
    r = games.nth(0).evaluate(read)
    assert r["i"] == 6 and r["on"] == ["3...d5 Rare, about 1 game in 20."] and r["seen"], f"the Penstar: the link didn't step the game and show it: {r}"
    games.nth(0).locator("[data-ply='8']").click()
    for _ in range(last): pg.keyboard.press("PageDown")
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    links.nth(2).click()
    assert games.nth(0).evaluate(read)["i"] == 8 and at() == f"page {last} of {last}", "the Penstar: a tap on a link while Fast ink is on wasn't ink"
    ctx.close()


# a chess fence (n3 #5856): a FEN, and a caption under it, drawn as a board of
# 64 squares with the FEN's pieces on their squares, the dark squares a grey
# apart from the light, on the board and on the Penstar; two boards sit side
# by side; a fence that isn't a position shows as its source, and one inside
# a longer fence as written
def chess_board(b, port):
    fens = ["r1bqkbnr/pppp1ppp/2n5/8/3NP3/8/PPP2PPP/RNBQKB1R b KQkq - 0 4", "rnbqkbnr/ppp2ppp/4p3/3pP3/3P4/8/PPP2PPP/RNBQKBNR b KQkq - 0 3"]
    want = ["".join("." * int(c) if c.isdigit() else c for c in f.split()[0].replace("/", "")) for f in fens]
    fence = lambda src: "```chess\n" + src + "\n```"
    t = request(port, "Show me two openings.")
    respond(port, t, {"text": "Two openings:\n\n" + fence(fens[0] + "\nThe Scotch") + "\n\n" + fence(fens[1] + "\nThe French Advance") + "\n\n" + fence("rnbqkbnr/pppppppp/8") + "\n\n````\n" + fence(fens[0]) + "\n````"})
    read = """(sel) => [...document.querySelectorAll(sel + ' figure.chess')].map((f) => {
      const sq = [...f.querySelectorAll('.board > .sq')], r = f.getBoundingClientRect();
      const bg = (q) => getComputedStyle(q).backgroundColor;
      return {n: sq.length, pieces: sq.map((q) => q.querySelector('i')?.dataset.p || '.').join(''), dark: sq.filter((q) => q.classList.contains('dark')).length,
              shades: [bg(sq[0]), bg(sq[1])], a8dark: sq[0].classList.contains('dark'), caption: f.querySelector('figcaption')?.textContent || '', label: f.querySelector('.board').getAttribute('aria-label'),
              top: Math.round(r.top), left: Math.round(r.left), w: Math.round(r.width)};
    })"""
    pg = page(b, port, f"{t}")
    got = pg.evaluate(read, f"#nc-{t} .text.md")
    pre = pg.evaluate(f"[...document.querySelectorAll('#nc-{t} .text.md pre')].map((p) => p.textContent)")
    pg.close()
    assert len(got) == 2, f"the card doesn't draw two boards: {got}"
    for g, w in zip(got, want):
        assert g["n"] == 64 and g["pieces"] == w, f"a board's squares aren't the FEN's: {g['n']} squares, {g['pieces']} for {w}"
        assert g["dark"] == 32 and not g["a8dark"] and g["shades"][0] != g["shades"][1], f"the dark squares aren't a grey of their own: {g}"
    assert got[0]["caption"] == "The Scotch." and got[1]["caption"] == "The French Advance.", f"the captions say {[g['caption'] for g in got]}"
    assert got[0]["label"].endswith(", Black to move"), f"the board doesn't say whose move it is to a screen reader: {got[0]['label']}"
    assert got[0]["top"] == got[1]["top"] and got[1]["left"] >= got[0]["left"] + got[0]["w"], f"the two boards aren't side by side: {got}"
    assert "rnbqkbnr/pppppppp/8" in pre, f"a fence that isn't a position doesn't show as its source: {pre}"
    assert any(p.startswith("```chess\n" + fens[0]) for p in pre), f"a chess fence inside a longer fence isn't shown as written: {pre}"
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 858})
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}?p=Infinity"); pg.wait_for_selector("#doc figure.chess")
    pen = pg.evaluate(read, "#doc")
    ctx.close()
    assert [(g["n"], g["pieces"]) for g in pen] == [(64, w) for w in want], f"the Penstar's boards aren't the FENs': {[(g['n'], g['pieces']) for g in pen]}"
    assert all(g["shades"][0] != g["shades"][1] for g in pen), f"the Penstar's dark squares aren't a grey of their own: {pen}"


# a timeline (n3 #2885), as an html document writes it: each dot at its --t
# share of its row's track, and a name indented by its --d
def timeline_draws(b, port):
    html = ('<div class="timeline"><div><span></span><span class="tl-track"><time style="--t: 50">12:00</time></span><span></span></div>'
            '<div><a href="#">A thread</a><span class="tl-track"><i style="--t: 25"></i></span><span>done</span></div><hr>'
            '<div><a href="#" style="--d: 1">A tangent</a><span class="tl-track"><i style="--t: 75"></i></span><span>cleared</span></div></div>')
    ctx = b.new_context(viewport={"width": 600, "height": 400}); pg = ctx.new_page()
    pg.set_content(f'<link rel="stylesheet" href="http://127.0.0.1:{port}/static/stellar.css"><link rel="stylesheet" href="http://127.0.0.1:{port}/static/common.css"><div style="width: 500px">{html}</div>')
    pg.wait_for_load_state("load")
    got = pg.evaluate("""() => {
      const at = (e) => { const t = e.parentElement.getBoundingClientRect(), r = e.getBoundingClientRect(); return Math.round(100 * (r.left + r.width / 2 - t.left) / t.width); };
      const names = [...document.querySelectorAll('.timeline > div > a')].map((a) => parseFloat(getComputedStyle(a).paddingLeft));
      const rows = [...document.querySelectorAll('.timeline > div > a')].map((a) => Math.round(a.getBoundingClientRect().top));
      return {dots: [...document.querySelectorAll('.tl-track > i')].map(at), hour: at(document.querySelector('.tl-track > time')), names, rows,
              rule: document.querySelector('.timeline > hr').getBoundingClientRect().width, width: document.querySelector('.timeline').getBoundingClientRect().width};
    }""")
    ctx.close()
    assert got["dots"] == [25, 75] and got["hour"] == 50, f"a dot or an hour isn't at its --t share of the track: {got}"
    assert got["names"][0] == 0 and got["names"][1] > 0, f"a name with --d isn't indented: {got}"
    assert got["rows"][1] > got["rows"][0] and got["rule"] >= got["width"] - 1, f"the rows don't stack, or the rule doesn't span them: {got}"


def zoom_slides(b, port):
    def pic(name, data):
        up = urllib.request.Request(f"http://127.0.0.1:{port}/upload?name={name}.png", data=data, headers={"content-type": "image/png"})
        return json.loads(urllib.request.urlopen(up, timeout=10).read())["url"]
    urls = [pic("before", black_png(600, 300)), pic("after", mark_png(600, 300, (20, 20, 80, 80))), pic("tall", black_png(300, 600))]
    one = request(port, "One picture"); respond(port, one, {"text": f"Here.\n\n![alone]({urls[0]})"})
    t = request(port, "How did it change?")
    respond(port, t, {"text": f"| before | after |\n|---|---|\n| ![the page before]({urls[0]}) | ![the page after]({urls[1]}) |\n\n![the page on a phone]({urls[2]})"})
    pg = page(b, port, t); errors = []; pg.on("pageerror", lambda e: errors.append(str(e)))
    open_at = lambda: pg.evaluate("(() => { const z = document.querySelector('.zoom'); return z && [z.querySelectorAll('figure').length, new URL(z.querySelector('figure img').src).pathname, z.querySelector('.zoom-steps span')?.textContent ?? '']; })()")
    def shows(i, why): until(lambda: open_at() == [1, urls[i], f"{i + 1} of 3"], f"{why}: {open_at()}", timeout=4)
    pg.click(f'#nc-{t} img[alt="the page before"]'); shows(0, "a tap didn't open the first picture, counted")
    pg.keyboard.press("ArrowRight"); shows(1, "the right arrow didn't show the next picture")
    pg.keyboard.press("l"); shows(2, "L didn't show the next picture")
    box = pg.evaluate("(() => { const r = document.querySelector('.zoom img').getBoundingClientRect(); return r.width / r.height; })()")
    assert abs(box - 0.5) < 0.03, f"the tall picture isn't drawn in its own shape: {box}"
    pg.click('.zoom-steps [aria-label="next"]'); shows(0, "the next button didn't go past the last picture to the first")
    pg.keyboard.press("h"); shows(2, "H didn't go back past the first picture to the last")
    pg.click('.zoom-steps [aria-label="previous"]'); shows(1, "the previous button didn't go back")
    assert pg.evaluate("location.pathname.split('/')[1]") == str(t), f"the keys moved the board behind the picture: {pg.url}"
    pg.keyboard.press("Escape"); until(lambda: open_at() is None, "Escape didn't close the picture", timeout=4)
    pg.click(f"#nc-{one} img"); until(lambda: open_at() == [1, urls[0], ""], f"a card's only picture didn't open alone: {open_at()}", timeout=4)
    pg.close()
    # on the iPhone a swipe turns them, and Back still closes in one step
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852}, has_touch=True); pg = ctx.new_page()
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.click('#thread .card img[alt="the page before"]'); shows(0, "a tap didn't open the picture on the iPhone")
    def swipe(x0, x1, y1=400):
        pg.evaluate("""([x0, x1, y1]) => { const z = document.querySelector('.zoom');
          const ev = (type, x, y, on) => { const p = [{clientX: x, clientY: y}]; z.dispatchEvent(Object.assign(new Event(type, {bubbles: true}), {touches: on ? p : [], changedTouches: p})); };
          ev('touchstart', x0, 400, true); ev('touchend', x1, y1, false); }""", [x0, x1, y1])
    swipe(300, 100); shows(1, "a swipe left didn't show the next picture")
    swipe(100, 300); shows(0, "a swipe right didn't show the one before")
    swipe(200, 220, 700); shows(0, "a swipe down turned the picture")
    pg.go_back(); until(lambda: open_at() is None, "Back didn't close the picture after a swipe", timeout=4)
    assert pg.evaluate("location.pathname") == f"/{t}", "Back left the thread instead of closing the picture"
    ctx.close()
    assert not errors, f"the slide show threw: {errors}"


def treemap_zoom(b, port):
    if mermaid_drawer() is None: return  # diagrams are drawn only where n3-mermaid is built
    t = request(port, "Where are the new lines?")
    respond(port, t, {"text": "New lines by file:\n\n```mermaid\ntreemap-beta\n\"Daemon\"\n  \"peer.rs\": 222\n\"Tests\"\n  \"live.rs\": 179\n```"})
    pg = page(b, port, f"{t}")
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.click(f"#nc-{t} figure.diagram .treemap", position={"x": 5, "y": 5})
    pg.wait_for_timeout(400)
    got = pg.evaluate("""(t) => {
      const z = document.querySelector('.zoom > figure > .treemap'), card = document.querySelector(`#nc-${t} figure.diagram .treemap`);
      if (!z) return null;
      const a = z.getBoundingClientRect(), c = card.getBoundingClientRect();
      return {zw: a.width, zh: a.height, cw: c.width, ch: c.height, leaves: z.querySelectorAll('.tm-leaf').length};
    }""", t)
    pg.close()
    assert not errors, f"the click threw: {errors}"
    assert got, "a click on the treemap opened no zoom"
    assert got["zw"] > got["cw"] and got["leaves"] == 2, f"the zoomed treemap isn't bigger, with its boxes: {got}"
    assert abs(got["zw"] / got["zh"] - got["cw"] / got["ch"]) < 0.05, f"the zoomed treemap isn't the card's shape: {got}"


def treemap_links(b, port):
    if mermaid_drawer() is None: return  # diagrams are drawn only where n3-mermaid is built
    clip = lambda text, **k: str(json.loads(http(port, "/clips", {"text": text, **k}))["id"])
    a = clip("```diff\ndiff --git a/src/peer.rs b/src/peer.rs\n+// peer.rs's diff\n```")
    z = clip("```diff\ndiff --git a/tests/live.rs b/tests/live.rs\n+// live.rs's diff\n```")
    s = str(json.loads(http(port, "/stacks", {"name": "Treemap links", "clips": [int(a), int(z)]}))["id"])
    tm = clip(f'New lines by file:\n\n```mermaid\ntreemap-beta\n"Daemon"\n  "[peer.rs](/{s}/{a})": 222\n"Tests"\n  "[live.rs](/{s}/{z})": 179\n```')
    http(port, f"/stacks/{s}", {"clips": [int(tm), int(a), int(z)]})
    pg = page(b, port, s); pg.wait_for_selector(f"#c-{tm} a.tm-leaf", timeout=15000)
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    picked = lambda: pg.evaluate("document.querySelector('.card.picked')?.id")
    # a box that links goes to its document and picks it, and opens no zoom
    pg.click(f'#c-{tm} a.tm-leaf[title^="live.rs"]')
    until(lambda: picked() == f"c-{z}", f"a click on the live.rs box didn't pick its document: {picked()}", timeout=4)
    assert not pg.query_selector(".zoom"), "a click on a box that links opened the zoom"
    assert pg.evaluate("location.pathname") == f"/{s}/{z}", f"the address isn't the document's: {pg.url}"
    # the treemap opened to fill the window: a box there goes too, and the zoom closes
    pg.click(f"#c-{tm} figure.diagram .treemap", position={"x": 3, "y": 3})
    until(lambda: pg.query_selector(".zoom a.tm-leaf"), "a click on the treemap's frame opened no zoom", timeout=4)
    pg.click('.zoom a.tm-leaf[title^="peer.rs"]')
    until(lambda: picked() == f"c-{a}", f"a click on the zoomed peer.rs box didn't pick its document: {picked()}", timeout=4)
    assert not pg.query_selector(".zoom"), "the zoom stayed open after following a box's link"
    pg.close()
    assert not [e for e in errors if "atob" not in e], f"the clicks threw: {errors}"


def board_quiet(b, port):
    # an idle page wakes for the heartbeat and the time labels only: the
    # frame loop that times the gaps between frames runs around activity, and the unsent-text
    # pencil looks when a box can have changed (n3 #3367)
    request(port, "quokka contract: a board left alone")
    pg = b.new_page(viewport={"width": 1300, "height": 800})
    pg.add_init_script("""window.__frames = 0; const raf = window.requestAnimationFrame; window.requestAnimationFrame = (f) => raf((t) => { window.__frames++; f(t); });
      window.__ticks = []; const si = window.setInterval; window.setInterval = (f, ms, ...a) => si((...x) => { window.__ticks.push(['interval', ms]); return f(...x); }, ms, ...a);
      const st = window.setTimeout; window.setTimeout = (f, ms, ...a) => st((...x) => { window.__ticks.push(['timeout', ms || 0]); return f(...x); }, ms, ...a);""")
    pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector(".niri-col", timeout=15000); pg.wait_for_timeout(2500)
    pg.evaluate("window.__frames = 0; window.__ticks = []")
    pg.wait_for_timeout(3500)
    frames, ticks = pg.evaluate("window.__frames"), pg.evaluate("window.__ticks")
    assert frames == 0, f"an idle board asked for {frames} frames in 3.5 s"
    # the heartbeat's, every three seconds, and the time labels' one, which
    # waits a second, a minute or an hour (board.idle)
    others = [t for t in ticks if t not in (["interval", 3000], ["timeout", 1000], ["timeout", 60000], ["timeout", 3600000])]
    assert not others, f"an idle board ran timers besides the heartbeat's and the time labels' one: {ticks}"
    assert sum(t[0] == "timeout" for t in ticks) <= 4, f"the time labels' timer woke more than once a second: {ticks}"
    pg.keyboard.press("n"); pg.wait_for_timeout(400); pg.keyboard.type("quokka contract: text not sent yet")
    until(lambda: pg.evaluate("!document.getElementById('drafts').hidden"), "text typed in the New box didn't show the pencil")
    pg.keyboard.press("Enter")
    until(lambda: pg.evaluate("document.getElementById('drafts').hidden"), "the pencil stayed after the New box sent its text")
    pg.close()

# The checks that open no page are Nushell commands (tests/checks.nu), each
# told of its board as clanker is. One that fails ends with why, and leaves all
# it printed in WORK/<id>.err.
def nu(command, **env):
    return subprocess.run(["nu", "--no-config-file", "-c", f"use tests/checks.nu; {command}"], cwd=N3, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=900, env={**os.environ, **env})


def nu_check(id, port=""):
    r = nu(f"try {{ checks {id} }} catch {{|e| checks failed $e }}", N3_PORT=str(port), N3_URL=f"http://127.0.0.1:{port}", N3_STORE=STORES.get(port, ""))
    if r.returncode:
        open(os.path.join(WORK, f"{id}.err"), "w").write(r.stdout + r.stderr)
        raise AssertionError((r.stdout.strip() or r.stderr.strip()[-400:]).splitlines()[-1])
    return r.stdout.strip()


CHECKS = {"share.target": share_target, "penstar.fastink": penstar_fastink, "penstar.page": penstar_page, "penstar.count": penstar_count, "penstar.read": penstar_read, "penstar.actions": penstar_actions, "penstar.tables": penstar_tables, "penstar.headings": penstar_headings, "penstar.end": penstar_end, "penstar.new": penstar_new, "penstar.listink": penstar_listink, "penstar.covers": penstar_covers, "penstar.live": penstar_live, "iphone.page": iphone_page, "iphone.search": iphone_search, "iphone.home.rows": iphone_home_rows, "penstar.covers.stacks": penstar_covers_docs, "respond.inflight": respond_inflight, "penstar.zoom": penstar_zoom, "penstar.turn": penstar_turn,
          "followup.menu": followup_menu, "footer.here": footer_here, "footer.wide": footer_wide, "menu.room": menu_room, "scroll.rules": scroll_rules, "menu.asks": menu_asks, "menu.ghost": menu_ghost, "menu.slide": menu_slide, "clear.note": clear_note, "clear.place": clear_place, "clear.fade": clear_fade, "keys.stash": keys_stash, "menu.server": menu_server, "tag.zoom": tag_zoom, "new.folds": new_folds, "stream.diag": stream_diag, "stream.short": stream_short,
          "board.idle": board_idle, "board.quiet": board_quiet, "focus.inplace": focus_inplace, "focus.still": focus_still, "stack.diff": stack_diff, "tab.focus": tab_focus, "tabs.glide": tabs_glide, "takeout.menu": takeout_menu, "move.menu": move_menu, "clear.settled": clear_settled, "clear.any": clear_any, "clear.stack": clear_doc, "keys.two": keys_two, "code.colours": code_colours, "mode.tabs": mode_tabs, "experiment.page": experiment_page, "media.vendored": media_vendored, "telemetry.beat": telemetry_beat, "keys.wide": keys_wide, "keys.tag": keys_tag, "add.menu": add_menu, "stack.card": doc_card, "paste.menu": paste_menu, "box.one": box_one, "keys.head": keys_head, "find.fts": find_fts, "find.filter": find_filter, "drafts.column": drafts_column, "recent.undo": recent_undo, "move.light": move_light, "find.gone": find_gone, "keys.escape": keys_escape, "find.mid": find_mid, "drop.clip": drop_clip, "stack.ids": stack_ids, "bookmark": bookmark, "rename.stack": rename_doc, "menu.scroll": menu_scroll, "menu.hover": menu_hover, "place.path": place_path, "place.old": place_old, "clip.link": clip_link, "clip.far": clip_far, "clip.window": clip_window, "answer.card": answer_card, "spot.reload": spot_reload, "followup.moving": followup_moving, "focus.link": focus_link, "fork.action": fork_action, "annotate": annotate, "about.first": about_first, "edit.vim": edit_vim, "thread.tab": thread_tab,
          "stack.title": stack_title, "stack.projected": stack_projected, "live.card": live_card, "live.move": live_move, "row.still": row_still, "view.gap": view_gap, "rec.take": rec_take, "video.inline": video_inline, "video.keys": video_keys, "clip.versions": clip_versions, "clip.retype": clip_retype, "clip.types": clip_types, "clip.viewed": clip_viewed, "clip.sticky": clip_sticky, "diff.colours": diff_colours, "diff.whitespace": diff_whitespace, "dots.menu": dots_menu, "diff.copy": diff_copy, "quote.copy": quote_copy, "diff.edges": diff_edges, "chart.palette": chart_palette, "board.window": board_window, "board.slide": board_slide, "treemap.draws": treemap_draws, "timeline.draws": timeline_draws, "visuals.row": visuals_row, "chess.board": chess_board, "chess.moves": chess_moves, "chess.phone": chess_phone, "chess.notes": chess_notes, "zoom.slides": zoom_slides, "treemap.zoom": treemap_zoom, "treemap.links": treemap_links, "proofread": proofread, "settings.wrap": settings_wrap, "table.sort": table_sort, "card.html": card_html, "table.typed": table_typed}


# What a check's pages do, said to the check as it happens: each key
# pressed outside a box, each menu row run (by click or Enter) with the
# menu's heading, the heading above the row and what was typed, and each
# card button with a data-action.
TOUCH_JS = r"""(() => {
  const say = (kind, what) => { try { window.__n3touch?.(kind, what); } catch (e) {} };
  const menu = () => document.getElementById('niri-menu');
  const row = (b) => {
    const m = menu(), p = m.querySelector(':scope > p'), l = b.querySelector('.lbl');
    let g = b.previousElementSibling; while (g && !g.classList.contains('menu-head')) g = g.previousElementSibling;
    const text = l ? l.firstChild?.textContent : [...b.childNodes].filter((n) => n.nodeType === 3).map((n) => n.textContent).join('');
    const label = (text || '').trim();
    // whether the row is an ask's choice
    const choice = [...document.querySelectorAll('.card .choices > .choice[data-v]')].some((c) => label === c.dataset.v || label.startsWith(c.dataset.v + ' + \u201c'));
    say('row', {label, choice, head: p && !p.hidden ? p.textContent.trim() : '', group: g ? g.textContent.trim() : '', typed: (m.querySelector('input:not([type=hidden])')?.value || '').trim()});
  };
  addEventListener('keydown', (e) => {
    // keys only count on the board's own page, which has the menu
    const m = menu(); if (!m) return;
    if (!m.hidden && m.contains(e.target)) { if (e.key === 'Enter') { const b = m.querySelector('.choice.picked'); if (b) row(b); } return; }
    // the board opens its menu with Ctrl+U where the browser isn't a Mac's
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'u') return say('key', '⌘U');
    // the clanker's terminal takes Cmd+Enter (Ctrl+Enter) from its own input too
    if ((e.metaKey || e.ctrlKey) && e.key === 'Enter' && e.target.closest?.('#clanker-col')) return say('key', '⌘Enter');
    if (e.ctrlKey || e.metaKey || e.altKey || e.repeat || e.target.closest?.('input, textarea, select, [contenteditable]')) return;
    // a named key (Enter) as the ? list names it, a letter in capitals
    say('key', e.key === 'Escape' ? 'Esc' : e.key.length > 1 ? e.key : (e.shiftKey && /^[A-Z]$/.test(e.key) ? '⇧' : '') + e.key.toUpperCase());
  }, true);
  addEventListener('click', (e) => {
    const b = e.target.closest?.('#niri-menu .choice'); if (b) row(b);
    const a = e.target.closest?.('[data-action]'); if (a) say('action', a.dataset.action);
  }, true);
})();"""


class Spy:
    """The browser a check is handed: each page it opens sends its check's
    name as a header, which the board's log keeps, and says its keys and
    menu rows to the check's touches."""
    def __init__(self, b, check): self.b, self.check = b, check
    def __getattr__(self, k): return getattr(self.b, k)
    def _kw(self, kw): return {**kw, "extra_http_headers": {**kw.get("extra_http_headers", {}), "x-n3-check": self.check}}
    def _watch(self, x):
        x.add_init_script(TOUCH_JS)
        x.expose_function("__n3touch", lambda kind, what: TOUCHES[self.check].add((kind, json.dumps(what, ensure_ascii=False, sort_keys=True))))
        return x
    def new_context(self, **kw): return self._watch(self.b.new_context(**self._kw(kw)))
    def new_page(self, **kw): return self._watch(self.b.new_page(**self._kw(kw)))


def spied(run):
    # a clanker command a check runs is one it touches
    def go(args, *a, **kw):
        cmd = " ".join(args) if isinstance(args, list) else str(args)
        if getattr(NOW, "check", None) and "use clanker.nu" in cmd:
            for c in re.findall(r"\bclanker ([a-z][\w-]*)\b(?!\.nu)", cmd): TOUCHES[NOW.check].add(("command", json.dumps(c)))
        return run(args, *a, **kw)
    return go


def _ms(stamp):
    # a scru128 id's first 48 bits are its time in milliseconds
    return int(stamp, 36) >> 80


def inventory(requests=(), rows=()):
    """The board's inventory (tests/inventory.nu): its items, and the name of
    the item each of these requests and menu rows is, all in one run of nu."""
    said = {"requests": [dict(zip(("method", "path", "query", "ua"), r)) for r in requests], "rows": [json.loads(r) for r in rows]}
    r = subprocess.run(["nu", "--no-config-file", "--stdin", "-c", "use tests/inventory.nu; $in | from json | inventory named $env.PWD | to json --raw"],
                       cwd=N3, input=json.dumps(said), capture_output=True, text=True)
    if r.returncode: raise RuntimeError(f"tests/inventory.nu failed: {r.stderr[-600:]}")
    return json.loads(r.stdout)


def tally():
    """What each check touched, as the inventory's items: the requests in
    the boards' logs, by the check's header, the check that started the
    board, or the check running on the board then; the frames each fresh
    board's store took, by the check running on it then; and what the
    checks' pages and commands said."""
    ran = collections.defaultdict(list)
    for p, t0, t1, c in WINDOWS: ran[p].append((t0 * 1000, t1 * 1000, c))
    on = lambda port, ms: next((c for t0, t1, c in ran[port] if t0 <= ms <= t1), None)
    out, asked = collections.defaultdict(set), collections.defaultdict(set)
    for log, (port, owner) in LOGS.items():
        if not os.path.exists(log): continue
        for l in open(log, errors="replace"):
            if not l.startswith("{"): continue
            try: e = json.loads(l)
            except ValueError: continue
            if e.get("message") != "request": continue
            r = e["request"]; h = r.get("headers", {})
            c = h.get("x-n3-check") or owner or on(port, _ms(e["stamp"]))
            if c: asked[(r["method"], r["path"], tuple(sorted(r.get("query") or {})), h.get("user-agent", ""))].add(c)
    rows = sorted({what for said in TOUCHES.values() for kind, what in said if kind == "row"})
    named = inventory(asked, rows)
    items, row_of = named["items"], dict(zip(rows, named["rows"]))
    for checks, name in zip(asked.values(), named["requests"]):
        for c in checks:
            if name: out[c].add(f"request: {name}")
    topics = {it["topic"] for it in items if it["kind"] == "event"}
    for port, (frames, follow) in FOLLOWS.items():
        follow.terminate(); follow.wait()
        for l in open(frames, errors="replace"):
            try: f = json.loads(l)
            except ValueError: continue
            c = on(port, _ms(f["id"]))
            if c and f["topic"] in topics: out[c].add(f"event: {f['topic']}")
    keys = {it["key"]: it for it in items if it["kind"] == "key"}
    for c, said in TOUCHES.items():
        for kind, raw in said:
            what = json.loads(raw)
            if kind == "command": out[c].add(f"command: clanker {what}")
            elif kind == "key" and what in keys: out[c].add(f"key: {keys[what]['name']}")
            elif kind == "row" and row_of[raw]: out[c].add(f"row: {row_of[raw]}")
    return {c: sorted(t) for c, t in sorted(out.items())}


# What GitHub says of a pull request, for the stand-in gh (tests/stand-ins/gh)
def gh_says(port, number=None, **more):
    d = os.path.join(WORK, f"gh-{port}"); os.makedirs(d, exist_ok=True)
    if number:
        checks = [{"name": n, "status": "COMPLETED", "conclusion": c} for n, c in more.pop("checks", {"test": "SUCCESS"}).items()]
        v = {"title": "feat: a wombat", "url": f"https://github.com/example/zoo/pull/{number}", "state": "OPEN", "headRefName": "wombat", "baseRefName": "main", "headRefOid": "0" * 40, "baseRefOid": "0" * 40, "body": "Adds a wombat.", "additions": 6, "deletions": 2,
             "commits": {"nodes": [{"commit": {"statusCheckRollup": {"contexts": {"nodes": checks}}}}]}, **more}
        f = os.path.join(d, f"example-zoo-{number}.json"); open(f + ".new", "w").write(json.dumps(v)); os.replace(f + ".new", f)
    return d


# what the pulls service drew of a pull request last, once it has drawn what
# GitHub says now
def drawn(port, number, what, test=lambda text: True):
    def look():
        f = [f["meta"] for f in frames(port, "n3.pr.stack") if f["meta"]["number"] == number]
        return f and f[-1]["from"] and test(json.loads(http(port, f"/clips.json?only={f[-1]['status']}"))[0]["text"]) and f[-1]
    return until(look, what, timeout=20)


# The pull request's repository, as GitHub has it, and a clone from before the
# pull request, which the board is told of
def zoo(d):
    hub, clone = os.path.join(d, "example", "zoo"), os.path.join(d, "clones", "zoo")
    git = lambda *a: subprocess.run(["git", "-c", "user.name=zoo", "-c", "user.email=zoo@example.com", *a], check=True, capture_output=True, text=True).stdout
    def put(files):
        for f, x in files.items():
            os.makedirs(os.path.dirname(os.path.join(hub, f)), exist_ok=True); open(os.path.join(hub, f), "wb").write(x if isinstance(x, bytes) else x.encode())
        git("-C", hub, "add", "."); git("-C", hub, "commit", "-qm", "zoo"); return git("-C", hub, "rev-parse", "HEAD").strip()
    git("init", "-qb", "main", hub)
    dig = "fn dig() {\n    one();\n    two();\n    three();\n    four();\n"
    put({"README.md": "The zoo.\n", "crates/burrow/src/wombat.rs": "old\n", "crates/burrow/src/den/tunnel.rs": dig + "-- a dug line\n}\n"})
    git("clone", "-q", hub, clone)
    git("-C", hub, "checkout", "-q", "--detach")
    head = put({"README.md": "The zoo.\na wombat\n", "crates/burrow/src/wombat.rs": "new\nmore", "crates/burrow/src/den/tunnel.rs": dig + "++ a new line\none\ntwo\n}\n", "wombat.png": b"\x89PNG\0\1"})
    git("-C", hub, "update-ref", "refs/pull/7/head", head)
    # main moves on, which is no part of the pull request
    git("-C", hub, "checkout", "-q", "main"); base = put({"README.md": "The zoo, and its gate.\n"})
    def push(files):
        git("-C", hub, "checkout", "-q", "--detach", "refs/pull/7/head"); new = put(files)
        git("-C", hub, "update-ref", "refs/pull/7/head", new); git("-C", hub, "checkout", "-q", "main"); return new
    return clone, {"baseRefOid": base, "headRefOid": head}, git("-C", hub, "diff", f"{base}...{head}", "--abbrev=10"), push


def pr_picture(b, port):
    # clanker picture puts a picture on the board and on GitHub at one path, and
    # the pulls service shows the board's own in the description it keeps; a picture
    # this board doesn't have keeps its link (n3 #3551)
    d = os.path.join(WORK, f"picture-{port}"); os.makedirs(d, exist_ok=True)
    png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
    shot = os.path.join(d, "a wombat.png"); open(shot, "wb").write(png)
    env = {**os.environ, "N3_URL": f"http://127.0.0.1:{port}", "N3_LOCAL": d, "GH_PUT": os.path.join(d, "put.json")}
    r = subprocess.run(["nu", "-c", f"use clanker.nu; clanker picture '{shot}' example/zoo"], cwd=N3, capture_output=True, text=True, env=env, timeout=120)
    assert r.returncode == 0, f"clanker picture failed: {r.stderr.strip()[-400:]}"
    url = r.stdout.strip()
    m = re.fullmatch(r"https://github\.com/example/zoo/blob/pr-assets(/uploads/[0-9a-z]+/a_wombat\.png)\?raw=true", url)
    assert m, f"clanker picture answered {url!r}"
    own = m.group(1); put = json.load(open(env["GH_PUT"]))
    assert put["to"] == ["PUT", f"repos/example/zoo/contents{own}"] and put["branch"] == "pr-assets" and base64.b64decode(put["content"]) == png, f"the picture went to GitHub as {put}"
    other = "https://github.com/example/zoo/blob/pr-assets/uploads/0nothere/den.png?raw=true"
    t = request(port, "A thread whose pull request has pictures.")
    gh_says(port, 8, body=f"![A wombat]({url})\n\n![A den]({other})")
    http(port, "/pulls", {"repo": "example/zoo", "number": 8, "thread": int(t)})
    # the board isn't told where a clone is, so the stack has no diffs and says why
    doc = drawn(port, 8, "a pull request followed got no stack that says it has no diffs", lambda x: "n3 isn't told where example/zoo's clone is" in x)
    text = json.loads(http(port, f"/clips.json?only={doc['description']}"))[0]["text"]
    assert text == f"![A wombat]({own})\n\n![A den]({other})", f"the description document says {text!r}"
    pg = page(b, port, str(doc["stack"]))
    until(lambda: pg.evaluate(f"document.querySelector('#c-{doc['description']} img')?.naturalWidth") == 1, "the picture didn't load in the description")
    pg.close()


def files_map(b, port):
    # A stack's files as a treemap, drawn again as you mark one (n3 #3604).
    diff = lambda p, add, cut: "```diff\ndiff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1,%d +1,%d @@\n" % (p, p, p, p, cut, add) + "".join(f"-old {i}\n" for i in range(cut)) + "".join(f"+new {i}\n" for i in range(add)) + "```"
    paths = [("crates/burrow/src/wombat.rs", 30, 10), ("crates/burrow/src/den/mod.rs", 15, 5), ("crates/pond/src/mod.rs", 8, 2)]
    ids = [int(json.loads(http(port, "/clips", {"text": diff(*p), "type": "diff"}))["id"]) for p in paths]
    m, note = [int(json.loads(http(port, "/clips", x))["id"]) for x in ({"text": "## Files by lines changed", "type": "files"}, {"text": "A note."})]
    s = json.loads(http(port, "/stacks", {"name": "Diffs to map", "clips": [m, note, *ids]}))["id"]
    pg = page(b, port, f"#col-s{s}"); other = page(b, port, f"#col-s{s}")
    look = lambda p: p.evaluate("""(m) => { const c = document.querySelector(`#c-${m} .file-map`); if (!c) return null; const d = [...c.querySelectorAll(':scope > div')].filter((e) => e.offsetHeight);
      return {says: c.querySelector('p').innerText.replace(/\\s+/g, ' ').trim(), maps: d.length, boxes: d.flatMap((e) => [...e.querySelectorAll('.tm-leaf')].map((a) => { const r = a.getBoundingClientRect(); return {to: a.getAttribute('href'), name: a.querySelector('.tm-name').textContent, area: r.width * r.height, faded: +getComputedStyle(a).opacity < 1, ink: getComputedStyle(a).backgroundColor}; }))}; }""", m)
    v = until(lambda: look(pg), "a document of type files draws no map")
    # each area's name is over its own files, and no key stands beside the map (n3 #4109)
    named = lambda p: p.evaluate("""(m) => [...document.querySelectorAll(`#c-${m} .file-map > div`)].filter((e) => e.offsetHeight).flatMap((e) => [...e.querySelectorAll('.tm-area')]).map((a) => { const h = a.querySelector('.tm-section'), t = h.getBoundingClientRect(); return [h.innerText.replace(/\\s+/g, ' ').trim(), [...a.querySelectorAll('.tm-leaf')].filter((l) => l.getBoundingClientRect().top >= t.bottom - 1).length]; })""", m)
    assert (n := named(pg)) == [["burrow 40", 1], ["burrow den 20", 1], ["pond 10", 1]], f"the areas and the files under each name are {n}"
    assert not pg.locator(f"#c-{m} .file-map li").count(), "the map has a key beside it"
    assert v["says"] == "Still to view: 3 All: 3" and v["maps"] == 1, f"the map's switch says {v}"
    assert [x["to"] for x in v["boxes"]] == [f"/{s}/{i}" for i in ids], f"the map's boxes don't link to the files' diffs, the most lines first: {v['boxes']}"
    # a name two files share comes with its folder
    assert [x["name"] for x in v["boxes"]] == ["wombat.rs", "den/mod.rs", "src/mod.rs"], f"the boxes are named {[x['name'] for x in v['boxes']]}"
    big, mid, small = [x["area"] for x in v["boxes"]]
    assert 1.7 < big / mid < 2.3 and 1.6 < mid / small < 2.4, f"the boxes aren't sized by lines changed, 40, 20 and 10: {[big, mid, small]}"
    assert len({x["ink"] for x in v["boxes"]}) == 3, f"the boxes of three areas aren't three colours: {v['boxes']}"
    pg.locator(f"#c-{m} [value=all]").check()
    pg.locator(f"#c-{ids[0]} .file-line input").click()
    v = until(lambda: (lambda x: x and x["says"].startswith("Still to view: 2") and x)(look(pg)), "marking a file viewed didn't redraw the map")
    assert v["maps"] == 1 and [x["faded"] for x in v["boxes"]] == [True, False, False], f"the map of all the files doesn't stay up, the viewed one faded: {v}"
    v = until(lambda: (lambda x: x and x["says"].startswith("Still to view: 2") and x)(look(other)), "another open page's map wasn't redrawn")
    assert [x["to"] for x in v["boxes"]] == [f"/{s}/{i}" for i in ids[1:]], f"the files still to view are {v['boxes']}"
    # a file marked viewed folds up, which moves the next one's box
    folded = lambda i: other.evaluate(f"(() => {{ const c = document.getElementById('c-{i}'); return c.querySelector('.file-line > [aria-expanded]').getAttribute('aria-expanded') === 'false' && !c.getAnimations({{subtree: true}}).length; }})()")
    for i in ids[1:]:
        other.locator(f"#c-{i} .file-line input").click()
        until(lambda: folded(i), "a file marked viewed didn't fold up")
    until(lambda: "You have viewed every file." in other.evaluate("(m) => document.querySelector(`#c-${m} .file-map`).innerText", m), "with every file viewed, the map says nothing")
    other.close()
    pg.locator(f"#c-{m} .file-map > div:last-child .tm-leaf").nth(1).click()
    until(lambda: pg.evaluate("location.pathname") == f"/{s}/{ids[1]}", "a click on a box didn't go to its diff")


def pr_stack(b, port):
    # A pull request the board follows gets a stack (n3 #5714, #9338): its status, its
    # description, a table of its lines added and removed by area (n3
    # #2257), and a document for each file's diff, with the thread that made it;
    # the menu offers its squash merge, and once one is scheduled, no second
    t = request(port, "A thread that opened a pull request.")
    clone, now, diff, push = zoo(os.path.join(WORK, f"pr-{port}"))
    code, said = post_status(port, "/pulls", {"repo": "example/burrow", "folder": clone})
    assert code == 400 and "folder must be a clone of example/burrow" in said, f"a folder that is another repository's clone answered {code} {said}"
    code, said = post_status(port, "/pulls", {"repo": "example/zoo", "number": 7})
    assert code == 400 and not frames(port, "n3.repo"), f"a pull request with no thread answered {code} {said}"
    gh_says(port, 7, **now)
    http(port, "/pulls", {"repo": "example/zoo", "folder": clone, "number": 7, "thread": int(t), "try": "on a preview of its branch"})
    doc = drawn(port, 7, "a pull request followed got no stack")
    s = next(x for x in json.loads(http(port, "/stacks.json")) if x["id"] == doc["stack"])
    assert s["name"] == "zoo #7 feat: a wombat", f"the stack is named {s['name']!r}"
    text = {c["id"]: c["text"] for c in json.loads(http(port, f"/clips.json?only={','.join(map(str, s['clips']))}"))}
    st, desc, tm, fmap, *files = [text[i] for i in s["clips"]]
    assert s["clips"][:4] == [doc["status"], doc["description"], doc["areas"], doc["map"]], f"the stack's documents are {s['clips']}, not its status, description, lines by area and map first: {doc}"
    assert '<p data-pr="zoo #7" data-state="open" data-checks="green">' in st and f"Made in [#{t}](/{t})" in st, f"the status document says {st!r}"
    # both texts of a file with lines added and removed, once
    sided = [c for c in json.loads(http(port, "/clips.json")) if c.get("sides") and c["id"] in s["clips"]]
    assert [(c["id"], c["sides"]["path"], c["sides"]["hash"] == c["hash"]) for c in sided] == [(s["clips"][5], "crates/burrow/src/den/tunnel.rs", True), (s["clips"][6], "crates/burrow/src/wombat.rs", True)], f"the files with both texts are {[(c['id'], c['sides']) for c in sided]}"
    assert desc == "Adds a wombat.", f"the description document says {desc!r}"
    # each file's diff is git's own, from the clone, which had none of the PR's
    # commits: the function a hunk is in, a text with no newline at its end
    # and a binary file too
    want = ["```diff\n" + x.rstrip("\n") + "\n```" for x in re.split(r"(?m)^(?=diff --git )", diff) if x]
    assert files == want and len(files) == 4, f"the files' documents aren't git's diffs: {files} not {want}"
    # an area is a file's second and third folders, src left out, or its one
    # folder, or the repository's name at its top; the most lines first,
    # each linking to its file's document, a removed line that starts with ---
    # counted
    rows = re.findall(r'<tr><td><a href="/(\d+)/(\d+)">([^<]+)</a></td><td class="added" data-value="(\d+)">\+\d+</td><td class="removed" data-value="(\d+)">&minus;\d+</td>', tm)
    want = [(str(s["id"]), str(s["clips"][5]), "burrow&nbsp;den", "3", "1"), (str(s["id"]), str(s["clips"][6]), "burrow", "2", "1"), (str(s["id"]), str(s["clips"][4]), "zoo", "1", "0")]
    assert rows == want and '<td><b>Total</b></td><td class="added">+6</td><td class="removed">&minus;2</td>' in tm, f"the table by area says {tm!r}"
    pg = page(b, port, str(s["id"]))
    bars = pg.evaluate(f"""[...document.querySelectorAll('#c-{doc["areas"]} .line-bar')].map((r) => [...r.children].map((i) => [i.className, Math.round(i.getBoundingClientRect().width), getComputedStyle(i).backgroundColor]))""")
    assert len(bars) == 3 and [k for k, _, _ in bars[0]] == ["added", "removed"] and [k for k, _, _ in bars[2]] == ["added"], f"the table doesn't draw a bar of added and removed for each area: {bars}"
    (_, g, green), (_, r, red) = bars[0]
    assert abs(g - 3 * r) <= 2 and abs(bars[1][0][1] - 2 * r) <= 2 and green != red, f"the bars' parts aren't as wide as their lines, green and red: {bars}"
    until(lambda: "in stack zoo #7" in pg.evaluate(f"document.getElementById('nc-{t}')?.innerText || ''"), "the thread that opened the PR doesn't say it is in the PR's stack")
    # Enter after typing sends just your words, as a thread in the stack,
    # never a merge (n3 #982)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("how do I try it"); rows_in(pg); pg.keyboard.press("Enter")
    until(lambda: any(c["text"] == "how do I try it" for c in cards(port)), "Enter after typing on the PR's stack didn't send the words as a thread")
    assert not any(c["text"].startswith("Squash merge zoo #7, how do I try it") for c in cards(port)), "Enter after typing on the PR's stack sent a squash merge"
    # the menu's squash merge, with what you typed and without, each picked
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg); pg.keyboard.type("after the release"); rows_in(pg)
    ok = pg.evaluate("() => { const r = [...document.querySelectorAll('#niri-menu .choice')].find((e) => e.textContent.trim().startsWith('Squash merge zoo #7 + ')); if (r) r.click(); return !!r; }")
    assert ok, "the menu offers no squash merge with what you typed"
    until(lambda: any(c["text"] == "Squash merge zoo #7, after the release" for c in cards(port)), "the squash merge with what you typed sent no task")
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    menu_click(pg, "Squash merge zoo #7")
    until(lambda: any(c["text"] == "Squash merge zoo #7" for c in cards(port)), "the squash merge sent no task")
    pg.close()
    http(port, "/pulls", {"repo": "example/zoo", "number": 7, "scheduled": "merges when its checks pass"})
    drawn(port, 7, "the scheduled merge isn't on the status document", lambda x: "data-scheduled" in x and "merges when its checks pass" in x and "Try it: on a preview" in x)
    pg = page(b, port, str(s["id"]))
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    rows = pg.evaluate("[...document.querySelectorAll('#niri-menu .choice')].map((e) => e.textContent.trim())")
    assert not any(r.startswith("Squash merge") for r in rows), f"the menu offers a second merge once one is scheduled: {rows}"
    pg.close()
    # a check that finishes changes the status alone: git isn't asked, so a
    # clone that isn't there is not missed
    os.rename(clone, clone + ".away")
    gh_says(port, 7, **now, checks={"test": "SUCCESS", "slow": "SUCCESS"})
    d = drawn(port, 7, "a check that finished didn't reach the status document", lambda x: "2 passed" in x)
    os.rename(clone + ".away", clone)
    one = lambda c: json.loads(http(port, f"/clips.json?only={c}"))[0]
    assert "aren't up to date" not in one(d["status"])["text"] and d["files"] == doc["files"], "a check that finished had the files' diffs made again"
    # nor does a push make again a file it doesn't touch: words of your own
    # in its document stay
    http(port, f"/clips/{s['clips'][4]}", {"clip_text": "My own words.", "quiet": True})
    # When GitHub's answer changes, the same stack shows it with nothing asked of
    # the board: a new commit's file comes last, words of your own in place of
    # the table stay, a map you dropped stays out, and a stack you cleared stays
    # cleared, with no task filed
    stacks = lambda: [x for x in json.loads(http(port, "/stacks.json")) if x["name"].startswith("zoo #7 ")]
    mine = "## Lines by area\n\nMostly tests."
    http(port, f"/clips/{doc['areas']}", {"clip_text": mine, "quiet": True})
    http(port, f"/stacks/{s['id']}", {"drop": doc["map"]})
    http(port, "/tag", {"target": f"s{s['id']}", "tag": "cleared", "on": True})
    until(lambda: f'id="nc-s{s["id"]}"' not in http(port, "/"), "the stack didn't clear")
    n = len(cards(port)); had = len(one(s["clips"][6])["versions"])
    head = push({"crates/burrow/src/wombat.rs": "new\nmore\nstill\n", "crates/burrow/src/zebra.rs": "stripes\n"})
    gh_says(port, 7, **{**now, "headRefOid": head}, checks={"test": "SUCCESS", "lint": "FAILURE"}, body="Adds a wombat and a zebra.")
    changed = lambda: drawn(port, 7, "a change on GitHub didn't reach the status document", lambda x: 'data-checks="failed"' in x and "Failed: lint." in x)
    new = until(lambda: next((d for d in [changed()] if "crates/burrow/src/zebra.rs" in d["files"]), None), "the new commit's file got no document")
    [x] = stacks(); want = [i for i in s["clips"] if i != doc["map"]]; want.insert(len(want) - 1, new["files"]["crates/burrow/src/zebra.rs"])
    assert x["id"] == s["id"] and x["clips"] == want, f"after a new commit the stack holds {x}, not {want}"
    assert one(doc["description"])["text"] == "Adds a wombat and a zebra." and one(doc["areas"])["text"] == mine, "the description isn't GitHub's, or the table lost words of your own"
    assert one(s["clips"][4])["text"] == "My own words.", "a push made the diff of a file it doesn't touch again"
    c = one(s["clips"][6]); assert "+still" in c["text"] and len(c["versions"]) == had + 1 and c["sides"]["hash"] == c["hash"], f"the changed file is {dict(c, text='')}"
    assert f'id="nc-s{s["id"]}"' not in http(port, "/") and not [c for c in cards(port)[n:] if "zoo #7" in c["text"]], "a change on GitHub brought the cleared stack back, or filed a task"
    # merged is the last change, and GitHub is asked about it no more
    gh_says(port, 7, **{**now, "headRefOid": head}, state="MERGED")
    drawn(port, 7, "the merge didn't reach the status document", lambda x: 'data-state="merged"' in x and "data-scheduled" not in x)
    asked = lambda: open(os.path.join(gh_says(port), "asked")).read().count("example/zoo#7\n")
    n = asked(); time.sleep(5); assert asked() == n, "GitHub is still asked about a merged pull request"


CHECKS["files.map"] = files_map
CHECKS["pr.stack"] = pr_stack
CHECKS["pr.picture"] = pr_picture

def bar_local(b, port):
    # A host's script appends n3.local-bar frames; the bar shows the newest
    def frame(pills):
        append(port, "n3.local-bar?ttl=last:1", {"pills": pills})
    pills = lambda pg: pg.evaluate("[...document.querySelectorAll('#local-bar .local-pill')].map((p) => [p.textContent, p.title])")
    request(port, "a thread under the top bar")
    pg = page(b, port)
    assert pills(pg) == [] and pg.evaluate("document.getElementById('local-bar')?.getBoundingClientRect().width") == 0, "with no frame, the slot isn't empty or takes room"
    frame([{"text": "12G", "title": "disk <free>"}])
    until(lambda: pills(pg) == [["12G", "disk <free>"]], "an open page didn't take a new frame's pill, with its title")
    frame([{"text": "9G", "title": "disk"}, {"text": "3 h", "title": "hours"}])
    until(lambda: [t for t, _ in pills(pg)] == ["9G", "3 h"], "a newer frame didn't replace the pills")
    assert pg.evaluate("document.getElementById('local-bar').nextElementSibling?.id") == "conn", "the pills aren't beside the connection's dot"
    pg.close()
    pg = page(b, port)
    assert [t for t, _ in pills(pg)] == ["9G", "3 h"], "a fresh page didn't draw the newest frame's pills"
    pg.set_viewport_size({"width": 390, "height": 700}); pg.wait_for_timeout(500)
    pg.click("#settings > summary"); pg.wait_for_timeout(300)
    assert pg.evaluate("!!document.getElementById('local-bar').closest('#settings')"), "on a narrow screen the pills aren't in the menu"
    pg.close()
CHECKS["bar.local"] = bar_local


# nu in the board's terminal at path (/term, the drop-down's, or
# /term/clanker, the clanker's) reads what is typed next: the plugin reports
# its cursor just after nu's prompt, which ends "> ", or ": " in vi's insert
# mode. nu prints its banner before it draws the prompt, so the banner says
# only that nu started.
def at_prompt(port, path="/term"):
    try:
        c = json.loads(http(port, f"{path}/win?top=0&h=1"))["cursor"]
        row = json.loads(http(port, f"{path}/win?top={c['y']}&h=1"))["html"]
    except urllib.error.HTTPError:
        return False  # no terminal by that name yet
    return c["visible"] and bool(re.search(r"[>:] $", unescape(re.sub(r"<[^>]+>", "", row))[:c["x"]]))


# What a check types next on a page reaches nu in the terminal named (quake,
# the drop-down, or clanker): the terminal's element holds the page's focus,
# and nu is at its prompt. A terminal's rows can show before its element
# takes the focus, and keys typed then went to the board, or to the
# terminal that held the focus (n3 #8168).
def typing(pg, port, term="quake"):
    box, path, name = {"quake": ("#term-drop", "/term", "the drop-down"), "clanker": ("#clanker-col", "/term/clanker", "the clanker's terminal")}[term]
    until(lambda: pg.evaluate(f"!!document.querySelector('{box} ghostty-term')?.contains(document.activeElement)"), f"{name} shows, but typing doesn't go to it")
    until(lambda: at_prompt(port, path), f"nu in {name} never drew its prompt", timeout=15)


def term_drop(b, port):
    # the drop-down terminal (n3 #5693), on a board that loaded
    # nu_plugin_ghostty: launch() passes it where this host has it, and a
    # host without it skips the check (needs: ghostty)
    t = request(port, "A thread under the terminal.")
    pg = page(b, port, f"#col-{t}")
    assert pg.evaluate("!!document.getElementById('term-drop')"), "the board has no drop-down terminal: did it load nu_plugin_ghostty (N3_GHOSTTY)?"
    # pages come and go, and every page's stream follows the terminal: 20
    # streams opened and closed in turn each draw the board, where the
    # plugin's 16 streams of every terminal once ran out (n3 #5693)
    for i in range(20):
        r = urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/sse?v=many{i}&at=", headers={"Accept": "text/event-stream", "datastar-request": "true"}), timeout=15)
        end, drew = time.time() + 10, False
        while time.time() < end and not drew: drew = b"niri-col" in r.readline()
        r.close()
        assert drew, f"page stream {i + 1} of 20, opened after {i} had closed, drew no board"
    shown = "getComputedStyle(document.getElementById('term-drop')).visibility === 'visible'"
    rows = "document.querySelector('#term-drop ghostty-term .win')?.innerText || ''"
    assert not pg.evaluate(shown), "the terminal shows before it is opened"
    # count the ticks the page's stream hands the page
    pg.evaluate("() => { const f = window.n3TermTick; window.ticks = 0; window.n3TermTick = (s) => { window.ticks++; f(s); }; }")
    pg.keyboard.press("Control+Backquote")
    until(lambda: pg.evaluate(shown), "Ctrl and the backquote don't open the terminal")
    # what is typed reaches nu, and its answer comes back, as rows the page
    # asks for when a tick comes on its stream
    typing(pg, port); pg.keyboard.type("expr 2 + 40"); pg.keyboard.press("Enter")
    until(lambda: re.search(r"^42\s*$", pg.evaluate(rows), re.M), "what was typed didn't reach the terminal, or its answer didn't come back", timeout=10)
    assert pg.evaluate("window.ticks") > 0, "the terminal's rows came back with no tick on the page's stream"
    # a backquote alone goes to the terminal, which stays open
    pg.keyboard.type("`")
    until(lambda: "`" in pg.evaluate(rows), "a backquote typed alone didn't reach the terminal")
    assert pg.evaluate(shown), "a backquote typed alone closed the terminal"
    pg.keyboard.press("Backspace")
    # every page shows the same terminal
    pg2 = page(b, port, f"#col-{t}")
    pg2.keyboard.press("Control+Backquote")
    until(lambda: re.search(r"^42\s*$", pg2.evaluate(rows), re.M), "a second page doesn't show the same terminal", timeout=10)
    pg2.close()
    # closed, it keeps running, and the stream sends no ticks
    pg.keyboard.press("Control+Backquote")
    until(lambda: not pg.evaluate(shown), "Ctrl and the backquote don't close the terminal")
    pg.wait_for_timeout(600)
    n = pg.evaluate("window.ticks")
    http(port, "/term/input", {"t": "text", "s": "expr 3 + 4\r"})
    pg.wait_for_timeout(1500)
    assert pg.evaluate("window.ticks") == n, "the page's stream sent the terminal's ticks while it was closed"
    pg.keyboard.press("Control+Backquote")
    until(lambda: re.search(r"^7\s*$", pg.evaluate(rows), re.M), "the terminal didn't run what it was sent while it was closed", timeout=10)
    # once its program ends, the next opening starts a new one
    pg.keyboard.type("exit"); pg.keyboard.press("Enter")
    until(lambda: pg.evaluate("!!document.querySelector('#term-drop ghostty-term.ended .ended-note')"), "the terminal doesn't say its program ended", timeout=10)
    pg.keyboard.press("Control+Backquote")
    until(lambda: not pg.evaluate(shown), "Ctrl and the backquote don't close an ended terminal")
    pg2 = page(b, port, f"#col-{t}")
    pg2.keyboard.press("Control+Backquote")
    until(lambda: "Nushell" in pg2.evaluate(rows), "a second page doesn't show the new terminal", timeout=15)
    pg.keyboard.press("Control+Backquote")
    fresh = lambda: pg.evaluate("!!document.querySelector('#term-drop ghostty-term:not(.ended)')") and "Nushell" in pg.evaluate(rows) and not re.search(r"^7\s*$", pg.evaluate(rows), re.M)
    try: until(fresh, "", timeout=15)
    except AssertionError:
        cls, last = pg.evaluate("document.querySelector('#term-drop ghostty-term')?.className"), pg.evaluate(rows).strip()[-160:]
        raise AssertionError(f"opening the terminal after its program ended doesn't start a new one: its class is {cls!r}, its last rows {last!r}")
    # opened again, it is left as it is, on every page
    first = json.loads(http(port, "/term/open", {}))["started"]
    assert json.loads(http(port, "/term/open", {}))["started"] == first, "opening the running terminal again started a new program"
    # and when another page starts a new program, a page that shows the ended one follows
    typing(pg, port); pg.keyboard.type("expr 60 + 6"); pg.keyboard.press("Enter")
    for p in (pg, pg2): until(lambda: re.search(r"^66\s*$", p.evaluate(rows), re.M), "what was typed doesn't show on both pages", timeout=10)
    pg.keyboard.type("exit"); pg.keyboard.press("Enter")
    for p in (pg, pg2): until(lambda: p.evaluate("!!document.querySelector('#term-drop ghostty-term.ended')"), "a page that shows the terminal doesn't say its program ended", timeout=10)
    pg2.keyboard.press("Control+Backquote"); pg2.keyboard.press("Control+Backquote")
    for p in (pg2, pg): until(lambda: p.evaluate("document.querySelectorAll('#term-drop ghostty-term').length === 1 && !document.querySelector('#term-drop ghostty-term.ended')") and "Nushell" in p.evaluate(rows) and not re.search(r"^66\s*$", p.evaluate(rows), re.M),
                              "a page that showed the ended terminal doesn't show the new one another page started, or still has the old one's text", timeout=15)
    pg2.close()
    pg.close()


CHECKS["term.drop"] = term_drop


def term_clanker(b, port):
    # the clanker's own terminal (n3 #6918), on a board that loaded
    # nu_plugin_ghostty: the row's last column, apart from the drop-down,
    # which stays the person's (needs: ghostty)
    ts = [request(port, f"A thread beside the clanker's terminal, {i}.") for i in range(3)]
    pg = page(b, port, f"#col-{ts[-1]}")
    assert pg.evaluate("!!document.getElementById('clanker-col')"), "the board has no column for the clanker's terminal: did it load nu_plugin_ghostty (N3_GHOSTTY)?"
    erows = "document.querySelector('#clanker-col ghostty-term .win')?.innerText || ''"
    drows = "document.querySelector('#term-drop ghostty-term .win')?.innerText || ''"
    box = lambda: pg.evaluate("(() => { const r = document.getElementById('clanker-col').getBoundingClientRect(); return {left: r.left, right: r.right, last: Math.max(...[...document.querySelectorAll('.niri-col')].map((c) => c.getBoundingClientRect().right))}; })()")
    shows = lambda: (lambda r: r["left"] < pg.viewport_size["width"] and r["right"] > 0)(box())
    # it stands after every thread, and H and L reach it beside the last one
    pg.keyboard.press("Shift+H"); pg.wait_for_timeout(900)
    r = box()
    assert r["left"] >= r["last"], f"the clanker's column isn't the row's last: it starts at {r['left']}, and a thread's column ends at {r['last']}"
    assert not shows(), "the clanker's column shows beside the first column, three columns from it"
    pg.keyboard.press("Shift+L")
    until(shows, "Shift L to the last column doesn't bring the clanker's column into view beside it")
    # in view, it opens, and what is typed in it comes back on the page's own stream
    pg.evaluate("() => { const f = window.n3ClankTick; window.ticks = 0; window.n3ClankTick = (s) => { window.ticks++; f(s); }; }")
    until(lambda: pg.evaluate("!!document.querySelector('#clanker-col ghostty-term[data-started]')"), "the clanker's column never opened its terminal", timeout=10)
    pg.click("#clanker-col .clanker-term")
    typing(pg, port, "clanker"); pg.keyboard.type("expr 2 + 40"); pg.keyboard.press("Enter")
    until(lambda: re.search(r"^42\s*$", pg.evaluate(erows), re.M), "what was typed in the clanker's column didn't reach its terminal, or its answer didn't come back", timeout=10)
    assert pg.evaluate("window.ticks") > 0, "the clanker's rows came back with no tick on the page's stream"
    # the drop-down is another terminal, the person's
    pg.keyboard.press("Control+Backquote")
    typing(pg, port)
    eh, dh = pg.evaluate("document.querySelector('#clanker-col ghostty-term').dataset.started"), pg.evaluate("document.querySelector('#term-drop ghostty-term').dataset.started")
    assert eh != dh, f"the drop-down and the clanker's column show the same terminal, whose program started at {eh}"
    assert not re.search(r"^42\s*$", pg.evaluate(drows), re.M), "what was typed in the clanker's column shows in the drop-down"
    pg.keyboard.type("expr 5 + 5"); pg.keyboard.press("Enter")
    until(lambda: re.search(r"^10\s*$", pg.evaluate(drows), re.M), "what was typed in the drop-down didn't reach it", timeout=10)
    assert not re.search(r"^10\s*$", pg.evaluate(erows), re.M), "what was typed in the drop-down shows in the clanker's column"
    pg.keyboard.press("Control+Backquote")
    # closed, the drop-down gives the focus back to the clanker's terminal,
    # which takes the keys: a click on a thread's column gives them to the board
    assert pg.evaluate("!!document.activeElement.closest('#clanker-col')"), "closing the drop-down didn't give the focus back to the clanker's terminal"
    last = pg.evaluate("[...document.querySelectorAll('.niri-col:not(.gone)')].at(-1).dataset.thread")
    pg.click(f"#nc-{last} .stack-head")
    # out of view, the stream sends none of its ticks; back in view, it shows what ran meanwhile
    pg.keyboard.press("Shift+H")
    until(lambda: not shows(), "Shift H to the first column leaves the clanker's column in view")
    pg.wait_for_timeout(600)
    n = pg.evaluate("window.ticks")
    http(port, "/term/clanker/input", {"t": "text", "s": "expr 3 + 4\r"})
    pg.wait_for_timeout(1500)
    assert pg.evaluate("window.ticks") == n, "the page's stream sent the clanker's ticks while its column was out of view"
    pg.keyboard.press("Shift+L")
    until(lambda: re.search(r"^7\s*$", pg.evaluate(erows), re.M), "back in view, the clanker's column doesn't show what its terminal ran meanwhile", timeout=10)
    # the iPhone: Clanker in the header opens the same terminal as a page, and a tap types into it
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852}, has_touch=True, is_mobile=True)
    ph = ctx.new_page(); ph.goto(f"http://127.0.0.1:{port}/{ts[0]}")
    ph.click(".phone-head a[href='/clanker']")
    at(ph, "/clanker", "Clanker in the iPhone's header doesn't open /clanker")
    until(lambda: re.search(r"^7\s*$", ph.evaluate(erows), re.M), "the iPhone's /clanker doesn't show the clanker's terminal", timeout=15)
    assert ph.evaluate("document.querySelector('#clanker-col ghostty-term').dataset.started") == eh, "the iPhone's /clanker shows another terminal than the board's column"
    ph.tap("#clanker-col .clanker-term")
    typing(ph, port, "clanker"); ph.keyboard.type("expr 40 + 3"); ph.keyboard.press("Enter")
    until(lambda: re.search(r"^43\s*$", ph.evaluate(erows), re.M), "what was typed on the iPhone's /clanker didn't come back there", timeout=10)
    until(lambda: re.search(r"^43\s*$", pg.evaluate(erows), re.M), "what was typed on the iPhone didn't show in the board's column", timeout=10)
    ctx.close()
    # once its program ends, a click starts a new one
    pg.click("#clanker-col .clanker-term")
    typing(pg, port, "clanker"); pg.keyboard.type("exit"); pg.keyboard.press("Enter")
    until(lambda: pg.evaluate("!!document.querySelector('#clanker-col ghostty-term.ended .ended-note')"), "the clanker's column doesn't say its program ended", timeout=10)
    pg.click("#clanker-col .clanker-term")
    fresh = lambda: pg.evaluate("!!document.querySelector('#clanker-col ghostty-term:not(.ended)')") and "Nushell" in pg.evaluate(erows) and not re.search(r"^43\s*$", pg.evaluate(erows), re.M)
    until(fresh, "a click on the clanker's column after its program ended doesn't start a new one", timeout=15)
    pg.close()


CHECKS["term.clanker"] = term_clanker


def term_focus(b, port):
    # the clanker's terminal is selected or focused, as a pane of
    # nu_plugin_ghostty's panes demo (n3 #6918), and its cursor sits on the
    # row the plugin reports (n3 #6990) (needs: ghostty)
    ts = [request(port, f"A thread before the clanker's focus, {i}.") for i in range(2)]
    pg = page(b, port, f"#col-{ts[-1]}")
    erows = "document.querySelector('#clanker-col ghostty-term .win')?.innerText || ''"
    st = lambda: pg.evaluate("""() => { const e = document.getElementById('clanker-col'), t = e.querySelector('ghostty-term'), c = t?.querySelector('.cursor');
      return {here: e.classList.contains('here'), focused: !!t?.classList.contains('focused'), active: !!document.activeElement?.closest?.('#clanker-col'),
              thread: document.querySelector('.niri-col.here')?.dataset.thread || '', foot: document.querySelector('#niri-foot .nf-place')?.textContent || '',
              width: e.getBoundingClientRect().width, col: document.querySelector('.niri-col').getBoundingClientRect().width,
              head: getComputedStyle(e.querySelector('.stack-head')).color, ring: getComputedStyle(e.querySelector('.clanker-term')).outlineStyle,
              cursor: !c || c.hidden ? 'hidden' : getComputedStyle(c).backgroundColor === 'rgba(0, 0, 0, 0)' ? 'hollow' : 'solid'}; }""")
    cols = lambda: json.loads(http(port, "/term/clanker/win?top=0&h=1"))["cols"]
    # the last thread, then L: the clanker's terminal is the column you're on,
    # selected and not focused
    pg.keyboard.press("Shift+L")
    last = pg.evaluate("[...document.querySelectorAll('.niri-col:not(.gone)')].at(-1).dataset.thread")
    until(lambda: st()["thread"] == last, f"Shift L doesn't reach the last column, {last}: the column you're on is {st()['thread']}")
    until(lambda: pg.evaluate("!!document.querySelector('#clanker-col ghostty-term[data-started]')"), "the clanker's column never opened its terminal", timeout=10)
    http(port, "/term/clanker/input", {"t": "text", "s": "expr 1000 + 1\r"})
    until(lambda: re.search(r"^1001\s*$", pg.evaluate(erows), re.M), "the clanker's terminal didn't run what it was sent", timeout=15)
    pg.keyboard.press("L")
    s = until(lambda: (lambda s: s["here"] and s)(st()), "L from the last thread doesn't make the clanker's terminal the column you're on")
    assert not s["focused"] and not s["active"], f"L to the clanker's terminal focused it: {s}"
    assert not s["thread"], f"the clanker's terminal and thread {s['thread']} are both the column you're on"
    assert "Enter" in s["foot"], f"on the clanker's terminal, the footer doesn't say Enter types in it: {s['foot']!r}"
    assert s["cursor"] == "hollow", f"unfocused, the clanker's cursor is {s['cursor']}, not hollow"
    assert s["ring"] == "none", "unfocused, the clanker's terminal has a ring round it"
    dim, foot = s["head"], s["foot"]
    # selected and not focused, the board's keys type nothing into it
    before = pg.evaluate(erows)
    for k in ["J", "K", "x"]: pg.keyboard.press(k)
    pg.wait_for_timeout(800)
    assert pg.evaluate(erows) == before, "a board key pressed on the clanker's terminal, not focused, typed into it"
    # D doubles it, and its terminal takes the new width; D again puts it back
    c0 = cols()
    pg.keyboard.press("d")
    until(lambda: st()["width"] > 1.9 * st()["col"], f"D on the clanker's terminal, not focused, doesn't double its width: {st()['width']} beside a column of {st()['col']}")
    until(lambda: cols() > 1.8 * c0, f"the clanker's terminal didn't take its column's doubled width: {cols()} columns, from {c0}")
    # D typed nothing: nu's cursor still sits just after its bare prompt, once
    # nu has redrawn it at the new width (its right prompt, a clock, redraws too)
    until(lambda: at_prompt(port, "/term/clanker"), f"D on the clanker's terminal typed into it: its last rows {pg.evaluate(erows).strip()[-200:]!r}")
    assert st()["here"] and not st()["focused"], f"D on the clanker's terminal moved off it, or focused it: {st()}"
    pg.keyboard.press("d")
    until(lambda: abs(st()["width"] - st()["col"]) < 2, "D again doesn't put the clanker's terminal back to one column's width")
    until(lambda: cols() == c0, f"the clanker's terminal didn't take its width back: {cols()} columns, from {c0}")
    # its cursor sits on the row and column the plugin reports, below rows
    # with glyphs the terminal's font lacks, as the harness draws them: the
    # board drew it a row high for each few of those (n3 #6990)
    http(port, "/term/clanker/input", {"t": "text", "s": 'print -n "\\e[2J\\e[H"; 1..14 | each {|i| print $"❯ ⏺ ⎿ ✻ ─── ($i)" } | ignore; print -n "\\e[16;1HMARK\\e[16;3H"; sleep 20sec\r'})
    until(lambda: re.search(r"^MARK", pg.evaluate(erows), re.M), "the clanker's terminal didn't print the cursor's mark", timeout=10)
    pg.wait_for_timeout(600)
    m = pg.evaluate("""() => { const t = document.querySelector('#clanker-col ghostty-term'), w = document.createTreeWalker(t.querySelector('.win'), NodeFilter.SHOW_TEXT);
      let n, mark = null; while ((n = w.nextNode())) { const j = n.data.lastIndexOf('MARK'); if (j >= 0 && (j === 0 || n.data[j - 1] === '\\n')) { const r = document.createRange(); r.setStart(n, j); r.setEnd(n, j + 4); mark = r.getBoundingClientRect(); } }
      const c = t.querySelector('.cursor'), cr = c.getBoundingClientRect();
      return {hidden: c.hidden, cur: {top: cr.top, left: cr.left, h: cr.height}, mark: mark && {top: mark.top, left: mark.left, w: mark.width / 4}}; }""")
    http(port, "/term/clanker/input", {"t": "text", "s": "\u0003"})
    assert m["mark"] and not m["hidden"], f"the clanker's cursor or its mark doesn't show: {m}"
    assert abs(m["cur"]["top"] - m["mark"]["top"]) < m["cur"]["h"] / 2, f"the clanker's cursor sits {round((m['mark']['top'] - m['cur']['top']) / m['cur']['h'], 1)} rows above the row the plugin reports"
    assert abs(m["cur"]["left"] - (m["mark"]["left"] + 2 * m["mark"]["w"])) < m["mark"]["w"] / 2, f"the clanker's cursor isn't in the column the plugin reports: {m}"
    # Enter focuses it: every key goes to its terminal, d and Escape too
    pg.wait_for_timeout(600)
    pg.keyboard.press("Enter")
    s = until(lambda: (lambda s: s["focused"] and s)(st()), "Enter on the clanker's terminal doesn't focus it")
    assert s["active"] and s["here"], f"focused, the clanker's terminal doesn't hold the keys: {s}"
    assert s["cursor"] == "solid", f"focused, the clanker's cursor is {s['cursor']}, not solid"
    assert s["ring"] != "none", "focused, the clanker's terminal has no ring round it"
    assert s["head"] != dim, "focused, the clanker's name isn't lit"
    assert "Enter" in s["foot"] and s["foot"] != foot, f"focused, the footer doesn't say how to give the keys back: {s['foot']!r}"
    w = s["width"]
    pg.keyboard.type("echo dlhjk"); pg.keyboard.press("Enter")
    try: until(lambda: re.search(r"^dlhjk\s*$", pg.evaluate(erows), re.M), "", timeout=10)
    except AssertionError: raise AssertionError(f"what was typed in the focused clanker's terminal didn't reach it: {st()}, its last rows {pg.evaluate(erows).strip()[-200:]!r}")
    # Escape goes to the terminal too, apart from the line: Escape and Enter
    # at once are Alt and Enter to a terminal
    pg.keyboard.press("Escape"); pg.wait_for_timeout(500)
    s = st()
    assert s["focused"] and s["here"] and abs(s["width"] - w) < 1, f"d, the board's letters or Escape acted on the board while the clanker's terminal was focused: {s}"
    # Cmd or Ctrl and Enter give the keys back and take them again; H goes back
    pg.keyboard.press("ControlOrMeta+Enter")
    until(lambda: not st()["focused"] and not st()["active"], "Cmd and Enter don't unfocus the clanker's terminal")
    assert st()["here"], "Cmd and Enter unfocused the clanker's terminal and left its column"
    pg.keyboard.press("ControlOrMeta+Enter")
    until(lambda: st()["focused"], "Cmd and Enter on the clanker's terminal, not focused, don't focus it")
    # on a Mac, Ctrl and Enter go to the terminal and only Cmd and Enter give the keys back
    pg.evaluate("Object.defineProperty(navigator, 'platform', {get: () => 'MacIntel'})")
    pg.keyboard.press("Control+Enter"); pg.wait_for_timeout(500)
    assert st()["focused"], "on a Mac, Ctrl and Enter unfocused the clanker's terminal rather than reaching it"
    pg.keyboard.press("Meta+Enter")
    until(lambda: not st()["focused"], "on a Mac, Cmd and Enter don't unfocus the clanker's terminal")
    pg.keyboard.press("H")
    until(lambda: st()["thread"] == last and not st()["here"], "H from the clanker's terminal doesn't go back to the last thread")
    # a click in it focuses it, and a click outside it unfocuses it
    pg.click("#clanker-col .clanker-term")
    until(lambda: st()["focused"] and st()["here"], "a click in the clanker's terminal doesn't focus it")
    pg.click(f"#nc-{last} .stack-head")
    until(lambda: not st()["focused"] and not st()["here"] and st()["thread"] == last, "a click on a thread doesn't unfocus the clanker's terminal")
    pg.close()


CHECKS["term.focus"] = term_focus


def term_wheel(b, port):
    # the wheel in the board's terminals, nu_plugin_ghostty's own element
    # (n3 #6990): it scrolls back through what scrolled off, and over a
    # focused terminal whose program asked for the mouse, as a full-screen
    # harness does to scroll its own transcript, it goes to that program
    # (needs: ghostty)
    t = request(port, "A thread under the wheel.")
    pg = page(b, port, f"#col-{t}")
    # the clanker's column: a program that asks for the mouse gets the wheel.
    # It goes before the drop-down's 300 rows: after a burst like that, the
    # page's stream can stop passing the terminals' changes on until the page
    # reloads (n3 #6990), which is a fault of its own, apart from the wheel.
    erows = "document.querySelector('#clanker-col ghostty-term .win')?.innerText || ''"
    pg.keyboard.press("Shift+L")
    until(lambda: pg.evaluate("!!document.querySelector('#clanker-col ghostty-term[data-started]')"), "the clanker's column never opened its terminal", timeout=10)
    until(lambda: at_prompt(port, "/term/clanker"), "nu in the clanker's terminal never drew its prompt", timeout=15)
    pg.click("#clanker-col .clanker-term")
    http(port, "/term/clanker/input", {"t": "text", "s": r"""^sh -c 'printf "\033[?1000h\033[?1006h"; stty raw -echo; dd bs=64 count=1 2>/dev/null | tr "\033" E; stty sane; printf "\033[?1000l\033[?1006l\r\n"'""" + "\r"})
    try: until(lambda: pg.evaluate("!!document.querySelector('#clanker-col ghostty-term.grabbed')"), "", timeout=10)
    except AssertionError: raise AssertionError(f"the clanker's terminal doesn't know its program asked for the mouse: the plugin says mouse {json.loads(http(port, '/term/clanker/win?top=0&h=1')).get('mouse')}, its last rows {pg.evaluate(erows).strip()[-200:]!r}")
    r = pg.locator("#clanker-col ghostty-term").bounding_box()
    pg.mouse.move(r["x"] + r["width"] / 2, r["y"] + r["height"] / 2)
    pg.mouse.wheel(0, -20)
    until(lambda: "E[<64;" in pg.evaluate(erows), f"the wheel over the clanker's terminal didn't reach its program, which asked for the mouse: its last rows {pg.evaluate(erows).strip()[-200:]!r}", timeout=10)
    assert not pg.evaluate("document.querySelector('#clanker-col ghostty-term').classList.contains('unstuck')"), "the wheel that went to the program scrolled the clanker's terminal too"
    # the drop-down: the wheel scrolls back through what scrolled off, once
    # Cmd and Enter give the board its keys back
    pg.keyboard.press("ControlOrMeta+Enter")
    until(lambda: not pg.evaluate("!!document.querySelector('#clanker-col ghostty-term')?.classList.contains('focused') || !!document.activeElement?.closest?.('#clanker-col')"), "Cmd and Enter don't unfocus the clanker's terminal")
    rows = "document.querySelector('#term-drop ghostty-term .win')?.innerText || ''"
    pg.keyboard.press("Control+Backquote")
    typing(pg, port); pg.keyboard.type("1..300 | each {|i| $'row ($i)' } | str join (char nl)"); pg.keyboard.press("Enter")
    until(lambda: re.search(r"^row 300\s*$", pg.evaluate(rows), re.M), "nu's 300 rows didn't come back", timeout=10)
    sc = """(() => { const t = document.querySelector('#term-drop ghostty-term'), s = t.querySelector('.scroll');
      return {top: s.scrollTop, max: s.scrollHeight - s.clientHeight, unstuck: t.classList.contains('unstuck')}; })()"""
    r = pg.locator("#term-drop ghostty-term").bounding_box()
    pg.mouse.move(r["x"] + r["width"] / 2, r["y"] + r["height"] / 2)
    s0 = pg.evaluate(sc)
    pg.mouse.wheel(0, -2000)
    until(lambda: (lambda s: s["top"] < s0["top"] - 500 and s["unstuck"])(pg.evaluate(sc)), f"the wheel doesn't scroll the drop-down back through what scrolled off: {pg.evaluate(sc)}, from {s0}")
    until(lambda: re.search(r"^row 1\d\d\s*$", pg.evaluate(rows), re.M), "scrolled back, the drop-down doesn't show the rows that scrolled off")
    # its button follows the live output again
    pg.click("#term-drop ghostty-term .follow")
    until(lambda: (lambda s: abs(s["top"] - s["max"]) < 2 and not s["unstuck"])(pg.evaluate(sc)), f"the drop-down's button doesn't bring it back to the live output: {pg.evaluate(sc)}")
    pg.keyboard.press("Control+Backquote")
    pg.close()


CHECKS["term.wheel"] = term_wheel


class Wire:
    # a port that passes everything on to another, and can cut each
    # connection with a reset, as a reload over https ends a page's stream:
    # WebKit takes the plain end of an http stream for a clean one, which a
    # page doesn't ask for again
    def __init__(self, to):
        self.to, self.open = to, []
        self.s = socket.create_server(("127.0.0.1", 0)); self.port = self.s.getsockname()[1]
        threading.Thread(target=self.take, daemon=True).start()

    def take(self):
        while True:
            try: a, _ = self.s.accept()
            except OSError: return
            try: z = socket.create_connection(("127.0.0.1", self.to))
            except OSError: self.reset(a); continue
            self.open.append(a)
            for x, y in ((a, z), (z, a)): threading.Thread(target=self.pump, args=(x, y), daemon=True).start()

    def pump(self, x, y):
        try:
            while d := x.recv(65536): y.sendall(d)
            y.shutdown(socket.SHUT_WR)
        except OSError: pass

    def reset(self, a):
        # its pump waits in a.recv, and Linux holds a closed socket open while a
        # thread reads it, so no reset went out: the read ends first (n3 #8168)
        for f in (lambda: a.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)), lambda: a.shutdown(socket.SHUT_RD), a.close):
            try: f()
            except OSError: pass

    def cut(self):
        for a in self.open: self.reset(a)
        self.open.clear()


def term_names(b, port):
    # the board opens its terminals by name and keeps nothing about them (n3
    # #7703), so a plugin that starts again gives each name a program of its
    # own. A board and a plugin server of its own; its store holds the events
    # an older n3 kept each terminal's number in, both naming terminal 1.
    server, plugin = os.environ["N3_PLUGIN_SERVER"], os.environ["N3_GHOSTTY"]
    sock = f"/tmp/n3n-{os.getpid()}.sock"
    bin_ = os.path.join(WORK, "names-bin"); os.makedirs(bin_, exist_ok=True)
    script = os.path.join(bin_, "nu_plugin_ghostty")
    with open(script, "w") as f:
        f.write(f"#!/bin/sh\nexport NU_PLUGIN_SERVER_SOCKET='{sock}'\nexec '{server}' '{plugin}' \"$@\"\n")
    os.chmod(script, 0o755)
    stop = lambda: subprocess.run([server, plugin, "--stop"], env={**os.environ, "NU_PLUGIN_SERVER_SOCKET": sock}, capture_output=True)
    store = os.path.join(WORK, "names")
    shutil.rmtree(store, ignore_errors=True)
    opened = lambda path: json.loads(http(k, path, {}))["started"]
    text = lambda path: re.sub(r"<[^>]+>", "", json.loads(http(k, f"{path}/win?top=0&h=500")).get("html", ""))
    p = start(store, os.path.join(WORK, "names-1.log"), plugin=script); k = p.port
    try:
        for topic in ("term.handle", "term.clanker.handle"):
            subprocess.run(["curl", "-sf", "--unix-socket", os.path.join(store, "sock"), "-X", "POST", f"http://l/append/{topic}?ttl=last:1", "-H", f"xs-meta: {base64.b64encode(json.dumps({'h': 1}).encode()).decode()}", "--data-binary", ""], check=True, capture_output=True)
        t = request(k, "A thread beside the terminals.")
        # two openings at once, by two pages, give one terminal
        with concurrent.futures.ThreadPoolExecutor(8) as ex: got = set(ex.map(lambda _: opened("/term/open"), range(8)))
        assert len(got) == 1, f"eight openings at once of the drop-down gave {len(got)} terminals"
        quake, clank = got.pop(), opened("/term/clanker/open")
        until(lambda: at_prompt(k) and at_prompt(k, "/term/clanker"), "nu in the terminals never drew its prompt", timeout=15)
        wire = Wire(k)
        pg = page(b, wire.port, f"#col-{t}")
        rows = "document.querySelector('#term-drop ghostty-term .win')?.innerText || ''"
        pg.keyboard.press("Control+Backquote")
        typing(pg, k); pg.keyboard.type("expr 70 + 7"); pg.keyboard.press("Enter")
        until(lambda: re.search(r"^77\s*$", pg.evaluate(rows), re.M), "what was typed didn't reach the drop-down", timeout=10)
        # the plugin replaced, as an update of it does, and the clanker's opened
        # first
        wire.cut(); p.terminate(); p.wait(); stop()
        p = start(store, os.path.join(WORK, "names-2.log"), port=k, plugin=script)
        clank2 = opened("/term/clanker/open")
        http(k, "/term/clanker/input", {"t": "text", "s": "expr 80 + 8\r"})
        until(lambda: re.search(r"^88\s*$", text("/term/clanker"), re.M), "the clanker's new terminal didn't run what it was sent", timeout=15)
        quake2 = opened("/term/open")
        assert clank2 > clank and quake2 > quake and quake2 != clank2, f"after the plugin was replaced, the names didn't each get a new program: quake {quake} then {quake2}, clanker {clank} then {clank2}"
        assert not re.search(r"^88\s*$", text("/term"), re.M), "after the plugin was replaced, the drop-down shows the clanker's terminal"
        # the page left open: its drop-down holds the new terminal's rows only
        until(lambda: "Nushell" in pg.evaluate(rows) and not re.search(r"^(77|88)\s*$", pg.evaluate(rows), re.M), "a page left open while the plugin was replaced still shows the old drop-down's text, or the clanker's", timeout=30)
        typing(pg, k); pg.keyboard.type("expr 90 + 9"); pg.keyboard.press("Enter")
        until(lambda: re.search(r"^99\s*$", pg.evaluate(rows), re.M), "what was typed in the page left open didn't reach the new drop-down", timeout=10)
        assert not re.search(r"^99\s*$", text("/term/clanker"), re.M), "what was typed in the drop-down reached the clanker's terminal"
        pg.close(); wire.s.close()
    finally:
        p.terminate(); p.wait(); stop()
        for ext in ("", ".pid", ".id", ".lock", ".log"):
            try: os.remove(sock + ext)
            except FileNotFoundError: pass


CHECKS["term.names"] = term_names


# nu_plugin_ghostty as it was before it opened terminals by name, as far as a
# board that loads it sees: ghostty info took no terminal, so a board that
# loaded this one would not parse
OLD_PLUGIN = """import json, sys
out = lambda m: (sys.stdout.write(json.dumps(m) + "\\n"), sys.stdout.flush())
sys.stdout.write("\\x04json"); sys.stdout.flush()
sig = lambda name, takes: {"sig": {"name": name, "description": "", "extra_description": "", "search_terms": [], "required_positional": [], "optional_positional": [], "rest_positional": None, "named": [],
                           "input_output_types": [[takes, "Int"]], "allow_variants_without_examples": True, "is_filter": False, "creates_scope": False, "allows_unknown_args": False, "category": "Experimental"}, "examples": []}
for line in sys.stdin:
    m = json.loads(line)
    if m == "Goodbye": break
    if "Hello" in m: out({"Hello": {"protocol": "nu-plugin", "version": m["Hello"]["version"], "features": []}})
    elif "Call" in m:
        n, call = m["Call"]
        if call == "Metadata": out({"CallResponse": [n, {"Metadata": {"version": "0.2.3"}}]})
        elif call == "Signature": out({"CallResponse": [n, {"Signature": [sig("ghostty spawn", "Nothing"), sig("ghostty info", "Int")]}]})
"""


def term_outdated(b, port):
    # n3 beside a plugin older than it needs (n3 #7703), as on a host that
    # took n3's update and not the plugin's: clanker start on a folder of its
    # own that has one
    bin_ = os.path.join(WORK, "outdated-bin"); os.makedirs(bin_, exist_ok=True)
    script = os.path.join(bin_, "nu_plugin_ghostty")
    with open(os.path.join(bin_, "old.py"), "w") as f: f.write(OLD_PLUGIN)
    with open(script, "w") as f: f.write(f"#!/bin/sh\nexec '{sys.executable}' -I '{os.path.join(bin_, 'old.py')}'\n")
    os.chmod(script, 0o755)
    local = os.path.join(WORK, "outdated")
    shutil.rmtree(local, ignore_errors=True); os.makedirs(local)
    k = free_port()
    env = {**os.environ, "N3_PORT": str(k), "N3_STORE": os.path.join(local, "store"), "N3_TLS": "", "N3_URL": f"http://127.0.0.1:{k}", "N3_LOCAL": local, "N3_GHOSTTY": script, "N3_DIFF": script.replace("ghostty", "diff"), "N3_PLUGIN_SERVER": "", "N3_HTTP_NU": HTTP_NU}
    # and a nu_plugin_diff from before --ignore-whitespace
    shutil.copy(script, env["N3_DIFF"])
    clanker = lambda cmd: subprocess.run(["nu", "-c", f"use clanker.nu; clanker {cmd}"], cwd=N3, env=env, capture_output=True, text=True, timeout=120)
    says = "clanker fetch nu_plugin_ghostty"
    try:
        r = clanker("start")
        assert r.returncode == 0, f"the board doesn't start beside an old plugin: {r.stderr[-300:]!r}"
        assert says in r.stdout, f"clanker start doesn't say what gets the board its terminals: {r.stdout[-300:]!r}"
        assert "clanker fetch nu_plugin_diff" in r.stdout, f"clanker start doesn't say what gets its diffs their colours: {r.stdout[-300:]!r}"
        t = request(k, "A thread on a board with an old plugin.")
        pg = page(b, k, f"#col-{t}")
        assert says in pg.inner_text("#clanker-col"), f"the clanker's column doesn't say what gets the board its terminals: {pg.inner_text('#clanker-col')!r}"
        pg.keyboard.press("Control+Backquote")
        assert not pg.evaluate("!!document.querySelector('ghostty-term')"), "a board whose plugin is too old drew a terminal"
        pg.close()
        ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852}, has_touch=True, is_mobile=True)
        ph = ctx.new_page(); ph.goto(f"http://127.0.0.1:{k}/{t}")
        ph.click(".phone-head a[href='/clanker']")
        until(lambda: says in ph.inner_text("#live"), "the iPhone's Clanker page doesn't say what gets the board its terminals")
        ctx.close()
        for path in ("/term/open", "/term/clanker/open"):
            code, said = post_status(k, path, {})
            assert code == 409 and says in said, f"POST {path} answered {code}: {said[:200]!r}"
    finally:
        clanker("stop")


CHECKS["term.outdated"] = term_outdated


def penstar_pagebar(b, port):
    # across the foot of the Penstar's top bar, a segment for each page, the
    # page shown filled; a tap on a segment jumps to its page, and to no
    # other; with too many pages for a segment each, one outline with the page
    # shown marked; one page draws none; Fast ink leaves the bar be, and while
    # there's ink it hides and a tap turns nothing (n3 #5888)
    t = request(port, f"Penstar page bar {time.time()}")
    respond(port, t, {"text": " ".join(["Each word of this answer fills the thread past a page."] * 160), "status": "done"})
    one = request(port, f"Penstar page bar, one page {time.time()}")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}?p=1")
    pg.wait_for_function("/^page 1 of ([4-9]|\\d\\d)/.test(document.getElementById('at').textContent)", timeout=8000)
    on = lambda: pg.inner_text("#at")
    n = int(on().split(" of ")[1])
    segs = lambda: pg.evaluate("[...document.querySelectorAll('#bar i')].map(s => s.hasAttribute('aria-current'))")
    assert len(segs()) == n, f"the page bar has {len(segs())} segments for {n} pages"
    assert segs().index(True) == 0 and segs().count(True) == 1, f"on page 1 the bar fills {segs()}"
    head, bar = pg.query_selector("header").bounding_box(), pg.query_selector("#bar").bounding_box()
    assert bar["y"] >= head["y"] and bar["y"] + bar["height"] <= head["y"] + head["height"] + 1, f"the page bar {bar} isn't in the top bar {head}"
    assert bar["height"] >= 30, f"the page bar is {bar['height']}px tall, too short to tap"
    tap = lambda k: pg.mouse.click(bar["x"] + bar["width"] * (k - 0.5) / n, bar["y"] + bar["height"] - 3)
    # a tap low on segment k, below its drawn line, jumps there and no further
    k = n - 1
    tap(k); until(lambda: on() == f"page {k} of {n}", f"a tap on segment {k} didn't jump to page {k}: {on()}", timeout=4)
    pg.wait_for_timeout(300)
    assert on() == f"page {k} of {n}" and segs().index(True) == k - 1, f"after a tap on segment {k}, the header says {on()!r} and the bar fills {segs()}"
    assert pg.url.endswith(f"?p={k}"), f"the address didn't keep page {k}: {pg.url}"
    # a tap on the page itself, left or right, turns no page (n3 #5856)
    box = pg.query_selector("#pages").bounding_box()
    for x in (0.2, 0.8):
        pg.mouse.click(box["x"] + box["width"] * x, box["y"] + box["height"] * 0.85); pg.wait_for_timeout(300)
        assert on() == f"page {k} of {n}", f"a tap on the page, {x:.0%} across, turned it: {on()}"
    tap(1); until(lambda: on() == f"page 1 of {n}", f"a tap on the first segment didn't jump back: {on()}", timeout=4)
    # Fast ink leaves the bar be; while it's on the bar hides and turns nothing
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    spared = pg.evaluate("window.paisho.except")
    assert spared and spared["y"] + spared["height"] >= bar["y"] + bar["height"] - 1, f"Fast ink spares {spared}, not the page bar {bar}"
    assert pg.evaluate("getComputedStyle(document.getElementById('bar')).visibility") == "hidden", "the page bar shows with Fast ink on"
    tap(n); pg.wait_for_timeout(300)
    assert on() == f"page 1 of {n}", f"a tap on the page bar with Fast ink on turned the page: {on()}"
    pg.click("#cancel"); pg.wait_for_selector("#fastink", state="visible", timeout=4000)
    # past a segment 8px wide, one outline with the page shown marked
    pg.set_viewport_size({"width": 160, "height": 902})
    pg.wait_for_function("document.querySelector('#bar b')", timeout=4000)
    whole = pg.evaluate("[document.querySelectorAll('#bar i').length, document.querySelector('#bar b').hasAttribute('aria-current')]")
    assert whole == [1, True], f"a bar too narrow for its segments draws {whole}"
    # a page of one page draws no segments
    pg.set_viewport_size({"width": 677, "height": 902})
    pg.goto(f"http://127.0.0.1:{port}/{one}"); pg.wait_for_function("document.getElementById('at').textContent === 'page 1 of 1'", timeout=8000)
    assert pg.evaluate("document.querySelectorAll('#bar > *').length") == 0, "a thread of one page draws page bar segments"
    ctx.close()


CHECKS["penstar.pagebar"] = penstar_pagebar


def penstar_overview(b, port):
    # a stack's first page on the Penstar is its overview: a card for each
    # document, its first line, its first words and the page it starts on; a tap
    # turns there, and with ink about turns nothing (n3 #6080). Eight cards,
    # four rows, fit under a name of two lines, and a document that is only a
    # table shows the table's words.
    long = " ".join(["Each sentence of this document fills the stack past a page."] * 30)
    clips = [json.loads(http(port, "/clips", {"text": f"## Overview document {i}\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nThe **words** of document {i}. {long}"}))["id"] for i in range(7)]
    clips.append(json.loads(http(port, "/clips", {"text": "| program | rating |\n|---|---|\n| Maia 1500 | 1631 |\n| Rodent 800 | 1636 |"}))["id"])
    s = str(json.loads(http(port, "/stacks", {"name": f"Penstar overview of a stack whose name runs on to a second line {time.time()}", "clips": clips}))["id"])
    t = request(port, f"Penstar overview thread {time.time()}")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{s}")
    pg.wait_for_function("/^page 1 of \\d+$/.test(document.getElementById('at').textContent) && !!document.querySelector('.overview small')?.textContent", timeout=8000)
    on = lambda: pg.inner_text("#at")
    n = int(on().split(" of ")[1])
    here = "e => { const p = document.getElementById('pages').getBoundingClientRect(); const r = e.getClientRects()[0]; return !!r && r.left >= p.left - 1 && r.left < p.right - 1; }"
    seen = pg.evaluate(f"""() => {{ const here = {here};
      return {{cards: [...document.querySelectorAll('.overview a')].map(a => [a.querySelector('b').textContent, a.querySelector('span').textContent, a.querySelector('small').textContent, here(a)]),
               clips: [...document.querySelectorAll('#doc > .clip')].filter(here).length}}; }}""")
    assert [c[0] for c in seen["cards"]] == [f"Overview document {i}" for i in range(7)] + ["program, rating"], f"the overview's cards: {[c[0] for c in seen['cards']]}"
    for i, c in enumerate(seen["cards"][:7]):
        assert c[1].startswith(f"The words of document {i}. Each sentence"), f"card {i} shows {c[1][:60]!r}, not its first words without the table or markup"
    assert seen["cards"][7][1] == "Maia 1500 1631; Rodent 800 1636", f"the card of a document that is only a table shows {seen['cards'][7][1]!r}"
    assert all(c[3] for c in seen["cards"]) and seen["clips"] == 0, f"page 1 isn't the overview alone: cards on it {[c[3] for c in seen['cards']]}, documents on it {seen['clips']}"
    starts = [int(c[2].removeprefix("page ")) for c in seen["cards"]]
    assert starts == sorted(starts) and starts[0] == 2 and len(set(starts[:7])) == 7 and starts[-1] <= n, f"the cards name pages {starts} of {n}"
    for i in (3, 1):
        pg.click(f".overview li:nth-child({i + 1}) a")
        until(lambda: on() == f"page {starts[i]} of {n}", f"a tap on card {i} didn't turn to page {starts[i]}: {on()}", timeout=4)
        assert pg.evaluate(f"({here})(document.getElementById('c-{clips[i]}'))"), f"page {starts[i]} doesn't show where document {i} starts"
        assert pg.url.endswith(f"?p={starts[i]}"), f"the address didn't keep page {starts[i]}: {pg.url}"
        pg.goto(f"http://127.0.0.1:{port}/{s}"); pg.wait_for_function("!!document.querySelector('.overview small')?.textContent", timeout=8000)
    # with ink about, a tap on a card is ink, and turns nothing
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    pg.click(".overview li:nth-child(5) a"); pg.wait_for_timeout(400)
    assert on() == f"page 1 of {n}", f"a tap on a card with Fast ink on turned the page: {on()}"
    pg.click("#cancel"); pg.wait_for_selector("#fastink", state="visible", timeout=4000)
    pg.goto(f"http://127.0.0.1:{port}/{t}"); pg.wait_for_selector("#doc")
    assert pg.query_selector(".overview") is None, "a thread on the Penstar has an overview"
    ctx.close()


CHECKS["penstar.overview"] = penstar_overview


def penstar_noselect(b, port):
    # with Fast ink on, or ink not yet sent, a long press on the Penstar is
    # ink: the page takes no text selection and shows no long-press menu, and
    # a selection made before is let go; with it off, both work (n3 #5893)
    t = request(port, f"Penstar no selection {time.time()}")
    respond(port, t, {"text": "A paragraph to select and to write over.", "status": "done"})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}")
    pg.wait_for_selector("#fastink", state="visible", timeout=8000)
    state = lambda: pg.evaluate("""() => {
      const p = [...document.querySelectorAll('#doc p')].pop();
      const held = ev => { const e = new Event(ev, {bubbles: true, cancelable: true}); p.dispatchEvent(e); return e.defaultPrevented; };
      return {select: getComputedStyle(p).webkitUserSelect || getComputedStyle(p).userSelect, menu: held('contextmenu'), start: held('selectstart'), chosen: String(getSelection())};
    }""")
    choose = lambda: pg.evaluate("() => { const p = [...document.querySelectorAll('#doc p')].pop(), r = document.createRange(); r.selectNodeContents(p); getSelection().removeAllRanges(); getSelection().addRange(r); }")
    off = state()
    assert off["select"] != "none" and not off["menu"] and not off["start"], f"with Fast ink off, the page refuses selection or the long-press menu: {off}"
    choose()
    assert "select and to write" in state()["chosen"], "a selection with Fast ink off didn't take"
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    inked = state()
    assert inked["select"] == "none", f"with Fast ink on, the page's text is still selectable: {inked}"
    assert inked["menu"] and inked["start"], f"with Fast ink on, a long press can still open the menu or start a selection: {inked}"
    assert inked["chosen"] == "", f"turning Fast ink on kept the selection made before: {inked['chosen']!r}"
    pg.click("#cancel"); pg.wait_for_selector("#fastink", state="visible", timeout=4000)
    back = state()
    assert back["select"] != "none" and not back["menu"] and not back["start"], f"after Cancel, the page still refuses selection or the long-press menu: {back}"
    ctx.close()


CHECKS["penstar.noselect"] = penstar_noselect


def penstar_ask(b, port):
    # Pai Sho's Ask hands the page the words selected, as a paisho-ask event,
    # and the page sends them quoted, from where they sit (n3 #5893)
    assert "ask" in json.loads(http(port, "/static/manifest.webmanifest")).get("paisho_features", []), "the manifest doesn't ask Pai Sho for Ask"
    t = request(port, f"Penstar ask {time.time()}")
    k = respond(port, t, {"text": "A first paragraph.\n\nA second paragraph, to ask about.", "status": "done"})
    one = json.loads(http(port, "/clips", {"text": "## Penstar ask one\n\nA line of the first document."}))["id"]
    two = json.loads(http(port, "/clips", {"text": "## Penstar ask two\n\nA line of the second document."}))["id"]
    http(port, f"/clips/{two}", {"clip_text": "## Penstar ask two\n\nA line of the second document, once edited."})
    s = str(json.loads(http(port, "/stacks", {"name": "Penstar ask doc", "clips": [one, two]}))["id"])
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page()
    # select from the paragraph starting a, at offset i, to the end of the
    # one starting z, then tap Ask: the event Pai Sho dispatches (its
    # PageView.kt's HAND); what is still selected after it
    def ask(a, z, i=0):
        return pg.evaluate("""([a, z, i]) => { const p = s => [...document.querySelectorAll('#doc p')].find(e => e.textContent.startsWith(s)).firstChild;
          const r = document.createRange(), x = p(a), y = p(z); r.setStart(x, i); r.setEnd(y, y.length); getSelection().removeAllRanges(); getSelection().addRange(r);
          dispatchEvent(new CustomEvent('paisho-ask', {detail: {text: String(getSelection())}})); return String(getSelection()); }""", [a, z, i])
    # on a thread, a follow-up naming the card, each paragraph quoted
    pg.goto(f"http://127.0.0.1:{port}/{t}?p=Infinity"); pg.wait_for_selector("#fastink", state="visible", timeout=8000)
    assert ask("A first", "A second", 2) == "", "the selection stays after Ask"
    want = f"Asked about these words in card #{k} on the Penstar:\n\n> first paragraph.\n>\n> A second paragraph, to ask about."
    until(lambda: next((c for c in cards(port) if c.get("re") == t and c["text"] == want), None), f"Ask on a thread sent no follow-up: {[c['text'] for c in cards(port) if c.get('re') == t]}", timeout=10)
    # in a stack, a request about the document, at its version, that joins the stack
    pg.goto(f"http://127.0.0.1:{port}/{s}"); pg.wait_for_selector("#doc")
    ask("A line of the second", "A line of the second")
    want = 'Asked about these words in "Penstar ask doc" on the Penstar:\n\n> A line of the second document, once edited.'
    c = until(lambda: next((c for c in cards(port) if c["text"] == want and not c.get("re")), None), "Ask in a stack sent no request", timeout=10)
    assert c.get("focus") == f"/{s}/{two}@2" and c.get("about") is True, f"the request isn't about the document at its version: focus {c.get('focus')!r}, about {c.get('about')!r}"
    until(lambda: f'id="nc-{c["id"]}"' in http(port, f"/?f=s{s}"), "the asked thread didn't join the stack", timeout=15)
    # with ink about, Ask sends nothing
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    n = len(cards(port))
    pg.evaluate("dispatchEvent(new CustomEvent('paisho-ask', {detail: {text: 'words under ink'}}))"); pg.wait_for_timeout(800)
    assert len(cards(port)) == n, "Ask under Fast ink sent something"
    ctx.close()


CHECKS["penstar.ask"] = penstar_ask


def penstar_choices(b, port):
    # An ask on the Penstar shows each choice as a row for the pen, and a tap
    # sends it as the board's and the iPhone's do; with ink about, a tap is
    # ink and sends nothing; answered, every choice shows, the one picked
    # checked (n3 #5757).
    t = request(port, f"Penstar choices {time.time()}")
    k = respond(port, t, {"text": "Which bulb should I order?", "status": "", "choices": ["E12 candle", "E14 candle"]})
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}?p=Infinity"); pg.wait_for_selector("#doc button.choice")
    rows = pg.evaluate("[...document.querySelectorAll('#doc .choices button.choice')].map(b => [b.textContent, b.getBoundingClientRect().height])")
    assert [r[0] for r in rows] == ["E12 candle", "E14 candle"] and all(r[1] >= 44 for r in rows), f"the ask's choices aren't rows for the pen: {rows}"
    # with Fast ink on, a tap on a choice is ink
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    pg.click("#doc button.choice >> nth=0"); pg.wait_for_timeout(800)
    assert next(c for c in cards(port) if str(c["id"]) == k)["answer"] == "", "a tap on a choice under Fast ink sent it"
    pg.click("#cancel"); pg.wait_for_selector("#fastink", state="visible", timeout=4000)
    pg.click("#doc button.choice >> nth=1")
    until(lambda: next(c for c in cards(port) if str(c["id"]) == k)["answer"] == "E14 candle", f"the tap sent no answer: {next(c for c in cards(port) if str(c['id']) == k)}", timeout=10)
    pg.wait_for_selector("#doc ol.choices.closed", timeout=15000)
    shown = pg.evaluate("[...document.querySelectorAll('#doc ol.choices.closed li')].map(l => [l.textContent.trim(), l.classList.contains('chosen')])")
    assert shown == [["\u2610 E12 candle", False], ["\u2611 E14 candle", True]], f"the answered ask doesn't show the pick checked: {shown}"
    assert pg.query_selector("#doc button.choice") is None, "the answered ask still offers its choices"
    ctx.close()


def penstar_find(b, port):
    # The Penstar's list has Find beside New, leaving while there's ink; it
    # opens a box, and the words sent list each thread and stack holding
    # them all, a row each with its name, the words around them and what it
    # is, opening it on its last page; words nothing holds say so (n3 #5757).
    stamp = f"{time.time():.0f}"
    t = request(port, f"a thread about wombatkiln {stamp}")
    request(port, f"a thread about something else {stamp}")
    c = json.loads(http(port, "/clips", {"text": f"## Kiln\n\nThe wombatkiln fires at noon."}))["id"]
    s = str(json.loads(http(port, "/stacks", {"name": f"Penstar find {stamp}", "clips": [int(c)]}))["id"])
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 930, "height": 1240}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/"); pg.wait_for_selector("#fastink", state="visible", timeout=8000)
    bar = pg.evaluate("[...document.querySelectorAll('header .button')].filter(a => !a.hidden).map(a => a.id)")
    assert bar == ["find", "new"], f"the list's top bar doesn't have Find beside New: {bar}"
    pg.click("#fastink"); pg.wait_for_selector("#send", state="visible", timeout=4000)
    assert pg.is_hidden("#find"), "Find stays while there's ink"
    pg.click("#cancel"); pg.wait_for_selector("#find", state="visible", timeout=4000)
    pg.click("#find"); at(pg, "/find", "Find didn't open its page")
    pg.wait_for_selector("form.words input[name=q]")
    pg.fill("form.words input[name=q]", "wombatkiln"); pg.press("form.words input[name=q]", "Enter")
    pg.wait_for_url(lambda u: "q=wombatkiln" in u, timeout=8000); pg.wait_for_selector("ul.found")
    rows = pg.evaluate("[...document.querySelectorAll('ul.found a')].map(a => ({href: a.getAttribute('href'), said: a.querySelector('.said').textContent, what: a.querySelector('small').textContent}))")
    assert sorted(r["href"] for r in rows) == sorted([f"/{t}?p=Infinity", f"/{s}?p=Infinity"]), f"Find didn't list the thread and the stack with the word: {rows}"
    assert all("wombatkiln" in r["said"] for r in rows) and {r["what"] for r in rows} == {"thread", "stack"}, f"a row doesn't show the words found or what it is: {rows}"
    pg.click(f'ul.found a[href="/{t}?p=Infinity"]'); at(pg, f"/{t}", "a row didn't open its thread")
    pg.goto(f"http://127.0.0.1:{port}/find?q=zqxwvy"); pg.wait_for_selector("#flow > p.none")
    assert "zqxwvy" in pg.text_content("#flow > p.none") and pg.query_selector("ul.found") is None, "words nothing holds don't say so"
    ctx.close()


CHECKS["penstar.choices"] = penstar_choices
CHECKS["penstar.find"] = penstar_find
CHECKS["acts.same"] = acts_same
CHECKS["acts.iphone"] = acts_iphone
CHECKS["clear.stack.settled"] = clear_stack_settled


def folded_thread(port, words):
    # a thread on its fourth turn, folded as the clanker folds it (n3 #6731):
    # an ask passed by and a follow-up past it in the first two turns, then
    # two follow-ups and their answers after the fold
    t = request(port, words)
    ask = respond(port, t, {"text": "**Warm light or cool?**", "choices": ["Warm", "Cool"], "status": ""})
    http(port, f"/followup/{t}", {f"fu{t}": "Neither, what wattage does it take?"})
    respond(port, t, {"text": "**Up to 40 W**, on an E12 base.", "status": "done"})
    http(port, f"/followup/{t}", {f"fu{t}": "And an LED one, how many watts?"})
    respond(port, t, {"text": "**A 4 W LED candle bulb** gives the light of a 40 W one.", "status": "done"})
    http(port, f"/followup/{t}", {f"fu{t}": "Where do I buy it?"})
    made = json.loads(http(port, f"/folds/{t}", {"text": f"## Hall fixture bulbs\n\nThe fixture takes an E12 bulb, up to 40 W. Warm or cool was left zebrafold{t}."}))
    respond(port, t, {"text": "**Any hardware store** has them.", "status": "done"})
    return t, ask, made


def fold_draw(b, port):
    # a folded thread's column draws what it folded, the fold, then its
    # latest two turns; the fold's button shows the folded cards in its place
    # and back, through a redraw; the fold is in
    # no list to move or add to, and a search for its words finds the
    # thread; the iPhone draws the same (n3 #6731)
    t, ask, made = folded_thread(port, f"fold draw {time.time()}")
    pg = page(b, port, t)
    col = f"document.getElementById('nc-{t}')"
    seen = lambda: pg.evaluate(f"""() => {{ const c = {col}, vis = (e) => !!e && e.getClientRects().length > 0;
      const head = c.querySelector('n3-fold');
      return {{head: head?.querySelector('span').textContent, button: head?.querySelector('button').innerText.trim(),
        fold: vis(c.querySelector('.card.fold')) ? c.querySelector('.card.fold').textContent : null,
        fork: !!c.querySelector('.card.fold [data-fork], .card.fold .fork, .card.fold button[title*=Fork]'),
        cards: [...c.querySelectorAll('.thread-cards > .card, .fold-history > .card')].filter(vis).map((k) => k.querySelector('.card-body, .md, .body')?.textContent.trim() || k.textContent.trim())}}; }}""")
    # the latest answer is the last card folded_thread sends, so the column
    # has drawn the whole thread once it shows it, under the line
    s = until(lambda: (lambda x: x if x["head"] and any("hardware store" in c for c in x["cards"]) else None)(seen()), f"the folded column didn't draw a line saying what it folded and the latest answer: {seen()}")
    assert s["head"] == "Turns 1 to 2, folded from 4 cards.", f"the line over the fold reads {s['head']!r}"
    assert s["fold"] and "zebrafold" in s["fold"], f"the column doesn't draw the fold: {s}"
    assert not any("Warm light or cool" in c for c in s["cards"]), f"the column draws a folded card: {s['cards']}"
    assert len(s["cards"]) == 5 and "LED one" in s["cards"][1] and "4 W LED" in s["cards"][2] and "hardware store" in s["cards"][4], f"the column's cards aren't the fold, then the latest two turns: {s['cards']}"
    assert pg.evaluate(f"!/fork/i.test({col}.querySelector('.card.fold .card-head').textContent)"), "the fold offers a Fork"
    pg.click(f"#nc-{t} n3-fold button")
    s = until(lambda: (lambda x: x if x["fold"] is None else None)(seen()), "the button didn't put the folded cards in the fold's place")
    assert s["button"] == "show the fold" and any("Warm light or cool" in c for c in s["cards"]) and len(s["cards"]) == 8, f"the folded cards aren't shown, each as sent: {s}"
    respond(port, t, {"text": "A note after the fold, to redraw the column.", "status": "done"})
    until(lambda: any("redraw the column" in c for c in seen()["cards"]), "the column didn't redraw")
    assert seen()["fold"] is None, "a redraw put the fold back over the cards shown"
    pg.click(f"#nc-{t} n3-fold button")
    until(lambda: seen()["fold"], "the button didn't bring the fold back")
    pg.close()
    hits = json.loads(http(port, f"/search?q=zebrafold{t}"))
    assert [h["target"] for h in hits] == [t], f"a search for the fold's words doesn't find its thread alone: {hits}"
    ctx = b.new_context(user_agent=IPHONE_UA, viewport={"width": 393, "height": 852})
    ph = ctx.new_page(); ph.goto(f"http://127.0.0.1:{port}/{t}")
    texts = ph.eval_on_selector_all("#thread .card", "(cs) => cs.filter((c) => c.getClientRects().length).map((c) => c.textContent)")
    assert ph.query_selector("#thread n3-fold") and "zebrafold" in texts[0] and not any("Warm light or cool" in x for x in texts), f"the iPhone doesn't draw the fold above the latest two turns: {[x[:40] for x in texts]}"
    ctx.close()


def fold_menu(b, port):
    # the board's Actions menu answers an ask only while it is the column's
    # last card: words typed on a thread whose older ask was passed by follow
    # up at its end (n3 #6731), and on a thread ending on an ask they answer it
    t = request(port, f"fold menu {time.time()}")
    old = respond(port, t, {"text": "**Warm light or cool?**", "choices": ["Warm", "Cool"], "status": ""})
    http(port, f"/followup/{t}", {f"fu{t}": "Neither, what wattage?"})
    respond(port, t, {"text": "Up to 40 W.", "status": "done"})
    pg = page(b, port, t); words = f"words past an old ask {time.time()}"
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.keyboard.type(words); rows_in(pg)
    rows = menu_labels(pg)
    assert rows and rows[0].startswith("Follow up"), f"the menu's first row on a thread past an old ask isn't Follow up: {rows}"
    pg.keyboard.press("Enter")
    until(lambda: any(c["text"] == words and str(c.get("re")) == t for c in cards(port)), "the words weren't a follow-up at the thread's end")
    assert next(c for c in cards(port) if str(c["id"]) == old)["answer"] == "", "the words answered the old ask"
    pg.close()
    u = request(port, f"fold menu open ask {time.time()}")
    k = respond(port, u, {"text": "**Warm light or cool?**", "choices": ["Warm", "Cool"], "status": ""})
    pg = page(b, port, u); words = f"warm, for the hall {time.time()}"
    pg.keyboard.press("ControlOrMeta+u"); rows_in(pg)
    pg.keyboard.type(words); pg.wait_for_timeout(300); pg.keyboard.press("Enter")
    until(lambda: next(c for c in cards(port) if str(c["id"]) == k)["answer"] == words, "words typed on a thread ending on its ask didn't answer it")
    pg.close()


def fold_penstar(b, port):
    # on the Penstar, a folded thread's first page is its fold, under a line
    # saying what it folded and a link to every card; the latest two turns start
    # on the next page (n3 #6731)
    t, ask, made = folded_thread(port, f"fold penstar {time.time()}")
    ctx = b.new_context(user_agent=PENSTAR_UA, viewport={"width": 677, "height": 902}); ctx.add_init_script(PAISHO)
    pg = ctx.new_page(); pg.goto(f"http://127.0.0.1:{port}/{t}")
    pg.wait_for_function("/^page 1 of \\d+$/.test(document.getElementById('at').textContent)", timeout=8000)
    here = "(e) => { const p = document.getElementById('pages').getBoundingClientRect(); const r = e?.getClientRects()[0]; return !!r && r.left >= p.left - 1 && r.left < p.right - 1; }"
    s = pg.evaluate(f"""() => {{ const here = {here}, f = document.querySelector('#doc .fold');
      return {{fold: here(f) ? f.innerText : null, link: f?.querySelector('a')?.getAttribute('href'),
        cards: [...document.querySelectorAll('#doc > .clip')].map((c) => [c.innerText, here(c)])}}; }}""")
    assert s["fold"] and "Turns 1 to 2, folded from 4 cards." in s["fold"] and "zebrafold" in s["fold"], f"page 1 isn't the fold: {s['fold']!r}"
    assert s["link"] == f"/{t}?all=1", f"the fold's line doesn't link every card: {s['link']!r}"
    assert not any(h for _, h in s["cards"]), f"a card of the latest two turns is on the fold's page: {[c[0][:40] for c in s['cards'] if c[1]]}"
    assert not any("Warm light or cool" in x for x, _ in s["cards"]), "the Penstar draws a folded card past the fold"
    assert any("LED one" in x for x, _ in s["cards"]), "the Penstar doesn't draw the latest two turns"
    pg.goto(f"http://127.0.0.1:{port}/{t}?all=1"); pg.wait_for_selector("#doc")
    every = pg.evaluate("[...document.querySelectorAll('#doc > .clip')].map((c) => c.innerText).join('\\n')")
    assert not pg.query_selector("#doc .fold") and "Warm light or cool" in every and "LED one" in every, "?all=1 doesn't show every card"
    ctx.close()


def board_first(b, port):
    # a new board starts with one real stack, written once (n3 #8097)
    store = os.path.join(WORK, "first"); shutil.rmtree(store, ignore_errors=True)
    logs = iter(range(9))
    def board(empty=""):
        return start(store, os.path.join(WORK, f"first-{next(logs)}.log"), env={"N3_EMPTY": empty})
    def stop(p): p.terminate(); p.wait()
    docs = lambda k: [(s["name"], s["clips"]) for s in json.loads(http(k, "/stacks.json"))]
    # a board that ran, and was never used, as one from before n3 had this
    p = board("1")
    try: assert "No open threads." in http(p.port, "/") and docs(p.port) == [], "N3_EMPTY=1 didn't start the board empty"
    finally: stop(p)
    p = board(); k = p.port
    try:
        until(lambda: len(docs(k)) == 1, f"a new board didn't start with one stack: {docs(k)}")
        s = str(json.loads(http(k, "/stacks.json"))[0]["id"])
        assert docs(k)[0][0] == "Getting started" and len(docs(k)[0][1]) == 1, f"a new board starts with {docs(k)}"
        assert json.loads(http(k, "/cards.json")) == [], "the first stack filed a request"
        until(lambda: on_board(k, f"s{s}"), "the first stack isn't on the board")
        pg = page(b, k)
        until(lambda: pg.evaluate("document.querySelector('.niri-col.here')?.dataset.thread") == f"s{s}", "the first stack isn't selected")
        pg.keyboard.press("ControlOrMeta+u"); until(lambda: pg.evaluate("!document.getElementById('niri-menu').hidden"), "Cmd and U opened nothing on the first stack")
        pg.keyboard.type("ermine contract: a first request"); pg.wait_for_timeout(300); pg.keyboard.press("Enter")
        t = str(until(lambda: next((c["id"] for c in json.loads(http(k, "/cards.json")) if c["text"] == "ermine contract: a first request"), None), "what was typed on the first stack started no thread"))
        until(lambda: on_board(k, t, f"s{s}"), "the first request isn't linked to the first stack")
        pg.close()
        http(k, f"/stacks/{s}", {"drop": docs(k)[0][1][0]})
        until(lambda: docs(k) == [("Getting started", [])], "the first stack's document wasn't dropped")
        http(k, "/acts/clear", {"target": f"s{s}"})
        until(lambda: not on_board(k, f"s{s}"), "the first stack wasn't cleared")
    finally: stop(p)
    p = board(); k = p.port
    try:
        pages = [http(k, "/") for _ in range(3)]
        assert docs(k) == [("Getting started", [])], f"a restart wrote the first stack again: {docs(k)}"
        assert not any(f'id="nc-s{s}"' in x for x in pages), "a restart brought the cleared first stack back"
        design = http(k, "/design/first-run")
        assert "Start here" in design and "No open threads." in design, "/design/first-run didn't draw both states"
    finally: stop(p)


def board_none(b, port):
    # with no column, the menu failed on the column it had none of (n3 #8097)
    store = os.path.join(WORK, "none"); shutil.rmtree(store, ignore_errors=True)
    p = start(store, os.path.join(WORK, "none.log")); k = p.port
    menu = lambda: not pg.evaluate("document.getElementById('niri-menu').hidden")
    try:
        t = request(k, "civet contract: the only thread, cleared"); until(lambda: on_board(k, t), "the thread isn't on the board"); http(k, f"/clear/{t}", {})
        until(lambda: "No open threads." in http(k, "/"), "clearing the only thread didn't show No open threads.")
        for how in ("Cmd and U", "the Actions button"):
            pg = b.new_page(viewport={"width": 1300, "height": 800}); pg.goto(f"http://127.0.0.1:{k}/"); pg.wait_for_timeout(1500)
            assert "No open threads." in pg.inner_text("#niri-cols"), "the board has something open"
            if how == "Cmd and U": pg.keyboard.press("ControlOrMeta+u")
            else: pg.click(".nf-menu")
            until(menu, f"{how} opened no menu on a board with nothing open")
            words = f"civet contract: from an empty board, by {how}"
            pg.keyboard.type(words); pg.wait_for_timeout(300); pg.keyboard.press("Enter")
            t = until(lambda: next((c["id"] for c in json.loads(http(k, "/cards.json")) if c["text"] == words), None), f"what was typed after {how} on an empty board started no thread")
            until(lambda: pg.evaluate(f"!!document.getElementById('nc-{t}')"), "the thread started on an empty board isn't on the page")
            pg.close(); http(k, f"/clear/{t}", {})
            until(lambda: "No open threads." in http(k, "/"), "clearing the only thread didn't show No open threads.")
    finally: p.terminate(); p.wait()


CHECKS["board.first"] = board_first
CHECKS["board.none"] = board_none
CHECKS["fold.draw"] = fold_draw
CHECKS["fold.menu"] = fold_menu
CHECKS["fold.penstar"] = fold_penstar


def main():
    promises = json.load(open(os.path.join(N3, "contract.json")))["promises"]
    # each check in Nushell, with the clanker commands it runs, for the tally
    in_nu = json.loads(nu("checks | to json").stdout)
    missing = [p["id"] for p in promises if p["id"] not in {**CHECKS, **in_nu}]
    if missing: raise SystemExit(f"no check for: {', '.join(missing)}")
    every = len(promises)
    # N3_ONLY=a,b checks only those promises, while working on them
    if os.environ.get("N3_ONLY"): promises = [p for p in promises if p["id"] in os.environ["N3_ONLY"].split(",")]
    # A check needs what its promise names (needs), and a host without it
    # skips the check: WebKit plays video only with a gpu (without one, it
    # held the take's time at its start for 3 s, then jumped to its end, past
    # every key video.keys looks for), and draws a slide's frames on time
    # beside the other boards only with one (menu.slide got two frames of its
    # closing slide on a Linux host, n3 #5705). A Mac
    # always has one, and a Linux host has one when /dev/dri gives it one.
    # The drop-down terminal needs nu_plugin_ghostty (N3_GHOSTTY). The skipped
    # go to WORK/skipped.json, which clanker contract tells the host's board
    # of, once (n3 #5705). A plugin too old to open terminals by name (n3
    # #7703) is none to these checks: a host that takes n3's update before the
    # plugin's isn't kept from it, and its clanker start says what to fetch.
    ghostty = os.environ.get("N3_GHOSTTY")
    if ghostty and "true" not in subprocess.run([HTTP_NU, "eval", "--plugin", ghostty, "-c", 'scope commands | where name == "ghostty open" | is-not-empty'], capture_output=True, text=True).stdout:
        print("nu_plugin_ghostty here is older than n3 needs, so its checks are skipped: clanker fetch nu_plugin_ghostty", flush=True)
        outdated = True; os.environ["N3_GHOSTTY"] = ""
    else: outdated = False
    diffs = os.environ.get("N3_DIFF")
    if diffs and "true" not in subprocess.run([HTTP_NU, "eval", "--plugin", diffs, "-c", 'scope commands | where name == "diff open" | get signatures | to json | str contains "ignore-whitespace"'], capture_output=True, text=True).stdout:
        print("nu_plugin_diff here is older than n3 needs, so its checks are skipped: clanker fetch nu_plugin_diff", flush=True)
        os.environ["N3_DIFF"] = ""
    has = {"gpu": sys.platform == "darwin" or bool(glob.glob("/dev/dri/renderD*")),
           "ghostty": bool(os.environ.get("N3_GHOSTTY")),
           "diff": bool(os.environ.get("N3_DIFF")),
           "plugin-server": bool(os.environ.get("N3_PLUGIN_SERVER"))}
    skipped = [dict(p, lacks=[n for n in p.get("needs", []) if not has.get(n)]) for p in promises]
    skipped = [p for p in skipped if p["lacks"]]
    promises = [p for p in promises if p["id"] not in {s["id"] for s in skipped}]
    os.makedirs(WORK, exist_ok=True)
    json.dump([{"id": p["id"], "lacks": p["lacks"]} for p in skipped if not (outdated and "ghostty" in p["lacks"])], open(os.path.join(WORK, "skipped.json"), "w"))
    for p in skipped: print(f"skip {p['id']:<18} needs {', '.join(p['lacks'])}, which this host lacks", flush=True)
    os.makedirs(WORK, exist_ok=True)
    # no check downloads a release: clanker start on a fresh local folder is a
    # new machine, and would fetch what it lacks (n3 #5764); setup.fetch
    # serves its own
    json.dump({"base": "", "parts": {}}, open(os.path.join(WORK, "releases.json"), "w"))
    os.environ["N3_RELEASES"] = os.path.join(WORK, "releases.json")
    # what every board here runs with, those a check starts through clanker
    # start too: empty but for board.first's; /eval off, as a board comes,
    # even on a host whose own has it on; and stand-ins for what a board or a
    # check would ask over the network, gh, claude and agy first on the PATH
    # (tests/stand-ins)
    tests = os.path.join(N3, "tests")
    os.environ.update({"N3_EMPTY": "1", "N3_EVAL": "", "N3_TLS": "", "N3_LOCAL": LOCAL, "N3_TERMINAL": "nu --no-config-file --no-history", "N3_PULLS_PULSE": "2000", "GH_SAYS": gh_says(0),
                       "N3_NAMER": os.path.join(tests, "namer.sh"), "N3_REC": os.path.join(tests, "rec.sh"), "N3_HAIKU": os.path.join(tests, "haiku.sh"),
                       **({"N3_MERMAID": mermaid_drawer()} if mermaid_drawer() else {}), "N3_REAL_STORE": LIVE, "HTTP_NU": HTTP_NU, "WORK": WORK, "PATH": os.path.join(tests, "stand-ins") + os.pathsep + os.environ["PATH"]})
    real = os.path.join(WORK, "real")
    # a copy for the check that reads a store no server holds
    reach = os.path.join(WORK, "reach")
    # the live board's snapshots, in the local folder beside its store
    snaps, seeded = os.path.join(os.path.dirname(LIVE), "local", "snapshot"), os.path.join(WORK, "seeded")
    for d in [real, seeded, LOCAL, os.path.join(WORK, "own"), reach] + glob.glob(os.path.join(WORK, "fresh*")):
        if os.path.isdir(d): shutil.rmtree(d, ignore_errors=True)
        elif os.path.exists(d): os.remove(d)
    # CLONE copies by cloning, so a copy takes little time and no room until
    # either side changes. The live board's snapshots are copied first, into the
    # contract's own folder, so each ends at an event the store's copy has,
    # and the copy starts from its snapshot as the live board does. A copy
    # left as it was is real.apart's.
    os.makedirs(LOCAL)
    copy = lambda a, b: subprocess.run([*CLONE, "-pR", a, b], stderr=subprocess.DEVNULL)
    copy(snaps, seeded); copy(seeded, os.path.join(LOCAL, "snapshot"))
    # each board is stopped in the finally below, even when another fails to
    # start, and when the run is told to stop (SIGTERM, SIGHUP), which would
    # otherwise end Python before it (n3 #4139)
    for sig in (signal.SIGTERM, signal.SIGHUP): signal.signal(sig, lambda n, f: sys.exit(128 + n))
    # what a browser's board takes from, and what the boards with none do; the
    # longest go first, so they don't finish last
    longest = ["columns.reach", "clanker.relaunch", "start.kept"]
    last = [pr for pr in promises if pr["id"] == "inventory.touched"]
    rest = sorted([pr for pr in promises if pr not in last], key=lambda pr: pr["id"] not in longest)
    todo = {in_page: collections.deque(pr for pr in rest if (pr["id"] not in in_nu) == in_page) for in_page in (True, False)}
    subprocess.run = spied(subprocess.run)
    servers, results, lock = [], {}, threading.Lock()
    try:
        on_real = [pr for pr in promises if pr["id"] in ("real.store", "real.apart")]
        # a quarter of the boards begin with the checks that open no page
        some = lambda kind, n: [servers.append(launch(os.path.join(WORK, f"fresh-{kind}{i}"), os.path.join(WORK, f"fresh-{kind}{i}.log"))) or servers[-1] for i in range(min(n, len(todo[kind == ""])))]
        with_page = some("", SHARDS - SHARDS // 4)
        boards = with_page + some("nu-", SHARDS // 4)
        # the live store is copied while they start, its events before their
        # texts, so an event that comes meanwhile has its text in the copy
        reads = any(pr["id"] == "columns.reach" for pr in promises)
        if on_real or reads:
            os.makedirs(real)
            for d in ("fjall", "cacache"): copy(os.path.join(LIVE, d), real)
        os.environ["N3_COPIED"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        # it only reads, so the thousands of files a store keeps its texts in
        # are the first copy's
        if reads: os.makedirs(reach); copy(os.path.join(real, "fjall"), reach); os.symlink(os.path.join(real, "cacache"), os.path.join(reach, "cacache"))
        if on_real: servers.append(launch(real, os.path.join(WORK, "real.log")))
        real_ready = threading.Lock()

        def run(board):
            ready(board)
            # every frame the board's store takes from here, the ephemeral
            # ones too, which the store doesn't keep, for the tally
            frames = board.log[:-4] + ".frames"
            FOLLOWS[board.port] = (frames, subprocess.Popen(["curl", "-sN", "--unix-socket", os.path.join(STORES[board.port], "sock"), "http://l/?follow=true&new=true"],
                                                            stdout=open(frames, "w"), stderr=subprocess.DEVNULL))
            if board not in with_page: take(board, None)
            with sync_playwright() as p:
                b = p.webkit.launch()
                take(board, b)
                b.close()

        # one check after another on this board, those that open no page too
        # once no others are left
        def take(board, b):
            while True:
                with lock:
                    left = (b and todo[True]) or todo[False]
                    if not left: return
                    pr = left.popleft()
                on, id, t = board, pr["id"], time.time()
                try:
                    if pr in on_real:
                        # one board's thread waits for the real store's
                        # board, which reads the whole store as it starts
                        with real_ready: on = ready(servers[-1])
                    NOW.check = id
                    TOUCHES[id] |= {("command", json.dumps(c)) for c in in_nu.get(id, [])}
                    try: nu_check(id, on.port) if id in in_nu else CHECKS[id](Spy(b, id), on.port)
                    finally: NOW.check = None; WINDOWS.append((on.port, t, time.time(), id))
                    ok, why = True, ""
                except Exception as e:
                    # A wait's timeout doesn't say which wait, so the failure
                    # names the check's own line.
                    line = next((f.lineno for f in reversed(traceback.extract_tb(e.__traceback__)) if f.filename == os.path.abspath(__file__)), None)
                    ok, why = False, (str(e) or type(e).__name__).splitlines()[0] + (f" (contract.py:{line})" if line and id not in in_nu else "")
                with lock:
                    results[id] = {"id": id, "says": pr["says"], "ok": ok, "why": why, "s": round(time.time() - t, 1), "board": os.path.basename(on.log)[:-4]}
                    print(f"{'ok  ' if ok else 'FAIL'} {id:<18} {why}", flush=True)

        crashed = []
        def guarded(board):
            try: run(board)
            except Exception as e: crashed.append(e)
        workers = [threading.Thread(target=guarded, args=(board,), daemon=True) for board in boards]
        for w in workers: w.start()
        for w in workers: w.join()
        if crashed: raise crashed[0]
        # what every check touched, which the inventory's check reads
        try:
            touched = tally()
            json.dump(touched, open(os.path.join(WORK, "touched.json"), "w"), indent=1, ensure_ascii=False)
        except Exception as e:
            touched = e
        for pr in last:
            t = time.time()
            try:
                if isinstance(touched, Exception): raise touched
                # the skipped checks touch nothing here, so the hosts that run
                # them all judge the inventory
                if not skipped and len(results) < every - 1: raise AssertionError("only a run of every promise can say what no check touches")
                note = f"not judged, as this host skips {', '.join(p['id'] for p in skipped)}" if skipped else nu_check(pr["id"])
                ok, why = True, ""
            except Exception as e:
                ok, why, note = False, str(e).splitlines()[0], ""
            results[pr["id"]] = {"id": pr["id"], "says": pr["says"], "ok": ok, "why": why, "s": round(time.time() - t, 1), "board": "", **({"note": note} if note else {})}
            print(f"{'ok  ' if ok else 'FAIL'} {pr['id']:<18} {why or note}", flush=True)
    finally:
        for s in servers: s.kill()
        for frames, follow in FOLLOWS.values(): follow.kill()
        # a run told to stop ends the checks still running, then their boards
        subprocess.run(["pkill", "-P", str(os.getpid()), "-x", "nu"]); nu("checks stop-all")
    results = [results[pr["id"]] for pr in promises if pr["id"] in results]
    json.dump(results, open(os.path.join(WORK, "results.json"), "w"), indent=1)
    sys.exit(0 if len(results) == len(promises) and all(r["ok"] for r in results) else 1)

main()


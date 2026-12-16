#!/usr/bin/env python3
"""Everything on the board, read from its code (n3 #5208): each kind of
request the server answers, each kind of event the store keeps, each engine
command, each row of the Actions menu (the page's own, and the server's
list of actions on a stack, acts.nu) and each key the ? list shows. Each
list is read from the code itself, so it is complete by construction, and
each item can say whether a request, frame, command, row or key it is
handed is one of its own.

    python tests/inventory.py N3_DIR [TOUCHED_JSON]

prints the lists as Markdown, each item with the checks that touched it in
the contract run that wrote TOUCHED_JSON (tests/contract.py writes it to
WORK_DIR/touched.json).
"""
import json, os, re, sys

LISTS = [("request", "Requests the server answers"), ("event", "Kinds of event the store keeps"),
         ("command", "Engine commands"), ("row", "Rows of the Actions menu"), ("key", "Keys the ? list shows")]


def _read(n3, f):
    return open(os.path.join(n3, f), encoding="utf-8").read().splitlines()


def _item(kind, name, where, **match):
    return {"kind": kind, "name": name, "where": where, **match}


def _readable(rx):
    # ^/undo/[0-9a-z]+$ reads as /undo/ID, ^/diff/\d+/\d+/?$ as /diff/N/N
    return rx.strip("^$").replace("/?", "").replace(r"\d+", "N").replace("[0-9a-z]+", "ID")


def _arms(lines, start, f):
    # the arms of a Nushell match, each ["METHOD" "path"] (| ...) with an
    # optional guard, up to the match's closing brace at its own indent
    indent = len(lines[start]) - len(lines[start].lstrip())
    out = []
    for i in range(start + 1, len(lines)):
        l = lines[i]
        if l.strip() == "}" and len(l) - len(l.lstrip()) == indent: break
        m = re.match(r"^\s*(?P<pats>\[[^\]]*\](?: \| \[[^\]]*\])*)(?: if (?P<guard>.+?))? => ", l)
        if m and len(l) - len(l.lstrip()) == indent + 2:
            for p in re.finditer(r'\["(?P<m>[A-Z]+)" (?:"(?P<p>[^"]*)"|\$\w+)\]', m["pats"]):
                g = m["guard"] or ""
                pre, rx = re.search(r'str starts-with "([^"]+)"', g), re.search(r"=~ '([^']+)'", g)
                if p["p"] is not None:
                    out.append((p["m"], {"path": p["p"]}, p["p"].replace(":id", "N"), f"{f}:{i + 1}"))
                elif pre:
                    out.append((p["m"], {"prefix": pre[1]}, pre[1] + "…", f"{f}:{i + 1}"))
                elif rx:
                    out.append((p["m"], {"re": rx[1]}, _readable(rx[1]), f"{f}:{i + 1}"))
                else:
                    raise ValueError(f"{f}:{i + 1}: an arm whose path the inventory can't read")
        elif re.match(r"^\s*_ => ", l) and len(l) - len(l.lstrip()) == indent + 2:
            out.append((None, {"other": True}, "anything else", f"{f}:{i + 1}"))
    return out


def requests(n3):
    s, items = _read(n3, "serve.nu"), []
    find = lambda pat: next(i for i, l in enumerate(s) if re.search(pat, l))
    # old addresses, sent on to where they are now (old-place)
    o = find(r"^def old-place")
    for pat, name, match in [(r"\^/stacks/", "GET /stacks/N, an old address of a document", {"re": r"^/stacks/\d+/?$"}),
                             (r'"/requests/"', "GET /requests/, the board's old address", {"path": "/requests/"}),
                             (r"\$q\.at\?", "GET /?at=, ?s= or ?t=, the old addresses of a column or card", {"path": "/", "query": ["at", "s", "t"]})]:
        i = next(i for i in range(o, o + 20) if re.search(pat, s[i]))
        items.append(_item("request", name, f"serve.nu:{i + 1}", method="GET", old=True, **match))
    # the Penstar's and the iPhone's own pages, by the device's user agent
    for dev, f, ua in [("Penstar", "penstar/penstar.nu", ["N10Pro", "Supernote"]), ("iPhone", "iphone/iphone.nu", ["iPhone"])]:
        d = _read(n3, f)
        r = next(i for i, l in enumerate(d) if l.startswith("export def route"))
        if dev == "Penstar":
            i = next(i for i in range(r, r + 10) if "/actions$" in d[i])
            items.append(_item("request", "Penstar GET /N/actions", f"{f}:{i + 1}", method="GET", re=r"^/\d+/actions$", device=ua))
        m = next(i for i in range(r, r + 15) if re.search(r"match \[\$req\.method", d[i]))
        for meth, match, name, where in _arms(d, m, f):
            if meth is None: continue
            # the device's page of a column or card is its "/"
            if match.get("path") == "/": match = {"re": r"^/(\d+(/\d+)?)?$"}; name = "/, /N or /N/M"
            items.append(_item("request", f"{dev} {meth} {name}", where, method=meth, device=ua, **match))
    # the Datastar script, with Rocket, which http-nu serves itself
    # (--datastar-rocket), before serve.nu
    b = _read(n3, "templates/base.html")
    i = next(i for i, l in enumerate(b) if 'src="{{ datastar }}"' in l)
    items.append(_item("request", "GET /datastar-rocket@\u2026.js, the Datastar script, which http-nu serves", f"templates/base.html:{i + 1}", method="GET", re=r"^/datastar-rocket@[^/]+\.js$"))
    i = find(r"return \(page ")
    items.append(_item("request", "GET /, /N or /N/M, the board's page", f"serve.nu:{i + 1}", method="GET", re=r"^/(\d+(/\d+)?)?$"))
    m = find(r"match \[\$req\.method \(\$req\.path \| str replace")
    for meth, match, name, where in _arms(s, m, "serve.nu"):
        items.append(_item("request", f"{meth} {name}" if meth else "Any other address, which gets No such page", where, method=meth, **match))
    return items


def events(n3):
    # every topic the fold reads, and every one the code appends, but the
    # store's own (xs.*)
    seen = {}
    for i, l in enumerate(_read(n3, "fold.nu")):
        if re.match(r'^\s*"n3\.[a-z.]+"( \| "n3\.[a-z.]+")* =>', l):
            for t in re.findall(r'"(n3\.[a-z.]+)"', l.split("=>")[0]): seen.setdefault(t, f"fold.nu:{i + 1}")
    for root, dirs, files in os.walk(n3):
        dirs[:] = [d for d in dirs if d not in ("local", "store", "tests", ".git", "node_modules")]
        for f in sorted(files):
            if not f.endswith(".nu") or f == "design.nu": continue
            rel = os.path.relpath(os.path.join(root, f), n3)
            for i, l in enumerate(_read(n3, rel)):
                for t in re.findall(r"\.append ([a-z0-9_]+\.[a-z0-9_.]+)", l):
                    if not t.startswith("xs."): seen.setdefault(t, f"{rel}:{i + 1}")
    return [_item("event", t, w, topic=t) for t, w in sorted(seen.items())]


def commands(n3):
    return [_item("command", f"engine {m[1]}", f"engine.nu:{i + 1}", command=m[1])
            for i, l in enumerate(_read(n3, "engine.nu")) if (m := re.match(r"^export def (?:--\w+ )*([\w-]+)", l))]


# A row whose words the code makes as it draws it, named here as the person
# would know it, each with how to tell its rows from the rest: the row's
# words, the menu's heading, the heading above the row and what was typed.
DYNAMIC = {
    "proof.edit": ("Proofread: take the proofread words", lambda r: r["group"].startswith("Proofread") and r["label"] != "Keep mine"),
    "ch.dataset.v +": ("An ask's choice, from the list under its question", lambda r: r.get("choice") and (not r["typed"] or r["label"].endswith("\u201d"))),
    "ch.dataset.v": ("An ask's choice, found by what you typed", lambda r: r.get("choice") and bool(r["typed"]) and " + \u201c" not in r["label"]),
    "r.what": ("Recent: a change to undo", lambda r: r["head"].startswith("Recent")),
    "name(x)": ("Find stack: a column, before you type", lambda r: r["head"] == "Find stack" and not r["typed"]),
    "(h.gone": ("Find stack: a stack its words found", lambda r: r["head"] == "Find stack" and bool(r["typed"])),
    "`${m} +": ("Squash merge a PR, with what you typed", lambda r: r["label"].startswith("Squash merge") and " + \u201c" in r["label"]),
    "m": ("Squash merge a PR", lambda r: r["label"].startswith("Squash merge") and " + \u201c" not in r["label"]),
}


# The menu draws the server's rows (acts.nu) with these, and the inventory
# reads those rows from acts.nu itself (acts_rows).
SERVER = ("r.label", "p.label", "r.say.replace(")


def _nu_head(x):
    # the Nushell expression at the head of x: a string, a $"…" template, or
    # a parenthesised if, up to its own closing paren, strings skipped whole
    depth, j = 0, 0
    while j < len(x):
        c = x[j]
        if c == '"':
            j += 1
            while j < len(x) and x[j] != '"': j += 2 if x[j] == "\\" else 1
            if not depth: return x[:j + 1]
        elif c == "(": depth += 1
        elif c == ")":
            depth -= 1
            if not depth: return x[:j + 1]
        elif not depth and c != "$": return x[:j]
        j += 1
    return x


def _nu_strings(x):
    # each string in a Nushell expression, "…" or $"…": a list of ("text",
    # words) and ("part", code) pieces, a $"…" part being the code in its
    # parens, which may hold parens and strings of its own, none of them a
    # label
    out, i = [], 0
    while i < len(x):
        tpl = x.startswith('$"', i)
        if not (tpl or x[i] == '"'): i += 1; continue
        j, pieces, cur = i + (2 if tpl else 1), [], ""
        while j < len(x) and x[j] != '"':
            if x[j] == "\\": cur += x[j:j + 2]; j += 2; continue
            if tpl and x[j] == "(":
                pieces.append(("text", cur)); cur, depth, j = "", 1, j + 1
                while j < len(x) and depth:
                    c = x[j]
                    if c in "\"'":
                        k = x.index(c, j + 1); cur += x[j:k + 1]; j = k + 1; continue
                    depth += c == "("; depth -= c == ")"
                    if depth: cur += c
                    j += 1
                pieces.append(("part", cur)); cur = ""; continue
            cur += x[j]; j += 1
        pieces.append(("text", cur))
        out.append(pieces); i = j + 1
    return out


def acts_rows(n3):
    # the rows of the server's list (acts.nu) the menu draws: each label,
    # and each say, the row your typed words make; a label made as it is
    # drawn reads as … for each part it makes, or thread or document for
    # the stack's kind
    rows = {}
    for i, l in enumerate(_read(n3, "acts.nu")):
        if "pick: box" in l: continue  # the menu's own box, not a row
        for m in re.finditer(r"\b(label|say): ", l):
            x, where = l[m.end():], f"acts.nu:{i + 1}"
            if x.startswith("$r.what"):
                its = [_item("row", DYNAMIC["r.what"][0], where, dynamic="r.what")]
            else:
                its = []
                for pieces in _nu_strings(_nu_head(x)):
                    text = [p for k, p in pieces if k == "text"]
                    if m[1] == "say": text = [s for p in text for s in p.split("%")]
                    if len(text) == 1:
                        its.append(_item("row", text[0], where, label=text[0])); continue
                    kind = all(p.strip() == "$p.kind" for k, p in pieces if k == "part") and m[1] == "label"
                    its.append(_item("row", ("thread or document" if kind else "…").join(text), where,
                                     re="^" + ("(thread|document)" if kind else ".+").join(re.escape(s) for s in text) + "$"))
                if not its: raise ValueError(f"{where}: a {m[1]} the inventory can't read")
            for it in its:
                if it["name"] in rows: rows[it["name"]]["where"] += f", {i + 1}"
                else: rows[it["name"]] = it
    # a row read the more surely first: words before a pattern, and a
    # pattern with more words of its own before one with fewer
    return sorted(rows.values(), key=lambda it: (0, 0) if "label" in it else (1, -len(it["re"])) if "re" in it else (2, 0))


def _js(s):
    return json.loads('"' + s.replace('"', '\\"') + '"')


def _expr(l, i):
    # the JavaScript expression starting at l[i], up to the comma or brace
    # that ends it: strings, templates and brackets skipped whole
    depth, q, tpl = 0, None, []
    j = i
    while j < len(l):
        ch = l[j]
        if q:
            if ch == "\\": j += 2; continue
            if q == "`" and l.startswith("${", j): tpl.append(depth); depth += 1; q = None; j += 2; continue
            if ch == q: q = None
        elif ch in "'\"`": q = ch
        elif ch in "([{": depth += 1
        elif ch in ")]}":
            if tpl and depth - 1 == tpl[-1] and ch == "}": tpl.pop(); depth -= 1; q = "`"; j += 1; continue
            if depth == 0: break
            depth -= 1
        elif ch == "," and depth == 0: break
        j += 1
    return l[i:j].strip()


def rows_and_keys(n3):
    h = _read(n3, "templates/niri.html")
    a0 = next(i for i, l in enumerate(h) if "const ACTIONS = [" in l)
    a1 = next(i for i in range(a0, len(h)) if h[i].strip() == "];")
    rows, keys = {}, []
    for i, l in enumerate(h):
        acts = a0 < i < a1
        for m in re.finditer(r"\blabel: ", l):
            x, where = _expr(l, m.end()), f"templates/niri.html:{i + 1}"
            if x.startswith("labelOf(") or x.startswith(SERVER): continue
            # an action that is only a key isn't in the menu
            if acts and "menu: false" in l[l.rfind("{", 0, m.start()):].split("run:")[0]: continue
            t = re.fullmatch(r"(?:\(c\) => )?`((?:[^`\\]|\\.)*)`", x)
            if re.fullmatch(r"'(?:[^'\\]|\\.)*'", x):
                it = _item("row", _js(x[1:-1]), where, label=_js(x[1:-1]))
            elif t and not t[1].startswith("${"):
                parts = re.split(r"\$\{(?:[^{}]|\{[^{}]*\})*\}", t[1])
                name = "\u2026".join(_js(p) for p in parts)
                # a template on the kind of the column reads as either kind
                kind = "${kindOf(c)}" in t[1]
                if kind: name = name.replace("\u2026", "thread or document")
                it = _item("row", name, where, re="^" + ("(thread|document)" if kind else ".+").join(re.escape(_js(p)) for p in parts) + "$")
            else:
                k = next((k for k in DYNAMIC if x == k or (len(k) > 3 and x.startswith(k))), None)
                it = _item("row", DYNAMIC[k][0] if k else f"a row labelled {x}", where, dynamic=k)
            # the same row drawn in two places is one row
            if it["name"] in rows: rows[it["name"]]["where"] += f", {i + 1}"
            else: rows[it["name"]] = it
        if acts and (k := re.search(r"key: '((?:[^'\\]|\\.)*)'", l)):
            lab = re.search(r"label: (?:\(c\) => )?['`]((?:[^'`\\]|\\.)*)['`]", l)
            say = re.sub(r"\$\{kindOf\(c\)\}", "thread or document", _js(lab[1])) if lab else "?"
            keys.append(_item("key", f"{_js(k[1])}: {say}", f"templates/niri.html:{i + 1}", key=_js(k[1])))
    # and the server's rows, which the menu draws as they come
    for it in acts_rows(n3):
        if it["name"] in rows: rows[it["name"]]["where"] += f", {it['where']}"
        else: rows[it["name"]] = it
    return list(rows.values()), keys


def inventory(n3):
    rows, keys = rows_and_keys(n3)
    return requests(n3) + events(n3) + commands(n3) + rows + keys


# Which item a touch is: the first of its kind that owns it, in the order
# the server or the menu tries them.
def request_of(items, method, path, query, ua):
    # the server's own arms read the path with a last number as :id
    norm = re.sub(r"/\d+$", "/:id", path)
    for it in items:
        if it["kind"] != "request": continue
        if it.get("device") and not any(d in ua for d in it["device"]): continue
        if it.get("method") and it["method"] != method: continue
        if "query" in it and not any(q in query for q in it["query"]): continue
        if "path" in it and it["path"] in (path, norm): return it
        if "prefix" in it and path.startswith(it["prefix"]): return it
        if "re" in it and re.search(it["re"], path): return it
        if it.get("other"): return it
    return None


def row_of(items, r):
    rows = [it for it in items if it["kind"] == "row"]
    # an ask's choice can read as any row, so it is tried first
    choice = [it for it in rows if (it.get("dynamic") or "").startswith("ch.dataset.v")]
    return ((r.get("choice") and next((it for it in choice if DYNAMIC[it["dynamic"]][1](r)), None))
            or next((it for it in rows if it.get("label") == r["label"]), None)
            or next((it for it in rows if "re" in it and re.match(it["re"], r["label"])), None)
            or next((it for it in rows if it.get("dynamic") and DYNAMIC[it["dynamic"]][1](r)), None))


def markdown(items, touched):
    # a section for each list: what no check touches first, with where it
    # is in the code, then each touched item with its checks, or how many
    # when there are more than a few
    by = {}
    for check, t in sorted(touched.items()):
        for n in t: by.setdefault(n, []).append(check)
    out = []
    for kind, title in LISTS:
        its = [it for it in items if it["kind"] == kind]
        gaps = [it for it in its if not by.get(f"{kind}: {it['name']}")]
        out.append(f"## {title}\n")
        if gaps:
            out.append("No check touches these:\n")
            out += [f"- `{it['name']}`, at `{it['where']}`" for it in gaps]
            out.append("")
        out.append("The checks touch these:\n" if gaps else "Every one is touched by a check:\n")
        for it in its:
            ch = by.get(f"{kind}: {it['name']}", [])
            if ch: out.append(f"- `{it['name']}`: " + (", ".join(f"`{c}`" for c in ch) if len(ch) <= 4 else f"{len(ch)} checks"))
        out.append("")
    return "\n".join(out)


if __name__ == "__main__":
    n3 = os.path.abspath(sys.argv[1])
    touched = json.load(open(sys.argv[2])) if len(sys.argv) > 2 else {}
    print(markdown(inventory(n3), touched))

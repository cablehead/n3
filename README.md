# n3

n3 is a board you share with an engine, an LLM harness running on the same machine. You send it requests, and its answers come back as cards, one column per task. It's the columns page from n2, rebuilt on vanilla [http-nu](https://github.com/cablehead/http-nu), with everything kept in an [xs](https://github.com/cablehead/xs) store.

It needs [http-nu](https://github.com/cablehead/http-nu) 0.18.4 or later, which brings its own Nushell and xs store. Deno sends the notifications, and `n3-mermaid` draws diagrams, but n3 runs without either: with no Deno nothing is pushed, and with no `n3-mermaid` a diagram shows as its source.

To run it, then open https://127.0.0.1:3093:

```
http-nu --datastar --services --tls cert.pem --store ./store 127.0.0.1:3093 serve.nu
```

`cert.pem` holds a certificate for 127.0.0.1 and its key; leave out `--tls` to serve plain http, which browsers also treat as secure on 127.0.0.1. `nu -c "use engine.nu; engine start"` runs it in the background, with `~/.config/n3/combined.pem` when that file exists.

## How it works

Everything you or the engine do appends a frame to the store. `fold.nu` reads the frames into the board as it stands, `view.nu` turns the board into what the templates in `templates/` expect, and `columns.nu` draws each thread and document as a column.

The columns actor, `actors/columns.nu`, keeps every column drawn, in an in-memory SQLite table, `n3_cols`. After each event it redraws only the columns that event changed, and says which with a short-lived `n3.cols` frame. The board page reads its columns from the table, and `/sse` sends each open page only the changed columns, so neither ever folds the whole store itself.

| topic | meta |
|---|---|
| `n3.request` | `{text, re?, page?, at}` |
| `n3.respond` | `{task, text, status?, steps?, choices?, card, at}` |
| `n3.card` | `{id, text?, status?, steps?}` |
| `n3.answer` | `{card, answer}` |
| `n3.clear` | `{task, undo?}` |
| `n3.tag` | `{target, tag, on?, until?, after?, note?, why?}`; a stash with `until` (a time) or `after` (a task finishing) is ended by the stash actor, `actors/stash.nu`, which appends it taken off, with `why` |
| `n3.sleep`, `n3.wake` | `{task, until?}`, from before Sleep was a stash: read as stashing until a time, and unstashing |
| `n3.clip` | `{type, stack?, at}`, the text as the frame's content |
| `n3.clip.update` | `{id, at}`, the new text as the frame's content |
| `n3.stack` | `{name, clips, at}`; a name already used adds to that stack |
| `n3.stack.update` | `{id, name?, clips?, at}`; an old `closed` is read as stashing the document |

A clip's text is the content of its frame, in the store's CAS. Editing a clip appends a new frame with the new text, so earlier versions stay. Stacks2 keeps its clips the same way.

## Design

`/design` shows every component of the board, each drawn from a made-up board by the same code as the live page, with no real data (`design.nu`). Everything on the board is built from what it shows.

## Contract

`contract.json` lists what the board promises the person, one line each ("C clears the thread: it leaves the board, and the cleared filter shows it"). `tests/contract.py` checks each promise in WebKit on a throwaway n3 with a fresh store, and checks that the board draws from a copy of the real store. Run it before each commit:

```
nu -c "use engine.nu; engine contract"
```

It needs a Python with Playwright and its WebKit (`N3_PYTHON`).

## The engine

An LLM harness running as the engine reads [ENGINE.md](ENGINE.md), its role, and runs its commands from `engine.nu` (`nu -c "use engine.nu; engine start"`, `engine wait`, `engine answer`). What belongs to one machine, its instructions, lessons and scripts, goes in `local/`, which git ignores.

The engine follows the store's events from a cursor, taking each `n3.request` and `n3.answer` as its own (`engine wait`), and answers with `POST /respond/<task>` and `POST /cards/<id>`. It makes clips with `POST /clips {type?, text, stack?}` and stacks with `POST /stacks {name, clips}`, changes them with `POST /clips/<id> {clip_text}` and `POST /stacks/<id> {name?, clips?}`, and reads them at `/clips.json?only=<ids>` and `/stacks.json`.

## Diagrams

n3 draws a card's Mermaid diagrams as SVG on the server, with `n3-mermaid`, a small command built on [merman](https://crates.io/crates/merman) in `tools/n3-mermaid`. Build it once on each machine, with Rust 1.95 or later:

```
cd tools/n3-mermaid && cargo build --release && mkdir -p ../../bin && cp target/release/n3-mermaid ../../bin/
```

## Notifications

The bell in the top bar turns on Web Push for the browser you're in, so a notification arrives when a task needs you or finishes, even with no n3 page open. The browser's subscription is kept in the store, and the notify actor in `actors/notify.nu` sends to it for each card the engine posts that asks you something or finishes a task. It sends through `tools/push/send.ts`, with Deno, so start n3 with `--services` for the actor to run:

```
http-nu --datastar --services --tls cert.pem --store ./store 127.0.0.1:3093 serve.nu
```

n3's own push keys are made once, into `vapid.json`, which stays out of git:

```
deno run -A tools/push/keys.ts
```

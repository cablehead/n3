# n3

n3 is a board you share with an engine, an LLM harness running on the same machine. You send it requests, and its answers come back as cards, one column per task. It's the columns page from n2, rebuilt on vanilla [http-nu](https://github.com/cablehead/http-nu), with everything kept in an [xs](https://github.com/cablehead/xs) store.

To run it, then open http://127.0.0.1:3093:

```
http-nu --datastar --store ./store 127.0.0.1:3093 serve.nu
```

## How it works

The page is drawn from n2's templates, which sit unchanged in `templates/`. Everything you or the engine do appends a frame to the store. `fold.nu` reads the frames into the board as it stands, and `view.nu` turns the board into what the templates expect.

| topic | meta |
|---|---|
| `n3.request` | `{text, re?, page?, at}` |
| `n3.respond` | `{task, text, status?, steps?, choices?, at}` |
| `n3.card` | `{id, text?, status?, steps?}` |
| `n3.answer` | `{card, answer}` |
| `n3.clear` | `{task, undo?}` |
| `n3.sleep`, `n3.wake` | `{task, until?}` |
| `n3.clip` | `{type, stack?, at}`, the text as the frame's content |
| `n3.clip.update` | `{id, at}`, the new text as the frame's content |
| `n3.stack` | `{name, clips, at}`; a name already used adds to that stack |
| `n3.stack.update` | `{id, name?, clips?, closed?, at}` |

A clip's text is the content of its frame, in the store's CAS. Editing a clip appends a new frame with the new text, so earlier versions stay. Stacks2 keeps its clips the same way.

## The engine

The engine waits on `GET /pending`, a stream of what needs it, and answers with `POST /respond/<task>` and `POST /cards/<id>`. It makes clips with `POST /clips {type?, text, stack?}` and stacks with `POST /stacks {name, clips}`, changes them with `POST /clips/<id> {clip_text}` and `POST /stacks/<id> {name?, clips?, closed?}`, and reads them at `/clips.json?only=<ids>` and `/stacks.json`.

## Diagrams

n3 draws a card's Mermaid diagrams as SVG on the server, with `n3-mermaid`, a small command built on [merman](https://crates.io/crates/merman) in `tools/n3-mermaid`. Build it once on each machine, with Rust 1.95 or later:

```
cd tools/n3-mermaid && cargo build --release && mkdir -p ../../bin && cp target/release/n3-mermaid ../../bin/
```

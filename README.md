# n3

n2's columns page on plain [http-nu](https://github.com/cablehead/http-nu),
its state in the [xs](https://github.com/cablehead/xs) store http-nu opens.
No Stardust.

```
http-nu --datastar --store ./store 127.0.0.1:3093 serve.nu
```

The page is n2's own templates, in `templates/`, unchanged. Every write is a
frame on an `n3.*` topic. `fold.nu` folds the frames into the board, and
`view.nu` turns the board into what n2's server gives those templates.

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

Clips and stacks are kept the way Stacks2 keeps them in xs: a clip's text
lives in the CAS, a change to it is a new frame with the new text, and a
stack's changes are frames merged over it.

The engine reads `GET /pending` and answers with `POST /respond/<task>` and
`POST /cards/<id>`, as on n2. It makes and changes clips and stacks as on
n2 too: `POST /clips {type?, text, stack?}`, `POST /clips/<id> {clip_text}`,
`POST /stacks {name, clips}`, `POST /stacks/<id> {name?, clips?, closed?}`,
and reads them at `/clips.json?only=<ids>` and `/stacks.json`.

Mermaid diagrams in a card are drawn to SVG on the server by `n3-mermaid`, a
small command on [merman](https://crates.io/crates/merman) in
`tools/n3-mermaid`, which n3 runs from `bin/`. Build it once on each machine
(Rust 1.95 or later):

```
cd tools/n3-mermaid && cargo build --release && mkdir -p ../../bin && cp target/release/n3-mermaid ../../bin/
```

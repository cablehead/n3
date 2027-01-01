# How n3 works

The store, the routes and the code call a document a clip, its older name, so stored frames and old links keep working.

Every action by you or the clanker appends an event frame to the `xs` store. `serve.nu` handles HTTP routes and renders HTML from `templates/`. `fold.nu` folds store frames from oldest to newest into the current board state. `view.nu` shapes that board state into what `templates/` expects. `columns.nu` renders each thread or stack column with its HTML and metadata for filtering and ordering.

## Actors

Background actors in `actors/` run when http-nu starts with `--services`.

Four of them are a pipeline, each doing one job:

- `actors/columns.nu` draws. It keeps what each column was drawn from: its cards, documents and stacks. After each event it finds which of those changed, and redraws only the cards that changed in the columns drawn from them, in an in-memory SQLite table named `n3_cols`. It then appends a short-lived `n3.cols` frame naming those columns and cards.
- `actors/search.nu` follows those frames, and indexes the columns they name for search.
- `actors/colours.nu` follows them too. It colours each diff on the board once, keeps its rows in the store, and announces the cards it is in, so an open page draws them again.
- `actors/keep.nu` follows the events, keeps the folded board for the routes, and saves a snapshot the next start begins from.

Board pages read their columns from `n3_cols`. The `/sse` stream follows the `n3.cols` frames too, and sends each open page only the changed columns, or only their changed cards, over Datastar. So neither the page nor `/sse` folds the whole store itself, and a page never waits for search or the snapshot.

`actors/stash.nu` watches stashes with an `until` timestamp (in milliseconds) or an `after` task ID. The actor appends a frame taking the stash off with `why` once the time arrives or the watched task finishes.

`actors/notify.nu` loads browser subscriptions (`n3.push.subscribe`) from the store. It sends a Web Push through `tools/push/send.ts` with Deno whenever the clanker posts an ask or done card after startup. It records each send as an `n3notify.out` frame.

## Services

`services/pulls.nu` keeps a stack for each pull request the board follows. Its work is slow, so it is a service and holds no actor up. It asks GitHub about all the open ones in one question a minute, through `gh`, and appends an `n3.pr.changed` frame when the answer differs from the last. Each such frame draws the stack again, with the diffs made from this machine's clone of the repository by nu_plugin_diff. A merged or closed one isn't asked about again. Where something is missing (`gh`, its sign-in, the clone or the plugin), the stack's status says so.

## Store frames

Every write appends a frame on an `n3.*` topic.

| topic | meta |
|---|---|
| `n3.request` | `{text, re?, page?, focus?, about?, on?, from?, at}` |
| `n3.respond` | `{task, text, status?, steps?, choices?, card, at}` |
| `n3.card` | `{id, text?, status?, steps?}` |
| `n3.answer` | `{card, answer}` |
| `n3.clear` | `{task, undo?}` |
| `n3.tag` | `{target, tag, on?, until?, after?, note?, why?}` |
| `n3.sleep`, `n3.wake` | `{task, until?}` |
| `n3.clip` | `{type, stack?, at}` |
| `n3.clip.update` | `{id, at}` |
| `n3.render` | `{clip, render, at}` |
| `n3.viewed` | `{clip, hash, viewed, open, at}` |
| `n3.sides` | `{clip, hash, path, at}` |
| `n3.rows` | `{diff, v}`: a diff's coloured rows, by the hash of its text |
| `n3.stack` | `{name, clips, at}` |
| `n3.stack.update` | `{id, name?, clips?, at}` |
| `n3.repo` | `{repo, folder}`: where a repository's clone is |
| `n3.pr.follow` | `{repo, number, thread, try?, note?, scheduled?}`, and any of the last three again to change it |
| `n3.pr.changed` | `{repo, number, title, url, state, head, base, branch, into, added, removed, checks}`, the description its content, or `{repo, number, problem}` |
| `n3.pr.stack` | `{repo, number, stack, status, description, areas, map, files, from, commits, made}`: the documents drawn, the frames they were drawn from, the commits the files were, and what each file's diff was made of |

A document's text is the content of its frame in the store's CAS. Editing a document appends a new frame with the new text so earlier versions stay in the store. An `n3.stack` frame whose name is already in use adds its documents to that stack.

`n3.sleep` and `n3.wake` are legacy frames from before Sleep became a stash. `fold.nu` reads them as stashing until a time or unstashing. An older `closed` field on `n3.stack.update` is read as stashing the stack.

## Document types

A document is its text and its type. A type is a folder under `types/` holding its renders, and each render is a file holding one Nushell closure that takes the document and returns its HTML. Markdown and html are the built-in types, each with a `default` render and a `source` render that shows the text as written.

```
types/
  markdown/  default.nu  source.nu
  html/      default.nu  source.nu
  files/     default.nu
```

A document of type files draws the stack it is in: its file diffs as a treemap, sized by lines changed, with a switch between the files still to view and all of them. Each pull request's stack has one (Services, above).

A document is drawn with the render it names, set by an `n3.render` frame (`POST /render`), so every view of it follows one change. A document that names none is drawn with the render the place drawing it asks for, and otherwise with `default`. A name its type lacks draws `default` too. A host keeps its own types in `local/types/mod.nu`, whose `local-types` returns a record of renders by type, merged over the built-in ones (`types/mod.nu`).

## The clanker

`clanker.nu` holds the clanker's commands, including `clanker start`, `clanker wait`, `clanker answer`, `clanker thread` and `clanker reload`. `clanker wait` follows the store from a cursor in `local/cursor-<port>`. It returns each `n3.request` and `n3.answer` after it, or the next to come, with their threads. `clanker wait <frame>` first moves the cursor to the last event the clanker has a card on, so one it did nothing about comes again.

Machine-specific files stay in `local/`, which git ignores. That folder holds `local/README.md`, `local/memories.md`, host scripts and server logs. A host script can put its own pills in the top bar, beside the connection's dot, by appending to the store's `n3.local-bar` topic with `--ttl last:1 --meta {pills: [{text, title}]}`; the bar shows the newest frame's pills, and an open page takes a new one at once.

The clanker answers tasks with `POST /respond/<task>` and updates existing cards with `POST /cards/<id>`. It manages documents, stacks, tags and task links through these routes.

| route | body or query |
|---|---|
| `POST /clips` | `{text, type?, stack?, source?}` |
| `POST /clips/<id>` | `{clip_text, source?, quiet?}` |
| `POST /stacks` | `{name, clips, task?}` |
| `POST /stacks/<id>` | `{name?, clips?}` |
| `POST /tasks/<id>` | `{stack}` or `{stack, out: true}` |
| `POST /tag` | `{target, tag, on?}` |
| `POST /render` | `{clip, render}` |
| `POST /pulls` | `{repo, folder?, number?, thread?, try?, note?, scheduled?}` |
| `GET /clips.json` | `?only=<ids>` |
| `GET /stacks.json` | |

Passing `quiet: true` on `POST /clips/<id>` lets the clanker edit a document without filing a new task in that document's stacks.

## Design catalog

`/design` shows every component of the board, drawn from synthetic frames in `design.nu` with no real store data. Those frames run through `fold.nu` and the live rendering code, so `/design` cannot drift from the live board. Every part of the board is composed from the components shown there.

## Contract tests

`contract.json` lists what the board promises the person, one entry per promise. `tests/contract.py` checks every promise against a throwaway n3 on a fresh store: those that need a page in WebKit, and the rest in Nushell (`tests/checks.nu`). It also checks that the board renders and streams `/sse` from a copy of the real store.

Running the suite needs a Python installation with Playwright and its WebKit browser (`N3_PYTHON`). Run the contract tests before each commit.

```
nu -c "use clanker.nu; clanker contract"
```

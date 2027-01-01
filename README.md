# n3

n3 is a local web board you share with an AI clanker running on the same machine. You send requests from the browser. The clanker answers each request in its own column of cards.

Each card in a thread shows where that task stands. An in-flight card lists steps the clanker ticks off while it works. An ask card presents choices with a reply box for decisions only you can make. A snoozed card marks work waiting on something outside the board. Finished work ends on a done card.

A thread is a stack of cards. You also share stacks of documents, in Markdown or HTML, which you read and edit in place. Focusing a stack shows only that stack with the threads linked to it. Editing a document files a task containing your diff so the clanker sees what changed.

Press `N` to open the New box and start a thread. You can attach pasted images, or a take from the record button: the whole screen, with every key and pointer move logged beside it. Open a thread's `Cmd+U` menu to answer an ask or send a follow-up. That menu also adds threads to stacks or removes them. `J` and `K` step through cards in a column. Press `/` to search threads by card text. Press `C` to clear a thread into the cleared filter. Tagging filters the board to matching threads. Stashing hides a thread until you bring it back. A stash can also wait for a time or for another task to finish. Anything new in a stashed or cleared thread or stack brings it back: a request, a follow-up, an answer, a card from the clanker, a new document or an edit.

## Getting started

Starting n3 takes a terminal and one command. In a terminal, go to this repository and start your LLM harness with `CLANKER.md` as its role:

```
cd n3
<your harness> "@CLANKER.md play the role of clanker"
```

`clanker start` downloads what the board needs that the machine lacks, each from its GitHub release: http-nu, the terminal plugin, nu-plugin-server and the diagram drawer. [A new machine](CLANKER.md#a-new-machine) in `CLANKER.md` says how the clanker gets one with no release for the machine. The clanker starts the board and gives you its address.

Then the clanker relaunches itself in a terminal of its own on the board with `clanker relaunch`. nu-plugin-server keeps that terminal running when the board reloads, so the clanker keeps running too. The terminal you started it in can close.

Open the address the clanker gave you. A new board starts with one stack, Getting started, which says how to ask the clanker for something. The clanker runs in the board's last column, at the right end of the row. Press `L` until you reach it, then click it to type there, as when the clanker's harness asks you something.

Press `Cmd+U`, type what you want, and press `Enter`. The clanker answers in a new column, first with a card saying what it is doing, then with its answer.

## Running n3

n3 requires [http-nu](https://github.com/cablehead/http-nu) 0.18.4 or later, which bundles Nushell and the [xs](https://github.com/cablehead/xs) event store. Deno is optional for Web Push notifications. Rust builds the diagram drawer and nu-plugin-server from source, where their releases have no file for the machine.

Start the board from this directory, then open `https://127.0.0.1:3093`.

```
http-nu --datastar-rocket --services --tls cert.pem --store ./store 127.0.0.1:3093 serve.nu
```

`cert.pem` holds a TLS certificate for `127.0.0.1` and its private key. Leave out `--tls cert.pem` to serve plain HTTP, which browsers also treat as secure on `127.0.0.1`. Keep `--services` so the background actors run. `N3_EMPTY=1` starts a new store without the Getting started stack.

You can also start n3 in the background with `clanker.nu`.

```
nu -c "use clanker.nu; clanker start"
```

`clanker start` uses `~/.config/n3/combined.pem` (or `N3_TLS`) when that file exists. It serves plain HTTP when no certificate file exists. It waits until the board answers and prints the URL.

An LLM harness running as the clanker follows [CLANKER.md](CLANKER.md). It waits for incoming events with `nu -c "use clanker.nu; clanker wait"`. It posts replies with `clanker answer`.

### Search by meaning

Search finds the threads and stacks with the words you type. With `n3-vec` it also finds those that mean nearly the same, and puts one found both ways first. `n3-vec` reads the board's text with an embedding model on this host, and nothing leaves it. To set it up:

1. Build it: `cargo build --release --manifest-path tools/n3-vec/Cargo.toml`, then link `tools/n3-vec/target/release/n3-vec` as `local/n3-vec`, or name it with `N3_VEC`.
2. Put a BERT model's `config.json`, `tokenizer.json` and `model.safetensors`, such as those of [bge-base-en-v1.5](https://huggingface.co/BAAI/bge-base-en-v1.5), in `local/vec-model`, or name their folder with `N3_VEC_MODEL`.
3. Run `clanker reload`.

The first run reads the whole board, which takes minutes, and search goes by words alone until it has. After that it reads only what changed. Without `n3-vec`, search always goes by words.

### Terminal

A diff on the board shows its code in colour, with the words that changed marked, where the board has [nu_plugin_diff](https://github.com/cablehead/nu_plugin_diff): `clanker fetch nu_plugin_diff` downloads its release as `local/nu_plugin_diff`, or build it as its README says and link it there, or name it with `N3_DIFF`. Without it, or with one from before v0.3.0, a diff is coloured by line only.

The board has two terminals. Ctrl and the backquote key slide yours down over the board, for your own commands, and slide it away. The clanker's is the last column of the row, and Clanker at the top of every page on an iPhone opens it. Both need [nu_plugin_ghostty](https://github.com/cablehead/nu_plugin_ghostty): `clanker fetch nu_plugin_ghostty` downloads its release as `local/nu_plugin_ghostty`, or build it as its README says and link it there, or name it with `N3_GHOSTTY`. Without it the board has no terminal. With one from before v0.3.0, which opens none by name, the board has none either, and its last column says how to get the newer one.

With [nu-plugin-server](https://github.com/cablehead/nu-plugin-server), `clanker start` loads the plugin through it, so both terminals and what runs in them outlive a reload of the board. `clanker start` finds it as `local/nu-plugin-server`, where `clanker fetch nu-plugin-server` downloads its release, on the PATH, in `~/.cargo/bin`, or named by `N3_PLUGIN_SERVER`. To build it instead, with Rust 1.97.1 or later:

```
cargo install --locked --git https://github.com/cablehead/nu-plugin-server nu-plugin-server
```

### Remote eval

Started with `N3_EVAL=1`, n3 runs the Nushell posted to `/eval` and answers with its value, so it can be the only server on a machine that is reached over a private network. `POST /eval` takes the script as its body. `POST /eval?c=<script>` takes the script in the address and hands it the body as its input, so a file's content arrives without being escaped into a script.

```
N3_EVAL=1 nu -c "use clanker.nu; clanker start"
curl -X POST https://127.0.0.1:3093/eval --data-binary '40 + 2'
curl -X POST 'https://127.0.0.1:3093/eval?c=save%20-f%20/tmp/note.txt' --data-binary @note.txt
```

The script runs with the board's own rights, so anyone who can reach the port can run anything as the board's user. Turn it on only where reaching the port already means that much trust. Without `N3_EVAL=1`, `/eval` answers 404.

### Screen recording

The record button runs `N3Rec.app`, a small macOS recorder whose Swift source lives in `tools/n3-rec`. Each take records the main display at its full size and up to 60 frames a second, as HEVC, into `takes/<when>/screen.mp4`. Every key, pointer move, click and scroll goes into `takes/<when>/events.jsonl`, timed from the first frame. macOS asks you to allow the recorder Screen Recording and Input Monitoring the first time it runs.

Build it once on each Mac with Xcode's command line tools. Set `N3_SIGN` to a code signing identity so the permissions you grant survive a rebuild.

```
N3_SIGN="Apple Development: <you>" tools/n3-rec/build.sh
```

### Diagrams

n3 renders Mermaid diagrams inside cards on the server through `n3-mermaid`: flowcharts, sequence diagrams, pie and bar charts and Gantt charts as SVG, and treemaps as HTML. Its Rust source lives in `tools/n3-mermaid` and uses [merman](https://crates.io/crates/merman). n3 runs without it by showing each diagram as its source text.

A treemap box named as a Markdown link, `"[peer.rs](/12/34)": 222`, links to that place on the board: a pull request's stack links each file's box to that file's diff.

`clanker fetch n3-mermaid` downloads its release as `bin/n3-mermaid`. A tag `n3-mermaid-v<version>` builds that release (`.github/workflows/n3-mermaid.yml`), so a change to `tools/n3-mermaid` needs a new tag, and its sums in `releases.json`. To build it instead, with Rust 1.95 or later:

```
cd tools/n3-mermaid && cargo build --release && mkdir -p ../../bin && cp target/release/n3-mermaid ../../bin/
```

### Releases

`releases.json` names what `clanker fetch` downloads for each program: its GitHub repository and tag, its file for each system, and that file's sha256. `clanker fetch` deletes a download whose sha256 isn't the one kept there. Each program's release workflow attaches a `.sha256` file beside each binary: after a new release, copy its tag and sums into `releases.json`. A program with no sum for a system is never downloaded there. `N3_RELEASES` names another such file.

### Notifications

The bell in the top bar turns on Web Push for your current browser. Notifications arrive when a task asks you something or finishes, even with no n3 page open. n3 runs without Deno, with nothing pushed.

Generate n3's push keys once into `vapid.json`, which stays out of git.

```
deno run -A tools/push/keys.ts
```

Start n3 with `--services`, as above, so the notify actor runs.

## How it works

The store, the routes and the code call a document a clip, its older name, so stored frames and old links keep working.

Every action by you or the clanker appends an event frame to the `xs` store. `serve.nu` handles HTTP routes and renders HTML from `templates/`. `fold.nu` folds store frames from oldest to newest into the current board state. `view.nu` shapes that board state into what `templates/` expects. `columns.nu` renders each thread or stack column with its HTML and metadata for filtering and ordering.

### Actors

Background actors in `actors/` run when http-nu starts with `--services`.

Four of them are a pipeline, each doing one job:

- `actors/columns.nu` draws. It keeps what each column was drawn from: its cards, documents and stacks. After each event it finds which of those changed, and redraws only the cards that changed in the columns drawn from them, in an in-memory SQLite table named `n3_cols`. It then appends a short-lived `n3.cols` frame naming those columns and cards.
- `actors/search.nu` follows those frames, and indexes the columns they name for search.
- `actors/colours.nu` follows them too. It colours each diff on the board once, keeps its rows in the store, and announces the cards it is in, so an open page draws them again.
- `actors/keep.nu` follows the events, keeps the folded board for the routes, and saves a snapshot the next start begins from.

Board pages read their columns from `n3_cols`. The `/sse` stream follows the `n3.cols` frames too, and sends each open page only the changed columns, or only their changed cards, over Datastar. So neither the page nor `/sse` folds the whole store itself, and a page never waits for search or the snapshot.

`actors/stash.nu` watches stashes with an `until` timestamp (in milliseconds) or an `after` task ID. The actor appends a frame taking the stash off with `why` once the time arrives or the watched task finishes.

`actors/notify.nu` loads browser subscriptions (`n3.push.subscribe`) from the store. It sends a Web Push through `tools/push/send.ts` with Deno whenever the clanker posts an ask or done card after startup. It records each send as an `n3notify.out` frame.

### Services

`services/pulls.nu` keeps a stack for each pull request the board follows. Its work is slow, so it is a service and holds no actor up. It asks GitHub about all the open ones in one question a minute, through `gh`, and appends an `n3.pr.changed` frame when the answer differs from the last. Each such frame draws the stack again, with the diffs made from this machine's clone of the repository by nu_plugin_diff. A merged or closed one isn't asked about again. Where something is missing (`gh`, its sign-in, the clone or the plugin), the stack's status says so.

### Store frames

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

### Document types

A document is its text and its type. A type is a folder under `types/` holding its renders, and each render is a file holding one Nushell closure that takes the document and returns its HTML. Markdown and html are the built-in types, each with a `default` render and a `source` render that shows the text as written.

```
types/
  markdown/  default.nu  source.nu
  html/      default.nu  source.nu
  files/     default.nu
```

A document of type files draws the stack it is in: its file diffs as a treemap, sized by lines changed, with a switch between the files still to view and all of them. Each pull request's stack has one (Services, above).

A document is drawn with the render it names, set by an `n3.render` frame (`POST /render`), so every view of it follows one change. A document that names none is drawn with the render the place drawing it asks for, and otherwise with `default`. A name its type lacks draws `default` too. A host keeps its own types in `local/types/mod.nu`, whose `local-types` returns a record of renders by type, merged over the built-in ones (`types/mod.nu`).

### The clanker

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

### Design catalog

`/design` shows every component of the board, drawn from synthetic frames in `design.nu` with no real store data. Those frames run through `fold.nu` and the live rendering code, so `/design` cannot drift from the live board. Every part of the board is composed from the components shown there.

### Contract tests

`contract.json` lists what the board promises the person, one entry per promise. `tests/contract.py` checks every promise against a throwaway n3 on a fresh store: those that need a page in WebKit, and the rest in Nushell (`tests/checks.nu`). It also checks that the board renders and streams `/sse` from a copy of the real store.

Running the suite needs a Python installation with Playwright and its WebKit browser (`N3_PYTHON`). Run the contract tests before each commit.

```
nu -c "use clanker.nu; clanker contract"
```

## License

n3 is MIT licensed (`LICENSE`). `www/stellar.css` is generated by [Stellar CSS](https://data-star.dev/pro), part of Star Federation's Datastar Pro, and is vendored here with Star Federation's permission. `www/media-chrome.js` is [Media Chrome](https://github.com/muxinc/media-chrome) by Mux, MIT licensed, vendored with its license at the top of the file.

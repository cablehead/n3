# Running n3

n3 requires [http-nu](https://github.com/cablehead/http-nu) 0.19.1 or later, which bundles Nushell and the [xs](https://github.com/cablehead/xs) event store. Deno is optional for Web Push notifications. Rust builds the diagram drawer and nu-plugin-server from source, where their releases have no file for the machine.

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

An LLM harness running as the clanker follows [CLANKER.md](../CLANKER.md). It waits for incoming events with `nu -c "use clanker.nu; clanker wait"`. It posts replies with `clanker answer`.

## The clanker's terminal

Once the board runs, the clanker starts itself again in a terminal of its own there, with `clanker relaunch`. It is the board's last column: press `L` until you reach it, and click it to type, as when its harness asks you something. nu-plugin-server keeps that terminal running when the board reloads, so the clanker keeps running too.

## Search by meaning

Search finds the threads and stacks with the words you type. With `n3-vec` it also finds those that mean nearly the same, and puts one found both ways first. `n3-vec` reads the board's text with an embedding model on this host, and nothing leaves it. To set it up, run `clanker fetch n3-vec vec-model`, then `clanker reload`. That downloads the program as `local/n3-vec`, and as `local/vec-model` a 158 MB model: LightOn's [DenseOn](https://huggingface.co/lightonai/DenseOn), under Apache 2.0, with each weight in one byte. On a Mac it runs on the graphics chip, and elsewhere on the processor.

To build the program instead, run `cargo build --release --manifest-path tools/n3-vec/Cargo.toml`, and link `tools/n3-vec/target/release/n3-vec` as `local/n3-vec`, or name it with `N3_VEC`.

Another ModernBERT model works too, if its first token stands for the text. Put its `config.json`, `tokenizer.json` and `model.safetensors` in a folder, and run `cargo run --release --manifest-path tools/n3-vec/Cargo.toml --example convert <folder>`, which writes `model.gguf` there. Then add four fields to `config.json`: `name`, `cutoff`, the score below which a passage isn't shown, such as 0.25, and `ask` and `text`, the words the model's authors put before a search and before a text, such as `query: ` and `document: `. Name the folder with `N3_VEC_MODEL`.

The first run reads the whole board, which takes minutes, and search goes by words alone until it has. After that it reads only what changed. Without `n3-vec`, search always goes by words.

## Terminal

A diff on the board shows its code in colour, with the words that changed marked, where the board has [nu_plugin_diff](https://github.com/cablehead/nu_plugin_diff): `clanker fetch nu_plugin_diff` downloads its release as `local/nu_plugin_diff`, or build it as its README says and link it there, or name it with `N3_DIFF`. Without it, or with one from before v0.3.0, a diff is coloured by line only.

The board has two terminals. Ctrl and the backquote key slide yours down over the board, for your own commands, and slide it away. The clanker's is the last column of the row, and Clanker at the top of every page on an iPhone opens it. Both need [nu_plugin_ghostty](https://github.com/cablehead/nu_plugin_ghostty): `clanker fetch nu_plugin_ghostty` downloads its release as `local/nu_plugin_ghostty`, or build it as its README says and link it there, or name it with `N3_GHOSTTY`. Without it the board has no terminal. With one from before v0.3.0, which opens none by name, the board has none either, and its last column says how to get the newer one.

With [nu-plugin-server](https://github.com/cablehead/nu-plugin-server), `clanker start` loads the plugin through it, so both terminals and what runs in them outlive a reload of the board. `clanker start` finds it as `local/nu-plugin-server`, where `clanker fetch nu-plugin-server` downloads its release, on the PATH, in `~/.cargo/bin`, or named by `N3_PLUGIN_SERVER`. To build it instead, with Rust 1.97.1 or later:

```
cargo install --locked --git https://github.com/cablehead/nu-plugin-server nu-plugin-server
```

## Remote eval

Started with `N3_EVAL=1`, n3 runs the Nushell posted to `/eval` and answers with its value, so it can be the only server on a machine that is reached over a private network. `POST /eval` takes the script as its body. `POST /eval?c=<script>` takes the script in the address and hands it the body as its input, so a file's content arrives without being escaped into a script.

```
N3_EVAL=1 nu -c "use clanker.nu; clanker start"
curl -X POST https://127.0.0.1:3093/eval --data-binary '40 + 2'
curl -X POST 'https://127.0.0.1:3093/eval?c=save%20-f%20/tmp/note.txt' --data-binary @note.txt
```

The script runs with the board's own rights, so anyone who can reach the port can run anything as the board's user. Turn it on only where reaching the port already means that much trust. Without `N3_EVAL=1`, `/eval` answers 404.

## Screen recording

The record button runs `N3Rec.app`, a small macOS recorder whose Swift source lives in `tools/n3-rec`. Each take records the main display at its full size and up to 60 frames a second, as HEVC, into `takes/<when>/screen.mp4`. Every key, pointer move, click and scroll goes into `takes/<when>/events.jsonl`, timed from the first frame. macOS asks you to allow the recorder Screen Recording and Input Monitoring the first time it runs.

Build it once on each Mac with Xcode's command line tools. Set `N3_SIGN` to a code signing identity so the permissions you grant survive a rebuild.

```
N3_SIGN="Apple Development: <you>" tools/n3-rec/build.sh
```

## Diagrams

n3 renders Mermaid diagrams inside cards on the server through `n3-mermaid`: flowcharts, sequence diagrams, pie and bar charts and Gantt charts as SVG, and treemaps as HTML. Its Rust source lives in `tools/n3-mermaid` and uses [merman](https://crates.io/crates/merman). n3 runs without it by showing each diagram as its source text.

A treemap box named as a Markdown link, `"[peer.rs](/12/34)": 222`, links to that place on the board: a pull request's stack links each file's box to that file's diff.

`clanker fetch n3-mermaid` downloads its release as `bin/n3-mermaid`. A tag `n3-mermaid-v<version>` builds that release (`.github/workflows/n3-mermaid.yml`), so a change to `tools/n3-mermaid` needs a new tag, and its sums in `releases.json`. To build it instead, with Rust 1.95 or later:

```
cd tools/n3-mermaid && cargo build --release && mkdir -p ../../bin && cp target/release/n3-mermaid ../../bin/
```

## Releases

`releases.json` names what `clanker fetch` downloads for each program: its GitHub repository and tag, its file for each system, and that file's sha256. `clanker fetch` deletes a download whose sha256 isn't the one kept there. Each program's release workflow attaches a `.sha256` file beside each binary: after a new release, copy its tag and sums into `releases.json`. A program with no sum for a system is never downloaded there. `N3_RELEASES` names another such file.

## Notifications

The bell in the top bar turns on Web Push for your current browser. Notifications arrive when a task asks you something or finishes, even with no n3 page open. n3 runs without Deno, with nothing pushed.

Generate n3's push keys once into `vapid.json`, which stays out of git.

```
deno run -A tools/push/keys.ts
```

Start n3 with `--services`, as above, so the notify actor runs.

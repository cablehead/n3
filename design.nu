# /design: every component of the board, each drawn from a made-up board (n3
# #635). A story is a list of frames, folded by fold.nu's own step into a
# board that serve.nu draws with the same code as the live page, so a story
# can't drift from the board. A new component is added here first, as a
# catalog entry and its stories.

use fold.nu
use view.nu
use terminal.nu
use types

const HERE = path self .
const START = path self templates/getting-started.md

# /design shows each lint the card check runs (clanker.nu, n3 #1294) as its
# comment and its def, read from the file, so it shows the code that runs
# today.
def lint-code [kind: string]: nothing -> string {
  let src = open --raw ($HERE | path join clanker.nu)
  let at = $src | str index-of $"\ndef lint-($kind) "
  if $at < 0 { return "" }
  let before = $src | str substring 0..<$at | lines | reverse | take while {|l| $l | str starts-with "#" } | reverse
  let body = $src | str substring ($at + 1).. | split row "\n}\n" | first
  let code = $before | append $"($body)\n}" | str join "\n"
  $"<figure class=\"lint\"><figcaption>its lint, run by the card check</figcaption><pre><code>($code | view esc-html)</code></pre></figure>"
}

const CLEAR_CONTROLS = '<div class="clear-demo bar"><span class="conn" id="demo-conn" data-state="live"><span class="dot"></span><span class="word">live</span></span><button type="button" class="act" id="demo-clear">clear the middle column</button><label><input type="checkbox" id="demo-down"> live stream down</label><button type="button" class="act" id="demo-reset">reset</button></div><script>(() => {
  const cols = () => [...document.querySelectorAll(".clear-demo ~ #niri-cols > .niri-col")];
  const conn = document.getElementById("demo-conn"), down = document.getElementById("demo-down");
  down.addEventListener("change", () => { conn.dataset.state = down.checked ? "slow" : "live"; conn.querySelector(".word").textContent = down.checked ? "stream stuck" : "live"; });
  const note = () => document.getElementById("demo-note");
  // The column you are on: the middle one, or the one that takes its place.
  // The footer lines up under it and names its place in the row.
  const foot = () => {
    const cs = cols().filter((x) => !x.classList.contains("gone")), c = cs[1] || cs.at(-1), p = document.getElementById("demo-place"), a = document.createElement("a");
    cols().forEach((x) => x.classList.toggle("here", x === c));
    if (!p || !c) return;
    a.href = "#"; a.textContent = "#" + c.dataset.thread;
    p.replaceChildren(`${cs.indexOf(c) + 1} of ${cs.length} `, a);
  };
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", foot); else foot();
  // While the column you are on glides into place, the footer waits where it
  // is going, as an anchor does not follow a glide, as on the board.
  const hold = (x, r, a) => {
    const h = note().parentElement, d = getComputedStyle(x);
    if (!x.classList.contains("here")) return;
    h.style.left = `${r.left + parseFloat(d.paddingLeft)}px`; h.style.right = `${document.documentElement.clientWidth - r.right + parseFloat(d.paddingRight)}px`;
    const free = () => { h.style.left = h.style.right = ""; };
    a.finished.then(free, free);
  };
  // The answer from the server, as the board draws it (n3 #4990): the column goes,
  // the next glides into its place, and the faded one slides under the one
  // before it in step with it.
  let waiting = null;
  const answer = (c) => {
    if (!c.isConnected || !c.classList.contains("clearing")) return;
    waiting = null;
    const row = c.parentNode, r = row.getBoundingClientRect(), left = (x) => x.getBoundingClientRect().left;
    const before = new Map(cols().map((x) => [x, left(x)])), was = before.get(c), op = +getComputedStyle(c).opacity;
    c.remove(); c.classList.remove("here"); foot();
    const now = new Map(cols().map((x) => [x, left(x)]));
    let dx = 0;
    for (const [x, l] of now) { const d = before.get(x) - l; if (Math.abs(d) > 1) hold(x, x.getBoundingClientRect(), x.animate([{transform: `translateX(${d}px)`}, {transform: "none"}], {duration: 320, easing: "ease-out"})); if (Math.abs(l - was) < 2) dx = d; }
    c.classList.add("gone"); c.style.left = `${was - r.left - row.clientLeft + row.scrollLeft}px`; row.append(c);
    if (dx) c.animate([{transform: "none"}, {transform: `translateX(${-dx}px)`}], {duration: 320, easing: "ease-out"});
    c.animate(dx ? [{opacity: op}, {opacity: op, offset: 0.6}, {opacity: 0}] : [{opacity: op}, {opacity: 0}], {duration: 320}).finished.then(() => { c.remove(); c.classList.remove("gone"); c.style.left = ""; });
  };
  down.addEventListener("change", () => { if (!down.checked && waiting) answer(waiting); });
  document.getElementById("demo-clear").addEventListener("click", () => {
    const c = cols()[1]; if (!c || c.classList.contains("clearing")) return;
    const row = c.parentNode, next = c.nextSibling, a = document.createElement("a"), undo = document.createElement("button");
    c.classList.add("clearing"); waiting = c;
    if (!down.checked) setTimeout(() => answer(c), 300);
    // The footer says at once what was cleared, with Undo beside Actions,
    // under the column as it fades, as the board does (n3 #5437).
    const what = document.createElement("span");
    a.href = "#"; a.textContent = "#" + c.dataset.thread;
    what.className = "what"; what.append("Cleared ", a, ".");
    undo.type = "button"; undo.className = "act"; undo.textContent = "Undo";
    undo.addEventListener("click", () => { note().hidden = true; c.classList.remove("clearing"); waiting = null; if (!c.isConnected) row.insertBefore(c, next); foot(); });
    note().replaceChildren(what, undo); note().hidden = false;
  });
  document.getElementById("demo-reset").addEventListener("click", () => location.reload());
})();</script>'

# The footer under the Clear story's columns: under the column you're on,
# where you are, and Actions, with Undo waiting between them, hidden, until a
# Clear (n3 #2873, #5437).
const CLEAR_FOOT = '<div class="bar board-foot"><div class="nf-here"><span class="nf-place" id="demo-place"></span><div class="undo-note" id="demo-note" hidden></div><button type="button" class="act nf-menu">Actions <kbd>⌘</kbd><kbd>U</kbd></button></div></div>'

# The footer under a story's one column, as the board draws it under the
# column you're on: the column's place in the row and its status, then what
# the footer holds just now, then Actions (n3 #5437).
const FOOT_REST = '<button type="button" class="act nf-menu">Actions <kbd>⌘</kbd><kbd>U</kbd></button></div></div><script>(() => {
  const s = document.currentScript.closest(".story"), c = s.querySelector(".niri-col"), p = s.querySelector(".nf-place"), a = document.createElement("a");
  c.classList.add("here");
  // Under a double-width column, as D makes it on the board, with narrower
  // columns so the two widths fit the page.
  if (s.querySelector(".board-foot[data-wide]")) { s.style.setProperty("--col", "22rem"); c.style.gridColumn = "span 2"; }
  const said = {needs: "needs you", finished: "finished", moving: "moving", snoozed: "snoozed"};
  a.href = "#"; a.textContent = "#" + c.dataset.thread;
  p.append("1 of 1 ", a, said[c.dataset.lane] ? ", " + said[c.dataset.lane] : "");
})();</script>'
def foot-bar [middle: string = "", --wide]: nothing -> string { '<div class="bar board-foot"' + (if $wide { ' data-wide' } else { '' }) + '><div class="nf-here"><span class="nf-place"></span>' + $middle + $FOOT_REST }

const MD_SAMPLE = "## A heading

**A card leads with what changes for you, in bold.** Then sentences, with *emphasis*, [a link](https://github.com/cablehead/n3), and inline `code` for a flag or a file.

### A smaller heading

- A list item.
- A list item with **a bold lead-in**, then the rest of the sentence.

1. First, the step.
2. Then the next.

> A quote: someone's words, word for word.

![A screen recording](/static/design-take/screen.mp4)

| port | serves |
|---|---|
| 3093 | the board |
| 3094 | a test copy |

```
nu -c \"use clanker.nu; clanker start\"
```

```js
// a far jump: cut to three columns short, then slide
const w = col.offsetWidth, far = Math.abs(d) > 3 * w;
if (far) row.scrollBy({left: d - Math.sign(d) * 3 * w, behavior: 'instant'});
col.scrollIntoView({inline: 'center', behavior: 'smooth'});
```

```mermaid
flowchart LR
  Y[\"you\"] -->|\"a request\"| B[\"the board\"]
  E[\"the clanker\"] -->|\"its cards\"| B
```"

const CHESS_SAMPLE = "The Scotch, after 4.Nxd4, and the French Advance, after 3.e5:

```chess
r1bqkbnr/pppp1ppp/2n5/8/3NP3/8/PPP2PPP/RNBQKB1R b KQkq - 0 4
After 1.e4 e5 2.Nf3 Nc6 3.d4 exd4 4.Nxd4
```

```chess
rnbqkbnr/ppp2ppp/4p3/3pP3/3P4/8/PPP2PPP/RNBQKBNR b KQkq - 0 3
After 1.e4 e6 2.d4 d5 3.e5
```"

const CHESS_GAME = "The Scotch, move by move:

```chess
1.e4 e5 2.Nf3 Nc6 3.d4 exd4 4.Nxd4
```"

const CHESS_NOTES = "Petrov's Defence, with a comment on each move that mattered:

```chess
1.e4 e5 2.Nf3 Nf6 {Petrov's Defence: Black answers the attack on e5 with one on e4.} 3.Nc3 d5 {A rare reply between club players, about 1 game in 20.} 4.exd5 Nxd5
```

| move | why |
|---|---|
| [2...Nf6](#2...Nf6) | the opening |
| [3...d5](#3...d5) | out of book |"

# A story's link to a move clicked, the nth in its card, once chess.js has
# defined the game's element.
def chess-link [n: int]: nothing -> string {
  "<script>(() => { const s = document.currentScript.closest('.story'); customElements.whenDefined('chess-moves').then(() => s.querySelectorAll('a[data-move-ply]')[N].click()); })();</script>" | str replace "N" ($n | into string)
}

# A story's game stepped to position i once chess.js has defined its element.
def chess-at [i: int]: nothing -> string {
  "<script>(() => { const s = document.currentScript.closest('.story'); customElements.whenDefined('chess-moves').then(() => s.querySelector('chess-moves').show(I)); })();</script>" | str replace "I" ($i | into string)
}

export const CATALOG = [
  {slug: "moving" title: "moving" desc: "a task the clanker is working on: your request, then its in-flight card ticking off steps."}
  {slug: "ask" title: "ask" desc: "a decision only you can make: its choices, the recommended one first; and once picked, your pick."}
  {slug: "finished" title: "finished" desc: "a task with nothing left: the answer, and the task's follow up, clear and sleep; or settled, each tangent closed or open in a linked thread."}
  {slug: "snoozed" title: "snoozed" desc: "a task waiting on something outside (CI, a release, a time), quiet until it moves."}
  {slug: "stashed" title: "stashed" desc: "a thread or a stack put away until something ends it: a time (Sleep), or another thread finishing; its column says which."}
  {slug: "markdown" title: "markdown" desc: "everything a card can say: headings, lists, links, code, a table, a quote, a diagram, a chess position, and a game you step through, with comments on its moves and links to them; a click on a table's header sorts it."}
  {slug: "pr-card" title: "pr card" desc: "a pull request's stack: its status document, with one badge for its state and its lines added and removed, then a table of its lines added and removed by area, each area a link to its first file's diff, then each file's diff, which you mark viewed, and open or collapse."}
  {slug: "stack" title: "stack" desc: "a stack: a column of documents, each edited in place, with its tags."}
  {slug: "types" title: "document types" desc: "a document is its text and its type. A type is a folder of renders under types/, each a closure from the document to its HTML. A document is drawn by the render it names (POST /render), and otherwise by its type's default. A host's own types, in local/types/, show here too. Each story is named for its type and render."}
  {slug: "clear" title: "clear" desc: "Clear on a column: it fades at once, then the server's update removes it and the next column glides into its place. With the live stream down, no update comes, and it pulses where it stood. The footer under the column you're on says what was cleared, with Undo beside Actions, for five seconds."}
  {slug: "footer" title: "footer" desc: "the bar under the board's columns, and in it, under the column you're on and lined up with its cards: where you are at the left, as the column's place in the row and its status; Actions and its keys at the right; and beside Actions, what you can do just now, such as Undo after a Clear. They move with the column as the row slides."}
  {slug: "far" title: "far column" desc: "a column more than 5 columns from the middle of your screen: it keeps its place in the row, empty, and the stream fills it in once you move or scroll near it. The documents of a stack of more than 24 do the same as you scroll its column, each empty at a guess of its height until it has been drawn."}
  {slug: "annotate" title: "annotate" desc: "your marked-up copy of a card or a document, sent to the clanker as what changed; the card or document stays as it was. In a thread it is a follow-up. In a stack it starts a thread about the document, which stands above your marks."}
  {slug: "clip-edit" title: "document edit" desc: "editing a document in place, in an editor with Vim's keys on the board, and your edit, filed as a task in the document's stack, with what changed. Annotate opens a thread's card in the same editor. The iPhone's is a plain text box."}
  {slug: "in-a-document" title: "in a stack" desc: "a thread that belongs to a stack, and carries tags: links to each."}
  {slug: "fork" title: "fork" desc: "a fork starts with a copy of the list it came from, up to the card or document picked. A thread's fork is a new thread, and what is written in it comes after. A stack's fork is a new stack, holding the same documents."}
  {slug: "about" title: "about" desc: "a thread about a document or a stack, from Follow up or Annotate: it starts with the thing itself, not a copy, so an edit shows there. A stack shows as one card, with its name and how many documents it holds. Your question says which version of the document you were looking at."}
  {slug: "fold" title: "fold" desc: "a thread of four turns or more, folded: every turn before the latest two is held in one document in the thread's list, which the clanker rewrites as it answers each turn, and the column draws it above those two turns' cards. A line above it says what it folded, and its button shows those cards in its place, each as it was sent, and back. You edit the fold in place, and your edit reaches the clanker as a follow-up in the thread. On the Penstar, the fold is the thread's first page. The board's Actions menu answers an ask only while it is the column's last card, so your words on a thread with an older ask nobody answered follow up at its end."}
  {slug: "attachments" title: "attachments" desc: "pictures and files in a card: a picture drawn, which a tap opens to fill the window, and a file as a plate to download."}
  {slug: "send-box" title: "send box" desc: "the box you write in: a new request, a follow-up, a note on an ask."}
  {slug: "phone-home" title: "phone home" desc: "what an iPhone opens to: a search over threads and stacks, then the threads and stacks you pinned, then every other open thread and stack in one list, the newest change first. Each is a row: its name, the first words of its newest card or document, where it stands and when that changed, and, for a thread started on the Penstar, its cover at the right."}
  {slug: "phone-compose" title: "phone writing box" desc: "a box over the whole screen made for writing, on an iPhone: Close and Send on its top row, any pictures pasted under them, and the words filling the rest. New request, in the header of every page, opens one, which opens the thread it made once sent; Follow up, in a thread's Actions, opens one, which closes on the thread as it sends."}
  {slug: "phone-thread" title: "phone thread" desc: "one thread alone, as the iPhone page shows it: its name, its cards oldest first, and Actions kept at the bottom of the screen, which opens a sheet of what can be done to the thread; or one stack alone, its documents drawn as cards, as a link to a document in it opens it, with the same Actions under them."}
  {slug: "actions" title: "actions" desc: "every action on a thread or a stack, and on a card or document in it, from one list the server keeps for every device: the board's Actions menu, the iPhone's Actions sheet and the Penstar's Actions page draw the same rows, and post what is picked to the same address. A thread and a stack have the same actions, but for Take out of, which only a thread in a stack has. Move to, Add to and Tag list the rows to pick from, and Rename takes the new name."}
  {slug: "penstar-actions" title: "Penstar actions" desc: "Actions in the Penstar's top bar, on a thread or a stack, opening a page of big rows for the pen, from the list the server keeps for every device (actions): the thread's or stack's rows, then the rows of the card or document at the top of the page shown. Follow up, and Annotate or Edit, are left out, as the Penstar does those in ink on the page itself. A row that puts the stack away says it leaves the list. A row with rows to pick from opens a page of them, and Rename a box holding the name."}
  {slug: "penstar-covers" title: "Penstar covers" desc: "the Penstar's list of threads and stacks as covers, nine a page, the newest change first: a thread started in ink shows that page cropped to the ink, filed with it by Send, or cropped as the list draws when it was sent before Send filed one; a typed thread shows its name; a stack shows its name on a small pile of sheets; under each, its name and where it stands, or that it is a stack, and when it last changed."}
  {slug: "penstar-diagram" title: "Penstar diagram" desc: "a diagram in a card on the Penstar draws in the text column, its words small; a tap shows it alone over the page, as large as the page holds it, edge to edge, and a second tap or a turn of the page puts it back; a wide one, which a quarter turn draws at least a fifth bigger, turns clockwise over the whole screen instead, read with the Penstar turned to the left."}
  {slug: "penstar-pagebar" title: "Penstar page bar" desc: "across the foot of the Penstar's top bar, a segment for each page, the page shown filled; a tap on a segment jumps to its page. With too many pages for a segment each, the bar is one outline with the page shown marked in it. A page with one page draws no segments."}
  {slug: "penstar-headings" title: "Penstar headings" desc: "a stack on the Penstar in pages: each document after the first that opens with a heading, such as a part of the day in a plan, starts a new page with its heading at the top; a document that opens without one runs on after the document before, under a rule. A thread's cards run on as before."}
  {slug: "penstar-overview" title: "Penstar overview" desc: "a stack's first page on the Penstar: its name, then a card for each document, two across and four down, each its first line, as many of its words as the card holds, and the page it starts on; a document that is only a table shows the table's words. The four rows share what the name leaves of the page, so a long name keeps them on it. A tap on a card turns to that page. The documents start on the next page."}
  {slug: "penstar-choices" title: "Penstar choices" desc: "an ask on the Penstar: each choice a row big enough for the pen, and a tap sends it, as a tap on a choice does on the board and the iPhone; the one tapped turns black, and the others dashed, until the answered ask draws. Ink sent on the page still answers it in words. Once answered, every choice shows, the one picked checked, and under them the note sent with it, or the words sent instead of a choice."}
  {slug: "penstar-find" title: "Penstar find" desc: "Find in the top bar of the Penstar's list, beside New, opens a page with a box for words; sent, it lists each thread and stack holding them all, best first, as the board's and the iPhone's search finds them: a big row each, its name, the words around the ones found, and whether it is a thread or a stack, and a cleared or stashed one says so. A row opens it on its last page. Back goes back to the list."}
  {slug: "penstar-list-ink" title: "Penstar list ink" desc: "Fast ink on the Penstar's list: where Pai Sho offers it, the list's top bar has Fast ink beside New, and the pen marks up the page of the list shown, which Send files as a new request; while it's on, Send and Cancel stand in its place, and New leaves until the ink is sent or cancelled."}
  {slug: "stack-diff" title: "stack diff" desc: "two stacks compared, document by document: in a changed document, the words taken out struck through and the words put in marked; a document in only one of them shown whole, put in or taken out."}
  {slug: "tabs" title: "tabs" desc: "one tab per stack shown, with its open threads counted, then one per thread in no stack, by its name; the tab of the column you're in is marked on the board."}
  {slug: "filter" title: "filter" desc: "the top bar's filter: the tags the board shows, and those it hides."}
  {slug: "settings" title: "settings" desc: "settings: one card per section, each setting named on the left with its control on the right, two cards to a row when there's room."}
  {slug: "terminal" title: "terminal" desc: "the drop-down terminal, yours for your own commands: Ctrl and the backquote slide it over the top of the board, and away. It runs while it's away, and every page shows the same one."}
  {slug: "clanker-terminal" title: "clanker's terminal" desc: "the terminal the clanker runs in, apart from your drop-down: the board's last column, at the right end of the row beside the threads, shows it live. It is selected or focused: focused, it takes every key, to answer what the clanker's harness asks; selected, the board's keys work, and D doubles its width. L from the last thread selects it, and Enter or a click focuses it. It runs while nothing shows it, and every page shows the same one, at the size of the page that showed it last. On the iPhone, Clanker at the top of every page opens it as a page of its own, where a tap types into it."}
  {slug: "first-run" title: "first run" desc: "a new board starts with one real stack, Getting started, which says what the board is and how to ask the clanker for something. It is written once, when a board that never held anything starts, and doesn't come back once cleared. A board with nothing open says so, and Cmd and U there still sends a request."}
]

# A made-up board for the actions' stories: a finished thread, its title
# and a tag, in a stack of two documents; a thread being worked on; and a
# second stack.
def acts-board [b: int]: nothing -> list {
  [
    (req "Why does the tab strip jump when I press l?" 30)
    (resp ($b + 1) "**The strip scrolls the new tab into view before it has its width.** It now waits a frame, so the tab lands where it stays." 25)
    {topic: "n3.title" meta: {task: ($b + 1) name: "Tab strip jump"}}
    (req "Back up the photos to the NAS every night." 8)
    (resp ($b + 3) "Setting up the nightly backup." 6 --status in-flight --steps (step-list ["Mount the NAS" "Schedule the copy"] 1))
    {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nl opens a new tab; h goes back to the last one." at: (ago 20)}}
    {topic: "n3.clip" meta: {type: "Markdown" text: "## Tabs\n\nA tab waits a frame before it scrolls into view." at: (ago 18)}}
    {topic: "n3.stack" meta: {name: "Board keys" clips: [($b + 5) ($b + 6)] task: ($b + 1) at: (ago 18)}}
    {topic: "n3.clip" meta: {type: "Markdown" text: "## Dates\n\nDanish writes 1.234,5." at: (ago 40)}}
    {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 8)] at: (ago 40)}}
    {topic: "n3.tag" meta: {target: ($"($b + 1)") tag: ui on: true}}
    {topic: "n3.tag" meta: {target: ($"($b + 3)") tag: home on: true}}
  ]
}

# A terminal's rows as nu_plugin_ghostty draws them (one div, each run of
# colour an inline div naming the palette), and the first colours of that
# palette, which the page gets when it first opens a terminal.
const PALETTE = "--vt-palette-0: #1d1f21; --vt-palette-2: #b5bd68; --vt-palette-3: #f0c674; --vt-palette-4: #81a2be; --vt-palette-7: #c5c8c6;"
def vt [c: int, s: string]: nothing -> string { '<div style="display: inline;color: var(--vt-palette-C);">' | str replace C ($c | into string) | $in + $s + '</div>' }
const CURSOR = '<div style="display: inline;background-color: var(--vt-palette-7);"> </div>'
# The terminal as nu_plugin_ghostty's element, <ghostty-term>, draws it,
# with no script to fill it: its rows, the cursor, at {x y} in the rows,
# hollow or solid when the terminal is focused, and the line that says its
# program ended.
def term-el [rows: list<string>, --ended, --again: string = "Close the terminal and open it again to start a new one.", --cursor: any = null, --focused]: nothing -> string {
  let note = if $ended { $'<div class="ended-note">The program ended. ($again)</div>' } else { "" }
  let cur = if $cursor == null { "" } else { '<div class="cursor" style="top: calc(' + ($cursor.y | into string) + ' * 1lh); left: calc(' + ($cursor.x | into string) + ' * 1ch); inline-size: 1ch; block-size: 1lh;"></div>' }
  let cls = [(if $ended { "ended" }) (if $focused { "focused" })] | compact | str join " "
  $'<ghostty-term(if $cls == "" { "" } else { $' class="($cls)"' })><div class="scroll"><div class="win"><div style="white-space: pre;">($rows | str join "\n")</div></div>($cur)</div>($note)</ghostty-term>'
}

# The drop-down terminal.
def term-sample [--ended]: nothing -> string {
  let prompt = $"(vt 2 '~/notes')(vt 4 '>') "
  let rows = [
    $"($prompt)ls | first 3"
    "╭───┬──────────┬──────┬───────╮"
    "│ # │   name   │ type │ size  │"
    "├───┼──────────┼──────┼───────┤"
    "│ 0 │ ideas.md │ file │ 812 B │"
    "│ 1 │ plans    │ dir  │ 160 B │"
    "│ 2 │ todo.md  │ file │ 1.1 kB│"
    "╰───┴──────────┴──────┴───────╯"
    (if $ended { $"($prompt)exit" } else { $"($prompt)($CURSOR)" })
  ]
  $'<div class="term-story" style="($PALETTE)"><div class="term-drop open">(term-el $rows --ended=$ended)</div></div>'
}

# The clanker's terminal, the board's last column, its harness asking before
# it runs a command, or ended.
def clanker-sample [--ended]: nothing -> string {
  let rows = [
    $"(vt 2 '~/n3')(vt 4 '>') harness --resume"
    ""
    $" (vt 2 '●') Watching the board: clanker wait"
    $" (vt 2 '●') Setting up the nightly backup"
    ""
    $" (vt 3 'Run this command?')"
    "   rsync -a ~/Pictures/ nas:/backup/photos/"
    ""
    $" (vt 4 '>') 1. Yes"
    "   2. Yes, and don't ask again for rsync"
    "   3. No, and say what to do instead"
  ] | append (if $ended { [$"(vt 2 '~/n3')(vt 4 '>') "] } else { [] })
  terminal column (term-el $rows --ended=$ended --again "Click here to start a new one.") --style $PALETTE
}

# The clanker's terminal at its harness's input box, the cursor in it, as the
# column you're on: focused, or not.
def clanker-input [--focused]: nothing -> string {
  let rule = "─" | fill -c "─" -w 44
  let rows = [
    $"(vt 2 '~/n3')(vt 4 '>') harness --resume"
    ""
    $" (vt 2 '●') Watching the board: clanker wait"
    $" (vt 2 '●') The nightly backup copies at 2:00."
    ""
    $rule
    $" (vt 4 '>') "
    $rule
  ]
  terminal column (term-el $rows --cursor {x: 3 y: 6} --focused=$focused) --style $PALETTE | str replace 'class="clanker-col"' 'class="clanker-col here"'
}

# The footer under the clanker's terminal, as niri.html's footClank writes it:
# where the keys go, and the key that changes it.
def clanker-foot [--focused]: nothing -> string {
  let say = if $focused { 'Typing in the clanker, <kbd>⌘</kbd><kbd>Enter</kbd> to stop' } else { 'Clanker, <kbd>Enter</kbd> to type in it' }
  $'<div class="bar board-foot"><div class="nf-here"><span class="nf-place">($say)</span><button type="button" class="act nf-menu">Actions <kbd>⌘</kbd><kbd>U</kbd></button></div></div>'
}

def ago [min: int]: nothing -> string { (date now) - ($min * 1min) | date to-timezone UTC | format date "%Y-%m-%dT%H:%M:%S%.3fZ" }

def req [text: string, min: int, --re: int, --from: int, --page: string = "", --diff: string = "", --images: list = []]: nothing -> record {
  {topic: "n3.request" meta: ({text: $text page: $page images: $images at: (ago $min)} | if $re != null { insert re $re } else { $in } | if $from != null { insert from $from } else { $in } | if $diff != "" { insert diff $diff } else { $in })}
}
def resp [task: int, text: string, min: int, --status: string = "done", --steps: list = [], --choices: list = [], --type: string = ""]: nothing -> record {
  {topic: "n3.respond" meta: {task: $task text: $text type: $type status: $status steps: $steps choices: $choices at: (ago $min)}}
}
# A made-up stack for the page bar's stories (n3 #5888): a month of garden
# notes a document, `months` of them, at ids b + 1 on and the stack after.
def garden [b: int, months: int]: nothing -> list {
  let names = [January February March April May June July August September October November December]
  let clips = 0..<$months | each {|m|
    let name = $names | get ($m mod 12)
    let beds = 1..6 | each {|i| $"In ($name), bed ($i) wants its soil turned, its weeds pulled before they seed, and a layer of compost raked in, so the roots find food and the rain soaks in rather than running off the path." } | str join "\n\n"
    {topic: "n3.clip" meta: {type: "Markdown" text: $"## ($name)\n\n($beds)" at: (ago (300 - $m))}}
  }
  $clips | append {topic: "n3.stack" meta: {name: "Garden notes" clips: (1..$months | each {|i| $b + $i }) at: (ago 100)}}
}
def plan [b: int]: nothing -> list {
  [
    {topic: "n3.clip" meta: {type: "Markdown" text: "## Saturday morning\n\n- swim bag\n- towel\n- goggles\n- the library books, due back" at: (ago 40)}}
    {topic: "n3.clip" meta: {type: "Markdown" text: "Pack a snack for after the pool: fruit, crackers, and water." at: (ago 30)}}
    {topic: "n3.clip" meta: {type: "Markdown" text: "## Saturday afternoon\n\n| when | what |\n|---|---|\n| 1 pm | lunch |\n| 2 pm | the park |\n| 4 pm | home |" at: (ago 20)}}
    {topic: "n3.clip" meta: {type: "Markdown" text: "## Sunday\n\n- pancakes\n- call the grandparents" at: (ago 10)}}
    {topic: "n3.stack" meta: {name: "The weekend" clips: [($b + 1) ($b + 2) ($b + 3) ($b + 4)] at: (ago 5)}}
  ]
}
# A stack of six documents for the Penstar's overview, under a name of two
# lines: five a heading and a few paragraphs, one of them with a table its
# card leaves out, and the last only a table, whose card shows its words.
def moving [b: int]: nothing -> list {
  let clips = [
    "## Boxes\n\nForty boxes from the hardware store, the small ones for books so they stay light enough to lift. Each is labelled on two sides with its room, so the movers can read it in a stack.\n\nThe kitchen goes last but one: plates stand on their edges, wrapped in the towels, which saves buying paper. A box of what's needed the first night travels in the car, with the kettle, the sheets and a light bulb.\n\nWhat isn't coming goes to the charity shop on Thursday, which takes furniture if it's booked a week ahead."
    "## The van\n\nBooked for Saturday from 8 to 2, with two movers. The street needs a parking permit, which the city sends in five working days, so it goes in this week.\n\nThe piano needs a third mover and straps, which the company brings if told by Wednesday. The sofa comes apart at the arms, so the stairs aren't a problem.\n\nThe van takes cash or a card on the day, and a tip for the movers is usual if they finish early."
    "## Power, water and the internet\n\nPower and water move on Friday. The internet installer comes on Monday morning, so the router stays packed in the last box.\n\nMeter readings at both houses go in on the day, with a photo of each, which settles any argument about the last bill. The boiler at the new house is serviced on the Tuesday after."
    "## Address changes\n\n| who | done |\n|---|---|\n| the bank | yes |\n| the doctor | no |\n\nThe post office forwards mail for a year once its form is in, which covers anyone missed here.\n\nThe school needs the new address in writing, and the car's papers change online in a few minutes."
    "## Keys\n\nThe landlord takes the old keys at 3 on Saturday, after the walk-through. The new keys are with the agent until the deposit clears.\n\nA spare set goes to the neighbours, who water the plants when the house is empty."
    "| room | boxes |\n|---|---|\n| the kitchen | 9 |\n| the books | 12 |\n| the bedrooms | 14 |"
  ]
  $clips | enumerate | each {|e| {topic: "n3.clip" meta: {type: "Markdown" text: $e.item at: (ago (300 - $e.index))}} }
  | append {topic: "n3.stack" meta: {name: "Moving house, from packing the boxes to handing back the keys" clips: (1..6 | each {|i| $b + $i }) at: (ago 100)}}
}
# A thread folded at its fourth turn (n3 #6731): its first two turns, an ask
# you passed by among them, are in its fold, the document b + 8; the last two,
# b + 5 to b + 7 and my answer b + 9, are drawn as cards.
def folded [b: int]: nothing -> list {
  [
    (req "Which bulbs fit the hall fixture?" 40)
    (resp ($b + 1) "**Warm light or cool?**" 38 --status "" --choices ["Warm" "Cool"])
    (req "Neither, what wattage does it take?" 30 --re ($b + 1))
    (resp ($b + 1) "**Up to 40 W, on an E12 base.** The label inside the shade says so." 28)
    (req "And an LED one, how many watts?" 20 --re ($b + 1))
    (resp ($b + 1) "**A 4 W LED candle bulb** gives the light of a 40 W one, and fits the E12 base." 18)
    (req "Where do I buy it?" 10 --re ($b + 1))
    {topic: "n3.clip" meta: {type: "Markdown" source: ($b + 1) text: "## Hall fixture bulbs\n\nThe hall fixture takes an E12 bulb, up to 40 W. Warm or cool was left open." at: (ago 8)}}
    {topic: "n3.fold" meta: {task: ($b + 1) clip: ($b + 8) upto: ($b + 4) at: (ago 8)}}
    (resp ($b + 1) "**Any hardware store** has them, by the lamps." 8)
  ]
}
def step-list [labels: list, done: int]: nothing -> list { $labels | enumerate | each {|e| {label: $e.item done: ($e.index < $done)} } }

# Ids in a story are b + 1, b + 2, ... in the order its frames make cards,
# documents and stacks.
export def stories [slug: string]: nothing -> list {
  match $slug {
    "moving" => [
      {label: "just started: nothing ticked yet" frames: {|b| [
        (req "Make the stack tabs scroll when there are more than fit." 3)
        (resp ($b + 1) "Making the tabs scroll sideways instead of spilling off the page." 2 --status in-flight --steps (step-list ["Find the tab strip" "Make it scroll" "Check it at 800 px"] 0))
      ] }}
      {label: "part way: steps ticked as they're done" frames: {|b| [
        (req "Find any work I've done on a Rocket component for CodeMirror." 12)
        (resp ($b + 1) "Searching this Mac and GitHub for a CodeMirror Rocket component." 11 --status in-flight --steps (step-list ["Search your repos" "Search your notes" "Say what I found"] 2))
      ] }}
    ]
    "ask" => [
      {label: "waiting on you: answered from the Actions menu, where its choices and note box are" frames: {|b| [
        (req "Tag my open stacks." 20)
        (resp ($b + 1) "**Two kinds of tag: a project tag for work on a project, and one shared tag for the thinking you're fleshing out.** Thinking pieces get only that tag." 5 --status "" --choices ["Tag them like this, as garden" "Tag them like this, as ideas" "Let me adjust first"])
      ] }}
      {label: "answered: your pick, a card of its own after the question" frames: {|b| [
        (req "It looks like there are uncommitted changes. Talk me through them." 40)
        (resp ($b + 1) "**The changes make the board run its own clanker. They're waiting for your go to commit.**" 35 --status "" --choices ["Commit it" "Not yet"])
        {topic: "n3.answer" meta: {card: ($b + 2) answer: "Commit it" images: []}}
      ] }}
    ]
    "finished" => [
      {label: "the Shared stack: shares from other apps' share sheets wait here, asking no one; Move to sends one on to a thread" frames: {|b| [
        {topic: "n3.share" meta: {text: "Shared IMG_0412.jpeg" images: ["/static/design-sample.png"] at: (ago 30)}}
        {topic: "n3.share" meta: {text: "New screenshot on N10Pro" images: ["/static/design-sample.png"] at: (ago 4)}}
      ] }}
      {label: "settled: the thread closed, each tangent closed or open in a linked thread" frames: {|b| [
        (req "Why are there From lines at the end of documents?" 40)
        (resp ($b + 1) "**They repeat each document's source, so they're gone; the header shows it.**" 30)
        (resp ($b + 1) "**Settled.**\n\n- From lines out of document text: closed\n- the rule for document sources: closed\n- links a document carries: open in [#1383](/1383)" 5 --status settled)
      ] }}
      {label: "done: the answer leads with what changes for you" frames: {|b| [
        (req "How are Nushell's docs served?" 30)
        (resp ($b + 1) "Checking how the docs are built and served." 29 --status in-flight --steps (step-list ["Read the docs repo" "Check the live site"] 2))
        (resp ($b + 1) "**Nushell's docs are static HTML built with VuePress 2 and served by GitHub Pages.** On every push to `main`, a workflow runs `vuepress build` and publishes the output." 25)
      ] }}
      {label: "a follow-up, and its answer" frames: {|b| [
        (req "Can you find a Rocket component for CodeMirror?" 60)
        (resp ($b + 1) "**I found none.** The nearest is an editor built on `contenteditable`." 55)
        (req "What about Stacks2?" 50 --re ($b + 1))
        (resp ($b + 1) "**Stacks2 has no CodeMirror either: its document editor is a plain `textarea`.**" 45)
      ] }}
    ]
    "snoozed" => [
      {label: "waiting on the world: says what it waits for, and when the clanker will look" frames: {|b| [
        (req "Squash merge xs #214 when its checks pass." 90)
        (resp ($b + 1) "**Waiting on xs #214's release builds, about 25 minutes. I'll merge and deploy when they pass.**" 80 --status snoozed)
      ] }}
    ]
    "stashed" => [
      {label: "stashed until a time (Sleep): back on the board when it comes, or when a card arrives" frames: {|b| [
        (req "Check whether the release went out." 120)
        (resp ($b + 1) "**Not yet: the release is due Monday morning.**" 110)
        {topic: "n3.tag" meta: {target: ($"($b + 1)") tag: stashed on: true until: ((date now) + 3day | into int | $in // 1_000_000 | into string) note: "until Mon 9:00"}}
      ] }}
      {label: "stashed until another thread finishes: back when that thread gets its finished card" frames: {|b| [
        (req "Move the docs to the new layout." 60)
        (resp ($b + 1) "Moving the docs." 55 --status in-flight --steps (step-list ["Move the pages" "Fix the links"] 1))
        (req "Then announce the new docs." 50)
        {topic: "n3.tag" meta: {target: ($"($b + 3)") tag: stashed on: true after: ($"($b + 1)") note: $"until #($b + 1) finishes"}}
      ] }}
    ]
    "markdown" => [
      {label: "every construct a card renders" frames: {|b| [
        (req "Show me everything a card can say." 15)
        (resp ($b + 1) $MD_SAMPLE 10)
      ] }}
      {label: "diagrams sit side by side when they fit, and a treemap fills the line" frames: {|b| [
        (req "How are the two stacks laid out?" 9)
        (resp ($b + 1) "Each stack is a column of its documents:\n\n```mermaid\nflowchart TB\n  A[\"Routes\"] --> B[\"Brand\"] --> C[\"Links\"]\n```\n\n```mermaid\nflowchart TB\n  D[\"How a thread gets into a stack\"] --> E[\"Link types\"]\n```\n\nThe change's new lines, by file:\n\n```mermaid\ntreemap-beta\n\"Daemon\"\n  \"peer.rs\": 222\n  \"accept.rs\": 76\n\"Tests\"\n  \"live.rs\": 179\n```" 7)
      ] }}
      {label: "prose: whole sentences that say the thing" html: (lint-code prose)}
      {label: "a table: every cell a value" html: (lint-code tables)}
      {label: "a code block: code, a command or data, in a format it names" html: (lint-code code)}
      {label: "a quote: words to send or use as they are, with a copy button that takes the words and no mark of the quote" frames: {|b| [
        (req "What could I write to the library?" 9)
        (resp ($b + 1) "You could send this:\n\n> Hello, the heron book I returned on Tuesday still shows as out.\n>\n> Could you check the shelf?\n\nThe library answers on weekdays." 6)
      ] }}
      {label: "a table: a click on a header sorts by that column, and a second click reverses it" frames: {|b| [
        (req "Which tablets are cheapest?" 8)
        (resp ($b + 1) "| tablet | price | weight |\n|---|---|---|\n| Manta | US$459 | 375 g |\n| Nomad | US$329 | 266 g |\n| Kindle Scribe | about US$500 | 400 g |\n| Paper Pro Move | not found | 230 g |" 6)
      ] }}
      {label: "a table drawn from Nushell data: each heading says its column's type, and a number column sorts by each cell's value, signs included" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: "<table><thead><tr><th data-type=\"string\">first</th><th data-type=\"string\">second</th><th data-type=\"float\">Elo</th></tr></thead><tbody>\n<tr><td>Maia 1400</td><td>Maia 1500</td><td data-value=\"-21.4\">-21</td></tr>\n<tr><td>Stockfish 1400</td><td>Rodent 1400</td><td data-value=\"142.2\">+142</td></tr>\n<tr><td>Maia 1100</td><td>Maia 1900</td><td data-value=\"-204.1\">-204</td></tr>\n<tr><td>Maia 1900</td><td>Rodent 1250</td><td data-value=\"7.3\">+7</td></tr>\n</tbody></table>" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "Matches" clips: [($b + 1)] at: (ago 10)}}
      ] }}
      {label: "an HTML card: the clanker's answer built from these components, here the table drawn from Nushell data, instead of Markdown" frames: {|b| [
        (req "Which pairings are furthest from even?" 8)
        (resp ($b + 1) "<p><strong>Maia 1100 against Maia 1900 is furthest from even, at 204 points.</strong> Click Elo to sort by it.</p>\n<table><thead><tr><th data-type=\"string\">first</th><th data-type=\"string\">second</th><th data-type=\"float\">Elo</th></tr></thead><tbody>\n<tr><td>Maia 1400</td><td>Maia 1500</td><td data-value=\"-21.4\">-21</td></tr>\n<tr><td>Stockfish 1400</td><td>Rodent 1400</td><td data-value=\"142.2\">+142</td></tr>\n<tr><td>Maia 1100</td><td>Maia 1900</td><td data-value=\"-204.1\">-204</td></tr>\n</tbody></table>" 6 --type html)
      ] }}
      {label: "a diagram: one the board can draw" html: (lint-code diagram)}
      {label: "a diff document: one three-backtick diff fence and nothing else, drawn as a diff; a four-backtick fence shows as plain code" frames: {|b| [
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/sync.rs b/src/sync.rs\n--- a/src/sync.rs\n+++ b/src/sync.rs\n@@ -1,3 +1,4 @@\n use crate::store;\n+use crate::protocol;\n```" at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "sync.rs, changed" clips: [($b + 1)] at: (ago 30)}}
      ] }}
      {label: "a drawing in an html document: one img of an SVG data address, with its width and height, since the document is read as Markdown too; never inline SVG with a style block" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: "<p>Two parts, joined:</p>\n<img src=\"data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSIxNjAiIGhlaWdodD0iNjAiPjxyZWN0IHg9IjIiIHk9IjIiIHdpZHRoPSI3MCIgaGVpZ2h0PSI1NiIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJibGFjayIvPjxyZWN0IHg9Ijg4IiB5PSIyIiB3aWR0aD0iNzAiIGhlaWdodD0iNTYiIGZpbGw9Im5vbmUiIHN0cm9rZT0iYmxhY2siLz48cGF0aCBkPSJNNzIgMzAgSDg4IiBzdHJva2U9ImJsYWNrIi8+PC9zdmc+\" width=\"160\" height=\"60\" alt=\"two boxes joined by a line\">" at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "A drawing" clips: [($b + 1)] at: (ago 20)}}
      ] }}
      {label: "a picture on a card: uploaded first, then its address in the text as an image link that says what it shows, so a failed upload never leaves a broken image" frames: {|b| [
        (req "What does the stack tabs strip look like now?" 7)
        (resp ($b + 1) "The strip scrolls sideways once the tabs outgrow it.\n\n![The stack tabs strip, scrolled part way](/static/design-sample.png)" 6)
      ] }}
      {label: "a chess position: a FEN in a chess fence, drawn as a board with its caption; two sit side by side when they fit" frames: {|b| [
        (req "Show me the Scotch and the French Advance." 8)
        (resp ($b + 1) $CHESS_SAMPLE 6)
      ] }}
      {label: "a chess position on the Penstar: the same board in black and white, the dark squares grey" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Show me the Scotch and the French Advance." 8)
        (resp ($b + 1) $CHESS_SAMPLE 6)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Two openings"}}
      ] }}
      {label: "a chess fence that isn't a position shows as its source, and one inside a longer fence shows as written" frames: {|b| [
        (req "Draw this one." 5)
        (resp ($b + 1) "```chess\nrnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP\n```\n\nTo draw a board, write:\n\n````\n```chess\nrnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1\nThe start\n```\n````" 4)
      ] }}
      {label: "a game: a chess fence of moves draws every position, and opens on the last, the move that made it marked in the caption; Back, Forward and a tap on a move step through the game" frames: {|b| [
        (req "Show me the Scotch move by move." 8)
        (resp ($b + 1) $CHESS_GAME 6)
      ] }}
      {label: "the same game stepped back to the start: Start marked, Back greyed" after: (chess-at 0) frames: {|b| [
        (req "Show me the Scotch move by move." 8)
        (resp ($b + 1) $CHESS_GAME 6)
      ] }}
      {label: "the same game in the middle, after 2...Nc6" after: (chess-at 4) frames: {|b| [
        (req "Show me the Scotch move by move." 8)
        (resp ($b + 1) $CHESS_GAME 6)
      ] }}
      {label: "a game on the Penstar: Back and Forward big enough for the pen, the move shown in white on black" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Show me the Scotch move by move." 8)
        (resp ($b + 1) $CHESS_GAME 6)
        {topic: "n3.title" meta: {task: ($b + 1) name: "The Scotch"}}
      ] }}
      {label: "a game on the iPhone: the board fills the card's width, its squares and pieces grown with it, with Back, Forward and the moves under it" phone: {|b| $b + 1} frames: {|b| [
        (req "Show me the Scotch move by move." 8)
        (resp ($b + 1) $CHESS_GAME 6)
        {topic: "n3.title" meta: {task: ($b + 1) name: "The Scotch"}}
      ] }}
      {label: "a game with comments: a move with one is underlined, dotted, in the list, and its comment shows under the board while its position does; a move named in the card's text is a link to that point in the game" frames: {|b| [
        (req "Show me the Petrov with comments." 8)
        (resp ($b + 1) $CHESS_NOTES 6)
      ] }}
      {label: "the same game after a tap on 3...d5 in the table: the game steps to it and shows its comment, in the place every comment shares, so Back and Forward stay put" after: (chess-link 1) frames: {|b| [
        (req "Show me the Petrov with comments." 8)
        (resp ($b + 1) $CHESS_NOTES 6)
      ] }}
      {label: "a game with comments on the Penstar: a tap on a move in the text turns to the page its board is on" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Show me the Petrov with comments." 8)
        (resp ($b + 1) $CHESS_NOTES 6)
        {topic: "n3.title" meta: {task: ($b + 1) name: "The Petrov"}}
      ] }}
      {label: "a game with comments on the iPhone" phone: {|b| $b + 1} frames: {|b| [
        (req "Show me the Petrov with comments." 8)
        (resp ($b + 1) $CHESS_NOTES 6)
        {topic: "n3.title" meta: {task: ($b + 1) name: "The Petrov"}}
      ] }}
      {label: "a game with a move that can't be played shows the fence as its source" frames: {|b| [
        (req "Draw this game." 5)
        (resp ($b + 1) "```chess\n1.e4 e5 2.Ke3\n```" 4)
      ] }}
      {label: "a treemap: what a total is made of, a box for each part, sized by its share" frames: {|b| [
        (req "Where do this change's 1,200 new lines come from?" 8)
        (resp ($b + 1) "**Half of the new lines are tests: the server's new module comes with its own.**\n\n```mermaid\ntreemap-beta\n\"Server\"\n    \"sync.rs\": 310\n    \"store.rs\": 140\n    \"protocol.rs\": 60\n\"Tests\"\n    \"sync_tests.rs\": 420\n    \"store_tests.rs\": 180\n\"App\"\n    \"SyncView.swift\": 70\n\"Docs\"\n    \"README.md\": 20\n```" 6)
      ] }}
    ]
    "types" => (type-stories)
    "stack" => [
      {label: "a stack: its name, its documents in order, and its tags" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Dates and numbers\n\nDanish writes 1.234,5 where English writes 1,234.5, and dates differ the same way.\n\n| project | formatting |\n|---|---|\n| Symfony | ICU |\n| Fluent | `NUMBER()` |\n| gettext | none |" at: (ago 30)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is either its text in the base language or a name. gettext keys by the text; Fluent by a name." at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1) ($b + 2)] at: (ago 20)}}
        {topic: "n3.tag" meta: {target: $"s($b + 3)" tag: "http-nu" on: true}}
      ] }}
      {label: "the stack picked, with Shift+K, or K from its first document: one outline goes around the column" pick: head frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Dates and numbers\n\nDanish writes 1.234,5 where English writes 1,234.5." at: (ago 20)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is either its text in the base language or a name." at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1) ($b + 2)] at: (ago 20)}}
      ] }}
      {label: "a thread picked whole, with Shift+K, or K from its first card: one outline goes around the column" pick: head frames: {|b| [
        (req "Why does the tab strip jump when I press l?" 30)
        (resp ($b + 1) "**The strip scrolls the new tab into view before it has its width.** It now waits a frame." 25)
      ] }}
      {label: "a projected stack, of: {diff: [a, b]}: its documents are the two stacks compared, drawn again when either changes, and its head names both" focus: {|b| $"s($b + 7)"} frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nn3 keys each message by its name, so a renamed message loses its translations." at: (ago 30)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Open\n\nWhether plural forms get keys of their own." at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "Keys" clips: [($b + 1) ($b + 2)] at: (ago 30)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nn3 keys each message by a stable id, so a renamed message keeps its translations." at: (ago 20)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Plurals\n\nEach plural form is a message of its own, with its own key." at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "Keys, rewritten" clips: [($b + 4) ($b + 5)] at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "Keys, rewritten against Keys" clips: [] of: {diff: [($b + 3) ($b + 6)]} at: (ago 10)}}
      ] }}
      {label: "a pull request's stack: each area in its table of lines links to its first file's diff, a document of its own" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: $"## Lines by area\n\n<table><thead><tr><th data-type=\"string\">Area</th><th data-type=\"int\">Added</th><th data-type=\"int\">Removed</th><th></th></tr></thead><tbody>\n<tr><td><a href=\"/($b + 4)/($b + 3)\">tests</a></td><td class=\"added\" data-value=\"420\">+420</td><td class=\"removed\" data-value=\"12\">&minus;12</td><td><span class=\"line-bar\"><i class=\"added\" style=\"--n: 97.2\"></i><i class=\"removed\" style=\"--n: 2.8\"></i></span></td></tr>\n<tr><td><a href=\"/($b + 4)/($b + 2)\">xs</a></td><td class=\"added\" data-value=\"310\">+310</td><td class=\"removed\" data-value=\"44\">&minus;44</td><td><span class=\"line-bar\"><i class=\"added\" style=\"--n: 71.8\"></i><i class=\"removed\" style=\"--n: 10.2\"></i></span></td></tr>\n</tbody><tfoot><tr><td><b>Total</b></td><td class=\"added\">+730</td><td class=\"removed\">&minus;56</td><td></td></tr></tfoot></table>" at: (ago 30)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/sync.rs b/src/sync.rs\n--- a/src/sync.rs\n+++ b/src/sync.rs\n@@ -1,3 +1,4 @@\n use crate::store;\n+use crate::protocol;\n```" at: (ago 30)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/tests/sync_tests.rs b/tests/sync_tests.rs\n--- a/tests/sync_tests.rs\n+++ b/tests/sync_tests.rs\n@@ -0,0 +1,2 @@\n+#[test]\n+fn syncs_a_frame() {}\n```" at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "xs #214 sync a store between two machines" clips: [($b + 1) ($b + 2) ($b + 3)] at: (ago 30)}}
      ] }}
      {label: "a document edited twice: its header steps through the versions" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is its text." at: (ago 90)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1)] at: (ago 90)}}
        {topic: "n3.clip.update" meta: {id: ($b + 1) text: "## Keys\n\nA message's key is either its text in the base language or a name." source: 40 at: (ago 60)}}
        {topic: "n3.clip.update" meta: {id: ($b + 1) text: "## Keys\n\nA message's key is either its text in the base language or a name. gettext keys by the text; Fluent by a name." source: 41 at: (ago 20)}}
      ] }}
      {label: "a document made as HTML: a pull request's status, its badges drawn" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: "**[xs PR #214](https://github.com/cablehead/xs/pull/214): docs: the page's contents on the right of a wide window**\n\nTry it: on a preview of its branch, in a window over 1300 px wide.\n\n<p data-pr=\"xs #214\" data-state=\"open\" data-checks=\"running\"><span class=\"badge st-info\">open</span> <span class=\"added\">+48</span> <span class=\"removed\">&minus;3</span></p>\n\n- Checks: <span class=\"badge st-ok\">5 passed</span> <span class=\"badge st-info\">2 running</span>\n- Branch: `docs-toc`, into `main`" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "xs #214 docs: the page's contents on the right" clips: [($b + 1)] at: (ago 10)}}
      ] }}
      {label: "a timeline in a document: a row for each thread, a dot for each thing sent to it, a tangent indented under the thread it came from, a rule between chains" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: r#'<h2>A morning on the board</h2>
<div class="timeline">
<div><span></span><span class="tl-track"><time style="--t: 25">10:00</time><time style="--t: 50">11:00</time><time style="--t: 75">12:00</time></span><span></span></div>
<div><a href="/900">Tablet app choice</a><span class="tl-track"><i style="--t: 3"></i><i style="--t: 9"></i><i style="--t: 31"></i></span><span>done</span></div>
<div><a href="/901" style="--d: 1">Sending files to the tablet</a><span class="tl-track"><i style="--t: 12"></i><i style="--t: 14"></i><i style="--t: 40"></i></span><span>ask waiting</span></div>
<hr>
<div><a href="/902">Keys for the whole stack</a><span class="tl-track"><i style="--t: 52"></i><i style="--t: 61"></i></span><span>done</span></div>
<div><a href="/903" style="--d: 1">Menu key</a><span class="tl-track"><i style="--t: 66"></i><i style="--t: 80"></i></span><span>cleared</span></div>
<div><a href="/904" style="--d: 1">Fading a pick</a><span class="tl-track"><i style="--t: 85"></i></span><span>in flight</span></div>
<div><a href="/905" style="--d: 2">Motion tokens</a><span class="tl-track"><i style="--t: 92"></i><i style="--t: 97"></i></span><span>done</span></div>
</div>'# at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "Day reports" clips: [($b + 1)] at: (ago 10)}}
      ] }}
    ]
    "pr-card" => [
      {label: "a file's diff with its code coloured and its changed words marked, as it is drawn once in view on a board with nu_plugin_diff; without the plugin it is coloured by line only" frames: {|b| [
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/tabs/width.rs b/src/tabs/width.rs\n--- a/src/tabs/width.rs\n+++ b/src/tabs/width.rs\n@@ -8,7 +8,8 @@ impl Strip {\n     /// The strip's width, or the last one measured.\n     pub fn width(&self) -> u32 {\n-        let gap = 4;\n-        self.tabs.iter().map(|t| t.width + gap).sum()\n+        let gap = 8;\n+        let tabs = self.tabs.iter().filter(|t| t.shown);\n+        tabs.map(|t| t.width + gap).sum()\n     }\n }\n```" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "tabs #14 fix: leave hidden tabs out of the width" clips: [($b + 1)] at: (ago 10)}}
      ] }}
      {label: "a pull request's stack: its status document, a table of its lines by area, then a document for each file's diff, which each area links to its first of" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: "**[yoke PR #6](https://github.com/cablehead/yoke/pull/6): deps: bump the lockfile**\n\n<p data-pr=\"yoke #6\" data-state=\"ready\"><span class=\"badge st-ok\">ready to merge</span> <span class=\"added\">+20</span> <span class=\"removed\">&minus;18</span></p>\n\n- Branch: `deps-work`, into `main`" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "html" text: $"## Lines by area\n\n<table><thead><tr><th data-type=\"string\">Area</th><th data-type=\"int\">Added</th><th data-type=\"int\">Removed</th><th></th></tr></thead><tbody>\n<tr><td><a href=\"/($b + 5)/($b + 3)\">yoke</a></td><td class=\"added\" data-value=\"17\">+17</td><td class=\"removed\" data-value=\"18\">&minus;18</td><td><span class=\"line-bar\"><i class=\"added\" style=\"--n: 48.6\"></i><i class=\"removed\" style=\"--n: 51.4\"></i></span></td></tr>\n<tr><td><a href=\"/($b + 5)/($b + 4)\">workflows</a></td><td class=\"added\" data-value=\"3\">+3</td><td class=\"removed\" data-value=\"0\">&minus;0</td><td><span class=\"line-bar\"><i class=\"added\" style=\"--n: 8.6\"></i></span></td></tr>\n</tbody><tfoot><tr><td><b>Total</b></td><td class=\"added\">+20</td><td class=\"removed\">&minus;18</td><td></td></tr></tfoot></table>" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/Cargo.lock b/Cargo.lock\n--- a/Cargo.lock\n+++ b/Cargo.lock\n@@ -1 +1 @@\n-version = \"0.3.1\"\n+version = \"0.3.2\"\n```" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/.github/workflows/ci.yml b/.github/workflows/ci.yml\n--- a/.github/workflows/ci.yml\n+++ b/.github/workflows/ci.yml\n@@ -8,0 +9 @@\n+      - run: cargo audit\n```" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "yoke #6 deps: bump the lockfile" clips: [($b + 1) ($b + 2) ($b + 3) ($b + 4)] at: (ago 10)}}
      ] }}
      {label: "a file's diff, with one row for its head, marked viewed and collapsed each on its own, the dots opening its actions: not viewed and open, as a file starts; viewed, which collapses it to one line; viewed, then opened again to look; collapsed without being viewed. A push that changes a file's diff starts it afresh. The stack's head counts its files, and how many of them are viewed" frames: {|b| [
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/tabs/strip.rs b/src/tabs/strip.rs\n--- a/src/tabs/strip.rs\n+++ b/src/tabs/strip.rs\n@@ -1,3 +1,4 @@\n use crate::store;\n+use crate::width;\n fn main() {\n }\n```" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/tabs/wait.rs b/src/tabs/wait.rs\n--- a/src/tabs/wait.rs\n+++ b/src/tabs/wait.rs\n@@ -4,3 +4,3 @@\n fn wait() {\n-  now();\n+  next_frame();\n }\n```" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/tabs/strip.rs b/src/tabs/strip.rs\n--- a/src/tabs/strip.rs\n+++ b/src/tabs/strip.rs\n@@ -1,3 +1,4 @@\n use crate::store;\n+use crate::width;\n fn main() {\n }\n```" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/tabs/wait.rs b/src/tabs/wait.rs\n--- a/src/tabs/wait.rs\n+++ b/src/tabs/wait.rs\n@@ -4,3 +4,3 @@\n fn wait() {\n-  now();\n+  next_frame();\n }\n```" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "tabs #12 feat: wait for the width" clips: [($b + 1) ($b + 2) ($b + 3) ($b + 4)] at: (ago 10)}}
        {topic: "n3.viewed" meta: {clip: ($b + 2) viewed: true open: false}}
        {topic: "n3.viewed" meta: {clip: ($b + 3) viewed: true open: true}}
        {topic: "n3.viewed" meta: {clip: ($b + 4) open: false}}
      ] }}
      {label: "a stack drawn by ignore-whitespace, as Render all… sets each document that offers it: a line that only moved sideways is no change, each file's counts are of what is left, a file with nothing left says so, and the last two, whose texts the board hasn't, draw their whole diff" frames: {|b| indented $b | append (1..4 | each {|i| {topic: "n3.render" meta: {clip: ($b + $i) render: ignore-whitespace at: (ago 5)}} }) }}
      {label: "a status document in each state: the badge names the first state that holds" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: "**[xs PR #218](https://github.com/cablehead/xs/pull/218): docs: a wider search box**\n\n<p data-pr=\"xs #218\" data-state=\"checks-running\"><span class=\"badge st-neutral\">checks running</span> <span class=\"added\">+12</span> <span class=\"removed\">&minus;3</span></p>\n\n- Branch: `docs-work`, into `main`" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "html" text: "**[xs PR #219](https://github.com/cablehead/xs/pull/219): fix: the terminal keeps its size**\n\n<p data-pr=\"xs #219\" data-state=\"conflicts\"><span class=\"badge st-error\">conflicts</span> <span class=\"added\">+40</span> <span class=\"removed\">&minus;22</span></p>\n\n- Branch: `fix-work`, into `main`" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "html" text: "**[xs PR #220](https://github.com/cablehead/xs/pull/220): feat: a copy button on each code block**\n\n<p data-pr=\"xs #220\" data-state=\"needs-review\"><span class=\"badge st-warn\">needs review</span> <span class=\"added\">+7</span> <span class=\"removed\">&minus;1</span></p>\n\n- Branch: `feat-work`, into `main`" at: (ago 10)}}
        {topic: "n3.clip" meta: {type: "html" text: "**[xs PR #221](https://github.com/cablehead/xs/pull/221): docs: link previews carry a hash**\n\n<p data-pr=\"xs #221\" data-state=\"merged\"><span class=\"badge st-info\">merged</span> <span class=\"added\">+5</span> <span class=\"removed\">&minus;4</span></p>\n\n- Branch: `docs-work`, into `main`" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "xs pull requests" clips: [($b + 1) ($b + 2) ($b + 3) ($b + 4)] at: (ago 10)}}
      ] }}
      {label: "a status document's lint: its one badge is its state's" html: (lint-code pr)}
      {label: "a PR's states, each with its badge" frames: {|b| [
        {topic: "n3.clip" meta: {type: "html" text: r#'<h2>PR states</h2>
<p>One badge per PR, for the first state in this list that holds: the one thing standing between it and merged.</p>
<table>
<thead><tr><th>State</th><th>data-state</th><th>GitHub says</th><th>Badge</th></tr></thead>
<tbody>
<tr><td>merged</td><td><code>merged</code></td><td><code>MERGED</code></td><td><span class="badge st-info">merged</span></td></tr>
<tr><td>closed</td><td><code>closed</code></td><td><code>CLOSED</code></td><td><span class="badge st-neutral">closed</span></td></tr>
<tr><td>draft</td><td><code>draft</code></td><td><code>isDraft</code></td><td><span class="badge st-neutral">draft</span></td></tr>
<tr><td>conflicts</td><td><code>conflicts</code></td><td><code>DIRTY</code></td><td><span class="badge st-error">conflicts</span></td></tr>
<tr><td>checks failing</td><td><code>checks-failing</code></td><td><code>UNSTABLE</code></td><td><span class="badge st-error">2 checks failing</span></td></tr>
<tr><td>checks running</td><td><code>checks-running</code></td><td>pending checks</td><td><span class="badge st-neutral">checks running</span></td></tr>
<tr><td>changes requested</td><td><code>changes-requested</code></td><td><code>CHANGES_REQUESTED</code></td><td><span class="badge st-warn">changes requested</span></td></tr>
<tr><td>needs review</td><td><code>needs-review</code></td><td><code>BLOCKED</code></td><td><span class="badge st-warn">needs review</span></td></tr>
<tr><td>behind its base</td><td><code>behind</code></td><td><code>BEHIND</code></td><td><span class="badge st-warn">behind main</span></td></tr>
<tr><td>still working it out</td><td><code>checking</code></td><td><code>UNKNOWN</code></td><td><span class="badge st-neutral">checking</span></td></tr>
<tr><td>ready to merge</td><td><code>ready</code></td><td><code>CLEAN</code></td><td><span class="badge st-ok">ready to merge</span></td></tr>
</tbody></table>
<p>Blue is done, to your satisfaction: merged. Green is ready for you to finish. Red stops a merge, amber waits on a person, grey waits on CI or is out of play. The badge names the cause, so "2 checks failing" rather than "unstable".</p>'# at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "the pr card" clips: [($b + 1)] at: (ago 10)}}
      ] }}
    ]
    # Clear's two outcomes (n3 #1498). The controls stand in for the stream
    # and the server.
    "far" => [
      {label: "eight threads, the screen on the oldest: the two newest, more than 5 columns away, are empty" around: {|b| $"($b + 1)"} frames: {|b| [
        (req "Which browsers support anchor positioning?" 80)
        (req "Make the tabs scroll sideways." 70)
        (req "Why is the menu over my card?" 60)
        (req "Add a dark mode to the settings page." 50)
        (req "How big is the store on disk?" 40)
        (req "Rename the Shared stack to Inbox." 30)
        (req "What did I ask about fonts last week?" 20)
        (req "Show me the slowest route." 10)
      ] }}
    ]
    "clear" => [
      {label: "three threads: clear the middle one. It fades at once. With the live stream down it pulses after a second, until the stream comes back. When the server answers, the next column glides into its place and the faded one slides under the column before it. Under the column you're on, the footer says at once what was cleared, with Undo beside Actions to bring it back, and moves to the column that takes its place" controls: $CLEAR_CONTROLS after: $CLEAR_FOOT frames: {|b| [
        (req "Which browsers support anchor positioning?" 30)
        (resp ($b + 1) "**All of them, for about a year.**" 28)
        (req "Make the tabs scroll sideways." 20)
        (resp ($b + 3) "**Done: the tab strip scrolls.**" 18)
        (req "Why is the menu over my card?" 10)
        (resp ($b + 5) "**It opens over the column you're in.**" 8)
      ] }}
    ]
    "footer" => [
      {label: "on a thread waiting on you: under the column, where you are at its left, and Actions with its keys at its right" after: (foot-bar) frames: {|b| [
        (req "Tag my open stacks." 20)
        (resp ($b + 1) "**Two kinds of tag: a project tag for work on a project, and one shared tag for the thinking you're fleshing out.**" 5 --status "" --choices ["Tag them like this, as garden" "Let me adjust first"])
      ] }}
      {label: "under a double-width column: the same items, one column wide and centred under it" after: (foot-bar --wide) frames: {|b| [
        (req "Keep the footer one column wide under a wide column." 20)
        (resp ($b + 1) "**Under a double-width column, the footer's items stay one column wide, centred under it.**" 5)
      ] }}
      {label: "after clearing a stack with a long name: what was cleared and Undo, beside Actions, the name cut short first, so where you are and Undo stay in view" after: (foot-bar '<div class="undo-note"><span class="what">Cleared <a href="#">Which column the board lands on after a Clear, and how it keeps the row where you left it</a>.</span><button type="button" class="act">Undo</button></div>') frames: {|b| [
        (req "Why is the menu over my card?" 10)
        (resp ($b + 1) "**It opens over the column you're in.**" 8)
      ] }}
    ]
    "annotate" => [
      {label: "a card annotated: what you marked up, beside the card, for the clanker to answer" frames: {|b| [
        (req "How are Nushell's docs served?" 30)
        (resp ($b + 1) "**Nushell's docs are static HTML built with VuePress 2 and served by GitHub Pages.** On every push to `main`, a workflow runs `vuepress build` and publishes the output." 25)
        (req $"Annotated card #($b + 2)." 10 --re ($b + 1) --from ($b + 2) --diff "@@ -1,1 +1,1 @@\n-**Nushell's docs are static HTML built with VuePress 2 and served by GitHub Pages.** On every push to `main`, a workflow runs `vuepress build` and publishes the output.\n+**Nushell's docs are static HTML built with VuePress 2 and served by GitHub Pages.** Which workflow? Link it. On every push to `main`, a workflow runs `vuepress build` and publishes the output.")
      ] }}
      {label: "a stack's document annotated, a file's diff here: a thread about the document, which stands above your marks. The first mark on a line is yours, the second the file's" frames: {|b| [
        {topic: "n3.clip" meta: {type: "diff" text: "```diff\ndiff --git a/src/peer.rs b/src/peer.rs\nindex 1f2a..9c4d 100644\n--- a/src/peer.rs\n+++ b/src/peer.rs\n@@ -1,3 +1,3 @@\n fn wait() {\n-    sleep(1);\n+    sleep(5);\n }\n```" at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "http-nu #12 Wait longer for a peer" clips: [($b + 1)] at: (ago 30)}}
        (req $"Annotated document #($b + 1), the diff of src/peer.rs." 5 --from ($b + 1) --diff "@@ -7,5 +7,6 @@\n  fn wait() {\n -    sleep(1);\n-+    sleep(5);\n++    sleep(BACKOFF);\n+Name the wait, rather than write a number.\n  }\n ```" | update meta { insert focus $"/($b + 2)/($b + 1)@1" | insert about true | insert on true })
      ] }}
    ]
    "clip-edit" => [
      {label: "a document open in the editor: its last line says which mode you're in, and takes your : commands and / searches" after: "<script>addEventListener('load', () => document.querySelector('[data-edit-url]').click());</script>" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is its text or a name." at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1)] at: (ago 30)}}
      ] }}
      {label: "you edited a document: a task in its stack, with your change" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is its text or a name." at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1)] at: (ago 30)}}
        (req $"Edited document #($b + 1) in \"http-nu internationalisation\"." 5 --page $"/stacks/($b + 2)/" --diff "@@ -1,3 +1,3 @@\n ## Keys\n \n-A message's key is its text or a name.\n+A message's key is either its text in the base language or a name.")
        {topic: "n3.task" meta: {task: ($b + 3) stack: ($"($b + 2)") out: false}}
      ] }}
    ]
    "in-a-document" => [
      {label: "a thread in a stack, tagged: the stack's link and each tag's" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## How Find stack searches\n\nNo index: each keystroke reads the text of every open column." at: (ago 50)}}
        {topic: "n3.stack" meta: {name: "Find stack" clips: [($b + 1)] at: (ago 50)}}
        (req "Should Find stack search cleared threads too?" 40 --page $"/stacks/($b + 2)/")
        (resp ($b + 3) "**Yes: it now searches every card and document, cleared and closed too.**" 30)
        {topic: "n3.tag" meta: {target: $"($b + 3)" tag: "n3" on: true}}
      ] }}
    ]
    "fork" => [
      {label: "forked from a card: the thread it came from, up to that card, then what was written in the fork" frames: {|b| [
        (req "Which browsers support anchor positioning?" 50)
        (resp ($b + 1) "**All of them, for about a year.** It places one element against another in CSS alone." 45)
        {topic: "n3.fork" meta: {from: ($b + 2) at: (ago 10)}}
        (req "Use it for the Actions menu." 9 --re ($b + 3))
      ] }}
      {label: "forked from a fork: all the first fork lists up to that card, a card since dropped from the first thread among them" frames: {|b| [
        (req "Which browsers support anchor positioning?" 50)
        (resp ($b + 1) "**All of them, for about a year.** It places one element against another in CSS alone." 45)
        {topic: "n3.fork" meta: {from: ($b + 2) at: (ago 20)}}
        (req "Use it for the Actions menu." 19 --re ($b + 3))
        (resp ($b + 3) "**The menu now sits against the foot of its column.**" 15)
        {topic: "n3.stack.drop" meta: {id: ($b + 1) clip: ($b + 2) at: (ago 12)}}
        {topic: "n3.fork" meta: {from: ($b + 5) focus: $"/($b + 3)/($b + 5)" at: (ago 10)}}
        (req "Try it on the tabs as well." 9 --re ($b + 6))
      ] }}
      {label: "forked from a stack's document: another stack, holding the same documents up to that one" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Tabs\n\nOne per column, newest first." at: (ago 60)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Focus\n\nF narrows the board to a stack and its threads." at: (ago 60)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nH and L move between columns." at: (ago 60)}}
        {topic: "n3.stack" meta: {name: "Board window" clips: [($b + 1) ($b + 2) ($b + 3)] at: (ago 60)}}
        {topic: "n3.stack" meta: {name: "Fork of Board window" clips: [($b + 1) ($b + 2)] at: (ago 5)}}
      ] }}
    ]
    "about" => [
      {label: "Follow up on a document, and the document edited since: it stands at the top as it is now, and your question says it was asked of version 1" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Tabs\n\nOne per column, newest first." at: (ago 60)}}
        {topic: "n3.stack" meta: {name: "Board window" clips: [($b + 1)] at: (ago 60)}}
        (req "What happens when they don't fit?" 20 | update meta { merge {focus: $"/($b + 2)/($b + 1)@1" about: true on: true} })
        {topic: "n3.clip.update" meta: {id: ($b + 1) text: "## Tabs\n\nOne per column, newest first. They scroll sideways when they don't fit." at: (ago 15)}}
        (resp ($b + 3) "**They scroll sideways.** The document says so now." 14)
      ] }}
      {label: "Follow up on a whole stack: the stack is one card, which links to it" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Tabs\n\nOne per column, newest first." at: (ago 60)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Focus\n\nF narrows the board to a stack and its threads." at: (ago 60)}}
        {topic: "n3.stack" meta: {name: "Board window" clips: [($b + 1) ($b + 2)] at: (ago 60)}}
        (req "Which of these are built?" 20 | update meta { merge {focus: $"/($b + 3)" about: true on: true} })
        (resp ($b + 4) "**Both.**" 14)
      ] }}
    ]
    "fold" => [
      {label: "a thread folded at its fourth turn: what it folded, with a button that shows those cards; the fold, a document in a stack's colours, edited in place; then the latest two turns, your words and my answers" frames: {|b| folded $b }}
      {label: "its cards shown: the button swaps the fold for the cards it folded, each as it was sent, and back" frames: {|b| folded $b } after: "<script>(() => { const s = document.currentScript.closest('.story'); customElements.whenDefined('n3-fold').then(() => s.querySelector('n3-fold button').click()); })();</script>"}
      {label: "your edit of the fold: a follow-up in its thread, with what changed, never a thread of its own; the fold steps back through its versions" frames: {|b| folded $b | append [
        {topic: "n3.clip.update" meta: {id: ($b + 8) text: "## Hall fixture bulbs\n\nThe hall fixture takes an E12 bulb, up to 40 W. Warm light, for the hall." at: (ago 2)}}
        (req $"Edited the fold, document #($b + 8)." 2 --re ($b + 1) --diff "@@ -1,3 +1,3 @@\n ## Hall fixture bulbs\n \n-The hall fixture takes an E12 bulb, up to 40 W. Warm or cool was left open.\n+The hall fixture takes an E12 bulb, up to 40 W. Warm light, for the hall.")
      ] }}
      {label: "on the iPhone: the same, at a phone's width" phone: {|b| $b + 1 } frames: {|b| folded $b }}
      {label: "on the Penstar: the fold is the thread's first page, as a stack's overview is; the cards start on the next" penstar: {|b| $"/($b + 1)" } frames: {|b| folded $b }}
    ]
    "penstar-actions" => [
      {label: "a thread on the Penstar: Actions in its top bar, beside Fast ink when Pai Sho offers it" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
      ] }}
      {label: "its Actions page: the thread's rows, then the rows of the card at the top of the page shown, named in its heading; Stash and Clear say it leaves the list; Back goes back to the page it came from" penstar: {|b| $"/($b + 1)/actions?p=2&c=($b + 2)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
      ] }}
      {label: "a stack's Actions page: its rows, then the rows of the document at the top of the page shown, with Drop document, which takes it out of the stack" penstar: {|b| $"/($b + 3)/actions?p=1&c=($b + 1)" } frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Bulbs\n\nThe hall fixture takes E12 bulbs, up to 40 W." at: (ago 20)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Batteries\n\nThe smoke alarms take 9V." at: (ago 19)}}
        {topic: "n3.stack" meta: {name: "House notes" clips: [($b + 1) ($b + 2)] at: (ago 19)}}
      ] }}
      {label: "Move to… on the thread: a page of the threads to move it to, newest first, a row each" penstar: {|b| $"/($b + 1)/actions?p=1&a=move&of=stack" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
        (req "When is the recycling picked up?" 30)
        (req "Plan the garden beds for spring" 20)
      ] }}
      {label: "Sleep… on the thread: the times to put it to sleep, and the threads it can wait on" penstar: {|b| $"/($b + 1)/actions?p=1&a=sleep&of=stack" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
        (req "When is the recycling picked up?" 30)
        (req "Plan the garden beds for spring" 20)
        (resp ($b + 5) "Drawing the beds." 15 --status in-flight)
      ] }}
      {label: "Rename… on the thread: a box holding its name, and Save" penstar: {|b| $"/($b + 1)/actions?p=1&a=rename&of=stack" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
      ] }}
      {label: "a thread already stashed: its row brings it back instead" penstar: {|b| $"/($b + 1)/actions?p=1" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        {topic: "n3.tag" meta: {target: ($"($b + 1)") tag: stashed on: true}}
      ] }}
    ]
    "penstar-covers" => [
      {label: "the list's first page, the newest change first: two threads started in ink, the newer with the cover Send filed and the older cropped as the list draws, typed ones each showing its name, and two stacks among them, each its name on a pile of sheets" penstar: {|b| "/" } frames: {|b| [
        (req "Wrote a new request on the Penstar." 3 --images ["/static/design-ink/new-page-2.png"] | upsert meta.cover "/static/design-ink/new-page-2-cover.png")
        {topic: "n3.title" meta: {task: ($b + 1) name: "Friday dinner booking"}}
        (resp ($b + 1) "Looking for a table for four on Friday." 2 --status in-flight --steps (step-list ["Find places nearby" "Check Friday"] 1))
        (req "Wrote a new request on the Penstar." 30 --images ["/static/design-ink/new-page-1.png"])
        {topic: "n3.title" meta: {task: ($b + 3) name: "Cat-safe houseplants"}}
        (resp ($b + 3) "**Spider plants, calatheas and Boston ferns are safe for cats.** Lilies are not." 28)
        (req "Which light bulbs fit the hall fixture?" 40)
        {topic: "n3.title" meta: {task: ($b + 5) name: "Hall fixture bulbs"}}
        (resp ($b + 5) "The fixture takes E12 or E14 bulbs. Which should I order?" 38 --choices ["E12" "E14"])
        (req "What time does the library open on Sunday?" 50)
        (req "Find a recipe that uses up the leftover rice." 60)
        (resp ($b + 8) "**Fried rice uses it best.** Day-old rice fries without clumping." 58)
        (req "When is the next recycling pickup?" 70)
        (resp ($b + 10) "**Tuesday.** Glass goes out with it this week." 69)
        (req "Compare the two quotes for the roof repair." 80)
        {topic: "n3.title" meta: {task: ($b + 12) name: "Roof repair quotes"}}
        (resp ($b + 12) "**The second quote is cheaper by a fifth,** and covers the flashing too." 78)
        (req "Remind me how to reset the router." 90)
        (resp ($b + 14) "Hold the button on its back for ten seconds, until its light blinks." 88)
        (req "Which trains run to the coast on Saturday?" 100)
        (resp ($b + 16) "Trains leave at 8:10 and 9:40, and hourly after." 99)
        (req "Draft a thank-you note for the neighbours." 110)
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Beds\n\nTomatoes go in the south bed, beans along the fence." at: (ago 45)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Watering\n\nEvery second evening until the plants are set." at: (ago 45)}}
        {topic: "n3.stack" meta: {name: "Garden plan" clips: [($b + 19) ($b + 20)] at: (ago 45)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Quotes\n\nThree contractors quoted for the cabinets." at: (ago 85)}}
        {topic: "n3.stack" meta: {name: "Kitchen renovation" clips: [($b + 22)] at: (ago 85)}}
      ] }}
    ]
    "penstar-diagram" => [
      {label: "a thread on the Penstar with a diagram in its card, drawn in the text column" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Where does a parcel go when nobody is home?" 40)
        (resp ($b + 1) "**A parcel goes back to the depot when nobody is home.**\n\n```mermaid\nflowchart LR\n  A[\"Order placed\"] --> B[\"Packed\"] --> C[\"Out for delivery\"] --> D{\"Anyone home?\"}\n  D -- yes --> E[\"Delivered\"]\n  D -- no --> F[\"Back to the depot\"]\n```\n\nA second try comes the next day." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Missed parcel"}}
      ] }}
      {label: "the diagram tapped: it is wide, so it turns a quarter turn clockwise, alone over the whole screen, as large as the screen holds it, until a second tap or a turn of the page" penstar: {|b| $"/($b + 1)" } tap: "figure.diagram" frames: {|b| [
        (req "Where does a parcel go when nobody is home?" 40)
        (resp ($b + 1) "**A parcel goes back to the depot when nobody is home.**\n\n```mermaid\nflowchart LR\n  A[\"Order placed\"] --> B[\"Packed\"] --> C[\"Out for delivery\"] --> D{\"Anyone home?\"}\n  D -- yes --> E[\"Delivered\"]\n  D -- no --> F[\"Back to the depot\"]\n```\n\nA second try comes the next day." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Missed parcel"}}
      ] }}
      {label: "a tall diagram tapped: it draws bigger upright, so it stays the right way up" penstar: {|b| $"/($b + 1)" } tap: "figure.diagram" frames: {|b| [
        (req "What happens to a parcel, step by step?" 40)
        (resp ($b + 1) "**A parcel goes through five steps.**\n\n```mermaid\nflowchart TD\n  A[\"Order placed\"] --> B[\"Packed\"] --> C[\"Out for delivery\"] --> D{\"Anyone home?\"}\n  D -- yes --> E[\"Delivered\"]\n  D -- no --> F[\"Back to the depot\"]\n```\n\nA second try comes the next day." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Parcel steps"}}
      ] }}
    ]
    "penstar-pagebar" => [
      {label: "a stack on its first page: a segment for each page, the first filled" penstar: {|b| $"/($b + 13)" } page: 1 frames: {|b| garden $b 12 }}
      {label: "the same stack on its fifth page, as a tap on the fifth segment leaves it" penstar: {|b| $"/($b + 13)" } page: 5 frames: {|b| garden $b 12 }}
      {label: "on its last page, where a thread or a stack opens" penstar: {|b| $"/($b + 13)" } page: 99 frames: {|b| garden $b 12 }}
      {label: "a stack too long for a segment a page: one outline, the page shown marked at its place" penstar: {|b| $"/($b + 121)" } page: 40 frames: {|b| garden $b 120 }}
      {label: "a thread of one page: the bar keeps its room and draws nothing" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
      ] }}
    ]
    "penstar-headings" => [
      {label: "a plan's first page after its overview: its first part, and a note with no heading run on under a rule; the next part waits for a page of its own" penstar: {|b| $"/($b + 5)" } page: 2 frames: {|b| plan $b }}
      {label: "the page after: the next part starts at the top, its heading where the rule would be" penstar: {|b| $"/($b + 5)" } page: 3 frames: {|b| plan $b }}
    ]
    "penstar-overview" => [
      {label: "a stack opened on its first page: its overview under its name of two lines, a card for each of its six documents, the last a table's" penstar: {|b| $"/($b + 7)" } frames: {|b| moving $b }}
      {label: "the fourth card tapped: the page its document starts on" penstar: {|b| $"/($b + 7)" } tap: ".overview li:nth-child(4) a" frames: {|b| moving $b }}
    ]
    "penstar-choices" => [
      {label: "an ask on the Penstar: each choice a row big enough for the pen" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes E12 or E14 bulbs, up to 40 W.** A 4 W LED candle bulb gives the same light. Which should I order?" 35 --status "" --choices ["E12 LED candle, 4 W" "E14 LED candle, 4 W" "Wait until I check the old bulb"])
      ] }}
      {label: "a choice tapped: it turns black and the others dashed, until the answered ask draws" penstar: {|b| $"/($b + 1)" } tap: "#doc button.choice" frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes E12 or E14 bulbs, up to 40 W.** A 4 W LED candle bulb gives the same light. Which should I order?" 35 --status "" --choices ["E12 LED candle, 4 W" "E14 LED candle, 4 W" "Wait until I check the old bulb"])
      ] }}
      {label: "answered with a choice: every choice, the one picked checked" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes E12 or E14 bulbs, up to 40 W.** A 4 W LED candle bulb gives the same light. Which should I order?" 35 --status "" --choices ["E12 LED candle, 4 W" "E14 LED candle, 4 W" "Wait until I check the old bulb"])
        {topic: "n3.answer" meta: {card: ($b + 2) answer: "E12 LED candle, 4 W" images: []}}
      ] }}
      {label: "answered with a choice and a note typed with it on the board: the note under the choices" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes E12 or E14 bulbs, up to 40 W.** A 4 W LED candle bulb gives the same light. Which should I order?" 35 --status "" --choices ["E12 LED candle, 4 W" "E14 LED candle, 4 W" "Wait until I check the old bulb"])
        {topic: "n3.answer" meta: {card: ($b + 2) answer: "E12 LED candle, 4 W\nA pack of two, warm white." images: []}}
      ] }}
      {label: "answered in words instead of a choice: the words under the card" penstar: {|b| $"/($b + 1)" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        (resp ($b + 1) "**The hall fixture takes E12 or E14 bulbs, up to 40 W.** A 4 W LED candle bulb gives the same light. Which should I order?" 35 --status "" --choices ["E12 LED candle, 4 W" "E14 LED candle, 4 W" "Wait until I check the old bulb"])
        {topic: "n3.answer" meta: {card: ($b + 2) answer: "Neither, the old one is a GU10." images: []}}
      ] }}
    ]
    "penstar-find" => [
      {label: "the list on the Penstar: Find beside New in its top bar" penstar: {|b| "/" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
        (req "What time does the library open on Sunday?" 20)
      ] }}
      {label: "Find opened: a box for words, and Back to the list" penstar: {|b| "/find" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
      ] }}
      {label: "words sent: each thread and stack holding them all, best first, its name, the words around them and what it is" penstar: {|b| "/find?q=bulb" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
        (resp ($b + 1) "**The hall fixture takes an E12 bulb, up to 40 W.** A 4 W LED candle bulb gives the same light." 35)
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Bulbs\n\nThe hall fixture takes E12 bulbs, up to 40 W. The porch takes a bulb rated for the cold." at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "House notes" clips: [($b + 3)] at: (ago 19)}}
        (req "Order a spare bulb for the porch light" 60)
      ] }}
      {label: "words nothing holds: it says so, under the box" penstar: {|b| "/find?q=quokka" } frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
      ] }}
    ]
    "penstar-list-ink" => [
      {label: "the list on the Penstar, where Pai Sho offers Fast ink: Fast ink beside New" penstar: {|b| "/" } ink: false frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
        (req "What time does the library open on Sunday?" 20)
      ] }}
      {label: "with Fast ink on: Send and Cancel in its place, and New gone until the ink is sent or cancelled" penstar: {|b| "/" } ink: true frames: {|b| [
        (req "Which light bulbs fit the hall fixture?" 40)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Hall fixture bulbs"}}
        (req "What time does the library open on Sunday?" 20)
      ] }}
    ]
    "phone-compose" => [
      {label: "open, as New request in the header leaves it, empty and ready for words" compose: new frames: {|b| []}}
      {label: "Follow up, as a thread's Actions open it: the same box, named for what it sends" compose: follow frames: {|b| []}}
    ]
    "phone-home" => [
      {label: "the home: a pinned thread, then the other threads and a stack in one list, the newest change first, whether a thread asks you, is being worked on or is done, each its name, its newest words, where it stands and when; a stack's row is in stellar's secondary blue, its stack label a step darker, so it stands apart from the threads; a thread started on the Penstar shows its cover, and a page sent before Send filed covers is cropped to its ink as it draws" home: {} frames: {|b| [
        (req "Make the iPhone open to a home page I can search from." 300)
        (resp ($b + 1) "Building the home: a box for a new request, a search, and the newest requests." 290 --status in-flight --steps (step-list ["Draw it on /design" "Put it on the iPhone"] 1))
        {topic: "n3.title" meta: {task: ($b + 1) name: "iPhone home"}}
        {topic: "n3.tag" meta: {target: ($"($b + 1)") tag: pinned on: true}}
        (req "Why does the tab strip jump when I press l?" 30)
        (resp ($b + 3) "**The strip scrolls the new tab into view before it has its width.** It now waits a frame, so the tab lands where it stays." 25)
        {topic: "n3.title" meta: {task: ($b + 3) name: "Tab strip jump"}}
        (req "Which Pi should run the photo frame?" 12)
        (resp ($b + 5) "**Which Pi should run the frame?** The Zero 2 W is enough for one photo a minute." 10 --status "" --choices ["Zero 2 W" "Pi 5"])
        {topic: "n3.title" meta: {task: ($b + 5) name: "Photo frame Pi"}}
        (req "Wrote a new request on the Penstar." 40 --images ["/static/design-ink/new-page-2.png"] | upsert meta.cover "/static/design-ink/new-page-2-cover.png")
        (resp ($b + 7) "**A table for four is booked at Lucia's for Friday at 7.**" 38)
        {topic: "n3.title" meta: {task: ($b + 7) name: "Friday dinner booking"}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Dates and numbers\n\nDanish writes 1.234,5 where English writes 1,234.5, and dates differ the same way." at: (ago 20)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is either its text in the base language or a name. gettext keys by the text; Fluent by a name." at: (ago 18)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 9) ($b + 10)] at: (ago 18)}}
        (req "Wrote a new request on the Penstar." 52 --images ["/static/design-ink/new-page-1.png"])
        {topic: "n3.title" meta: {task: ($b + 12) name: "Cat-safe houseplants"}}
        (resp ($b + 12) "**Spider plants, calatheas and Boston ferns are safe for cats.** Lilies are not." 50)
        (req "Back up the photos to the NAS every night." 8)
        (resp ($b + 14) "Setting up the nightly backup." 6 --status in-flight --steps (step-list ["Mount the NAS" "Schedule the copy"] 1))
        {topic: "n3.title" meta: {task: ($b + 14) name: "Nightly photo backup"}}
        (req "Why is the garage door sensor offline?" 2)
        {topic: "n3.title" meta: {task: ($b + 16) name: "Garage door sensor"}}
      ] }}
      {label: "searched for \"tab\": each thread and stack with the word, with the words around it" home: {q: "tab"} frames: {|b| [
        (req "Why does the tab strip jump when I press l?" 30)
        (resp ($b + 1) "**The strip scrolls the new tab into view before it has its width.** It now waits a frame, so the tab lands where it stays." 25)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Tab strip jump"}}
        (req "Make the stack tabs scroll when there are more than fit." 90)
        {topic: "n3.title" meta: {task: ($b + 3) name: "Scrolling tabs"}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nl opens a new tab; h goes back to the last one." at: (ago 60)}}
        {topic: "n3.stack" meta: {name: "Board keys" clips: [($b + 4)] at: (ago 60)}}
      ] }}
    ]
    "phone-thread" => [
      {label: "a finished thread at a phone's width: its name, its cards, and Actions under them" phone: {|b| $b + 1} frames: {|b| [
        (req "Why does the tab strip jump when I press l?" 30)
        (resp ($b + 1) "**The strip scrolls the new tab into view before it has its width.** It now waits a frame, so the tab lands where it stays." 25)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Tab strip jump"}}
      ] }}
      {label: "its Actions open, a sheet from the bottom of the screen with every action on the thread, as on the board (actions)" phone: {|b| $b + 1} sheet: true frames: {|b| [
        (req "Why does the tab strip jump when I press l?" 30)
        (resp ($b + 1) "**The strip scrolls the new tab into view before it has its width.** It now waits a frame, so the tab lands where it stays." 25)
        {topic: "n3.title" meta: {task: ($b + 1) name: "Tab strip jump"}}
      ] }}
      {label: "a stack at a phone's width, as a link to a document in it opens it: its name, its documents drawn as cards, each with actions of its own, and Actions under them" phone: {|b| $"s($b + 3)" } frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Dates and numbers\n\nDanish writes 1.234,5 where English writes 1,234.5, and dates differ the same way." at: (ago 20)}}
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys\n\nA message's key is either its text in the base language or a name. gettext keys by the text; Fluent by a name." at: (ago 20)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1) ($b + 2)] at: (ago 20)}}
      ] }}
    ]
    "actions" => [
      {label: "a thread's actions, on the iPhone from Actions at its foot: Follow up, Move to, Add to, Take out of the stack it is in, Rename, Tag, Stash, Sleep, Clear, and Recent to undo a change" phone: {|b| $b + 1} sheet: true frames: {|b| acts-board $b }}
      {label: "a stack's: the same, but for Take out of, as a stack is in no other" phone: {|b| $"s($b + 7)" } sheet: true frames: {|b| acts-board $b }}
      {label: "a card's own, from actions on the card: Annotate, Copy, Fork, Move it or Add it to any thread or stack, Bookmark, and Drop card, which takes it out of its thread. A thread's first card moves with its thread, by the thread's own Move to" phone: {|b| $b + 1} item: {|b| $b + 2} sheet: true frames: {|b| acts-board $b }}
      {label: "a document's own: the same, with Edit for Annotate, and Drop document taking it out of its stack" phone: {|b| $"s($b + 7)" } item: {|b| $b + 5} sheet: true frames: {|b| acts-board $b }}
      {label: "Move to on a thread: the threads to move it to, newest first" phone: {|b| $b + 1} sheet: true pick: move frames: {|b| acts-board $b }}
      {label: "Tag on a thread: its own tags to take off, then the board's others, and a box that narrows them, or makes a new one" phone: {|b| $b + 1} sheet: true pick: tag frames: {|b| acts-board $b }}
      {label: "Rename on a thread: a box holding its name, and Save" phone: {|b| $b + 1} sheet: true pick: rename frames: {|b| acts-board $b }}
      {label: "a file's few, which the dots in its row open under them on the board: Annotate, Copy, Fork and Bookmark, then its renders, the one it is drawn by marked now" menu: {|b| {target: $"s($b + 5)" item: ($b + 1) mode: file} } frames: {|b| indented $b }}
    ]
    "attachments" => [
      {label: "a request with a picture and a file" frames: {|b| [
        (req "These tabs need to scroll; the stylesheet is attached." 5 --images ["/static/design-sample.png" "/static/common.css"])
      ] }}
      {label: "a request with a screen recording, which plays where it sits; each key pressed during it drops in as a key cap at the moment it was pressed" frames: {|b| [
        (req "The tabs jump when I press l; watch the strip at the top." 5 --images ["/static/design-take/screen.mp4"])
      ] }}
      {label: "a card with several pictures and diagrams: tap one to fill the window, then step through the others with the arrow keys, H and L, the buttons at the top, or a swipe" frames: {|b| [
        (req "How will the tabs look?" 9)
        (resp ($b + 1) "The strip keeps its height, and a tap goes straight to its column.\n\n![the tabs](/static/design-sample.png)\n\n```mermaid\nflowchart LR\n  A[\"Tap a tab\"] --> B[\"Its column slides in\"] --> C[\"The tab lights\"]\n```" 5)
      ] }}
    ]
    "send-box" => [
      {label: "a new request: what New (N) opens" html: $'<div class="request-area" (view busy-area designnew)>(view send-box designnew "/followup/900000" "New request")</div>'}
      {label: "a follow-up, as the iPhone's Follow up opens it; on the board, the Actions menu takes a follow-up" html: (view send-box designfu "/followup/900000" "Follow up on this")}
    ]
    "clanker-terminal" => [
      {label: "at the right end of the row, beside the threads: the clanker's harness asks before it runs a command for the thread it works on, and a click on the column lets you answer it there" tail: (clanker-sample) frames: {|b| [
        (req "Back up the photos to the NAS every night." 8)
        (resp ($b + 1) "Setting up the nightly backup." 6 --status in-flight --steps (step-list ["Mount the NAS" "Schedule the copy"] 1))
      ] }}
      {label: "selected, not focused: L from the last thread makes it the column you're on, and the board's keys still work, D doubling it as any column; its name is dim and its cursor hollow, and the footer says Enter types in it" tail: (clanker-input) after: (clanker-foot) frames: {|b| [
        (req "Back up the photos to the NAS every night." 8)
        (resp ($b + 1) "The nightly backup copies the photos to the NAS at 2:00." 6)
      ] }}
      {label: "focused, after Enter or a click in it: every key goes to its terminal, Escape too; its name is lit, a ring goes round it, and its cursor is solid. Cmd or Ctrl and Enter, or a click outside it, give the keys back to the board" tail: (clanker-input --focused) after: (clanker-foot --focused) frames: {|b| [
        (req "Back up the photos to the NAS every night." 8)
        (resp ($b + 1) "The nightly backup copies the photos to the NAS at 2:00." 6)
      ] }}
      {label: "its program ended: the last screen stays, and a click starts a new one" tail: (clanker-sample --ended) frames: {|b| [
        (req "Back up the photos to the NAS every night." 8)
      ] }}
      {label: "this host's nu_plugin_ghostty is older than n3 needs, so the board has no terminals: the column says what gets them" tail: (terminal outdated-column) frames: {|b| [
        (req "Back up the photos to the NAS every night." 8)
      ] }}
      {label: "on the iPhone, Clanker at the top of every page opens it alone, filling the screen; a tap types into it" html: $'<div class="phone-frame">(clanker-sample)</div>'}
    ]
    "terminal" => [
      {label: "open, at nu's prompt in your home folder; Ctrl and the backquote again slide it away" html: (term-sample)}
      {label: "its program ended: the last screen stays, and the next opening starts a new one" html: (term-sample --ended)}
    ]
    "settings" => [
      {label: "a panel's settings: a slider, toggles, and a list with its actions" html: (view settings [
        {name: "Panel" rows: [{name: "opacity" html: '<input type="range" min="50" max="100" value="98"> 98%'}]}
        {name: "Shortcut" rows: [{name: "open the panel" html: '<button class="stack-tab">shift</button><button class="stack-tab" aria-current="true">ctrl</button><button class="stack-tab">alt</button><button class="stack-tab">command</button> + Space'}]}
        {name: "Password apps" rows: [
          {name: "not saved from" html: '<ul><li>Passwords <button class="stack-tab" aria-label="remove Passwords">✕</button></li><li>Keychain Access <button class="stack-tab" aria-label="remove Keychain Access">✕</button></li><li>pwSafe <button class="stack-tab" aria-label="remove pwSafe">✕</button></li><li>1Password <button class="stack-tab" aria-label="remove 1Password">✕</button></li><li>1Password 7 <button class="stack-tab" aria-label="remove 1Password 7">✕</button></li><li>Bitwarden <button class="stack-tab" aria-label="remove Bitwarden">✕</button></li><li>KeePassXC <button class="stack-tab" aria-label="remove KeePassXC">✕</button></li><li>Authy <button class="stack-tab" aria-label="remove Authy">✕</button></li></ul>'}
          {name: "add" html: '<button class="stack-tab">add Safari</button> <small>the app you were in</small>'}
          {name: "reset" html: '<button class="stack-tab">put back the defaults</button>'}
          {name: "note" html: "<small>Copies in these apps stay in the panel for a minute. Private keys, login tokens, card numbers and sign-in codes aren't saved from any app.</small>"}
        ]}
      ])}
    ]
    "stack-diff" => [
      {label: "a stack against its rewrite, at /diff/<a>/<b>/: a document with words changed, a list item taken out, a document only the rewrite has, and one it dropped" diff: {
        a: {id: 990100 name: "Keys" clips: [
          {id: 990101 text: "## Keys\n\nn3 keys each message by its name, so a renamed message loses its translations."}
          {id: 990102 text: "## Steps\n\n- Read the names\n- Match each to its key\n- Write the table"}
          {id: 990103 text: "## Open\n\nWhether plural forms get keys of their own."}
        ]}
        b: {id: 990200 name: "Keys, rewritten" clips: [
          {id: 990201 text: "## Keys\n\nn3 keys each message by a stable id, so a renamed message keeps its translations."}
          {id: 990202 text: "## Steps\n\n- Read the names\n- Write the table"}
          {id: 990204 text: "## Plurals\n\nEach plural form is a message of its own, with its own key."}
        ]}
      }}
    ]
    "tabs" => [
      {label: "stacks shown, newest first, each counting its open threads; an xs PR's tab is cut to its number; then a thread in no stack, by its name" part: "tabs" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys" at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1)] at: (ago 30)}}
        (req "Which projects key messages by name?" 20 --page $"/stacks/($b + 2)/")
        {topic: "n3.clip" meta: {type: "Markdown" text: "Status" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "xs #214 docs: the page's contents on the right" clips: [($b + 4)] at: (ago 10)}}
        (req "can you see this crazy flickering?" 8)
        {topic: "n3.title" meta: {task: ($b + 6) name: "Column flicker, fixed"}}
      ] }}
      {label: "a draft: what you typed in the Actions menu on a column and didn't send waits for that column, and its tab shows a pencil; here the xs #214 stack holds one" part: "tabs" drafts: {|b| [$"s($b + 5)"]} frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys" at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1)] at: (ago 30)}}
        (req "Which projects key messages by name?" 20 --page $"/stacks/($b + 2)/")
        {topic: "n3.clip" meta: {type: "Markdown" text: "Status" at: (ago 10)}}
        {topic: "n3.stack" meta: {name: "xs #214 docs: the page's contents on the right" clips: [($b + 4)] at: (ago 10)}}
        (req "can you see this crazy flickering?" 8)
        {topic: "n3.title" meta: {task: ($b + 6) name: "Column flicker, fixed"}}
      ] }}
      {label: "a stack in focus (Shift-click its tab, or F): its tab pressed in the brand's colour, and the only tab, as focus shows one stack and its threads" part: "tabs" focus: {|b| $"s($b + 2)"} frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: "## Keys" at: (ago 30)}}
        {topic: "n3.stack" meta: {name: "http-nu internationalisation" clips: [($b + 1)] at: (ago 30)}}
        (req "Which projects key messages by name?" 20 --page $"/stacks/($b + 2)/")
        (req "can you see this crazy flickering?" 8)
      ] }}
    ]
    "first-run" => [
      {label: "a new board: its one stack, Getting started" frames: {|b| [
        {topic: "n3.clip" meta: {type: "Markdown" text: (open --raw $START) at: (ago 1)}}
        {topic: "n3.stack" meta: {name: "Getting started" clips: [($b + 1)] at: (ago 1)}}
      ] }}
      {label: "a board with nothing open" focus: {|b| "-cleared,-stashed"} frames: {|b| [
        (req "Set up the board." 20)
        (resp ($b + 1) "Ready." 18)
        {topic: "n3.tag" meta: {target: $"($b + 1)" tag: cleared on: true}}
      ] }}
    ]
    _ => []
  }
}

# What each built-in render draws, said on its story; another type's
# render is named only.
const RENDERS = {
  markdown: {default: "the text drawn as Markdown, any HTML in it shown as text, as examples in a document must" source: "the text as written"}
  html: {default: "the text drawn as Markdown with its HTML drawn too, as a pull request's status draws its badges" source: "the text as written, HTML and all"}
  diff: {default: "the diff coloured, under the file's own head" ignore-whitespace: "the same with a line that only moved sideways drawn as no change, its counts of what is left; offered where the board has both of the file's texts, and drawn whole where it hasn't" source: "the text as written"}
  files: {default: "its stack's file diffs as a treemap, a box for each by its lines changed, those still to view or all of them; a pull request's stack has one under its table of lines by area" source: "the text as written, which is the map's heading"}
}
const TYPE_SAMPLE = "## A heading\n\n**A bold lead-in**, a [link](https://github.com/cablehead/n3), and <span class=\"badge st-ok\">a badge</span> written in HTML."

# One story for each render of each type, the document naming its render in an
# n3.render frame, as POST /render appends one, then a document naming a render
# its type lacks.
def type-stories []: nothing -> list {
  let clip = {|b, type, render| [
    ...(if $type == diff { let i = indented $b; [$i.0 $i.5] } else if $type == files { [{topic: "n3.clip" meta: {type: files text: "## Files by lines changed" at: (ago 10)}} ...(indented ($b + 1) | where topic == n3.clip)] } else { [{topic: "n3.clip" meta: {type: $type text: $TYPE_SAMPLE at: (ago 10)}}] })
    {topic: "n3.stack" meta: {name: $"($type), ($render)" clips: (if $type == files { 1..5 | each {|i| $b + $i } } else { [($b + 1)] }) at: (ago 10)}}
  ] | append (if $render == "default" { [] } else { [{topic: "n3.render" meta: {clip: ($b + 1) render: $render at: (ago 5)}}] }) }
  types | transpose type renders | each {|t|
    $t.renders | columns | sort-by {|r| $r != "default" } | each {|r|
      let says = $RENDERS | get -o $t.type | get -o $r
      {label: $"($t.type), ($r)(if $says == null { '' } else { ': ' + $says })" frames: {|b| do $clip $b $t.type $r }}
    }
  } | flatten | append {label: "a document naming a render its type lacks, here html's chart: its type's default" frames: {|b| do $clip $b html chart }}
}

export const FILTERS = [
  {label: "the usual board: not cleared, not stashed" q: "-cleared,-stashed"}
  {label: "a tag picked: n3's threads and stacks, stashed ones too" q: "n3,-cleared"}
  {label: "a focus (F): one stack and its open threads, the chip named for it" q: "s212,-cleared,-stashed"}
  {label: "everything put away for one project" q: "xs,stashed"}
  {label: "no filter: every thread and stack" q: ""}
]

# A stack of diffs with whitespace changes: a block wrapped in an if, a
# file only indented, a file only added to, and one the board has no texts for.
def indented [b: int]: nothing -> list {
  let file = {|p, hunk| {topic: "n3.clip" meta: {type: "diff" text: $"```diff\ndiff --git a/($p) b/($p)\n--- a/($p)\n+++ b/($p)\n($hunk)\n```" at: (ago 10)}} }
  [
    (do $file "src/tabs/width.rs" "@@ -1,4 +1,6 @@\n fn width(tabs: &[Tab]) -> u32 {\n-    let gap = 4;\n-    tabs.iter().map(|t| t.width + gap).sum()\n+    if tabs.is_empty() { 0 } else {\n+        let gap = 8;\n+        tabs.iter().map(|t| t.width + gap).sum()\n+    }\n }")
    (do $file "src/tabs/wait.rs" "@@ -1,3 +1,3 @@\n fn wait() {\n-  now();\n+    now();\n }")
    (do $file "src/tabs/strip.rs" "@@ -1,2 +1,3 @@\n use crate::store;\n+use crate::width;\n fn main() {}")
    (do $file "Cargo.lock" "@@ -1 +1 @@\n-version = 3\n+version = 4")
    {topic: "n3.stack" meta: {name: "tabs #15 fix: a strip with no tabs has no width" clips: [($b + 1) ($b + 2) ($b + 3) ($b + 4)] at: (ago 10)}}
    {topic: "n3.sides" meta: {clip: ($b + 1) path: "src/tabs/width.rs" old: "fn width(tabs: &[Tab]) -> u32 {\n    let gap = 4;\n    tabs.iter().map(|t| t.width + gap).sum()\n}\n" new: "fn width(tabs: &[Tab]) -> u32 {\n    if tabs.is_empty() { 0 } else {\n        let gap = 8;\n        tabs.iter().map(|t| t.width + gap).sum()\n    }\n}\n"}}
    {topic: "n3.sides" meta: {clip: ($b + 2) path: "src/tabs/wait.rs" old: "fn wait() {\n  now();\n}\n" new: "fn wait() {\n    now();\n}\n"}}
  ]
}

# A document carries its text, as no store holds it.
export def board [b: int, frames: list]: nothing -> record {
  $frames | reduce --fold (fold empty | update n $b) {|f, acc|
    let next = $acc | fold step ($f | insert hash null)
    # both texts of a made-up file, as the store's frame holds them
    let next = if $f.topic != "n3.sides" { $next } else { $next | update clips { update ($f.meta.clip | into string) { update sides { merge {cas: $"design-($f.meta | to json -r | hash md5)" file: ($f.meta | select path old new)} } } } }
    let k = if $f.topic == "n3.clip" { $next.n | into string } else if $f.topic == "n3.clip.update" { $f.meta.id | into string } else { null }
    if $k == null { $next } else { $next | update clips { update $k { let c = $in; let vs = $c.versions? | default [{}]; $c | upsert text $f.meta.text | upsert versions ($vs | update (($vs | length) - 1) { upsert text $f.meta.text }) } } }
  }
}

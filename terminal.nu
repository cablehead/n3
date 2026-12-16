# The board's terminals: programs nu_plugin_ghostty holds in the board's
# server, each by name. The drop-down is the person's own, for their own
# commands, which Ctrl+` slides over the board (n3 #5693). The engine's is
# the board's last column, at the right end of the row, and the iPhone's
# /engine page, and engine relaunch types into it (n3 #6918). Each runs while
# nothing shows it, and every page shows the same one. The board has them
# only when http-nu loaded the plugin, which engine start does when this host
# has it (N3_GHOSTTY, or local/nu_plugin_ghostty).
#
# The page holds no terminal: the plugin's own element, <ghostty-term>,
# asks for the rows it shows, as HTML (GET /term/win, /term/engine/win), and
# posts keys, the mouse and the wheel (POST /term/input, /term/engine/input).
# Each write of a program is a tick on the page's own stream (serve.nu's
# /sse), sent only while the page shows that terminal.

# Whether http-nu loaded the plugin, at a version that hands out its
# element's files (files, below).
export def on []: nothing -> bool { scope commands | where name in ["ghostty spawn" "ghostty asset"] | length | $in == 2 }

# The files of the plugin's element, <ghostty-term>, as the plugin was built
# with them, so the page's element always matches the plugin that draws its
# rows. The board serves each at /ghostty/<name>.
export def files []: nothing -> list<record<name: string, body: string, type: string>> {
  ghostty assets | each {|n|
    let type = match ($n | path parse | get extension) { "js" => "text/javascript; charset=utf-8", "css" => "text/css; charset=utf-8", _ => "text/plain; charset=utf-8" }
    {name: $n body: (ghostty asset $n) type: $type}
  }
}

# Each terminal's topic in the store. The drop-down's is the one the board's
# only terminal had, so a board that reloads into this keeps it.
const TOPICS = {drop: "term.handle" engine: "term.engine.handle"}

# The handle of the terminal opened last by that name, its program running
# or not. It is kept in the store, as a page's request can't keep it. Where
# the board loads the plugin through nu-plugin-server (engine.nu
# terminal-plugin), the plugin outlives the board and the handle still names
# its terminal after a restart. Otherwise the plugin's handles start again at
# 1 when the board restarts, so a handle the store kept from before then
# names no terminal.
def last-handle [name: string]: nothing -> any { .cat -T ($TOPICS | get $name) | last | get meta?.h? }

def info [h: any]: nothing -> any { if $h == null { null } else { try { $h | ghostty info } catch { null } } }

# The terminal by that name, its program running, or a new one when none
# runs: none yet, or its program ended, whose terminal goes. Gives its
# handle, whether it is new, and the palette its rows' colours name.
export def start [name: string]: nothing -> record {
  let old = last-handle $name
  let i = info $old
  let h = if $i != null and $i.alive { $old } else {
    if $i != null { try { $old | ghostty close } }
    # nu, in your home folder, unless N3_TERMINAL names another command:
    # the contract's boards run nu without your config or history. The
    # engine's runs under a shell named n3-engine, which engine relaunch
    # finds it by, as the plugin names no terminal's process. The exit keeps
    # that shell from handing itself to nu.
    let shell = $env.N3_TERMINAL? | default "nu"
    let cmd = if $name == engine { ["sh" "-c" $'cd "$HOME" && ($shell); exit $?' "n3-engine"] } else { ["sh" "-c" $'cd "$HOME" && exec ($shell)'] }
    let h = ghostty spawn $cmd --cols 100 --rows 30
    null | .append ($TOPICS | get $name) --ttl last:1 --meta {h: $h} | ignore
    $h
  }
  {term: $h fresh: ($h != $old) palette: ($h | ghostty palette)}
}

# Rows top to top + h as HTML, or {unchanged: true} when fp still names
# them, with whether the program runs and, once it ended, its exit code.
# Null when there is no terminal by that name.
export def window [name: string, q: record]: nothing -> any {
  let h = last-handle $name
  let i = info $h
  if $i == null { return null }
  $h | ghostty window ($q.top? | default 0 | into int) ($q.h? | default 30 | into int) --fp ($q.fp? | default "")
  | merge {alive: $i.alive} | merge (if $i.code? == null { {} } else { {code: $i.code} })
}

# The page's input, a frame a line: keys, text, a paste, its size, the
# mouse, and focus. Nothing reaches a program that ended.
export def input [name: string, body: string]: nothing -> bool {
  let h = last-handle $name
  if not (info $h | get -o alive | default false) { return false }
  $body | lines | where {|l| $l != "" } | each {|l|
    let f = $l | from json
    match $f.t {
      "key" => { $h | ghostty key $f.code --text ($f.key? | default "") --mods ($f.mods? | default 0) }
      "text" => { $h | ghostty input $f.s }
      "paste" => { $h | ghostty paste $f.s }
      "resize" => { $h | ghostty resize $f.cols $f.rows }
      "mouse" => { $h | ghostty mouse $f.kind --button ($f.button? | default "") --x $f.x --y $f.y --mods ($f.mods? | default 0) }
      "focus" => { $h | ghostty focus $f.on }
      _ => null
    }
  } | ignore
  true
}

# Every terminal's changes, read from the plugin once for the whole board and
# handed on as n3.termtick on the bus, which each page's stream follows. The
# plugin keeps at most 16 such streams, and frees one only when a terminal
# writes after its reader has gone. When each page's stream read the plugin
# itself, 16 page loads used them up, and every page after failed to draw
# (n3 #5693). It starts as the board loads; a second call finds it running.
export def follow []: nothing -> nothing {
  if (job list | where description? == "n3-termtick" | is-not-empty) { return }
  job spawn --description "n3-termtick" { ghostty changes --all | each {|t| $t | .bus pub "n3.termtick" } } | ignore
}

# The terminals' ticks for page vid's stream: one each time a program
# writes, and a last one when it ends, each {term seq total base gen rows
# alive code?}, term its handle. The page's last report of what it shows
# (POST /term/shows/<vid>) names the handle of each terminal it shows: term
# the drop-down's, sent as the termtick signal, and eng the engine's, sent as
# engtick. The page hands each to its element as a ghostty-tick event
# (www/term.js). It is a report of its own, apart from the page's report of
# its columns (POST /view), so the engine's column coming into view as the
# row slides sends no second report of where the slide stops. They skip the
# board's settle, which waits 50 ms after each change of the columns, so a
# key's echo isn't held behind it.
export def ticks [vid: string]: nothing -> any {
  null | interleave { .bus sub "n3.termtick" | each {|e| {tick: $e.value} } } { .bus sub "n3.termview" | where {|e| ($e.value.v? | default "") == $vid } | each {|e| {view: $e.value} } }
  | generate {|ev, st|
    if $ev.view? != null {
      # a report older than the last one taken came in late
      if $ev.view.seq <= $st.seq { return {out: [] next: $st} }
      return {out: [] next: ($ev.view | select term eng seq)}
    }
    let h = $ev.tick.term? | default "" | into string
    let out = [(if $h == $st.term { {termtick: ($ev.tick | to json -r)} }) (if $h == $st.eng { {engtick: ($ev.tick | to json -r)} })] | compact
    {out: $out next: $st}
  } {term: "" eng: "" seq: 0}
  | flatten
}

# The engine's terminal as the board's last column, and as the iPhone's
# /engine page: its name, then the terminal, which <n3-engine> (www/term.js)
# opens once the column comes into view. The board's redraws leave it alone
# (data-ignore-morph), as the page fills it. /design passes rows of its own
# and the palette they name.
export def column [rows: string = "", --style: string = ""]: nothing -> string {
  let style = if $style == "" { "" } else { $' style="($style)"' }
  $'<n3-engine id="engine-col" class="engine-col" data-ignore-morph role="region" aria-label="the engine&apos;s terminal"($style)><p class="stack-head"><b>Engine</b></p><div class="engine-term">($rows)</div></n3-engine>'
}

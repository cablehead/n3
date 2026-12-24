# The board's terminals: programs nu_plugin_ghostty holds in the board's
# server, each by name (n3 #7703). quake, the drop-down, is the person's own,
# for their own commands, which Ctrl+` slides over the board (n3 #5693).
# engine is the engine's: the board's last column, at the right end of the
# row, and the iPhone's /engine page, and engine relaunch types into it (n3
# #6918). Each runs while
# nothing shows it, and every page shows the same one. The board has them
# only when http-nu loaded the plugin, which engine start does when this host
# has it (N3_GHOSTTY, or local/nu_plugin_ghostty).
#
# The page holds no terminal: the plugin's own element, <ghostty-term>,
# asks for the rows it shows, as HTML (GET /term/win, /term/engine/win), and
# posts keys, the mouse and the wheel (POST /term/input, /term/engine/input).
# Each write of a program is a tick on the page's own stream (serve.nu's
# /sse), sent only while the page shows that terminal.

# Whether http-nu loaded the plugin, at a version that opens terminals by
# name (v0.3.0 on).
export def on []: nothing -> bool { scope commands | where name == "ghostty open" | is-not-empty }

# What the board says where this host's plugin is older, and opens none by
# name. engine start doesn't load it (N3_GHOSTTY_OUTDATED), as this file's
# calls don't parse against its commands, and the board wouldn't start.
const OUTDATED = "The board has no terminals: its nu_plugin_ghostty is older than this n3 needs. Run engine fetch nu_plugin_ghostty, then engine reload. The reload ends what still runs in the old terminals, an engine in one too."

# OUTDATED where that is so, or "".
export def outdated []: nothing -> string {
  if ($env.N3_GHOSTTY_OUTDATED? | is-empty) { "" } else { $OUTDATED }
}

# The files of the plugin's element, <ghostty-term>, as the plugin was built
# with them, so the page's element always matches the plugin that draws its
# rows. The board serves each at /ghostty/<name>.
export def files []: nothing -> list<record<name: string, body: string, type: string>> {
  ghostty assets | each {|n|
    let type = match ($n | path parse | get extension) { "js" => "text/javascript; charset=utf-8", "css" => "text/css; charset=utf-8", _ => "text/plain; charset=utf-8" }
    {name: $n body: (ghostty asset $n) type: $type}
  }
}

def info [name: string]: nothing -> any { try { ghostty info $name } catch { null } }

# The terminal by that name, as it is while its program runs, or with a new
# program when none does. The plugin knows it by the name, so the board keeps
# nothing about it: where the board loads the plugin through nu-plugin-server
# (engine.nu terminal-plugin), the plugin outlives the board, and the name
# still opens the same terminal after a restart. Gives when its program
# started, later for each new one, and the palette its rows' colours name.
export def start [name: string]: nothing -> record {
  # nu, in your home folder, unless N3_TERMINAL names another command:
  # the contract's boards run nu without your config or history. The
  # engine's runs under a shell named n3-engine, which engine relaunch
  # finds it by, as the plugin names no terminal's process. The exit keeps
  # that shell from handing itself to nu.
  let shell = $env.N3_TERMINAL? | default "nu"
  let cmd = if $name == engine { ["sh" "-c" $'cd "$HOME" && ($shell); exit $?' "n3-engine"] } else { ["sh" "-c" $'cd "$HOME" && exec ($shell)'] }
  let t = ghostty open $name $cmd --cols 100 --rows 30
  {started: (ghostty info $t).started palette: (ghostty palette $t)}
}

# Rows top to top + h as HTML, or {unchanged: true} when fp still names
# them, with whether the program runs and, once it ended, its exit code.
# Null when there is no terminal by that name.
export def window [name: string, q: record]: nothing -> any {
  let i = info $name
  if $i == null { return null }
  ghostty window $name ($q.top? | default 0 | into int) ($q.h? | default 30 | into int) --fp ($q.fp? | default "")
  | merge {alive: $i.alive} | merge (if $i.code? == null { {} } else { {code: $i.code} })
}

# The page's input, a frame a line: keys, text, a paste, its size, the
# mouse, and focus. Nothing reaches a program that ended.
export def input [name: string, body: string]: nothing -> bool {
  if not (info $name | get -o alive | default false) { return false }
  $body | lines | where {|l| $l != "" } | each {|l|
    let f = $l | from json
    match $f.t {
      "key" => { ghostty key $name $f.code --text ($f.key? | default "") --mods ($f.mods? | default 0) }
      "text" => { $f.s | ghostty input $name }
      "paste" => { $f.s | ghostty paste $name }
      "resize" => { ghostty resize $name $f.cols $f.rows }
      "mouse" => { ghostty mouse $name $f.kind --button ($f.button? | default "") --x $f.x --y $f.y --mods ($f.mods? | default 0) }
      "focus" => { ghostty focus $name $f.on }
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
# writes, and a last one when it ends, each {term started seq total base gen
# rows alive code?}, term its name and started its program's start. The
# page's last report (POST /term/shows/<vid>) says which it shows: quake, the
# drop-down, whose ticks go as the termtick signal, and engine, whose ticks
# go as engtick. The page hands each to its element as a ghostty-tick event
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
      return {out: [] next: ($ev.view | select quake engine seq)}
    }
    let t = $ev.tick.term
    let out = [(if $t == quake and $st.quake { {termtick: ($ev.tick | to json -r)} }) (if $t == engine and $st.engine { {engtick: ($ev.tick | to json -r)} })] | compact
    {out: $out next: $st}
  } {quake: false engine: false seq: 0}
  | flatten
}

# The engine's terminal as the board's last column, and as the iPhone's
# /engine page: its name, then the terminal, which <n3-engine> (www/term.js)
# opens once the column comes into view. The board's redraws leave it alone
# (data-ignore-morph), as the page fills it. /design passes rows of its own
# and the palette they name.
export def column [rows: string = "", --style: string = ""]: nothing -> string {
  engine-col $'<div class="engine-term">($rows)</div>' $style
}

# The engine's column where the plugin is older than the board needs: a card
# that says so, where the terminal would stand.
export def outdated-column []: nothing -> string {
  engine-col $'<article class="card response"><div class="text md"><p>($OUTDATED)</p></div></article>'
}

# The engine's column as this board shows it: its terminal, or why it has
# none, or "" where the board loaded no plugin.
export def shown []: nothing -> string {
  if (on) { return (column) }
  if (outdated) == "" { "" } else { outdated-column }
}

def engine-col [body: string, style: string = ""]: nothing -> string {
  let style = if $style == "" { "" } else { $' style="($style)"' }
  $'<n3-engine id="engine-col" class="engine-col" data-ignore-morph role="region" aria-label="the engine&apos;s terminal"($style)><p class="stack-head"><b>Engine</b></p>($body)</n3-engine>'
}

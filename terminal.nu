# The board's one terminal (n3 #5693): a program nu_plugin_ghostty holds in
# the board's server, shown in the drop-down that Ctrl+` slides over the
# board. It runs while the drop-down is away, and every page shows the same
# one. The board has it only when http-nu loaded the plugin, which engine
# start does when this host has it (N3_GHOSTTY, or local/nu_plugin_ghostty).
#
# The page holds no terminal: it asks for the rows it shows, as HTML
# (GET /term/win), and posts keys (POST /term/input). Each write of the
# program is a tick on the page's own stream (serve.nu's /sse), sent only
# while the page shows the drop-down.

# Whether http-nu loaded the plugin.
export def on []: nothing -> bool { scope commands | where name == "ghostty spawn" | is-not-empty }

# The handle of the terminal opened last, its program running or not. It is
# kept in the store, as a page's request can't keep it. Where the board loads
# the plugin through nu-plugin-server (engine.nu terminal-plugin), the plugin
# outlives the board and the handle still names its terminal after a restart.
# Otherwise the plugin's handles start again at 1 when the board restarts, so
# a handle the store kept from before then names no terminal.
def last-handle []: nothing -> any { .cat -T term.handle | last | get meta?.h? }

def info [h: any]: nothing -> any { if $h == null { null } else { try { $h | ghostty info } catch { null } } }

# The terminal, its program running, or a new one when none runs: none yet,
# or its program ended, whose terminal goes. Gives its handle, whether it is
# new, and the palette its rows' colours name.
export def start []: nothing -> record {
  let old = last-handle
  let i = info $old
  let h = if $i != null and $i.alive { $old } else {
    if $i != null { try { $old | ghostty close } }
    # nu, in your home folder, unless N3_TERMINAL names another command:
    # the contract's boards run nu without your config or history
    let h = ghostty spawn ["sh" "-c" $'cd "$HOME" && exec ($env.N3_TERMINAL? | default "nu")'] --cols 100 --rows 30
    null | .append term.handle --ttl last:1 --meta {h: $h} | ignore
    $h
  }
  {term: $h fresh: ($h != $old) palette: ($h | ghostty palette)}
}

# Rows top to top + h as HTML, or {unchanged: true} when fp still names
# them, with whether the program runs and, once it ended, its exit code.
# Null when there is no terminal.
export def window [q: record]: nothing -> any {
  let h = last-handle
  let i = info $h
  if $i == null { return null }
  $h | ghostty window ($q.top? | default 0 | into int) ($q.h? | default 30 | into int) --fp ($q.fp? | default "")
  | merge {alive: $i.alive} | merge (if $i.code? == null { {} } else { {code: $i.code} })
}

# The page's input, a frame a line: keys, text, a paste, its size, the
# mouse, and focus. Nothing reaches a program that ended.
export def input [body: string]: nothing -> bool {
  let h = last-handle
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

# The terminal's ticks for page vid's stream: one each time its program
# writes, and a last one when it ends, each {term seq total base gen rows
# alive code?}, term its handle. They go only while the page's last report (POST /view) says it
# shows the drop-down, each as the termtick signal, which the page hands its
# element (www/term.js). They skip the board's settle, which waits 50 ms after
# each change of the columns, so a key's echo isn't held behind it.
export def ticks [vid: string]: nothing -> any {
  null | interleave { .bus sub "n3.termtick" | each {|e| {tick: $e.value} } } { .bus sub "n3.view" | where {|e| ($e.value.v? | default "") == $vid } | each {|e| {view: $e.value} } }
  | generate {|ev, st|
    if $ev.view? != null {
      # a report older than the last one taken came in late
      if $ev.view.seq <= $st.seq { return {out: [] next: $st} }
      return {out: [] next: {on: ($ev.view.term? | default false) seq: $ev.view.seq}}
    }
    {out: (if $st.on { [{termtick: ($ev.tick | to json -r)}] } else { [] }) next: $st}
  } {on: false seq: 0}
  | flatten
}

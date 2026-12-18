// The board's terminals (terminal.nu): the drop-down, the person's own,
// which Ctrl and the backquote slide down over the top of the board and away
// (n3 #5693), and the engine's, the board's last column and the iPhone's
// /engine page (n3 #6918). Each is the board server's: this page holds only
// the rows it shows.
//
// Each is drawn by <ghostty-term>, nu_plugin_ghostty's own element, which
// the board serves from the plugin it runs (/ghostty/ghostty-term.js): the
// drop-down's as <ghostty-term src="/term" pane="drop">, the engine's as
// <ghostty-term src="/term/engine" pane="engine">. It opens no stream of its
// own: the page's stream sends a tick each time the program writes, while
// the page shows that terminal, as the termtick signal for the drop-down and
// engtick for the engine's, and the page hands each to its element as a
// ghostty-tick event. The element asks for the rows in view and a screenful
// either side (GET {src}/win), and posts keys, text, pastes, the mouse and
// the wheel, its size and focus (POST {src}/input).

// What the page shows of the board's terminals, for its stream: the handle
// of each it shows, or '' for none, posted to POST /term/shows/<view> when
// that changes, and again each time the page's stream opens, as a new stream
// knows nothing yet. The stream sends the ticks of those it names
// (terminal.nu ticks). The board's page and the iPhone's each name their view
// in data-view.
const shows = (() => {
  let sent = '', seq = 0;
  const now = () => ({term: document.querySelector('#term-drop.open ghostty-term')?.getAttribute('term') || '', eng: window.n3EngShown?.() || ''});
  const tell = (again) => {
    const v = document.querySelector('[data-view]')?.dataset.view, m = JSON.stringify(now());
    if (!v || (m === sent && again !== true)) return;
    sent = m;
    fetch(`/term/shows/${v}`, {method: 'POST', body: JSON.stringify({...now(), seq: ++seq})}).catch(() => {});
  };
  const opened = window.n3OnOpen;
  window.n3OnOpen = () => { opened?.(); tell(true); };
  return tell;
})();

// A terminal of the board's, for the terminal whose handle is term. Once its
// program ends, its note says how to start a new one (again).
const termEl = (src, pane, term, again) => {
  const t = document.createElement('ghostty-term');
  t.setAttribute('src', src); t.setAttribute('pane', pane); t.setAttribute('term', term);
  // On a Mac, left Option sends Alt (zellij's Alt-hjkl) and right Option
  // still types a layout's glyphs; a plugin before option-as-alt ignores it
  t.setAttribute('option-as-alt', 'left');
  t.addEventListener('ghostty-ended', (e) => e.detail.note.append(` ${again}`));
  return t;
};
// A new program is a new terminal: the rows of the one that ended go.
const stale = (el, r) => r.fresh || !el || el.getAttribute('term') !== String(r.term);
// A tick from the page's stream goes to the element showing its terminal
// only: closing one whose program ended can send a last tick of its own
// after its successor is drawn.
const tick = (el, s) => {
  if (!s || !el) return;
  try {
    const t = JSON.parse(s);
    if (String(t.term) === el.getAttribute('term')) document.dispatchEvent(new CustomEvent('ghostty-tick', {detail: {...t, pane: el.getAttribute('pane')}}));
  } catch {}
};
// The page that shows a terminal last sets its size, as every page shows the
// same one: focus takes it back from another page that showed it last.
document.addEventListener('focusin', (e) => e.target.closest?.('ghostty-term')?.fit?.());

// The drop-down: Ctrl and the backquote, on any keyboard, open it and close
// it. Opening starts the terminal's program when none runs, and tells the
// page's stream to send its ticks; closing tells it to stop, and gives the
// focus back to where it was.
(() => {
  const drop = document.getElementById('term-drop');
  if (!drop) return;
  const term = () => drop.querySelector('ghostty-term');
  let back = null;
  const open = async () => {
    back = document.activeElement;
    drop.classList.add('open');
    try {
      const r = await (await fetch('/term/open', {method: 'POST'})).json();
      if (!document.getElementById('term-palette')) document.head.insertAdjacentHTML('beforeend', r.palette.replace('<style', '<style id="term-palette"'));
      if (stale(term(), r)) { term()?.remove(); drop.append(termEl('/term', 'drop', r.term, 'Close the terminal and open it again to start a new one.')); }
    } catch {}
    shows();
    if (!drop.classList.contains('open')) return;
    term()?.fit?.(true);
    term()?.park?.();
  };
  const close = () => {
    drop.classList.remove('open');
    shows();
    if (drop.contains(document.activeElement)) document.activeElement.blur();
    if (back?.isConnected && back !== document.body) back.focus({preventScroll: true});
  };
  addEventListener('keydown', (e) => {
    if (!e.ctrlKey || e.altKey || e.metaKey || e.code !== 'Backquote') return;
    e.preventDefault(); e.stopImmediatePropagation();
    drop.classList.contains('open') ? close() : open();
  }, true);
  window.n3TermTick = (s) => { if (drop.classList.contains('open')) tick(term(), s); };
})();

// The engine's terminal (n3 #6918): <n3-engine>, the board's last column, at
// the right end of the row, and the iPhone's /engine page. It opens as it
// comes into view, which starts its program when none runs, and opens again
// each time it comes back, so the page that shows it last sets its size.
// While it shows, the page's report names it (shows), and the page's stream
// sends its ticks as the engtick signal. Without its .engine-term box it
// does nothing, as on /design.
//
// As a pane of nu_plugin_ghostty's panes demo, it is focused or not (n3
// #6918). Focused, its terminal takes every key, Escape too. Unfocused, the
// board's keys work. A click or a tap in the column focuses it, and once its
// program ended starts a new one; on the board, so does Enter while it is the
// column you're on (niri.html). Cmd and Enter (Ctrl on a host without Cmd)
// focus it from there and unfocus it, and a click outside it unfocuses it.
class N3Engine extends HTMLElement {
  connectedCallback() {
    const box = this.querySelector('.engine-term');
    if (!box || this.io || box.querySelector('ghostty-term:not([src])')) return;
    const term = () => box.querySelector('ghostty-term'), board = !!document.getElementById('niri');
    let shown = false;
    window.n3EngShown = () => (shown && !document.hidden && term()?.getAttribute('term')) || '';
    const open = async () => {
      try {
        const r = await (await fetch('/term/engine/open', {method: 'POST'})).json();
        if (!document.getElementById('term-palette')) document.head.insertAdjacentHTML('beforeend', r.palette.replace('<style', '<style id="term-palette"'));
        if (stale(term(), r)) { term()?.remove(); box.append(termEl('/term/engine', 'engine', r.term, `${board ? 'Click' : 'Tap'} here to start a new one.`)); }
      } catch {}
      term()?.fit?.();
      shows();
    };
    // A slide along the row that brings it into view opens it once the row
    // stops: its work mid-slide held the footer back from the column it
    // follows (footer.here).
    const still = (f) => {
      const row = this.closest('#niri-cols');
      if (!row) return f();
      let t = 0;
      const go = () => { row.removeEventListener('scroll', wait); f(); };
      const wait = () => { clearTimeout(t); t = setTimeout(go, 150); };
      row.addEventListener('scroll', wait, {passive: true});
      wait();
    };
    this.io = new IntersectionObserver(([e]) => {
      const was = shown;
      shown = e.isIntersecting;
      if (shown && !was) still(() => { if (shown) open(); }); else shows();
    });
    this.io.observe(this);
    this.seen = () => { if (shown && !document.hidden) open(); else shows(); };
    document.addEventListener('visibilitychange', this.seen);
    this.enter = async () => { if (!term() || term().ended) await open(); term()?.park?.(); };
    this.addEventListener('click', this.enter);
    this.toggle = (e) => {
      // Cmd on a Mac, where Ctrl and Enter go to the terminal's program; Ctrl
      // where there's no Cmd key
      const mac = /Mac|iPhone|iPad/.test(navigator.platform);
      if (e.key !== 'Enter' || !(mac ? e.metaKey && !e.ctrlKey : e.ctrlKey && !e.metaKey) || e.altKey || e.shiftKey) return;
      const on = this.contains(document.activeElement);
      if (!on && !(this.classList.contains('here') && !e.target.closest?.('input, textarea, select, [contenteditable]'))) return;
      // before the page's own keys, which send Cmd and Enter to a card (cards.js)
      e.preventDefault(); e.stopImmediatePropagation();
      if (on) document.activeElement.blur(); else this.enter();
    };
    addEventListener('keydown', this.toggle, true);
    window.n3EngTick = (s) => tick(term(), s);
    if (board) return;
    // The iPhone's page fills the screen above the keyboard while it shows,
    // so the program's last rows stay in sight.
    const vv = window.visualViewport;
    const above = () => { document.documentElement.style.setProperty('--vvh', `${vv.height}px`); scrollTo(0, 0); };
    if (vv) { vv.addEventListener('resize', above); above(); }
  }

  disconnectedCallback() { this.io?.disconnect(); this.io = null; document.removeEventListener('visibilitychange', this.seen); removeEventListener('keydown', this.toggle, true); }
}
customElements.define('n3-engine', N3Engine);

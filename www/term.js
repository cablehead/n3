// The board's terminals (terminal.nu): the drop-down, the person's own,
// which Ctrl and the backquote slide down over the top of the board and away
// (n3 #5693), and the engine's, the board's last column and the iPhone's
// /engine page (n3 #6918). Each is the board server's: this page holds only
// the rows it shows.
//
// <n3-term src="/term"> is ghostty-term from nu_plugin_ghostty, made a plain
// custom element; the engine's is <n3-term src="/term/engine">. It opens no
// stream: the page's own stream sends a tick each time the program writes,
// while the page shows that terminal, as the termtick signal for the
// drop-down and engtick for the engine's, and the page hands it to tick(). It
// asks for the rows in view and a screenful either side by GET {src}/win, and
// posts keys, text, pastes, its size and focus as NDJSON frames to POST
// {src}/input. Without src it draws the rows it holds and does nothing else,
// as on /design.

// A key as the plugin takes it: the physical key, the character it made, and
// the modifiers (1 shift, 2 alt, 4 ctrl, 8 meta).
const NAMED = ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Home', 'End', 'PageUp', 'PageDown', 'Insert', 'Delete', 'Enter', 'Tab', 'Backspace', 'Escape'];
const keyFrame = (ev) => {
  if (['Shift', 'Control', 'Alt', 'Meta', 'CapsLock'].includes(ev.key)) return null;
  const mods = (ev.shiftKey ? 1 : 0) | (ev.altKey ? 2 : 0) | (ev.ctrlKey ? 4 : 0) | (ev.metaKey ? 8 : 0);
  if (ev.key.length === 1) {
    // Cmd and a letter is the browser's (copy, reload, ...).
    if (ev.metaKey) return null;
    // Option as compose gives a finished glyph: send the glyph.
    if (ev.altKey && !ev.ctrlKey) {
      const letter = /^Key([A-Z])$/.exec(ev.code)?.[1]?.toLowerCase();
      if (!(letter && ev.key.toLowerCase() === letter)) return {t: 'text', s: ev.key};
    }
    return {t: 'key', code: ev.code, key: ev.key, mods};
  }
  if (NAMED.includes(ev.key) || /^F\d+$/.test(ev.key)) return {t: 'key', code: ev.code || ev.key, key: '', mods};
  return null;
};

// A link the program sent itself (OSC 8) can carry any scheme, javascript:
// too: only web and mail links stay links, and each opens in a new tab.
const SAFE_HREF = /^(https?:\/\/|mailto:)/i;
const safeLinks = (root) => {
  for (const a of root.querySelectorAll('a[href]')) {
    if (SAFE_HREF.test(a.getAttribute('href').trim())) { a.target = '_blank'; a.rel = 'noopener'; } else a.removeAttribute('href');
  }
};

// Rows are padded with spaces to the terminal's width: a copy drops them.
document.addEventListener('copy', (ev) => {
  const sel = getSelection();
  if (!sel?.anchorNode?.parentElement?.closest('n3-term')) return;
  const text = sel.toString(), trimmed = text.split('\n').map((l) => l.replace(/[ \t]+$/, '')).join('\n');
  if (!text || trimmed === text) return;
  ev.clipboardData?.setData('text/plain', trimmed);
  ev.preventDefault();
});

// What the page shows of the board's terminals, for its stream: the handle
// of each it shows, or '' for none, posted to POST /term/shows/<view> when
// that changes, and again each time the page's stream opens, as a new stream
// knows nothing yet. The stream sends the ticks of those it names
// (terminal.nu ticks). The board's page and the iPhone's each name their view
// in data-view.
const shows = (() => {
  let sent = '', seq = 0;
  const now = () => ({term: document.querySelector('#term-drop.open n3-term')?.getAttribute('term') || '', eng: window.n3EngShown?.() || ''});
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

class N3Term extends HTMLElement {
  connectedCallback() {
    const src = this.getAttribute('src');
    if (!src || this.box) return;
    this.innerHTML = '<div class="scroll"><div class="spacer"></div><div class="win"></div><div class="cursor" hidden></div></div><textarea class="compose" aria-label="terminal input" autocapitalize="off" autocomplete="off" spellcheck="false"></textarea>';
    const box = this.box = this.querySelector('.scroll'), spacer = this.querySelector('.spacer'), win = this.querySelector('.win');
    const cursorEl = this.querySelector('.cursor'), ta = this.querySelector('.compose');

    // One row of the terminal's font, measured.
    let cell = null;
    const measure = () => {
      const probe = document.createElement('div');
      probe.textContent = 'M'.repeat(80);
      probe.style.cssText = 'position:absolute;visibility:hidden;white-space:pre';
      win.append(probe);
      const r = probe.getBoundingClientRect();
      probe.remove();
      return (cell = r.width && r.height ? {w: r.width / 80, h: r.height} : null);
    };
    const rowH = () => cell?.h || 18;

    // What the page holds: the terminal's rows kept and its size, the window
    // of rows held, row 0's id and the numbering it is in, and whether the
    // view follows the output.
    const st = {total: 0, rows: 0, cols: 0, top: -1, h: 0, fp: '', base: 0, gen: -1, cursor: null, stick: true, busy: false, again: false};
    const viewRows = () => Math.max(1, Math.ceil(box.clientHeight / rowH()));
    const activeTop = () => Math.max(0, st.total - st.rows);
    const wanted = () => { const n = viewRows(); return {top: Math.max(0, Math.floor(box.scrollTop / rowH()) - n), h: n * 3}; };
    const covers = (w) => st.top >= 0 && w.top >= st.top && w.top + w.h <= st.top + st.h + 1;
    const showsActive = () => st.top >= 0 && st.top + st.h > activeTop();

    let lastWrote = -1;
    const toBottom = () => { const max = Math.max(0, box.scrollHeight - box.clientHeight); if (box.scrollTop !== max) box.scrollTop = max; lastWrote = box.scrollTop; };
    // The cursor shows wherever the program shows it: solid while the
    // terminal is focused and takes the keys, hollow while it isn't, as
    // Ghostty draws it (www/common.css, n3 #6918).
    const drawCursor = () => {
      const c = st.cursor, show = !!(c && c.visible && !this.over);
      cursorEl.hidden = !show;
      if (!show) return;
      // The cursor's row is a row of the whole document, as the window's are.
      Object.assign(cursorEl.style, {top: c.y * rowH() + 'px', left: c.x * (cell?.w || 8) + 'px', width: (cell?.w || 8) + 'px', height: rowH() + 'px'});
    };
    // The rows held sit at their row; y, a pixel of the document, goes to
    // the top of the view.
    const place = (y) => {
      spacer.style.height = st.total * rowH() + 'px';
      win.style.top = Math.max(0, st.top) * rowH() + 'px';
      drawCursor();
      if (st.stick) toBottom();
      else if (y != null && Math.abs(box.scrollTop - y) > 1) { box.scrollTop = y; lastWrote = box.scrollTop; }
    };

    // Once the scrollback is full, each new row pushes the oldest out and
    // every row's number drops by one: base counts the rows pushed out, so
    // the window and a view scrolled back move up with them. A new gen means
    // the rows were numbered afresh, and nothing held can be trusted. Gives
    // the rows the view moves up by, or null when the numbering is new.
    const rebase = (base, gen) => {
      if (base == null) return 0;
      if (gen !== st.gen) { st.gen = gen; st.base = base; st.fp = ''; return null; }
      const d = base - st.base;
      if (d <= 0) return 0;
      st.base = base; st.top -= d;
      if (st.top < 0) { st.top = -1; st.fp = ''; }
      return d;
    };

    // Asking for rows: one request at a time, and a newer need waits for it.
    const fetchWindow = this.fetchWindow = async (force) => {
      if (st.busy) { st.again = true; return; }
      const w = wanted();
      if (!force && covers(w) && !showsActive() && !st.stick) return;
      st.busy = true;
      try {
        const same = w.top === st.top && w.h === st.h;
        const res = await fetch(`${src}/win?top=${w.top}&h=${w.h}` + (same && st.fp ? `&fp=${st.fp}` : ''));
        const r = res.ok ? await res.json() : null;
        if (r && !r.unchanged) {
          const d = rebase(r.base, r.gen);
          const y = box.scrollTop - (d || 0) * rowH();
          win.innerHTML = r.html;
          // The rows name their own font: the board's goes in its place.
          win.firstElementChild?.style.removeProperty('font-family');
          safeLinks(win);
          Object.assign(st, {top: r.top - (st.base - (r.base ?? st.base)), h: w.h, fp: r.fp, cols: r.cols, total: r.total, rows: r.rows, cursor: r.cursor});
          place(y);
        }
        if (r?.alive === false) ended(r.code);
      } catch {}
      st.busy = false;
      if (st.again) { st.again = false; fetchWindow(true); }
    };

    // A tick: the program wrote. Scrolled back into history, nothing in view
    // changed, unless the rows were numbered afresh or those held went.
    this.tick = (t) => {
      const d = rebase(t.base, t.gen);
      st.total = t.total; if (t.rows) st.rows = t.rows;
      place(st.stick ? null : box.scrollTop - (d || 0) * rowH());
      if (t.alive === false) return ended(t.code);
      if (d === null || st.top < 0) fetchWindow(true);
      else if (st.stick || showsActive()) fetchWindow(false);
    };

    // The program ended: its last screen stays, to read and copy, and keys
    // go nowhere. The next opening of the drop-down starts a new one, and a
    // click on the engine's (data-again says how).
    const ended = (code) => {
      if (this.over) return;
      this.over = true;
      this.classList.add('ended');
      const note = document.createElement('p');
      note.className = 'ended-note';
      note.textContent = `The program ended${code ? `, with exit code ${code}` : ''}. ${this.dataset.again || 'Close the terminal and open it again to start a new one.'}`;
      this.append(note);
      drawCursor();
    };

    // Input, in order: a frame a line, each batch awaited before the next.
    const queue = [];
    let sending = false;
    const send = (frame) => { if (this.over) return; queue.push(JSON.stringify(frame)); drain(); };
    const drain = async () => {
      if (sending) return;
      sending = true;
      while (queue.length) { try { await fetch(`${src}/input`, {method: 'POST', body: queue.splice(0).join('\n') + '\n'}); } catch {} }
      sending = false;
    };

    this.park = () => { const sel = getSelection(); if (sel && !sel.isCollapsed) return; ta.focus({preventScroll: true}); };
    this.addEventListener('click', this.park);
    // Focused, the terminal takes every key (focused, for its looks), and the
    // program is told. Focus takes the terminal's size back, from another
    // page that showed it last.
    const focused = (on) => { this.classList.toggle('focused', on); send({t: 'focus', on}); };
    this.addEventListener('focusin', () => { focused(true); fit(); });
    this.addEventListener('focusout', (ev) => { if (!this.contains(ev.relatedTarget)) focused(false); });
    let composing = false;
    ta.addEventListener('compositionstart', () => { composing = true; });
    ta.addEventListener('compositionend', (ev) => { composing = false; const s = ev.data || ta.value; ta.value = ''; if (s) send({t: 'text', s}); });
    // A key the keydown below doesn't take, as a phone's keyboard sends with
    // no key named (229), lands in the box: it goes as text.
    ta.addEventListener('input', () => { if (composing) return; const s = ta.value; ta.value = ''; if (s) send({t: 'text', s: s.replace(/\n/g, '\r')}); });
    this.addEventListener('keydown', (ev) => {
      if (ev.isComposing || ev.keyCode === 229 || composing) return;
      if (ev.ctrlKey && !ev.altKey && !ev.metaKey && ev.key === 'c' && getSelection().toString()) {
        navigator.clipboard.writeText(getSelection().toString()).catch(() => {}); ev.preventDefault(); return;
      }
      const frame = keyFrame(ev);
      if (!frame) return;
      // The board's own keys never see a key the terminal takes.
      ev.preventDefault(); ev.stopPropagation();
      ta.value = '';
      // Typing goes to the live output: follow it again.
      if (!st.stick) { st.stick = true; toBottom(); }
      send(frame);
    });
    this.addEventListener('paste', (ev) => { const s = ev.clipboardData?.getData('text'); if (!s) return; ev.preventDefault(); send({t: 'paste', s}); });

    // Scrolling up stops the following; back at the bottom, it follows again.
    box.addEventListener('scroll', () => {
      if (box.scrollTop !== lastWrote) st.stick = box.scrollTop >= box.scrollHeight - box.clientHeight - rowH();
      if (!covers(wanted())) fetchWindow(true);
    }, {passive: true});

    // The terminal takes the size of the box, in whole rows and columns. The
    // page that shows it last sets its size, as every page shows the same one:
    // a fit that finds the terminal at another page's size takes it back.
    let lastFit = null;
    const fit = this.fit = (again) => {
      if (!this.clientWidth || !this.clientHeight || !measure()) return;
      const cols = Math.max(20, Math.floor(box.clientWidth / cell.w)), rows = Math.max(5, Math.floor(this.clientHeight / cell.h));
      box.style.height = rows * cell.h + 'px';
      const other = (st.cols && st.cols !== cols) || (st.rows && st.rows !== rows);
      if (again || other || lastFit?.cols !== cols || lastFit?.rows !== rows) { lastFit = {cols, rows}; send({t: 'resize', cols, rows}); }
      place(null);
      fetchWindow(true);
    };
    let timer = null;
    this.ro = new ResizeObserver(() => { if (timer === null) fit(); clearTimeout(timer); timer = setTimeout(() => { timer = null; fit(); }, 80); });
    this.ro.observe(this);
    document.fonts.ready.then(() => fit());
  }

  disconnectedCallback() { this.ro?.disconnect(); }
}
customElements.define('n3-term', N3Term);

// The drop-down: Ctrl and the backquote, on any keyboard, open it and close
// it. Opening starts the terminal's program when none runs, and tells the
// page's stream to send its ticks; closing tells it to stop, and gives the
// focus back to where it was.
(() => {
  const drop = document.getElementById('term-drop');
  if (!drop) return;
  const term = () => drop.querySelector('n3-term');
  let back = null;
  const open = async () => {
    back = document.activeElement;
    drop.classList.add('open');
    try {
      const r = await (await fetch('/term/open', {method: 'POST'})).json();
      if (!document.getElementById('term-palette')) document.head.insertAdjacentHTML('beforeend', r.palette.replace('<style', '<style id="term-palette"'));
      // A new program is a new terminal: the rows of the one that ended go.
      if (r.fresh || !term()) { term()?.remove(); const t = document.createElement('n3-term'); t.setAttribute('src', '/term'); drop.append(t); }
      term().setAttribute('term', r.term);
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
  // Only the ticks of the terminal shown: closing one whose program ended
  // can send a last tick of its own after its successor is drawn.
  window.n3TermTick = (s) => {
    if (!s || !drop.classList.contains('open')) return;
    try { const t = JSON.parse(s), el = term(); if (el && String(t.term) === el.getAttribute('term')) el.tick(t); } catch {}
  };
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
// column you're on (niri.html). Cmd or Ctrl and Enter focus it from there
// and unfocus it, and a click outside it unfocuses it.
class N3Engine extends HTMLElement {
  connectedCallback() {
    const box = this.querySelector('.engine-term');
    if (!box || this.io || box.querySelector('n3-term:not([src])')) return;
    const term = () => box.querySelector('n3-term'), board = !!document.getElementById('niri');
    let shown = false;
    window.n3EngShown = () => (shown && !document.hidden && term()?.getAttribute('term')) || '';
    const open = async () => {
      try {
        const r = await (await fetch('/term/engine/open', {method: 'POST'})).json();
        if (!document.getElementById('term-palette')) document.head.insertAdjacentHTML('beforeend', r.palette.replace('<style', '<style id="term-palette"'));
        // a new program is a new terminal: the rows of the one that ended go
        if (r.fresh || !term()) {
          term()?.remove();
          const t = document.createElement('n3-term');
          t.setAttribute('src', '/term/engine');
          t.dataset.again = `${board ? 'Click' : 'Tap'} here to start a new one.`;
          box.append(t);
        }
        term().setAttribute('term', r.term);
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
    this.enter = async () => { if (!term() || term().over) await open(); term()?.park?.(); };
    this.addEventListener('click', this.enter);
    this.toggle = (e) => {
      if (e.key !== 'Enter' || !(e.metaKey || e.ctrlKey) || e.altKey || e.shiftKey) return;
      const on = this.contains(document.activeElement);
      if (!on && !(this.classList.contains('here') && !e.target.closest?.('input, textarea, select, [contenteditable]'))) return;
      // before the page's own keys, which send Cmd and Enter to a card (cards.js)
      e.preventDefault(); e.stopImmediatePropagation();
      if (on) document.activeElement.blur(); else this.enter();
    };
    addEventListener('keydown', this.toggle, true);
    window.n3EngTick = (s) => {
      if (!s) return;
      try { const t = JSON.parse(s), el = term(); if (el && String(t.term) === el.getAttribute('term')) el.tick(t); } catch {}
    };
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

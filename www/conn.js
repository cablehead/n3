// The connection's status and its round trip, beside the brand on the board
// and the iPhone (n3 #4065, #3886). templates/base.html and
// iphone/templates/index.html load this, each with #conn (.dot, .word, .ms).
// A page whose body has data-stream posts a beat every 3 seconds and times
// its echo back on the page's stream (window.n3Beat); any other page pings.
// It is slow past 600 ms on a beat or 300 ms on a ping, and not connected
// after two failures in a row, or at once when Datastar reports the stream
// failing.
(() => {
  const el = document.getElementById('conn');
  const word = el.querySelector('.word'), ms = el.querySelector('.ms');
  let misses = 0;
  // Diagnostics (n3 #2726): each step of this page's live stream, as the
  // browser saw it, kept in window.n3Diag and sent with the next heartbeat,
  // which the board writes to local/client.log. The page wraps fetch for its
  // stream only, to see the request go out, its answer, and how the answer's
  // body ends.
  const pageId = Math.random().toString(36).slice(2, 8), diag = window.n3Diag = [];
  let unsent = [];
  const note = window.n3Note = (e) => { const x = {t: new Date().toISOString(), e}; diag.push(x); if (diag.length > 200) diag.shift(); unsent.push(x); if (unsent.length > 100) unsent.shift(); };
  const fetch0 = window.fetch;
  window.fetch = async (input, init) => {
    if (!new URL(String(input?.url ?? input), location.href).pathname.endsWith('/sse')) return fetch0(input, init);
    const t0 = performance.now(); note('stream asked for');
    let res;
    try { res = await fetch0(input, init); } catch (err) { note(`stream request failed: ${err.message}`); throw err; }
    note(`stream answered ${res.status} in ${Math.round(performance.now() - t0)}ms`);
    if (!res.body) return res;
    const rd = res.body.getReader();
    return new Response(new ReadableStream({
      async pull(c) {
        try { const {done, value} = await rd.read(); if (done) { note('stream ended cleanly'); c.close(); } else c.enqueue(value); }
        catch (err) { note(`stream failed: ${err.message}`); c.error(err); }
      },
      cancel(r) { note('stream closed by the page'); return rd.cancel(r); },
    }), {status: res.status, statusText: res.statusText, headers: res.headers});
  };
  note(`loaded ${location.pathname + location.search} ${navigator.userAgent.match(/Version\/[\d.]+ Safari|Chrome\/[\d.]+|Firefox\/[\d.]+/)?.[0] || ''}`);
  addEventListener('visibilitychange', () => note(document.hidden ? 'hidden' : 'shown'));
  addEventListener('pagehide', (e) => note(`pagehide${e.persisted ? ', kept in the back-forward cache' : ''}`));
  addEventListener('pageshow', (e) => { if (e.persisted) note('pageshow, from the back-forward cache'); });
  addEventListener('online', () => note('online')); addEventListener('offline', () => note('offline'));
  // With no echo for 9 s, the stream is stuck.
  const streams = document.body.hasAttribute('data-stream');
  const beats = new Map(); let lastEcho = performance.now(), beatMs = null, stuck = false;
  // An echo marks the page live at once, as does the beat a stream sends the
  // moment it opens.
  window.n3Beat = (n) => {
    const now = performance.now();
    if (String(n).startsWith('open:')) { note('stream open'); stuck = false; lastEcho = now; misses = 0; show(beatMs > 600 ? 'slow' : 'live', beatMs > 600 ? 'slow' : 'live', beatMs); window.n3OnOpen?.(); return; }
    const t0 = beats.get(n); if (t0 == null) return; beats.delete(n);
    if (stuck) { stuck = false; note('echo again'); }
    beatMs = Math.round(now - t0); lastEcho = now; misses = 0;
    if (beatMs > 600) show('slow', 'slow', beatMs); else show('live', 'live', beatMs);
  };
  // Telemetry, sent with each beat (n3 #1780): the page's size, its columns
  // and elements, how long each H or L took to reach the screen with the time
  // of each step of the move (niri.html's mark), the longest gap between
  // frames since the last beat, and with the first beat, the page's load. The
  // server keeps a beat that has an H or L, a gap over 100 ms, or the load
  // (n3 #3831).
  const tel = {nav: [], gap: 0, frame: performance.now()};
  // WebKit leaves the navigation entry's DOMContentLoaded time at 0, so the
  // page notes it itself.
  let loaded = false, drawn = 0;
  addEventListener('DOMContentLoaded', () => { drawn = Math.round(performance.now()); });
  addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey || !'hlHL'.includes(e.key) || e.target.closest?.('input, textarea, [contenteditable]')) return;
    const t0 = e.timeStamp;
    window.n3LastMark = null;
    requestAnimationFrame(() => requestAnimationFrame(() => tel.nav.push({key: e.key, ms: Math.round(performance.now() - t0), steps: window.n3LastMark})));
  }, true);
  // The gap is watched only from a key, a click, a scroll or a redraw until a
  // second after the last, so an idle page asks for no frames (n3 #3367). The
  // heartbeat's status, the unsent-text pencil and the time labels change
  // without waking it.
  let watchUntil = 0, watching = false;
  const frameTick = (now) => {
    tel.gap = Math.max(tel.gap, Math.round(now - tel.frame)); tel.frame = now;
    if (performance.now() < watchUntil) requestAnimationFrame(frameTick); else watching = false;
  };
  const wake = () => {
    watchUntil = performance.now() + 1000;
    if (watching) return;
    watching = true; tel.frame = performance.now(); requestAnimationFrame(frameTick);
  };
  for (const ev of ['keydown', 'pointerdown', 'wheel', 'scroll']) addEventListener(ev, wake, {capture: true, passive: true});
  const quiet = (n) => (n.nodeType === 1 ? n : n.parentElement)?.closest?.('#conn, #drafts, n3-ago');
  new MutationObserver((rs) => { if (rs.some((r) => !quiet(r.target))) wake(); }).observe(document.documentElement, {childList: true, subtree: true});
  wake();
  // A hidden page draws no frames, so the time it was hidden is no pause.
  document.addEventListener('visibilitychange', () => { tel.frame = performance.now(); });
  const telemetry = () => {
    const t = {w: innerWidth, h: innerHeight, dpr: devicePixelRatio, cols: document.querySelectorAll('#niri-cols > .niri-col').length,
      nodes: document.getElementsByTagName('*').length, nav: tel.nav, gap: tel.gap, beat: beatMs, path: location.pathname + location.search, hidden: document.hidden};
    tel.nav = []; tel.gap = 0;
    const nav = performance.getEntriesByType('navigation')[0];
    if (!loaded && drawn && nav) { loaded = true; t.load = {bytes: nav.transferSize, html: nav.decodedBodySize, ms: drawn}; }
    return t;
  };
  const beat = () => { const n = Math.random().toString(36).slice(2, 10); beats.set(n, performance.now()); if (beats.size > 20) beats.delete(beats.keys().next().value);
    const log = unsent; unsent = [];
    fetch('/heartbeat', {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({n, t: telemetry(), page: pageId, log})})
      .then((r) => { if (!r.ok) throw new Error(r.status); misses = 0; })
      .catch((err) => { unsent = [...log, ...unsent].slice(-100); note(`heartbeat failed: ${err.message}`); misses += 1; if (misses >= 2) show('down', 'not connected'); }); };
  // A closed stream here doesn't always tell the page it closed (n3 contract,
  // term.names): the board can restart with nothing left to error on, so a
  // stream stuck this long is reopened instead of waited on. Setting
  // data-init to its own value makes Datastar treat it as changed and start
  // its @get over, which aborts the stuck one first (its own requestCancellation:
  // "auto"); nothing else on the page is touched, so the terminals and
  // whatever else is open stay as they were. Not until /ping shows the board
  // is back, so this never fires against one that's still down.
  let reopening = false;
  // Only a page with a stream that doesn't carry the heartbeat (the scroll
  // test) still pings.
  const beatTick = () => {
    beat();
    if (misses >= 2) return;
    const staleMs = performance.now() - lastEcho;
    if (staleMs > 9000 && !stuck) { stuck = true; note('stuck: no echo for 9s'); show('slow', 'stream stuck'); }
    if (stuck && staleMs > 15000 && !reopening) {
      reopening = true;
      fetch('/ping', {cache: 'no-store', signal: AbortSignal.timeout(2500)})
        .then((r) => {
          reopening = false;
          if (!r.ok) return;
          const live = document.querySelector('[data-init*="@get("]');
          if (live) { note('reopening the stream: stuck too long'); live.setAttribute('data-init', live.getAttribute('data-init')); }
        })
        .catch(() => { reopening = false; });
    }
  };
  // A round trip over 300 ms still works, but you'd feel it.
  const show = (state, text, t) => { el.dataset.state = state; word.textContent = text; ms.textContent = t == null ? '' : `${t}ms`; };
  const ping = async () => {
    const t0 = performance.now();
    try {
      const r = await fetch('/ping', {cache: 'no-store', signal: AbortSignal.timeout(2500)});
      if (!r.ok) throw new Error(r.status);
     
      misses = 0;
      const t = Math.round(performance.now() - t0);
      if (t > 300) show('slow', 'slow', t); else show('live', 'live', t);
    } catch {
      misses += 1;
      if (misses >= 2) show('down', 'not connected');
    }
  };
  document.addEventListener('datastar-fetch', (e) => {
    const type = e.detail && e.detail.type;
    if (['started', 'finished', 'error', 'retrying', 'retries-failed'].includes(type) && e.detail?.el?.matches?.('[data-init*="@get("]')) note(`Datastar: ${type}${e.detail.argsRaw?.status ? ' ' + e.detail.argsRaw.status : ''}`);
    if (type === 'error' || type === 'retrying' || type === 'retries-failed') { misses = 2; show('down', 'not connected'); }
  });
  const tick = streams ? beatTick : ping;
  tick();
  setInterval(tick, 3000);
})();

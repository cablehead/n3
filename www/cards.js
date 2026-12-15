// What a card does on every page that draws cards, the board's and the
// iPhone's (n3 #4134).
(() => {
  // A diagram or a picture in a card fills the window when tapped (n3 #311),
  // as a copy in a layer of its own, the diagram still an SVG so its words
  // stay text. A copy, not the thing moved: moved into the top layer, a
  // picture came out as a speck in the corner on iPadOS 17 (n2 #6852), and a
  // diagram moved out of its card loses the styles its card gives it. A tap
  // anywhere closes it, unless it ends a text selection (n2 #6915).
  const zoom = (el) => {
    const layer = document.createElement('div');
    layer.className = 'zoom';
    layer.setAttribute('role', 'dialog');
    let box = document.createElement('figure');
    // Its shape lets CSS grow it to the largest size that fits (n2 #6930).
    const shape = (w, h) => { if (w && h) layer.style.setProperty('--ar', w / h); };
    if (el.tagName === 'IMG') {
      const copy = document.createElement('img'); copy.src = el.currentSrc || el.src; copy.alt = el.alt;
      copy.addEventListener('load', () => shape(copy.naturalWidth, copy.naturalHeight));
      shape(el.naturalWidth, el.naturalHeight);
      box.append(copy);
      layer.setAttribute('aria-label', el.alt || 'picture');
    } else if (el.matches('figure.diff')) {
      // A diff keeps its own shape, as wide as its longest line allows,
      // scrolling inside when it is longer than the window (n3 #396).
      box = el.cloneNode(true);
      layer.setAttribute('aria-label', 'diff');
    } else {
      box.className = 'diagram';
      const d = el.firstElementChild, r = d.getBoundingClientRect();
      shape(r.width, r.height);
      box.append(d.cloneNode(true));
      layer.setAttribute('aria-label', 'diagram');
    }
    const close = document.createElement('button'); close.type = 'button'; close.className = 'zoom-close'; close.textContent = 'Close';
    layer.append(box, close);
    // A tap while the page is pinched in is looking around, not leaving (n3
    // #4134).
    layer.addEventListener('click', () => { if (!String(getSelection()) && !((window.visualViewport?.scale ?? 1) > 1.01)) unzoom(); });
    document.body.append(layer);
    // On a touch screen it is a step of its own, so Back and the edge swipe
    // close it rather than leaving the page (n3 #4134).
    if (touch) history.pushState({n3zoom: true}, '');
  };
  const touch = matchMedia('(hover: none) and (pointer: coarse)').matches;
  const unzoom = window.n3Unzoom = () => {
    if (!document.querySelector('.zoom')) return;
    if (history.state?.n3zoom) history.back(); else document.querySelectorAll('.zoom').forEach((l) => l.remove());
  };
  addEventListener('popstate', () => document.querySelectorAll('.zoom').forEach((l) => l.remove()));
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') unzoom();
  });
  // A picture that links elsewhere opens its link, as does a treemap's box
  // that links (n3 #2650).
  document.addEventListener('click', (e) => {
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.target.closest?.('.zoom')) return;
    const el = e.target.closest?.(':is(.card, .md) :is(figure.diagram, figure.diff, img)');
    if (!el || String(getSelection()) || (el.matches('figure.diagram') && e.target.closest('a[href]'))) return;
    const a = el.closest('a');
    if (a && el.tagName === 'IMG' && a.href !== el.src) return;
    if (a) e.preventDefault();
    zoom(el);
  });
})();
// A choice on an open ask answers it with a post to its own address (n3
// #2825): the pick, and a note and pictures where the ask has a box of its
// own, as the iPhone's do. The board's asks have none; its Actions menu
// answers with what you typed there, through n3Answer. The card greys at
// once, until the stream brings the answered ask.
window.n3Answer = (choice, note = '', images = '') => {
  const card = choice.closest('.card'), id = card?.id.replace(/^c-/, '');
  if (!id || card.classList.contains('busy')) return Promise.resolve(null);
  choice.classList.add('picked'); card.classList.add('busy');
  for (const x of card.querySelectorAll(':scope > .choices > .choice')) x.setAttribute('aria-disabled', 'true');
  for (const x of card.querySelectorAll(':scope > form.send-box :is(input, textarea, button)')) x.disabled = true;
  return fetch(choice.dataset.answer, {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({[`ans${id}`]: note, [`ans${id}_images`]: images})});
};
document.addEventListener('click', (e) => {
  const ch = e.target.closest?.('.choice[data-answer]');
  if (!ch || !getSelection().isCollapsed) return;
  const box = ch.closest('.card')?.querySelector(':scope > form.send-box');
  window.n3Answer(ch, box?.querySelector('input:not([type=hidden]), textarea')?.value.trim() || '', box?.querySelector('input[type=hidden]')?.value || '');
});
document.addEventListener('keydown', (e) => {
  if ((e.key === 'Enter' || e.key === ' ') && e.target.matches?.('.choice[data-answer]')) { e.preventDefault(); e.target.click(); }
});

// Sleep's three times (n2 #7445, #12494) are worked out from this browser's
// clock, and the server stores the instant and these words for it, in your
// time.
window.n3Sleep = {
  at(kind) {
    const now = new Date(), t = new Date(now);
    if (kind === 'hours') return new Date(now.getTime() + 2 * 3600 * 1000);
    t.setHours(9, 0, 0, 0);
    if (kind === 'monday') { do { t.setDate(t.getDate() + 1); } while (t.getDay() !== 1); return t; }
    if (t <= now) t.setDate(t.getDate() + 1);
    return t;
  },
  body(kind) {
    const t = this.at(kind);
    const day = t.toLocaleDateString(undefined, {weekday: 'short'});
    const time = t.toLocaleTimeString(undefined, {hour: 'numeric', minute: '2-digit'});
    return {until: t.getTime(), note: `until ${day} ${time}`};
  },
  query(kind) { const {until, note} = this.body(kind); return 'until=' + until + '&note=' + encodeURIComponent(note); },
};

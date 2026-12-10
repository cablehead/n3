// What a card does on every page that draws cards, the board's and the
// iPhone's (n3 #4134): a picture or a diagram in it fills the screen when
// tapped, and sleep's three times are worked out here.
(() => {
  // A diagram or a picture in a card fills the window when tapped
  // (n3 #311): a container in a layer of its own on the page, holding a
  // copy of the thing, the diagram still an SVG so its words stay text.
  // A copy, not the thing moved: moved into the top layer, a picture came
  // out as a speck in the corner on iPadOS 17 (n2 #6852), and a diagram
  // moved out of its card loses the styles its card gives it. The page
  // stays in sight, dimmed, and a Close button says how to get back; a
  // tap anywhere does the same, unless it ends a text selection (n2 #6915).
  const zoom = (el) => {
    const layer = document.createElement('div');
    layer.className = 'zoom';
    layer.setAttribute('role', 'dialog');
    let box = document.createElement('figure');
    // its shape, so CSS can grow it to the largest size that fits (n2 #6930)
    const shape = (w, h) => { if (w && h) layer.style.setProperty('--ar', w / h); };
    if (el.tagName === 'IMG') {
      const copy = document.createElement('img'); copy.src = el.currentSrc || el.src; copy.alt = el.alt;
      copy.addEventListener('load', () => shape(copy.naturalWidth, copy.naturalHeight));
      shape(el.naturalWidth, el.naturalHeight);
      box.append(copy);
      layer.setAttribute('aria-label', el.alt || 'picture');
    } else if (el.matches('figure.diff')) {
      // a diff keeps its own shape: as wide as its longest line allows,
      // scrolling inside when it is longer than the window (n3 #396)
      box = el.cloneNode(true);
      layer.setAttribute('aria-label', 'diff');
    } else {
      // a diagram's SVG, or a treemap's boxes (n3 #2790), in the shape
      // the card draws it
      box.className = 'diagram';
      const d = el.firstElementChild, r = d.getBoundingClientRect();
      shape(r.width, r.height);
      box.append(d.cloneNode(true));
      layer.setAttribute('aria-label', 'diagram');
    }
    const close = document.createElement('button'); close.type = 'button'; close.className = 'zoom-close'; close.textContent = 'Close';
    layer.append(box, close);
    // a tap closes it, unless it ends a selection, or lands while the
    // page is pinched in: then it is looking around, not leaving (n3 #4134)
    layer.addEventListener('click', () => { if (!String(getSelection()) && !((window.visualViewport?.scale ?? 1) > 1.01)) unzoom(); });
    document.body.append(layer);
    // on a touch screen it is a step of its own: Back, the edge swipe,
    // closes it rather than leaving the page (n3 #4134)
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
  // What zooms: a diagram, or a picture that links to nothing or to
  // itself; a picture that links elsewhere opens its link, as does a
  // treemap's box that links (n3 #2650).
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

// Sleep's three times (n2 #7445; here, as any page with a task's sleep
// has it, n2 #12494), worked out from this browser's clock:
// the next 9:00, the next Monday at 9:00, or two hours from now. The
// server stores the instant and these words for it, in your time.
window.n3Sleep = {
  at(kind) {
    const now = new Date(), t = new Date(now);
    if (kind === 'hours') return new Date(now.getTime() + 2 * 3600 * 1000);
    t.setHours(9, 0, 0, 0);
    if (kind === 'monday') { do { t.setDate(t.getDate() + 1); } while (t.getDay() !== 1); return t; }
    if (t <= now) t.setDate(t.getDate() + 1);
    return t;
  },
  query(kind) {
    const t = this.at(kind);
    const day = t.toLocaleDateString(undefined, {weekday: 'short'});
    const time = t.toLocaleTimeString(undefined, {hour: 'numeric', minute: '2-digit'});
    return 'until=' + t.getTime() + '&note=' + encodeURIComponent(`until ${day} ${time}`);
  },
};

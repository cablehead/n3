// What a card does on every page that draws cards, the board's and the
// iPhone's (n3 #4134).
(() => {
  // A diagram or a picture in a card fills the window when tapped (n3 #311),
  // as a copy in a layer of its own, the diagram still an SVG so its words
  // stay text. A copy, not the thing moved: moved into the top layer, a
  // picture came out as a speck in the corner on iPadOS 17 (n2 #6852), and a
  // diagram moved out of its card loses the styles its card gives it. A tap
  // anywhere closes it, unless it ends a text selection (n2 #6915).
  const enlarge = (el) => {
    let box = document.createElement('figure'), name;
    // Its shape lets CSS grow it to the largest size that fits (n2 #6930).
    const shape = (w, h) => { if (w && h) box.style.setProperty('--ar', w / h); };
    if (el.tagName === 'IMG') {
      const copy = document.createElement('img'); copy.src = el.currentSrc || el.src; copy.alt = el.alt;
      copy.addEventListener('load', () => shape(copy.naturalWidth, copy.naturalHeight));
      shape(el.naturalWidth, el.naturalHeight);
      box.append(copy);
      name = el.alt || 'picture';
    } else if (el.matches('figure.diff')) {
      // A diff keeps its own shape, as wide as its longest line allows,
      // scrolling inside when it is longer than the window (n3 #396).
      box = el.cloneNode(true);
      name = 'diff';
    } else {
      box.className = 'diagram';
      const d = el.firstElementChild, r = d.getBoundingClientRect();
      shape(r.width, r.height);
      box.append(d.cloneNode(true));
      name = 'diagram';
    }
    return {box, name};
  };
  // The pictures and diagrams of one card or document are a slide show (n3
  // #8726): with one open, the arrow keys, H and L, the buttons over it and a
  // swipe go to the next, and past the last to the first, so a before and an
  // after swap in place.
  const slides = (el) => el.matches('figure.diff') ? [el]
    : [...(el.closest('.card') || el.closest('.md')).querySelectorAll('figure.diagram, img')]
      .filter((x) => x === el || (x.getClientRects().length && !elsewhere(x) && !x.parentElement.closest('figure.diagram')));
  let step = null;
  const zoom = (el) => {
    const layer = document.createElement('div');
    layer.className = 'zoom';
    layer.setAttribute('role', 'dialog');
    const all = slides(el), shown = all.map(enlarge);
    let at = all.indexOf(el);
    const button = (label, text, run) => { const b = document.createElement('button'); b.type = 'button'; b.textContent = text; b.setAttribute('aria-label', label); b.addEventListener('click', run); return b; };
    const bar = document.createElement('div'); bar.className = 'zoom-steps';
    const count = document.createElement('span'); count.setAttribute('aria-live', 'polite');
    bar.append(button('previous', '\u2039', () => step(-1)), count, button('next', '\u203a', () => step(1)));
    bar.addEventListener('click', (e) => e.stopPropagation());
    const draw = () => {
      layer.querySelector(':scope > figure')?.remove();
      layer.prepend(shown[at].box);
      layer.setAttribute('aria-label', shown[at].name);
      count.textContent = `${at + 1} of ${all.length}`;
    };
    step = (d) => { at = (at + d + all.length) % all.length; draw(); };
    draw();
    if (all.length > 1) layer.append(bar);
    // A swipe sideways with one finger, at the page's own size.
    let from = null;
    layer.addEventListener('touchstart', (e) => { from = e.touches.length === 1 && !pinched() ? e.touches[0] : null; }, {passive: true});
    layer.addEventListener('touchend', (e) => {
      if (!from || all.length < 2) return;
      const to = e.changedTouches[0], x = to.clientX - from.clientX, y = to.clientY - from.clientY; from = null;
      if (Math.abs(x) > 40 && Math.abs(x) > 2 * Math.abs(y)) step(x < 0 ? 1 : -1);
    });
    const close = document.createElement('button'); close.type = 'button'; close.className = 'zoom-close'; close.textContent = 'Close';
    layer.append(close);
    // A tap while the page is pinched in is looking around, not leaving (n3
    // #4134).
    layer.addEventListener('click', () => { if (!String(getSelection()) && !pinched()) unzoom(); });
    document.body.append(layer);
    // On a touch screen it is a step of its own, so Back and the edge swipe
    // close it rather than leaving the page (n3 #4134).
    if (touch) history.pushState({n3zoom: true}, '');
  };
  const pinched = () => (window.visualViewport?.scale ?? 1) > 1.01;
  const touch = matchMedia('(hover: none) and (pointer: coarse)').matches;
  const unzoom = window.n3Unzoom = () => {
    if (!document.querySelector('.zoom')) return;
    if (history.state?.n3zoom) history.back(); else document.querySelectorAll('.zoom').forEach((l) => l.remove());
  };
  addEventListener('popstate', () => document.querySelectorAll('.zoom').forEach((l) => l.remove()));
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') unzoom();
  });
  // Before the board's own H and L, which move between columns.
  document.addEventListener('keydown', (e) => {
    const d = {ArrowLeft: -1, h: -1, ArrowRight: 1, l: 1}[e.key];
    if (!d || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || !document.querySelector('.zoom > .zoom-steps')) return;
    e.preventDefault(); e.stopImmediatePropagation(); step(d);
  }, true);
  // A picture that links elsewhere opens its link, as does a treemap's box
  // that links (n3 #2650). A file's own diff stays where it is, as it is read
  // and marked in its stack.
  const elsewhere = (el) => { const a = el.closest('a'); return a && el.tagName === 'IMG' && a.href !== el.src; };
  document.addEventListener('click', (e) => {
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.target.closest?.('.zoom')) return;
    const el = e.target.closest?.(':is(.card, .md) :is(figure.diagram, figure.diff:not(.file-line + .text > *), img)');
    if (!el || e.target.closest('button') || String(getSelection()) || (el.matches('figure.diagram') && e.target.closest('a[href]'))) return;
    if (elsewhere(el)) return;
    if (el.closest('a')) e.preventDefault();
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

// A card's flip, copy, editor and versions, on every page that draws cards
// (n3 #5757): the iPhone's cards edit, annotate and step through versions
// as the board's do.
document.addEventListener('click', (e) => {
  const b = e.target.closest('.flip-act'); if (!b) return;
  const card = b.closest('.card'); const back = card?.querySelector(':scope > .text.back'); if (!back) return;
  const front = [...card.querySelectorAll(':scope > .text')].find((t) => t !== back);
  const showBack = back.hidden;
  back.hidden = !showBack; if (front) front.hidden = showBack;
  b.textContent = showBack ? 'front' : 'flip';
});
document.addEventListener('click', (e) => {
  const b = e.target.closest('.copy-act'); if (!b) return;
  const done = (word) => { b.textContent = word; setTimeout(() => { b.textContent = 'copy'; }, 1200); };
  navigator.clipboard?.writeText(b.dataset.raw).then(() => done('copied'), () => done('copy failed')) ?? done('copy failed');
});
// A file's diff copied from its head: the patch alone, which the card's text
// holds in a fence, whichever render shows it and with the file collapsed.
document.addEventListener('click', (e) => {
  const b = e.target.closest?.('.patch-act:not([data-copied])'); if (!b) return;
  const patch = b.closest('.card').querySelector('.copy-act').dataset.raw.trimEnd().replace(/^```diff\n|```$/g, '');
  const icon = b.innerHTML;
  navigator.clipboard?.writeText(patch).then(() => {
    b.dataset.copied = ''; b.setAttribute('aria-label', 'copied');
    b.innerHTML = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><polyline points="20 6 9 17 4 12"/></svg>';
    setTimeout(() => { b.innerHTML = icon; delete b.dataset.copied; b.setAttribute('aria-label', 'copy'); }, 1500);
  });
});
// A file's diff marked viewed, or opened or collapsed (cards.html). The
// stream brings the card back as it now stands, on every page showing it.
// Collapsed from partway down, the file would end up above the view, so the
// view goes to the file's start first (n3 #3036). The diff fades at once, and
// pulses once the server has taken a second to answer, as a column you clear
// does (web.css). When the stream brings the answer, the diff folds up or
// opens, or its fade lifts (n3 #3579).
const fading = new WeakMap();
const fade = (card, set) => {
  fading.get(card)?.();
  const text = card.querySelector(':scope > .text'), still = matchMedia('(prefers-reduced-motion: reduce)').matches, opts = {fill: 'forwards', easing: 'ease-out'};
  const runs = [text.animate({opacity: [1, 0.2]}, {...opts, duration: still ? 0 : 120})];
  if (!still) runs.push(text.animate({opacity: [0.2, 0.4, 0.2]}, {delay: 1000, duration: 1100, iterations: Infinity, easing: 'ease-in-out'}));
  const was = !text.hidden;
  const end = () => { seen.disconnect(); fading.delete(card); runs.forEach((a) => a.cancel()); };
  const seen = new MutationObserver(() => {
    const open = card.querySelector('.file-line > [aria-expanded]')?.getAttribute('aria-expanded') === 'true', viewed = card.querySelector('.file-line input')?.hasAttribute('checked');
    if (set.open !== undefined && set.open !== open || set.viewed !== undefined && set.viewed !== viewed) return;
    end();
    if (still) return;
    if (open === was) { if (open) text.animate({opacity: [0.2, 1]}, {duration: 200, easing: 'ease-out'}); return; }
    // A long diff moves by no more than a window's height, so all of the
    // move is seen.
    if (was) text.style.display = 'block';
    text.style.overflow = 'clip';
    const tall = `${Math.min(text.offsetHeight, innerHeight)}px`, move = text.animate(was ? {height: [tall, '0px'], opacity: [0.2, 0]} : {height: ['0px', tall], opacity: [0.2, 1]}, {duration: 200, easing: 'ease-out'});
    move.onfinish = move.oncancel = () => { text.style.removeProperty('display'); text.style.removeProperty('overflow'); };
  });
  seen.observe(card, {subtree: true, attributes: true, attributeFilter: ['checked', 'aria-expanded', 'hidden']});
  fading.set(card, end);
};
document.addEventListener('click', (e) => {
  const SET = '.file-line > [aria-expanded], .file-line input', b = e.target.closest?.(SET); if (!b) return;
  const line = b.closest('.file-line'), all = line.querySelectorAll(SET), box = b.type === 'checkbox';
  const set = !box ? {open: b.getAttribute('aria-expanded') !== 'true'} : b.checked ? {viewed: true, open: false} : {viewed: false};
  const free = () => all.forEach((x) => { x.disabled = false; });
  all.forEach((x) => { x.disabled = true; });
  const card = line.closest('.card'), above = card.getBoundingClientRect().top - line.getBoundingClientRect().top;
  if (set.open === false && above < -1) {
    let s = card.parentElement;
    while (s && !(s.scrollHeight > s.clientHeight && /auto|scroll/.test(getComputedStyle(s).overflowY))) s = s.parentElement;
    (s || document.scrollingElement).scrollBy({top: above, behavior: 'instant'});
  }
  fade(card, set);
  fetch('/viewed', {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({clip: line.dataset.clip, hash: line.dataset.hash, ...set})})
    .then((r) => { if (!r.ok) throw 0; }).catch(() => { fading.get(card)?.(); if (box) b.checked = !b.checked; }).then(free);
});
// Edit a document, or annotate a card (n2 #1569, n3 #1390). The editor sits
// in the card's own empty form (cards.html), which a live update leaves
// alone. It is a textarea, or <n3-vim>, an editor with Vim's keys (n3 #7860),
// on a page whose tag for this file names it: the board's, not the iPhone's.
// The editor loads when you first open an edit. A touch screen gets the
// textarea, as its keyboard may have no Escape, and so does any page the
// editor didn't reach within three seconds.
(() => {
  const vimSrc = matchMedia('(hover: none) and (pointer: coarse)').matches ? '' : document.currentScript?.dataset.vim;
  let vim = null;
  const vimReady = () => vim ??= Promise.race([import(vimSrc), new Promise((_, no) => setTimeout(no, 3000))]).then(() => true, () => { vim = null; return false; });
  const BOX = ':is(textarea, n3-vim)';
  const key = /Mac|iPhone|iPad/.test(navigator.platform) ? 'Cmd' : 'Ctrl';
  let pointer = null, pointerAt = 0, keyAt = 0;
  const track = (e) => { pointer = e.target.closest?.('.card') || null; pointerAt = performance.now(); };
  document.addEventListener('mouseover', track, {passive: true});
  document.addEventListener('mousedown', track, {passive: true});
  document.documentElement.addEventListener('mouseleave', () => { pointer = null; });
  const editable = (c) => c?.isConnected && c.querySelector(':scope > form[data-ignore-morph]') ? c : null;
  const current = () => editable(document.activeElement?.closest?.('.card')) || (pointerAt > keyAt && editable(pointer)) || window.n3PickedCard?.() || null;
  // The cursor goes to the end of the source line holding the words just
  // before the click. They are matched with the Markdown's marks and runs
  // of space set aside.
  const caret = (card, raw) => {
    const s = getSelection(), text = card.querySelector(':scope > .text');
    if (!s?.rangeCount || !text?.contains(s.anchorNode)) return raw.length;
    const block = (s.anchorNode.nodeType === 1 ? s.anchorNode : s.anchorNode.parentElement).closest('p, li, td, th, pre, h1, h2, h3, h4, h5, h6, blockquote, .text');
    const r = document.createRange(); r.selectNodeContents(block); r.setEnd(s.anchorNode, s.anchorOffset);
    const flat = (t) => t.replace(/[*_`]/g, '').replace(/\s+/g, ' ');
    let plain = '', at = [];
    for (let i = 0; i < raw.length; i++) {
      const ch = raw[i];
      if ('*_`'.includes(ch)) continue;
      if (/\s/.test(ch)) { if (plain.endsWith(' ')) continue; plain += ' '; } else plain += ch;
      at.push(i);
    }
    const lineEnd = (i) => { const end = raw.indexOf('\n', i); return end < 0 ? raw.length : end; };
    const head = plain.indexOf(flat(block.textContent).trim().slice(0, 16)), start = Math.max(0, head);
    const before = flat(r.toString()).trimStart();
    for (const n of [32, 16, 8]) {
      const bit = before.slice(-n).trimStart(); if (bit.length < 8) continue;
      const k = plain.indexOf(bit, start); if (k >= 0) return lineEnd(at[k + bit.length - 1] + 1);
    }
    if (head >= 0) return lineEnd(at[Math.min(at.length - 1, head + before.length)]);
    return raw.length;
  };
  const open = (card, b = card.querySelector('[data-edit-url]')) => {
    const form = card.querySelector(':scope > form[data-ignore-morph]');
    if (!form || !b) return false;
    if (!form.hidden) { form.querySelector(BOX)?.focus(); return true; }
    const raw = card.querySelector('.copy-act')?.dataset.raw ?? '';
    const at = caret(card, raw);
    Object.assign(form.dataset, {url: b.dataset.editUrl, sig: b.dataset.editSig, mode: b.dataset.editMode ?? '', card: card.id.replace(/^c-/, ''), raw});
    if (vimSrc && !customElements.get('n3-vim')) vimReady().then((vim) => { if (form.isConnected && form.hidden) show(form, raw, at, vim); });
    else show(form, raw, at, !!vimSrc);
    return true;
  };
  const show = (form, raw, at, vim) => {
    const save = form.dataset.mode === 'save';
    const ta = document.createElement(vim ? 'n3-vim' : 'textarea');
    ta.setAttribute('aria-label', save ? 'this document\'s text: ' + key + '+Enter saves it' : 'a copy of the text: mark it up, then ' + key + '+Enter sends your annotation');
    ta.value = raw;
    const p = document.createElement('p'), k = (t) => `<kbd>${t}</kbd>`;
    const go = vim ? `${k(':w')} or ${k(key + '+Enter')}` : k(key + '+Enter'), back = vim ? `${k(':q')} closes it, and ${k(':q!')} drops your change.` : save ? `${k('Esc')} puts it back.` : `${k('Esc')} closes it.`;
    p.innerHTML = save ? `${go} saves the document; ${back}<button type="submit" class="act">save</button><button type="button" class="act">cancel</button>` : `${go} sends your annotation, and this stays as it is; ${back}<button type="submit" class="act">send</button><button type="button" class="act">cancel</button>`;
    p.querySelector('button[type=button]').addEventListener('click', () => close(form));
    form.replaceChildren(ta, p, document.createElement('output'));
    form.onsubmit = (e) => { e.preventDefault(); send(form); };
    form.hidden = false;
    if (vim) {
      ta.addEventListener('n3-save', () => send(form)); ta.addEventListener('n3-quit', () => close(form));
      ta.cursorTo(at); ta.focus();
      form.scrollIntoView({block: 'nearest'});
      return;
    }
    ta.rows = Math.min(30, raw.split('\n').length + 2);
    while (ta.scrollHeight > ta.clientHeight && ta.rows < 30) ta.rows += 1;
    ta.focus({preventScroll: true}); ta.setSelectionRange(at, at);
    const line = raw.slice(0, at).split('\n').length;
    ta.scrollTop = Math.max(0, (line - 3) * ta.scrollHeight / Math.max(1, raw.split('\n').length));
    form.scrollIntoView({block: 'nearest'});
  };
  const close = (form) => {
    form.hidden = true; form.classList.remove('busy'); form.replaceChildren();
    (document.getElementById('sv') || form.closest('.card')?.querySelector('[data-edit-url]'))?.focus({preventScroll: true});
  };
  const send = (form) => {
    const ta = form.querySelector(BOX), out = form.querySelector('output');
    if (!ta || form.classList.contains('busy')) return;
    out.removeAttribute('data-error');
    if (ta.value.trim() === form.dataset.raw.trim()) { out.textContent = form.dataset.mode === 'save' ? 'Nothing changed yet.' : 'Nothing changed yet: mark it up, then send.'; return; }
    out.textContent = '';
    form.classList.add('busy'); ta.readOnly = true;
    const sig = form.dataset.sig;
    fetch(form.dataset.url, {method: 'POST', headers: {'Content-Type': 'application/json', 'Datastar-Request': 'true'}, body: JSON.stringify({[sig]: ta.value, [sig + '_from']: form.dataset.card})})
      .then(async (r) => {
        if (!r.ok) throw new Error((await r.text()) || String(r.status));
        if (form.dataset.mode === 'save') { const card = form.closest('.card'); card.querySelector(':scope > .text').innerHTML = await r.text(); const c = card.querySelector('.copy-act'); if (c) c.dataset.raw = ta.value; }
        close(form);
      })
      .catch((err) => { form.classList.remove('busy'); ta.readOnly = false; out.dataset.error = ''; out.textContent = 'Not sent: ' + err.message; });
  };
  document.addEventListener('click', (e) => { const b = e.target.closest('[data-edit-url]'); if (b) { e.preventDefault(); open(b.closest('.card'), b); } });
  // A row of a list of actions that is the card's own button (acts.nu).
  const OWN = {edit: '[data-edit-mode=save]', annotate: '[data-edit-url]:not([data-edit-mode])', copy: '.copy-act', fork: '.fork-act', before: '.ver-step[data-d="-1"]', after: '.ver-step[data-d="1"]'};
  window.n3Own = (card, name) => card?.querySelector(`:scope > .card-head ${OWN[name]}`)?.click();
  // A document's versions (n3 #1108). Which version each document shows is kept
  // here by its card's id, because the board redraws a column whenever it
  // changes. After a redraw, the older version is put back.
  const verAt = new Map(), verGet = new Map(), verAll = new Map();
  const verLabel = (card, n) => { const v = card.querySelector(':scope > .card-head .ver'); if (v && v.dataset.verN !== String(n)) { v.dataset.verN = String(n); v.querySelector('b').textContent = n; } };
  const verShow = (card) => {
    const v = card?.querySelector(':scope > .card-head .ver'), text = card?.querySelector(':scope > .text'); if (!v || !text) return;
    const n = verAt.get(card.id); if (n == null) return;
    verLabel(card, n); card.classList.add('old-version');
    const r = verAll.get(card.id)?.[n - 1]; if (!r) return;
    if (text.dataset.ver !== String(n)) { text.innerHTML = r.note + r.html + r.changes; text.dataset.ver = String(n); }
  };
  window.n3StepVersion = async (card, d) => {
    const v = card?.querySelector(':scope > .card-head .ver'); if (!v) return;
    const of = +v.dataset.verOf, was = verAt.get(card.id) ?? of, n = Math.min(of, Math.max(1, was + d));
    if (n === was) return;
    if (!verGet.has(card.id)) verGet.set(card.id, fetch(v.dataset.verUrl).then((x) => x.json()).then((all) => { verAll.set(card.id, all); return all; }).catch(() => { verGet.delete(card.id); return null; }));
    if (n === of) {
      verAt.delete(card.id); card.classList.remove('old-version'); verLabel(card, of);
      const text = card.querySelector(':scope > .text'), now = (await verGet.get(card.id))?.[of - 1];
      if (text && now && !verAt.has(card.id)) { text.innerHTML = now.html; delete text.dataset.ver; }
      return;
    }
    verAt.set(card.id, n); verShow(card);
    await verGet.get(card.id);
    verShow(document.getElementById(card.id));
  };
  // A search hit for words since removed opens the version that had them.
  window.n3ShowVersion = (card, n) => { const v = card?.querySelector(':scope > .card-head .ver'); if (v) window.n3StepVersion(card, n - (verAt.get(card.id) ?? +v.dataset.verOf)); };
  new MutationObserver(() => { for (const id of verAt.keys()) { const c = document.getElementById(id); if (c && c.querySelector(':scope > .card-head .ver')?.dataset.verN !== String(verAt.get(id))) verShow(c); } }).observe(document.body, {subtree: true, childList: true, attributes: true, attributeFilter: ['data-ver-n']});
  document.addEventListener('click', (e) => { const b = e.target.closest('.ver-step'); if (b) { e.preventDefault(); window.n3StepVersion(b.closest('.card'), +b.dataset.d); } });
  // In the capture phase, before the page's own keys send Ctrl+Enter to a thread.
  document.addEventListener('keydown', (e) => {
    const go = e.key === 'Enter' && (e.metaKey || e.ctrlKey);
    if (!go && !['Meta', 'Control', 'Shift', 'Alt'].includes(e.key)) keyAt = performance.now();
    const form = e.target.closest?.('.card > form[data-ignore-morph]');
    if (form) {
      if (e.key === 'Escape' && !e.target.closest('n3-vim')) { e.preventDefault(); e.stopPropagation(); close(form); }
      else if (go) { e.preventDefault(); e.stopPropagation(); send(form); }
      return;
    }
    if (!go || e.target.closest?.('input, textarea, select, [contenteditable]')) return;
    const card = current();
    if (card && open(card)) { e.preventDefault(); e.stopPropagation(); }
  }, true);
})();

// Fork (n3 #3222) makes a new thread holding the card's thread up to it, or a
// new stack holding the document's stack up to it (id s<n>), and goes there: on
// the board once its column is drawn (n3Went), on the iPhone to its page.
document.addEventListener('click', (e) => {
  const b = e.target.closest?.('.fork-act'), k = b?.closest('.card'); if (!k) return;
  e.preventDefault();
  const at = (b.closest('[data-target]')?.dataset.target || b.closest('.niri-col')?.dataset.thread || '').replace(/^s/, '');
  fetch(`/fork/${k.id.slice(2)}?in=${at}`, {method: 'POST'}).then((r) => r.json())
    .then(({id}) => (window.n3Went || ((n) => { location.href = `/${n.replace(/^s/, '')}`; }))(`${id}`));
});

// A folded thread's head (n3 #6731) swaps the fold for the cards it folded,
// each as it was sent, and back. Which threads show their cards is kept here,
// as a stylesheet of the page's own, since a redraw of the column puts its
// markup back as the server draws it.
(() => {
  if (customElements.get('n3-fold')) return;
  const open = new Set(), sheet = new CSSStyleSheet();
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  const draw = () => sheet.replaceSync([...open].map((t) => `.fold-history[data-thread="${t}"] { display: block; } :has(> n3-fold[data-thread="${t}"]) > .card.fold { display: none; } n3-fold[data-thread="${t}"] .fold-shut { display: none; } n3-fold[data-thread="${t}"] .fold-open { display: inline; }`).join('\n'));
  // The board opens a thread's folded cards when its address names one.
  window.n3FoldOpen = (t, on = true) => { t = String(t); if (!/^\d+$/.test(t)) return; if (on) open.add(t); else open.delete(t); draw(); };
  customElements.define('n3-fold', class extends HTMLElement {
    connectedCallback() {
      if (this.wired) return;
      this.wired = true;
      this.addEventListener('click', (e) => { if (e.target.closest('button')) window.n3FoldOpen(this.dataset.thread, !open.has(this.dataset.thread)); });
    }
  });
})();

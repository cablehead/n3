// Images and files pasted or dropped into any send box, on the board and on
// an iPhone (n3 #3886), each shown at once as a chip above the input. The
// chips live here, by the box's signal, not in the page: a morph from /sse
// may rebuild the box, and they are drawn back into it. Sending sets
// <sig>_images, the box's hidden input, to their URLs just before Datastar
// posts, after any upload still going has finished. Once the box is reset
// (n3-chips-clear), the sent chips go. The board's Actions menu holds them
// by its column's draft instead (data-draft, col:<id>), and takes them
// when it sends (n3ChipsTake, n3 #2825).
(() => {
  const held = {}; // sig or col:<id> -> [{file, src, url, state, sent}]
  const sigOf = (form) => form.dataset.draft || form.querySelector('input[type=hidden]')?.getAttributeNames().find((n) => n.startsWith('data-bind:'))?.slice(10);
  const formOf = (sig) => [...document.querySelectorAll('.send-box')].find((f) => sigOf(f) === sig);
  // A column's pictures are part of its draft, so the drafts' marks follow
  // them (niri.html).
  const changed = (sig) => { if (sig.startsWith('col:')) document.dispatchEvent(new Event('n3-drafts')); };
  const draw = (form) => {
    const sig = sigOf(form), chips = form.querySelector('.send-chips'); if (!sig || !chips) return;
    const list = held[sig] || [];
    // The images signal keeps the box open (request_area.html), so it follows
    // the chips not yet sent.
    const hidden = form.querySelector('input[type=hidden]'), want = list.filter((h) => !h.sent).map((h) => h.url || 'uploading').join(' ');
    if (hidden && hidden.value !== want && !list.some((h) => h.sent)) { hidden.value = want; hidden.dispatchEvent(new Event('input', {bubbles: true})); }
    chips.replaceChildren(...list.map((h) => {
      const chip = document.createElement('span'); chip.className = `chip ${h.state}`;
      if (h.state === 'failed') chip.title = `upload failed: this ${h.src ? 'image' : 'file'} will not be sent${h.why ? ` (${h.why})` : ''}`;
      let face;
      if (h.src) { face = document.createElement('img'); face.alt = 'image to send'; face.src = h.src; }
      else {
        face = document.createElement('span'); face.className = 'plate';
        const pct = h.state === 'uploading' ? ` ${h.pct || 0}%` : '';
        face.textContent = `${h.file.name}  ${size(h.file.size)}${pct}`;
      }
      const x = document.createElement('button'); x.type = 'button'; x.textContent = 'x'; x.setAttribute('aria-label', `remove this ${h.src ? 'image' : 'file'}`);
      x.addEventListener('click', () => { h.xhr?.abort(); held[sig] = list.filter((o) => o !== h); draw(form); changed(sig); });
      chip.append(face, x); return chip;
    }));
  };
  const IMAGE_CAP = 10e6, FILE_CAP = 200e6;
  const size = (n) => (n < 1000 ? `${n} B` : n < 1e6 ? `${(n / 1000).toFixed(1)} kB` : `${(n / 1e6).toFixed(1)} MB`);
  const files = (dt) => [...(dt?.files || [])];
  // XHR, not fetch, for the upload's progress.
  const add = (form, file) => {
    const sig = sigOf(form); if (!sig) return;
    const pic = /^image\/(png|jpeg|gif|webp)$/.test(file.type) && file.size <= IMAGE_CAP;
    const h = {file, src: pic ? URL.createObjectURL(file) : null, url: null, state: 'uploading', sent: false, pct: 0};
    (held[sig] = held[sig] || []).push(h); draw(form); changed(sig);
    const redraw = () => { const f = formOf(sig); if (f) draw(f); };
    if (file.size > FILE_CAP) { h.state = 'failed'; h.why = 'over 200 MB'; h.upload = Promise.resolve(); redraw(); return; }
    h.upload = new Promise((done) => {
      const x = h.xhr = new XMLHttpRequest();
      x.open('POST', `/upload?name=${encodeURIComponent(file.name || 'file')}`);
      x.setRequestHeader('Content-Type', file.type || 'application/octet-stream');
      x.upload.onprogress = (e) => { if (e.lengthComputable && !pic) { const p = Math.floor((100 * e.loaded) / e.total); if (p !== h.pct) { h.pct = p; redraw(); } } };
      x.onload = () => { try { if (x.status !== 200) throw x.status; h.url = JSON.parse(x.responseText).url; h.state = ''; } catch (err) { h.state = 'failed'; h.why = x.responseText || `${err}`; } redraw(); done(); };
      x.onerror = x.onabort = () => { h.state = 'failed'; redraw(); done(); };
      x.send(file);
    });
  };
  const target = (e) => { const f = e.target.closest?.('.send-box'); return f && f.querySelector('.send-chips') ? f : null; };
  // A file from the page itself, such as a screen recording (n2 #12623), goes
  // into the request box, opened, to send with a note.
  window.n3Attach = (file) => { window.n3New?.(); const f = document.querySelector('.request-area form.send-box'); if (f) add(f, file); };
  // A file already on the board, such as a take kept in takes/, goes in as it
  // is.
  window.n3AttachUrl = ({url, name, size}) => { window.n3New?.(); const f = document.querySelector('.request-area form.send-box'), sig = f && sigOf(f); if (!sig) return; (held[sig] = held[sig] || []).push({file: {name, size, type: ''}, src: null, url, state: '', sent: false, upload: Promise.resolve()}); draw(f); };
  document.addEventListener('paste', (e) => {
    const form = target(e); if (!form) return;
    const fs = files(e.clipboardData); if (!fs.length) return;
    e.preventDefault(); fs.forEach((f) => add(form, f));
  });
  document.addEventListener('dragover', (e) => { const form = target(e); if (form) { e.preventDefault(); form.classList.add('dragging'); } });
  document.addEventListener('dragleave', (e) => e.target.closest?.('.send-box')?.classList.remove('dragging'));
  document.addEventListener('drop', (e) => {
    const form = target(e); if (!form) return;
    form.classList.remove('dragging');
    const fs = files(e.dataTransfer); if (!fs.length) return;
    e.preventDefault(); fs.forEach((f) => add(form, f));
  });
  // Capture phase, so this runs before Datastar posts.
  document.addEventListener('submit', (e) => {
    const form = e.target, sig = sigOf(form), list = held[sig] || [];
    if (!list.length) return;
    const going = list.filter((h) => h.state === 'uploading');
    if (going.length) {
      e.preventDefault(); e.stopImmediatePropagation();
      Promise.allSettled(going.map((h) => h.upload)).then(() => form.requestSubmit());
      return;
    }
    const hidden = form.querySelector('input[type=hidden]');
    hidden.value = list.filter((h) => h.url).map((h) => h.url).join(' ');
    hidden.dispatchEvent(new Event('input', {bubbles: true}));
    list.forEach((h) => { h.sent = true; });
  }, true);
  document.addEventListener('n3-chips-clear', (e) => {
    const form = e.target.closest?.('.send-box'); const sig = form && sigOf(form);
    if (!sig || !held[sig]?.some((h) => h.sent)) return;
    held[sig] = held[sig].filter((h) => !h.sent);
    draw(form);
  });
  // The menu's send: once every upload has finished, the URLs of a column's
  // pictures, marked sent. done(true) drops them, and any that failed to
  // upload, as a box's own send does; done(false) holds them again.
  window.n3ChipsTake = async (sig) => {
    await Promise.allSettled((held[sig] || []).map((h) => h.upload));
    const all = [...(held[sig] || [])], going = all.filter((h) => h.url);
    going.forEach((h) => { h.sent = true; });
    return {urls: going.map((h) => h.url).join(' '), done: (ok) => {
      if (ok) held[sig] = (held[sig] || []).filter((h) => !all.includes(h)); else going.forEach((h) => { h.sent = false; });
      const f = formOf(sig); if (f) draw(f); changed(sig);
    }};
  };
  // The columns whose drafts hold pictures.
  window.n3ChipsDrafts = () => Object.keys(held).filter((k) => k.startsWith('col:') && held[k].length).map((k) => k.slice(4));
  window.n3ChipsDraw = (form) => { const chips = form.querySelector('.send-chips'); if (!sigOf(form)) { chips?.replaceChildren(); return; } draw(form); };
  new MutationObserver(() => {
    for (const sig of Object.keys(held)) {
      const form = formOf(sig); if (!form || !held[sig].length) continue;
      const chips = form.querySelector('.send-chips');
      if (chips && chips.children.length !== held[sig].length) draw(form);
    }
  }).observe(document.body, {childList: true, subtree: true});
})();

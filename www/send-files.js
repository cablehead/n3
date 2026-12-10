// Images and files into any send box, on the board and on an iPhone
// (n3 #3886): paste them, or drop them on the box.
// Each shows at once as a chip above the input: a picture as a thumbnail,
// any other file as its name and size, pulsing while it uploads to /upload
// (a file also counts up its percent: instant intent). A chip's x takes it out. The chips live here,
// by the box's signal, not in the page: a morph from /sse may rebuild the
// box, and they are drawn back into it. Sending sets <sig>_images (the
// box's hidden input) to their URLs just before Datastar posts, after any
// upload still going has finished. Once the box is reset (<sig>_images
// back to '', by the page or /sse: n3-chips-clear), the sent chips go.
(() => {
  const held = {}; // sig -> [{file, src, url, state, sent}]
  const sigOf = (form) => form.querySelector('input[type=hidden]')?.getAttributeNames().find((n) => n.startsWith('data-bind:'))?.slice(10);
  // the box on screen first: a hidden box can share its signal with one
  // that stands in for it (the columns page's menu, n2 #12613)
  const formOf = (sig) => { const fs = [...document.querySelectorAll('.send-box')].filter((f) => sigOf(f) === sig); return fs.find((f) => f.offsetParent) || fs[0]; };
  const draw = (form) => {
    const sig = sigOf(form), chips = form.querySelector('.send-chips'); if (!sig || !chips) return;
    const list = held[sig] || [];
    // The images signal says the box holds something (it keeps the box
    // open: request_area.html), so it follows the chips not yet sent;
    // Send sets it to their URLs.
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
      x.addEventListener('click', () => { h.xhr?.abort(); held[sig] = list.filter((o) => o !== h); draw(form); });
      chip.append(face, x); return chip;
    }));
  };
  const IMAGE_CAP = 10e6, FILE_CAP = 200e6;
  const size = (n) => (n < 1000 ? `${n} B` : n < 1e6 ? `${(n / 1000).toFixed(1)} kB` : `${(n / 1e6).toFixed(1)} MB`);
  const files = (dt) => [...(dt?.files || [])];
  // A picture shows as itself; any other file (or a picture over 10 MB)
  // as a name plate. XHR, not fetch, for the upload's progress.
  const add = (form, file) => {
    const sig = sigOf(form); if (!sig) return;
    const pic = /^image\/(png|jpeg|gif|webp)$/.test(file.type) && file.size <= IMAGE_CAP;
    const h = {file, src: pic ? URL.createObjectURL(file) : null, url: null, state: 'uploading', sent: false, pct: 0};
    (held[sig] = held[sig] || []).push(h); draw(form);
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
  // a file from the page itself (a screen recording, n2 #12623) into the
  // request box, opened, to send with a note
  window.n3Attach = (file) => { window.n3New?.(); const f = document.querySelector('.request-area form.send-box'); if (f) add(f, file); };
  // a file already on the board (a take, kept in takes/) goes in as it is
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
  // Sending: wait for uploads still going, then put the URLs in the
  // <sig>_images signal (pictures and files alike) and let Datastar post. Capture phase, so this runs first.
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
  // A box's pictures sent some other way than its own submit (Follow up in
  // a document's Cmd+U menu posts its request itself): mark them sent, so
  // the box's reset drops them rather than holding them again.
  window.n3ChipsSent = (form) => (held[sigOf(form)] || []).forEach((h) => { h.sent = true; });
  // The box was reset: drop the chips that were sent.
  document.addEventListener('n3-chips-clear', (e) => {
    const form = e.target.closest?.('.send-box'); const sig = form && sigOf(form);
    if (!sig || !held[sig]?.some((h) => h.sent)) return;
    // every box on that signal: one may stand in for another (the columns
    // page's menu), and it showed the sent chips on (n2 #12848)
    held[sig] = held[sig].filter((h) => !h.sent);
    for (const f of document.querySelectorAll('.send-box')) if (sigOf(f) === sig) draw(f);
  });
  // a box that now stands in for another signal draws that one's chips
  window.n3ChipsDraw = (form) => { const chips = form.querySelector('.send-chips'); if (!sigOf(form)) { chips?.replaceChildren(); return; } draw(form); };
  // A morph rebuilt a box: draw its chips back.
  new MutationObserver(() => {
    for (const sig of Object.keys(held)) {
      const form = formOf(sig); if (!form || !held[sig].length) continue;
      const chips = form.querySelector('.send-chips');
      if (chips && chips.children.length !== held[sig].length) draw(form);
    }
  }).observe(document.body, {childList: true, subtree: true});
})();

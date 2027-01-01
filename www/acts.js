// The actions on a stack, or on a card or document in it, as a sheet of rows
// (n3 #5757). The rows are the list the server keeps for every device
// (acts.nu), read from /acts.json; what is picked is posted to /acts/<name>.
// A row whose pick is list opens the rows to pick from, words a box to type
// in, box the page's own writing box, and own the card's own button. On
// /design, rows and picks draw a list without reading it.
class N3Acts extends HTMLElement {
  connectedCallback() {
    this.target = this.getAttribute('target') || '';
    this.item = this.getAttribute('item') || '';
    const rows = this.getAttribute('rows'), picks = this.getAttribute('picks');
    if (rows && picks) this.pick(JSON.parse(rows)[0], JSON.parse(picks));
    else if (rows && this.hasAttribute('words')) this.words(JSON.parse(rows)[0], false);
    else if (rows) this.list(JSON.parse(rows));
  }
  // Opens the sheet on a target, and an item in it, and reads its rows.
  show(target, item = '') {
    this.target = target; this.item = item || '';
    this.closest('dialog')?.showModal();
    this.draw([this.head('Reading…')]);
    this.read({target, item: this.item}, (rows) => this.list(rows.filter((r) => r.of === (this.item ? 'item' : 'stack'))),
      () => this.draw([this.head('The actions didn’t load.')], 'Close'));
  }
  // Reads rows for what the sheet shows now, and hands them to then, or
  // calls failed. Either draws only while the sheet still shows what it drew
  // as the read began: a read answered after the sheet moved on, to a box or
  // another list, is dropped rather than drawn over it.
  async read(q, then, failed) {
    const at = this.drawn;
    let rows;
    try { rows = await fetch(`/acts.json?${new URLSearchParams(q)}`).then((r) => { if (!r.ok) throw new Error(r.status); return r.json(); }); }
    catch { if (this.drawn === at) failed(); return; }
    if (this.drawn === at) then(rows);
  }
  head(text) { return Object.assign(document.createElement('p'), {className: 'acts-head', textContent: text}); }
  button(label, run, note) {
    const b = document.createElement('button'); b.type = 'button'; b.textContent = label;
    if (note) b.append(' ', Object.assign(document.createElement('span'), {textContent: note}));
    if (run) b.addEventListener('click', () => run(b)); else b.disabled = true;
    return b;
  }
  // The sheet's rows, then a last row that goes back or closes it.
  draw(els, last = 'Cancel', back) {
    this.drawn = (this.drawn || 0) + 1;
    const end = this.button(last, () => (back ? back() : this.closest('dialog')?.close()));
    if (!back) end.dataset.close = '';
    this.replaceChildren(...els, end);
  }
  list(rows) {
    this.draw([...(this.item ? [this.head(`#${this.item}`)] : []), ...rows.map((r) => this.button(r.label, (b) => this.run(r, b)))]);
  }
  run(r, b) {
    if (r.pick === 'list') return this.open(r);
    if (r.pick === 'words') return this.words(r);
    if (r.pick === 'box') { this.closest('dialog')?.close(); const d = document.getElementById(`follow-${this.target}`), f = d?.querySelector('form'), at = r.of === 'item' ? `?item=${this.item}` : ''; f?.setAttribute('data-on:submit', f.getAttribute('data-on:submit').replace(/(\/followup\/s?\d+)[^']*/, `$1${at}`)); d?.showModal(); return d?.querySelector('textarea')?.focus(); }
    if (r.pick === 'own') { this.closest('dialog')?.close(); return window.n3Own(document.getElementById(`c-${this.item}`), r.name); }
    return this.send(r, {to: r.to}, b);
  }
  open(r) {
    this.draw([this.head(r.label.replace(/…$/, ''))], 'Back', () => this.show(this.target, this.item));
    this.read({pick: r.name, target: this.target, item: r.of === 'item' ? this.item : ''}, (picks) => this.pick(r, picks),
      () => this.draw([this.head('The rows didn’t load.')], 'Back', () => this.show(this.target, this.item)));
  }
  // The rows to pick from, with a box that narrows them as you type, and,
  // where words of your own do something (a new tag), a row that sends them.
  pick(r, picks) {
    const find = Object.assign(document.createElement('input'), {type: 'search', placeholder: r.say ? 'Find, or type a new one' : 'Find'});
    find.setAttribute('aria-label', 'find a row');
    const box = document.createElement('div'); box.className = 'acts-rows';
    const fill = () => {
      const t = find.value.trim(), lc = t.toLowerCase();
      const hit = picks.filter((p) => !t || p.label.toLowerCase().includes(lc));
      const own = r.say && t && !picks.some((p) => p.to === lc) ? [this.button(r.say.replace('%', t), (b) => this.send(r, {words: t}, b))] : [];
      box.replaceChildren(...own, ...hit.map((p) => this.button(p.label, p.off ? null : (b) => this.send(r, this.body(p), b), p.note)));
      if (!box.children.length) box.append(this.head(t ? 'Nothing matches.' : 'Nothing to pick.'));
    };
    find.addEventListener('input', fill); fill();
    this.draw([this.head(r.label.replace(/…$/, '')), ...(picks.length > 5 || r.say ? [find] : []), box], 'Back', () => this.show(this.target, this.item));
  }
  // A row of picks sends what it holds; a sleep's time is worked out from
  // this browser's clock (cards.js).
  body(p) {
    const {to, on, after, sleep} = p, b = {to, on, after};
    return sleep ? {...b, ...window.n3Sleep.body(sleep)} : b;
  }
  words(r, focus = true) {
    const form = document.createElement('form'), input = Object.assign(document.createElement('input'), {type: 'text', value: r.value || ''});
    input.setAttribute('aria-label', r.label.replace(/…$/, ''));
    const save = this.button('Save'); save.type = 'submit'; save.disabled = false;
    form.append(input, save);
    // The same name, or none, changes nothing, and closes the sheet.
    form.addEventListener('submit', (e) => { e.preventDefault(); const t = input.value.trim(); if (t && t !== r.value) this.send(r, {words: t}, save); else this.closest('dialog')?.close(); });
    this.draw([this.head(r.label.replace(/…$/, '')), form], 'Back', () => this.show(this.target, this.item));
    if (focus) { input.focus(); input.select(); }
  }
  async send(r, extra, b) {
    if (b) b.disabled = true;
    const body = {target: this.target, ...(r.of === 'item' ? {item: this.item} : {}), ...extra};
    try {
      const res = await fetch(`/acts/${r.name}`, {method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify(body)});
      const out = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(out.error || res.status);
      // Recent stays open on its list, read again, to undo another.
      if (r.name === 'recent') return this.open(r);
      if (out.go) return (window.n3Went || ((id) => { location.href = `/${id.replace(/^s/, '')}`; }))(out.go);
      if (r.home) { location.href = '/'; return; }
      this.closest('dialog')?.close();
    } catch (err) {
      if (b) { b.disabled = false; b.textContent = `${r.label.replace(/…$/, '')}: didn’t work (${err.message})`; }
    }
  }
}
customElements.define('n3-acts', N3Acts);
// A button names the target and item it opens the sheet on (data-acts,
// data-item); a card's own button names only its card, in the page's stack.
document.addEventListener('click', (e) => {
  const b = e.target.closest('[data-acts], .acts-act'); if (!b) return;
  const sheet = document.querySelector('dialog.phone-sheet n3-acts'); if (!sheet) return;
  e.preventDefault();
  const target = b.dataset.acts || document.querySelector('#thread')?.dataset.target || '';
  sheet.show(target, b.dataset.item || b.closest('.card')?.id.replace(/^c-/, '') || '');
});

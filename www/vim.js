// The board's editor with Vim's keys (n3 #7860): <n3-vim>, CodeMirror and its
// Vim mode (codemirror-vim.js) as a plain element. cards.js loads this file
// when you first open an edit, and uses the element where it would use a
// textarea: value, readOnly, focus() and an aria-label work the same.
//
// :w sends n3-save and :q sends n3-quit, which cards.js answers as it does
// its save and cancel buttons. As in Vim, :q refuses while there is a change,
// :q! drops it, and :wq and :x only quit when nothing changed.
//
// Every key typed here stays here but those with Cmd, so Escape and the
// board's own one-letter keys never leave the editor.
import { EditorView, EditorState, Compartment, keymap, drawSelection, history, historyKeymap, defaultKeymap, vim, Vim } from './codemirror-vim.js';

const boxOf = (cm) => cm.cm6.dom.closest('n3-vim');
const tell = (box, what) => box.dispatchEvent(new CustomEvent(what, {bubbles: true}));
const quit = (cm, force) => {
  const box = boxOf(cm);
  if (force || !box.changed) return tell(box, 'n3-quit');
  cm.openNotification(Object.assign(document.createElement('span'), {textContent: 'Not saved: :w saves your change, :q! drops it.'}), {bottom: true});
};
const saveQuit = (cm) => tell(boxOf(cm), boxOf(cm).changed ? 'n3-save' : 'n3-quit');
Vim.defineEx('write', 'w', (cm) => tell(boxOf(cm), 'n3-save'));
Vim.defineEx('quit', 'q', (cm, p) => quit(cm, p.argString?.startsWith('!')));
Vim.defineEx('wq', 'wq', saveQuit);
Vim.defineEx('xit', 'x', saveQuit);

customElements.define('n3-vim', class extends HTMLElement {
  #lock = new Compartment();
  #first = '';
  // A text of its own each time it is set, so u never undoes past it.
  #begin = (doc) => EditorState.create({doc, extensions: [
    vim({status: true}), drawSelection(), history(), keymap.of([...defaultKeymap, ...historyKeymap]), EditorView.lineWrapping,
    EditorView.contentAttributes.of(() => ({'aria-label': this.getAttribute('aria-label') || 'text', spellcheck: 'true'})),
    this.#lock.of([]),
  ]});
  #state = this.#begin('');
  // The view goes when the element leaves the page, and comes back, with its
  // text and undo history, when it returns. A live update that moves the
  // column puts the element back at once, and the browser then puts the
  // cursor at the text's start, so it is put back where it was.
  #view = null;
  connectedCallback() {
    this.#view ??= new EditorView({state: this.#state, parent: this});
    if (this.wired) return;
    this.wired = true;
    this.addEventListener('keydown', (e) => { if (!e.metaKey) e.stopPropagation(); });
  }
  disconnectedCallback() {
    const {selection} = this.#now;
    queueMicrotask(() => {
      if (!this.#view) return;
      if (this.isConnected) { setTimeout(() => this.#select(selection)); return; }
      this.#state = this.#view.state; this.#view.destroy(); this.#view = null;
    });
  }
  // The page's own selection as well as the editor's, which reads the page's.
  #select(selection) {
    this.#change({selection});
    if (!this.#view?.hasFocus) return;
    const {anchor, head} = selection.main, a = this.#view.domAtPos(anchor), h = this.#view.domAtPos(head);
    getSelection().setBaseAndExtent(a.node, a.offset, h.node, h.offset);
  }
  #change(spec) { if (this.#view) this.#view.dispatch(spec); else this.#state = this.#state.update(spec).state; }
  get #now() { return this.#view?.state ?? this.#state; }
  get value() { return this.#now.doc.toString(); }
  set value(text) { this.#state = this.#begin(text); this.#view?.setState(this.#state); this.#first = this.value; }
  get changed() { return this.value !== this.#first; }
  get readOnly() { return this.#now.readOnly; }
  // It keeps the cursor while a save is out, so no key goes to the board.
  set readOnly(on) { this.#change({effects: this.#lock.reconfigure(on ? [EditorState.readOnly.of(true), EditorState.changeFilter.of(() => false)] : [])}); }
  // Puts the cursor at an offset in the text, and scrolls to it. At a line's
  // end it is on the last letter, as Vim's is until you type.
  cursorTo(at) {
    const {from, to} = this.#now.doc.lineAt(Math.min(at, this.#now.doc.length)), on = Math.max(from, Math.min(at, to - 1));
    this.#change({selection: {anchor: on}, effects: EditorView.scrollIntoView(on)});
  }
  focus() { this.#view?.focus(); }
});

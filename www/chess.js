// A chess fence of moves (view.nu chess-html, n3 #5856) holds every position
// of its game, drawn by the server, with the last one shown. Back, Forward and
// a tap on a move in the caption show another: the page only picks which
// board shows, as the server worked out each position. The page draws it on
// the board, the iPhone and the Penstar, where a tap while Fast ink is on is
// ink (n3Inked, penstar/templates/index.html).
class ChessMoves extends HTMLElement {
  connectedCallback() {
    if (this.wired) return;
    this.wired = true;
    this.addEventListener('click', (e) => {
      const b = e.target.closest('button');
      if (!b || !this.contains(b) || window.n3Inked?.()) return;
      const now = [...this.querySelectorAll('.board')].findIndex((x) => !x.hidden);
      this.show(b.classList.contains('back') ? now - 1 : b.classList.contains('fwd') ? now + 1 : +b.dataset.ply);
    });
  }
  show(i) {
    const boards = [...this.querySelectorAll('.board')];
    if (Number.isNaN(i)) return;
    i = Math.max(0, Math.min(boards.length - 1, i));
    boards.forEach((x, k) => { x.hidden = k !== i; });
    this.querySelectorAll('[data-ply]').forEach((m) => { if (+m.dataset.ply === i) m.setAttribute('aria-current', 'step'); else m.removeAttribute('aria-current'); });
    this.querySelector('.back').disabled = i === 0;
    this.querySelector('.fwd').disabled = i === boards.length - 1;
  }
}
if (!customElements.get('chess-moves')) customElements.define('chess-moves', ChessMoves);

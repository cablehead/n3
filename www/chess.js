// A chess fence of moves (markdown.nu chess-game, n3 #5856) holds every position
// of its game, drawn by the server, with the last one shown. Back, Forward and
// a tap on a move in the caption show another: the page only picks which
// board shows, as the server worked out each position. A move's comment, if
// it has one, shows under its board (n3 #6202). The page draws it on the
// board, the iPhone and the Penstar, where a tap while Fast ink is on is ink
// (n3Inked, penstar/templates/index.html).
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
    this.querySelectorAll('[data-note-ply]').forEach((n) => n.toggleAttribute('data-shown', +n.dataset.notePly === i));
    this.querySelector('.back').disabled = i === 0;
    this.querySelector('.fwd').disabled = i === boards.length - 1;
  }
}
if (!customElements.get('chess-moves')) customElements.define('chess-moves', ChessMoves);

// A link in a card's text to one of its game's moves (markdown.nu move-links
// marks it with the game and the ply) steps that game to the move and brings
// its board into view. The game is the one of that index nearest the link:
// in its own card, as each card's games are numbered from 0. A page that
// brings the board into view its own way takes the n3-reveal event and
// cancels it: the Penstar turns to its page, and the board scrolls only the
// card's column (niri.html). On the Penstar a tap while
// Fast ink is on is ink, and the link does nothing.
document.addEventListener('click', (e) => {
  const a = e.target.closest?.('a[data-move-ply]');
  if (!a) return;
  let game = null;
  for (let up = a.parentElement; up && !game; up = up.parentElement) game = up.querySelector(`chess-moves[data-game="${a.dataset.game}"]`);
  if (!game) return;
  e.preventDefault();
  if (window.n3Inked?.()) return;
  game.show(+a.dataset.movePly);
  const board = game.querySelector('.board:not([hidden])');
  if (board.dispatchEvent(new CustomEvent('n3-reveal', {bubbles: true, cancelable: true}))) board.scrollIntoView({block: 'center', behavior: 'smooth'});
});

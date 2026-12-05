# Far jumps (n3 #1560): four ways to slide the board's row to a far column,
# tried on the live board's own columns. Pick a way with 1 to 4, then
# Shift+L for the last column and Shift+H for the first, or the buttons.
# The bar shows how long the last slide took, until the browser's scrollend.
const STYLE = r#'<style>
  body { margin: 0; padding: 0; height: 100dvh; display: grid; grid-template-rows: auto minmax(0, 1fr); grid-template-columns: minmax(0, 1fr); }
  .x-bar { display: flex; flex-wrap: wrap; align-items: center; gap: var(--size-1); padding: var(--size--1) var(--size-1); background: var(--neutral-3); }
  .x-bar fieldset { display: flex; gap: var(--size-0); margin: 0; padding: 0; border: 0; }
  .x-bar label { white-space: nowrap; }
  .x-bar output { font-variant-numeric: tabular-nums; color: var(--neutral-3-dim); }
  #niri-cols { scrollbar-width: none; --col: min(36rem, 92vw); display: grid; grid-auto-flow: column; grid-auto-columns: var(--col); gap: var(--size-1); overflow-x: auto; height: 100%; padding: var(--size-1); box-sizing: border-box; }
  #niri-cols > .niri-col { overflow-y: auto; }
</style>'#

const BAR = r#'<div class="x-bar">
  <fieldset id="way"><legend hidden>way</legend>
    <label><input type="radio" name="way" value="smooth" checked> 1 browser smooth</label>
    <label><input type="radio" name="way" value="jump"> 2 jump, then slide</label>
    <label><input type="radio" name="way" value="hops"> 3 hops</label>
    <label><input type="radio" name="way" value="capped"> 4 capped speed</label>
  </fieldset>
  <label>hops <input id="hops" type="number" min="2" max="12" value="4" style="width: 4em"></label>
  <label>speed <input id="speed" type="range" min="4" max="80" value="20"> <output id="speed-out">20</output> columns/s</label>
  <label>easing <select id="ease"><option value="linear">linear</option><option value="inout">in and out</option></select></label>
  <button type="button" id="first">first column (Shift+H)</button>
  <button type="button" id="last">last column (Shift+L)</button>
  <output id="took">press a jump</output>
</div>'#

const SCRIPT = r#'<script>
(() => {
  const row = document.getElementById('niri-cols');
  const cols = () => [...row.querySelectorAll(':scope > .niri-col')];
  const $ = (id) => document.getElementById(id);
  const way = () => document.querySelector('input[name=way]:checked').value;
  $('speed').addEventListener('input', () => { $('speed-out').textContent = $('speed').value; });
  let here = 0;
  const offset = (c) => (c.getBoundingClientRect().left + c.offsetWidth / 2) - (row.getBoundingClientRect().left + row.clientWidth / 2);
  // a smooth scroll to the column, done at the row's scrollend (or at once
  // when it's already there)
  const center = (c) => new Promise((done) => {
    if (Math.abs(offset(c)) < 2) return done();
    row.addEventListener('scrollend', done, {once: true});
    c.scrollIntoView({inline: 'center', block: 'nearest', behavior: 'smooth'});
  });
  const ways = {
    // what the board does today: one smooth scroll, its time the browser's
    smooth: (c) => center(c),
    // cut to three columns short, then the browser slides the rest
    jump: (c) => { const d = offset(c), w = c.offsetWidth; if (Math.abs(d) > 3 * w) row.scrollBy({left: d - Math.sign(d) * 3 * w, behavior: 'instant'}); return center(c); },
    // smooth scrolls between stops, each started when the last one ends
    hops: async (c) => {
      const all = cols(), to = all.indexOf(c), n = Math.max(2, +$('hops').value);
      for (let k = 1; k <= n; k++) await center(all[Math.round(here + (to - here) * k / n)]);
    },
    // the script moves the row each frame: time = distance / speed
    capped: (c) => new Promise((done) => {
      const start = row.scrollLeft, dist = offset(c), ms = Math.abs(dist) / (+$('speed').value * c.offsetWidth) * 1000, t0 = performance.now();
      const ease = $('ease').value === 'linear' ? (t) => t : (t) => (t < 0.5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2);
      const step = (now) => { const t = Math.min(1, (now - t0) / ms); row.scrollLeft = start + dist * ease(t); if (t < 1) requestAnimationFrame(step); else done(); };
      requestAnimationFrame(step);
    }),
  };
  // the time from the key to the end of the move
  let busy = false;
  const go = async (i) => {
    const all = cols(), c = all[Math.max(0, Math.min(all.length - 1, i))]; if (!c || busy) return;
    busy = true; const w = way(), t0 = performance.now(); $('took').textContent = `${w}: moving`;
    await ways[w](c); here = all.indexOf(c); busy = false;
    $('took').textContent = `${w}: ${((performance.now() - t0) / 1000).toFixed(2)} s`;
  };
  $('first').addEventListener('click', () => go(0));
  $('last').addEventListener('click', () => go(Infinity));
  document.addEventListener('keydown', (e) => {
    if (e.target.closest('input, select')) return;
    if (e.key === 'L') go(Infinity); else if (e.key === 'H') go(0);
    else if (/^[1-4]$/.test(e.key)) document.querySelectorAll('input[name=way]')[+e.key - 1].checked = true;
  });
})();
</script>'#

def main [] {
  let cols = $in | from json | get cols
  [$STYLE $BAR $cols $SCRIPT] | str join "\n"
}

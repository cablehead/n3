// <ink-crop src="..."> draws a page sent from the Penstar cropped to its ink
// (n3 #5964): to what isn't white, read from a copy a sixteenth its size, as
// the Penstar's list crops a blank page sent before Send filed its cover (n3
// #5824). It shows nothing until the crop is drawn.
customElements.define('ink-crop', class extends HTMLElement {
  connectedCallback() {
    if (this.querySelector('img')) return;
    const im = new Image();
    im.addEventListener('load', () => {
      const s = 16, w = Math.ceil(im.naturalWidth / s), h = Math.ceil(im.naturalHeight / s);
      const c = document.createElement('canvas'); c.width = w; c.height = h;
      const g = c.getContext('2d', {willReadFrequently: true}); g.drawImage(im, 0, 0, w, h);
      const px = g.getImageData(0, 0, w, h).data;
      let x0 = w, y0 = h, x1 = -1, y1 = -1;
      for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (px[(y * w + x) * 4] < 240) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); }
      if (x1 < 0) { im.alt = ''; this.append(im); return; }
      const cw = (x1 - x0 + 1) * s, chh = (y1 - y0 + 1) * s, out = document.createElement('canvas');
      out.width = cw; out.height = chh;
      const o = out.getContext('2d'); o.fillStyle = '#fff'; o.fillRect(0, 0, cw, chh);
      o.drawImage(im, x0 * s, y0 * s, cw, chh, 0, 0, cw, chh);
      out.toBlob((b) => { const shown = new Image(); shown.alt = ''; shown.src = URL.createObjectURL(b); this.append(shown); });
    }, {once: true});
    im.src = this.getAttribute('src');
  }
});

// The brand: the neutral family (the page background and every grey) moved
// to a new hue and strength, worked out the way stellar.css's own values
// are. Measured from stellar.css: its 12 steps are a fixed lightness ramp,
// and each step's -on and -dim text colours sit at a fixed APCA contrast on
// that step (-dim at about Lc 65, the body-text line, -on near the most the
// step allows). Dark mode is the same 12 colours in reverse. So a new brand
// keeps the ramp, moves hue and chroma, and solves each text colour for
// stellar's contrast at its step.

// Stellar's neutral family, light mode, from stellar.css: L, C, H of each
// step, of its -on and of its -dim, and the APCA Lc stellar's -on and -dim
// reach on it (sign: + dark text on a light step, - light text on a dark one).
export const STELLAR = [
  {bg: [0.95637, 0.0107, 189.821], on: [0.30783, 0.0136, 196.466], dim: [0.54098, 0.0109, 196.835], lc_on: 91.1, lc_dim: 66.3},
  {bg: [0.94359, 0.0118, 190.437], on: [0.27926, 0.014, 188.906], dim: [0.52277, 0.0122, 196.785], lc_on: 90.5, lc_dim: 66.1},
  {bg: [0.90491, 0.0108, 189.803], lc_on: 83.7, lc_dim: 66.0},
  {bg: [0.84031, 0.011, 189.777], lc_on: 71.8, lc_dim: 65.6},
  {bg: [0.7493, 0.0112, 196.917], lc_on: 56.1, lc_dim: 42.8},
  {bg: [0.6349, 0.0118, 189.652], lc_on: -67.1, lc_dim: -67.1},
  {bg: [0.50136, 0.0124, 189.508], lc_on: -84.9, lc_dim: -69.0},
  {bg: [0.38518, 0.013, 196.623], lc_on: -95.2, lc_dim: -66.3},
  {bg: [0.29583, 0.0137, 196.434], lc_on: -92.2, lc_dim: -63.9},
  {bg: [0.23052, 0.013, 196.287], lc_on: -92.5, lc_dim: -64.1},
  {bg: [0.19129, 0.0133, 196.093], lc_on: -93.5, lc_dim: -65.0},
  {bg: [0.17653, 0.015, 188.035], lc_on: -93.9, lc_dim: -65.4},
];
// Stellar's own neutral: what the sliders start from.
export const BASE = {hue: 192, chroma: 0.0121};

// OKLCH to sRGB (0..1 each, clipped to the gamut by lowering chroma).
const toLinear = ([L, C, H]) => {
  const h = (H * Math.PI) / 180, a = C * Math.cos(h), b = C * Math.sin(h);
  const l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3;
  const m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3;
  const s = (L - 0.0894841775 * a - 1.291485548 * b) ** 3;
  return [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s];
};
const gamma = (x) => (x <= 0.0031308 ? 12.92 * x : 1.055 * x ** (1 / 2.4) - 0.055);
export const srgb = ([L, C, H]) => {
  let c = C, rgb = toLinear([L, c, H]);
  while (rgb.some((x) => x < -1e-4 || x > 1 + 1e-4) && c > 0) { c -= 0.001; rgb = toLinear([L, Math.max(c, 0), H]); }
  return rgb.map((x) => Math.min(1, Math.max(0, gamma(Math.min(1, Math.max(0, x))))));
};
export const hex = (lch) => '#' + srgb(lch).map((x) => Math.round(x * 255).toString(16).padStart(2, '0')).join('');

// APCA 0.0.98G: the Lc of text on a background, both sRGB 0..1.
const ys = ([r, g, b]) => { const y = 0.2126729 * r ** 2.4 + 0.7151522 * g ** 2.4 + 0.072175 * b ** 2.4; return y > 0.022 ? y : y + (0.022 - y) ** 1.414; };
export const apca = (text, bg) => {
  const yt = ys(text), yb = ys(bg);
  if (yb > yt) { const s = (yb ** 0.56 - yt ** 0.57) * 1.14; return s < 0.1 ? 0 : (s - 0.027) * 100; }
  const s = (yb ** 0.65 - yt ** 0.62) * 1.14; return s > -0.1 ? 0 : (s + 0.027) * 100;
};

// The text colour, at hue h and chroma c, that reaches Lc on bg: a search
// over its lightness, dark text for a positive Lc, light for a negative.
const solve = (bg, lc, c, h) => {
  const b = srgb(bg);
  let lo = lc > 0 ? 0 : bg[0], hi = lc > 0 ? bg[0] : 1;
  for (let i = 0; i < 40; i++) {
    const mid = (lo + hi) / 2, got = apca(srgb([mid, c, h]), b);
    if (lc > 0) { if (got > lc) lo = mid; else hi = mid; } else { if (got < lc) hi = mid; else lo = mid; }
  }
  return lc > 0 ? [lo, c, h] : [hi, c, h];
};

// Every neutral token for a hue and chroma: {light: {...}, dark: {...}},
// names without the leading --. Each step keeps stellar's lightness and its
// small hue and chroma differences, moved by the same amount.
export const neutral = ({hue, chroma}) => {
  const dh = hue - BASE.hue, k = chroma / BASE.chroma;
  const steps = STELLAR.map((s) => {
    const bg = [s.bg[0], s.bg[1] * k, s.bg[2] + dh];
    const tc = 0.0136 * k, th = bg[2];
    return {bg: hex(bg), on: hex(solve(bg, s.lc_on, tc, th)), dim: hex(solve(bg, s.lc_dim, tc * 0.85, th))};
  });
  const light = {}, dark = {};
  steps.forEach((s, i) => {
    const n = i + 1, m = 12 - i;
    light[`neutral-${n}`] = s.bg; light[`neutral-${n}-on`] = s.on; light[`neutral-${n}-dim`] = s.dim;
    dark[`neutral-${m}`] = s.bg; dark[`neutral-${m}-on`] = s.on; dark[`neutral-${m}-dim`] = s.dim;
  });
  return {light, dark};
};

// The CSS that applies it, after stellar.css with stellar's own selectors
// (:root, and :root.dark for the neutrals), so the later rule wins.
export const css = (brand) => {
  const {light, dark} = neutral(brand);
  const decl = (t) => Object.entries(t).map(([k, v]) => `--${k}: ${v};`).join(' ');
  return `:root { ${decl(light)} } :root.dark { ${decl(dark)} }`;
};

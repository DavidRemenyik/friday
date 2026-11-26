const cssVar = name => getComputedStyle(document.documentElement).getPropertyValue(name).trim();
const hash = (x, y, s = 0) => {
  const n = Math.sin(x * 127.1 + y * 311.7 + s * 74.7) * 43758.5453;
  return n - Math.floor(n);
};
const smooth = t => t * t * (3 - 2 * t);
function noise(x, y, z) {
  const xi = Math.floor(x), yi = Math.floor(y), zi = Math.floor(z);
  const xf = smooth(x - xi), yf = smooth(y - yi), zf = smooth(z - zi);
  const layer = s => {
    const a = hash(xi, yi, s), b = hash(xi + 1, yi, s), c = hash(xi, yi + 1, s), d = hash(xi + 1, yi + 1, s);
    return a + (b - a) * xf + (c - a) * yf + (a - b - c + d) * xf * yf;
  };
  const lo = layer(zi), hi = layer(zi + 1);
  return lo + (hi - lo) * zf;
}

const spotSelector = ".btn, .card, .cell, .plan, .quote, .repo, .products > div, .apps li, .templates li";
document.addEventListener("pointermove", e => {
  const el = e.target.closest?.(spotSelector);
  if (!el) return;
  const r = el.getBoundingClientRect();
  el.style.setProperty("--mx", `${e.clientX - r.left}px`);
  el.style.setProperty("--my", `${e.clientY - r.top}px`);
}, { passive: true });

const follower = $("#follower");
document.addEventListener("pointermove", e => {
  if (e.pointerType !== "mouse") return;
  document.documentElement.classList.add("dot-cursor");
  follower.style.transform = `translate(${e.clientX}px, ${e.clientY}px)`;
  follower.classList.add("live");
  follower.classList.toggle("on", !!e.target.closest?.("a, button, label, .tab"));
  follower.classList.toggle("off", !!e.target.closest?.('#game[data-state="play"]'));
}, { passive: true });
document.addEventListener("mouseout", e => { if (!e.relatedTarget) follower.classList.remove("live"); });

function fitCanvas(canvas) {
  const r = canvas.getBoundingClientRect();
  const dpr = Math.min(2, devicePixelRatio || 1);
  canvas.width = Math.round(r.width * dpr);
  canvas.height = Math.round(r.height * dpr);
  const c = canvas.getContext("2d");
  c.setTransform(dpr, 0, 0, dpr, 0, 0);
  return [c, r.width, r.height];
}
function whenVisible(el, run) {
  let visible = false, last = 0;
  new IntersectionObserver(es => { visible = es[0].isIntersecting; if (visible) requestAnimationFrame(loop); }).observe(el);
  function loop(t) {
    if (!visible) return;
    if (t - last > 90) { last = t; run(t); }
    if (!reduced) requestAnimationFrame(loop);
  }
}

const heroBg = $("#hero-bg");
let [hc, hw, hh] = fitCanvas(heroBg);
let heroMouse = null;
addEventListener("resize", () => ([hc, hw, hh] = fitCanvas(heroBg)));
$(".hero").addEventListener("pointermove", e => {
  const r = heroBg.getBoundingClientRect();
  heroMouse = [e.clientX - r.left, e.clientY - r.top];
});
$(".hero").addEventListener("pointerleave", () => (heroMouse = null));
whenVisible(heroBg, t => {
  const cell = 16;
  const shades = [cssVar("--n3"), cssVar("--n4"), cssVar("--n5")];
  const accent = cssVar("--o8");
  hc.clearRect(0, 0, hw, hh);
  for (let cx = 0; cx * cell < hw; cx++) {
    for (let cy = 0; cy * cell < hh; cy++) {
      const x = cx * cell, y = cy * cell;
      const side = Math.max(0, (x / hw - 0.42) * 1.75);
      const edge = 0.35 + Math.abs(y / hh - 0.42) * 1.5;
      let p = Math.min(1, side * edge);
      const near = heroMouse ? Math.max(0, 1 - Math.hypot(x - heroMouse[0], y - heroMouse[1]) / 150) : 0;
      p += near * 0.55;
      const v = noise(cx * 0.16, cy * 0.16, t / 2600);
      if (v > p * 0.82) continue;
      const pick = hash(cx, cy, 3);
      hc.fillStyle = near > 0.3 && pick < 0.22 ? accent : shades[Math.floor(pick * 3)];
      hc.globalAlpha = 0.55 + pick * 0.45;
      hc.fillRect(x, y, cell - 1, cell - 1);
    }
  }
  hc.globalAlpha = 1;
});

const mountain = $("#mountain");
let [mc, mw, mhh] = fitCanvas(mountain);
let mMouse = null, grown = 0;
addEventListener("resize", () => ([mc, mw, mhh] = fitCanvas(mountain)));
mountain.parentElement.addEventListener("pointermove", e => {
  const r = mountain.getBoundingClientRect();
  mMouse = [e.clientX - r.left, e.clientY - r.top];
});
mountain.parentElement.addEventListener("pointerleave", () => (mMouse = null));
whenVisible(mountain, t => {
  grown = Math.min(1, grown + 0.06);
  const cell = 5;
  const fg = cssVar("--n12"), accent = cssVar("--o8");
  mc.clearRect(0, 0, mw, mhh);
  for (let cx = 0; cx * cell < mw; cx++) {
    const u = cx * cell / mw;
    const ridge = 0.34 * Math.exp(-((u - 0.27) ** 2) / 0.012) + 0.62 * Math.exp(-((u - 0.52) ** 2) / 0.02) + 0.4 * Math.exp(-((u - 0.76) ** 2) / 0.014) + noise(cx * 0.09, 1, 0) * 0.16;
    const top = mhh * (1 - Math.min(0.96, ridge) * grown);
    for (let y = Math.ceil(top / cell) * cell; y < mhh; y += cell) {
      const depth = (y - top) / (mhh - top + 1);
      const near = mMouse ? Math.max(0, 1 - Math.hypot(cx * cell - mMouse[0], y - mMouse[1]) / 80) : 0;
      const density = 0.92 - depth * 0.95 + near * 0.6;
      const flicker = noise(cx * 0.5, y * 0.1, t / 900);
      if (hash(cx, y, 7) * 0.8 + flicker * 0.2 > density) continue;
      mc.fillStyle = near > 0.45 && hash(cx, y, 9) < 0.4 ? accent : fg;
      mc.globalAlpha = 0.35 + (1 - depth) * 0.65;
      mc.fillRect(cx * cell, y, cell - 2, cell - 2);
    }
  }
  mc.globalAlpha = 1;
});

const glyphs = "[]<>/_01#";
const scrambler = new IntersectionObserver(entries => entries.forEach(e => {
  if (!e.isIntersecting) return;
  scrambler.unobserve(e.target);
  if (reduced) return;
  const el = e.target, text = el.textContent, t0 = performance.now(), dur = 520;
  (function tick(now) {
    const k = Math.min(1, (now - t0) / dur);
    const settled = Math.floor(text.length * k);
    el.textContent = text.slice(0, settled) + [...text.slice(settled)].map(ch => (ch === " " ? " " : glyphs[Math.floor(Math.random() * glyphs.length)])).join("");
    if (k < 1) requestAnimationFrame(tick); else el.textContent = text;
  })(t0);
}), { threshold: 0.6 });
$$(".eyebrow, .sub-eyebrow, .row-label").forEach(el => scrambler.observe(el));

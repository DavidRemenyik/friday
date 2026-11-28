const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;

$$(".split").forEach(h => {
  let delay = 0;
  const wrapWords = node => {
    [...node.childNodes].forEach(child => {
      if (child.nodeType === 3) {
        const frag = document.createDocumentFragment();
        child.textContent.split(/(\s+)/).forEach(part => {
          if (!part.trim()) { frag.append(part); return; }
          const w = document.createElement("span");
          w.className = "w";
          const inner = document.createElement("span");
          inner.textContent = part;
          inner.style.transitionDelay = `${(delay++) * 60}ms`;
          w.append(inner);
          frag.append(w);
        });
        child.replaceWith(frag);
      } else if (child.nodeType === 1) {
        wrapWords(child);
      }
    });
  };
  wrapWords(h);
});

const io = new IntersectionObserver(entries => {
  entries.forEach(e => {
    if (e.isIntersecting) { e.target.classList.add("in-view"); io.unobserve(e.target); }
  });
}, { threshold: 0.15 });
$$(".reveal, .split").forEach(el => io.observe(el));

const toast = $("#toast");
let toastTimer;
async function copy(text, el) {
  try { await navigator.clipboard.writeText(text); } catch { return; }
  toast.textContent = `Copied: ${text}`;
  toast.classList.add("show");
  el.classList.add("copied", "done");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { toast.classList.remove("show"); el.classList.remove("copied", "done"); }, 1600);
}
$$("[data-copy]").forEach(b => b.addEventListener("click", () => copy(b.dataset.copy, b)));

const burger = $(".burger");
const menu = $("#mobile-menu");
burger.addEventListener("click", () => {
  const open = menu.classList.toggle("open");
  burger.setAttribute("aria-expanded", open);
});
$$("a", menu).forEach(a => a.addEventListener("click", () => { menu.classList.remove("open"); burger.setAttribute("aria-expanded", false); }));

const PIX = {
  voice: [".........", "....#....", "..#.#.#..", "..#.#.#.#", "#.#.#.#.#", "..#.#.#.#", "..#.#.#..", "....#....", "........."],
  eyes: [".........", "..#####..", ".#.....#.", "#...#...#", "#..###..#", "#...#...#", ".#.....#.", "..#####..", "........."],
  hands: ["#........", "##.......", "#.#......", "#..#.....", "#...#....", "#....#...", "#..###...", "##.#.....", "#...#...."],
  memory: [".#######.", "#.......#", ".#######.", "#.......#", ".#######.", "#.......#", ".#######.", "#.......#", ".#######."],
  workers: ["#########", ".........", "######...", ".........", "#########", ".........", "####.....", ".........", "#######.."],
  stop: ["#########", "#.......#", "#.#...#.#", "#..#.#..#", "#...#...#", "#..#.#..#", "#.#...#.#", "#.......#", "#########"],
  notch: ["###########", "###########", ".####.##.#.", "..#######.."],
  mac: [".#######.", ".#.....#.", ".#.....#.", ".#.....#.", ".#######.", "#########"],
  cloud: ["...###...", "..#...##.", ".#......#", "#.......#", "#########"],
  mic: ["..###..", "..#.#..", "..#.#..", "..###..", "#.....#", ".#####.", "...#..."],
  screen: ["#######", "#.....#", "#.....#", "#######", "...#...", ".#####."],
  phone: [".#####.", ".#...#.", ".#...#.", ".#...#.", ".#...#.", ".#...#.", ".#.#.#.", ".#####."],
  sync: ["..####...", ".#....#.#", "#......##", "......###", "###......", "##......#", "#.#....#.", "...####.."],
  moon: ["...####..", "..##.....", ".##......", ".##......", ".##......", ".###....#", "..######.", "...####.."],
  agent: ["..#.....#..", ".#...#...#.", "#....#....#", ".#...#...#.", "..#.....#.."],
};
function pix(name) {
  const rows = PIX[name];
  let rects = "";
  rows.forEach((row, y) => [...row].forEach((c, x) => { if (c === "#") rects += `<rect x="${x}" y="${y}" width="1" height="1"/>`; }));
  return `<svg class="px" viewBox="0 0 ${rows[0].length} ${rows.length}" shape-rendering="crispEdges" aria-hidden="true">${rects}</svg>`;
}
$$("[data-pix]").forEach(el => el.insertAdjacentHTML("afterbegin", pix(el.dataset.pix)));

const chipText = [["you", "reply to Anna"], ["you", "find the March invoice"], ["worker", "compare laptops"], ["you", "skip this song"], ["you", "what does this error mean"], ["memory", "reports as PDF"], ["worker", "export, rename, attach"], ["you", "fill in this form"], ["you", "tidy the desktop"], ["memory", "weekly report procedure"], ["you", "turn it down"], ["worker", "book a table for four"]];
const chips = $("#chips");
[...chipText, ...chipText].forEach(([k, v]) => {
  const s = document.createElement("span");
  s.innerHTML = `<b>${k}:</b> ${v}`;
  chips.append(s);
});

const tiles = $("#tiles");
const taskSlots = [1, 4, 7, 9, 14, 16, 19, 22, 26, 29, 31, 34];
for (let i = 0; i < 36; i++) {
  const t = document.createElement("i");
  t.className = "tile";
  const k = taskSlots.indexOf(i);
  if (k >= 0) {
    t.classList.add("task");
    t.dataset.tip = `<b>${chipText[k][0]}:</b> ${chipText[k][1]}`;
  }
  tiles.append(t);
}
const taskTiles = $$(".tile.task", tiles);
setInterval(() => {
  taskTiles.forEach(t => t.classList.remove("busy"));
  for (let n = 0; n < 3; n++) taskTiles[Math.floor(Math.random() * taskTiles.length)].classList.add("busy");
}, 1400);

const iso = $("#iso");
const isoTip = $("#iso-tip");
const layerItems = $$("#layers > li");
const sats = $$(".sat", iso);
const wires = $("#iso-wires");
const svgNS = "http://www.w3.org/2000/svg";
sats.forEach(s => {
  s.wire = document.createElementNS(svgNS, "path");
  s.wire.classList.toggle("in", s.dataset.flow === "in");
  s.dot = document.createElementNS(svgNS, "circle");
  s.dot.setAttribute("r", "2.5");
  wires.append(s.wire, s.dot);
});
let scrollLayer = 0, hover = null;
function applyFocus() {
  const n = hover ? hover.n : scrollLayer;
  const listN = hover && hover.from === "iso" ? hover.n : scrollLayer;
  iso.dataset.focus = n;
  layerItems.forEach((li, i) => {
    li.classList.toggle("active", i === listN);
    li.classList.toggle("hot", i === n);
  });
  sats.forEach(s => {
    const lit = Number(s.dataset.layer) === n;
    s.classList.toggle("lit", lit);
    s.wire.classList.toggle("lit", lit);
    s.dot.classList.toggle("lit", lit);
  });
}
function drawWires() {
  if (!sats[0].offsetParent) return;
  const b = iso.getBoundingClientRect();
  sats.forEach(s => {
    const c = s.firstElementChild.getBoundingClientRect();
    const t = $(s.dataset.to, iso).getBoundingClientRect();
    const x1 = c.left + c.width / 2 - b.left, y1 = c.top + c.height / 2 - b.top;
    const x2 = t.left + t.width / 2 - b.left, y2 = t.top + t.height / 2 - b.top;
    s.wire.setAttribute("d", `M${x1.toFixed(1)} ${y1.toFixed(1)} L${x2.toFixed(1)} ${y2.toFixed(1)}`);
    s.dot.setAttribute("cx", x2.toFixed(1));
    s.dot.setAttribute("cy", y2.toFixed(1));
  });
}
let wiresOn = false;
function wireLoop() {
  if (!wiresOn) return;
  drawWires();
  requestAnimationFrame(wireLoop);
}
new IntersectionObserver(es => {
  const was = wiresOn;
  wiresOn = es[0].isIntersecting;
  if (wiresOn && !was) requestAnimationFrame(wireLoop);
}).observe(iso);

iso.addEventListener("pointerover", e => {
  const layerEl = e.target.closest("[data-layer]");
  if (layerEl && iso.contains(layerEl)) { hover = { n: Number(layerEl.dataset.layer), from: "iso" }; applyFocus(); }
  const tipEl = e.target.closest("[data-tip]");
  if (!tipEl || !iso.contains(tipEl)) return;
  const r = tipEl.getBoundingClientRect(), b = iso.getBoundingClientRect();
  isoTip.innerHTML = tipEl.dataset.tip;
  isoTip.style.left = `${r.left + r.width / 2 - b.left}px`;
  isoTip.style.top = `${r.top - b.top - 8}px`;
  isoTip.classList.add("show");
});
iso.addEventListener("pointerout", e => {
  const to = e.relatedTarget;
  if (!to || !to.closest?.("[data-tip]") || !iso.contains(to)) isoTip.classList.remove("show");
  if (!to || !iso.contains(to)) { hover = null; applyFocus(); }
});
layerItems.forEach((li, i) => {
  li.addEventListener("pointerenter", () => { hover = { n: i, from: "list" }; applyFocus(); });
  li.addEventListener("pointerleave", () => { hover = null; applyFocus(); });
  li.addEventListener("click", () => { if (!pinned()) { scrollLayer = i; applyFocus(); } });
});

const pin = $("#pin");
const pinned = () => innerWidth > 1080;
function syncPin() {
  if (!pinned()) { iso.style.setProperty("--open", 1); return; }
  const r = pin.getBoundingClientRect();
  const p = Math.min(1, Math.max(0, -r.top / (r.height - innerHeight)));
  iso.style.setProperty("--open", Math.min(1, 0.12 + p * 3.2).toFixed(3));
  const n = Math.min(3, Math.floor(p * 4));
  if (n !== scrollLayer) { scrollLayer = n; applyFocus(); }
}
addEventListener("scroll", syncPin, { passive: true });
addEventListener("resize", syncPin);
applyFocus();
syncPin();
setInterval(() => { if (!pinned() && !hover) { scrollLayer = (scrollLayer + 1) % 4; applyFocus(); } }, 3500);

$$("[data-car]").forEach(b => b.addEventListener("click", () => {
  const car = document.getElementById(b.dataset.car);
  const item = car.firstElementChild;
  car.scrollBy({ left: Number(b.dataset.dir) * (item.getBoundingClientRect().width + 16), behavior: reduced ? "auto" : "smooth" });
}));
function syncCtrl(car) {
  const btns = $$(`[data-car="${car.id}"]`);
  const max = car.scrollWidth - car.clientWidth - 2;
  btns.forEach(b => (b.disabled = b.dataset.dir === "-1" ? car.scrollLeft <= 2 : car.scrollLeft >= max));
}
["car-a", "car-b", "quotes"].forEach(id => {
  const car = document.getElementById(id);
  car.addEventListener("scroll", () => syncCtrl(car), { passive: true });
  addEventListener("resize", () => syncCtrl(car));
  syncCtrl(car);
});

["#cells-a", "#cells-b"].forEach((sel, k) => {
  const g = $(sel);
  for (let i = 0; i < 40; i++) {
    const c = document.createElement("i");
    c.style.animationDelay = `${((i * 7 + k * 3) % 13) * 0.23}s`;
    if ((i + k) % 9 === 0) c.style.background = "var(--o9)";
    g.append(c);
  }
});

$$("[data-meter]").forEach(m => {
  for (let i = 0; i < 32; i++) m.append(document.createElement("i"));
});
const meterBars = $$("[data-meter] i");
setInterval(() => {
  const t = Date.now() / 300;
  meterBars.forEach((b, i) => {
    const h = 15 + Math.abs(Math.sin(t + i * 0.55) * Math.cos(t * 0.6 + i * 0.2)) * 85;
    b.style.height = `${h}%`;
    b.classList.toggle("hot", h > 70);
  });
}, 120);

const phrases = ["open Safari and find train times to Bergen", "what's on my screen right now", "remind me how I export the weekly report", "stop"];
const typed = $("#typed");
let pi = 0, ci = 0, deleting = false;
(function typeLoop() {
  const p = phrases[pi];
  typed.textContent = p.slice(0, ci);
  if (!deleting && ci < p.length) ci++;
  else if (!deleting) { deleting = true; return setTimeout(typeLoop, 1400); }
  else if (ci > 0) ci--;
  else { deleting = false; pi = (pi + 1) % phrases.length; }
  setTimeout(typeLoop, deleting ? 25 : 55);
})();

const frames = $$("#frames div");
let fi = 0;
setInterval(() => { frames.forEach((f, i) => f.classList.toggle("now", i === fi)); fi = (fi + 1) % frames.length; }, 1000);

$$("#acc .acc-item").forEach(item => {
  $("button", item).addEventListener("click", () => {
    $$("#acc .acc-item").forEach(other => {
      const open = other === item && !other.classList.contains("open");
      other.classList.toggle("open", open);
      $("button", other).setAttribute("aria-expanded", open);
    });
  });
});

const canvas = $("#dots");
const ctx = canvas.getContext("2d");
let dots = [], dw = 0, dh = 0, dotMouse = null;
canvas.parentElement.addEventListener("pointermove", e => {
  const r = canvas.getBoundingClientRect();
  dotMouse = [e.clientX - r.left, e.clientY - r.top];
});
canvas.parentElement.addEventListener("pointerleave", () => (dotMouse = null));
function sizeDots() {
  const r = canvas.getBoundingClientRect();
  const dpr = devicePixelRatio || 1;
  dw = r.width; dh = r.height;
  canvas.width = dw * dpr; canvas.height = dh * dpr;
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  dots = [];
  for (let x = 6; x < dw; x += 9) for (let y = 6; y < dh; y += 9) dots.push([x, y]);
}
function drawDots(t) {
  ctx.clearRect(0, 0, dw, dh);
  const fg = getComputedStyle(document.documentElement).getPropertyValue("--n12");
  const accent = getComputedStyle(document.documentElement).getPropertyValue("--o8");
  for (const [x, y] of dots) {
    const band = Math.sin((x * 0.9 - y) / 70 + t / 1400);
    const d = (x - dw * 0.62) ** 2 / 9000 + (y - dh * 0.6) ** 2 / 26000;
    let v = band * 0.7 + 0.6 - d * 0.35;
    const near = dotMouse ? Math.max(0, 1 - Math.hypot(x - dotMouse[0], y - dotMouse[1]) / 90) : 0;
    v += near * 0.9;
    if (v < 0.35) continue;
    ctx.fillStyle = v > 1.05 || near > 0.55 ? accent : fg;
    ctx.globalAlpha = Math.min(1, v - 0.2);
    ctx.fillRect(x, y, 2, 2);
  }
  ctx.globalAlpha = 1;
  if (!reduced) requestAnimationFrame(drawDots);
}
sizeDots();
addEventListener("resize", sizeDots);
requestAnimationFrame(drawDots);

const counters = new IntersectionObserver(entries => entries.forEach(e => {
  if (!e.isIntersecting) return;
  counters.unobserve(e.target);
  const end = Number(e.target.dataset.count);
  if (!end || reduced) return;
  const t0 = performance.now();
  (function tick(now) {
    const k = Math.min(1, (now - t0) / 1200);
    e.target.textContent = Math.round(end * (1 - (1 - k) ** 3));
    if (k < 1) requestAnimationFrame(tick);
  })(t0);
}), { threshold: 0.6 });
$$("[data-count]").forEach(el => counters.observe(el));

const root = document.documentElement;
const systemDark = matchMedia("(prefers-color-scheme: dark)");
function applyTheme(choice) {
  root.dataset.theme = choice === "system" ? (systemDark.matches ? "dark" : "light") : choice;
  localStorage.setItem("friday-theme", choice);
  sizeDots();
}
const saved = localStorage.getItem("friday-theme") || "system";
const savedInput = document.getElementById(`t-${saved}`);
if (savedInput) savedInput.checked = true;
applyTheme(saved);
$$('input[name="theme"]').forEach(r => r.addEventListener("change", () => applyTheme(r.value)));
systemDark.addEventListener("change", () => { if ($('input[name="theme"]:checked').value === "system") applyTheme("system"); });

const look = { avatar: "classic", color: "white", mood: "happy", ...JSON.parse(localStorage.getItem("friday-face") || "{}") };
function applyLook() {
  $$("canvas[data-face]").forEach(c => { if (c.dataset.fixed === undefined) Object.assign(c.dataset, look); });
  $$("[data-pick]").forEach(b => b.setAttribute("aria-pressed", look[b.dataset.pick] === b.dataset.value));
  FridayFace.refresh();
}
const cap = s => s[0].toUpperCase() + s.slice(1);
function pickOption(kind, value) {
  const b = document.createElement("button");
  b.type = "button";
  b.className = "pick";
  b.dataset.pick = kind;
  b.dataset.value = value;
  b.setAttribute("aria-label", cap(value));
  if (kind === "avatar") {
    b.classList.add("face");
    b.innerHTML = `<canvas data-face data-fixed data-avatar="${value}" data-phase="awake"></canvas>`;
  } else if (kind === "color") {
    b.classList.add("dot");
    b.style.setProperty("--c", FridayFace.COLORS[value]);
  } else b.textContent = value;
  b.addEventListener("click", () => {
    look[kind] = value;
    localStorage.setItem("friday-face", JSON.stringify(look));
    applyLook();
  });
  $(`#set-${kind}`).append(b);
}
FridayFace.AVATARS.forEach(v => pickOption("avatar", v));
Object.keys(FridayFace.COLORS).forEach(v => pickOption("color", v));
FridayFace.MOODS.forEach(v => pickOption("mood", v));
FridayFace.init();
applyLook();
$$("[data-poke]").forEach(b => b.addEventListener("click", () => {
  const c = $("canvas", b), was = c.dataset.phase;
  if (was === "love") return;
  c.dataset.phase = "love";
  FridayFace.refresh();
  setTimeout(() => { c.dataset.phase = was; FridayFace.refresh(); }, 1300);
}));

const syncSwitch = $("#sync");
syncSwitch.addEventListener("click", () => {
  const on = syncSwitch.getAttribute("aria-pressed") !== "true";
  syncSwitch.setAttribute("aria-pressed", on);
  $("#sync-say").textContent = on ? "On, because you said so." : "Off. Nothing leaves your Mac.";
});

const GATEWAY = "https://friday-gateway-620690384067.europe-west1.run.app";
const inviteForm = $("#invite-form"), inviteStatus = $("#invite-status");
const inviteSay = (kind, text) => { inviteStatus.dataset.kind = kind; inviteStatus.textContent = text; };
inviteForm.addEventListener("submit", async event => {
  event.preventDefault();
  const email = inviteForm.email.value.trim(), github = inviteForm.github.value.trim().replace(/^@/, "");
  if (!email || !inviteForm.email.validity.valid) { inviteSay("error", "Enter a valid email address."); inviteForm.email.focus(); return; }
  if (github && !/^[A-Za-z0-9-]{1,39}$/.test(github)) { inviteSay("error", "That GitHub username doesn't look right."); inviteForm.github.focus(); return; }
  const button = $("button", inviteForm);
  button.disabled = true;
  inviteSay("busy", "Sending...");
  try {
    const reply = await fetch(`${GATEWAY}/v1/invite`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(github ? { email, github } : { email }),
      signal: AbortSignal.timeout(15000),
    });
    if (reply.status === 429) inviteSay("error", "Too many requests from here today. Try again tomorrow.");
    else if (!reply.ok) inviteSay("error", "That didn't go through. Try again in a moment.");
    else { inviteSay("done", "You're on the list. We'll email your invite."); inviteForm.reset(); }
  } catch {
    inviteSay("error", "Couldn't reach Friday. Check your connection and try again.");
  }
  button.disabled = false;
});

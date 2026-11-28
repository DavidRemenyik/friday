(() => {
  const COLORS = { white: "#ffffff", mint: "#73f2c7", sky: "#73bfff", lavender: "#bd9eff", pink: "#ff8cb8", amber: "#ffc252" };
  const AVATARS = ["classic", "glow", "sparkle", "pixel", "beads"];
  const MOODS = {
    happy: { boost: 0.06, cheek: 0.22, gap: [8, 16], tricks: ["dream", "heart", "wink", "peek", "yawn", "snore"] },
    playful: { boost: 0.16, cheek: 0.12, gap: [4, 9], tricks: ["wink", "lookAround", "roll", "heart", "startle", "peek", "dream", "snore"] },
    calm: { boost: 0, cheek: 0, gap: [16, 30], tricks: ["peek", "yawn", "snore", "dream"] },
    sassy: { boost: -0.14, cheek: 0, gap: [9, 18], tricks: ["roll", "peek", "yawn", "lookAround", "snore"] },
  };
  const TRICK_TIME = { peek: 2, wink: 1.6, lookAround: 2.6, roll: 2.2, dream: 2.4, yawn: 2.4, heart: 1.8, snore: 4, startle: 1.4 };
  const rand = (a, b) => a + Math.random() * (b - a);
  const mix = (a, b, f) => ({ x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f });
  const zero = { x: 0, y: 0 };

  class Brain {
    constructor() {
      this.last = 0; this.look = { x: 0, y: 0 }; this.open = 0;
      this.nextBlink = 0; this.blinkStart = -10;
      this.trick = null; this.trickStart = 0; this.nextTrick = 0;
      this.phase = "idle"; this.wasAsleep = true; this.wakeStart = -10;
      this.mic = 0; this.out = 0;
    }

    pose(t, phase, cursor, moodName, force) {
      const mood = MOODS[moodName] || MOODS.happy;
      const dt = this.last === 0 ? 1 / 60 : Math.min(Math.max(t - this.last, 0.001), 0.1);
      this.last = t;
      if (this.nextBlink === 0) { this.nextBlink = t + 1.5; this.nextTrick = t + 2; }

      const asleep = phase === "idle";
      if (phase !== this.phase || asleep !== this.wasAsleep) {
        if (this.wasAsleep && !asleep) this.wakeStart = t;
        this.wasAsleep = asleep; this.phase = phase; this.trick = null; this.nextTrick = t + 2;
      }
      if (force && asleep) { this.trick = force; this.trickStart = t; }

      const micTarget = phase === "listening" ? Math.max(0, 0.45 + 0.4 * Math.sin(t * 7.3) + 0.25 * Math.sin(t * 13.1)) : 0;
      const outTarget = phase === "speaking" ? Math.max(0, 0.5 + 0.45 * Math.sin(t * 9.1) + 0.2 * Math.sin(t * 17.7)) : 0;
      this.mic += (micTarget - this.mic) * (1 - Math.exp(-14 * dt));
      this.out += (outTarget - this.out) * (1 - Math.exp(-14 * dt));

      const pose = { offset: { x: 0, y: 0 }, stretch: 1, snore: 0 };
      let target = zero, targetOpen = 1, rate = 10, shape = "open", pupil = 1;
      if (phase === "idle") { targetOpen = 0; rate = 2; pose.offset.y = Math.sin(t * 1.3) * 0.6; }
      else if (phase === "awake") { target = cursor; rate = 13; }
      else if (phase === "connecting") { target = { x: Math.sin(t * 3.2) * 0.75, y: -0.15 }; rate = 9; }
      else if (phase === "listening") { target = cursor; targetOpen = 1 + this.mic * 0.28; rate = 12; }
      else if (phase === "thinking") { target = { x: 0.62 + Math.cos(t * 1.8) * 0.18, y: -0.62 + Math.sin(t * 1.8) * 0.18 }; targetOpen = 0.86; rate = 5; }
      else if (phase === "speaking") { target = cursor; targetOpen = 1 - this.out * 0.32; pose.offset.y = -this.out * 1.8; pose.stretch = 1 + this.out * 0.1; }
      else if (phase === "acting") { target = cursor; targetOpen = 0.84; pupil = 0.86; rate = 14; }
      else if (phase === "error") shape = "cross";
      else if (phase === "love") shape = "heart";
      if (!asleep && shape === "open") targetOpen += mood.boost;

      const follow = 1 - Math.exp(-rate * dt);
      this.look.x += (target.x - this.look.x) * follow;
      this.look.y += (target.y - this.look.y) * follow;
      this.open += (targetOpen - this.open) * (1 - Math.exp(-(asleep ? 2.5 : 9) * dt));

      let openL = this.open, openR = this.open, lookL = this.look, lookR = this.look, shapeL = shape, shapeR = shape;
      const wake = t - this.wakeStart;
      if (wake < 0.55) {
        const swell = Math.sin(wake / 0.55 * Math.PI);
        openL *= 1 + 0.3 * swell; openR *= 1 + 0.3 * swell; pupil *= 1 - 0.25 * swell; pose.offset.y -= swell * 1.4;
      }
      if (!asleep && shape === "open") {
        if (t >= this.nextBlink) { this.blinkStart = t; this.nextBlink = t + rand(2.2, 5.5); }
        const e = t - this.blinkStart;
        const blink = e >= 0 && e < 0.16 ? 1 - Math.sin(e / 0.16 * Math.PI) : 1;
        openL *= blink; openR *= blink;
      }
      if (asleep) {
        if (!this.trick && t >= this.nextTrick) { this.trick = mood.tricks[Math.floor(Math.random() * mood.tricks.length)]; this.trickStart = t; }
        if (this.trick) {
          const p = (t - this.trickStart) / TRICK_TIME[this.trick];
          if (p >= 1) { this.trick = null; this.nextTrick = t + rand(mood.gap[0], mood.gap[1]) * 0.5; }
          else {
            const env = Math.min(1, Math.sin(p * Math.PI) * 2.5);
            switch (this.trick) {
              case "peek": openR = Math.max(openR, 0.85 * env); lookR = mix(zero, cursor, env); break;
              case "wink": openL = Math.max(openL, 0.95 * env); lookL = mix(zero, cursor, env); if (env > 0.3) shapeR = "happy"; break;
              case "lookAround": openL = openR = Math.max(openL, 0.9 * env); lookL = lookR = mix(zero, { x: Math.sin(p * 2 * Math.PI) * 0.9, y: 0 }, env); break;
              case "roll": { openL = openR = Math.max(openL, env); const a = p * 2 * Math.PI - Math.PI / 2; lookL = lookR = mix(zero, { x: Math.cos(a) * 0.85, y: Math.sin(a) * 0.85 }, env); break; }
              case "dream": if (env > 0.2) shapeL = shapeR = "happy"; pose.offset.y -= Math.abs(Math.sin(p * 4 * Math.PI)); break;
              case "heart": if (env > 0.2) shapeL = shapeR = "heart"; pose.stretch *= 1 + 0.08 * Math.sin(p * 6 * Math.PI); break;
              case "yawn": openL = openR = Math.max(openL, 0.6 * env); pose.stretch *= 1 + 0.35 * env; pose.offset.y += env * 0.8; break;
              case "snore": pose.offset.y -= Math.sin(p * Math.PI) * 1.6; pose.snore = env; break;
              case "startle": openL = openR = Math.max(openL, 1.3 * env); pupil *= 1 - 0.4 * env; pose.offset.y -= env * 1.2; break;
            }
          }
        }
      }
      pose.left = { open: openL, look: lookL, shape: shapeL, pupil };
      pose.right = { open: openR, look: lookR, shape: shapeR, pupil };
      return pose;
    }
  }

  function lid(ctx, c, w, full, o, moodName, step) {
    const mood = MOODS[moodName] || MOODS.happy;
    if (!(o < 1 || mood.cheek > 0)) return;
    const cut = full * Math.max(1 - o, mood.cheek);
    ctx.beginPath();
    if (moodName === "sassy") {
      let top = c.y - full / 2 + cut;
      if (step) top = Math.round(top / step) * step;
      ctx.rect(c.x - w, top, w * 2, full);
    } else if (moodName === "calm") {
      const top = c.y - full / 2 + cut;
      ctx.moveTo(c.x - w, c.y + full);
      ctx.lineTo(c.x - w, top + cut * 0.6);
      ctx.quadraticCurveTo(c.x, top - cut * 0.9, c.x + w, top + cut * 0.6);
      ctx.lineTo(c.x + w, c.y + full);
      ctx.closePath();
    } else {
      const bottom = c.y + full / 2 - cut;
      ctx.moveTo(c.x - w, c.y - full);
      ctx.lineTo(c.x + w, c.y - full);
      ctx.lineTo(c.x + w, bottom + cut * 0.7);
      ctx.quadraticCurveTo(c.x, bottom - cut * 1.1, c.x - w, bottom + cut * 0.7);
      ctx.closePath();
    }
    ctx.clip();
  }

  const ellipse = (ctx, x, y, w, h) => { ctx.beginPath(); ctx.ellipse(x + w / 2, y + h / 2, w / 2, h / 2, 0, 0, Math.PI * 2); };
  const pupilAt = (c, look, w, full, r) => ({
    x: c.x + look.x * Math.max(0, w / 2 - r - w * 0.05),
    y: c.y + look.y * Math.max(0, full / 2 - r - w * 0.05),
  });

  function drawEye(ctx, eye, c, w, h, o) {
    const { avatar, mood, tint, ink } = o;
    ctx.lineWidth = Math.max(1.4, w * 0.26);
    ctx.lineCap = avatar === "pixel" ? "square" : "round";
    ctx.lineJoin = "round";
    ctx.strokeStyle = tint;
    if (eye.shape === "happy") {
      ctx.beginPath(); ctx.moveTo(c.x - w * 0.5, c.y + h * 0.12);
      ctx.quadraticCurveTo(c.x, c.y - h * 0.42, c.x + w * 0.5, c.y + h * 0.12); ctx.stroke(); return;
    }
    if (eye.shape === "cross") {
      const r = w * 0.42;
      ctx.beginPath(); ctx.moveTo(c.x - r, c.y - r); ctx.lineTo(c.x + r, c.y + r);
      ctx.moveTo(c.x + r, c.y - r); ctx.lineTo(c.x - r, c.y + r); ctx.stroke(); return;
    }
    if (eye.shape === "heart") {
      const s = w * 1.2;
      ctx.beginPath(); ctx.moveTo(c.x, c.y + s * 0.45);
      ctx.bezierCurveTo(c.x - s * 0.15, c.y + s * 0.3, c.x - s * 0.5, c.y + s * 0.15, c.x - s * 0.5, c.y - s * 0.1);
      ctx.bezierCurveTo(c.x - s * 0.5, c.y - s * 0.45, c.x - s * 0.05, c.y - s * 0.45, c.x, c.y - s * 0.25);
      ctx.bezierCurveTo(c.x + s * 0.05, c.y - s * 0.45, c.x + s * 0.5, c.y - s * 0.45, c.x + s * 0.5, c.y - s * 0.1);
      ctx.bezierCurveTo(c.x + s * 0.5, c.y + s * 0.15, c.x + s * 0.15, c.y + s * 0.3, c.x, c.y + s * 0.45);
      ctx.fillStyle = "#ff5c80"; ctx.fill(); return;
    }
    const open = Math.max(0, Math.min(1.4, eye.open));
    if (open < 0.16) {
      ctx.beginPath(); ctx.moveTo(c.x - w * 0.5, c.y);
      ctx.quadraticCurveTo(c.x, c.y + h * 0.22, c.x + w * 0.5, c.y); ctx.stroke(); return;
    }
    ctx.save();
    ctx.fillStyle = tint;
    if (avatar === "glow") {
      const gw = w * 0.92, full = Math.max(gw * 0.45, h * open);
      const at = { x: c.x + eye.look.x * w * 0.12, y: c.y + eye.look.y * w * 0.1 };
      ctx.shadowColor = tint; ctx.shadowBlur = w * 0.8;
      ctx.beginPath(); ctx.roundRect(at.x - gw / 2, at.y - full / 2, gw, full, gw / 2); ctx.fill();
    } else if (avatar === "pixel") {
      const u = Math.max(1, Math.round(w / 4)), full = Math.round(u * 5 * Math.max(1, open));
      const x = Math.round(c.x - u * 2), y = Math.round(c.y - full / 2);
      lid(ctx, c, u * 4, full, open, mood, u);
      ctx.fillRect(x, y, u * 4, full);
      ctx.beginPath(); ctx.rect(x, y, u * 4, full); ctx.clip();
      const px = x + u + Math.round(eye.look.x * u), py = y + full / 2 - u + Math.round(eye.look.y * u * 1.5);
      const size = eye.pupil < 0.8 ? u : u * 2;
      ctx.fillStyle = ink; ctx.fillRect(px + (u * 2 - size) / 2, py + (u * 2 - size) / 2, size, size);
    } else if (avatar === "beads") {
      const d = w * 0.82, at = { x: c.x + eye.look.x * w * 0.14, y: c.y + eye.look.y * w * 0.12 }, full = d * Math.max(1, open);
      lid(ctx, at, d, full, open, mood);
      ellipse(ctx, at.x - d / 2, at.y - full / 2, d, full); ctx.fill();
      const shine = d * 0.22;
      ctx.fillStyle = "rgba(255,255,255,.6)"; ellipse(ctx, at.x - d * 0.28, at.y - full * 0.3, shine, shine); ctx.fill();
    } else {
      const k = avatar === "sparkle" ? 1.2 : 1, ew = w * k;
      const full = (avatar === "sparkle" ? w * 1.2 : h) * Math.max(1, open);
      lid(ctx, c, ew, full, open, mood);
      ellipse(ctx, c.x - ew / 2, c.y - full / 2, ew, full); ctx.fill(); ctx.clip();
      const r = w * 0.3 * eye.pupil, p = pupilAt(c, eye.look, ew, full, r);
      ctx.fillStyle = ink; ellipse(ctx, p.x - r, p.y - r, r * 2, r * 2); ctx.fill();
      if (avatar === "sparkle") {
        const shine = w * 0.14;
        ctx.fillStyle = "#fff"; ellipse(ctx, p.x - r * 0.95, p.y - r * 1.05, shine * 2, shine * 2); ctx.fill();
        ctx.fillStyle = "rgba(255,255,255,.85)"; ellipse(ctx, p.x + r * 0.35, p.y + r * 0.3, shine, shine); ctx.fill();
      }
    }
    ctx.restore();
  }

  function draw(ctx, pose, t, W, H, o) {
    const darkInk = o.light && o.color === "white";
    const tint = darkInk ? "rgba(0,0,0,.86)" : COLORS[o.color] || COLORS.white;
    const ink = darkInk ? "#fff" : "#000";
    const w = Math.min(W * 0.28, H * 0.33), h = w * 1.38, gap = w * 0.42;
    const k = w / 9;
    const driftX = (pose.left.look.x + pose.right.look.x) / 2, driftY = (pose.left.look.y + pose.right.look.y) / 2;
    const drift = o.avatar === "glow" || o.avatar === "beads" ? 0.42 : 0.22;
    const cx = W / 2 + pose.offset.x * k + driftX * w * drift;
    const cy = H / 2 + pose.offset.y * k + driftY * w * drift * 0.75;
    const opts = { avatar: o.avatar, mood: o.mood, tint, ink };
    [pose.left, pose.right].forEach((eye, i) => {
      drawEye(ctx, eye, { x: cx + (i ? 1 : -1) * (gap + w) / 2, y: cy }, w, h * pose.stretch, opts);
    });
    if (pose.snore > 0) {
      ctx.textAlign = "center"; ctx.textBaseline = "middle"; ctx.fillStyle = tint;
      for (let n = 0; n < 2; n++) {
        const p = (t * 0.4 + n * 0.5) % 1;
        ctx.globalAlpha = Math.sin(p * Math.PI) * 0.8 * pose.snore;
        ctx.font = `800 ${w * (0.6 + 0.4 * p)}px ui-rounded, "Nunito", system-ui, sans-serif`;
        ctx.fillText("z", cx + gap / 2 + w * (0.7 + 0.5 * p), cy - h * (0.45 + 0.5 * p));
      }
      ctx.globalAlpha = 1;
    }
  }

  const faces = new Map();
  const mouse = { x: -1, y: -1, seen: false };
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  let running = false;

  function size(canvas) {
    const r = canvas.getBoundingClientRect(), dpr = Math.min(devicePixelRatio || 1, 2);
    const W = Math.round(r.width * dpr), H = Math.round(r.height * dpr);
    if (W && H && (canvas.width !== W || canvas.height !== H)) { canvas.width = W; canvas.height = H; }
    return r;
  }

  function paint(canvas, state, t) {
    const r = size(canvas);
    if (!canvas.width) return;
    const d = canvas.dataset;
    let cursor = zero;
    if (mouse.seen) {
      const dx = mouse.x - (r.left + r.width / 2), dy = mouse.y - (r.top + r.height / 2);
      const dist = Math.max(1, Math.hypot(dx, dy)), reach = Math.min(1, dist / 180);
      cursor = { x: dx / dist * reach, y: dy / dist * reach };
    } else cursor = { x: Math.sin(t * 0.7 + state.seed) * 0.6, y: Math.cos(t * 0.5 + state.seed) * 0.3 };
    const pose = state.brain.pose(t, d.phase || "awake", cursor, d.mood || "happy", state.force);
    state.force = null;
    const ctx = canvas.getContext("2d");
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    draw(ctx, pose, t, canvas.width, canvas.height, {
      avatar: d.avatar || "classic", color: d.color || "white", mood: d.mood || "happy",
      light: d.on === "light",
    });
  }

  function frame(now) {
    const t = now / 1000;
    let any = false;
    faces.forEach((state, canvas) => { if (state.visible) { any = true; paint(canvas, state, t); } });
    running = any && !still.matches;
    if (running) requestAnimationFrame(frame);
  }
  const kick = () => { if (!running) { running = true; requestAnimationFrame(frame); } };

  const seen = new IntersectionObserver((entries) => {
    entries.forEach((e) => { const s = faces.get(e.target); if (s) s.visible = e.isIntersecting; });
    kick();
  }, { rootMargin: "80px" });

  function mount(canvas) {
    if (faces.has(canvas)) return;
    faces.set(canvas, { brain: new Brain(), visible: false, seed: faces.size * 1.7, force: null });
    canvas.setAttribute("aria-hidden", "true");
    seen.observe(canvas);
  }

  function settle(canvas) {
    const state = faces.get(canvas);
    if (!state) return;
    const phase = canvas.dataset.phase || "awake";
    for (let i = 1; i <= 40; i++) state.brain.pose(1000 + i / 20, phase === "idle" ? "awake" : phase, zero, canvas.dataset.mood || "happy");
    state.brain.blinkStart = -10; state.brain.nextBlink = 1e9; state.brain.wakeStart = -10;
    const hold = canvas.dataset.phase; if (phase === "idle") canvas.dataset.phase = "awake";
    paint(canvas, state, 1002.05);
    canvas.dataset.phase = hold || "";
    if (!hold) delete canvas.dataset.phase;
  }

  addEventListener("pointermove", (e) => { if (e.pointerType !== "touch") { mouse.x = e.clientX; mouse.y = e.clientY; mouse.seen = true; } }, { passive: true });
  addEventListener("resize", () => { if (still.matches) faces.forEach((_, c) => settle(c)); else kick(); });
  still.addEventListener("change", kick);

  window.FridayFace = {
    COLORS, AVATARS, MOODS: Object.keys(MOODS), Brain, draw, mount,
    trick(canvas, name) { const s = faces.get(canvas); if (s) s.force = name; },
    refresh() { if (still.matches) faces.forEach((_, c) => settle(c)); else kick(); },
    init(root = document) {
      root.querySelectorAll("canvas[data-face]").forEach(mount);
      if (still.matches) requestAnimationFrame(() => faces.forEach((_, c) => settle(c)));
    },
  };
})();

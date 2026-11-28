(() => {
  const section = $("#game");
  const canvas = $("#game-canvas");
  const ctx = canvas.getContext("2d");
  const ui = {
    hearts: $(".g-hearts", section), wave: $(".g-wave", section), heat: $(".g-heat", section),
    killed: $(".g-killed", section), alive: $(".g-alive", section), stats: $(".game-stats", section),
    title: $(".game-title", section), start: $(".game-start", section), mute: $(".g-mute", section),
  };
  let SCALE = 3;
  const COLORS = { k: "#111111", w: "#f6f6f4", g: "#8a8a8a", d: "#3d3d3d", o: "#ff3001", l: "#c9c9c5" };
  const BOT = [
    "..kkkkkkk..",
    ".kkkkkkkkk.",
    ".kwwwkkook.",
    ".kkkkkkkkk.",
    "..kkkkkkk..",
    "...kdddk...",
    "..kkdddkk..",
    "..kgdddgk..",
    "...kdddk...",
    "...kk.kk...",
    "...kk.kk...",
    "..kkk.kkk..",
  ];
  const POPUP = [
    "kkkkkkkkkkkkk",
    "kdddddddddook",
    "kkkkkkkkkkkkk",
    "kwwwwwwwwwwwk",
    "kwkkkkkkkwwwk",
    "kwwwwwwwwwwwk",
    "kwkkkkkwwwwwk",
    "kwwwwwwwwwwwk",
    "kwwwwwwlllwwk",
    "kkkkkkkkkkkkk",
  ];
  const BEACH = [
    "..kkkkk..",
    ".kooowwk.",
    "kooowwwdk",
    "kwwwkdddk",
    "kwwgggddk",
    "kgggggwwk",
    ".kgggwwk.",
    "..kkkkk..",
  ];

  let W = 0, H = 0, bg = null, state = "menu", last = 0, visible = false, running = false;
  let player, enemies = [], bullets = [], parts = [], decals = [];
  let aim = { x: 0, y: 0 }, firing = false, energy = 1000, locked = false, cool = 0;
  let wave = 0, killed = 0, alive = 0, hp = 5, shake = 0, spawnLeft = 0, spawnTimer = 0, hudTimer = 0;
  let audio = null, muted = false;
  const keys = new Set();

  function sprite(rows, x, y, flash) {
    const ox = Math.round(x - rows[0].length / 2), oy = Math.round(y - rows.length / 2);
    for (let r = 0; r < rows.length; r++) {
      for (let c = 0; c < rows[r].length; c++) {
        const ch = rows[r][c];
        if (ch === ".") continue;
        ctx.fillStyle = flash ? "#ffffff" : COLORS[ch];
        ctx.fillRect(ox + c, oy + r, 1, 1);
      }
    }
  }

  function buildBackground() {
    bg = document.createElement("canvas");
    bg.width = W; bg.height = H;
    const b = bg.getContext("2d");
    const img = b.createImageData(W, H);
    const bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
    for (let y = 0; y < H; y++) {
      for (let x = 0; x < W; x++) {
        const field = noise(x * 0.012, y * 0.02, 0) * 0.6 + noise(x * 0.05 + y * 0.03, y * 0.07, 2) * 0.4;
        const t = (bayer[(y % 4) * 4 + (x % 4)] + 0.5) / 16;
        const dark = field * 0.9 + 0.05 < t * 0.75 + 0.18;
        const speck = hash(x, y, 5) > 0.992;
        const v = speck ? 150 : dark ? 190 : 210;
        const i = (y * W + x) * 4;
        img.data[i] = v + 2; img.data[i + 1] = v; img.data[i + 2] = v - 3; img.data[i + 3] = 255;
      }
    }
    b.putImageData(img, 0, 0);
    for (let n = 0; n < 14; n++) {
      const x = Math.floor(hash(n, 1, 11) * W), y = Math.floor(hash(n, 2, 11) * H), s = 4 + Math.floor(hash(n, 3, 11) * 7);
      b.fillStyle = "#111111"; b.fillRect(x - 1, y - 1, s + 2, s * 0.7 + 2);
      b.fillStyle = "#b9b9b5"; b.fillRect(x, y, s, s * 0.7);
      b.fillStyle = "#e6e6e2"; b.fillRect(x, y, s, 2);
      b.fillStyle = "#8a8a8a"; b.fillRect(x, y + s * 0.7 - 1, s, 1);
    }
  }

  function resize() {
    const r = section.getBoundingClientRect();
    SCALE = r.width < 720 ? 2 : 3;
    W = Math.max(120, Math.round(r.width / SCALE));
    H = Math.max(100, Math.round(r.height / SCALE));
    canvas.width = W; canvas.height = H;
    ctx.imageSmoothingEnabled = false;
    buildBackground();
    if (player) { player.x = Math.min(W - 8, player.x); player.y = Math.min(H - 8, player.y); }
    else player = { x: W / 2, y: H / 2, angle: 0, inv: 0 };
    if (state === "menu" && !enemies.length) for (let i = 0; i < 6; i++) enemies.push(makeEnemy(true));
    render();
  }

  function makeEnemy(decor) {
    const side = Math.floor(Math.random() * 4);
    const pos = [[Math.random() * W, -10], [W + 10, Math.random() * H], [Math.random() * W, H + 10], [-10, Math.random() * H]][side];
    const kind = !decor && wave >= 3 && Math.random() < 0.25 ? "beach" : "popup";
    return {
      x: decor ? Math.random() * W : pos[0], y: decor ? Math.random() * H : pos[1], kind,
      hp: kind === "beach" ? 2 : 1, speed: (kind === "beach" ? 0.034 : 0.024) + wave * 0.0025,
      phase: Math.random() * 6, flash: 0, tx: Math.random() * W, ty: Math.random() * H,
    };
  }

  function beep(freq, type, dur, vol, drop) {
    if (muted || !audio) return;
    const o = audio.createOscillator(), g = audio.createGain();
    o.type = type; o.connect(g); g.connect(audio.destination);
    o.frequency.setValueAtTime(freq, audio.currentTime);
    if (drop) o.frequency.exponentialRampToValueAtTime(drop, audio.currentTime + dur);
    g.gain.setValueAtTime(vol, audio.currentTime);
    g.gain.exponentialRampToValueAtTime(0.001, audio.currentTime + dur);
    o.start(); o.stop(audio.currentTime + dur);
  }

  function burst(x, y, n, color) {
    for (let i = 0; i < n; i++) {
      const a = Math.random() * 6.283, s = 0.02 + Math.random() * 0.09;
      parts.push({ x, y, vx: Math.cos(a) * s, vy: Math.sin(a) * s, life: 300 + Math.random() * 300, color });
    }
  }

  function startGame() {
    const Ctx = window.AudioContext || window.webkitAudioContext;
    if (!audio && Ctx) audio = new Ctx();
    state = "play"; section.dataset.state = "play";
    enemies = []; bullets = []; parts = []; decals = [];
    wave = 0; killed = 0; alive = 0; hp = 5; energy = 1000; locked = false; shake = 0;
    player = { x: W / 2, y: H / 2, angle: 0, inv: 1200 };
    aim = { x: W / 2, y: H / 2 + 30 };
    nextWave();
    syncHud();
    canvas.focus?.();
  }

  function nextWave() {
    wave++;
    spawnLeft = 3 + wave * 2;
    spawnTimer = 600;
    beep(440, "square", 0.12, 0.08, 880);
  }

  function endGame() {
    state = "dead"; section.dataset.state = "dead"; firing = false;
    const s = Math.floor(alive / 1000);
    ui.title.innerHTML = "You lost! <strong>The popups won</strong>";
    ui.stats.textContent = `Closed ${killed} · Wave ${wave} · Alive ${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    ui.start.textContent = "Restart game";
    beep(180, "sine", 0.5, 0.3, 40);
  }

  function shoot() {
    const a = player.angle + (Math.random() - 0.5) * 0.06;
    bullets.push({ x: player.x + Math.cos(a) * 7, y: player.y + Math.sin(a) * 7, vx: Math.cos(a) * 0.3, vy: Math.sin(a) * 0.3 });
    beep(620, "square", 0.05, 0.04, 320);
  }

  function trigger() {
    if (state !== "play" || locked || cool > 0) return;
    shoot();
    cool = 120;
    energy = Math.max(0, energy - 30);
  }

  function update(dt) {
    if (state === "menu" || state === "dead") {
      for (const e of enemies) {
        const d = Math.hypot(e.tx - e.x, e.ty - e.y);
        if (d < 4) { e.tx = Math.random() * W; e.ty = Math.random() * H; }
        else { e.x += (e.tx - e.x) / d * 0.012 * dt; e.y += (e.ty - e.y) / d * 0.012 * dt; }
        e.phase += dt * 0.012;
      }
      for (const p of parts) { p.x += p.vx * dt; p.y += p.vy * dt; p.life -= dt; }
      parts = parts.filter(p => p.life > 0);
      return;
    }
    alive += dt;
    const mx = (keys.has("KeyD") || keys.has("ArrowRight") ? 1 : 0) - (keys.has("KeyA") || keys.has("ArrowLeft") ? 1 : 0);
    const my = (keys.has("KeyS") || keys.has("ArrowDown") ? 1 : 0) - (keys.has("KeyW") || keys.has("ArrowUp") ? 1 : 0);
    const len = Math.hypot(mx, my) || 1;
    player.x = Math.max(6, Math.min(W - 6, player.x + mx / len * 0.085 * dt));
    player.y = Math.max(8, Math.min(H - 8, player.y + my / len * 0.085 * dt));
    player.angle = Math.atan2(aim.y - player.y, aim.x - player.x);
    if (player.inv > 0) player.inv -= dt;

    cool -= dt;
    if (firing && !locked && energy > 0) {
      energy = Math.max(0, energy - 0.42 * dt);
      trigger();
      if (energy <= 0) locked = true;
    } else {
      energy = Math.min(1000, energy + 0.36 * dt);
      if (locked && energy >= 1000) locked = false;
    }

    if (spawnLeft > 0) {
      spawnTimer -= dt;
      if (spawnTimer <= 0) { enemies.push(makeEnemy(false)); spawnLeft--; spawnTimer = Math.max(220, 900 - wave * 60); }
    } else if (!enemies.length) nextWave();

    for (const b of bullets) { b.x += b.vx * dt; b.y += b.vy * dt; }
    bullets = bullets.filter(b => b.x > -4 && b.x < W + 4 && b.y > -4 && b.y < H + 4 && !b.hit);

    for (const e of enemies) {
      const d = Math.hypot(player.x - e.x, player.y - e.y) || 1;
      e.x += (player.x - e.x) / d * e.speed * dt + Math.cos(e.phase) * 0.008 * dt;
      e.y += (player.y - e.y) / d * e.speed * dt;
      e.phase += dt * 0.02;
      if (e.flash > 0) e.flash -= dt;
      for (const b of bullets) {
        if (b.hit || Math.abs(b.x - e.x) > 8 || Math.abs(b.y - e.y) > 7) continue;
        b.hit = true; e.hp--; e.flash = 80;
        burst(b.x, b.y, 3, "#111111");
        if (e.hp <= 0) {
          e.dead = true; killed++;
          burst(e.x, e.y, 16, "#111111"); burst(e.x, e.y, 6, "#ff3001");
          decals.push({ x: e.x, y: e.y });
          if (decals.length > 60) decals.shift();
          beep(160, "sine", 0.22, 0.25, 40);
          shake = Math.max(shake, 3);
        }
      }
      if (!e.dead && d < 9 && player.inv <= 0) {
        e.dead = true; hp--; player.inv = 1100; shake = 9;
        burst(player.x, player.y, 14, "#ff3001");
        beep(90, "square", 0.3, 0.2, 40);
        if (hp <= 0) endGame();
      }
    }
    enemies = enemies.filter(e => !e.dead);
    for (const p of parts) { p.x += p.vx * dt; p.y += p.vy * dt; p.life -= dt; }
    parts = parts.filter(p => p.life > 0);
    if (shake > 0) shake = Math.max(0, shake - dt * 0.03);

    hudTimer -= dt;
    if (hudTimer <= 0) { hudTimer = 120; syncHud(); }
  }

  function syncHud() {
    ui.hearts.textContent = "♥".repeat(Math.max(0, hp));
    ui.wave.textContent = `Wave ${Math.max(1, wave)}`;
    ui.killed.textContent = killed;
    const s = Math.floor(alive / 1000);
    ui.alive.textContent = `Alive ${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    ui.heat.firstElementChild.style.width = `${energy / 10}%`;
    ui.heat.classList.toggle("locked", locked);
  }

  function legs(e) {
    ctx.strokeStyle = "#111111"; ctx.lineWidth = 1;
    const hw = e.kind === "beach" ? 4 : 6;
    for (let i = 0; i < 3; i++) {
      const lift = Math.sin(e.phase + i * 2.1) * 2;
      for (const dir of [-1, 1]) {
        const x0 = e.x + dir * hw, y0 = e.y + 1 + i;
        ctx.beginPath();
        ctx.moveTo(Math.round(x0) + 0.5, Math.round(y0) + 0.5);
        ctx.lineTo(Math.round(x0 + dir * (4 + i)) + 0.5, Math.round(y0 - 2 + lift * dir) + 0.5);
        ctx.lineTo(Math.round(x0 + dir * (6 + i)) + 0.5, Math.round(y0 + 6 + lift * dir) + 0.5);
        ctx.stroke();
      }
    }
  }

  function render() {
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, W, H);
    if (shake > 0) ctx.translate(Math.round((Math.random() - 0.5) * shake), Math.round((Math.random() - 0.5) * shake));
    if (bg) ctx.drawImage(bg, 0, 0);
    ctx.fillStyle = "rgba(17,17,17,.28)";
    for (const d of decals) { ctx.fillRect(Math.round(d.x) - 5, Math.round(d.y) + 2, 10, 2); ctx.fillRect(Math.round(d.x) - 3, Math.round(d.y), 6, 5); }
    const actors = [...enemies];
    if (state !== "menu") actors.push(player);
    actors.sort((a, b) => a.y - b.y);
    for (const a of actors) {
      ctx.fillStyle = "rgba(17,17,17,.22)";
      ctx.fillRect(Math.round(a.x) - 6, Math.round(a.y) + 6, 12, 2);
      if (a === player) {
        if (player.inv > 0 && Math.floor(player.inv / 90) % 2) continue;
        sprite(BOT, a.x, a.y, false);
        ctx.fillStyle = "#111111";
        for (let i = 5; i < 10; i++) ctx.fillRect(Math.round(a.x + Math.cos(player.angle) * i), Math.round(a.y + Math.sin(player.angle) * i), 1, 1);
      } else {
        legs(a);
        sprite(a.kind === "beach" ? BEACH : POPUP, a.x, a.y, a.flash > 0);
      }
    }
    ctx.fillStyle = "#111111";
    for (const b of bullets) ctx.fillRect(Math.round(b.x) - 1, Math.round(b.y) - 1, 2, 2);
    for (const p of parts) { ctx.fillStyle = p.color; ctx.fillRect(Math.round(p.x), Math.round(p.y), p.life > 250 ? 2 : 1, p.life > 250 ? 2 : 1); }
    if (state === "play") {
      const x = Math.round(aim.x), y = Math.round(aim.y);
      ctx.fillStyle = locked ? "#ff3001" : "#111111";
      ctx.fillRect(x - 4, y, 3, 1); ctx.fillRect(x + 2, y, 3, 1); ctx.fillRect(x, y - 4, 1, 3); ctx.fillRect(x, y + 2, 1, 3); ctx.fillRect(x, y, 1, 1);
    }
  }

  function loop(t) {
    if (!visible) { running = false; return; }
    const dt = Math.min(50, t - last || 16);
    last = t;
    update(dt);
    render();
    requestAnimationFrame(loop);
  }

  function setAim(clientX, clientY) {
    const r = canvas.getBoundingClientRect();
    aim.x = (clientX - r.left) / r.width * W;
    aim.y = (clientY - r.top) / r.height * H;
  }

  section.addEventListener("pointermove", e => setAim(e.clientX, e.clientY));
  canvas.addEventListener("pointerdown", e => { if (state === "play") { setAim(e.clientX, e.clientY); player.angle = Math.atan2(aim.y - player.y, aim.x - player.x); firing = true; trigger(); e.preventDefault(); } });
  addEventListener("pointerup", () => (firing = false));
  canvas.addEventListener("touchmove", e => { if (state === "play") e.preventDefault(); }, { passive: false });
  addEventListener("keydown", e => {
    if (state !== "play" || !visible) return;
    if (["Space", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight"].includes(e.code)) e.preventDefault();
    if (e.code === "Space") { firing = true; trigger(); }
    if (e.code === "Escape") endGame();
    keys.add(e.code);
  });
  addEventListener("keyup", e => { keys.delete(e.code); if (e.code === "Space") firing = false; });
  addEventListener("blur", () => { keys.clear(); firing = false; });
  ui.start.addEventListener("click", startGame);
  ui.mute.addEventListener("click", () => {
    muted = !muted;
    ui.mute.textContent = muted ? "Sound off" : "Sound on";
    ui.mute.setAttribute("aria-pressed", muted);
  });
  addEventListener("resize", resize);
  new IntersectionObserver(es => {
    visible = es[0].isIntersecting;
    if (visible && !running) { running = true; last = performance.now(); requestAnimationFrame(loop); }
  }, { threshold: 0.05 }).observe(section);
  resize();
})();

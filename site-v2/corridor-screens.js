import * as THREE from "./vendor/three.module.min.js";
import {
  SCREEN_H,
  SCREEN_W,
  drawAppBody,
  drawCursorAndTouch,
  drawDock,
  drawNotchAndBar,
} from "./corridor-ui.js";

const PROFILES = [
  { clip: "R_SteerTrackpad", phase: 0.06, app: "Mail", bgA: "#16263d", bgB: "#2d4c73", light: true },
  { clip: "L_SteerScreen", phase: 0.28, app: "Safari", bgA: "#0d1b22", bgB: "#163038", light: false },
  { clip: "R_SketchLasso", phase: 0.34, app: "Calendar", bgA: "#231c38", bgB: "#3e3163", light: true },
  { clip: "L_SteerTrackpad", phase: 0.08, app: "Messages", bgA: "#0e1624", bgB: "#1b2b42", light: false },
  { clip: "R_SteerScreen", phase: 0.62, app: "Zed", bgA: "#0e1520", bgB: "#1a283b", light: false },
  { clip: "L_SketchLasso", phase: 0.56, app: "Notes", bgA: "#14121d", bgB: "#242034", light: false },
  { clip: "R_SteerTrackpad", phase: 0.46, app: "Mail", bgA: "#1a2b44", bgB: "#31537c", light: true },
  { clip: "L_SteerScreen", phase: 0.76, app: "Safari", bgA: "#102129", bgB: "#1c3b44", light: false },
];

function sampleMeta(samples, tNorm) {
  if (!samples || !samples.length) {
    return { kind: "hover", su: 0.5, sv: 0.5, sd: 0.2, pu: 0.5, pv: 0.5, pd: 0.2 };
  }
  const n = samples.length;
  const f = (((tNorm % 1) + 1) % 1) * n;
  const i0 = Math.floor(f) % n;
  const i1 = (i0 + 1) % n;
  const a = f - Math.floor(f);
  const s0 = samples[i0];
  const s1 = samples[i1];
  const mix = (k) => s0[k] + (s1[k] - s0[k]) * a;
  return {
    kind: a < 0.5 ? s0.kind : s1.kind,
    su: mix("su"),
    sv: mix("sv"),
    sd: mix("sd"),
    pu: mix("pu"),
    pv: mix("pv"),
    pd: mix("pd"),
  };
}

export function createCorridorScreens(disposables) {
  const screens = PROFILES.map((profile, idx) => {
    const canvas = document.createElement("canvas");
    canvas.width = SCREEN_W;
    canvas.height = SCREEN_H;
    const ctx = canvas.getContext("2d");
    const texture = new THREE.CanvasTexture(canvas);
    texture.colorSpace = THREE.SRGBColorSpace;
    texture.flipY = false;
    texture.anisotropy = 4;
    const material = new THREE.MeshBasicMaterial({ map: texture, toneMapped: false });
    disposables.push(texture, material);
    return { profile, idx, ctx, texture, material };
  });

  let lastPaint = -1;

  function update(timeSeconds, loopSeconds, metaClips, forcePaint = false) {
    if (!forcePaint && lastPaint >= 0 && Math.abs(timeSeconds - lastPaint) < 1 / 30) return;
    lastPaint = timeSeconds;
    const dur = loopSeconds || 6.0;

    for (let i = 0; i < screens.length; i++) {
      const s = screens[i];
      const { ctx, profile } = s;
      const tNorm = (timeSeconds / dur + profile.phase) % 1;
      const sample = sampleMeta(metaClips ? metaClips[profile.clip] : null, tNorm);

      const grad = ctx.createLinearGradient(0, 0, SCREEN_W, SCREEN_H);
      grad.addColorStop(0, profile.bgA);
      grad.addColorStop(1, profile.bgB);
      ctx.fillStyle = grad;
      ctx.fillRect(0, 0, SCREEN_W, SCREEN_H);

      drawAppBody(ctx, profile, i, tNorm, sample);
      drawDock(ctx);
      const cur = drawCursorAndTouch(ctx, sample);
      drawNotchAndBar(ctx, profile.app, (cur.px / SCREEN_W) * 2 - 1, (cur.py / SCREEN_H) * 2 - 1, cur.touching);
      s.texture.needsUpdate = true;
    }
  }

  update(1.4, 6.0, null, true);
  return { screens, profiles: PROFILES, update };
}

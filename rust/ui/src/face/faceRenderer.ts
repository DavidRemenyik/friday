import { EYE_COLOR_HEX } from "../theme/tokens";
import { MOOD_PROFILES } from "./faceBrain";
import type {
  EyeAvatar,
  EyePose,
  FaceMood,
  FacePose,
  FaceStyleOptions,
  Point2D,
} from "./faceTypes";

function ellipse(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
): void {
  ctx.beginPath();
  ctx.ellipse(x + w / 2, y + h / 2, w / 2, h / 2, 0, 0, Math.PI * 2);
}

function pupilAt(
  c: Point2D,
  look: Point2D,
  w: number,
  full: number,
  r: number,
): Point2D {
  return {
    x: c.x + look.x * Math.max(0, w / 2 - r - w * 0.05),
    y: c.y + look.y * Math.max(0, full / 2 - r - w * 0.05),
  };
}

function clipLid(
  ctx: CanvasRenderingContext2D,
  c: Point2D,
  w: number,
  full: number,
  open: number,
  moodName: FaceMood,
  step = 0,
): void {
  const mood = MOOD_PROFILES[moodName];
  if (!(open < 1 || mood.cheek > 0)) return;
  const cut = full * Math.max(1 - open, mood.cheek);
  ctx.beginPath();
  if (moodName === "sassy") {
    let top = c.y - full / 2 + cut;
    if (step > 0) top = Math.round(top / step) * step;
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

interface DrawEyeStyle {
  readonly avatar: EyeAvatar;
  readonly mood: FaceMood;
  readonly tint: string;
  readonly ink: string;
}

function drawEye(
  ctx: CanvasRenderingContext2D,
  eye: EyePose,
  c: Point2D,
  w: number,
  h: number,
  style: DrawEyeStyle,
): void {
  const { avatar, mood, tint, ink } = style;
  ctx.lineWidth = Math.max(1.4, w * 0.26);
  ctx.lineCap = avatar === "pixel" ? "square" : "round";
  ctx.lineJoin = "round";
  ctx.strokeStyle = tint;

  if (eye.shape === "happy") {
    ctx.beginPath();
    ctx.moveTo(c.x - w * 0.5, c.y + h * 0.12);
    ctx.quadraticCurveTo(c.x, c.y - h * 0.42, c.x + w * 0.5, c.y + h * 0.12);
    ctx.stroke();
    return;
  }
  if (eye.shape === "cross") {
    const r = w * 0.42;
    ctx.beginPath();
    ctx.moveTo(c.x - r, c.y - r);
    ctx.lineTo(c.x + r, c.y + r);
    ctx.moveTo(c.x + r, c.y - r);
    ctx.lineTo(c.x - r, c.y + r);
    ctx.stroke();
    return;
  }
  if (eye.shape === "heart") {
    const s = w * 1.2;
    ctx.beginPath();
    ctx.moveTo(c.x, c.y + s * 0.45);
    ctx.bezierCurveTo(
      c.x - s * 0.15,
      c.y + s * 0.3,
      c.x - s * 0.5,
      c.y + s * 0.15,
      c.x - s * 0.5,
      c.y - s * 0.1,
    );
    ctx.bezierCurveTo(
      c.x - s * 0.5,
      c.y - s * 0.45,
      c.x - s * 0.05,
      c.y - s * 0.45,
      c.x,
      c.y - s * 0.25,
    );
    ctx.bezierCurveTo(
      c.x + s * 0.05,
      c.y - s * 0.45,
      c.x + s * 0.5,
      c.y - s * 0.45,
      c.x + s * 0.5,
      c.y - s * 0.1,
    );
    ctx.bezierCurveTo(
      c.x + s * 0.5,
      c.y + s * 0.15,
      c.x + s * 0.15,
      c.y + s * 0.3,
      c.x,
      c.y + s * 0.45,
    );
    ctx.fillStyle = "#ff5c80";
    ctx.fill();
    return;
  }

  const open = Math.max(0, Math.min(1.4, eye.open));
  if (open < 0.16) {
    ctx.beginPath();
    ctx.moveTo(c.x - w * 0.5, c.y);
    ctx.quadraticCurveTo(c.x, c.y + h * 0.22, c.x + w * 0.5, c.y);
    ctx.stroke();
    return;
  }

  ctx.save();
  ctx.fillStyle = tint;
  if (avatar === "glow") {
    const gw = w * 0.92;
    const full = Math.max(gw * 0.45, h * open);
    const at = { x: c.x + eye.look.x * w * 0.12, y: c.y + eye.look.y * w * 0.1 };
    ctx.shadowColor = tint;
    ctx.shadowBlur = w * 0.8;
    ctx.beginPath();
    ctx.roundRect(at.x - gw / 2, at.y - full / 2, gw, full, gw / 2);
    ctx.fill();
  } else if (avatar === "pixel") {
    const u = Math.max(1, Math.round(w / 4));
    const full = Math.round(u * 5 * Math.max(1, open));
    const x = Math.round(c.x - u * 2);
    const y = Math.round(c.y - full / 2);
    clipLid(ctx, c, u * 4, full, open, mood, u);
    ctx.fillRect(x, y, u * 4, full);
    ctx.beginPath();
    ctx.rect(x, y, u * 4, full);
    ctx.clip();
    const px = x + u + Math.round(eye.look.x * u);
    const py = y + full / 2 - u + Math.round(eye.look.y * u * 1.5);
    const size = eye.pupil < 0.8 ? u : u * 2;
    ctx.fillStyle = ink;
    ctx.fillRect(px + (u * 2 - size) / 2, py + (u * 2 - size) / 2, size, size);
  } else if (avatar === "beads") {
    const d = w * 0.82;
    const at = { x: c.x + eye.look.x * w * 0.14, y: c.y + eye.look.y * w * 0.12 };
    const full = d * Math.max(1, open);
    clipLid(ctx, at, d, full, open, mood);
    ellipse(ctx, at.x - d / 2, at.y - full / 2, d, full);
    ctx.fill();
    const shine = d * 0.22;
    ctx.fillStyle = "rgba(255,255,255,0.6)";
    ellipse(ctx, at.x - d * 0.28, at.y - full * 0.3, shine, shine);
    ctx.fill();
  } else {
    const k = avatar === "sparkle" ? 1.2 : 1;
    const ew = w * k;
    const full = (avatar === "sparkle" ? w * 1.2 : h) * Math.max(1, open);
    clipLid(ctx, c, ew, full, open, mood);
    ellipse(ctx, c.x - ew / 2, c.y - full / 2, ew, full);
    ctx.fill();
    ctx.clip();
    const r = w * 0.3 * eye.pupil;
    const p = pupilAt(c, eye.look, ew, full, r);
    ctx.fillStyle = ink;
    ellipse(ctx, p.x - r, p.y - r, r * 2, r * 2);
    ctx.fill();
    if (avatar === "sparkle") {
      const shine = w * 0.14;
      ctx.fillStyle = "#ffffff";
      ellipse(ctx, p.x - r * 0.95, p.y - r * 1.05, shine * 2, shine * 2);
      ctx.fill();
      ctx.fillStyle = "rgba(255,255,255,0.85)";
      ellipse(ctx, p.x + r * 0.35, p.y + r * 0.3, shine, shine);
      ctx.fill();
    }
  }
  ctx.restore();
}

// Port of site/face.js draw() & FridayFace.swift FaceRenderer.draw()
export function drawFace(
  ctx: CanvasRenderingContext2D,
  pose: FacePose,
  t: number,
  width: number,
  height: number,
  options: FaceStyleOptions,
): void {
  const darkInk = Boolean(options.isLight && options.color === "white" && !options.tintOverride);
  const tint = options.tintOverride ?? (darkInk ? "rgba(0,0,0,0.86)" : EYE_COLOR_HEX[options.color]);
  const ink = options.inkOverride ?? (darkInk ? "#ffffff" : "#000000");

  const w = Math.min(width * 0.28, height * 0.33);
  const h = w * 1.38;
  const gap = w * 0.42;
  const k = w / 9;
  const driftX = (pose.left.look.x + pose.right.look.x) * 0.5;
  const driftY = (pose.left.look.y + pose.right.look.y) * 0.5;
  const drift = options.avatar === "glow" || options.avatar === "beads" ? 0.42 : 0.22;
  const cx = width / 2 + pose.offset.x * k + driftX * w * drift;
  const cy = height / 2 + pose.offset.y * k + driftY * w * drift * 0.75;

  const eyeStyle: DrawEyeStyle = { avatar: options.avatar, mood: options.mood, tint, ink };
  drawEye(ctx, pose.left, { x: cx - (gap + w) / 2, y: cy }, w, h * pose.stretch, eyeStyle);
  drawEye(ctx, pose.right, { x: cx + (gap + w) / 2, y: cy }, w, h * pose.stretch, eyeStyle);

  if (pose.snore > 0) {
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillStyle = tint;
    for (let n = 0; n < 2; n++) {
      const p = (t * 0.4 + n * 0.5) % 1;
      ctx.globalAlpha = Math.sin(p * Math.PI) * 0.8 * pose.snore;
      ctx.font = `800 ${w * (0.6 + 0.4 * p)}px ui-rounded, "SF Pro Rounded", system-ui, sans-serif`;
      ctx.fillText("z", cx + gap / 2 + w * (0.7 + 0.5 * p), cy - h * (0.45 + 0.5 * p));
    }
    ctx.globalAlpha = 1;
  }
}

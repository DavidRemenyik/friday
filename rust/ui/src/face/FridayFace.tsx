import { useEffect, useRef } from "react";
import { FaceBrain } from "./faceBrain";
import { drawFace } from "./faceRenderer";
import type {
  EyeAvatar,
  EyeColor,
  FaceInputs,
  FaceMood,
  Point2D,
} from "./faceTypes";

export interface FridayFaceProps {
  readonly inputs: FaceInputs;
  readonly width: number;
  readonly height: number;
  readonly avatar?: EyeAvatar;
  readonly color?: EyeColor;
  readonly mood?: FaceMood;
  readonly isLight?: boolean;
  readonly reduceMotion?: boolean;
  readonly animated?: boolean;
  readonly gazeOverride?: Point2D | null;
  readonly tintOverride?: string;
  readonly inkOverride?: string;
  readonly className?: string;
}

const ZERO_GAZE: Point2D = { x: 0, y: 0 };

function computePointerGaze(
  canvas: HTMLCanvasElement,
  pointer: { readonly x: number; readonly y: number; readonly seen: boolean },
): Point2D {
  if (!pointer.seen) return ZERO_GAZE;
  const rect = canvas.getBoundingClientRect();
  const dx = pointer.x - (rect.left + rect.width / 2);
  const dy = pointer.y - (rect.top + rect.height / 2);
  const dist = Math.max(1, Math.hypot(dx, dy));
  const reach = Math.min(1, dist / 180);
  return { x: (dx / dist) * reach, y: (dy / dist) * reach };
}

export function FridayFace({
  inputs,
  width,
  height,
  avatar = "classic",
  color = "white",
  mood = "happy",
  isLight = false,
  reduceMotion = false,
  animated = true,
  gazeOverride = null,
  tintOverride,
  inkOverride,
  className,
}: FridayFaceProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const brainRef = useRef<FaceBrain | null>(null);
  const pointerRef = useRef({ x: 0, y: 0, seen: false });
  const latestRef = useRef({
    inputs,
    width,
    height,
    avatar,
    color,
    mood,
    isLight,
    reduceMotion,
    animated,
    gazeOverride,
    tintOverride,
    inkOverride,
  });

  latestRef.current = {
    inputs,
    width,
    height,
    avatar,
    color,
    mood,
    isLight,
    reduceMotion,
    animated,
    gazeOverride,
    tintOverride,
    inkOverride,
  };

  useEffect(() => {
    const onMove = (e: PointerEvent) => {
      if (e.pointerType !== "touch") {
        pointerRef.current = { x: e.clientX, y: e.clientY, seen: true };
      }
    };
    window.addEventListener("pointermove", onMove, { passive: true });
    return () => window.removeEventListener("pointermove", onMove);
  }, []);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    if (!brainRef.current) {
      brainRef.current = new FaceBrain();
    }
    const brain = brainRef.current;

    const paint = (tSeconds: number, useStatic: boolean) => {
      const cfg = latestRef.current;
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      const targetW = Math.max(1, Math.round(cfg.width * dpr));
      const targetH = Math.max(1, Math.round(cfg.height * dpr));
      if (canvas.width !== targetW || canvas.height !== targetH) {
        canvas.width = targetW;
        canvas.height = targetH;
      }
      const ctx = canvas.getContext("2d");
      if (!ctx) return;

      const cursor = cfg.gazeOverride ?? computePointerGaze(canvas, pointerRef.current);
      const pose = useStatic
        ? FaceBrain.staticPose(cfg.inputs, cursor, cfg.mood)
        : brain.pose(tSeconds, cfg.inputs, cursor, cfg.mood);

      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, cfg.width, cfg.height);
      drawFace(ctx, pose, useStatic ? 0 : tSeconds, cfg.width, cfg.height, {
        avatar: cfg.avatar,
        color: cfg.color,
        mood: cfg.mood,
        isLight: cfg.isLight,
        tintOverride: cfg.tintOverride,
        inkOverride: cfg.inkOverride,
      });
    };

    if (!animated || reduceMotion) {
      paint(0, true);
      const mq = window.matchMedia(`(resolution: ${window.devicePixelRatio || 1}dppx)`);
      const repaint = () => paint(0, true);
      mq.addEventListener("change", repaint);
      window.addEventListener("resize", repaint);
      return () => {
        mq.removeEventListener("change", repaint);
        window.removeEventListener("resize", repaint);
      };
    }

    let rafId = 0;
    let lastPaint = 0;
    let lastDpr = window.devicePixelRatio || 1;
    const tick = (nowMs: number) => {
      const cfg = latestRef.current;
      const curDpr = window.devicePixelRatio || 1;
      const dprChanged = curDpr !== lastDpr;
      const idleThrottle = cfg.inputs.phase === "idle" && !cfg.inputs.awake ? 50 : 0;
      if (dprChanged || idleThrottle === 0 || nowMs - lastPaint >= idleThrottle) {
        lastDpr = curDpr;
        lastPaint = nowMs;
        paint(nowMs / 1000, false);
      }
      rafId = window.requestAnimationFrame(tick);
    };
    rafId = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(rafId);
  }, [animated, reduceMotion, inputs, width, height, avatar, color, mood, isLight, gazeOverride, tintOverride, inkOverride]);

  return (
    <canvas
      ref={canvasRef}
      aria-hidden="true"
      className={className}
      style={{ width, height, display: "block" }}
    />
  );
}

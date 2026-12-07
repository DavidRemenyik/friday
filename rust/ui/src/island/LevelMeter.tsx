import { useEffect, useRef } from "react";

export interface LevelMeterProps {
  readonly color: string;
  readonly level: number;
  readonly muted: boolean;
  readonly reduceMotion: boolean;
  readonly size?: number;
}

// LevelMeter (IslandVisuals.swift)
export function computeMeterBarHeights(
  tSeconds: number,
  level: number,
  muted: boolean,
  reduceMotion: boolean,
  size: number,
): readonly [number, number, number] {
  const energy = muted ? 0 : Math.max(0, Math.min(1, level));
  const barW = size * 0.34;
  const minH = barW;
  const maxH = size * 2.2;

  const heightFor = (i: number): number => {
    const wave =
      reduceMotion || muted
        ? 0.5
        : 0.5 + 0.5 * Math.sin(tSeconds * (5.1 + i * 1.3) + i * 2.1);
    const shape = i === 1 ? 1.0 : 0.72;
    const idle = muted ? 0 : 0.14 * wave;
    const fill = Math.min(1, idle + energy * shape * (0.65 + 0.35 * wave));
    return minH + (maxH - minH) * fill;
  };

  return [heightFor(0), heightFor(1), heightFor(2)];
}

export function LevelMeter({
  color,
  level,
  muted,
  reduceMotion,
  size = 7,
}: LevelMeterProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const latestRef = useRef({ color, level, muted, reduceMotion, size });
  latestRef.current = { color, level, muted, reduceMotion, size };

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;

    const paint = (tSeconds: number) => {
      const cfg = latestRef.current;
      const box = cfg.size * 3;
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      const px = Math.max(1, Math.round(box * dpr));
      if (canvas.width !== px || canvas.height !== px) {
        canvas.width = px;
        canvas.height = px;
      }
      const ctx = canvas.getContext("2d");
      if (!ctx) return;

      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, box, box);

      const barW = cfg.size * 0.34;
      const gap = barW * 0.9;
      const totalW = barW * 3 + gap * 2;
      const startX = (box - totalW) * 0.5;
      const heights = computeMeterBarHeights(
        tSeconds,
        cfg.level,
        cfg.muted,
        cfg.reduceMotion,
        cfg.size,
      );

      ctx.fillStyle = cfg.color;
      ctx.globalAlpha = cfg.muted ? 0.55 : 1;
      for (let i = 0; i < 3; i++) {
        const h = heights[i] ?? barW;
        const x = startX + i * (barW + gap);
        const y = (box - h) * 0.5;
        ctx.beginPath();
        ctx.roundRect(x, y, barW, h, barW * 0.5);
        ctx.fill();
      }
      ctx.globalAlpha = 1;
    };

    paint(0);
    if (reduceMotion || muted) {
      const mq = window.matchMedia(`(resolution: ${window.devicePixelRatio || 1}dppx)`);
      const repaint = () => paint(0);
      mq.addEventListener("change", repaint);
      window.addEventListener("resize", repaint);
      const rafId = window.requestAnimationFrame(repaint);
      return () => {
        window.cancelAnimationFrame(rafId);
        mq.removeEventListener("change", repaint);
        window.removeEventListener("resize", repaint);
      };
    }

    let rafId = 0;
    let last = 0;
    const tick = (nowMs: number) => {
      if (nowMs - last >= 33) {
        last = nowMs;
        paint(nowMs / 1000);
      }
      rafId = window.requestAnimationFrame(tick);
    };
    rafId = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(rafId);
  }, [color, level, muted, reduceMotion, size]);

  const box = size * 3;
  return (
    <canvas
      ref={canvasRef}
      aria-hidden="true"
      className="island-level-meter"
      style={{ width: box, height: box, display: "block" }}
    />
  );
}

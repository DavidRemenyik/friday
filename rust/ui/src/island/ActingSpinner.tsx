import { useEffect, useRef } from "react";
import { ISLAND_PALETTE_DARK, type IslandPalette } from "../theme/tokens";

export interface ActingSpinnerProps {
  readonly reduceMotion: boolean;
  readonly size?: number;
  readonly palette?: IslandPalette;
}

// ActingOrbitalSpinner (IslandVisuals.swift)
export function ActingSpinner({
  reduceMotion,
  size = 15,
  palette = ISLAND_PALETTE_DARK,
}: ActingSpinnerProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;

    const draw = (tSeconds: number) => {
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      const px = Math.max(1, Math.round(size * dpr));
      if (canvas.width !== px || canvas.height !== px) {
        canvas.width = px;
        canvas.height = px;
      }
      const ctx = canvas.getContext("2d");
      if (!ctx) return;

      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, size, size);

      const cx = size * 0.5;
      const cy = size * 0.5;
      const radius = Math.max(1, size * 0.5 - 2.0);

      ctx.beginPath();
      ctx.arc(cx, cy, radius, 0, Math.PI * 2);
      ctx.strokeStyle = palette.spinnerTrack;
      ctx.lineWidth = 1.7;
      ctx.stroke();

      const baseAngle = reduceMotion ? -Math.PI * 0.5 : tSeconds * 4.4;
      const sweep = reduceMotion
        ? Math.PI * 1.15
        : Math.PI * 0.92 + 0.36 * Math.sin(tSeconds * 2.4);
      const segments = 18;

      ctx.lineWidth = 1.9;
      ctx.lineCap = "round";
      for (let s = 0; s < segments; s++) {
        const f0 = s / segments;
        const f1 = (s + 1) / segments;
        ctx.beginPath();
        ctx.arc(cx, cy, radius, baseAngle + f0 * sweep, baseAngle + f1 * sweep);
        ctx.strokeStyle = palette.accentSystem;
        ctx.globalAlpha = 0.15 + 0.85 * f1;
        ctx.stroke();
      }
      ctx.globalAlpha = 1;

      const tipAngle = baseAngle + sweep;
      const tipX = cx + Math.cos(tipAngle) * radius;
      const tipY = cy + Math.sin(tipAngle) * radius;
      ctx.beginPath();
      ctx.arc(tipX, tipY, 1.5, 0, Math.PI * 2);
      ctx.fillStyle = palette.accentSystemLight;
      ctx.fill();
    };

    if (reduceMotion) {
      draw(0);
      return;
    }

    let rafId = 0;
    const tick = (nowMs: number) => {
      draw(nowMs / 1000);
      rafId = window.requestAnimationFrame(tick);
    };
    rafId = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(rafId);
  }, [reduceMotion, size, palette]);

  return (
    <canvas
      ref={canvasRef}
      aria-hidden="true"
      style={{ width: size, height: size, display: "block", flexShrink: 0 }}
    />
  );
}

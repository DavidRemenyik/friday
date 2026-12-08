import { emit, listen } from "@tauri-apps/api/event";
import { useEffect, useRef } from "react";

type LassoPoint = {
  readonly x: number;
  readonly y: number;
};

type LassoPointsPayload = {
  readonly points: readonly LassoPoint[];
  readonly bounds: {
    readonly x: number;
    readonly y: number;
    readonly width: number;
    readonly height: number;
  };
  readonly inkHex: string;
};

function drawSmoothPath(
  ctx: CanvasRenderingContext2D,
  points: readonly LassoPoint[],
): void {
  const first = points[0];
  if (!first || points.length < 2) return;
  ctx.beginPath();
  ctx.moveTo(first.x, first.y);
  for (let i = 1; i < points.length - 1; i++) {
    const cur = points[i];
    const next = points[i + 1];
    if (cur && next) {
      ctx.quadraticCurveTo(cur.x, cur.y, (cur.x + next.x) * 0.5, (cur.y + next.y) * 0.5);
    }
  }
  const last = points[points.length - 1];
  if (last) {
    ctx.lineTo(last.x, last.y);
  }
}

export function LassoOverlay() {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    let cancelled = false;
    const unlisteners: Array<() => void> = [];

    const clearCanvas = () => {
      const canvas = canvasRef.current;
      if (!canvas) return;
      canvas.style.opacity = "1";
      const ctx = canvas.getContext("2d");
      if (ctx) {
        ctx.clearRect(0, 0, canvas.width, canvas.height);
      }
    };

    const renderStroke = (payload: LassoPointsPayload) => {
      const canvas = canvasRef.current;
      if (!canvas) return;
      const ratio = window.devicePixelRatio || 1;
      const width = Math.max(1, window.innerWidth);
      const height = Math.max(1, window.innerHeight);
      if (canvas.width !== Math.round(width * ratio) || canvas.height !== Math.round(height * ratio)) {
        canvas.width = Math.round(width * ratio);
        canvas.height = Math.round(height * ratio);
      }
      const ctx = canvas.getContext("2d");
      if (!ctx) return;
      ctx.save();
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
      ctx.clearRect(0, 0, width, height);
      canvas.style.opacity = "1";

      const bw = payload.bounds.width > 0 ? payload.bounds.width : width;
      const bh = payload.bounds.height > 0 ? payload.bounds.height : height;
      const mapped = payload.points.map((pt) => ({
        x: ((pt.x - payload.bounds.x) / bw) * width,
        y: ((pt.y - payload.bounds.y) / bh) * height,
      }));
      if (mapped.length < 2) {
        ctx.restore();
        return;
      }

      ctx.lineCap = "round";
      ctx.lineJoin = "round";

      drawSmoothPath(ctx, mapped);
      ctx.strokeStyle = "rgba(8, 13, 31, 0.4)";
      ctx.lineWidth = 8;
      ctx.shadowBlur = 0;
      ctx.stroke();

      drawSmoothPath(ctx, mapped);
      ctx.strokeStyle = payload.inkHex || "#38b6ff";
      ctx.lineWidth = 4.5;
      ctx.shadowColor = payload.inkHex || "#38b6ff";
      ctx.shadowBlur = 12;
      ctx.stroke();
      ctx.restore();
    };

    const boot = async () => {
      unlisteners.push(
        await listen<LassoPointsPayload>("lasso-points", ({ payload }) => {
          renderStroke(payload);
        }),
      );
      unlisteners.push(
        await listen("lasso-clear", () => {
          clearCanvas();
        }),
      );
      unlisteners.push(
        await listen("lasso-fade", () => {
          const canvas = canvasRef.current;
          if (canvas) {
            canvas.style.transition = "opacity 0.4s ease";
            canvas.style.opacity = "0";
          }
        }),
      );
      if (!cancelled) {
        await emit("lasso-ready", {});
      }
    };

    void boot();
    return () => {
      cancelled = true;
      for (const unlisten of unlisteners) unlisten();
    };
  }, []);

  return (
    <canvas
      ref={canvasRef}
      style={{
        position: "fixed",
        inset: 0,
        width: "100%",
        height: "100%",
        pointerEvents: "none",
        background: "transparent",
      }}
    />
  );
}

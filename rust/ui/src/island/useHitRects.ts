import { invoke } from "@tauri-apps/api/core";
import { useCallback, useEffect, useRef, type RefObject } from "react";
import { isTauriRuntime } from "../state/useAppState";

export interface HitRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

declare global {
  interface Window {
    __fridayHitRects?: readonly HitRect[];
  }
}

export function domRectToHitRect(box: DOMRect): HitRect | null {
  if (box.width <= 0 || box.height <= 0) return null;
  const x = Math.floor(box.left);
  const y = Math.floor(box.top);
  const width = Math.ceil(box.right) - x;
  const height = Math.ceil(box.bottom) - y;
  if (width <= 0 || height <= 0) return null;
  return { x, y, width, height };
}

export function hitRectsEqual(
  a: readonly HitRect[],
  b: readonly HitRect[],
): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    const ra = a[i];
    const rb = b[i];
    if (!ra || !rb) return false;
    if (
      ra.x !== rb.x ||
      ra.y !== rb.y ||
      ra.width !== rb.width ||
      ra.height !== rb.height
    ) {
      return false;
    }
  }
  return true;
}

export function useHitRects(
  refs: readonly RefObject<HTMLElement | null>[],
  disabled: boolean,
): () => void {
  const lastRef = useRef<readonly HitRect[] | null>(null);
  const refsRef = useRef(refs);
  refsRef.current = refs;

  const report = useCallback(() => {
    const rects: HitRect[] = [];
    if (!disabled) {
      for (const ref of refsRef.current) {
        const el = ref.current;
        if (!el) continue;
        const rect = domRectToHitRect(el.getBoundingClientRect());
        if (rect) rects.push(rect);
      }
    }

    if (lastRef.current && hitRectsEqual(lastRef.current, rects)) {
      return;
    }
    lastRef.current = rects;
    window.__fridayHitRects = rects;
    if (isTauriRuntime()) {
      void invoke("set_interactive", { rects });
    }
  }, [disabled]);

  useEffect(() => {
    const observer = new ResizeObserver(report);
    for (const ref of refsRef.current) {
      if (ref.current) observer.observe(ref.current);
    }
    report();
    window.addEventListener("resize", report);
    return () => {
      observer.disconnect();
      window.removeEventListener("resize", report);
    };
  }, [report, refs]);

  return report;
}

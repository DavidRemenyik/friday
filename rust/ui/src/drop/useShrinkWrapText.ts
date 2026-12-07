import { useLayoutEffect, type RefObject } from "react";

interface LineSpan {
  top: number;
  left: number;
  right: number;
}

export function useShrinkWrapText(
  textRef: RefObject<HTMLElement | null>,
  textKey: string,
  maxWidth: number,
  onMeasured?: () => void,
): void {
  useLayoutEffect(() => {
    const el = textRef.current;
    if (!el) return;

    const measure = () => {
      el.style.width = "";
      const range = document.createRange();
      range.selectNodeContents(el);
      const rects = range.getClientRects();
      const lines: LineSpan[] = [];
      for (const rect of rects) {
        if (rect.width <= 0 || rect.height <= 0) continue;
        const existing = lines.find((line) => Math.abs(line.top - rect.top) < 4);
        if (existing) {
          existing.left = Math.min(existing.left, rect.left);
          existing.right = Math.max(existing.right, rect.right);
        } else {
          lines.push({ top: rect.top, left: rect.left, right: rect.right });
        }
      }
      if (lines.length > 1) {
        let maxLineW = 0;
        for (const line of lines) {
          const span = line.right - line.left;
          if (span > maxLineW) maxLineW = span;
        }
        if (maxLineW > 0) {
          el.style.width = `${Math.ceil(maxLineW) + 1}px`;
        }
      }
      onMeasured?.();
    };

    measure();
    const fonts = document.fonts;
    if (fonts && fonts.status !== "loaded") {
      let alive = true;
      void fonts.ready.then(() => {
        if (alive) measure();
      });
      return () => {
        alive = false;
      };
    }
    return undefined;
  }, [textRef, textKey, maxWidth, onMeasured]);
}

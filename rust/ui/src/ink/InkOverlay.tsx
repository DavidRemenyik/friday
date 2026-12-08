import { emit, listen } from "@tauri-apps/api/event";
import { useEffect, useRef } from "react";

type InkBeginPayload = {
  readonly w: number;
  readonly h: number;
  readonly ink: string;
  readonly spoken: boolean;
  readonly brightness?: {
    readonly cols: number;
    readonly rows: number;
    readonly values: readonly number[];
  };
};

type InkFeedPayload = {
  readonly code: string;
  readonly done: boolean;
};

type InkIndexPayload = {
  readonly index: number;
};

type InkLiveSession = {
  update(code: string, done: boolean): void;
  lineStart(index: number): void;
  lineEnd(index: number): void;
  finishNow(): void;
  stop(): void;
};

type InkWindowGlobals = Window & {
  inkSetColour?: (hex: string) => void;
  inkDraw?: {
    setPen(opts: Record<string, unknown>): void;
    live(
      canvas: { w: number; h: number; surface: string },
      stage: HTMLElement,
      opts: {
        width: number;
        pace: string;
        speech: string;
        codeStart: number;
        onSay: (lines: readonly (string | { readonly text?: string })[]) => void;
        onDone: (report?: { readonly errors?: readonly unknown[] }) => void;
      },
    ): InkLiveSession;
  };
  fridayStage?: {
    attach(): void;
    clear(): void;
  };
  fridayInkColour?: string;
  fridayInkLog?: (text: string) => void;
  __inkFor?: (x: number, y: number, w: number, h: number) => string;
  __lumFor?: (x: number, y: number, w: number, h: number) => number;
  __canvasUnitPoints?: number;
};

function loadScript(src: string): Promise<void> {
  return new Promise((resolve, reject) => {
    const existing = document.querySelector<HTMLScriptElement>(`script[src="${src}"]`);
    if (existing) {
      resolve();
      return;
    }
    const script = document.createElement("script");
    script.src = src;
    script.async = false;
    script.onload = () => resolve();
    script.onerror = () => reject(new Error(`failed to load ${src}`));
    document.head.appendChild(script);
  });
}

function installFont(): void {
  if (document.getElementById("friday-ink-style")) {
    return;
  }
  const style = document.createElement("style");
  style.id = "friday-ink-style";
  style.textContent = `
    @font-face {
      font-family: 'Friday Hand';
      src: url('/ink/hand.woff2') format('woff2');
      font-weight: 100 900;
    }
    svg text { font-weight: 800 !important; }
    html, body, #root { margin: 0; padding: 0; overflow: hidden; background: transparent !important; width: 100%; height: 100%; }
  `;
  document.head.appendChild(style);
}

export function InkOverlay() {
  const stageRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    installFont();
    let cancelled = false;
    let live: InkLiveSession | null = null;
    let pieces = "";
    let canvas = { w: 1280, h: 800 };
    let light: { cols: number; rows: number; values: readonly number[] } | null = null;
    const unlisteners: Array<() => void> = [];
    const win = window as InkWindowGlobals;

    const brightness = (x: number, y: number, w: number, h: number): number => {
      if (!light) return 0;
      const sx = light.cols / canvas.w;
      const sy = light.rows / canvas.h;
      const x0 = Math.max(0, Math.floor(x * sx));
      const x1 = Math.min(light.cols - 1, Math.floor((x + w) * sx));
      const y0 = Math.max(0, Math.floor(y * sy));
      const y1 = Math.min(light.rows - 1, Math.floor((y + h) * sy));
      let sum = 0;
      let count = 0;
      for (let r = y0; r <= y1; r++) {
        for (let c = x0; c <= x1; c++) {
          sum += light.values[r * light.cols + c] ?? 0;
          count++;
        }
      }
      return count > 0 ? sum / count / 255 : 0;
    };

    const clearStage = () => {
      if (live) {
        live.stop();
        live = null;
      }
      if (stageRef.current) {
        stageRef.current.innerHTML = "";
      }
      win.fridayStage?.clear();
    };

    const postLog = (text: string) => {
      void emit("ink-log", { text });
    };

    win.fridayInkLog = postLog;
    win.__inkFor = (x, y, w, h) => (brightness(x, y, w, h) > 0.55 ? "#15171C" : "#FFFFFF");
    win.__lumFor = brightness;

    const onError = (e: ErrorEvent) => {
      postLog(`Ink script error: ${e.message} at line ${e.lineno}`);
    };
    window.addEventListener("error", onError);

    const boot = async () => {
      try {
        for (const src of [
          "/ink/engine.js",
          "/ink/solid.js",
          "/ink/solid-parts.js",
          "/ink/names.js",
          "/ink/stage.js",
        ]) {
          await loadScript(src);
        }
        const resp = await fetch("/ink/pieces.js");
        if (resp.ok) {
          pieces = await resp.text();
        }
        if (cancelled) return;
        win.fridayStage?.attach();

        unlisteners.push(
          await listen<InkBeginPayload>("ink-begin", ({ payload }) => {
            clearStage();
            if (payload.brightness) {
              light = payload.brightness;
            }
            canvas = { w: payload.w, h: payload.h };
            win.inkSetColour?.(payload.ink);
            win.fridayInkColour = payload.ink;
            const bright = brightness(0, 0, canvas.w, canvas.h) > 0.45;
            win.inkDraw?.setPen({
              per: 1400,
              base: 0.25,
              min: 0.3,
              max: 1.4,
              ease: "cubic-bezier(0.35,0.2,0.55,0.95)",
              wash: true,
              washMaxArea: 60000,
              halo: bright
                ? {
                    [payload.ink]: [
                      ["#080E1E", 0.16, 7],
                      ["#080E1E", 0.45, 3],
                    ],
                  }
                : null,
            });
            win.__canvasUnitPoints = window.innerWidth / payload.w;
            if (stageRef.current && win.inkDraw) {
              live = win.inkDraw.live(
                { w: payload.w, h: payload.h, surface: "none" },
                stageRef.current,
                {
                  width: window.innerWidth,
                  pace: "speech",
                  speech: payload.spoken ? "external" : "estimate",
                  codeStart: pieces.length + 1,
                  onSay: (lines) => {
                    const out = lines.map((line) =>
                      typeof line === "string" ? line : (line.text ?? ""),
                    );
                    void emit("ink-lines", { lines: out });
                  },
                  onDone: (report) => {
                    const errors = (report?.errors ?? []).map(String);
                    void emit("ink-done", { errors });
                  },
                },
              );
            }
          }),
        );

        unlisteners.push(
          await listen<InkFeedPayload>("ink-feed", ({ payload }) => {
            if (live) {
              live.update(`${pieces}\n${payload.code}`, payload.done);
            }
          }),
        );
        unlisteners.push(
          await listen<InkIndexPayload>("ink-line-start", ({ payload }) => {
            live?.lineStart(payload.index);
          }),
        );
        unlisteners.push(
          await listen<InkIndexPayload>("ink-line-end", ({ payload }) => {
            live?.lineEnd(payload.index);
          }),
        );
        unlisteners.push(
          await listen("ink-finish", () => {
            live?.finishNow();
          }),
        );
        unlisteners.push(
          await listen("ink-clear", () => {
            clearStage();
          }),
        );

        await emit("ink-ready", {});
      } catch (err) {
        if (err instanceof Error) {
          postLog(`Ink boot failed: ${err.message}`);
        } else {
          postLog("Ink boot failed");
        }
      }
    };

    void boot();
    return () => {
      cancelled = true;
      window.removeEventListener("error", onError);
      for (const unlisten of unlisteners) unlisten();
      clearStage();
    };
  }, []);

  return (
    <div
      id="stage"
      ref={stageRef}
      style={{
        position: "fixed",
        inset: 0,
        pointerEvents: "none",
        background: "transparent",
      }}
    />
  );
}

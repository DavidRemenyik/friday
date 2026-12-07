import { useEffect, useRef, useState } from "react";
import { stepSpring, type SpringState } from "../physics/spring";
import type { SpringSpec } from "../theme/tokens";

export interface AnimatedSize {
  readonly width: number;
  readonly height: number;
}

export function useSpringSize(
  targetWidth: number,
  targetHeight: number,
  spec: SpringSpec,
  reduceMotion: boolean,
  onFrame?: () => void,
): AnimatedSize {
  const [size, setSize] = useState<AnimatedSize>({
    width: targetWidth,
    height: targetHeight,
  });
  const mountedRef = useRef(false);
  const widthState = useRef<SpringState>({ value: targetWidth, velocity: 0 });
  const heightState = useRef<SpringState>({ value: targetHeight, velocity: 0 });
  const onFrameRef = useRef(onFrame);
  onFrameRef.current = onFrame;

  useEffect(() => {
    if (!mountedRef.current || reduceMotion) {
      mountedRef.current = true;
      widthState.current = { value: targetWidth, velocity: 0 };
      heightState.current = { value: targetHeight, velocity: 0 };
      setSize({ width: targetWidth, height: targetHeight });
      onFrameRef.current?.();
      return;
    }

    let rafId = 0;
    let lastMs = performance.now();

    const tick = (nowMs: number) => {
      const dt = (nowMs - lastMs) / 1000;
      lastMs = nowMs;

      const nextW = stepSpring(widthState.current, targetWidth, spec, dt);
      const nextH = stepSpring(heightState.current, targetHeight, spec, dt);
      widthState.current = nextW.state;
      heightState.current = nextH.state;

      setSize({
        width: Math.max(16, nextW.state.value),
        height: Math.max(16, nextH.state.value),
      });
      onFrameRef.current?.();

      if (!nextW.settled || !nextH.settled) {
        rafId = window.requestAnimationFrame(tick);
      }
    };

    rafId = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(rafId);
  }, [targetWidth, targetHeight, spec, reduceMotion]);

  return size;
}

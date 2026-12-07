import type { SpringSpec } from "../theme/tokens";

export interface SpringState {
  readonly value: number;
  readonly velocity: number;
}

export interface SpringStepResult {
  readonly state: SpringState;
  readonly settled: boolean;
}

// Mirrors SwiftUI Spring(duration:bounce:) and IslandController.animatePanel
export function springConstants(spec: SpringSpec): {
  readonly stiffness: number;
  readonly damping: number;
} {
  const duration = Math.max(0.05, spec.duration);
  const bounce = Math.min(0.95, Math.max(-0.95, spec.bounce));
  const omega = (2 * Math.PI) / duration;
  const stiffness = omega * omega;
  const damping = 2 * (1 - bounce) * omega;
  return { stiffness, damping };
}

export function stepSpring(
  current: SpringState,
  target: number,
  spec: SpringSpec,
  dtSeconds: number,
): SpringStepResult {
  const dt = Math.min(Math.max(dtSeconds, 0.0005), 1 / 30);
  const { stiffness, damping } = springConstants(spec);
  const substeps = dt > 1 / 90 ? 2 : 1;
  const h = dt / substeps;

  let value = current.value;
  let velocity = current.velocity;

  for (let i = 0; i < substeps; i++) {
    const accel = (target - value) * stiffness - velocity * damping;
    velocity += accel * h;
    value += velocity * h;
  }

  const settled = Math.abs(target - value) < 0.25 && Math.abs(velocity) < 1.5;
  if (settled) {
    return { state: { value: target, velocity: 0 }, settled: true };
  }
  return { state: { value, velocity }, settled: false };
}

// Mirrors IslandShakeEffect (NotchShape.swift): amplitude * sin(p * 2π * shakes) * (1 - p)^2
export function errorShakeOffset(
  progress: number,
  amplitude = 6,
  shakes = 3,
): number {
  if (progress <= 0 || progress >= 1) return 0;
  const decay = 1 - progress;
  return amplitude * Math.sin(progress * Math.PI * 2 * shakes) * decay * decay;
}

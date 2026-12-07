import { describe, expect, test } from "bun:test";
import { ISLAND_MOTION } from "../theme/tokens";
import { errorShakeOffset, springConstants, stepSpring } from "./spring";

describe("spring physics", () => {
  test("hoverSpring overshoots target then settles within 1.5s", () => {
    let state = { value: 66, velocity: 0 };
    let maxVal = state.value;
    let settled = false;

    for (let i = 0; i < 90; i++) {
      const next = stepSpring(state, 128, ISLAND_MOTION.hoverSpring, 1 / 60);
      state = next.state;
      maxVal = Math.max(maxVal, state.value);
      if (next.settled) {
        settled = true;
        break;
      }
    }

    expect(maxVal).toBeGreaterThan(128);
    expect(settled).toBe(true);
    expect(state.value).toBe(128);
    expect(state.velocity).toBe(0);
  });

  test("critically damped composeCloseSpring converges without overshoot", () => {
    let state = { value: 128, velocity: 0 };
    let minVal = state.value;
    let settled = false;

    for (let i = 0; i < 90; i++) {
      const next = stepSpring(state, 66, ISLAND_MOTION.composeCloseSpring, 1 / 60);
      state = next.state;
      minVal = Math.min(minVal, state.value);
      if (next.settled) {
        settled = true;
        break;
      }
    }

    expect(minVal).toBeGreaterThanOrEqual(66);
    expect(settled).toBe(true);
    expect(state.value).toBe(66);
  });

  test("springConstants match SwiftUI animatePanel omega formula", () => {
    const { stiffness, damping } = springConstants(ISLAND_MOTION.panelSpring);
    const omega = (2 * Math.PI) / 0.42;
    expect(stiffness).toBeCloseTo(omega * omega, 4);
    expect(damping).toBeCloseTo(2 * (1 - 0.32) * omega, 4);
  });

  test("errorShakeOffset starts and ends at zero and decays monotonically in envelope", () => {
    expect(errorShakeOffset(0)).toBe(0);
    expect(errorShakeOffset(1)).toBe(0);
    expect(Math.abs(errorShakeOffset(0.08))).toBeGreaterThan(
      Math.abs(errorShakeOffset(0.75)),
    );
    expect(errorShakeOffset(-0.2)).toBe(0);
    expect(errorShakeOffset(1.5)).toBe(0);
  });
});

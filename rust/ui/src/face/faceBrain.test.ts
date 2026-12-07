import { describe, expect, test } from "bun:test";
import { FaceBrain } from "./faceBrain";
import type { FaceInputs } from "./faceTypes";

const ZERO = { x: 0, y: 0 };

function baseInputs(overrides: Partial<FaceInputs> = {}): FaceInputs {
  return {
    phase: "idle",
    micClosed: false,
    micLevel: 0,
    outLevel: 0,
    ...overrides,
  };
}

describe("FaceBrain", () => {
  test("listening widens eyes with micLevel and narrows when micClosed", () => {
    const loudBrain = new FaceBrain(() => 0.9);
    const mutedBrain = new FaceBrain(() => 0.9);
    let loudPose = loudBrain.pose(0, baseInputs({ phase: "listening", micLevel: 0.9, startAwake: true }), ZERO, "calm");
    let mutedPose = mutedBrain.pose(0, baseInputs({ phase: "listening", micLevel: 0.9, micClosed: true, startAwake: true }), ZERO, "calm");

    for (let i = 1; i <= 45; i++) {
      const t = i / 60;
      loudPose = loudBrain.pose(t, baseInputs({ phase: "listening", micLevel: 0.9, startAwake: true }), ZERO, "calm");
      mutedPose = mutedBrain.pose(t, baseInputs({ phase: "listening", micLevel: 0.9, micClosed: true, startAwake: true }), ZERO, "calm");
    }

    expect(loudPose.left.open).toBeGreaterThan(1.15);
    expect(mutedPose.left.open).toBeCloseTo(0.78, 1);
  });

  test("speaking lifts and stretches eyes in proportion to outLevel", () => {
    const brain = new FaceBrain(() => 0.9);
    let pose = brain.pose(0, baseInputs({ phase: "speaking", outLevel: 0.85, startAwake: true }), ZERO, "calm");

    for (let i = 1; i <= 45; i++) {
      pose = brain.pose(i / 60, baseInputs({ phase: "speaking", outLevel: 0.85, startAwake: true }), ZERO, "calm");
    }

    expect(pose.left.open).toBeLessThan(0.8);
    expect(pose.offset.y).toBeLessThan(-1.0);
    expect(pose.stretch).toBeGreaterThan(1.06);
  });

  test("idle asleep keeps eyes closed while awake opens and follows cursor", () => {
    const brain = new FaceBrain(() => 0.9);
    const asleepPose = brain.pose(0.1, baseInputs({ phase: "idle", awake: false }), { x: 0.8, y: 0.2 }, "calm");
    expect(asleepPose.left.open).toBeLessThan(0.16);

    let awakePose = asleepPose;
    for (let i = 1; i <= 60; i++) {
      awakePose = brain.pose(0.1 + i / 60, baseInputs({ phase: "idle", awake: true }), { x: 0.8, y: 0.2 }, "calm");
    }
    expect(awakePose.left.open).toBeGreaterThan(0.9);
    expect(awakePose.left.look.x).toBeGreaterThan(0.6);
  });

  test("staticPose returns deterministic reduced-motion poses for every phase", () => {
    const idleAsleep = FaceBrain.staticPose(baseInputs({ phase: "idle" }), ZERO, "happy");
    expect(idleAsleep.left.open).toBe(0);

    const thinking = FaceBrain.staticPose(baseInputs({ phase: "thinking" }), ZERO, "calm");
    expect(thinking.left.look.x).toBeCloseTo(0.62, 2);
    expect(thinking.left.look.y).toBeCloseTo(-0.62, 2);

    const errorPose = FaceBrain.staticPose(baseInputs({ phase: "error" }), ZERO, "happy");
    expect(errorPose.left.shape).toBe("cross");
    expect(errorPose.right.shape).toBe("cross");

    const acting = FaceBrain.staticPose(baseInputs({ phase: "acting" }), ZERO, "calm");
    expect(acting.left.pupil).toBeCloseTo(0.86, 2);
  });
});

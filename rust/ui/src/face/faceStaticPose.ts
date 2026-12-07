import { MOOD_PROFILES } from "./faceTricks";
import type {
  EyePose,
  EyeShape,
  FaceInputs,
  FaceMood,
  FacePose,
  Point2D,
} from "./faceTypes";

const ZERO: Point2D = { x: 0, y: 0 };

export class LevelSmoother {
  private current = 0;
  private lastTime = 0;

  step(target: number, time: number): number {
    const clamped = Math.max(0, Math.min(1, target));
    const dt =
      this.lastTime === 0
        ? 1 / 60
        : Math.min(Math.max(time - this.lastTime, 0.001), 0.1);
    this.lastTime = time;
    const rate = clamped > this.current ? 22.0 : 9.5;
    this.current += (clamped - this.current) * (1 - Math.exp(-rate * dt));
    return this.current;
  }
}

export function initialFaceLook(inputs: FaceInputs, cursor: Point2D): Point2D {
  switch (inputs.phase) {
    case "thinking":
      return { x: 0.62, y: -0.62 };
    case "searching":
      return { x: 0.55, y: -0.06 };
    default:
      return inputs.travel ?? cursor;
  }
}

// FaceBrain.staticPose (FaceBrain.swift)
export function computeStaticPose(
  inputs: FaceInputs,
  cursor: Point2D,
  moodName: FaceMood,
): FacePose {
  const mood = MOOD_PROFILES[moodName];
  let target = initialFaceLook(inputs, cursor);
  let targetOpen = 1.0;
  let shape: EyeShape = "open";
  let pupil = 1.0;
  let offsetY = 0;
  let stretch = 1;

  switch (inputs.phase) {
    case "idle":
      if (!inputs.awake && !inputs.dragging && !inputs.cheer) targetOpen = 0;
      break;
    case "connecting":
      target = { x: 0.45, y: -0.15 };
      break;
    case "listening":
      targetOpen = inputs.micClosed
        ? 0.78
        : 1.0 + Math.min(1, Math.max(0, inputs.micLevel)) * 0.28;
      break;
    case "thinking":
      target = { x: 0.62, y: -0.62 };
      targetOpen = 0.86;
      break;
    case "searching":
      target = { x: 0.55, y: -0.05 };
      targetOpen = 0.78;
      pupil = 0.82;
      break;
    case "speaking": {
      const out = Math.min(1, Math.max(0, inputs.outLevel));
      targetOpen = out > 0 ? 1 - out * 0.32 : 0.9;
      offsetY = out > 0 ? -out * 1.8 : -0.8;
      stretch = out > 0 ? 1 + out * 0.1 : 1.05;
      break;
    }
    case "acting":
      targetOpen = 0.84;
      pupil = 0.86;
      break;
    case "error":
      shape = "cross";
      break;
  }

  if (inputs.cheer) {
    shape = "happy";
    target = ZERO;
  }
  if (targetOpen > 0 && shape === "open" && inputs.phase !== "searching") {
    targetOpen += mood.openBoost;
  }
  if (inputs.travel) {
    target = inputs.travel;
    targetOpen = 1.15;
    pupil = 0.8;
  }

  const eye: EyePose = { open: targetOpen, look: target, shape, pupil };
  return {
    left: eye,
    right: eye,
    offset: { x: 0, y: offsetY },
    stretch,
    snore: 0,
  };
}

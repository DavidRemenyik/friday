import { computeStaticPose, initialFaceLook, LevelSmoother } from "./faceStaticPose";
import { applyTrickFrame, MOOD_PROFILES, TRICK_DURATION } from "./faceTricks";
import type {
  EyePose,
  EyeShape,
  FaceInputs,
  FaceMood,
  FacePhase,
  FacePose,
  FaceTrick,
  Point2D,
} from "./faceTypes";

export { MOOD_PROFILES };

const ZERO: Point2D = { x: 0, y: 0 };

function blinkFactor(elapsed: number): number {
  if (elapsed < 0 || elapsed >= 0.16) return 1;
  return 1 - Math.sin((elapsed / 0.16) * Math.PI);
}

export type RandomSource = () => number;

// Port of site/face.js Brain + FaceBrain.swift LevelSmoother & FaceInputs
export class FaceBrain {
  private last = 0;
  private lookX = 0;
  private lookY = 0;
  private open = 0;
  private nextBlink = 0;
  private blinkStart = -10;
  private trick: FaceTrick | null = null;
  private trickStart = 0;
  private nextTrick = 0;
  private phase: FacePhase = "idle";
  private wasAsleep = true;
  private wakeStart = -10;
  private initialized = false;
  private readonly mic = new LevelSmoother();
  private readonly voice = new LevelSmoother();
  private readonly random: RandomSource;

  constructor(random: RandomSource = Math.random) {
    this.random = random;
  }

  private rand(min: number, max: number): number {
    return min + this.random() * (max - min);
  }

  pose(
    t: number,
    inputs: FaceInputs,
    cursor: Point2D,
    moodName: FaceMood,
    forceTrick?: FaceTrick | null,
  ): FacePose {
    const mood = MOOD_PROFILES[moodName];
    if (!this.initialized) {
      this.initialized = true;
      if (inputs.startAwake) {
        this.wasAsleep = false;
        this.phase = inputs.phase;
        this.open = inputs.phase === "searching" ? 0.78 : 1.0;
        const init = initialFaceLook(inputs, cursor);
        this.lookX = init.x;
        this.lookY = init.y;
      }
    }

    const dt =
      this.last === 0 ? 1 / 60 : Math.min(Math.max(t - this.last, 0.001), 0.1);
    this.last = t;
    if (this.nextBlink === 0) {
      this.nextBlink = t + this.rand(2.8, 5.5);
      this.nextTrick = t + 3;
    }

    const asleep =
      inputs.phase === "idle" &&
      !inputs.dragging &&
      !inputs.awake &&
      !inputs.cheer;
    if (inputs.phase !== this.phase || asleep !== this.wasAsleep) {
      if (this.wasAsleep && !asleep) this.wakeStart = t;
      this.wasAsleep = asleep;
      this.phase = inputs.phase;
      this.trick = null;
      this.nextTrick = t + 3;
    }
    if (forceTrick && asleep) {
      this.trick = forceTrick;
      this.trickStart = t;
    }

    const micLevel = this.mic.step(inputs.micClosed ? 0 : inputs.micLevel, t);
    const rawOut =
      inputs.speechBounce && inputs.phase === "speaking"
        ? Math.max(0, 0.45 + 0.35 * Math.sin(t * 8.5) + 0.2 * Math.sin(t * 15.3))
        : inputs.outLevel;
    const outLevel = this.voice.step(rawOut, t);

    let offsetY = 0;
    let stretch = 1;
    let snore = 0;
    let target: Point2D = ZERO;
    let targetOpen = 1;
    let rate = 10;
    let shape: EyeShape = "open";
    let pupil = 1;

    switch (inputs.phase) {
      case "idle":
        if (inputs.awake) {
          target = cursor;
          rate = 13;
        } else {
          targetOpen = 0;
          rate = 2;
          offsetY = Math.sin(t * 1.3) * 0.6;
        }
        break;
      case "connecting":
        target = { x: Math.sin(t * 3.2) * 0.75, y: -0.15 };
        rate = 9;
        break;
      case "listening":
        target = cursor;
        targetOpen = inputs.micClosed ? 0.78 : 1 + micLevel * 0.28;
        rate = 12;
        break;
      case "thinking":
        target = {
          x: 0.62 + Math.cos(t * 1.8) * 0.18,
          y: -0.62 + Math.sin(t * 1.8) * 0.18,
        };
        targetOpen = 0.86;
        rate = 5;
        break;
      case "searching":
        target = {
          x: Math.sin(t * 3.6) * 0.82,
          y: -0.05 + Math.cos(t * 1.9) * 0.06,
        };
        targetOpen = 0.78;
        pupil = 0.82;
        rate = 11;
        break;
      case "speaking":
        target = cursor;
        targetOpen = 1 - outLevel * 0.32;
        offsetY = -outLevel * 1.8;
        stretch = 1 + outLevel * 0.1;
        break;
      case "acting":
        target = cursor;
        targetOpen = 0.84;
        pupil = 0.86;
        rate = 14;
        break;
      case "error":
        shape = "cross";
        break;
    }

    if (inputs.cheer) {
      shape = "happy";
      target = ZERO;
      offsetY = -Math.abs(Math.sin(t * 7)) * 1.6;
    }
    if (!asleep && shape === "open" && inputs.phase !== "searching") {
      targetOpen += mood.openBoost;
    }
    if (inputs.dragging) {
      target = { x: Math.sin(t * 11) * 0.35, y: -0.2 };
      targetOpen = 1.22;
      pupil = 0.7;
      rate = 16;
    }
    if (inputs.travel) {
      target = inputs.travel;
      targetOpen = 1.15;
      pupil = 0.8;
      rate = 24;
    }

    const follow = 1 - Math.exp(-rate * dt);
    this.lookX += (target.x - this.lookX) * follow;
    this.lookY += (target.y - this.lookY) * follow;
    this.open += (targetOpen - this.open) * (1 - Math.exp(-(asleep ? 2.5 : 9) * dt));

    let openL = this.open;
    let openR = this.open;
    let lookL: Point2D = { x: this.lookX, y: this.lookY };
    let lookR: Point2D = { x: this.lookX, y: this.lookY };
    let shapeL: EyeShape = shape;
    let shapeR: EyeShape = shape;

    const wake = t - this.wakeStart;
    if (wake >= 0 && wake < 0.55) {
      const swell = Math.sin((wake / 0.55) * Math.PI);
      openL *= 1 + 0.3 * swell;
      openR *= 1 + 0.3 * swell;
      pupil *= 1 - 0.25 * swell;
      offsetY -= swell * 1.4;
    }

    if (!asleep && shape === "open") {
      if (t >= this.nextBlink) {
        this.blinkStart = t;
        this.nextBlink = t + this.rand(2.2, 5.5);
      }
      const blink = blinkFactor(t - this.blinkStart);
      openL *= blink;
      openR *= blink;
    }

    if (asleep) {
      if (this.trick === null && t >= this.nextTrick) {
        this.trick = mood.tricks[Math.floor(this.random() * mood.tricks.length)] ?? null;
        this.trickStart = t;
      }
      if (this.trick !== null) {
        const p = (t - this.trickStart) / TRICK_DURATION[this.trick];
        if (p >= 1) {
          this.trick = null;
          this.nextTrick = t + this.rand(mood.gap[0], mood.gap[1]);
        } else {
          const out = applyTrickFrame({
            trick: this.trick,
            progress: p,
            cursor,
            openL,
            openR,
            lookL,
            lookR,
            shapeL,
            shapeR,
            pupil,
            offsetY,
            stretch,
          });
          ({ openL, openR, lookL, lookR, shapeL, shapeR, pupil, offsetY, stretch, snore } = out);
        }
      }
    }

    const left: EyePose = { open: openL, look: lookL, shape: shapeL, pupil };
    const right: EyePose = { open: openR, look: lookR, shape: shapeR, pupil };
    return { left, right, offset: { x: 0, y: offsetY }, stretch, snore };
  }

  static staticPose(
    inputs: FaceInputs,
    cursor: Point2D,
    moodName: FaceMood,
  ): FacePose {
    return computeStaticPose(inputs, cursor, moodName);
  }
}

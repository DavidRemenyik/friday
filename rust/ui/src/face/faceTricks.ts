import type {
  EyeShape,
  FaceMood,
  FaceTrick,
  Point2D,
} from "./faceTypes";

export interface MoodProfile {
  readonly openBoost: number;
  readonly cheek: number;
  readonly gap: readonly [number, number];
  readonly tricks: readonly FaceTrick[];
}

// FaceMood (FaceBrain.swift & site/face.js)
export const MOOD_PROFILES: Record<FaceMood, MoodProfile> = {
  happy: {
    openBoost: 0.06,
    cheek: 0.22,
    gap: [8, 16],
    tricks: ["dream", "heart", "wink", "peek", "yawn", "snore"],
  },
  playful: {
    openBoost: 0.16,
    cheek: 0.12,
    gap: [4, 9],
    tricks: [
      "wink",
      "lookAround",
      "roll",
      "heart",
      "startle",
      "peek",
      "dream",
      "snore",
    ],
  },
  calm: {
    openBoost: 0,
    cheek: 0,
    gap: [16, 30],
    tricks: ["peek", "yawn", "snore", "dream"],
  },
  sassy: {
    openBoost: -0.14,
    cheek: 0,
    gap: [9, 18],
    tricks: ["roll", "peek", "yawn", "lookAround", "snore"],
  },
} as const;

export const TRICK_DURATION: Record<FaceTrick, number> = {
  peek: 2.0,
  wink: 1.6,
  lookAround: 2.6,
  roll: 2.2,
  dream: 2.4,
  yawn: 2.4,
  heart: 1.8,
  snore: 4.0,
  startle: 1.4,
} as const;

const ZERO: Point2D = { x: 0, y: 0 };

function mix(a: Point2D, b: Point2D, f: number): Point2D {
  return { x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f };
}

export interface TrickFrameInput {
  readonly trick: FaceTrick;
  readonly progress: number;
  readonly cursor: Point2D;
  readonly openL: number;
  readonly openR: number;
  readonly lookL: Point2D;
  readonly lookR: Point2D;
  readonly shapeL: EyeShape;
  readonly shapeR: EyeShape;
  readonly pupil: number;
  readonly offsetY: number;
  readonly stretch: number;
}

export interface TrickFrameOutput {
  readonly openL: number;
  readonly openR: number;
  readonly lookL: Point2D;
  readonly lookR: Point2D;
  readonly shapeL: EyeShape;
  readonly shapeR: EyeShape;
  readonly pupil: number;
  readonly offsetY: number;
  readonly stretch: number;
  readonly snore: number;
}

export function applyTrickFrame(input: TrickFrameInput): TrickFrameOutput {
  const env = Math.min(1, Math.sin(input.progress * Math.PI) * 2.5);
  let { openL, openR, lookL, lookR, shapeL, shapeR, pupil, offsetY, stretch } =
    input;
  let snore = 0;

  switch (input.trick) {
    case "peek":
      openR = Math.max(openR, 0.85 * env);
      lookR = mix(ZERO, input.cursor, env);
      break;
    case "wink":
      openL = Math.max(openL, 0.95 * env);
      lookL = mix(ZERO, input.cursor, env);
      if (env > 0.3) shapeR = "happy";
      break;
    case "lookAround":
      openL = Math.max(openL, 0.9 * env);
      openR = openL;
      lookL = mix(ZERO, { x: Math.sin(input.progress * 2 * Math.PI) * 0.9, y: 0 }, env);
      lookR = lookL;
      break;
    case "roll": {
      openL = Math.max(openL, env);
      openR = openL;
      const angle = input.progress * 2 * Math.PI - Math.PI / 2;
      lookL = mix(ZERO, { x: Math.cos(angle) * 0.85, y: Math.sin(angle) * 0.85 }, env);
      lookR = lookL;
      break;
    }
    case "dream":
      if (env > 0.2) {
        shapeL = "happy";
        shapeR = "happy";
      }
      offsetY -= Math.abs(Math.sin(input.progress * 4 * Math.PI));
      break;
    case "heart":
      if (env > 0.2) {
        shapeL = "heart";
        shapeR = "heart";
      }
      stretch *= 1 + 0.08 * Math.sin(input.progress * 6 * Math.PI);
      break;
    case "yawn":
      openL = Math.max(openL, 0.6 * env);
      openR = openL;
      stretch *= 1 + 0.35 * env;
      offsetY += env * 0.8;
      break;
    case "snore":
      offsetY -= Math.sin(input.progress * Math.PI) * 1.6;
      snore = env;
      break;
    case "startle":
      openL = Math.max(openL, 1.3 * env);
      openR = openL;
      pupil *= 1 - 0.4 * env;
      offsetY -= env * 1.2;
      break;
  }

  return { openL, openR, lookL, lookR, shapeL, shapeR, pupil, offsetY, stretch, snore };
}

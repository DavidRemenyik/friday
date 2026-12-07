export const FACE_PHASES = [
  "idle",
  "connecting",
  "listening",
  "thinking",
  "speaking",
  "acting",
  "error",
  "searching",
] as const;

export type FacePhase = (typeof FACE_PHASES)[number];

export const EYE_AVATARS = [
  "classic",
  "glow",
  "sparkle",
  "pixel",
  "beads",
] as const;

export type EyeAvatar = (typeof EYE_AVATARS)[number];

export const EYE_COLORS = [
  "white",
  "mint",
  "sky",
  "lavender",
  "pink",
  "amber",
] as const;

export type EyeColor = (typeof EYE_COLORS)[number];

export const FACE_MOODS = ["happy", "playful", "calm", "sassy"] as const;

export type FaceMood = (typeof FACE_MOODS)[number];

export type EyeShape = "open" | "happy" | "cross" | "heart";

export type FaceTrick =
  | "peek"
  | "wink"
  | "lookAround"
  | "roll"
  | "dream"
  | "heart"
  | "yawn"
  | "snore"
  | "startle";

export interface Point2D {
  readonly x: number;
  readonly y: number;
}

export interface FaceInputs {
  readonly phase: FacePhase;
  readonly micClosed: boolean;
  readonly micLevel: number;
  readonly outLevel: number;
  readonly dragging?: boolean;
  readonly travel?: Point2D | null;
  readonly awake?: boolean;
  readonly cheer?: boolean;
  readonly startAwake?: boolean;
  readonly speechBounce?: boolean;
}

export interface EyePose {
  readonly open: number;
  readonly look: Point2D;
  readonly shape: EyeShape;
  readonly pupil: number;
}

export interface FacePose {
  readonly left: EyePose;
  readonly right: EyePose;
  readonly offset: Point2D;
  readonly stretch: number;
  readonly snore: number;
}

export interface FaceStyleOptions {
  readonly avatar: EyeAvatar;
  readonly color: EyeColor;
  readonly mood: FaceMood;
  readonly isLight?: boolean;
  readonly tintOverride?: string;
  readonly inkOverride?: string;
}

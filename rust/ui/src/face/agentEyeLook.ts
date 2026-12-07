import {
  EYE_AVATARS,
  FACE_MOODS,
  type EyeAvatar,
  type EyeColor,
  type FaceMood,
} from "./faceTypes";

export const AGENT_EYE_SWATCHES = [
  "coral",
  "cyan",
  "lime",
  "tangerine",
  "violet",
  "magenta",
  "emerald",
  "gold",
] as const;
export type AgentEyeSwatch = (typeof AGENT_EYE_SWATCHES)[number];

export const AGENT_PUPIL_STYLES = [
  "classic",
  "tinted",
  "brightDot",
  "ring",
] as const;
export type AgentPupilStyle = (typeof AGENT_PUPIL_STYLES)[number];

export const AGENT_EYE_PROPORTIONS = [
  "balanced",
  "wide",
  "tall",
  "petite",
  "bold",
] as const;
export type AgentEyeProportion = (typeof AGENT_EYE_PROPORTIONS)[number];

export const AGENT_ACCESSORIES = [
  "none",
  "brows",
  "glasses",
  "monocle",
  "antenna",
  "spark",
  "lashes",
] as const;
export type AgentAccessory = (typeof AGENT_ACCESSORIES)[number];

interface SwatchSpec {
  readonly r: number;
  readonly g: number;
  readonly b: number;
  readonly resembles: EyeColor | null;
}

const SWATCH_SPECS: Readonly<Record<AgentEyeSwatch, SwatchSpec>> = {
  coral: { r: 255, g: 107, b: 97, resembles: null },
  cyan: { r: 51, g: 230, b: 250, resembles: "sky" },
  lime: { r: 163, g: 245, b: 77, resembles: null },
  tangerine: { r: 255, g: 143, b: 46, resembles: "amber" },
  violet: { r: 173, g: 117, b: 255, resembles: "lavender" },
  magenta: { r: 255, g: 87, b: 194, resembles: "pink" },
  emerald: { r: 56, g: 235, b: 153, resembles: "mint" },
  gold: { r: 255, g: 224, b: 61, resembles: "amber" },
};

const PROPORTION_SCALES: Readonly<
  Record<AgentEyeProportion, { readonly scaleX: number; readonly scaleY: number }>
> = {
  balanced: { scaleX: 1.0, scaleY: 1.0 },
  wide: { scaleX: 1.14, scaleY: 0.9 },
  tall: { scaleX: 0.88, scaleY: 1.12 },
  petite: { scaleX: 0.88, scaleY: 0.88 },
  bold: { scaleX: 1.08, scaleY: 1.06 },
};

export interface AgentEyeLook {
  readonly id: string;
  readonly swatch: AgentEyeSwatch;
  readonly colorCss: string;
  readonly pupilInkCss: string;
  readonly avatar: EyeAvatar;
  readonly mood: FaceMood;
  readonly proportion: AgentEyeProportion;
  readonly scaleX: number;
  readonly scaleY: number;
  readonly pupilStyle: AgentPupilStyle;
  readonly blinkInterval: number;
  readonly blinkPhase: number;
  readonly accessory: AgentAccessory;
}

const MASK64 = (1n << 64n) - 1n;

function fnv1a64(input: string): bigint {
  const bytes = new TextEncoder().encode(input);
  let hash = 0xcbf29ce484222325n;
  for (const byte of bytes) {
    hash ^= BigInt(byte);
    hash = (hash * 0x100000001b3n) & MASK64;
  }
  return hash;
}

function nextSplitMix64(state: { value: bigint }): bigint {
  state.value = (state.value + 0x9e3779b97f4a7c15n) & MASK64;
  let z = state.value;
  z = ((z ^ (z >> 30n)) * 0xbf58476d1ce4e5b9n) & MASK64;
  z = ((z ^ (z >> 27n)) * 0x94d049bb133111ebn) & MASK64;
  return (z ^ (z >> 31n)) & MASK64;
}

function pickAt<T>(items: readonly T[], hash: bigint, fallback: T): T {
  const index = Number(hash % BigInt(items.length));
  return items[index] ?? fallback;
}

export function deriveAgentEyeLook(
  id: string,
  avoidingFridayColor: EyeColor = "white",
): AgentEyeLook {
  const state = { value: fnv1a64(id) };
  const hColor = nextSplitMix64(state);
  const hAvatar = nextSplitMix64(state);
  const hMood = nextSplitMix64(state);
  const hProp = nextSplitMix64(state);
  const hPupil = nextSplitMix64(state);
  const hBlink = nextSplitMix64(state);
  const hAcc = nextSplitMix64(state);

  const allowed = AGENT_EYE_SWATCHES.filter(
    (s) => SWATCH_SPECS[s].resembles !== avoidingFridayColor,
  );
  const palette = allowed.length > 0 ? allowed : AGENT_EYE_SWATCHES;
  const swatch = pickAt(palette, hColor, "coral");
  const avatar = pickAt(EYE_AVATARS, hAvatar, "classic");
  const mood = pickAt(FACE_MOODS, hMood, "happy");
  const proportion = pickAt(AGENT_EYE_PROPORTIONS, hProp, "balanced");
  const pupilStyle = pickAt(AGENT_PUPIL_STYLES, hPupil, "classic");
  const accessory = pickAt(AGENT_ACCESSORIES, hAcc, "none");

  const blinkInterval = 2.2 + Number(hBlink % 280n) / 100;
  const blinkPhase = Number((hBlink >> 16n) % 1000n) / 1000;

  const spec = SWATCH_SPECS[swatch];
  const colorCss = `rgb(${spec.r}, ${spec.g}, ${spec.b})`;
  const darkPupilCss = `rgb(${Math.round(spec.r * 0.14)}, ${Math.round(spec.g * 0.14)}, ${Math.round(spec.b * 0.18)})`;
  const pupilInkCss =
    pupilStyle === "classic" || pupilStyle === "brightDot"
      ? "#000000"
      : darkPupilCss;

  const scale = PROPORTION_SCALES[proportion];
  return {
    id,
    swatch,
    colorCss,
    pupilInkCss,
    avatar,
    mood,
    proportion,
    scaleX: scale.scaleX,
    scaleY: scale.scaleY,
    pupilStyle,
    blinkInterval,
    blinkPhase,
    accessory,
  };
}

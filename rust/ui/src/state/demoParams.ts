import { EYE_AVATARS, EYE_COLORS, FACE_MOODS } from "../face/faceTypes";
import {
  AGENT_PHASES,
  APPEARANCES,
  DEFAULT_APP_STATE,
  DROP_ACTIONS,
  GLASS_STYLES,
  type AgentPhase,
  type AppState,
  type DropAction,
} from "./appState";

export interface DemoConfig {
  readonly state: AppState;
  readonly forcedHover: boolean;
  readonly forcedHoverAction: DropAction | null;
  readonly forceBriefError: boolean;
  readonly fixedTimeSec: number | null;
  readonly simulateAudio: boolean;
}

const DEFAULT_DEMO_NUDGE = "Gate changed to B14 for your 3:20 PM flight.";
const DEFAULT_DEMO_SPEAKING_CAPTION = "On it. Your Tuesday afternoon is clear.";
const DEFAULT_DEMO_ACTION = "Opening Safari";
const DEFAULT_DEMO_ERROR = "Lost connection to voice server";

function flagOn(params: URLSearchParams, ...keys: readonly string[]): boolean {
  for (const key of keys) {
    if (!params.has(key)) continue;
    const raw = (params.get(key) ?? "").trim().toLowerCase();
    return raw !== "0" && raw !== "false" && raw !== "no";
  }
  return false;
}

function firstValue(params: URLSearchParams, ...keys: readonly string[]): string | null {
  for (const key of keys) {
    if (params.has(key)) {
      const val = params.get(key);
      if (val !== null) return val;
    }
  }
  return null;
}

function matchEnum<T extends string>(
  raw: string | null,
  allowed: readonly T[],
  fallback: T,
): T {
  if (!raw) return fallback;
  const lowered = raw.trim().toLowerCase();
  return (allowed as readonly string[]).includes(lowered) ? (lowered as T) : fallback;
}

function matchNullableEnum<T extends string>(
  raw: string | null,
  allowed: readonly T[],
): T | null {
  if (!raw) return null;
  const lowered = raw.trim().toLowerCase();
  return (allowed as readonly string[]).includes(lowered) ? (lowered as T) : null;
}

function parseFinite(raw: string | null): number | null {
  if (raw === null || raw.trim() === "") return null;
  const parsed = Number(raw);
  return Number.isFinite(parsed) ? parsed : null;
}

// Mirrors Sources/IslandDemo/DemoOptions.swift speechLevel(at:seed:)
export function demoSpeechLevel(t: number, seed: number): number {
  const phraseGate = Math.sin(t * 0.85 + seed) * 0.5 + 0.5;
  const pauseDamp = phraseGate < 0.14 ? (phraseGate / 0.14) * 0.25 : 1.0;
  const syllable1 = Math.sin(t * 4.9 + seed) * 0.5 + 0.5;
  const syllable2 = Math.sin(t * 7.6 + seed * 1.7) * 0.5 + 0.5;
  const cadence = Math.sin(t * 2.1 + seed * 0.6) * 0.5 + 0.5;
  const combined = (syllable1 * 0.45 + syllable2 * 0.3 + cadence * 0.25) * pauseDamp;
  const shaped = Math.pow(combined, 1.15);
  return Math.min(0.95, Math.max(0.06, 0.08 + shaped * 0.84));
}

function defaultTextForPhase(
  phase: AgentPhase,
  overrides: {
    readonly caption: string | null;
    readonly action: string | null;
    readonly error: string | null;
  },
): { readonly caption: string; readonly actionText: string; readonly errorText: string } {
  switch (phase) {
    case "idle":
      return {
        caption: overrides.caption ?? "",
        actionText: overrides.action ?? "",
        errorText: overrides.error ?? "",
      };
    case "connecting":
    case "listening":
    case "thinking":
      return {
        caption: overrides.caption ?? "",
        actionText: "",
        errorText: "",
      };
    case "speaking":
      return {
        caption: overrides.caption ?? DEFAULT_DEMO_SPEAKING_CAPTION,
        actionText: "",
        errorText: "",
      };
    case "acting":
      return {
        caption: overrides.caption ?? "",
        actionText: overrides.action ?? DEFAULT_DEMO_ACTION,
        errorText: "",
      };
    case "error":
      return {
        caption: "",
        actionText: "",
        errorText: overrides.error ?? DEFAULT_DEMO_ERROR,
      };
  }
}

export function parseDemoQuery(search: string): DemoConfig {
  const params = new URLSearchParams(search);
  const phase = matchEnum(firstValue(params, "phase"), AGENT_PHASES, "idle");
  const micClosed = flagOn(params, "micClosed", "mic-closed");
  const forcedHover = flagOn(params, "hover");
  const explicitAction = matchNullableEnum(
    firstValue(params, "hoverAction", "hover-action"),
    DROP_ACTIONS,
  );
  const forcedHoverAction: DropAction | null = forcedHover
    ? (explicitAction ?? "chat")
    : null;

  const nudgeParam = firstValue(params, "nudge");
  let nudge = "";
  if (nudgeParam !== null) {
    const trimmed = nudgeParam.trim();
    const lowered = trimmed.toLowerCase();
    if (lowered !== "0" && lowered !== "false" && lowered !== "no") {
      nudge = trimmed === "" || lowered === "1" || lowered === "true" ? DEFAULT_DEMO_NUDGE : trimmed;
    }
  }

  const text = defaultTextForPhase(phase, {
    caption: firstValue(params, "caption"),
    action: firstValue(params, "action"),
    error: firstValue(params, "error"),
  });

  const fixedTimeSec = parseFinite(firstValue(params, "t"));
  const explicitMic = parseFinite(firstValue(params, "micLevel", "mic-level"));
  const explicitOut = parseFinite(firstValue(params, "outLevel", "out-level"));

  const clarityNum = parseFinite(firstValue(params, "clarity"));
  const clarity =
    clarityNum === null
      ? DEFAULT_APP_STATE.glass.clarity
      : Math.min(1, Math.max(0, clarityNum));

  const sampleT = fixedTimeSec ?? 2.2;
  const micLevel =
    explicitMic !== null
      ? Math.min(1, Math.max(0, explicitMic))
      : phase === "listening" && !micClosed
        ? demoSpeechLevel(sampleT, 0.4)
        : 0;
  const outLevel =
    explicitOut !== null
      ? Math.min(1, Math.max(0, explicitOut))
      : phase === "speaking"
        ? demoSpeechLevel(sampleT, 2.1)
        : 0;

  const errorPeekRaw = firstValue(params, "errorPeek", "error-peek");
  const forceBriefError =
    phase === "error" &&
    text.errorText.trim().length > 0 &&
    errorPeekRaw !== "0" &&
    errorPeekRaw !== "false";

  const state: AppState = {
    ...DEFAULT_APP_STATE,
    phase,
    micLevel,
    outLevel,
    caption: text.caption,
    actionText: text.actionText,
    errorText: text.errorText,
    micClosed,
    nudge,
    fullScreenVideo: flagOn(params, "fullScreenVideo", "full-screen-video"),
    face: {
      avatar: matchEnum(firstValue(params, "avatar"), EYE_AVATARS, DEFAULT_APP_STATE.face.avatar),
      color: matchEnum(
        firstValue(params, "eyeColor", "eye-color", "color"),
        EYE_COLORS,
        DEFAULT_APP_STATE.face.color,
      ),
      mood: matchEnum(firstValue(params, "mood"), FACE_MOODS, DEFAULT_APP_STATE.face.mood),
    },
    glass: {
      style: matchEnum(firstValue(params, "glass"), GLASS_STYLES, DEFAULT_APP_STATE.glass.style),
      clarity,
    },
    appearance: matchEnum(
      firstValue(params, "appearance"),
      APPEARANCES,
      DEFAULT_APP_STATE.appearance,
    ),
  };

  return {
    state,
    forcedHover,
    forcedHoverAction,
    forceBriefError,
    fixedTimeSec,
    simulateAudio:
      fixedTimeSec === null && explicitMic === null && explicitOut === null,
  };
}

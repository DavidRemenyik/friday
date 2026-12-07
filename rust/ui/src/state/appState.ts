import type { EyeAvatar, EyeColor, FaceMood, FacePhase } from "../face/faceTypes";
import { EYE_AVATARS, EYE_COLORS, FACE_MOODS } from "../face/faceTypes";
import { GLASS_DEFAULTS } from "../theme/tokens";

export const AGENT_PHASES = [
  "idle",
  "connecting",
  "listening",
  "thinking",
  "speaking",
  "acting",
  "error",
] as const;

export type AgentPhase = (typeof AGENT_PHASES)[number];

export const DROP_ACTIONS = ["chat", "dashboard"] as const;
export type DropAction = (typeof DROP_ACTIONS)[number];

export const DROP_CHAT_KINDS = ["casual", "complex"] as const;
export type DropChatKind = (typeof DROP_CHAT_KINDS)[number];

export const PROMPT_KINDS = [
  "agentQuestion",
  "agentFinished",
  "fridayQuestion",
] as const;
export type PromptKind = (typeof PROMPT_KINDS)[number];

export const GLASS_STYLES = ["tinted", "clear", "solid"] as const;
export type GlassStyle = (typeof GLASS_STYLES)[number];

export const APPEARANCES = ["dark", "light"] as const;
export type Appearance = (typeof APPEARANCES)[number];

export interface DropProject {
  readonly title: string;
  readonly path: string;
  readonly iconPath?: string | null;
  readonly emoji?: string | null;
  readonly letters?: string | null;
  readonly color?: string | null;
}

export interface ChatLine {
  readonly id: string;
  readonly fromUser: boolean;
  readonly text: string;
}

export interface PromptOption {
  readonly label: string;
  readonly description: string;
}

export interface PromptQuestion {
  readonly id: string;
  readonly header: string;
  readonly question: string;
  readonly options: readonly PromptOption[];
  readonly multiSelect: boolean;
}

export interface IslandPromptItem {
  readonly id: string;
  readonly kind: PromptKind;
  readonly agent: string;
  readonly sessionID: string;
  readonly sessionTitle: string;
  readonly cwd: string;
  readonly surface: string;
  readonly preview: string;
  readonly summary: string;
  readonly questions: readonly PromptQuestion[];
  readonly createdAt: string;
}

export interface RunningAgentJob {
  readonly id: string;
  readonly name: string;
  readonly agent: string;
  readonly step: string;
  readonly latestOutput: string;
  readonly canSteer: boolean;
  readonly stepIndex: number;
  readonly totalSteps: number;
  readonly progress: number | null;
  readonly startedAt: string;
}

export interface FacePreferences {
  readonly avatar: EyeAvatar;
  readonly color: EyeColor;
  readonly mood: FaceMood;
}

export interface GlassPreferences {
  readonly style: GlassStyle;
  readonly clarity: number;
}

// Mirrors Sources/FridayUI/AppState.swift + FaceSettings/GlassSettings
export interface AppState {
  readonly phase: AgentPhase;
  readonly micLevel: number;
  readonly outLevel: number;
  readonly caption: string;
  readonly actionText: string;
  readonly errorText: string;
  readonly micClosed: boolean;
  readonly wakePhrase: string;
  readonly nudge: string;
  readonly prompts: readonly IslandPromptItem[];
  readonly localAgentPrompts: readonly IslandPromptItem[];
  readonly runningAgents: readonly RunningAgentJob[];
  readonly fullScreenVideo: boolean;
  readonly chat: readonly ChatLine[];
  readonly dropChatKind: DropChatKind | null;
  readonly projects: readonly DropProject[];
  readonly dropProjectPath: string | null;
  readonly projectPickerOpen: boolean;
  readonly chatReplying: boolean;
  readonly chatStreaming: boolean;
  readonly chatAction: string;
  readonly face: FacePreferences;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
}

export const DEFAULT_APP_STATE: AppState = {
  phase: "idle",
  micLevel: 0,
  outLevel: 0,
  caption: "",
  actionText: "",
  errorText: "",
  micClosed: false,
  wakePhrase: "Hey Friday",
  nudge: "",
  prompts: [],
  localAgentPrompts: [],
  runningAgents: [],
  fullScreenVideo: false,
  chat: [],
  dropChatKind: null,
  projects: [],
  dropProjectPath: null,
  projectPickerOpen: false,
  chatReplying: false,
  chatStreaming: false,
  chatAction: "",
  face: { avatar: "classic", color: "white", mood: "happy" },
  glass: { style: GLASS_DEFAULTS.style, clarity: GLASS_DEFAULTS.clarity },
  appearance: "dark",
};

export function toFacePhase(phase: AgentPhase): FacePhase {
  return phase;
}

export function isAgentPrompt(item: IslandPromptItem): boolean {
  return item.kind === "agentQuestion" || item.kind === "agentFinished";
}

export function getActiveNotificationPrompt(
  state: AppState,
): IslandPromptItem | null {
  const all = [...state.prompts, ...state.localAgentPrompts].sort((a, b) =>
    b.createdAt.localeCompare(a.createdAt),
  );
  const fridayPrompt = all.find((p) => p.kind === "fridayQuestion");
  if (fridayPrompt) return fridayPrompt;
  return state.prompts.find(isAgentPrompt) ?? null;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function pickOneOf<T extends string>(
  value: unknown,
  allowed: readonly T[],
  fallback: T,
): T {
  return typeof value === "string" && (allowed as readonly string[]).includes(value)
    ? (value as T)
    : fallback;
}

function clampUnit(value: unknown, fallback: number): number {
  if (typeof value !== "number" || !Number.isFinite(value)) return fallback;
  return Math.min(1, Math.max(0, value));
}

function asString(value: unknown, fallback: string): string {
  return typeof value === "string" ? value : fallback;
}

function asBool(value: unknown, fallback: boolean): boolean {
  return typeof value === "boolean" ? value : fallback;
}

export function parseAppState(
  raw: unknown,
  base: AppState = DEFAULT_APP_STATE,
): AppState {
  if (!isRecord(raw)) return base;
  const faceRaw = isRecord(raw["face"]) ? raw["face"] : {};
  const glassRaw = isRecord(raw["glass"]) ? raw["glass"] : {};
  const chatKindRaw = raw["dropChatKind"];
  const dropChatKind =
    chatKindRaw === null
      ? null
      : typeof chatKindRaw === "string" &&
          (DROP_CHAT_KINDS as readonly string[]).includes(chatKindRaw)
        ? (chatKindRaw as DropChatKind)
        : base.dropChatKind;

  return {
    phase: pickOneOf(raw["phase"], AGENT_PHASES, base.phase),
    micLevel: clampUnit(raw["micLevel"], base.micLevel),
    outLevel: clampUnit(raw["outLevel"], base.outLevel),
    caption: asString(raw["caption"], base.caption),
    actionText: asString(raw["actionText"], base.actionText),
    errorText: asString(raw["errorText"], base.errorText),
    micClosed: asBool(raw["micClosed"], base.micClosed),
    wakePhrase: asString(raw["wakePhrase"], base.wakePhrase),
    nudge: asString(raw["nudge"], base.nudge),
    prompts: Array.isArray(raw["prompts"])
      ? (raw["prompts"] as readonly IslandPromptItem[])
      : base.prompts,
    localAgentPrompts: Array.isArray(raw["localAgentPrompts"])
      ? (raw["localAgentPrompts"] as readonly IslandPromptItem[])
      : base.localAgentPrompts,
    runningAgents: Array.isArray(raw["runningAgents"])
      ? (raw["runningAgents"] as readonly RunningAgentJob[])
      : base.runningAgents,
    fullScreenVideo: asBool(raw["fullScreenVideo"], base.fullScreenVideo),
    chat: Array.isArray(raw["chat"])
      ? (raw["chat"] as readonly ChatLine[])
      : base.chat,
    dropChatKind,
    projects: Array.isArray(raw["projects"])
      ? (raw["projects"] as readonly DropProject[])
      : base.projects,
    dropProjectPath:
      raw["dropProjectPath"] === null || typeof raw["dropProjectPath"] === "string"
        ? raw["dropProjectPath"]
        : base.dropProjectPath,
    projectPickerOpen: asBool(raw["projectPickerOpen"], base.projectPickerOpen),
    chatReplying: asBool(raw["chatReplying"], base.chatReplying),
    chatStreaming: asBool(raw["chatStreaming"], base.chatStreaming),
    chatAction: asString(raw["chatAction"], base.chatAction),
    face: {
      avatar: pickOneOf(faceRaw["avatar"], EYE_AVATARS, base.face.avatar),
      color: pickOneOf(faceRaw["color"], EYE_COLORS, base.face.color),
      mood: pickOneOf(faceRaw["mood"], FACE_MOODS, base.face.mood),
    },
    glass: {
      style: pickOneOf(glassRaw["style"], GLASS_STYLES, base.glass.style),
      clarity: clampUnit(glassRaw["clarity"], base.glass.clarity),
    },
    appearance: pickOneOf(raw["appearance"], APPEARANCES, base.appearance),
  };
}

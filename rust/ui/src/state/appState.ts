import type { EyeAvatar, EyeColor, FaceMood, FacePhase } from "../face/faceTypes";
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

export const PROMPT_REPLY_MODES = ["direct", "askFriday"] as const;
export type PromptReplyMode = (typeof PROMPT_REPLY_MODES)[number];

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

export interface PromptAnswer {
  readonly selected: readonly string[];
  readonly text: string;
}

export interface PromptSubmission {
  readonly itemID: string;
  readonly mode: PromptReplyMode;
  readonly answers: Readonly<Record<string, PromptAnswer>>;
  readonly text: string;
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
  readonly canLeavePromptUnread: boolean;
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
  canLeavePromptUnread: false,
  face: { avatar: "classic", color: "white", mood: "happy" },
  glass: { style: GLASS_DEFAULTS.style, clarity: GLASS_DEFAULTS.clarity },
  appearance: "dark",
};

export function toFacePhase(phase: AgentPhase): FacePhase {
  return phase;
}

export function dropChatKindTitle(kind: DropChatKind): string {
  switch (kind) {
    case "casual":
      return "Casual";
    case "complex":
      return "Complex";
  }
}

export function isAgentPrompt(item: IslandPromptItem): boolean {
  return item.kind === "agentQuestion" || item.kind === "agentFinished";
}

export function isPromptQuestion(item: IslandPromptItem): boolean {
  return item.kind === "agentQuestion" || item.kind === "fridayQuestion";
}

export function allowsAskFridayToggle(item: IslandPromptItem): boolean {
  return isAgentPrompt(item);
}

export function getPromptAgentKey(item: IslandPromptItem): string {
  const trimmed = item.sessionID.trim();
  return trimmed.length > 0 ? trimmed : item.id;
}

// IslandPromptItem.sourceLabel (AppState.swift)
export function formatPromptSourceLabel(item: IslandPromptItem): string {
  if (item.kind === "fridayQuestion") return "Friday";
  const title = item.sessionTitle.trim();
  const normalizedCwd = item.cwd.replace(/[\\/]+$/, "");
  const project =
    normalizedCwd.length === 0
      ? ""
      : normalizedCwd.split(/[\\/]/).pop() ?? "";
  return [item.agent.trim(), title, project]
    .filter((part) => part.length > 0 && part !== "/")
    .join(" · ");
}

export function getAllPrompts(state: AppState): readonly IslandPromptItem[] {
  return [...state.prompts, ...state.localAgentPrompts].sort((a, b) =>
    b.createdAt.localeCompare(a.createdAt),
  );
}

export function getActiveNotificationPrompt(
  state: AppState,
): IslandPromptItem | null {
  const all = getAllPrompts(state);
  const fridayPrompt = all.find((p) => p.kind === "fridayQuestion");
  if (fridayPrompt) return fridayPrompt;
  return state.prompts.find(isAgentPrompt) ?? null;
}

// AppState.projectMatches(_:) (AppState.swift)
export function projectMatches(
  projects: readonly DropProject[],
  query: string,
): readonly DropProject[] {
  const trimmed = query.trim().toLowerCase();
  if (trimmed === "") return projects;
  return projects.filter(
    (project) =>
      project.title.toLowerCase().includes(trimmed) ||
      project.path.toLowerCase().includes(trimmed),
  );
}

export function getDropProject(state: AppState): DropProject | null {
  const path = state.dropProjectPath;
  if (!path) return null;
  const matched = state.projects.find((p) => p.path === path);
  if (matched) return matched;
  const cleaned = path.replace(/[\\/]+$/, "");
  const leaf = cleaned.split(/[\\/]/).pop() ?? path;
  return { title: leaf, path };
}

export function abbreviatePath(path: string): string {
  const homeMatch = /^(?:\/Users\/[^/]+|\/home\/[^/]+|[A-Za-z]:\\Users\\[^\\]+)/.exec(
    path,
  );
  if (!homeMatch) return path;
  return `~${path.slice(homeMatch[0].length)}`;
}

export { parseAppState } from "./appStateParsers";

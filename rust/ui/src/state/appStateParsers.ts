import { EYE_AVATARS, EYE_COLORS, FACE_MOODS } from "../face/faceTypes";
import {
  AGENT_PHASES,
  APPEARANCES,
  DEFAULT_APP_STATE,
  DROP_CHAT_KINDS,
  GLASS_STYLES,
  PROMPT_KINDS,
  type AppState,
  type ChatLine,
  type DropChatKind,
  type DropProject,
  type IslandPromptItem,
  type PromptOption,
  type PromptQuestion,
  type RunningAgentJob,
} from "./appState";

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

function asNullableString(value: unknown): string | null {
  return typeof value === "string" ? value : null;
}

function asBool(value: unknown, fallback: boolean): boolean {
  return typeof value === "boolean" ? value : fallback;
}

function asFiniteNumber(value: unknown, fallback: number): number {
  return typeof value === "number" && Number.isFinite(value) ? value : fallback;
}

function parseChatLines(raw: unknown, fallback: readonly ChatLine[]): readonly ChatLine[] {
  if (!Array.isArray(raw)) return fallback;
  const out: ChatLine[] = [];
  for (let i = 0; i < raw.length; i++) {
    const item = raw[i];
    if (!isRecord(item)) continue;
    const text = asString(item["text"], "");
    const id = asString(item["id"], `chat-${i}`);
    out.push({ id, fromUser: asBool(item["fromUser"], false), text });
  }
  return out;
}

function parseProjects(raw: unknown, fallback: readonly DropProject[]): readonly DropProject[] {
  if (!Array.isArray(raw)) return fallback;
  const out: DropProject[] = [];
  for (const item of raw) {
    if (!isRecord(item)) continue;
    const path = asString(item["path"], "");
    if (path === "") continue;
    const title = asString(item["title"], path.split(/[\\/]/).pop() ?? path);
    out.push({
      title,
      path,
      iconPath: asNullableString(item["iconPath"]),
      emoji: asNullableString(item["emoji"]),
      letters: asNullableString(item["letters"]),
      color: asNullableString(item["color"]),
    });
  }
  return out;
}

function parseOptions(raw: unknown): readonly PromptOption[] {
  if (!Array.isArray(raw)) return [];
  const out: PromptOption[] = [];
  for (const item of raw) {
    if (!isRecord(item)) continue;
    const label = asString(item["label"], "");
    if (label === "") continue;
    out.push({ label, description: asString(item["description"], "") });
  }
  return out;
}

function parseQuestions(raw: unknown): readonly PromptQuestion[] {
  if (!Array.isArray(raw)) return [];
  const out: PromptQuestion[] = [];
  for (let i = 0; i < raw.length; i++) {
    const item = raw[i];
    if (!isRecord(item)) continue;
    out.push({
      id: asString(item["id"], `q-${i}`),
      header: asString(item["header"], ""),
      question: asString(item["question"], ""),
      options: parseOptions(item["options"]),
      multiSelect: asBool(item["multiSelect"], false),
    });
  }
  return out;
}

function parsePrompts(
  raw: unknown,
  fallback: readonly IslandPromptItem[],
): readonly IslandPromptItem[] {
  if (!Array.isArray(raw)) return fallback;
  const out: IslandPromptItem[] = [];
  for (let i = 0; i < raw.length; i++) {
    const item = raw[i];
    if (!isRecord(item)) continue;
    const id = asString(item["id"], `prompt-${i}`);
    out.push({
      id,
      kind: pickOneOf(item["kind"], PROMPT_KINDS, "agentFinished"),
      agent: asString(item["agent"], ""),
      sessionID: asString(item["sessionID"], ""),
      sessionTitle: asString(item["sessionTitle"], ""),
      cwd: asString(item["cwd"], ""),
      surface: asString(item["surface"], ""),
      preview: asString(item["preview"], ""),
      summary: asString(item["summary"], ""),
      questions: parseQuestions(item["questions"]),
      createdAt: asString(item["createdAt"], ""),
    });
  }
  return out;
}

function parseRunningAgents(
  raw: unknown,
  fallback: readonly RunningAgentJob[],
): readonly RunningAgentJob[] {
  if (!Array.isArray(raw)) return fallback;
  const out: RunningAgentJob[] = [];
  for (let i = 0; i < raw.length; i++) {
    const item = raw[i];
    if (!isRecord(item)) continue;
    const progressRaw = item["progress"];
    const progress =
      typeof progressRaw === "number" && Number.isFinite(progressRaw)
        ? Math.min(1, Math.max(0, progressRaw))
        : null;
    out.push({
      id: asString(item["id"], `job-${i}`),
      name: asString(item["name"], ""),
      agent: asString(item["agent"], ""),
      step: asString(item["step"], "Working…"),
      latestOutput: asString(item["latestOutput"], ""),
      canSteer: asBool(item["canSteer"], false),
      stepIndex: asFiniteNumber(item["stepIndex"], 0),
      totalSteps: asFiniteNumber(item["totalSteps"], 0),
      progress,
      startedAt: asString(item["startedAt"], ""),
    });
  }
  return out;
}

export function parseAppState(
  raw: unknown,
  base: AppState = DEFAULT_APP_STATE,
): AppState {
  if (!isRecord(raw)) return base;
  const faceRaw = isRecord(raw["face"]) ? raw["face"] : {};
  const glassRaw = isRecord(raw["glass"]) ? raw["glass"] : {};
  const chatKindRaw = raw["dropChatKind"];
  const dropChatKind: DropChatKind | null =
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
    prompts: parsePrompts(raw["prompts"], base.prompts),
    localAgentPrompts: parsePrompts(raw["localAgentPrompts"], base.localAgentPrompts),
    runningAgents: parseRunningAgents(raw["runningAgents"], base.runningAgents),
    fullScreenVideo: asBool(raw["fullScreenVideo"], base.fullScreenVideo),
    chat: parseChatLines(raw["chat"], base.chat),
    dropChatKind,
    projects: parseProjects(raw["projects"], base.projects),
    dropProjectPath:
      raw["dropProjectPath"] === null || typeof raw["dropProjectPath"] === "string"
        ? raw["dropProjectPath"]
        : base.dropProjectPath,
    projectPickerOpen: asBool(raw["projectPickerOpen"], base.projectPickerOpen),
    chatReplying: asBool(raw["chatReplying"], base.chatReplying),
    chatStreaming: asBool(raw["chatStreaming"], base.chatStreaming),
    chatAction: asString(raw["chatAction"], base.chatAction),
    canLeavePromptUnread: asBool(
      raw["canLeavePromptUnread"],
      base.canLeavePromptUnread,
    ),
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

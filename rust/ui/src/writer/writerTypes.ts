import type { FaceInputs, FacePhase, Point2D } from "../face/faceTypes";

export interface UiRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

export interface UiPoint {
  readonly x: number;
  readonly y: number;
}

export interface ClarifyMessage {
  readonly fromUser: boolean;
  readonly text: string;
}

export type FieldFacePhase = FacePhase;

export interface FieldFaceSnapshot {
  readonly visible: boolean;
  readonly anchor: UiRect | null;
  readonly caret: UiPoint | null;
  readonly phase: FieldFacePhase;
  readonly micClosed: boolean;
  readonly micLevel: number;
  readonly outLevel: number;
}

export type WriterMode =
  | { readonly kind: "hidden" }
  | {
      readonly kind: "edit";
      readonly hint: string;
      readonly listening: boolean;
      readonly transcribing: boolean;
      readonly micLevel: number;
      readonly clarifyMessages: readonly ClarifyMessage[];
      readonly clarifyQuestion: string | null;
    }
  | { readonly kind: "thinking" }
  | { readonly kind: "status"; readonly text: string };

export interface WriterUiSnapshot {
  readonly mode: WriterMode;
  readonly anchor: UiRect | null;
  readonly fieldFace: FieldFaceSnapshot;
}

export interface WriterLayout {
  readonly width: number;
  readonly placeholder: string;
  readonly isClarifying: boolean;
  readonly canSubmit: boolean;
}

const VALID_PHASES: readonly FieldFacePhase[] = [
  "idle",
  "connecting",
  "listening",
  "thinking",
  "speaking",
  "acting",
  "error",
];

export const DEFAULT_FIELD_FACE: FieldFaceSnapshot = {
  visible: false,
  anchor: null,
  caret: null,
  phase: "idle",
  micClosed: false,
  micLevel: 0,
  outLevel: 0,
};

export const DEFAULT_WRITER_UI: WriterUiSnapshot = {
  mode: { kind: "hidden" },
  anchor: null,
  fieldFace: DEFAULT_FIELD_FACE,
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function readNumber(value: unknown, fallback = 0): number {
  return typeof value === "number" && Number.isFinite(value) ? value : fallback;
}

function readString(value: unknown, fallback = ""): string {
  return typeof value === "string" ? value : fallback;
}

function readBool(value: unknown, fallback = false): boolean {
  return typeof value === "boolean" ? value : fallback;
}

function parseRect(value: unknown): UiRect | null {
  if (!isRecord(value)) return null;
  const x = readNumber(value["x"], Number.NaN);
  const y = readNumber(value["y"], Number.NaN);
  const width = readNumber(value["width"], Number.NaN);
  const height = readNumber(value["height"], Number.NaN);
  if (
    !Number.isFinite(x) ||
    !Number.isFinite(y) ||
    !Number.isFinite(width) ||
    !Number.isFinite(height)
  ) {
    return null;
  }
  return { x, y, width, height };
}

function parsePoint(value: unknown): UiPoint | null {
  if (!isRecord(value)) return null;
  const x = readNumber(value["x"], Number.NaN);
  const y = readNumber(value["y"], Number.NaN);
  if (!Number.isFinite(x) || !Number.isFinite(y)) return null;
  return { x, y };
}

function parsePhase(value: unknown): FieldFacePhase {
  if (typeof value === "string") {
    const matched = VALID_PHASES.find((phase) => phase === value);
    if (matched) return matched;
  }
  return "idle";
}

function parseClarifyMessages(value: unknown): readonly ClarifyMessage[] {
  if (!Array.isArray(value)) return [];
  const messages: ClarifyMessage[] = [];
  for (const item of value) {
    if (!isRecord(item)) continue;
    messages.push({
      fromUser: readBool(item["fromUser"]),
      text: readString(item["text"]),
    });
  }
  return messages;
}

function parseMode(value: unknown): WriterMode {
  if (!isRecord(value)) return { kind: "hidden" };
  const kind = value["kind"];
  switch (kind) {
    case "hidden":
      return { kind: "hidden" };
    case "thinking":
      return { kind: "thinking" };
    case "status":
      return { kind: "status", text: readString(value["text"]) };
    case "edit":
      return {
        kind: "edit",
        hint: readString(
          value["hint"],
          "This draft · Hold Right Ctrl to dictate",
        ),
        listening: readBool(value["listening"]),
        transcribing: readBool(value["transcribing"]),
        micLevel: readNumber(value["micLevel"]),
        clarifyMessages: parseClarifyMessages(value["clarifyMessages"]),
        clarifyQuestion:
          typeof value["clarifyQuestion"] === "string" &&
          value["clarifyQuestion"].length > 0
            ? value["clarifyQuestion"]
            : null,
      };
    default:
      return { kind: "hidden" };
  }
}

export function parseWriterUiSnapshot(raw: unknown): WriterUiSnapshot {
  if (!isRecord(raw)) return DEFAULT_WRITER_UI;
  const faceRaw = isRecord(raw["fieldFace"]) ? raw["fieldFace"] : null;
  const fieldFace: FieldFaceSnapshot = faceRaw
    ? {
        visible: readBool(faceRaw["visible"]),
        anchor: parseRect(faceRaw["anchor"]),
        caret: parsePoint(faceRaw["caret"]),
        phase: parsePhase(faceRaw["phase"]),
        micClosed: readBool(faceRaw["micClosed"]),
        micLevel: readNumber(faceRaw["micLevel"]),
        outLevel: readNumber(faceRaw["outLevel"]),
      }
    : DEFAULT_FIELD_FACE;
  return {
    mode: parseMode(raw["mode"]),
    anchor: parseRect(raw["anchor"]),
    fieldFace,
  };
}

export function buildFieldFaceInputs(face: FieldFaceSnapshot): FaceInputs {
  return {
    phase: face.phase,
    micClosed: face.micClosed,
    micLevel: face.micLevel,
    outLevel: face.outLevel,
    awake: true,
    startAwake: true,
  };
}

export function computeFieldFaceGaze(
  face: FieldFaceSnapshot,
  center: UiPoint,
): Point2D | null {
  if (!face.caret) return null;
  const dx = face.caret.x - center.x;
  const dy = face.caret.y - center.y;
  const distance = Math.max(1, Math.hypot(dx, dy));
  const reach = Math.min(1, distance / 180);
  return { x: (dx / distance) * reach, y: (dy / distance) * reach };
}

export function deriveWriterLayout(
  mode: WriterMode,
  draft: string,
): WriterLayout {
  if (mode.kind !== "edit") {
    return {
      width: 320,
      placeholder: "Tell Friday what to change…",
      isClarifying: false,
      canSubmit: false,
    };
  }
  const isClarifying = mode.clarifyQuestion !== null;
  const hasText = draft.trim().length > 0;
  return {
    width: isClarifying ? 340 : 320,
    placeholder: isClarifying
      ? "Reply to Friday…"
      : "Tell Friday what to change…",
    isClarifying,
    canSubmit: !mode.transcribing && (hasText || !isClarifying),
  };
}

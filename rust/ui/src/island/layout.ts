import {
  getActiveNotificationPrompt,
  type AgentPhase,
  type AppState,
  type IslandPromptItem,
} from "../state/appState";
import { ISLAND_PALETTE_DARK, type IslandPalette } from "../theme/tokens";

export type IslandCanvasMode = "compact" | "hover" | "nudge";

export interface IslandLayoutInputs {
  readonly isHovered: boolean;
  readonly isPointerOver: boolean;
  readonly showsBriefError: boolean;
  readonly windowWidth: number;
}

export interface IslandSurfaceLayout {
  readonly canvasMode: IslandCanvasMode;
  readonly dropWidth: number;
  readonly dropHeight: number;
  readonly earRadius: number;
  readonly outerCornerRadius: number;
  readonly bubbleColumnWidth: number;
  readonly showsExtraHoverInfo: boolean;
  readonly showsBriefError: boolean;
  readonly showsMeter: boolean;
  readonly accentColor: string | null;
  readonly activeNotificationPrompt: IslandPromptItem | null;
  readonly tucked: boolean;
}

export function assertNever(value: never): never {
  throw new Error(`Unhandled variant: ${String(value)}`);
}

// IslandPalette.accent(for:micClosed:)
export function phaseAccentColor(
  phase: AgentPhase,
  micClosed: boolean,
  palette: IslandPalette = ISLAND_PALETTE_DARK,
): string | null {
  switch (phase) {
    case "idle":
      return null;
    case "connecting":
      return palette.accentConnect;
    case "listening":
      return micClosed ? palette.accentMuted : palette.accentSystem;
    case "thinking":
      return palette.accentThinking;
    case "speaking":
      return palette.accentVoice;
    case "acting":
      return palette.accentSystem;
    case "error":
      return palette.accentError;
    default:
      return assertNever(phase);
  }
}

// PromptVisualTokens.dotColor(for:palette:)
export function promptDotColor(
  item: IslandPromptItem,
  palette: IslandPalette = ISLAND_PALETTE_DARK,
): string {
  switch (item.kind) {
    case "agentQuestion":
      return palette.accentNudge;
    case "agentFinished":
    case "fridayQuestion":
      return palette.accentSuccess;
    default:
      return assertNever(item.kind);
  }
}

// IslandRootView.showsMeter
export function phaseShowsMeter(phase: AgentPhase): boolean {
  switch (phase) {
    case "idle":
    case "error":
      return false;
    case "connecting":
    case "listening":
    case "thinking":
    case "speaking":
    case "acting":
      return true;
    default:
      return assertNever(phase);
  }
}

// MiniChatSizing.chatIdealWidth
export function computeBubbleColumnWidth(
  nudge: string,
  windowWidth: number,
): number {
  const trimmed = nudge.trim();
  const lines = trimmed === "" ? 0 : trimmed.split("\n").filter((l) => l.length > 0).length;
  let ideal = 344;
  if (trimmed.length > 185 || lines > 3) {
    ideal = 432;
  } else if (trimmed.length > 72 || lines > 1) {
    ideal = 372;
  }
  const cap = Math.max(296, windowWidth - 48);
  return Math.min(cap, Math.max(296, ideal));
}

// IslandSurfaceLayout.resolve for notchless top edge (isHardwareNotch = false)
export function resolveIslandLayout(
  state: AppState,
  inputs: IslandLayoutInputs,
  palette: IslandPalette = ISLAND_PALETTE_DARK,
): IslandSurfaceLayout {
  const trimmedNudge = state.nudge.trim();
  const trimmedError = state.errorText.trim();
  const trimmedAction = state.actionText.trim();
  const trimmedCaption = state.caption.trim();

  const hasNudge = trimmedNudge.length > 0;
  const hasErrorText = state.phase === "error" && trimmedError.length > 0;
  const hasActionText = state.phase === "acting" && trimmedAction.length > 0;
  const hasCaptionText =
    (state.phase === "listening" || state.phase === "speaking") &&
    trimmedCaption.length > 0;

  const showsExtraHoverInfo =
    hasErrorText || hasNudge || hasActionText || hasCaptionText;

  const activeNotificationPrompt = getActiveNotificationPrompt(state);
  const hasFridayPrompts = state.prompts.some((p) => p.kind === "fridayQuestion") ||
    state.localAgentPrompts.some((p) => p.kind === "fridayQuestion");

  // Rest mode precedence: nudge > compact (IslandController.desiredRestCanvasMode)
  const restMode: IslandCanvasMode =
    !hasFridayPrompts && hasNudge ? "nudge" : "compact";
  const canvasMode: IslandCanvasMode = inputs.isHovered ? "hover" : restMode;

  const earRadius = 10;
  const outerCornerRadius = 18;
  const showingBriefError =
    !inputs.isHovered &&
    state.phase === "error" &&
    inputs.showsBriefError &&
    hasErrorText;

  let dropWidth: number;
  let dropHeight: number;
  if (inputs.isHovered) {
    dropWidth = 108 + earRadius * 2;
    dropHeight = 36 + (showsExtraHoverInfo ? 20 : 0);
  } else {
    dropWidth = (showingBriefError ? 224 : 46) + earRadius * 2;
    dropHeight = 36;
  }

  let accentColor = phaseAccentColor(state.phase, state.micClosed, palette);
  if (accentColor === null && state.phase === "idle") {
    if (activeNotificationPrompt) {
      accentColor = promptDotColor(activeNotificationPrompt, palette);
    } else if (hasNudge) {
      accentColor = palette.accentNudge;
    }
  }

  const tucked =
    state.fullScreenVideo &&
    state.phase === "idle" &&
    restMode === "compact" &&
    !inputs.isPointerOver &&
    !inputs.isHovered;

  return {
    canvasMode,
    dropWidth,
    dropHeight,
    earRadius,
    outerCornerRadius,
    bubbleColumnWidth: computeBubbleColumnWidth(trimmedNudge, inputs.windowWidth),
    showsExtraHoverInfo,
    showsBriefError: showingBriefError,
    showsMeter: phaseShowsMeter(state.phase),
    accentColor,
    activeNotificationPrompt,
    tucked,
  };
}

export interface DropSvgPaths {
  readonly fillPath: string;
  readonly contourPath: string;
}

// DockedDropContourShape / DockedDropShape for .top edge (NotchShape.swift)
export function buildDockedDropPaths(
  width: number,
  height: number,
  earRadius: number,
  outerCornerRadius: number,
): DropSvgPaths {
  const span = Math.max(1, width);
  const depth = Math.max(1, height);
  const ear = Math.max(0, Math.min(earRadius, depth * 0.5, span * 0.28));
  const radius = Math.max(
    0,
    Math.min(outerCornerRadius, depth - ear, (span - 2 * ear) * 0.5),
  );
  const leftX = ear;
  const rightX = span - ear;
  const k = 0.55228475;
  const n = (v: number) => Number(v.toFixed(3));

  const parts: string[] = ["M 0 0"];
  if (ear > 0) {
    parts.push(
      `C ${n(ear * k)} 0 ${n(leftX)} ${n(ear * (1 - k))} ${n(leftX)} ${n(ear)}`,
    );
  }
  parts.push(`L ${n(leftX)} ${n(depth - radius)}`);
  if (radius > 0) {
    parts.push(
      `C ${n(leftX)} ${n(depth - radius * (1 - k))} ${n(leftX + radius * (1 - k))} ${n(depth)} ${n(leftX + radius)} ${n(depth)}`,
    );
  }
  parts.push(`L ${n(rightX - radius)} ${n(depth)}`);
  if (radius > 0) {
    parts.push(
      `C ${n(rightX - radius * (1 - k))} ${n(depth)} ${n(rightX)} ${n(depth - radius * (1 - k))} ${n(rightX)} ${n(depth - radius)}`,
    );
  }
  parts.push(`L ${n(rightX)} ${n(ear)}`);
  if (ear > 0) {
    parts.push(
      `C ${n(rightX)} ${n(ear * (1 - k))} ${n(span - ear * k)} 0 ${n(span)} 0`,
    );
  }

  const contourPath = parts.join(" ");
  return {
    contourPath,
    fillPath: `${contourPath} Z`,
  };
}

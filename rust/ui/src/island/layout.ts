import { computeColumnWidth, computeMaxStackHeight } from "../drop/dropSizing";
import {
  getActiveNotificationPrompt,
  type AgentPhase,
  type AppState,
  type IslandPromptItem,
} from "../state/appState";
import {
  ISLAND_PALETTE_DARK,
  ISLAND_RADIUS,
  ISLAND_SIZE,
  type IslandPalette,
} from "../theme/tokens";

export { buildDockedDropPaths, type DropSvgPaths } from "./dropPaths";

export type IslandCanvasMode = "compact" | "hover" | "compose" | "nudge";

export interface IslandLayoutInputs {
  readonly isHovered: boolean;
  readonly isPointerOver: boolean;
  readonly isComposing?: boolean;
  readonly activeComposePrompt?: IslandPromptItem | null;
  readonly measuredComposerHeight?: number;
  readonly showsBriefError: boolean;
  readonly windowWidth: number;
  readonly windowHeight?: number;
}

export interface IslandSurfaceLayout {
  readonly canvasMode: IslandCanvasMode;
  readonly dropWidth: number;
  readonly dropHeight: number;
  readonly earRadius: number;
  readonly outerCornerRadius: number;
  readonly bubbleColumnWidth: number;
  readonly bubbleMaxHeight: number;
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

export function computeBubbleColumnWidth(
  nudge: string,
  windowWidth: number,
): number {
  return computeColumnWidth({
    chat: [],
    nudge,
    prompt: null,
    windowWidth,
  });
}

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
  const hasFridayPrompts =
    state.prompts.some((p) => p.kind === "fridayQuestion") ||
    state.localAgentPrompts.some((p) => p.kind === "fridayQuestion");

  const isComposing = Boolean(inputs.isComposing);
  const activeComposePrompt = isComposing
    ? (inputs.activeComposePrompt ?? null)
    : null;

  const restMode: IslandCanvasMode =
    !hasFridayPrompts && hasNudge ? "nudge" : "compact";
  const canvasMode: IslandCanvasMode = isComposing
    ? "compose"
    : inputs.isHovered
      ? "hover"
      : restMode;

  const bubbleColumnWidth = computeColumnWidth({
    chat: isComposing ? state.chat : [],
    nudge: state.nudge,
    prompt: activeComposePrompt,
    windowWidth: inputs.windowWidth,
  });

  const composerH = Math.max(
    ISLAND_SIZE.composerMinHeight,
    Math.min(
      168,
      Math.round((inputs.measuredComposerHeight ?? ISLAND_SIZE.composerMinHeight) * 2) / 2,
    ),
  );

  const showingBriefError =
    !isComposing &&
    !inputs.isHovered &&
    state.phase === "error" &&
    inputs.showsBriefError &&
    hasErrorText;

  let earRadius: number;
  let outerCornerRadius: number;
  let dropWidth: number;
  let dropHeight: number;

  if (isComposing) {
    earRadius = 11;
    outerCornerRadius = ISLAND_RADIUS.composer;
    dropWidth = bubbleColumnWidth + earRadius * 2;
    dropHeight = composerH;
  } else if (inputs.isHovered) {
    earRadius = 10;
    outerCornerRadius = 18;
    dropWidth = 108 + earRadius * 2;
    dropHeight = 36 + (showsExtraHoverInfo ? 20 : 0);
  } else {
    earRadius = 10;
    outerCornerRadius = 18;
    dropWidth = (showingBriefError ? 224 : 46) + earRadius * 2;
    dropHeight = 36;
  }

  const windowHeight = inputs.windowHeight ?? 420;
  const bubbleMaxHeight = isComposing
    ? computeMaxStackHeight(dropHeight, windowHeight)
    : canvasMode === "nudge"
      ? 120
      : 0;

  let accentColor = phaseAccentColor(state.phase, state.micClosed, palette);
  if (accentColor === null && state.phase === "idle") {
    if (activeComposePrompt) {
      accentColor = promptDotColor(activeComposePrompt, palette);
    } else if (activeNotificationPrompt) {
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
    !inputs.isHovered &&
    !isComposing;

  return {
    canvasMode,
    dropWidth,
    dropHeight,
    earRadius,
    outerCornerRadius,
    bubbleColumnWidth,
    bubbleMaxHeight,
    showsExtraHoverInfo,
    showsBriefError: showingBriefError,
    showsMeter: phaseShowsMeter(state.phase),
    accentColor,
    activeNotificationPrompt,
    tucked,
  };
}

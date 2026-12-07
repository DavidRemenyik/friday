import type { FaceInputs } from "../face/faceTypes";
import {
  DROP_ACTIONS,
  toFacePhase,
  type AppState,
  type DropAction,
} from "../state/appState";
import { ISLAND_MOTION, ISLAND_SIZE, type SpringSpec } from "../theme/tokens";

export function selectIslandSpring(options: {
  readonly reduceMotion: boolean;
  readonly isComposing: boolean;
  readonly isHovered: boolean;
  readonly lastWasClose: boolean;
  readonly bubblesExiting: boolean;
}): SpringSpec {
  if (options.reduceMotion) return ISLAND_MOTION.reducedMotion;
  if (options.isComposing) return ISLAND_MOTION.composeOpenSpring;
  if ((options.lastWasClose || options.bubblesExiting) && !options.isHovered) {
    return ISLAND_MOTION.composeCloseSpring;
  }
  return ISLAND_MOTION.hoverSpring;
}

export function buildIslandFaceInputs(
  state: AppState,
  awake: boolean,
): FaceInputs {
  return {
    phase: toFacePhase(state.phase),
    micClosed: state.micClosed,
    micLevel: state.micLevel,
    outLevel: state.outLevel,
    awake,
    startAwake: state.phase !== "idle" || awake,
  };
}

export function computeHoverTooltipX(
  action: DropAction | null,
  dropWidth: number,
): number {
  if (!action) return 0;
  const idx = DROP_ACTIONS.indexOf(action);
  const iconsTotalW =
    DROP_ACTIONS.length * ISLAND_SIZE.hoverButton +
    Math.max(0, DROP_ACTIONS.length - 1) * 2;
  const rowStart = (dropWidth - (32 + 4 + 2 + iconsTotalW)) * 0.5;
  return (
    rowStart +
    38 +
    idx * ISLAND_SIZE.hoverIconStep +
    ISLAND_SIZE.hoverButton * 0.5
  );
}

export function deriveLiveStatusText(state: AppState): string {
  if (state.phase === "error") return state.errorText;
  if (state.phase === "acting") return state.actionText;
  if (state.chatReplying) return state.chatAction || "Friday is replying";
  return state.caption || state.nudge;
}

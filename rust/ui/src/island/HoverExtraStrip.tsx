import type { AppState } from "../state/appState";
import { ISLAND_COLORS, ISLAND_PALETTE_DARK } from "../theme/tokens";
import { ActingSpinner } from "./ActingSpinner";

export interface HoverExtraStripProps {
  readonly state: AppState;
  readonly reduceMotion: boolean;
  readonly onNudgeClick: () => void;
}

export function HoverExtraStrip({
  state,
  reduceMotion,
  onNudgeClick,
}: HoverExtraStripProps) {
  const palette = ISLAND_PALETTE_DARK;
  const trimmedError = state.errorText.trim();
  const trimmedNudge = state.nudge.trim();
  const trimmedAction = state.actionText.trim();
  const trimmedCaption = state.caption.trim();

  if (state.phase === "error" && trimmedError.length > 0) {
    return (
      <div className="island-hover-extra">
        <span
          className="island-status-dot"
          style={{ backgroundColor: palette.accentError }}
        />
        <span
          className="island-hover-extra-text"
          style={{ color: palette.accentErrorLight }}
        >
          {trimmedError}
        </span>
      </div>
    );
  }

  if (trimmedNudge.length > 0) {
    return (
      <button
        type="button"
        className="island-hover-extra island-hover-extra--btn"
        onClick={onNudgeClick}
      >
        <span
          className="island-status-dot"
          style={{ backgroundColor: palette.accentNudge }}
        />
        <span
          className="island-hover-extra-text"
          style={{ color: palette.textPrimary }}
        >
          {trimmedNudge}
        </span>
      </button>
    );
  }

  if (state.phase === "acting" && trimmedAction.length > 0) {
    return (
      <div className="island-hover-extra">
        <ActingSpinner reduceMotion={reduceMotion} size={11} palette={palette} />
        <span
          className="island-hover-extra-text"
          style={{ color: ISLAND_COLORS.hoverExtraText }}
        >
          {trimmedAction}
        </span>
      </div>
    );
  }

  if (
    (state.phase === "listening" || state.phase === "speaking") &&
    trimmedCaption.length > 0
  ) {
    return (
      <div className="island-hover-extra">
        <span
          className="island-hover-extra-text"
          style={{ color: ISLAND_COLORS.hoverExtraText }}
        >
          {trimmedCaption}
        </span>
      </div>
    );
  }

  return null;
}

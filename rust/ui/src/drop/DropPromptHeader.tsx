import type { CSSProperties } from "react";
import { DropIcon } from "../island/DropIcon";
import type { IslandPalette } from "../theme/tokens";

export interface DropPromptHeaderProps {
  readonly sourceLabel: string;
  readonly accent: string;
  readonly palette: IslandPalette;
  readonly totalCount: number;
  readonly currentIndex: number;
  readonly showLeaveUnread: boolean;
  readonly onSelectIndex: (index: number) => void;
  readonly onLeaveUnread?: () => void;
  readonly onDismiss: () => void;
  readonly onDismissAll?: () => void;
}

export function DropPromptHeader({
  sourceLabel,
  accent,
  palette,
  totalCount,
  currentIndex,
  showLeaveUnread,
  onSelectIndex,
  onLeaveUnread,
  onDismiss,
  onDismissAll,
}: DropPromptHeaderProps) {
  return (
    <div className="drop-prompt-header">
      <span
        className="drop-prompt-dot"
        style={{ backgroundColor: accent }}
        aria-hidden="true"
      />
      <span
        className="drop-prompt-source"
        style={{ color: palette.textSecondary }}
      >
        {sourceLabel}
      </span>

      <div className="drop-prompt-header-actions">
        {totalCount > 1 ? (
          <>
            <div
              className="drop-prompt-pager"
              style={{ backgroundColor: palette.surfaceRow }}
            >
              <button
                type="button"
                className="drop-prompt-mini-btn"
                disabled={currentIndex <= 0}
                aria-label="Previous notification"
                style={{ color: palette.textSecondary }}
                onClick={(e) => {
                  e.stopPropagation();
                  onSelectIndex(Math.max(0, currentIndex - 1));
                }}
              >
                <DropIcon kind="chevronLeft" size={9.5} lineWidth={1.8} />
              </button>
              <span
                className="drop-prompt-pager-count"
                style={{ color: palette.textSecondary }}
              >
                {currentIndex + 1}/{totalCount}
              </span>
              <button
                type="button"
                className="drop-prompt-mini-btn"
                disabled={currentIndex >= totalCount - 1}
                aria-label="Next notification"
                style={{ color: palette.textSecondary }}
                onClick={(e) => {
                  e.stopPropagation();
                  onSelectIndex(Math.min(totalCount - 1, currentIndex + 1));
                }}
              >
                <DropIcon kind="chevronRight" size={9.5} lineWidth={1.8} />
              </button>
            </div>

            {onDismissAll ? (
              <button
                type="button"
                className="drop-prompt-cancel-all"
                aria-label="Cancel all"
                title="Cancel all"
                style={
                  {
                    "--cancel-bg": palette.surfaceRow,
                    "--cancel-hover-bg": palette.surfaceButton,
                    "--cancel-ink": palette.textSecondary,
                    "--cancel-hover-ink": palette.textPrimary,
                  } as CSSProperties
                }
                onClick={(e) => {
                  e.stopPropagation();
                  onDismissAll();
                }}
              >
                Cancel all
              </button>
            ) : null}
          </>
        ) : null}

        {showLeaveUnread && onLeaveUnread ? (
          <button
            type="button"
            className="drop-prompt-mini-btn"
            aria-label="Leave as unread"
            title="Leave as unread"
            style={{ color: palette.textSecondary }}
            onClick={(e) => {
              e.stopPropagation();
              onLeaveUnread();
            }}
          >
            <DropIcon kind="envelopeBadge" size={11} lineWidth={1.5} />
          </button>
        ) : null}

        <button
          type="button"
          className="drop-prompt-dismiss"
          aria-label="Dismiss"
          title="Dismiss"
          style={{ color: palette.textMuted }}
          onClick={(e) => {
            e.stopPropagation();
            onDismiss();
          }}
        >
          <DropIcon kind="close" size={9.5} lineWidth={1.6} />
        </button>
      </div>
    </div>
  );
}

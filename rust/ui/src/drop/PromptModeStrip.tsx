import type { PromptReplyMode } from "../state/appState";

export interface PromptModeStripProps {
  readonly agentName: string;
  readonly replyMode: PromptReplyMode;
  readonly onChangeMode: (mode: PromptReplyMode) => void;
}

export function PromptModeStrip({
  agentName,
  replyMode,
  onChangeMode,
}: PromptModeStripProps) {
  return (
    <div className="drop-prompt-mode-strip">
      <div
        className="drop-mode-pill-group"
        role="group"
        aria-label="Reply destination"
      >
        <button
          type="button"
          className={
            replyMode === "direct"
              ? "drop-mode-pill drop-mode-pill--selected"
              : "drop-mode-pill"
          }
          aria-pressed={replyMode === "direct"}
          onClick={() => onChangeMode("direct")}
        >
          Direct
        </button>
        <button
          type="button"
          className={
            replyMode === "askFriday"
              ? "drop-mode-pill drop-mode-pill--selected"
              : "drop-mode-pill"
          }
          aria-pressed={replyMode === "askFriday"}
          onClick={() => onChangeMode("askFriday")}
        >
          Ask Friday
        </button>
      </div>
      <span className="drop-prompt-mode-hint">
        {replyMode === "direct"
          ? `Direct to ${agentName}`
          : "Opens Friday chat"}
      </span>
    </div>
  );
}

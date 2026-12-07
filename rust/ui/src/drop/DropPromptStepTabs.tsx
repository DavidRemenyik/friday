import { DropIcon } from "../island/DropIcon";
import type { PromptQuestion } from "../state/appState";
import type { IslandPalette } from "../theme/tokens";
import { isQuestionAnswered, type PromptDraftState } from "./promptState";

export interface DropPromptStepTabsProps {
  readonly questions: readonly PromptQuestion[];
  readonly draft: PromptDraftState;
  readonly accent: string;
  readonly isDark: boolean;
  readonly primaryText: string;
  readonly palette: IslandPalette;
  readonly onSelectStep: (step: number) => void;
}

function withAlpha(rgbColor: string, alpha: number): string {
  const match = /^rgb\(\s*(\d+),\s*(\d+),\s*(\d+)\s*\)$/.exec(rgbColor);
  if (!match) return rgbColor;
  return `rgba(${match[1]}, ${match[2]}, ${match[3]}, ${alpha})`;
}

export function DropPromptStepTabs({
  questions,
  draft,
  accent,
  isDark,
  primaryText,
  palette,
  onSelectStep,
}: DropPromptStepTabsProps) {
  const totalSteps = questions.length + 1;
  const isNoteStep = draft.stepIndex >= questions.length;
  const hasNote = draft.noteDraft.trim().length > 0;

  return (
    <div className="drop-prompt-tabs-bar">
      <div className="drop-prompt-tabs-scroll" role="tablist">
        {questions.map((question, idx) => {
          const isSelected = idx === draft.stepIndex;
          const answered = isQuestionAnswered(draft, question.id);
          const title = question.header.trim() || `Q${idx + 1}`;
          return (
            <button
              key={question.id}
              type="button"
              role="tab"
              aria-selected={isSelected}
              className="drop-prompt-tab"
              style={{
                backgroundColor: isSelected
                  ? withAlpha(accent, isDark ? 0.22 : 0.16)
                  : palette.surfaceRow,
                borderColor: isSelected
                  ? withAlpha(accent, 0.65)
                  : palette.rimSubtle,
                borderWidth: isSelected ? "1px" : "0.75px",
                color: isSelected ? primaryText : palette.textSecondary,
              }}
              onClick={() => onSelectStep(idx)}
            >
              {answered ? (
                <span style={{ color: accent, display: "inline-flex" }}>
                  <DropIcon kind="checkmark" size={9} lineWidth={2.1} />
                </span>
              ) : (
                <span
                  className="drop-prompt-tab-num"
                  style={{ color: isSelected ? accent : palette.textMuted }}
                >
                  {idx + 1}
                </span>
              )}
              <span>{title}</span>
            </button>
          );
        })}

        <button
          type="button"
          role="tab"
          aria-selected={isNoteStep}
          className="drop-prompt-tab"
          style={{
            backgroundColor: isNoteStep
              ? withAlpha(accent, isDark ? 0.22 : 0.16)
              : palette.surfaceRow,
            borderColor: isNoteStep
              ? withAlpha(accent, 0.65)
              : palette.rimSubtle,
            borderWidth: isNoteStep ? "1px" : "0.75px",
            color: isNoteStep ? primaryText : palette.textSecondary,
          }}
          onClick={() => onSelectStep(questions.length)}
        >
          <span
            style={{
              color: isNoteStep || hasNote ? accent : palette.textMuted,
              display: "inline-flex",
            }}
          >
            <DropIcon
              kind={hasNote ? "checkmark" : "note"}
              size={9.5}
              lineWidth={1.8}
            />
          </span>
          <span>Note</span>
        </button>
      </div>

      <span
        className="drop-prompt-step-badge"
        style={{
          color: accent,
          backgroundColor: withAlpha(accent, isDark ? 0.16 : 0.12),
        }}
      >
        {Math.min(draft.stepIndex + 1, totalSteps)}/{totalSteps}
      </span>
    </div>
  );
}

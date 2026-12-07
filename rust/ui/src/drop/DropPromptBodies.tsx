import { DropIcon } from "../island/DropIcon";
import type {
  IslandPromptItem,
  PromptOption,
  PromptQuestion,
} from "../state/appState";
import type { IslandPalette } from "../theme/tokens";
import {
  formattedAnswerSummary,
  isOptionSelected,
  isQuestionAnswered,
  type PromptDraftState,
} from "./promptState";

export function withRgbAlpha(rgbColor: string, alpha: number): string {
  const match = /^rgb\(\s*(\d+),\s*(\d+),\s*(\d+)\s*\)$/.exec(rgbColor);
  if (!match) return rgbColor;
  return `rgba(${match[1]}, ${match[2]}, ${match[3]}, ${alpha})`;
}

export interface PromptQuestionBodyProps {
  readonly item: IslandPromptItem;
  readonly question: PromptQuestion;
  readonly draft: PromptDraftState;
  readonly accent: string;
  readonly isDark: boolean;
  readonly primaryText: string;
  readonly palette: IslandPalette;
  readonly onToggleOption: (
    question: PromptQuestion,
    label: string,
    index: number,
  ) => void;
  readonly onHighlightOption: (index: number) => void;
  readonly onFocus: () => void;
}

export function PromptQuestionBody({
  item,
  question,
  draft,
  accent,
  isDark,
  primaryText,
  palette,
  onToggleOption,
  onHighlightOption,
  onFocus,
}: PromptQuestionBodyProps) {
  const renderIndicator = (selected: boolean, multiSelect: boolean) =>
    multiSelect ? (
      <span
        className="drop-option-checkbox"
        style={{
          backgroundColor: selected ? accent : "transparent",
          borderColor: selected ? accent : palette.rimNeutral,
          color: isDark ? "#000000" : "#ffffff",
        }}
      >
        {selected ? <DropIcon kind="checkmark" size={9} lineWidth={2.2} /> : null}
      </span>
    ) : (
      <span
        className="drop-option-radio"
        style={{
          backgroundColor: selected ? withRgbAlpha(accent, 0.2) : "transparent",
          borderColor: selected ? accent : palette.rimNeutral,
        }}
      >
        {selected ? (
          <span className="drop-option-radio-dot" style={{ backgroundColor: accent }} />
        ) : null}
      </span>
    );

  const renderOption = (option: PromptOption, idx: number) => {
    const selected = isOptionSelected(draft, question.id, option.label);
    const keyFocused = draft.keyboardNavigating && draft.highlightedOption === idx;
    const fillColor = selected
      ? withRgbAlpha(accent, isDark ? 0.18 : 0.13)
      : keyFocused
        ? palette.surfaceRowHover
        : palette.surfaceRow;
    const borderColor = keyFocused
      ? withRgbAlpha(accent, 0.85)
      : selected
        ? withRgbAlpha(accent, 0.55)
        : palette.rimSubtle;

    return (
      <button
        key={option.label}
        id={`opt-${question.id}-${idx}`}
        type="button"
        className="drop-option-row"
        aria-pressed={selected}
        style={{
          backgroundColor: fillColor,
          boxShadow: `inset 0 0 0 ${keyFocused || selected ? "1.15px" : "0.75px"} ${borderColor}`,
        }}
        onPointerEnter={() => onHighlightOption(idx)}
        onClick={(e) => {
          e.stopPropagation();
          onFocus();
          onToggleOption(question, option.label, idx);
        }}
      >
        {renderIndicator(selected, question.multiSelect)}
        <span className="drop-option-copy">
          <span className="drop-option-label" style={{ color: primaryText }}>
            {option.label}
          </span>
          {option.description.trim().length > 0 ? (
            <span className="drop-option-desc" style={{ color: palette.textMuted }}>
              {option.description}
            </span>
          ) : null}
        </span>
      </button>
    );
  };

  return (
    <div className="drop-question-body">
      <div className="drop-question-heading">
        <div className="drop-prompt-title" style={{ color: primaryText }}>
          {question.question}
        </div>
        {question.multiSelect ? (
          <div className="drop-question-hint" style={{ color: palette.textMuted }}>
            Select one or more
          </div>
        ) : item.summary.trim().length > 0 &&
          item.summary.trim() !== question.question.trim() ? (
          <div className="drop-question-summary" style={{ color: palette.textSecondary }}>
            {item.summary.trim()}
          </div>
        ) : null}
      </div>

      {question.options.length > 0 ? (
        <div className="drop-option-list">
          {question.options.map((opt, idx) => renderOption(opt, idx))}
        </div>
      ) : null}
    </div>
  );
}

export interface PromptReviewBodyProps {
  readonly questions: readonly PromptQuestion[];
  readonly draft: PromptDraftState;
  readonly accent: string;
  readonly primaryText: string;
  readonly palette: IslandPalette;
  readonly onSelectStep: (step: number) => void;
  readonly onFocus: () => void;
}

export function PromptReviewBody({
  questions,
  draft,
  accent,
  primaryText,
  palette,
  onSelectStep,
  onFocus,
}: PromptReviewBodyProps) {
  return (
    <div className="drop-review-body">
      <div className="drop-prompt-title" style={{ color: primaryText }}>
        Review &amp; optional note
      </div>
      <div className="drop-review-list">
        {questions.map((question, idx) => {
          const answered = isQuestionAnswered(draft, question.id);
          const summary = formattedAnswerSummary(draft, question);
          return (
            <button
              key={question.id}
              type="button"
              className="drop-review-row"
              style={{
                backgroundColor: palette.surfaceRow,
                boxShadow: `inset 0 0 0 0.75px ${palette.rimSubtle}`,
              }}
              onClick={(e) => {
                e.stopPropagation();
                onFocus();
                onSelectStep(idx);
              }}
            >
              <span
                className="drop-review-icon"
                style={{ color: answered ? accent : palette.textMuted }}
              >
                <DropIcon
                  kind={answered ? "checkCircle" : "circleDashed"}
                  size={12}
                  lineWidth={1.6}
                />
              </span>
              <span className="drop-review-copy">
                <span className="drop-review-header" style={{ color: palette.textSecondary }}>
                  {question.header || question.question}
                </span>
                <span
                  className="drop-review-summary"
                  style={{ color: answered ? primaryText : palette.textMuted }}
                >
                  {summary}
                </span>
              </span>
              <span className="drop-review-edit" style={{ color: palette.textMuted }}>
                Edit
              </span>
            </button>
          );
        })}
      </div>
    </div>
  );
}

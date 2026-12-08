import { promptDotColor } from "../island/layout";
import {
  formatPromptSourceLabel,
  isPromptQuestion,
  type Appearance,
  type GlassPreferences,
  type IslandPromptItem,
  type PromptQuestion,
} from "../state/appState";
import {
  ISLAND_MOTION,
  ISLAND_PALETTE_DARK,
  ISLAND_PALETTE_LIGHT,
} from "../theme/tokens";
import {
  PromptQuestionBody,
  PromptReviewBody,
} from "./DropPromptBodies";
import { PromptFinishedBody } from "./DropPromptFinishedBody";
import { DropPromptHeader } from "./DropPromptHeader";
import { DropPromptStepTabs } from "./DropPromptStepTabs";
import { resolveDropGlassSurface } from "./glassStyle";
import type { PromptDraftState } from "./promptState";

export interface DropPromptBubbleRowProps {
  readonly item: IslandPromptItem;
  readonly totalCount: number;
  readonly currentIndex: number;
  readonly draft: PromptDraftState;
  readonly maxBubbleWidth: number;
  readonly visible: boolean;
  readonly exiting: boolean;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
  readonly reduceMotion: boolean;
  readonly canLeaveUnread: boolean;
  readonly onSelectIndex: (index: number) => void;
  readonly onSelectStep: (step: number) => void;
  readonly onToggleOption: (
    question: PromptQuestion,
    label: string,
    index: number,
  ) => void;
  readonly onHighlightOption: (index: number) => void;
  readonly onDismiss: () => void;
  readonly onDismissAll: () => void;
  readonly onLeaveUnread?: () => void;
  readonly onFocus: () => void;
  readonly onLayoutChange?: () => void;
}

export function DropPromptBubbleRow({
  item,
  totalCount,
  currentIndex,
  draft,
  maxBubbleWidth,
  visible,
  exiting,
  glass,
  appearance,
  reduceMotion,
  canLeaveUnread,
  onSelectIndex,
  onSelectStep,
  onToggleOption,
  onHighlightOption,
  onDismiss,
  onDismissAll,
  onLeaveUnread,
  onFocus,
  onLayoutChange,
}: DropPromptBubbleRowProps) {
  const isDark = appearance === "dark";
  const palette = isDark ? ISLAND_PALETTE_DARK : ISLAND_PALETTE_LIGHT;
  const accent = promptDotColor(item, palette);
  const surface = resolveDropGlassSurface(glass, appearance, accent);
  const primaryText = surface.textColor;

  const hasQuestions = isPromptQuestion(item) && item.questions.length > 0;
  const isNoteStep = hasQuestions && draft.stepIndex >= item.questions.length;
  const activeQuestion =
    hasQuestions &&
    draft.stepIndex >= 0 &&
    draft.stepIndex < item.questions.length
      ? (item.questions[draft.stepIndex] ?? null)
      : null;

  const isShown = visible && !exiting;
  const hiddenY = exiting ? -14 : -18;
  const hiddenScale = exiting ? 0.94 : 0.96;

  return (
    <div
      data-hit-rect="true"
      className={
        surface.useBlur
          ? `drop-prompt-card drop-bubble--glass drop-bubble--${appearance}`
          : `drop-prompt-card drop-bubble--${appearance}`
      }
      style={{
        width: maxBubbleWidth,
        maxWidth: maxBubbleWidth,
        backgroundColor: surface.backgroundColor,
        boxShadow: surface.boxShadow,
        color: primaryText,
        opacity: isShown ? 1 : 0,
        transform: reduceMotion
          ? undefined
          : isShown
            ? "translate3d(0, 0, 0) scale(1)"
            : `translate3d(0, ${hiddenY}px, 0) scale(${hiddenScale})`,
        transitionDuration: reduceMotion
          ? "160ms"
          : exiting
            ? `${ISLAND_MOTION.bubbleExitDurationMs}ms`
            : "460ms",
        transitionTimingFunction: reduceMotion
          ? "ease-out"
          : exiting
            ? ISLAND_MOTION.bubbleExitEasing
            : "cubic-bezier(0.22, 1.12, 0.36, 1)",
      }}
      onClick={onFocus}
      onTransitionEnd={onLayoutChange}
    >
      <DropPromptHeader
        sourceLabel={formatPromptSourceLabel(item)}
        accent={accent}
        palette={palette}
        totalCount={totalCount}
        currentIndex={currentIndex}
        showLeaveUnread={item.kind === "agentFinished" && canLeaveUnread}
        onSelectIndex={onSelectIndex}
        onLeaveUnread={onLeaveUnread}
        onDismiss={onDismiss}
        onDismissAll={onDismissAll}
      />

      {hasQuestions ? (
        <DropPromptStepTabs
          questions={item.questions}
          draft={draft}
          accent={accent}
          isDark={isDark}
          primaryText={primaryText}
          palette={palette}
          onSelectStep={(step) => {
            onFocus();
            onSelectStep(step);
          }}
        />
      ) : null}

      {isNoteStep ? (
        <PromptReviewBody
          questions={item.questions}
          draft={draft}
          accent={accent}
          primaryText={primaryText}
          palette={palette}
          onSelectStep={onSelectStep}
          onFocus={onFocus}
        />
      ) : activeQuestion ? (
        <PromptQuestionBody
          item={item}
          question={activeQuestion}
          draft={draft}
          accent={accent}
          isDark={isDark}
          primaryText={primaryText}
          palette={palette}
          onToggleOption={onToggleOption}
          onHighlightOption={onHighlightOption}
          onFocus={onFocus}
        />
      ) : (
        <PromptFinishedBody item={item} accent={accent} primaryText={primaryText} />
      )}
    </div>
  );
}

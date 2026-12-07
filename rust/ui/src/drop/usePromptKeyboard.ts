import { useEffect } from "react";
import {
  isPromptQuestion,
  type IslandPromptItem,
  type PromptQuestion,
} from "../state/appState";
import {
  canSubmitPrompt,
  isQuestionAnswered,
  type PromptDraftState,
} from "./promptState";

export interface PromptKeyboardOptions {
  readonly projectPickerOpen: boolean;
  readonly isComposing: boolean;
  readonly forcedCompose: boolean;
  readonly composeShowsPrompt: boolean;
  readonly activePrompt: IslandPromptItem | null;
  readonly promptDraft: PromptDraftState;
  readonly composeDraft: string;
  readonly onCloseProjectPicker: () => void;
  readonly onCloseCompose: () => void;
  readonly onMoveHighlight: (nextIndex: number) => void;
  readonly onStepBack: () => void;
  readonly onStepNext: () => void;
  readonly onToggleOption: (
    question: PromptQuestion,
    label: string,
    index: number,
  ) => void;
  readonly onSubmit: () => void;
}

export function usePromptKeyboard(options: PromptKeyboardOptions): void {
  const {
    projectPickerOpen,
    isComposing,
    forcedCompose,
    composeShowsPrompt,
    activePrompt,
    promptDraft,
    composeDraft,
    onCloseProjectPicker,
    onCloseCompose,
    onMoveHighlight,
    onStepBack,
    onStepNext,
    onToggleOption,
    onSubmit,
  } = options;

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === "Escape") {
        if (projectPickerOpen) {
          event.preventDefault();
          onCloseProjectPicker();
          return;
        }
        if (isComposing && !forcedCompose) {
          event.preventDefault();
          onCloseCompose();
          return;
        }
      }

      if (!isComposing || !composeShowsPrompt || !activePrompt) return;
      if (event.metaKey || event.altKey || event.ctrlKey || event.shiftKey) return;

      const activeEl = document.activeElement;
      const inTextarea = activeEl instanceof HTMLTextAreaElement;
      const hasTypedText = inTextarea && activeEl.value.length > 0;
      const hasQuestions =
        isPromptQuestion(activePrompt) && activePrompt.questions.length > 0;
      const activeQ =
        hasQuestions && promptDraft.stepIndex < activePrompt.questions.length
          ? (activePrompt.questions[promptDraft.stepIndex] ?? null)
          : null;

      if (
        (event.key === "ArrowDown" || event.key === "ArrowUp") &&
        activeQ &&
        activeQ.options.length > 0
      ) {
        event.preventDefault();
        const delta = event.key === "ArrowUp" ? -1 : 1;
        onMoveHighlight(
          (promptDraft.highlightedOption + delta + activeQ.options.length) %
            activeQ.options.length,
        );
      } else if (
        event.key === "ArrowLeft" &&
        !hasTypedText &&
        hasQuestions &&
        promptDraft.stepIndex > 0
      ) {
        event.preventDefault();
        onStepBack();
      } else if (
        event.key === "ArrowRight" &&
        !hasTypedText &&
        hasQuestions &&
        promptDraft.stepIndex < activePrompt.questions.length
      ) {
        event.preventDefault();
        onStepNext();
      } else if (
        event.key === " " &&
        !inTextarea &&
        activeQ &&
        activeQ.options.length > 0
      ) {
        event.preventDefault();
        const opt = activeQ.options[promptDraft.highlightedOption];
        if (opt) onToggleOption(activeQ, opt.label, promptDraft.highlightedOption);
      } else if (event.key === "Enter" && !inTextarea && !hasTypedText) {
        event.preventDefault();
        if (activeQ) {
          if (
            activeQ.options.length > 0 &&
            !isQuestionAnswered(promptDraft, activeQ.id)
          ) {
            const opt = activeQ.options[promptDraft.highlightedOption];
            if (opt) {
              onToggleOption(activeQ, opt.label, promptDraft.highlightedOption);
              if (!activeQ.multiSelect) onStepNext();
            }
          } else {
            onStepNext();
          }
        } else if (canSubmitPrompt(promptDraft, activePrompt, composeDraft)) {
          onSubmit();
        }
      }
    };

    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [
    projectPickerOpen,
    isComposing,
    forcedCompose,
    composeShowsPrompt,
    activePrompt,
    promptDraft,
    composeDraft,
    onCloseProjectPicker,
    onCloseCompose,
    onMoveHighlight,
    onStepBack,
    onStepNext,
    onToggleOption,
    onSubmit,
  ]);
}

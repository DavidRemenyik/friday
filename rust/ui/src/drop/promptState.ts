import {
  allowsAskFridayToggle,
  isPromptQuestion,
  type IslandPromptItem,
  type PromptAnswer,
  type PromptQuestion,
  type PromptReplyMode,
  type PromptSubmission,
} from "../state/appState";

export interface PromptDraftState {
  readonly promptId: string | null;
  readonly stepIndex: number;
  readonly answers: Readonly<Record<string, PromptAnswer>>;
  readonly noteDraft: string;
  readonly replyMode: PromptReplyMode;
  readonly highlightedOption: number;
  readonly keyboardNavigating: boolean;
}

export function createPromptDraftState(
  promptId: string | null = null,
): PromptDraftState {
  return {
    promptId,
    stepIndex: 0,
    answers: {},
    noteDraft: "",
    replyMode: "direct",
    highlightedOption: 0,
    keyboardNavigating: false,
  };
}

export function isOptionSelected(
  draft: PromptDraftState,
  questionId: string,
  label: string,
): boolean {
  const answer = draft.answers[questionId];
  return answer ? answer.selected.includes(label) : false;
}

export function isQuestionAnswered(
  draft: PromptDraftState,
  questionId: string,
): boolean {
  const answer = draft.answers[questionId];
  if (!answer) return false;
  return answer.selected.length > 0 || answer.text.trim().length > 0;
}

export function togglePromptOption(
  draft: PromptDraftState,
  question: PromptQuestion,
  label: string,
): PromptDraftState {
  const existing = draft.answers[question.id] ?? { selected: [], text: "" };
  let nextSelected: readonly string[];
  if (question.multiSelect) {
    nextSelected = existing.selected.includes(label)
      ? existing.selected.filter((item) => item !== label)
      : [...existing.selected, label];
  } else {
    nextSelected =
      existing.selected.length === 1 && existing.selected[0] === label
        ? []
        : [label];
  }
  return {
    ...draft,
    answers: {
      ...draft.answers,
      [question.id]: { ...existing, selected: nextSelected },
    },
  };
}

export function setPromptQuestionText(
  draft: PromptDraftState,
  questionId: string,
  text: string,
): PromptDraftState {
  const existing = draft.answers[questionId] ?? { selected: [], text: "" };
  return {
    ...draft,
    answers: {
      ...draft.answers,
      [questionId]: { ...existing, text },
    },
  };
}

export function formattedAnswerSummary(
  draft: PromptDraftState,
  question: PromptQuestion,
): string {
  const answer = draft.answers[question.id];
  if (!answer) return "Skipped";
  const parts: string[] = [];
  if (answer.selected.length > 0) parts.push(answer.selected.join(", "));
  const trimmed = answer.text.trim();
  if (trimmed.length > 0) parts.push(trimmed);
  return parts.length === 0 ? "Skipped" : parts.join(" — ");
}

export function canSubmitPrompt(
  draft: PromptDraftState,
  item: IslandPromptItem,
  composeDraft: string,
): boolean {
  if (draft.replyMode === "askFriday" && allowsAskFridayToggle(item)) {
    return true;
  }
  if (isPromptQuestion(item) && item.questions.length > 0) {
    const hasAnswer = item.questions.some((q) => isQuestionAnswered(draft, q.id));
    const hasNote = draft.noteDraft.trim().length > 0;
    return hasAnswer || hasNote;
  }
  return composeDraft.trim().length > 0;
}

export function buildPromptSubmission(
  draft: PromptDraftState,
  item: IslandPromptItem,
  composeDraft: string,
): PromptSubmission {
  const mode: PromptReplyMode = allowsAskFridayToggle(item)
    ? draft.replyMode
    : "direct";
  if (isPromptQuestion(item) && item.questions.length > 0) {
    const cleanedAnswers: Record<string, PromptAnswer> = {};
    for (const q of item.questions) {
      const ans = draft.answers[q.id];
      if (!ans) continue;
      const trimmed = ans.text.trim();
      if (ans.selected.length > 0 || trimmed.length > 0) {
        cleanedAnswers[q.id] = { selected: ans.selected, text: trimmed };
      }
    }
    return {
      itemID: item.id,
      mode,
      answers: cleanedAnswers,
      text: draft.noteDraft.trim(),
    };
  }
  return {
    itemID: item.id,
    mode,
    answers: {},
    text: composeDraft.trim(),
  };
}

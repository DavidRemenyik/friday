import { promptDotColor } from "../island/layout";
import {
  allowsAskFridayToggle,
  dropChatKindTitle,
  isPromptQuestion,
  type AppState,
  type IslandPromptItem,
  type PromptQuestion,
} from "../state/appState";
import { ISLAND_COLORS, ISLAND_PALETTE_DARK } from "../theme/tokens";
import {
  canSubmitPrompt,
  isQuestionAnswered,
  type PromptDraftState,
} from "./promptState";

export interface ComposerDerivedState {
  readonly hasQuestions: boolean;
  readonly isNoteStep: boolean;
  readonly isFinalStep: boolean;
  readonly activeQuestion: PromptQuestion | null;
  readonly activeQuestionAnswered: boolean;
  readonly promptAccent: string;
  readonly currentText: string;
  readonly placeholderText: string;
  readonly canSendChat: boolean;
  readonly promptSubmittable: boolean;
  readonly showsChatActionButtons: boolean;
}

export function deriveComposerState(
  state: AppState,
  activePrompt: IslandPromptItem | null,
  composeDraft: string,
  promptDraft: PromptDraftState,
): ComposerDerivedState {
  const hasQuestions =
    activePrompt !== null &&
    isPromptQuestion(activePrompt) &&
    activePrompt.questions.length > 0;
  const isNoteStep =
    activePrompt !== null &&
    hasQuestions &&
    promptDraft.stepIndex >= activePrompt.questions.length;
  const isFinalStep = !hasQuestions || isNoteStep;
  const activeQuestion =
    activePrompt !== null &&
    hasQuestions &&
    promptDraft.stepIndex >= 0 &&
    promptDraft.stepIndex < activePrompt.questions.length
      ? (activePrompt.questions[promptDraft.stepIndex] ?? null)
      : null;

  const activeQuestionAnswered = activeQuestion
    ? isQuestionAnswered(promptDraft, activeQuestion.id)
    : false;
  const promptAccent = activePrompt
    ? promptDotColor(activePrompt, ISLAND_PALETTE_DARK)
    : ISLAND_COLORS.accentSystem;

  const currentText = isNoteStep
    ? promptDraft.noteDraft
    : activeQuestion
      ? (promptDraft.answers[activeQuestion.id]?.text ?? "")
      : composeDraft;

  const placeholderText = activePrompt
    ? promptDraft.replyMode === "askFriday" && allowsAskFridayToggle(activePrompt)
      ? "Ask Friday about this…"
      : isNoteStep
        ? "Add an optional note…"
        : hasQuestions
          ? "Or type a custom answer…"
          : `Reply to ${activePrompt.agent}…`
    : state.projectPickerOpen
      ? "Search…"
      : state.chatReplying
        ? "Friday is replying…"
        : `Ask ${state.dropChatKind ? dropChatKindTitle(state.dropChatKind) : "Friday"}`;

  const canSendChat = composeDraft.trim().length > 0;
  const promptSubmittable = activePrompt
    ? canSubmitPrompt(promptDraft, activePrompt, composeDraft)
    : false;
  const showsChatActionButtons =
    activePrompt === null &&
    (state.projectPickerOpen || !canSendChat) &&
    !state.chatReplying;

  return {
    hasQuestions,
    isNoteStep,
    isFinalStep,
    activeQuestion,
    activeQuestionAnswered,
    promptAccent,
    currentText,
    placeholderText,
    canSendChat,
    promptSubmittable,
    showsChatActionButtons,
  };
}

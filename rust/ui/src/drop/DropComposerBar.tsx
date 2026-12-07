import { useEffect, useLayoutEffect, useRef, type KeyboardEvent } from "react";
import { AgentFace } from "../face/AgentFace";
import type { FaceInputs } from "../face/faceTypes";
import { FridayFace } from "../face/FridayFace";
import {
  allowsAskFridayToggle,
  getDropProject,
  getPromptAgentKey,
  isAgentPrompt,
  type AppState,
  type DropChatKind,
  type IslandPromptItem,
  type PromptReplyMode,
} from "../state/appState";
import { ISLAND_COLORS } from "../theme/tokens";
import { deriveComposerState } from "./composerDerived";
import {
  ComposerChatTools,
  ComposerTrailingControls,
} from "./DropComposerControls";
import { PromptModeStrip } from "./PromptModeStrip";
import type { PromptDraftState } from "./promptState";

export interface DropComposerBarProps {
  readonly state: AppState;
  readonly activePrompt: IslandPromptItem | null;
  readonly composeDraft: string;
  readonly promptDraft: PromptDraftState;
  readonly faceInputs: FaceInputs;
  readonly reduceMotion: boolean;
  readonly shouldFocusInput: boolean;
  readonly focusTick: number;
  readonly onChangeDraft: (value: string) => void;
  readonly onChangePromptText: (questionId: string | null, value: string) => void;
  readonly onChangePromptReplyMode: (mode: PromptReplyMode) => void;
  readonly onSendChat: (text: string) => void;
  readonly onPickFirstOrCreateProject: () => void;
  readonly onCloseProjectPicker: () => void;
  readonly onToggleProjectPicker: () => void;
  readonly onToggleChatKind: (kind: DropChatKind) => void;
  readonly onNewChat: () => void;
  readonly onOpenChatWindow: () => void;
  readonly onCloseCompose: () => void;
  readonly onPromptStepBack: () => void;
  readonly onPromptStepNext: () => void;
  readonly onPromptSubmit: () => void;
  readonly onMeasuredHeight: (height: number) => void;
}

export function DropComposerBar({
  state,
  activePrompt,
  composeDraft,
  promptDraft,
  faceInputs,
  reduceMotion,
  shouldFocusInput,
  focusTick,
  onChangeDraft,
  onChangePromptText,
  onChangePromptReplyMode,
  onSendChat,
  onPickFirstOrCreateProject,
  onCloseProjectPicker,
  onToggleProjectPicker,
  onToggleChatKind,
  onNewChat,
  onOpenChatWindow,
  onCloseCompose,
  onPromptStepBack,
  onPromptStepNext,
  onPromptSubmit,
  onMeasuredHeight,
}: DropComposerBarProps) {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const derived = deriveComposerState(state, activePrompt, composeDraft, promptDraft);
  const activeProject = getDropProject(state);

  useEffect(() => {
    if (!shouldFocusInput) return;
    const id = window.requestAnimationFrame(() => textareaRef.current?.focus());
    return () => window.cancelAnimationFrame(id);
  }, [shouldFocusInput, focusTick]);

  useLayoutEffect(() => {
    const ta = textareaRef.current;
    if (ta) {
      if (derived.currentText.length === 0) {
        ta.style.height = "33px";
      } else {
        ta.style.height = "auto";
        ta.style.height = `${Math.min(5 * 19 + 14, Math.max(33, ta.scrollHeight))}px`;
      }
    }
    const el = containerRef.current;
    if (el) onMeasuredHeight(Math.ceil(el.getBoundingClientRect().height));
  }, [derived.currentText, activePrompt, state.projectPickerOpen, onMeasuredHeight]);

  useEffect(() => {
    const el = containerRef.current;
    if (!el) return;
    const observer = new ResizeObserver(() => {
      onMeasuredHeight(Math.ceil(el.getBoundingClientRect().height));
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, [onMeasuredHeight]);

  const handleTextChange = (value: string) => {
    if (derived.isNoteStep) onChangePromptText(null, value);
    else if (derived.activeQuestion) onChangePromptText(derived.activeQuestion.id, value);
    else onChangeDraft(value);
  };

  const submitChatDraft = () => {
    if (state.projectPickerOpen) {
      onPickFirstOrCreateProject();
      return;
    }
    const trimmed = composeDraft.trim();
    if (!trimmed) return;
    onChangeDraft("");
    onSendChat(trimmed);
  };

  const handleKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault();
      if (activePrompt !== null) {
        if (!derived.isFinalStep) onPromptStepNext();
        else if (derived.promptSubmittable) onPromptSubmit();
      } else {
        submitChatDraft();
      }
      return;
    }
    if (event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      if (state.projectPickerOpen) onCloseProjectPicker();
      else onCloseCompose();
    }
  };

  return (
    <div ref={containerRef} className="drop-composer">
      <div className="drop-composer-row">
        <div className="drop-composer-face">
          {activePrompt && isAgentPrompt(activePrompt) ? (
            <AgentFace
              agentKey={getPromptAgentKey(activePrompt)}
              avoidingFridayColor={state.face.color}
              inputs={faceInputs}
              width={28}
              height={28}
              reduceMotion={reduceMotion}
            />
          ) : (
            <FridayFace
              inputs={faceInputs}
              width={28}
              height={28}
              avatar={state.face.avatar}
              color={state.face.color}
              mood={state.face.mood}
              reduceMotion={reduceMotion}
            />
          )}
        </div>

        <div className="drop-composer-input-wrap">
          {derived.currentText.length === 0 ? (
            <span className="drop-composer-placeholder" aria-hidden="true">
              {derived.placeholderText}
            </span>
          ) : null}
          <textarea
            ref={textareaRef}
            rows={1}
            value={derived.currentText}
            aria-label={derived.placeholderText}
            className="drop-composer-input"
            style={{
              caretColor:
                activePrompt === null
                  ? ISLAND_COLORS.accentSystem
                  : derived.promptAccent,
            }}
            onChange={(e) => handleTextChange(e.target.value)}
            onKeyDown={handleKeyDown}
          />
        </div>

        {derived.showsChatActionButtons ? (
          <ComposerChatTools
            hasChat={state.chat.length > 0}
            projectPickerOpen={state.projectPickerOpen}
            activeProject={activeProject}
            dropChatKind={state.dropChatKind}
            onNewChat={onNewChat}
            onToggleProjectPicker={() => {
              onToggleProjectPicker();
              window.requestAnimationFrame(() => textareaRef.current?.focus());
            }}
            onToggleChatKind={onToggleChatKind}
            onOpenChatWindow={onOpenChatWindow}
          />
        ) : null}

        <div className="drop-composer-trailing-wrap">
          <ComposerTrailingControls
            activePrompt={activePrompt}
            hasQuestions={derived.hasQuestions}
            promptStepIndex={promptDraft.stepIndex}
            isFinalStep={derived.isFinalStep}
            activeQuestionAnswered={derived.activeQuestionAnswered}
            promptReplyMode={promptDraft.replyMode}
            promptAccent={derived.promptAccent}
            canSendChat={derived.canSendChat}
            canSubmitPrompt={derived.promptSubmittable}
            onSendChat={submitChatDraft}
            onPromptStepBack={onPromptStepBack}
            onPromptStepNext={onPromptStepNext}
            onPromptSubmit={onPromptSubmit}
          />
        </div>
      </div>

      {activePrompt && allowsAskFridayToggle(activePrompt) ? (
        <PromptModeStrip
          agentName={activePrompt.agent}
          replyMode={promptDraft.replyMode}
          onChangeMode={onChangePromptReplyMode}
        />
      ) : null}
    </div>
  );
}

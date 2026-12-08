import { DropIcon, type DropIconKind } from "../island/DropIcon";
import {
  allowsAskFridayToggle,
  DROP_CHAT_KINDS,
  dropChatKindTitle,
  type DropChatKind,
  type DropProject,
  type IslandPromptItem,
  type PromptReplyMode,
} from "../state/appState";
import { ISLAND_COLORS } from "../theme/tokens";
import { DropProjectIcon } from "./DropProjectIcon";

export interface ComposerChatToolsProps {
  readonly hasChat: boolean;
  readonly projectPickerOpen: boolean;
  readonly activeProject: DropProject | null;
  readonly dropChatKind: DropChatKind | null;
  readonly onNewChat: () => void;
  readonly onToggleProjectPicker: () => void;
  readonly onToggleChatKind: (kind: DropChatKind) => void;
  readonly onOpenChatWindow: () => void;
}

function ComposerIconButton({
  kind,
  label,
  onClick,
}: {
  readonly kind: DropIconKind;
  readonly label: string;
  readonly onClick: () => void;
}) {
  return (
    <button
      type="button"
      className="drop-composer-tool-btn"
      aria-label={label}
      title={label}
      onClick={onClick}
    >
      <DropIcon kind={kind} size={13} lineWidth={1.65} />
    </button>
  );
}

export function ComposerChatTools({
  hasChat,
  projectPickerOpen,
  activeProject,
  dropChatKind,
  onNewChat,
  onToggleProjectPicker,
  onToggleChatKind,
  onOpenChatWindow,
}: ComposerChatToolsProps) {
  const projectLabel = activeProject
    ? `Project: ${activeProject.title}`
    : "Pick a project";

  const projectButton = (
    <button
      type="button"
      className={
        projectPickerOpen
          ? "drop-composer-tool-btn drop-composer-tool-btn--active"
          : "drop-composer-tool-btn"
      }
      aria-label={projectLabel}
      aria-expanded={projectPickerOpen}
      title={projectLabel}
      onClick={onToggleProjectPicker}
    >
      <DropProjectIcon project={activeProject} size={14} />
    </button>
  );

  if (projectPickerOpen) {
    return <div className="drop-composer-tools">{projectButton}</div>;
  }

  return (
    <div className="drop-composer-tools">
      {hasChat ? (
        <ComposerIconButton kind="newChat" label="New chat" onClick={onNewChat} />
      ) : null}
      {projectButton}
      <div className="drop-kind-toggle" role="group" aria-label="Reply target">
        {DROP_CHAT_KINDS.map((kind) => {
          const selected = dropChatKind === kind;
          return (
            <button
              key={kind}
              type="button"
              className={
                selected
                  ? "drop-kind-pill drop-kind-pill--selected"
                  : "drop-kind-pill"
              }
              aria-pressed={selected}
              onClick={() => onToggleChatKind(kind)}
            >
              {dropChatKindTitle(kind)}
            </button>
          );
        })}
      </div>
      <ComposerIconButton
        kind="expand"
        label="Open Friday Agents Chat"
        onClick={onOpenChatWindow}
      />
    </div>
  );
}

export interface ComposerTrailingControlsProps {
  readonly activePrompt: IslandPromptItem | null;
  readonly hasQuestions: boolean;
  readonly promptStepIndex: number;
  readonly isFinalStep: boolean;
  readonly activeQuestionAnswered: boolean;
  readonly promptReplyMode: PromptReplyMode;
  readonly promptAccent: string;
  readonly canSendChat: boolean;
  readonly canSubmitPrompt: boolean;
  readonly onSendChat: () => void;
  readonly onPromptStepBack: () => void;
  readonly onPromptStepNext: () => void;
  readonly onPromptSubmit: () => void;
}

export function ComposerTrailingControls({
  activePrompt,
  hasQuestions,
  promptStepIndex,
  isFinalStep,
  activeQuestionAnswered,
  promptReplyMode,
  promptAccent,
  canSendChat,
  canSubmitPrompt,
  onSendChat,
  onPromptStepBack,
  onPromptStepNext,
  onPromptSubmit,
}: ComposerTrailingControlsProps) {
  if (!activePrompt) {
    return (
      <button
        type="button"
        className={canSendChat ? "drop-send-btn drop-send-btn--ready" : "drop-send-btn"}
        disabled={!canSendChat}
        aria-label="Send"
        title="Send"
        onClick={onSendChat}
      >
        <DropIcon kind="sendArrow" size={14} lineWidth={2.0} />
      </button>
    );
  }

  return (
    <div className="drop-composer-trailing">
      {hasQuestions && promptStepIndex > 0 ? (
        <button
          type="button"
          className="drop-step-back-btn"
          aria-label="Back"
          title="Back"
          onClick={onPromptStepBack}
        >
          <DropIcon kind="chevronLeft" size={11} lineWidth={1.8} />
        </button>
      ) : null}

      {!isFinalStep ? (
        <button
          type="button"
          className="drop-step-next-btn"
          style={{
            backgroundColor: activeQuestionAnswered
              ? promptAccent
              : ISLAND_COLORS.surfaceButton,
            color: activeQuestionAnswered
              ? "#000000"
              : "rgba(255, 255, 255, 0.92)",
          }}
          aria-label="Next"
          title="Next"
          onClick={onPromptStepNext}
        >
          <span>
            {promptStepIndex === activePrompt.questions.length - 1 ? "Review" : "Next"}
          </span>
          <DropIcon kind="arrowRight" size={10.5} lineWidth={2.0} />
        </button>
      ) : promptReplyMode === "askFriday" && allowsAskFridayToggle(activePrompt) ? (
        <button
          type="button"
          className="drop-ask-friday-btn"
          aria-label="Ask Friday"
          title="Ask Friday"
          onClick={onPromptSubmit}
        >
          <span>Ask Friday</span>
          <DropIcon kind="sendArrow" size={11} lineWidth={2.0} />
        </button>
      ) : hasQuestions ? (
        <button
          type="button"
          className={
            canSubmitPrompt
              ? "drop-prompt-send-btn drop-prompt-send-btn--ready"
              : "drop-prompt-send-btn"
          }
          style={
            canSubmitPrompt
              ? {
                  backgroundColor: promptAccent,
                  color: ISLAND_COLORS.composerSendReadyInk,
                }
              : undefined
          }
          disabled={!canSubmitPrompt}
          aria-label="Send"
          title="Send"
          onClick={onPromptSubmit}
        >
          <span>Send</span>
          <DropIcon kind="sendArrow" size={11} lineWidth={2.0} />
        </button>
      ) : (
        <button
          type="button"
          className={canSubmitPrompt ? "drop-send-btn drop-send-btn--ready" : "drop-send-btn"}
          disabled={!canSubmitPrompt}
          aria-label="Send"
          title="Send"
          onClick={onPromptSubmit}
        >
          <DropIcon kind="sendArrow" size={14} lineWidth={2.0} />
        </button>
      )}
    </div>
  );
}

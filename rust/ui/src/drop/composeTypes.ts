import type {
  AppState,
  IslandPromptItem,
  PromptQuestion,
  PromptReplyMode,
  PromptSubmission,
} from "../state/appState";
import type { IslandInboundCommand } from "../state/outbound";
import type { PromptDraftState } from "./promptState";

export interface UseDropComposeOptions {
  readonly state: AppState;
  readonly forcedCompose: boolean;
  readonly forcedComposeForPrompt: boolean;
  readonly initialDraft: string;
  readonly reduceMotion: boolean;
  readonly inboundCommand: IslandInboundCommand | null;
  readonly clearInboundCommand: () => void;
  readonly onResetComposerOpen: () => void;
  readonly onNewChat: () => void;
  readonly now?: () => number;
  readonly onSetProjectPickerOpen: (open: boolean) => void;
  readonly onPickProject: (path: string) => void;
  readonly onCreateProject: (name: string) => void;
  readonly onRefreshProjects: () => void;
  readonly onSubmitPrompt: (submission: PromptSubmission) => void;
  readonly onDismissPrompt: (id: string) => void;
  readonly onMarkPromptInteracted: (id: string) => void;
  readonly onLeavePromptUnread: (id: string) => void;
}

export interface DropComposeController {
  readonly isComposing: boolean;
  readonly composeShowsPrompt: boolean;
  readonly composeContentShown: boolean;
  readonly bubblesVisible: boolean;
  readonly bubblesExiting: boolean;
  readonly composeDraft: string;
  readonly shouldFocusInput: boolean;
  readonly focusTick: number;
  readonly measuredComposerHeight: number;
  readonly activePrompt: IslandPromptItem | null;
  readonly activePromptIndex: number;
  readonly promptCount: number;
  readonly promptDraft: PromptDraftState;
  readonly openCompose: (opts?: {
    readonly focus?: boolean;
    readonly forPrompt?: boolean;
    readonly promptId?: string | null;
    readonly draft?: string;
  }) => void;
  readonly closeCompose: (dismissViewedFinished?: boolean) => void;
  readonly setComposeDraft: (text: string) => void;
  readonly setMeasuredComposerHeight: (height: number) => void;
  readonly selectPromptIndex: (index: number) => void;
  readonly selectPromptStep: (step: number) => void;
  readonly stepPromptBack: () => void;
  readonly stepPromptNext: () => void;
  readonly togglePromptOptionAt: (
    question: PromptQuestion,
    label: string,
    index: number,
  ) => void;
  readonly highlightPromptOption: (index: number) => void;
  readonly changePromptText: (questionId: string | null, value: string) => void;
  readonly changePromptReplyMode: (mode: PromptReplyMode) => void;
  readonly submitActivePrompt: () => void;
  readonly dismissPromptById: (id: string) => void;
  readonly dismissAllPrompts: () => void;
  readonly leavePromptUnreadById: (id: string) => void;
  readonly focusPromptInput: () => void;
  readonly toggleProjectPicker: () => void;
  readonly closeProjectPicker: () => void;
  readonly pickFirstOrCreateProject: () => void;
}

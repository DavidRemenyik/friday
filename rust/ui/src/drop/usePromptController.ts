import { useCallback, useMemo, useState } from "react";
import {
  isAgentPrompt,
  isPromptQuestion,
  type IslandPromptItem,
  type PromptQuestion,
  type PromptReplyMode,
  type PromptSubmission,
} from "../state/appState";
import {
  buildPromptSubmission,
  canSubmitPrompt,
  createPromptDraftState,
  setPromptQuestionText,
  togglePromptOption,
  type PromptDraftState,
} from "./promptState";

export interface UsePromptControllerOptions {
  readonly allPrompts: readonly IslandPromptItem[];
  readonly composeShowsPrompt: boolean;
  readonly initialActiveId: string | null;
  readonly composeDraft: string;
  readonly setComposeDraft: (text: string) => void;
  readonly isComposing: boolean;
  readonly forcedCompose: boolean;
  readonly onSubmitPrompt: (submission: PromptSubmission) => void;
  readonly onDismissPrompt: (id: string) => void;
  readonly onMarkPromptInteracted: (id: string) => void;
  readonly onLeavePromptUnread: (id: string) => void;
  readonly onCloseCompose: (dismissViewedFinished?: boolean) => void;
}

export function usePromptController(options: UsePromptControllerOptions) {
  const {
    allPrompts,
    composeShowsPrompt,
    initialActiveId,
    composeDraft,
    setComposeDraft,
    isComposing,
    forcedCompose,
    onSubmitPrompt,
    onDismissPrompt,
    onMarkPromptInteracted,
    onLeavePromptUnread,
    onCloseCompose,
  } = options;

  const [selectedPromptIndex, setSelectedPromptIndex] = useState(0);
  const [activePromptId, setActivePromptId] = useState<string | null>(initialActiveId);
  const [promptDraft, setPromptDraft] = useState<PromptDraftState>(() =>
    createPromptDraftState(initialActiveId),
  );

  const activePromptIndex = useMemo(() => {
    if (allPrompts.length === 0) return 0;
    if (activePromptId) {
      const idx = allPrompts.findIndex((p) => p.id === activePromptId);
      if (idx >= 0) return idx;
    }
    return Math.min(Math.max(0, selectedPromptIndex), allPrompts.length - 1);
  }, [allPrompts, activePromptId, selectedPromptIndex]);

  const activePrompt = useMemo(() => {
    if (!composeShowsPrompt || allPrompts.length === 0) return null;
    return allPrompts[activePromptIndex] ?? null;
  }, [composeShowsPrompt, allPrompts, activePromptIndex]);

  const activatePrompt = useCallback(
    (promptId?: string | null) => {
      if (allPrompts.length === 0) return;
      const idx = promptId
        ? Math.max(0, allPrompts.findIndex((p) => p.id === promptId))
        : Math.min(Math.max(0, selectedPromptIndex), allPrompts.length - 1);
      const item = allPrompts[idx];
      if (!item) return;
      setSelectedPromptIndex(idx);
      setActivePromptId(item.id);
      onMarkPromptInteracted(item.id);
      if (promptDraft.promptId !== item.id) {
        setPromptDraft(createPromptDraftState(item.id));
        setComposeDraft("");
      }
    },
    [allPrompts, selectedPromptIndex, onMarkPromptInteracted, promptDraft.promptId, setComposeDraft],
  );

  const selectPromptIndex = useCallback(
    (index: number) => {
      if (allPrompts.length === 0) return;
      const clamped = Math.min(Math.max(0, index), allPrompts.length - 1);
      const item = allPrompts[clamped];
      if (!item) return;
      setSelectedPromptIndex(clamped);
      setActivePromptId(item.id);
      setPromptDraft(createPromptDraftState(item.id));
      setComposeDraft("");
      onMarkPromptInteracted(item.id);
    },
    [allPrompts, onMarkPromptInteracted, setComposeDraft],
  );

  const selectPromptStep = useCallback((step: number) => {
    setPromptDraft((prev) => ({
      ...prev,
      stepIndex: Math.max(0, step),
      highlightedOption: 0,
      keyboardNavigating: false,
    }));
  }, []);

  const stepPromptBack = useCallback(() => {
    setPromptDraft((prev) =>
      prev.stepIndex > 0
        ? { ...prev, stepIndex: prev.stepIndex - 1, highlightedOption: 0, keyboardNavigating: false }
        : prev,
    );
  }, []);

  const stepPromptNext = useCallback(() => {
    if (!activePrompt || !isPromptQuestion(activePrompt)) return;
    const maxStep = activePrompt.questions.length;
    setPromptDraft((prev) =>
      prev.stepIndex < maxStep
        ? { ...prev, stepIndex: prev.stepIndex + 1, highlightedOption: 0, keyboardNavigating: false }
        : prev,
    );
  }, [activePrompt]);

  const togglePromptOptionAt = useCallback(
    (question: PromptQuestion, label: string, index: number) => {
      setPromptDraft((prev) => ({
        ...togglePromptOption(prev, question, label),
        highlightedOption: index,
        keyboardNavigating: false,
      }));
    },
    [],
  );

  const highlightPromptOption = useCallback((index: number) => {
    setPromptDraft((prev) => ({ ...prev, highlightedOption: index, keyboardNavigating: false }));
  }, []);

  const moveHighlight = useCallback((index: number) => {
    setPromptDraft((prev) => ({ ...prev, highlightedOption: index, keyboardNavigating: true }));
  }, []);

  const changePromptText = useCallback((questionId: string | null, value: string) => {
    setPromptDraft((prev) =>
      questionId === null ? { ...prev, noteDraft: value } : setPromptQuestionText(prev, questionId, value),
    );
  }, []);

  const changePromptReplyMode = useCallback((mode: PromptReplyMode) => {
    setPromptDraft((prev) => (prev.replyMode === mode ? prev : { ...prev, replyMode: mode }));
  }, []);

  const submitActivePrompt = useCallback(() => {
    if (!activePrompt || !canSubmitPrompt(promptDraft, activePrompt, composeDraft)) return;
    const submission = buildPromptSubmission(promptDraft, activePrompt, composeDraft);
    setPromptDraft(createPromptDraftState(null));
    setComposeDraft("");
    onSubmitPrompt(submission);
    if (isAgentPrompt(activePrompt) && isComposing && !forcedCompose) {
      onCloseCompose(false);
    }
  }, [activePrompt, promptDraft, composeDraft, setComposeDraft, onSubmitPrompt, isComposing, forcedCompose, onCloseCompose]);

  const dismissPromptById = useCallback(
    (id: string) => {
      const wasActive = activePrompt?.id === id;
      onDismissPrompt(id);
      if (wasActive && isComposing && !forcedCompose) onCloseCompose(false);
    },
    [activePrompt, onDismissPrompt, isComposing, forcedCompose, onCloseCompose],
  );

  const dismissAllPrompts = useCallback(() => {
    if (allPrompts.length === 0) return;
    const ids = allPrompts.map((p) => p.id);
    setPromptDraft(createPromptDraftState(null));
    setComposeDraft("");
    for (const id of ids) {
      onDismissPrompt(id);
    }
    if (isComposing && !forcedCompose) onCloseCompose(false);
  }, [allPrompts, setComposeDraft, onDismissPrompt, isComposing, forcedCompose, onCloseCompose]);

  const leavePromptUnreadById = useCallback(
    (id: string) => {
      onLeavePromptUnread(id);
      onCloseCompose(false);
    },
    [onLeavePromptUnread, onCloseCompose],
  );

  return {
    selectedPromptIndex,
    setSelectedPromptIndex,
    activePromptId,
    setActivePromptId,
    activePrompt,
    activePromptIndex,
    promptDraft,
    activatePrompt,
    selectPromptIndex,
    selectPromptStep,
    stepPromptBack,
    stepPromptNext,
    togglePromptOptionAt,
    highlightPromptOption,
    moveHighlight,
    changePromptText,
    changePromptReplyMode,
    submitActivePrompt,
    dismissPromptById,
    dismissAllPrompts,
    leavePromptUnreadById,
  };
}

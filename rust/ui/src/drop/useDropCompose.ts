import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { allowsAskFridayToggle, getAllPrompts, projectMatches } from "../state/appState";
import { emitOutbound } from "../state/outbound";
import { ISLAND_MOTION, ISLAND_SIZE } from "../theme/tokens";
import type {
  DropComposeController,
  UseDropComposeOptions,
} from "./composeTypes";
import { usePromptController } from "./usePromptController";
import { usePromptKeyboard } from "./usePromptKeyboard";

export type {
  DropComposeController,
  UseDropComposeOptions,
} from "./composeTypes";

export const FRESH_CHAT_AFTER_MS = 60_000;

export function shouldStartFreshDropChat(params: {
  readonly isComposing: boolean;
  readonly closedAtMs: number | null;
  readonly nowMs: number;
  readonly hasChat: boolean;
  readonly chatReplying: boolean;
  readonly hasFridayPrompts: boolean;
}): boolean {
  if (params.isComposing || params.closedAtMs === null) return false;
  return (
    params.nowMs - params.closedAtMs > FRESH_CHAT_AFTER_MS &&
    params.hasChat &&
    !params.chatReplying &&
    !params.hasFridayPrompts
  );
}

export function useDropCompose(options: UseDropComposeOptions): DropComposeController {
  const {
    state,
    forcedCompose,
    forcedComposeForPrompt,
    initialDraft,
    reduceMotion,
    inboundCommand,
    clearInboundCommand,
    onResetComposerOpen,
    onNewChat,
    now = Date.now,
    onSetProjectPickerOpen,
    onPickProject,
    onCreateProject,
    onRefreshProjects,
    onSubmitPrompt,
    onDismissPrompt,
    onMarkPromptInteracted,
    onLeavePromptUnread,
  } = options;

  const allPrompts = useMemo(() => getAllPrompts(state), [state]);
  const [isComposing, setIsComposing] = useState(forcedCompose);
  const [composeShowsPrompt, setComposeShowsPrompt] = useState(
    forcedCompose && forcedComposeForPrompt && allPrompts.length > 0,
  );
  const [composeContentShown, setComposeContentShown] = useState(forcedCompose);
  const [bubblesVisible, setBubblesVisible] = useState(forcedCompose);
  const [bubblesExiting, setBubblesExiting] = useState(false);
  const [composeDraft, setComposeDraft] = useState(initialDraft);
  const [shouldFocusInput, setShouldFocusInput] = useState(false);
  const [focusTick, setFocusTick] = useState(0);
  const [measuredComposerHeight, setMeasuredHeightRaw] = useState<number>(() => {
    const first = forcedCompose && forcedComposeForPrompt ? allPrompts[0] : null;
    return first && allowsAskFridayToggle(first) ? 73.5 : ISLAND_SIZE.composerMinHeight;
  });

  const revealTimer = useRef<number | null>(null);
  const shrinkTimer = useRef<number | null>(null);
  const composeClosedAtRef = useRef<number | null>(null);
  const closeRef = useRef<(dismissViewedFinished?: boolean) => void>(() => {});

  const clearTimers = useCallback(() => {
    if (revealTimer.current !== null) {
      window.clearTimeout(revealTimer.current);
      revealTimer.current = null;
    }
    if (shrinkTimer.current !== null) {
      window.clearTimeout(shrinkTimer.current);
      shrinkTimer.current = null;
    }
  }, []);

  useEffect(() => clearTimers, [clearTimers]);

  const prompts = usePromptController({
    allPrompts,
    composeShowsPrompt,
    initialActiveId:
      forcedCompose && forcedComposeForPrompt ? (allPrompts[0]?.id ?? null) : null,
    composeDraft,
    setComposeDraft,
    isComposing,
    forcedCompose,
    onSubmitPrompt,
    onDismissPrompt,
    onMarkPromptInteracted,
    onLeavePromptUnread,
    onCloseCompose: (dismiss) => closeRef.current(dismiss),
  });

  const closeCompose = useCallback(
    (dismissViewedFinished = false) => {
      if (!isComposing || forcedCompose) return;
      composeClosedAtRef.current = now();
      clearTimers();
      const viewedFinishedId =
        dismissViewedFinished &&
        composeShowsPrompt &&
        prompts.activePrompt?.kind === "agentFinished"
          ? prompts.activePrompt.id
          : null;

      setComposeContentShown(false);
      setBubblesExiting(true);
      setBubblesVisible(false);
      setIsComposing(false);
      prompts.setActivePromptId(null);
      setShouldFocusInput(false);

      if (viewedFinishedId) onDismissPrompt(viewedFinishedId);
      emitOutbound({ event: "drop-chat-closed", payload: { dismissViewedFinished } });

      shrinkTimer.current = window.setTimeout(() => {
        shrinkTimer.current = null;
        setBubblesExiting(false);
        setComposeShowsPrompt(false);
      }, reduceMotion ? 240 : 480);
    },
    [isComposing, forcedCompose, now, clearTimers, composeShowsPrompt, prompts, onDismissPrompt, reduceMotion],
  );
  closeRef.current = closeCompose;

  const setMeasuredComposerHeight = useCallback((height: number) => {
    const rounded = Math.round(height * 2) / 2;
    const clamped = Math.max(ISLAND_SIZE.composerMinHeight, Math.min(168, rounded));
    setMeasuredHeightRaw((prev) => (Math.abs(prev - clamped) > 0.4 ? clamped : prev));
  }, []);

  const openCompose = useCallback(
    (opts?: {
      readonly focus?: boolean;
      readonly forPrompt?: boolean;
      readonly promptId?: string | null;
      readonly draft?: string;
    }) => {
      clearTimers();
      const focus = opts?.focus ?? true;
      const showPrompt = Boolean(opts?.forPrompt) && allPrompts.length > 0;
      if (showPrompt) prompts.activatePrompt(opts?.promptId);
      else {
        prompts.setActivePromptId(null);
        const hasFridayPrompts = allPrompts.some((p) => p.kind === "fridayQuestion");
        if (
          shouldStartFreshDropChat({
            isComposing,
            closedAtMs: composeClosedAtRef.current,
            nowMs: now(),
            hasChat: state.chat.length > 0,
            chatReplying: state.chatReplying,
            hasFridayPrompts,
          })
        ) {
          onNewChat();
        }
        onResetComposerOpen();
        if (opts?.draft !== undefined) setComposeDraft(opts.draft);
      }

      setComposeShowsPrompt(showPrompt);
      setBubblesExiting(false);
      setShouldFocusInput(focus);
      setIsComposing(true);
      if (focus) setFocusTick((t) => t + 1);

      if (reduceMotion) {
        setComposeContentShown(true);
        setBubblesVisible(true);
      } else {
        setComposeContentShown(false);
        setBubblesVisible(false);
        revealTimer.current = window.setTimeout(() => {
          revealTimer.current = null;
          setComposeContentShown(true);
          setBubblesVisible(true);
        }, ISLAND_MOTION.contentRevealDelayMs);
      }
    },
    [
      clearTimers,
      allPrompts,
      prompts,
      isComposing,
      now,
      state.chat.length,
      state.chatReplying,
      onNewChat,
      onResetComposerOpen,
      reduceMotion,
    ],
  );

  useEffect(() => {
    if (!inboundCommand) return;
    if (inboundCommand.type === "openCompose") {
      openCompose({
        focus: inboundCommand.focus ?? true,
        forPrompt: inboundCommand.forPrompt ?? false,
        promptId: inboundCommand.promptId ?? null,
        draft: inboundCommand.draft,
      });
    } else if (inboundCommand.type === "closeCompose") {
      closeCompose(inboundCommand.dismissViewedFinished ?? false);
    } else if (inboundCommand.type === "openPrompt") {
      openCompose({
        focus: inboundCommand.focus ?? true,
        forPrompt: true,
        promptId: inboundCommand.promptId,
      });
    }
    clearInboundCommand();
  }, [inboundCommand, openCompose, closeCompose, clearInboundCommand]);

  useEffect(() => {
    if (allPrompts.length === 0) {
      prompts.setSelectedPromptIndex(0);
      prompts.setActivePromptId(null);
      if (isComposing && composeShowsPrompt && !forcedCompose) closeCompose(false);
      else if (composeShowsPrompt) setComposeShowsPrompt(false);
      return;
    }
    if (prompts.selectedPromptIndex >= allPrompts.length) {
      prompts.setSelectedPromptIndex(allPrompts.length - 1);
    }
    if (
      composeShowsPrompt &&
      prompts.activePromptId &&
      !allPrompts.some((p) => p.id === prompts.activePromptId)
    ) {
      prompts.setActivePromptId(null);
      if (isComposing && !forcedCompose) closeCompose(false);
    }
  }, [allPrompts, prompts, composeShowsPrompt, isComposing, forcedCompose, closeCompose]);

  const focusPromptInput = useCallback(() => {
    setShouldFocusInput(true);
    setFocusTick((t) => t + 1);
  }, []);

  const closeProjectPicker = useCallback(() => {
    setComposeDraft("");
    onSetProjectPickerOpen(false);
  }, [onSetProjectPickerOpen]);

  const toggleProjectPicker = useCallback(() => {
    if (state.projectPickerOpen) closeProjectPicker();
    else {
      setComposeDraft("");
      onRefreshProjects();
      onSetProjectPickerOpen(true);
    }
  }, [state.projectPickerOpen, closeProjectPicker, onRefreshProjects, onSetProjectPickerOpen]);

  const pickFirstOrCreateProject = useCallback(() => {
    const query = composeDraft.trim();
    const first = projectMatches(state.projects, query)[0];
    if (first) {
      setComposeDraft("");
      onPickProject(first.path);
    } else if (query.length > 0) {
      setComposeDraft("");
      onCreateProject(query);
    }
  }, [composeDraft, state.projects, onPickProject, onCreateProject]);

  usePromptKeyboard({
    projectPickerOpen: state.projectPickerOpen,
    isComposing,
    forcedCompose,
    composeShowsPrompt,
    activePrompt: prompts.activePrompt,
    promptDraft: prompts.promptDraft,
    composeDraft,
    onCloseProjectPicker: closeProjectPicker,
    onCloseCompose: () => closeCompose(false),
    onMoveHighlight: prompts.moveHighlight,
    onStepBack: prompts.stepPromptBack,
    onStepNext: prompts.stepPromptNext,
    onToggleOption: prompts.togglePromptOptionAt,
    onSubmit: prompts.submitActivePrompt,
  });

  return {
    isComposing, composeShowsPrompt, composeContentShown, bubblesVisible, bubblesExiting,
    composeDraft, shouldFocusInput, focusTick, measuredComposerHeight,
    activePrompt: prompts.activePrompt, activePromptIndex: prompts.activePromptIndex,
    promptCount: allPrompts.length, promptDraft: prompts.promptDraft,
    openCompose, closeCompose, setComposeDraft, setMeasuredComposerHeight,
    selectPromptIndex: prompts.selectPromptIndex, selectPromptStep: prompts.selectPromptStep,
    stepPromptBack: prompts.stepPromptBack, stepPromptNext: prompts.stepPromptNext,
    togglePromptOptionAt: prompts.togglePromptOptionAt,
    highlightPromptOption: prompts.highlightPromptOption,
    changePromptText: prompts.changePromptText,
    changePromptReplyMode: prompts.changePromptReplyMode,
    submitActivePrompt: prompts.submitActivePrompt,
    dismissPromptById: prompts.dismissPromptById,
    dismissAllPrompts: prompts.dismissAllPrompts,
    leavePromptUnreadById: prompts.leavePromptUnreadById,
    focusPromptInput, toggleProjectPicker, closeProjectPicker, pickFirstOrCreateProject,
  };
}

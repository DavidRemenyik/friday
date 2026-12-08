import { useEffect, useMemo, useRef } from "react";
import { buildDropBubbleItems } from "../drop/dropSizing";
import { useDropCompose } from "../drop/useDropCompose";
import type { DropAction, DropChatKind } from "../state/appState";
import { emitOutbound } from "../state/outbound";
import { useAppState } from "../state/useAppState";
import { ISLAND_PALETTE_DARK } from "../theme/tokens";
import { DropTooltipBadge, labelForAction } from "./DropIcon";
import { DropShape } from "./DropShape";
import { IslandDropContent } from "./IslandDropContent";
import { IslandOverlayStack } from "./IslandOverlayStack";
import {
  buildIslandFaceInputs,
  computeHoverTooltipX,
  deriveLiveStatusText,
  selectIslandSpring,
} from "./islandViewModel";
import { buildDockedDropPaths, resolveIslandLayout } from "./layout";
import { useHitRects } from "./useHitRects";
import { useIslandInteraction } from "./useIslandInteraction";
import { useReducedMotion } from "./useReducedMotion";
import { useSpringSize } from "./useSpringSize";

const DEFAULT_WINDOW_WIDTH = 720;
const DEFAULT_WINDOW_HEIGHT = 420;

export function Island() {
  const app = useAppState();
  const { state } = app;
  const reduceMotion = useReducedMotion();

  const compose = useDropCompose({
    state,
    forcedCompose: app.forcedCompose,
    forcedComposeForPrompt: app.forcedComposeForPrompt,
    initialDraft: app.initialDraft,
    reduceMotion,
    inboundCommand: app.inboundCommand,
    clearInboundCommand: app.clearInboundCommand,
    onResetComposerOpen: app.resetComposerStateOnOpen,
    onNewChat: app.newChat,
    onSetProjectPickerOpen: app.setProjectPickerOpen,
    onPickProject: app.pickProject,
    onCreateProject: app.createProject,
    onRefreshProjects: app.refreshProjects,
    onSubmitPrompt: app.submitPrompt,
    onDismissPrompt: app.dismissPrompt,
    onMarkPromptInteracted: app.markPromptInteracted,
    onLeavePromptUnread: app.leavePromptUnread,
  });

  const interaction = useIslandInteraction({
    state,
    forcedHover: app.forcedHover,
    forcedHoverAction: app.forcedHoverAction,
    forceBriefError: app.forceBriefError,
    isComposing: compose.isComposing,
    reduceMotion,
  });

  const stageRef = useRef<HTMLElement | null>(null);
  const windowWidth =
    typeof window !== "undefined" && window.innerWidth > 0 ? window.innerWidth : DEFAULT_WINDOW_WIDTH;
  const windowHeight =
    typeof window !== "undefined" && window.innerHeight > 0 ? window.innerHeight : DEFAULT_WINDOW_HEIGHT;

  const layout = useMemo(
    () =>
      resolveIslandLayout(
        state,
        {
          isHovered: interaction.isHovered, isPointerOver: interaction.isPointerOver,
          isComposing: compose.isComposing, activeComposePrompt: compose.activePrompt,
          measuredComposerHeight: compose.measuredComposerHeight,
          showsBriefError: interaction.showsBriefError, windowWidth, windowHeight,
        },
        ISLAND_PALETTE_DARK,
      ),
    [
      state, interaction.isHovered, interaction.isPointerOver, compose.isComposing,
      compose.activePrompt, compose.measuredComposerHeight, interaction.showsBriefError,
      windowWidth, windowHeight,
    ],
  );

  const springSpec = selectIslandSpring({
    reduceMotion,
    isComposing: compose.isComposing,
    isHovered: interaction.isHovered,
    lastWasClose: interaction.lastWasClose,
    bubblesExiting: compose.bubblesExiting,
  });

  const bubbleItems = useMemo(
    () => buildDropBubbleItems(state.chat, state.nudge),
    [state.chat, state.nudge],
  );
  const isNudgeOnly = !compose.isComposing && !compose.bubblesExiting;
  const showsBubbleStack = compose.isComposing || compose.bubblesExiting
    ? state.projectPickerOpen ||
      compose.activePrompt !== null ||
      bubbleItems.length > 0 ||
      state.chatReplying
    : layout.canvasMode === "nudge" &&
      state.nudge.trim().length > 0 &&
      !interaction.isHovered;

  const reportHitRects = useHitRects(stageRef, layout.tucked);
  const animatedSize = useSpringSize(
    layout.dropWidth,
    layout.dropHeight,
    springSpec,
    reduceMotion,
    reportHitRects,
  );

  useEffect(() => {
    reportHitRects();
  }, [
    layout.canvasMode, layout.dropWidth, layout.dropHeight, layout.tucked,
    showsBubbleStack, state.projectPickerOpen, compose.bubblesVisible,
    compose.bubblesExiting, interaction.shakeX, reportHitRects,
  ]);

  const handleFacePress = () => {
    if (layout.activeNotificationPrompt && !compose.isComposing) {
      compose.openCompose({
        focus: true,
        forPrompt: true,
        promptId: layout.activeNotificationPrompt.id,
      });
    }
    emitOutbound({ event: "island-pressed", payload: {} });
  };

  const handleHoverAction = (action: DropAction) => {
    interaction.clearActionFocus();
    if (action === "chat") {
      if (state.nudge.trim().length > 0) app.dismissNudge();
      interaction.closeHoverImmediate();
      compose.openCompose({ focus: true, forPrompt: false });
    }
    emitOutbound({ event: "island-action", payload: { action } });
  };

  const handleToggleChatKind = (kind: DropChatKind) => {
    app.setDropChatKind(state.dropChatKind === kind ? null : kind);
  };

  const awake =
    interaction.isPointerOver || interaction.isHovered || compose.isComposing;
  const faceInputs = useMemo(
    () => buildIslandFaceInputs(state, awake),
    [state, awake],
  );
  const tooltipX = computeHoverTooltipX(
    interaction.visibleTooltipAction,
    animatedSize.width,
  );
  const { fillPath } = buildDockedDropPaths(
    animatedSize.width,
    animatedSize.height,
    layout.earRadius,
    layout.outerCornerRadius,
  );

  return (
    <main
      ref={stageRef}
      className={layout.tucked ? "island-stage island-stage--tucked" : "island-stage"}
      aria-label="Friday"
    >
      {compose.isComposing && !app.forcedCompose ? (
        <div
          className="drop-compose-backdrop"
          onClick={() => compose.closeCompose(true)}
          aria-hidden="true"
        />
      ) : null}

      <div
        className="island-motion-frame"
        style={{
          transform:
            interaction.shakeX !== 0
              ? `translate3d(${interaction.shakeX}px, 0, 0)`
              : undefined,
        }}
      >
        <div
          data-hit-rect="true"
          className="island-drop"
          style={{
            width: animatedSize.width,
            height: animatedSize.height,
            filter: compose.isComposing
              ? "drop-shadow(0 4px 12px rgba(0, 0, 0, 0.42))"
              : undefined,
          }}
          onPointerEnter={interaction.handlePointerEnter}
          onPointerLeave={interaction.handlePointerLeave}
        >
          <DropShape
            width={animatedSize.width}
            height={animatedSize.height}
            earRadius={layout.earRadius}
            outerCornerRadius={layout.outerCornerRadius}
            accentColor={layout.accentColor}
            isError={state.phase === "error"}
            isComposing={compose.isComposing}
          />
          <div className="island-drop-content" style={{ clipPath: `path("${fillPath}")` }}>
            <IslandDropContent
              state={state}
              layout={layout}
              compose={compose}
              interaction={interaction}
              faceInputs={faceInputs}
              reduceMotion={reduceMotion}
              onFacePress={handleFacePress}
              onHoverAction={handleHoverAction}
              onSendChat={app.sendFromDrop}
              onToggleChatKind={handleToggleChatKind}
              onNewChat={app.newChat}
              onOpenChatWindow={app.openChatWindow}
            />
          </div>
          {!compose.isComposing &&
          interaction.isHovered &&
          interaction.visibleTooltipAction ? (
            <div
              className="island-tooltip-anchor"
              style={{ left: tooltipX, top: animatedSize.height + 16 }}
            >
              <DropTooltipBadge text={labelForAction(interaction.visibleTooltipAction)} />
            </div>
          ) : null}
        </div>

        {showsBubbleStack ? (
          <IslandOverlayStack
            state={state}
            layout={layout}
            compose={compose}
            isNudgeOnly={isNudgeOnly}
            bubbleItems={bubbleItems}
            reduceMotion={reduceMotion}
            onPickProject={app.pickProject}
            onCreateProject={app.createProject}
            onDismissNudge={app.dismissNudge}
            onLayoutChange={reportHitRects}
          />
        ) : null}
      </div>

      <span className="sr-only" role="status" aria-live="polite">
        {deriveLiveStatusText(state)}
      </span>
    </main>
  );
}

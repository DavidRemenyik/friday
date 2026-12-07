import { emit } from "@tauri-apps/api/event";
import { useEffect, useMemo, useRef } from "react";
import type { FaceInputs } from "../face/faceTypes";
import { DROP_ACTIONS, toFacePhase, type DropAction } from "../state/appState";
import { isTauriRuntime, useAppState } from "../state/useAppState";
import {
  ISLAND_MOTION,
  ISLAND_PALETTE_DARK,
  ISLAND_SIZE,
} from "../theme/tokens";
import { DropTooltipBadge, labelForAction } from "./DropIcon";
import { DropShape } from "./DropShape";
import { IslandCompactContent } from "./IslandCompactContent";
import { IslandHoverContent } from "./IslandHoverContent";
import { buildDockedDropPaths, resolveIslandLayout } from "./layout";
import { NudgeBubble } from "./NudgeBubble";
import { useHitRects } from "./useHitRects";
import { useIslandInteraction } from "./useIslandInteraction";
import { useReducedMotion } from "./useReducedMotion";
import { useSpringSize } from "./useSpringSize";

const DEFAULT_WINDOW_WIDTH = 720;

export function Island() {
  const {
    state,
    forcedHover,
    forcedHoverAction,
    forceBriefError,
    dismissNudge,
  } = useAppState();
  const reduceMotion = useReducedMotion();
  const interaction = useIslandInteraction({
    state,
    forcedHover,
    forcedHoverAction,
    forceBriefError,
    reduceMotion,
  });

  const dropRef = useRef<HTMLDivElement | null>(null);
  const bubbleRef = useRef<HTMLDivElement | null>(null);

  const windowWidth =
    typeof window !== "undefined" && window.innerWidth > 0
      ? window.innerWidth
      : DEFAULT_WINDOW_WIDTH;

  const layout = useMemo(
    () =>
      resolveIslandLayout(
        state,
        {
          isHovered: interaction.isHovered,
          isPointerOver: interaction.isPointerOver,
          showsBriefError: interaction.showsBriefError,
          windowWidth,
        },
        ISLAND_PALETTE_DARK,
      ),
    [
      state,
      interaction.isHovered,
      interaction.isPointerOver,
      interaction.showsBriefError,
      windowWidth,
    ],
  );

  const springSpec = reduceMotion
    ? ISLAND_MOTION.reducedMotion
    : interaction.lastWasClose && !interaction.isHovered
      ? ISLAND_MOTION.composeCloseSpring
      : ISLAND_MOTION.hoverSpring;

  const showNudgeBubble =
    layout.canvasMode === "nudge" &&
    state.nudge.trim().length > 0 &&
    !interaction.isHovered;

  const hitTargets = useMemo(
    () => (showNudgeBubble ? [dropRef, bubbleRef] : [dropRef]),
    [showNudgeBubble],
  );
  const reportHitRects = useHitRects(hitTargets, layout.tucked);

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
    layout.canvasMode,
    layout.dropWidth,
    layout.dropHeight,
    layout.tucked,
    showNudgeBubble,
    interaction.shakeX,
    reportHitRects,
  ]);

  const emitPressed = () => {
    if (isTauriRuntime()) void emit("island-pressed");
  };

  const emitAction = (action: DropAction) => {
    interaction.clearActionFocus();
    if (action === "chat" && state.nudge.trim().length > 0) dismissNudge();
    if (isTauriRuntime()) void emit("island-action", { action });
  };

  const handleDismissNudge = () => {
    dismissNudge();
    if (isTauriRuntime()) void emit("island-dismiss-nudge");
  };

  const faceInputs: FaceInputs = useMemo(
    () => ({
      phase: toFacePhase(state.phase),
      micClosed: state.micClosed,
      micLevel: state.micLevel,
      outLevel: state.outLevel,
      awake: interaction.isPointerOver || interaction.isHovered,
      startAwake:
        state.phase !== "idle" ||
        interaction.isPointerOver ||
        interaction.isHovered,
    }),
    [
      state.phase,
      state.micClosed,
      state.micLevel,
      state.outLevel,
      interaction.isPointerOver,
      interaction.isHovered,
    ],
  );

  const tooltipX = useMemo(() => {
    if (!interaction.visibleTooltipAction) return 0;
    const idx = DROP_ACTIONS.indexOf(interaction.visibleTooltipAction);
    const iconsTotalW =
      DROP_ACTIONS.length * ISLAND_SIZE.hoverButton +
      Math.max(0, DROP_ACTIONS.length - 1) * 2;
    const rowTotalW = 32 + 4 + 2 + iconsTotalW;
    const rowStart = (animatedSize.width - rowTotalW) * 0.5;
    return (
      rowStart +
      38 +
      idx * ISLAND_SIZE.hoverIconStep +
      ISLAND_SIZE.hoverButton * 0.5
    );
  }, [interaction.visibleTooltipAction, animatedSize.width]);

  const liveStatusText =
    state.phase === "error"
      ? state.errorText
      : state.phase === "acting"
        ? state.actionText
        : state.caption || state.nudge;

  const { fillPath } = buildDockedDropPaths(
    animatedSize.width,
    animatedSize.height,
    layout.earRadius,
    layout.outerCornerRadius,
  );

  return (
    <main
      className={
        layout.tucked ? "island-stage island-stage--tucked" : "island-stage"
      }
      aria-label="Friday"
    >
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
          ref={dropRef}
          className="island-drop"
          style={{ width: animatedSize.width, height: animatedSize.height }}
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
          />

          <div
            className="island-drop-content"
            style={{ clipPath: `path("${fillPath}")` }}
          >
            {interaction.isHovered ? (
              <IslandHoverContent
                state={state}
                layout={layout}
                faceInputs={faceInputs}
                hoverIconsShown={interaction.hoverIconsShown}
                hoveredAction={interaction.hoveredAction}
                reduceMotion={reduceMotion}
                onFacePress={emitPressed}
                onActionHover={interaction.handleActionHover}
                onActionPress={emitAction}
              />
            ) : (
              <IslandCompactContent
                state={state}
                layout={layout}
                faceInputs={faceInputs}
                isPointerOver={interaction.isPointerOver}
                reduceMotion={reduceMotion}
                onPress={emitPressed}
              />
            )}
          </div>

          {interaction.isHovered && interaction.visibleTooltipAction ? (
            <div
              className="island-tooltip-anchor"
              style={{ left: tooltipX, top: animatedSize.height + 16 }}
            >
              <DropTooltipBadge
                text={labelForAction(interaction.visibleTooltipAction)}
              />
            </div>
          ) : null}
        </div>

        {showNudgeBubble ? (
          <NudgeBubble
            text={state.nudge.trim()}
            columnWidth={layout.bubbleColumnWidth}
            glass={state.glass}
            appearance={state.appearance}
            reduceMotion={reduceMotion}
            bubbleRef={bubbleRef}
            onTap={emitPressed}
            onDismiss={handleDismissNudge}
            onSettled={reportHitRects}
          />
        ) : null}
      </div>

      <span className="sr-only" role="status" aria-live="polite">
        {liveStatusText}
      </span>
    </main>
  );
}

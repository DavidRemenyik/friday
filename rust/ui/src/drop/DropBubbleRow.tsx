import { useEffect, useRef, useState } from "react";
import { DropIcon } from "../island/DropIcon";
import type { Appearance, GlassPreferences } from "../state/appState";
import { ISLAND_COLORS, ISLAND_MOTION } from "../theme/tokens";
import type { DropBubbleItem } from "./dropSizing";
import {
  resolveDropGlassSurface,
  resolveUserBubbleShadow,
} from "./glassStyle";
import { renderInlineMarkdown } from "./inlineMarkdown";
import { MarkdownView } from "./MarkdownView";
import { useShrinkWrapText } from "./useShrinkWrapText";

export interface DropBubbleRowProps {
  readonly item: DropBubbleItem;
  readonly streaming?: boolean;
  readonly maxBubbleWidth: number;
  readonly staggerIndex: number;
  readonly visible: boolean;
  readonly exiting: boolean;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
  readonly reduceMotion: boolean;
  readonly onTapNudge?: () => void;
  readonly onDismissNudge?: () => void;
  readonly onLayoutChange?: () => void;
}

export function DropBubbleRow({
  item,
  streaming = false,
  maxBubbleWidth,
  staggerIndex,
  visible,
  exiting,
  glass,
  appearance,
  reduceMotion,
  onTapNudge,
  onDismissNudge,
  onLayoutChange,
}: DropBubbleRowProps) {
  const textRef = useRef<HTMLDivElement | null>(null);
  const copyTimerRef = useRef<number | null>(null);
  const [hovered, setHovered] = useState(false);
  const [copied, setCopied] = useState(false);
  const isDark = appearance === "dark";
  const isReply = !item.fromUser && !item.isNudge;
  const showsCopy = isReply && (hovered || copied) && !streaming;
  const surface = resolveDropGlassSurface(glass, appearance);

  useEffect(
    () => () => {
      if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    },
    [],
  );

  useShrinkWrapText(textRef, isReply ? "" : item.text, maxBubbleWidth, onLayoutChange);

  const handleCopy = () => {
    if (typeof navigator !== "undefined" && navigator.clipboard) {
      void navigator.clipboard.writeText(item.text);
    }
    setCopied(true);
    if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    copyTimerRef.current = window.setTimeout(() => {
      copyTimerRef.current = null;
      setCopied(false);
    }, 2000);
  };

  const clampedIndex = Math.min(staggerIndex, 8);
  const delayMs = reduceMotion
    ? 0
    : exiting
      ? clampedIndex * ISLAND_MOTION.bubbleExitStaggerMs
      : clampedIndex * ISLAND_MOTION.bubbleEnterStaggerMs;

  const isShown = visible && !exiting;
  const hiddenY = exiting ? -14 : -18;
  const hiddenScale = exiting ? 0.94 : 0.96;

  const rowStyle = {
    opacity: isShown ? 1 : 0,
    transform: reduceMotion
      ? undefined
      : isShown
        ? "translate3d(0, 0, 0) scale(1)"
        : `translate3d(0, ${hiddenY}px, 0) scale(${hiddenScale})`,
    transitionDelay: `${delayMs}ms`,
    transitionDuration: reduceMotion
      ? "160ms"
      : exiting
        ? `${ISLAND_MOTION.bubbleExitDurationMs}ms`
        : "460ms",
    transitionTimingFunction: reduceMotion
      ? "ease-out"
      : exiting
        ? ISLAND_MOTION.bubbleExitEasing
        : "cubic-bezier(0.22, 1.12, 0.36, 1)",
  };

  const bubbleClass = item.fromUser
    ? `drop-bubble drop-bubble--user drop-bubble--user-${appearance}`
    : surface.useBlur
      ? `drop-bubble drop-bubble--glass drop-bubble--${appearance}`
      : `drop-bubble drop-bubble--${appearance}`;

  const bubbleStyle = item.fromUser
    ? {
        maxWidth: maxBubbleWidth,
        backgroundColor: isDark
          ? ISLAND_COLORS.bubbleUserDarkFill
          : ISLAND_COLORS.bubbleUserLightFill,
        boxShadow: resolveUserBubbleShadow(appearance),
        color: isDark ? ISLAND_COLORS.bubbleUserDarkInk : "#ffffff",
      }
    : {
        maxWidth: maxBubbleWidth,
        backgroundColor: surface.backgroundColor,
        boxShadow: surface.boxShadow,
        color: surface.textColor,
      };

  return (
    <div
      className={
        item.fromUser
          ? "drop-bubble-row drop-bubble-row--user"
          : "drop-bubble-row drop-bubble-row--assistant"
      }
      style={rowStyle}
      onPointerEnter={isReply ? () => setHovered(true) : undefined}
      onPointerLeave={isReply ? () => setHovered(false) : undefined}
      onTransitionEnd={onLayoutChange}
    >
      <div
        data-hit-rect="true"
        className={bubbleClass}
        style={bubbleStyle}
        onClick={item.isNudge ? onTapNudge : undefined}
      >
        {item.isNudge ? (
          <button
            type="button"
            className="drop-bubble-nudge-btn"
            style={{ color: surface.textColor }}
            onClick={(e) => {
              e.stopPropagation();
              onTapNudge?.();
            }}
          >
            <div ref={textRef} className="drop-bubble-text">
              {renderInlineMarkdown(item.text)}
            </div>
          </button>
        ) : isReply ? (
          <div className="drop-bubble-text">
            <MarkdownView text={item.text} compact streaming={streaming} />
          </div>
        ) : (
          <div ref={textRef} className="drop-bubble-text">
            {renderInlineMarkdown(item.text)}
          </div>
        )}

        {item.isNudge && onDismissNudge ? (
          <button
            type="button"
            className="drop-bubble-dismiss"
            aria-label="Dismiss note"
            title="Dismiss"
            style={{ color: surface.textColor }}
            onClick={(e) => {
              e.stopPropagation();
              onDismissNudge();
            }}
          >
            <DropIcon kind="close" size={10} lineWidth={1.6} />
          </button>
        ) : null}
      </div>

      {isReply ? (
        <button
          type="button"
          data-hit-rect={showsCopy ? "true" : undefined}
          className={
            showsCopy
              ? surface.useBlur
                ? "drop-bubble-copy drop-bubble--glass"
                : "drop-bubble-copy"
              : "drop-bubble-copy drop-bubble-copy--hidden"
          }
          style={{
            backgroundColor: surface.backgroundColor,
            boxShadow: surface.boxShadow,
            color: surface.textColor,
          }}
          aria-label={copied ? "Copied" : "Copy"}
          title={copied ? "Copied" : "Copy"}
          tabIndex={showsCopy ? 0 : -1}
          onClick={(e) => {
            e.stopPropagation();
            handleCopy();
          }}
        >
          <DropIcon kind={copied ? "checkmark" : "copy"} size={11} lineWidth={1.6} />
        </button>
      ) : null}
    </div>
  );
}

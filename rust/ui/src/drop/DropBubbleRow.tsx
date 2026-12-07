import { useRef } from "react";
import { DropIcon } from "../island/DropIcon";
import type { Appearance, GlassPreferences } from "../state/appState";
import { ISLAND_COLORS, ISLAND_MOTION } from "../theme/tokens";
import type { DropBubbleItem } from "./dropSizing";
import { resolveDropGlassSurface } from "./glassStyle";
import { renderInlineMarkdown } from "./inlineMarkdown";
import { useShrinkWrapText } from "./useShrinkWrapText";

export interface DropBubbleRowProps {
  readonly item: DropBubbleItem;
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
  const isDark = appearance === "dark";
  const surface = resolveDropGlassSurface(glass, appearance);

  useShrinkWrapText(textRef, item.text, maxBubbleWidth, onLayoutChange);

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
        borderColor: isDark
          ? ISLAND_COLORS.bubbleUserDarkBorder
          : ISLAND_COLORS.bubbleUserLightBorder,
        color: isDark ? ISLAND_COLORS.bubbleUserDarkInk : "#ffffff",
      }
    : {
        maxWidth: maxBubbleWidth,
        backgroundColor: surface.backgroundColor,
        borderColor: surface.borderColor,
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
    </div>
  );
}

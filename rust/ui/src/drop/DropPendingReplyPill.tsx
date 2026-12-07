import type { Appearance, GlassPreferences } from "../state/appState";
import {
  ISLAND_COLORS,
  ISLAND_MOTION,
  ISLAND_PALETTE_LIGHT,
} from "../theme/tokens";
import { resolveDropGlassSurface } from "./glassStyle";

export interface DropPendingReplyPillProps {
  readonly actionText: string;
  readonly maxWidth: number;
  readonly staggerIndex: number;
  readonly visible: boolean;
  readonly exiting: boolean;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
  readonly reduceMotion: boolean;
  readonly onLayoutChange?: () => void;
}

export function DropPendingReplyPill({
  actionText,
  maxWidth,
  staggerIndex,
  visible,
  exiting,
  glass,
  appearance,
  reduceMotion,
  onLayoutChange,
}: DropPendingReplyPillProps) {
  const isDark = appearance === "dark";
  const surface = resolveDropGlassSurface(glass, appearance);
  const dotColor = isDark
    ? ISLAND_COLORS.accentSystem
    : ISLAND_PALETTE_LIGHT.accentSystem;
  const trimmedAction = actionText.trim();

  const clampedIndex = Math.min(staggerIndex, 8);
  const delayMs = reduceMotion
    ? 0
    : exiting
      ? clampedIndex * ISLAND_MOTION.bubbleExitStaggerMs
      : clampedIndex * ISLAND_MOTION.bubbleEnterStaggerMs;

  const isShown = visible && !exiting;
  const hiddenY = exiting ? -12 : -14;
  const hiddenScale = exiting ? 0.94 : 0.96;

  return (
    <div
      className="drop-bubble-row drop-bubble-row--assistant"
      style={{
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
      }}
      onTransitionEnd={onLayoutChange}
    >
      <div
        data-hit-rect="true"
        className={
          surface.useBlur
            ? `drop-pending-pill drop-bubble--glass drop-bubble--${appearance}`
            : `drop-pending-pill drop-bubble--${appearance}`
        }
        style={{
          maxWidth,
          backgroundColor: surface.backgroundColor,
          borderColor: surface.borderColor,
          color: surface.textColor,
        }}
        role="status"
        aria-live="polite"
      >
        <span className="drop-typing-dots" aria-hidden="true">
          {[0, 1, 2].map((index) => (
            <span
              key={index}
              className={
                reduceMotion
                  ? "drop-typing-dot drop-typing-dot--static"
                  : "drop-typing-dot"
              }
              style={{
                backgroundColor: dotColor,
                animationDelay: reduceMotion ? undefined : `${index * 200}ms`,
              }}
            />
          ))}
        </span>
        {trimmedAction.length > 0 ? (
          <span className="drop-pending-text">{trimmedAction}</span>
        ) : (
          <span className="sr-only">Friday is replying</span>
        )}
      </div>
    </div>
  );
}

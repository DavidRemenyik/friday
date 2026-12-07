import type { RefObject } from "react";
import type { Appearance, GlassPreferences } from "../state/appState";
import { ISLAND_COLORS } from "../theme/tokens";
import { DropIcon } from "./DropIcon";

export interface NudgeBubbleProps {
  readonly text: string;
  readonly columnWidth: number;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
  readonly reduceMotion: boolean;
  readonly bubbleRef: RefObject<HTMLDivElement | null>;
  readonly onTap: () => void;
  readonly onDismiss: () => void;
  readonly onSettled?: () => void;
}

// DropGlassBubbleRow + DropGlassFill (DropBubbleStackView.swift)
export function NudgeBubble({
  text,
  columnWidth,
  glass,
  appearance,
  reduceMotion,
  bubbleRef,
  onTap,
  onDismiss,
  onSettled,
}: NudgeBubbleProps) {
  const isDark = appearance === "dark";
  const maxBubbleWidth = Math.round(columnWidth * 0.88);
  const clarity = Math.min(1, Math.max(0, glass.clarity));

  let backgroundColor: string;
  let borderColor: string;
  let useBlur = false;

  if (glass.style === "solid") {
    backgroundColor = isDark
      ? ISLAND_COLORS.bubbleGlassDarkSolid
      : ISLAND_COLORS.bubbleGlassLightSolid;
    borderColor = isDark
      ? ISLAND_COLORS.bubbleGlassDarkRim
      : ISLAND_COLORS.bubbleGlassLightRim;
  } else if (isDark) {
    const clearAdjust =
      glass.style === "clear" ? Math.max(0.55, 0.85 - clarity * 0.25) : 1.0;
    const alpha = Number((0.84 * clearAdjust).toFixed(3));
    backgroundColor = `rgba(40, 40, 44, ${alpha})`;
    borderColor = ISLAND_COLORS.bubbleGlassDarkRim;
    useBlur = true;
  } else {
    const alpha = Number(
      (glass.style === "clear" ? Math.max(0.76, 0.9 - clarity * 0.14) : 0.86).toFixed(3),
    );
    backgroundColor = `rgba(250, 250, 252, ${alpha})`;
    borderColor = ISLAND_COLORS.bubbleGlassLightRim;
    useBlur = true;
  }

  const textColor = isDark
    ? ISLAND_COLORS.bubbleGlassDarkText
    : ISLAND_COLORS.bubbleGlassLightText;

  return (
    <div
      className={
        reduceMotion
          ? "island-nudge-stack island-nudge-stack--static"
          : "island-nudge-stack"
      }
      style={{ width: columnWidth + 36 }}
      onAnimationEnd={onSettled}
    >
      <div
        ref={bubbleRef}
        className={
          useBlur
            ? `island-nudge-bubble island-nudge-bubble--glass island-nudge-bubble--${appearance}`
            : `island-nudge-bubble island-nudge-bubble--${appearance}`
        }
        style={{
          maxWidth: maxBubbleWidth,
          backgroundColor,
          borderColor,
          color: textColor,
        }}
      >
        <button
          type="button"
          className="island-nudge-text-btn"
          style={{ color: textColor }}
          onClick={onTap}
        >
          {text}
        </button>
        <button
          type="button"
          className="island-nudge-dismiss"
          aria-label="Dismiss note"
          title="Dismiss"
          style={{ color: textColor }}
          onClick={(e) => {
            e.stopPropagation();
            onDismiss();
          }}
        >
          <DropIcon kind="close" size={10} lineWidth={1.6} />
        </button>
      </div>
    </div>
  );
}

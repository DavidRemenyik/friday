import type { Appearance, GlassPreferences } from "../state/appState";
import { ISLAND_COLORS } from "../theme/tokens";

export interface ResolvedGlassSurface {
  readonly backgroundColor: string;
  readonly borderColor: string;
  readonly textColor: string;
  readonly useBlur: boolean;
  readonly boxShadow: string;
}

export function withRgbAlpha(rgbColor: string, alpha: number): string {
  const match = /^rgb\(\s*(\d+),\s*(\d+),\s*(\d+)\s*\)$/.exec(rgbColor);
  if (!match) return rgbColor;
  return `rgba(${match[1]}, ${match[2]}, ${match[3]}, ${alpha})`;
}

// DropGlassFill (DropBubbleStackView.swift)
export function resolveDropGlassSurface(
  glass: GlassPreferences,
  appearance: Appearance,
  accentRimColor?: string,
): ResolvedGlassSurface {
  const isDark = appearance === "dark";
  const clarity = Math.min(1, Math.max(0, glass.clarity));
  const textColor = isDark
    ? ISLAND_COLORS.bubbleGlassDarkText
    : ISLAND_COLORS.bubbleGlassLightText;
  const rim = isDark
    ? ISLAND_COLORS.bubbleGlassDarkRim
    : ISLAND_COLORS.bubbleGlassLightRim;
  const topHighlight = isDark
    ? "rgba(255, 255, 255, 0.38)"
    : "rgba(255, 255, 255, 0.95)";
  const dropShadow = isDark
    ? "0 4px 14px rgba(0, 0, 0, 0.32), 0 1px 3px rgba(0, 0, 0, 0.22)"
    : "0 4px 12px rgba(0, 0, 0, 0.14), 0 1px 3px rgba(0, 0, 0, 0.08)";
  const accentOverlay = accentRimColor
    ? `inset 0 0 0 0.75px ${withRgbAlpha(accentRimColor, isDark ? 0.28 : 0.22)}, `
    : "";

  if (glass.style === "solid") {
    return {
      backgroundColor: isDark
        ? ISLAND_COLORS.bubbleGlassDarkSolid
        : ISLAND_COLORS.bubbleGlassLightSolid,
      borderColor: rim,
      textColor,
      useBlur: false,
      boxShadow: `${accentOverlay}inset 0 0 0 0.5px ${rim}, ${dropShadow}`,
    };
  }

  const insetRim = `${accentOverlay}inset 0 0.5px 0 ${topHighlight}, inset 0 0 0 0.5px ${rim}`;

  if (isDark) {
    const clearAdjust =
      glass.style === "clear" ? Math.max(0.55, 0.85 - clarity * 0.25) : 1.0;
    const alpha = Number((0.84 * clearAdjust).toFixed(3));
    return {
      backgroundColor: `rgba(40, 40, 44, ${alpha})`,
      borderColor: rim,
      textColor,
      useBlur: true,
      boxShadow: `${insetRim}, ${dropShadow}`,
    };
  }

  const alpha = Number(
    (glass.style === "clear" ? Math.max(0.76, 0.9 - clarity * 0.14) : 0.86).toFixed(3),
  );
  return {
    backgroundColor: `rgba(250, 250, 252, ${alpha})`,
    borderColor: rim,
    textColor,
    useBlur: true,
    boxShadow: `${insetRim}, ${dropShadow}`,
  };
}

// DropGlassBubbleRow user bubble (DropBubbleStackView.swift)
export function resolveUserBubbleShadow(appearance: Appearance): string {
  const isDark = appearance === "dark";
  const rim = isDark
    ? ISLAND_COLORS.bubbleUserDarkBorder
    : ISLAND_COLORS.bubbleUserLightBorder;
  const shadow = isDark
    ? "0 3px 14px rgba(0, 0, 0, 0.30)"
    : "0 3px 14px rgba(0, 0, 0, 0.16)";
  return `inset 0 0 0 0.5px ${rim}, ${shadow}`;
}

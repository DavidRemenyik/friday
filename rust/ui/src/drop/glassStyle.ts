import type { Appearance, GlassPreferences } from "../state/appState";
import { ISLAND_COLORS } from "../theme/tokens";

export interface ResolvedGlassSurface {
  readonly backgroundColor: string;
  readonly borderColor: string;
  readonly textColor: string;
  readonly useBlur: boolean;
}

export function resolveDropGlassSurface(
  glass: GlassPreferences,
  appearance: Appearance,
): ResolvedGlassSurface {
  const isDark = appearance === "dark";
  const clarity = Math.min(1, Math.max(0, glass.clarity));
  const textColor = isDark
    ? ISLAND_COLORS.bubbleGlassDarkText
    : ISLAND_COLORS.bubbleGlassLightText;

  if (glass.style === "solid") {
    return {
      backgroundColor: isDark
        ? ISLAND_COLORS.bubbleGlassDarkSolid
        : ISLAND_COLORS.bubbleGlassLightSolid,
      borderColor: isDark
        ? ISLAND_COLORS.bubbleGlassDarkRim
        : ISLAND_COLORS.bubbleGlassLightRim,
      textColor,
      useBlur: false,
    };
  }

  if (isDark) {
    const clearAdjust =
      glass.style === "clear" ? Math.max(0.55, 0.85 - clarity * 0.25) : 1.0;
    const alpha = Number((0.84 * clearAdjust).toFixed(3));
    return {
      backgroundColor: `rgba(40, 40, 44, ${alpha})`,
      borderColor: ISLAND_COLORS.bubbleGlassDarkRim,
      textColor,
      useBlur: true,
    };
  }

  const alpha = Number(
    (glass.style === "clear" ? Math.max(0.76, 0.9 - clarity * 0.14) : 0.86).toFixed(3),
  );
  return {
    backgroundColor: `rgba(250, 250, 252, ${alpha})`,
    borderColor: ISLAND_COLORS.bubbleGlassLightRim,
    textColor,
    useBlur: true,
  };
}

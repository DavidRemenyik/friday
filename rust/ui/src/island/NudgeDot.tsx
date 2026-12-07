import { ISLAND_PALETTE_DARK, ISLAND_SIZE, type IslandPalette } from "../theme/tokens";

export interface NudgeDotProps {
  readonly reduceMotion: boolean;
  readonly size?: number;
  readonly palette?: IslandPalette;
  readonly color?: string;
}

// NudgeDotView (IslandVisuals.swift)
export function NudgeDot({
  reduceMotion,
  size = ISLAND_SIZE.nudgeDot,
  palette = ISLAND_PALETTE_DARK,
  color,
}: NudgeDotProps) {
  const dotColor = color ?? palette.accentNudge;
  const frameSize = size + 4;
  const haloSize = size + 5;

  return (
    <span
      className="island-nudge-dot"
      aria-hidden="true"
      style={{ width: frameSize, height: frameSize }}
    >
      <span
        className={
          reduceMotion
            ? "island-nudge-dot-halo island-nudge-dot-halo--static"
            : "island-nudge-dot-halo"
        }
        style={{
          width: haloSize,
          height: haloSize,
          backgroundColor: dotColor,
        }}
      />
      <span
        className="island-nudge-dot-core"
        style={{
          width: size,
          height: size,
          backgroundColor: dotColor,
          boxShadow: `inset 0 0 0 1px ${palette.nudgeStroke}`,
        }}
      />
    </span>
  );
}

import { useId } from "react";
import { ISLAND_COLORS } from "../theme/tokens";
import { buildDockedDropPaths } from "./layout";

export interface DropShapeProps {
  readonly width: number;
  readonly height: number;
  readonly earRadius: number;
  readonly outerCornerRadius: number;
  readonly accentColor: string | null;
  readonly isError: boolean;
}

export function DropShape({
  width,
  height,
  earRadius,
  outerCornerRadius,
  accentColor,
  isError,
}: DropShapeProps) {
  const uid = useId().replace(/:/g, "");
  const clipId = `drop-clip-${uid}`;
  const glowId = `drop-glow-${uid}`;
  const { fillPath, contourPath } = buildDockedDropPaths(
    width,
    height,
    earRadius,
    outerCornerRadius,
  );
  const glowRadius = Math.max(width, height) * 0.55;
  const glowOpacity = isError ? 0.16 : 0.1;

  return (
    <svg
      className="island-drop-svg"
      width={width}
      height={height}
      viewBox={`0 0 ${width} ${height}`}
      aria-hidden="true"
    >
      <defs>
        <clipPath id={clipId}>
          <path d={fillPath} />
        </clipPath>
        {accentColor ? (
          <radialGradient
            id={glowId}
            gradientUnits="userSpaceOnUse"
            cx={width * 0.5}
            cy={height * 0.5}
            r={glowRadius}
          >
            <stop offset="0%" stopColor={accentColor} stopOpacity={glowOpacity} />
            <stop offset="100%" stopColor={accentColor} stopOpacity={0} />
          </radialGradient>
        ) : null}
      </defs>
      <path d={fillPath} fill={ISLAND_COLORS.surface} />
      {accentColor ? (
        <rect
          x={0}
          y={0}
          width={width}
          height={height}
          fill={`url(#${glowId})`}
          clipPath={`url(#${clipId})`}
        />
      ) : null}
      <path
        d={contourPath}
        fill="none"
        stroke={ISLAND_COLORS.rimSubtle}
        strokeWidth={0.75}
      />
    </svg>
  );
}

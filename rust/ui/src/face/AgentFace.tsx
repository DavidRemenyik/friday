import { useMemo } from "react";
import {
  deriveAgentEyeLook,
  type AgentEyeLook,
} from "./agentEyeLook";
import { FridayFace } from "./FridayFace";
import type { EyeColor, FaceInputs } from "./faceTypes";

export interface AgentFaceProps {
  readonly agentKey: string;
  readonly avoidingFridayColor: EyeColor;
  readonly inputs: FaceInputs;
  readonly width: number;
  readonly height: number;
  readonly reduceMotion: boolean;
}

function AgentAccentOverlay({
  look,
  width,
  height,
}: {
  readonly look: AgentEyeLook;
  readonly width: number;
  readonly height: number;
}) {
  const base = Math.min(width * 0.28, height * 0.33);
  const w = base * look.scaleX;
  const h = base * 1.38 * look.scaleY;
  const gap = w * 0.42;
  const cx = width * 0.5;
  const cy = height * 0.5;
  const leftX = cx - (gap + w) * 0.5;
  const rightX = cx + (gap + w) * 0.5;
  const lineW = Math.max(1.0, w * 0.15);

  return (
    <svg
      width={width}
      height={height}
      viewBox={`0 0 ${width} ${height}`}
      aria-hidden="true"
      style={{ position: "absolute", inset: 0, pointerEvents: "none" }}
    >
      {look.pupilStyle === "brightDot" &&
      (look.avatar === "classic" || look.avatar === "pixel")
        ? [leftX, rightX].map((ex, i) => (
            <circle
              key={i}
              cx={ex - w * 0.18 + Math.max(1.3, w * 0.17) * 0.5}
              cy={cy - h * 0.24 + Math.max(1.3, w * 0.17) * 0.5}
              r={Math.max(1.3, w * 0.17) * 0.5}
              fill="rgba(255,255,255,0.92)"
            />
          ))
        : null}

      {look.pupilStyle === "ring" && look.avatar === "classic"
        ? [leftX, rightX].map((ex, i) => (
            <circle
              key={i}
              cx={ex}
              cy={cy}
              r={w * 0.34}
              fill="none"
              stroke="rgba(255,255,255,0.42)"
              strokeWidth={Math.max(0.75, w * 0.08)}
            />
          ))
        : null}

      {look.accessory === "brows" ? (
        <path
          d={`M ${leftX - w * 0.46} ${cy - h * 0.64} L ${leftX + w * 0.42} ${cy - h * 0.78} M ${rightX - w * 0.42} ${cy - h * 0.78} L ${rightX + w * 0.46} ${cy - h * 0.64}`}
          fill="none"
          stroke={look.colorCss}
          strokeOpacity={0.88}
          strokeWidth={lineW}
          strokeLinecap="round"
        />
      ) : null}

      {look.accessory === "glasses" ? (
        <g
          fill="none"
          stroke="rgba(255,255,255,0.72)"
          strokeWidth={Math.max(0.85, w * 0.11)}
          strokeLinecap="round"
        >
          <rect
            x={leftX - w * 0.72}
            y={cy - h * 0.66}
            width={w * 1.44}
            height={h * 1.32}
            rx={w * 0.32}
          />
          <rect
            x={rightX - w * 0.72}
            y={cy - h * 0.66}
            width={w * 1.44}
            height={h * 1.32}
            rx={w * 0.32}
          />
          <line
            x1={leftX + w * 0.72}
            y1={cy - h * 0.1}
            x2={rightX - w * 0.72}
            y2={cy - h * 0.1}
          />
        </g>
      ) : null}

      {look.accessory === "monocle" ? (
        <g fill="none" strokeWidth={Math.max(0.9, w * 0.12)} strokeLinecap="round">
          <circle
            cx={rightX}
            cy={cy}
            r={Math.max(w, h) * 0.66}
            stroke="rgba(255,255,255,0.76)"
          />
          <line
            x1={rightX + Math.max(w, h) * 0.475}
            y1={cy + Math.max(w, h) * 0.475}
            x2={rightX + Math.max(w, h) * 0.61}
            y2={cy + Math.max(w, h) * 0.76}
            stroke={look.colorCss}
            strokeOpacity={0.6}
          />
        </g>
      ) : null}

      {look.accessory === "antenna" ? (
        <g>
          <line
            x1={cx}
            y1={cy - h * 0.66}
            x2={cx}
            y2={Math.max(2, cy - h * 1.08) + 1.5}
            stroke={look.colorCss}
            strokeOpacity={0.75}
            strokeWidth={Math.max(0.9, w * 0.12)}
            strokeLinecap="round"
          />
          <circle
            cx={cx}
            cy={Math.max(2, cy - h * 1.08)}
            r={Math.max(1.5, w * 0.18)}
            fill={look.colorCss}
          />
        </g>
      ) : null}

      {look.accessory === "spark" ? (
        <path
          d={`M ${rightX + w * 0.66} ${cy - h * 0.56 - Math.max(2.2, w * 0.28)} L ${rightX + w * 0.66} ${cy - h * 0.56 + Math.max(2.2, w * 0.28)} M ${rightX + w * 0.66 - Math.max(2.2, w * 0.28)} ${cy - h * 0.56} L ${rightX + w * 0.66 + Math.max(2.2, w * 0.28)} ${cy - h * 0.56}`}
          fill="none"
          stroke={look.colorCss}
          strokeOpacity={0.95}
          strokeWidth={Math.max(1.0, w * 0.12)}
          strokeLinecap="round"
        />
      ) : null}

      {look.accessory === "lashes" ? (
        <path
          d={`M ${leftX - w * 0.46} ${cy - h * 0.36} L ${leftX - w * 0.76} ${cy - h * 0.58} M ${rightX + w * 0.46} ${cy - h * 0.36} L ${rightX + w * 0.76} ${cy - h * 0.58}`}
          fill="none"
          stroke={look.colorCss}
          strokeOpacity={0.88}
          strokeWidth={lineW}
          strokeLinecap="round"
        />
      ) : null}
    </svg>
  );
}

export function AgentFace({
  agentKey,
  avoidingFridayColor,
  inputs,
  width,
  height,
  reduceMotion,
}: AgentFaceProps) {
  const look = useMemo(
    () => deriveAgentEyeLook(agentKey, avoidingFridayColor),
    [agentKey, avoidingFridayColor],
  );
  const showOverlay =
    look.accessory !== "none" ||
    look.pupilStyle === "brightDot" ||
    look.pupilStyle === "ring";

  return (
    <span
      style={{
        position: "relative",
        display: "inline-flex",
        alignItems: "center",
        justifyContent: "center",
        width,
        height,
      }}
    >
      <span
        style={{
          display: "inline-flex",
          transform: `scale(${look.scaleX}, ${look.scaleY})`,
        }}
      >
        <FridayFace
          inputs={inputs}
          width={width}
          height={height}
          avatar={look.avatar}
          color="white"
          mood={look.mood}
          tintOverride={look.colorCss}
          inkOverride={look.pupilInkCss}
          reduceMotion={reduceMotion}
        />
      </span>
      {showOverlay ? (
        <AgentAccentOverlay look={look} width={width} height={height} />
      ) : null}
    </span>
  );
}

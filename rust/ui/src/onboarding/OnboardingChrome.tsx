import { FridayFace } from "../face/FridayFace";
import type { EyeAvatar, EyeColor, FaceInputs } from "../face/faceTypes";
import { EYE_COLOR_HEX, JUMP_STEP_LABELS, SKIP_PILLS } from "./catalog";
import { currentJumpStep } from "./bridge";
import { JUMP_STEPS, type OnboardingAction, type OnboardingState } from "./types";

const IDLE_FACE_INPUTS: FaceInputs = {
  phase: "idle",
  micClosed: false,
  micLevel: 0,
  outLevel: 0,
  awake: true,
  startAwake: true,
};

export function BrandMark({
  avatar,
  color,
  size = 44,
  blinking = true,
  asCursor = false,
  glowing = true,
}: {
  readonly avatar: EyeAvatar;
  readonly color: EyeColor;
  readonly size?: number;
  readonly blinking?: boolean;
  readonly asCursor?: boolean;
  readonly glowing?: boolean;
}) {
  const hex = EYE_COLOR_HEX[color];
  if (asCursor) {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 64 64"
        className="onb-brand-mark"
        style={glowing ? { filter: `drop-shadow(0 0 12px ${hex}77)` } : undefined}
      >
        <path
          d="M10 5 L55 33 L33 37 L23 58 Z"
          fill={hex}
          stroke="#ffffff"
          strokeWidth="3"
          strokeLinejoin="round"
        />
      </svg>
    );
  }
  return (
    <div
      className="onb-brand-shell"
      style={{
        width: size,
        height: Math.round(size * 0.78),
        borderRadius: Math.round(size * 0.34),
        boxShadow: glowing ? `0 0 18px ${hex}66, 0 0 36px ${hex}2e` : undefined,
        borderColor: `${hex}70`,
      }}
    >
      <FridayFace
        inputs={IDLE_FACE_INPUTS}
        width={Math.round(size * 0.84)}
        height={Math.round(size * 0.56)}
        avatar={avatar}
        color={color}
        mood="happy"
        animated={blinking}
        reduceMotion={!blinking}
      />
    </div>
  );
}

export function IntroHeader({
  title,
  subtitle,
}: {
  readonly title: string;
  readonly subtitle?: string;
}) {
  return (
    <div className="onb-header">
      <h2 className="onb-title">{title}</h2>
      {subtitle ? <p className="onb-subtitle">{subtitle}</p> : null}
    </div>
  );
}

export function KeyCap({
  symbol,
  name,
  pressed,
  accent,
}: {
  readonly symbol: string;
  readonly name: string;
  readonly pressed: boolean;
  readonly accent: string;
}) {
  return (
    <span
      className={`onb-keycap ${pressed ? "is-pressed" : ""}`}
      style={
        pressed
          ? { background: accent, borderColor: accent, boxShadow: `0 0 12px ${accent}77` }
          : undefined
      }
      aria-label={`${name} key${pressed ? ", pressed" : ""}`}
    >
      <span className="onb-keycap-sym">{symbol}</span>
      <span>{name}</span>
    </span>
  );
}

export function SpokenBubble({ text, accent }: { readonly text: string; readonly accent: string }) {
  return (
    <div className="onb-spoken-bubble" style={{ borderColor: `${accent}60` }}>
      <span className="onb-spoken-quote" style={{ color: accent }}>
        “
      </span>
      <span>{text}</span>
      <span className="onb-spoken-quote" style={{ color: accent }}>
        ”
      </span>
    </div>
  );
}

export function SuccessPill({ text }: { readonly text: string }) {
  return <div className="onb-success-pill">✓ {text}</div>;
}

export function MicLevelMeter({
  levels,
  accent,
}: {
  readonly levels: readonly number[];
  readonly accent: string;
}) {
  return (
    <div className="onb-mic-meter" aria-label="Microphone level meter">
      {levels.map((level, idx) => {
        const clamped = Math.min(1, Math.max(0.08, level));
        const active = level > 0.18;
        return (
          <div
            key={idx}
            className="onb-mic-bar"
            style={{
              height: `${8 + clamped * 34}px`,
              background: active ? accent : "rgba(255, 255, 255, 0.16)",
              boxShadow: active ? `0 0 8px ${accent}77` : "none",
            }}
          />
        );
      })}
    </div>
  );
}

export function SkipWinBack({
  state,
  onAction,
}: {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-winback-card">
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={30}
        blinking={!state.cleanCaptureMode}
      />
      <div className="onb-winback-copy">
        <div className="onb-winback-title">my lord, are you sure?</div>
        <div className="onb-winback-body">
          you were destined for this onboarding. born for it. it won&apos;t disappoint you.
        </div>
      </div>
      <div className="onb-winback-actions">
        <button
          type="button"
          className="onb-btn-gel onb-btn-compact onb-btn-full"
          onClick={() => onAction({ type: "dismissSkipWinBack" })}
        >
          fine, i&apos;ll keep going
        </button>
        <button
          type="button"
          className="onb-btn-ghost onb-btn-full"
          onClick={() => onAction({ type: "confirmSkipTour" })}
        >
          nah, i&apos;m good
        </button>
      </div>
      <div className="onb-divider" />
      <div className="onb-pill-wrap">
        {SKIP_PILLS.map((pill) => (
          <span key={pill} className="onb-mini-pill" style={{ borderColor: `${accent}33` }}>
            {pill}
          </span>
        ))}
      </div>
    </div>
  );
}

export function StepJumperBar({
  state,
  onAction,
}: {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}) {
  const activeStep = currentJumpStep(state);
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-jumper-bar">
      <div className="onb-jumper-scroll">
        {JUMP_STEPS.map((step) => {
          const selected = activeStep === step;
          return (
            <button
              key={step}
              type="button"
              className={`onb-jumper-pill ${selected ? "is-selected" : ""}`}
              style={selected ? { background: accent, color: "#000000" } : undefined}
              onClick={() => onAction({ type: "jump", step })}
            >
              {JUMP_STEP_LABELS[step]}
            </button>
          );
        })}
      </div>
      <button
        type="button"
        className="onb-jumper-icon"
        title="Replay from A1"
        onClick={() => onAction({ type: "replay" })}
      >
        ↺
      </button>
      <button
        type="button"
        className="onb-jumper-icon"
        title="Close"
        onClick={() => onAction({ type: "close" })}
      >
        ✕
      </button>
    </div>
  );
}

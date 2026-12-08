import { useState } from "react";
import { EYE_AVATARS, EYE_COLORS } from "../face/faceTypes";
import { FridayFace } from "../face/FridayFace";
import { playVoicePreview } from "./bridge";
import {
  AVATAR_LABEL,
  EYE_COLOR_HEX,
  EYE_COLOR_LABEL,
  VOICE_OPTIONS,
} from "./catalog";
import { BrandMark, IntroHeader } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface StepProps {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

const PREVIEW_INPUTS = {
  phase: "idle" as const,
  micClosed: false,
  micLevel: 0,
  outLevel: 0,
  awake: true,
  startAwake: true,
};

export function OpenFridayColorStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col onb-center">
      <IntroHeader
        title="Pick my eyes and color"
        subtitle="Click to bring me to life. You can change both later."
      />
      <div className="onb-spacer" />
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={64}
        blinking={!state.cleanCaptureMode}
      />
      <div className="onb-avatar-row">
        {EYE_AVATARS.map((avatar) => {
          const selected = state.pickedEyeAvatar === avatar;
          return (
            <button
              key={avatar}
              type="button"
              className={`onb-avatar-btn ${selected ? "is-selected" : ""}`}
              onClick={() => onAction({ type: "pickAppearance", avatar, color: null })}
            >
              <span className="onb-avatar-preview">
                <FridayFace
                  inputs={PREVIEW_INPUTS}
                  width={48}
                  height={34}
                  avatar={avatar}
                  color={state.pickedEyeColor}
                  mood="happy"
                  animated={false}
                  reduceMotion
                />
              </span>
              <span className="onb-muted-xs">{AVATAR_LABEL[avatar]}</span>
            </button>
          );
        })}
      </div>
      <div className="onb-color-row">
        {EYE_COLORS.map((color) => {
          const selected = state.pickedEyeColor === color;
          const hex = EYE_COLOR_HEX[color];
          return (
            <button
              key={color}
              type="button"
              className={`onb-color-btn ${selected ? "is-selected" : ""}`}
              onClick={() => onAction({ type: "pickAppearance", avatar: null, color })}
            >
              <span
                className="onb-color-dot"
                style={{
                  background: hex,
                  boxShadow: `0 4px 12px ${hex}88`,
                  outline: selected ? "2px solid #ffffff" : "none",
                  outlineOffset: "3px",
                }}
              />
              <span className="onb-muted-xs">{EYE_COLOR_LABEL[color]}</span>
            </button>
          );
        })}
      </div>
      <div className="onb-spacer" />
      <button
        type="button"
        className="onb-btn-gel"
        style={{ background: accent, color: "#000000" }}
        onClick={() => onAction({ type: "advancePreSignIn" })}
      >
        Bring me to life
      </button>
    </div>
  );
}

export function HatchedAndVoiceStep({ state, onAction }: StepProps) {
  const [variant, setVariant] = useState<"slider" | "checklist">("slider");
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const selectedIdx = Math.max(
    0,
    VOICE_OPTIONS.findIndex((v) => v.id === state.pickedVoiceId),
  );
  const selectedVoice = VOICE_OPTIONS[selectedIdx] ?? VOICE_OPTIONS[0];

  const selectVoice = (voiceId: string) => {
    onAction({ type: "pickVoice", voiceId });
    void playVoicePreview(voiceId, state.cleanCaptureMode).catch(() => {});
  };

  return (
    <div className="onb-step-col onb-center">
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={46}
        asCursor={state.hatchCompleted}
        blinking={!state.cleanCaptureMode}
      />
      <IntroHeader
        title="Each step is a different Friday voice."
        subtitle="Drag to discover voices, or use arrow keys to move between voices."
      />
      <div className="onb-segmented">
        <button
          type="button"
          className={variant === "slider" ? "is-active" : ""}
          onClick={() => setVariant("slider")}
        >
          Slider
        </button>
        <button
          type="button"
          className={variant === "checklist" ? "is-active" : ""}
          onClick={() => setVariant("checklist")}
        >
          Checklist
        </button>
      </div>

      {variant === "slider" && selectedVoice ? (
        <div className="onb-full">
          <input
            type="range"
            className="onb-voice-slider"
            min={0}
            max={VOICE_OPTIONS.length - 1}
            step={1}
            value={selectedIdx}
            style={{ accentColor: accent }}
            onChange={(e) => {
              const voice = VOICE_OPTIONS[Number(e.target.value)];
              if (voice) selectVoice(voice.id);
            }}
          />
          <div className="onb-voice-ticks">
            {VOICE_OPTIONS.map((voice, idx) => (
              <button
                key={voice.id}
                type="button"
                className={idx === selectedIdx ? "is-active" : ""}
                onClick={() => selectVoice(voice.id)}
              >
                {voice.name.slice(0, 3)}
              </button>
            ))}
          </div>
          <div className="onb-voice-card" style={{ borderColor: `${accent}55` }}>
            <div>
              <div className="onb-voice-head">
                <strong>{selectedVoice.name}</strong>
                <span className="onb-trait-pill" style={{ background: `${accent}33` }}>
                  {selectedVoice.trait}
                </span>
              </div>
              <div className="onb-muted-xs">{selectedVoice.blurb}</div>
            </div>
            <button
              type="button"
              className="onb-btn-gel onb-btn-compact"
              style={{ background: accent, color: "#000000" }}
              onClick={() =>
                void playVoicePreview(selectedVoice.id, state.cleanCaptureMode).catch(
                  () => {},
                )
              }
            >
              Preview
            </button>
          </div>
        </div>
      ) : (
        <div className="onb-scroll onb-list onb-full">
          {VOICE_OPTIONS.map((voice) => {
            const active = voice.id === state.pickedVoiceId;
            return (
              <button
                key={voice.id}
                type="button"
                className={`onb-lang-row ${active ? "is-selected" : ""}`}
                style={active ? { background: `${accent}26`, borderColor: accent } : undefined}
                onClick={() => selectVoice(voice.id)}
              >
                <span className="onb-lang-native">{voice.name}</span>
                <span className="onb-lang-en">{voice.trait}</span>
                <span className="onb-row-check" style={{ color: accent }}>
                  {active ? "✓" : "▶"}
                </span>
              </button>
            );
          })}
        </div>
      )}

      <div className="onb-spacer" />
      <button
        type="button"
        className="onb-btn-gel"
        style={{ background: accent, color: "#000000" }}
        onClick={() => onAction({ type: "advancePreSignIn" })}
      >
        Power me up
      </button>
    </div>
  );
}

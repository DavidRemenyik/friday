import { useState } from "react";
import { EYE_COLOR_HEX, LANGUAGES } from "./catalog";
import { IntroHeader } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface StepProps {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

export function PickLanguageStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col">
      <IntroHeader
        title="Choose your language"
        subtitle="You can change this later in Settings."
      />
      <div className="onb-scroll onb-list">
        {LANGUAGES.map((lang) => {
          const selected = state.pickedAppLanguageCode === lang.code;
          return (
            <button
              key={lang.code}
              type="button"
              className={`onb-lang-row ${selected ? "is-selected" : ""}`}
              style={
                selected
                  ? { background: `${accent}26`, borderColor: `${accent}bb` }
                  : undefined
              }
              onClick={() => onAction({ type: "pickAppLanguage", code: lang.code })}
            >
              <span className="onb-lang-native">{lang.native}</span>
              {lang.native !== lang.english ? (
                <span className="onb-lang-en">{lang.english}</span>
              ) : null}
              {lang.rtl ? <span className="onb-rtl-badge">RTL</span> : null}
              <span className="onb-row-check" style={{ color: accent }}>
                {selected ? "✓" : ""}
              </span>
            </button>
          );
        })}
      </div>
      <div className="onb-btn-row">
        <button
          type="button"
          className="onb-btn-gel"
          onClick={() => onAction({ type: "advancePreSignIn" })}
        >
          Continue
        </button>
      </div>
    </div>
  );
}

export function PickVoiceLanguageStep({ state, onAction }: StepProps) {
  const [query, setQuery] = useState("");
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const needle = query.trim().toLowerCase();
  const filtered = needle
    ? LANGUAGES.filter(
        (l) =>
          l.native.toLowerCase().includes(needle) ||
          l.english.toLowerCase().includes(needle) ||
          l.code.toLowerCase().includes(needle),
      )
    : LANGUAGES;
  const isAuto = state.pickedVoiceLanguageCode === "auto";

  return (
    <div className="onb-step-col">
      <IntroHeader
        title="Choose the language you speak in"
        subtitle="This is the language you speak in day-to-day."
      />
      <button
        type="button"
        className={`onb-auto-card ${isAuto ? "is-selected" : ""}`}
        style={isAuto ? { background: `${accent}2b`, borderColor: accent } : undefined}
        onClick={() => onAction({ type: "pickVoiceLanguage", code: "auto" })}
      >
        <div>
          <div className="onb-lang-native">Any language you speak</div>
          <div className="onb-muted-xs">Auto-detects as you switch between languages</div>
        </div>
        <span className="onb-row-check" style={{ color: accent }}>
          {isAuto ? "✓" : ""}
        </span>
      </button>
      <input
        type="text"
        className="onb-input"
        placeholder="Search languages..."
        value={query}
        onChange={(e) => setQuery(e.target.value)}
      />
      <div className="onb-scroll onb-list">
        {filtered.map((lang) => {
          const selected = state.pickedVoiceLanguageCode === lang.code;
          return (
            <button
              key={lang.code}
              type="button"
              className={`onb-lang-row ${selected ? "is-selected" : ""}`}
              style={
                selected
                  ? { background: `${accent}26`, borderColor: `${accent}bb` }
                  : undefined
              }
              onClick={() => onAction({ type: "pickVoiceLanguage", code: lang.code })}
            >
              <span className="onb-lang-native">{lang.native}</span>
              {lang.native !== lang.english ? (
                <span className="onb-lang-en">{lang.english}</span>
              ) : null}
              <span className="onb-row-check" style={{ color: accent }}>
                {selected ? "✓" : ""}
              </span>
            </button>
          );
        })}
      </div>
      <div className="onb-btn-row">
        <button
          type="button"
          className="onb-btn-gel"
          onClick={() => onAction({ type: "advancePreSignIn" })}
        >
          Continue
        </button>
      </div>
    </div>
  );
}

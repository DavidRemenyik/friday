import { useState } from "react";
import {
  EYE_COLOR_HEX,
  EYE_COLOR_LABEL,
  SKILL_CATALOG,
  SKIP_PILLS,
  VOICE_OPTIONS,
} from "./catalog";
import { BrandMark, KeyCap, SpokenBubble } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

interface Props {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

const TOUR_BEATS = [
  "Okay, check this out. So, I live at the top of your screen. It looks like this.",
  "Friday includes Research Buddy and Shippy, plus the agents I made just for you.",
  "Hover me up top any time. Wherever you are, just hold Right Ctrl and talk to me. Good luck!",
] as const;

export function HomeTourNotchView({ state, onAction }: Props) {
  const [tab, setTab] = useState<"home" | "agents" | "skills">("agents");
  const beatIdx = Math.max(
    0,
    Math.min(TOUR_BEATS.length - 1, state.homeTourBeatIndex),
  );
  const isLast = beatIdx === TOUR_BEATS.length - 1;
  const enabledSkills = SKILL_CATALOG.filter((s) =>
    state.selectedSkillIds.includes(s.id),
  ).slice(0, 6);

  return (
    <div className="onb-panel onb-panel-hometour">
      <div className="onb-row-between">
        <div className="onb-row-gap">
          <BrandMark
            avatar={state.pickedEyeAvatar}
            color={state.pickedEyeColor}
            size={22}
            blinking={!state.cleanCaptureMode}
          />
          <strong>Friday</strong>
        </div>
        <div className="onb-segmented">
          {(["home", "agents", "skills"] as const).map((t) => (
            <button
              key={t}
              type="button"
              className={tab === t ? "is-active" : ""}
              onClick={() => setTab(t)}
            >
              {t === "home" ? "Home" : t === "agents" ? "agents" : "Skills"}
            </button>
          ))}
        </div>
      </div>

      {tab === "skills" ? (
        <div className="onb-skill-grid">
          {enabledSkills.map((skill) => (
            <div key={skill.id} className="onb-skill-card">
              <strong className="onb-skill-name">{skill.displayName}</strong>
              <span className="onb-skill-sub">{skill.category}</span>
            </div>
          ))}
        </div>
      ) : (
        <div className="onb-skill-grid">
          {state.starterAgents.map((agent) => (
            <div key={agent.id} className="onb-skill-card">
              <strong className="onb-skill-name">{agent.name}</strong>
              <span className="onb-muted-xs" style={{ color: agent.accentHex }}>
                {agent.role}
              </span>
              <span className="onb-skill-sub">{agent.oneLiner}</span>
            </div>
          ))}
        </div>
      )}

      <div className="onb-card">
        <p className="onb-card-body">{TOUR_BEATS[beatIdx]}</p>
        <div className="onb-row-between">
          <span className="onb-muted-xs">
            {beatIdx + 1} / {TOUR_BEATS.length}
          </span>
          <div className="onb-btn-row">
            {beatIdx > 0 ? (
              <button
                type="button"
                className="onb-btn-secondary onb-btn-compact"
                onClick={() =>
                  onAction({
                    type: "setHomeTour",
                    active: true,
                    beatIndex: beatIdx - 1,
                  })
                }
              >
                Back
              </button>
            ) : null}
            <button
              type="button"
              className="onb-btn-gel onb-btn-compact"
              onClick={() => {
                if (isLast) {
                  onAction({ type: "setHomeTour", active: false, beatIndex: 0 });
                  onAction({ type: "advanceTutorial" });
                } else {
                  onAction({
                    type: "setHomeTour",
                    active: true,
                    beatIndex: beatIdx + 1,
                  });
                }
              }}
            >
              {isLast ? "Finish Tour ✓" : "Next Beat →"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}

export function CompletedView({ state, onAction }: Props) {
  const [selectedPill, setSelectedPill] = useState<string | null>(null);
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const voiceName =
    VOICE_OPTIONS.find((v) => v.id === state.pickedVoiceId)?.name ??
    state.pickedVoiceId;
  const skillCount = state.selectedSkillIds.length;

  return (
    <div className="onb-panel onb-panel-done onb-center">
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={40}
        blinking={!state.cleanCaptureMode}
      />
      <h2 className="onb-title">You&apos;re all set!</h2>
      <p className="onb-subtitle">
        {state.skippedTour
          ? "skipped? very brave. god speed my friend. here if you need me, just hold right ctrl"
          : "that's it! i'm all yours now. hold right ctrl and im here. learn something new, get feedback on a design, spawn a research agent, whatever!"}
      </p>
      <KeyCap symbol="Ctrl" name="Right Ctrl" pressed={false} accent={accent} />

      {state.skippedTour ? (
        <div className="onb-full">
          <div className="onb-skill-grid">
            {SKIP_PILLS.map((pill) => (
              <button
                key={pill}
                type="button"
                className={`onb-skill-card ${selectedPill === pill ? "is-selected" : ""}`}
                style={selectedPill === pill ? { borderColor: accent } : undefined}
                onClick={() => setSelectedPill(pill)}
              >
                {pill}
              </button>
            ))}
          </div>
          {selectedPill ? <SpokenBubble text={selectedPill} accent={accent} /> : null}
        </div>
      ) : null}

      <div className="onb-done-pills">
        <div className="onb-summary-pill">
          <span className="onb-dot" style={{ background: accent }} />
          <div>
            <div className="onb-pill-label">Color</div>
            <div className="onb-pill-val">{EYE_COLOR_LABEL[state.pickedEyeColor]}</div>
          </div>
        </div>
        <div className="onb-summary-pill">
          <span style={{ color: accent }}>〰</span>
          <div>
            <div className="onb-pill-label">Voice</div>
            <div className="onb-pill-val">{voiceName}</div>
          </div>
        </div>
        <div className="onb-summary-pill">
          <span style={{ color: accent }}>▦</span>
          <div>
            <div className="onb-pill-label">Skills</div>
            <div className="onb-pill-val">
              {skillCount === 1 ? "1 skill" : `${skillCount} skills`}
            </div>
          </div>
        </div>
      </div>

      <button
        type="button"
        className="onb-btn-secondary"
        onClick={() => onAction({ type: "replay" })}
      >
        ↺ Replay the welcome tour
      </button>
    </div>
  );
}

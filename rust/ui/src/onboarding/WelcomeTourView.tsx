import { useEffect, useState } from "react";
import { EYE_COLOR_HEX, TUTORIAL_LABELS } from "./catalog";
import { KeyCap, SkipWinBack } from "./OnboardingChrome";
import {
  FinaleStep,
  isPracticeStep,
  PracticeFieldStep,
  RealGestureStep,
} from "./TourPracticeSteps";
import { FridayInterviewStep } from "./TourInterviewStep";
import {
  MicCheckStep,
  SpeakerCheckStep,
  VoiceHelloStep,
} from "./TourVoiceSteps";
import {
  TUTORIAL_STEPS,
  type OnboardingAction,
  type OnboardingState,
  type TutorialStep,
} from "./types";

interface Props {
  readonly state: OnboardingState;
  readonly step: TutorialStep;
  readonly onAction: (action: OnboardingAction) => void;
}

function footerHintFor(step: TutorialStep): string {
  switch (step) {
    case "textMode":
      return "tap Ctrl twice, quickly";
    case "fridayDrive":
      return "Esc stops driving";
    case "emailDraft":
      return "double-tap, then tap again";
    case "dictation":
      return "double-tap, talk, tap to send";
    case "editText":
      return "double-tap, type, Enter";
    case "drawToAsk":
      return "hold + drag circle";
    default:
      return "tap or hold to talk";
  }
}

export function WelcomeTourView({ state, step, onAction }: Props) {
  const [rightCtrlPressed, setRightCtrlPressed] = useState(false);
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const visibleSteps = TUTORIAL_STEPS.filter(
    (s) => s !== "fridayDrive" || state.canDrive,
  );
  const isCompleted = state.completedTutorialSteps.includes(step);

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.code === "ControlRight") setRightCtrlPressed(true);
    };
    const onKeyUp = (e: KeyboardEvent) => {
      if (e.code === "ControlRight") setRightCtrlPressed(false);
    };
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("keyup", onKeyUp);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("keyup", onKeyUp);
    };
  }, []);

  return (
    <div
      className={`onb-panel onb-panel-tour ${state.outOfTurnNotice ? "is-shaking" : ""}`}
    >
      <div className="onb-tour-top">
        <button
          type="button"
          className="onb-back-btn"
          disabled={step === "micCheck"}
          style={{ opacity: step === "micCheck" ? 0 : 1 }}
          onClick={() => onAction({ type: "backTutorial" })}
        >
          ‹ Back
        </button>

        <div className="onb-dots">
          {visibleSteps.map((item) => {
            const active = item === step;
            const itemIdx = TUTORIAL_STEPS.indexOf(item);
            const reached =
              itemIdx <= state.furthestTutorialStepIndex ||
              state.completedTutorialSteps.includes(item);
            return (
              <button
                key={item}
                type="button"
                className={`onb-dot-btn ${active ? "is-active" : ""}`}
                disabled={!reached}
                title={TUTORIAL_LABELS[item]}
                style={active ? { background: accent } : undefined}
                onClick={() => onAction({ type: "enterTutorial", step: item })}
              />
            );
          })}
        </div>

        <button
          type="button"
          className="onb-back-btn"
          onClick={() => onAction({ type: "openSkipWinBack" })}
        >
          Skip demo
        </button>
      </div>

      {state.outOfTurnNotice ? (
        <div className="onb-out-of-turn" style={{ borderColor: `${accent}66` }}>
          <span>✋ {state.outOfTurnNotice}</span>
          <button
            type="button"
            className="onb-btn-link"
            onClick={() => onAction({ type: "dismissOutOfTurn" })}
          >
            ✕
          </button>
        </div>
      ) : null}

      <div className="onb-tour-body">
        {step === "micCheck" ? <MicCheckStep state={state} onAction={onAction} /> : null}
        {step === "speakerCheck" ? <SpeakerCheckStep state={state} onAction={onAction} /> : null}
        {step === "voiceHello" ? <VoiceHelloStep state={state} onAction={onAction} /> : null}
        {step === "fridayInterview" ? (
          <FridayInterviewStep state={state} onAction={onAction} />
        ) : null}
        {step === "drawDemo" ||
        step === "drawHologram" ||
        step === "drawToAsk" ||
        step === "fridayDrive" ||
        step === "textMode" ? (
          <RealGestureStep step={step} state={state} isCompleted={isCompleted} />
        ) : null}
        {isPracticeStep(step) ? (
          <PracticeFieldStep
            key={step}
            step={step}
            state={state}
            isCompleted={isCompleted}
          />
        ) : null}
        {step === "finale" ? <FinaleStep state={state} onAction={onAction} /> : null}
      </div>

      <div className="onb-tour-footer">
        <div className="onb-row-gap">
          <KeyCap
            symbol="Ctrl"
            name={step === "textMode" ? "Ctrl ×2" : "Right Ctrl"}
            pressed={rightCtrlPressed}
            accent={accent}
          />
          <span className="onb-muted-xs">{footerHintFor(step)}</span>
        </div>
        <button
          type="button"
          className="onb-btn-gel onb-btn-compact"
          style={isCompleted ? { background: accent, color: "#000000" } : undefined}
          onClick={() => onAction({ type: "advanceTutorial" })}
        >
          {step === "finale"
            ? "You're all set"
            : isCompleted
              ? "Continue →"
              : "Next →"}
        </button>
      </div>

      {state.showSkipWinBack ? (
        <div className="onb-overlay-scrim">
          <SkipWinBack state={state} onAction={onAction} />
        </div>
      ) : null}
    </div>
  );
}

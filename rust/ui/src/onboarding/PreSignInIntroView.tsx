import { EYE_COLOR_HEX } from "./catalog";
import { HatchedAndVoiceStep, OpenFridayColorStep } from "./PreSignInAppearance";
import { PickLanguageStep, PickVoiceLanguageStep } from "./PreSignInCustomize";
import {
  FridayGetsLostStep,
  WhatIsFridayStep,
  WhereFridayLivesStep,
  WhereHeardAboutStep,
} from "./PreSignInOverview";
import {
  ReadyToStartStep,
  SkillSelectionStep,
  SubagentsStep,
} from "./PreSignInSetup";
import type { OnboardingAction, OnboardingState, PreSignInStep } from "./types";

export function PreSignInIntroView({
  state,
  step,
  onAction,
}: {
  readonly state: OnboardingState;
  readonly step: PreSignInStep;
  readonly onAction: (action: OnboardingAction) => void;
}) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div
      className="onb-panel onb-panel-intro"
      style={{ boxShadow: `0 18px 48px rgba(0,0,0,0.6), 0 0 28px ${accent}1c` }}
    >
      {step !== "whatIsFriday" ? (
        <div className="onb-topbar">
          <button
            type="button"
            className="onb-back-btn"
            onClick={() => onAction({ type: "backPreSignIn" })}
          >
            ‹ Back
          </button>
        </div>
      ) : null}
      {step === "whatIsFriday" ? <WhatIsFridayStep state={state} onAction={onAction} /> : null}
      {step === "whereFridayLives" ? (
        <WhereFridayLivesStep state={state} onAction={onAction} />
      ) : null}
      {step === "fridayGetsLost" ? (
        <FridayGetsLostStep state={state} onAction={onAction} />
      ) : null}
      {step === "whereHeardAbout" ? (
        <WhereHeardAboutStep state={state} onAction={onAction} />
      ) : null}
      {step === "pickLanguage" ? <PickLanguageStep state={state} onAction={onAction} /> : null}
      {step === "pickVoiceLanguage" ? (
        <PickVoiceLanguageStep state={state} onAction={onAction} />
      ) : null}
      {step === "openFriday" ? (
        <OpenFridayColorStep state={state} onAction={onAction} />
      ) : null}
      {step === "hatched" ? <HatchedAndVoiceStep state={state} onAction={onAction} /> : null}
      {step === "skillSelection" ? (
        <SkillSelectionStep state={state} onAction={onAction} />
      ) : null}
      {step === "subagents" ? <SubagentsStep state={state} onAction={onAction} /> : null}
      {step === "readyToStart" ? <ReadyToStartStep state={state} onAction={onAction} /> : null}
    </div>
  );
}

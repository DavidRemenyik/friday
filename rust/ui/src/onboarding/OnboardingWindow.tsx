import { useCallback, useEffect, useState } from "react";
import {
  applyLocalAction,
  dispatchOnboardingAction,
  loadOnboardingState,
  subscribeOnboardingState,
} from "./bridge";
import { createDefaultOnboardingState } from "./catalog";
import { CompletedView, HomeTourNotchView } from "./CompletedAndHomeTour";
import { SkipWinBack, StepJumperBar } from "./OnboardingChrome";
import { NotchPermissionsView, TourInviteView } from "./PermissionsAndInvite";
import { PreSignInIntroView } from "./PreSignInIntroView";
import {
  JUMP_STEPS,
  type JumpStep,
  type OnboardingAction,
  type OnboardingState,
} from "./types";
import { WelcomeTourView } from "./WelcomeTourView";

function parseInitialParams(base: OnboardingState): OnboardingState {
  if (typeof window === "undefined") return base;
  const params = new URLSearchParams(window.location.search);
  const clean = params.get("clean") === "1";
  const jumper = params.get("jumper") === "1";
  const stepParam = params.get("step");
  let next: OnboardingState = {
    ...base,
    cleanCaptureMode: clean || base.cleanCaptureMode,
    showStepJumper: jumper && !clean,
  };
  if (stepParam && (JUMP_STEPS as readonly string[]).includes(stepParam)) {
    next = applyLocalAction(next, { type: "jump", step: stepParam as JumpStep });
  }
  return next;
}

export function OnboardingWindow() {
  const [state, setState] = useState<OnboardingState>(() =>
    parseInitialParams(createDefaultOnboardingState()),
  );

  useEffect(() => {
    let active = true;
    void loadOnboardingState().then((loaded) => {
      if (active) setState(parseInitialParams(loaded));
    });
    let unlisten: (() => void) | null = null;
    void subscribeOnboardingState((next) => {
      if (active) setState(next);
    }).then((fn) => {
      unlisten = fn;
    });
    return () => {
      active = false;
      if (unlisten) unlisten();
    };
  }, []);

  const handleAction = useCallback((action: OnboardingAction) => {
    setState((prev) => {
      void dispatchOnboardingAction(prev, action).then((updated) => {
        setState(updated);
      });
      return applyLocalAction(prev, action);
    });
  }, []);

  const isTutorial = state.stage.kind === "tutorial";

  return (
    <div className="onb-root">
      <div className="onb-stage-host">
        {state.stage.kind === "preSignIn" ? (
          <PreSignInIntroView
            state={state}
            step={state.stage.step}
            onAction={handleAction}
          />
        ) : null}
        {state.stage.kind === "notchPermissions" ? (
          <NotchPermissionsView state={state} onAction={handleAction} />
        ) : null}
        {state.stage.kind === "tourInvite" ? (
          <TourInviteView state={state} onAction={handleAction} />
        ) : null}
        {state.stage.kind === "tutorial" ? (
          <WelcomeTourView
            state={state}
            step={state.stage.step}
            onAction={handleAction}
          />
        ) : null}
        {state.stage.kind === "completed" ? (
          <CompletedView state={state} onAction={handleAction} />
        ) : null}

        {state.showSkipWinBack && !isTutorial ? (
          <div className="onb-overlay-scrim">
            <SkipWinBack state={state} onAction={handleAction} />
          </div>
        ) : null}

        {state.homeTourActive ? (
          <div className="onb-overlay-scrim">
            <HomeTourNotchView state={state} onAction={handleAction} />
          </div>
        ) : null}
      </div>

      {state.showStepJumper && !state.cleanCaptureMode ? (
        <StepJumperBar state={state} onAction={handleAction} />
      ) : null}
    </div>
  );
}

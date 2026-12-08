import { describe, expect, test } from "bun:test";
import {
  applyLocalAction,
  currentJumpStep,
  expectedGestureForStep,
} from "./bridge";
import { createDefaultOnboardingState } from "./catalog";
import {
  JUMP_STEPS,
  PRE_SIGN_IN_STEPS,
  TUTORIAL_STEPS,
  type OnboardingState,
  type TutorialStep,
} from "./types";

describe("onboarding state reducer", () => {
  test("walks all 11 pre-sign-in steps into notchPermissions and tourInvite", () => {
    let state = createDefaultOnboardingState();
    expect(state.stage).toEqual({ kind: "preSignIn", step: "whatIsFriday" });

    for (const expected of PRE_SIGN_IN_STEPS.slice(1)) {
      state = applyLocalAction(state, { type: "advancePreSignIn" });
      expect(state.stage).toEqual({ kind: "preSignIn", step: expected });
    }

    state = applyLocalAction(state, { type: "backPreSignIn" });
    expect(state.stage).toEqual({ kind: "preSignIn", step: "subagents" });

    state = applyLocalAction(state, { type: "advancePreSignIn" });
    state = applyLocalAction(state, { type: "advancePreSignIn" });
    expect(state.stage).toEqual({ kind: "notchPermissions" });
    expect(state.isSignedIn).toBe(true);

    for (let i = 0; i < 4; i += 1) {
      state = applyLocalAction(state, {
        type: "advancePermission",
        simulateGrant: true,
      });
    }
    expect(state.stage).toEqual({ kind: "tourInvite" });
    expect(state.grantedPermissions).toEqual([
      "microphone",
      "screenRecording",
      "accessibility",
    ]);
  });

  test("rejects off-step gestures with outOfTurnNotice and completes only on matching gesture", () => {
    const cases: readonly (readonly [TutorialStep, string, string])[] = [
      ["drawDemo", "circle", "draw"],
      ["drawHologram", "tap", "draw"],
      ["drawToAsk", "draw", "circle"],
      ["fridayDrive", "draw", "drive"],
      ["emailDraft", "dictate", "tap"],
      ["dictation", "twice", "dictate"],
      ["editText", "dictate", "twice"],
    ];

    for (const [step, wrong, right] of cases) {
      let state = applyLocalAction(createDefaultOnboardingState(), {
        type: "jump",
        step,
      });
      expect(expectedGestureForStep(step)).toBe(right);

      state = applyLocalAction(state, { type: "noteGesture", gestureId: wrong });
      expect(state.completedTutorialSteps.includes(step)).toBe(false);
      expect(state.outOfTurnNotice === null).toBe(false);

      state = applyLocalAction(state, { type: "noteGesture", gestureId: right });
      expect(state.completedTutorialSteps.includes(step)).toBe(true);
      expect(state.outOfTurnNotice).toBe(null);
    }
  });

  test("skips fridayDrive during tutorial advance when canDrive is false", () => {
    let state = applyLocalAction(createDefaultOnboardingState(), {
      type: "jump",
      step: "drawToAsk",
    });
    state = applyLocalAction(state, { type: "advanceTutorial" });
    expect(state.stage).toEqual({ kind: "tutorial", step: "textMode" });

    let drivable = { ...state, canDrive: true };
    drivable = applyLocalAction(drivable, { type: "jump", step: "drawToAsk" });
    drivable = applyLocalAction(drivable, { type: "advanceTutorial" });
    expect(drivable.stage).toEqual({ kind: "tutorial", step: "fridayDrive" });
  });

  test("blocks toggling unavailable skills and jumps cleanly across all 28 matrix steps", () => {
    let state: OnboardingState = {
      ...createDefaultOnboardingState(),
      unavailableSkillIds: ["notion"],
    };
    const before = state.selectedSkillIds;
    state = applyLocalAction(state, { type: "toggleSkill", skillId: "notion" });
    expect(state.selectedSkillIds).toEqual(before);

    expect(JUMP_STEPS.length).toBe(28);
    expect(PRE_SIGN_IN_STEPS.length).toBe(11);
    expect(TUTORIAL_STEPS.length).toBe(13);

    for (const step of JUMP_STEPS) {
      state = applyLocalAction(state, { type: "jump", step });
      expect(currentJumpStep(state)).toBe(step);
    }
  });

  test("subagents step opts out cleanly and resets opt-out on default Continue", () => {
    let state = applyLocalAction(createDefaultOnboardingState(), {
      type: "jump",
      step: "subagents",
    });
    expect(state.fridayChatOptedOut).toBe(false);

    state = applyLocalAction(state, { type: "optOutSubagents" });
    expect(state.fridayChatOptedOut).toBe(true);
    expect(state.stage).toEqual({ kind: "preSignIn", step: "readyToStart" });

    state = applyLocalAction(state, { type: "backPreSignIn" });
    state = applyLocalAction(state, { type: "advancePreSignIn" });
    expect(state.fridayChatOptedOut).toBe(false);
    expect(state.stage).toEqual({ kind: "preSignIn", step: "readyToStart" });
  });
});

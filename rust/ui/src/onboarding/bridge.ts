import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { createDefaultOnboardingState } from "./catalog";
import { applyLocalAction } from "./reducer";
import type { OnboardingAction, OnboardingState } from "./types";

export { applyLocalAction, currentJumpStep, expectedGestureForStep } from "./reducer";

function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export async function loadOnboardingState(): Promise<OnboardingState> {
  if (!isTauriRuntime()) return createDefaultOnboardingState();
  return invoke<OnboardingState>("onboarding_state");
}

export async function dispatchOnboardingAction(
  current: OnboardingState,
  action: OnboardingAction,
): Promise<OnboardingState> {
  if (!isTauriRuntime()) return applyLocalAction(current, action);
  return invoke<OnboardingState>("onboarding_action", { action });
}

export async function subscribeOnboardingState(
  onUpdate: (next: OnboardingState) => void,
): Promise<() => void> {
  if (!isTauriRuntime()) return () => {};
  const unlisten = await listen<OnboardingState>("onboarding-state", (event) => {
    onUpdate(event.payload);
  });
  return unlisten;
}

let activeAudio: HTMLAudioElement | null = null;

export async function playVoicePreview(voiceId: string, cleanMode: boolean): Promise<void> {
  if (cleanMode || !isTauriRuntime()) return;
  if (activeAudio) {
    activeAudio.pause();
    activeAudio = null;
  }
  const dataUrl = await invoke<string>("onboarding_voice_preview", { voiceId });
  const audio = new Audio(dataUrl);
  audio.volume = 0.85;
  activeAudio = audio;
  await audio.play();
}

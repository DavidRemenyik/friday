import { useEffect, type Dispatch, type SetStateAction } from "react";
import type { AppState } from "./appState";
import { demoSpeechLevel, type DemoConfig } from "./demoParams";

export function useDemoAudioSimulation(
  enabled: boolean,
  demo: DemoConfig | null,
  setState: Dispatch<SetStateAction<AppState>>,
): void {
  useEffect(() => {
    if (!enabled || !demo || !demo.simulateAudio) return;
    if (demo.state.phase !== "listening" && demo.state.phase !== "speaking") return;
    if (demo.state.phase === "listening" && demo.state.micClosed) return;

    let simTime = 0;
    const id = window.setInterval(() => {
      simTime += 0.05;
      setState((prev) => {
        if (prev.phase === "listening") {
          return {
            ...prev,
            micLevel: prev.micClosed ? 0 : demoSpeechLevel(simTime, 0.4),
            outLevel: 0,
          };
        }
        if (prev.phase === "speaking") {
          return {
            ...prev,
            micLevel: 0,
            outLevel: demoSpeechLevel(simTime, 2.1),
          };
        }
        return prev;
      });
    }, 50);

    return () => window.clearInterval(id);
  }, [enabled, demo, setState]);
}

export function applyDemoChatSend(prev: AppState, text: string): AppState {
  return {
    ...prev,
    chat: [...prev.chat, { id: `u-${Date.now()}`, fromUser: true, text }],
    chatReplying: true,
    chatStreaming: false,
    chatAction: "Checking open windows…",
  };
}

export function applyDemoChatReply(prev: AppState): AppState {
  return {
    ...prev,
    chatReplying: false,
    chatStreaming: false,
    chatAction: "",
    chat: [
      ...prev.chat,
      {
        id: `f-${Date.now()}`,
        fromUser: false,
        text: "Got it — I checked your open windows and updated your notes.",
      },
    ],
  };
}

export function applyDemoCreateProject(
  prev: AppState,
  name: string,
): { readonly next: AppState; readonly path: string } {
  const path = `~/projects/${name}`;
  const letters = name
    .split(/[\s_-]+/)
    .filter((segment) => segment.length > 0)
    .slice(0, 2)
    .map((segment) => segment[0]?.toUpperCase() ?? "")
    .join("");
  const next: AppState = {
    ...prev,
    projects: [
      ...prev.projects,
      { title: name, path, letters: letters || "NP", color: "sky" },
    ],
    dropProjectPath: path,
    projectPickerOpen: false,
  };
  return { next, path };
}

export function applyDemoRemovePrompt(prev: AppState, id: string): AppState {
  return {
    ...prev,
    prompts: prev.prompts.filter((p) => p.id !== id),
    localAgentPrompts: prev.localAgentPrompts.filter((p) => p.id !== id),
  };
}

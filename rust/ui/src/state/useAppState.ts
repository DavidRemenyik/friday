import { listen } from "@tauri-apps/api/event";
import { useEffect, useMemo, useState } from "react";
import {
  DEFAULT_APP_STATE,
  parseAppState,
  type AppState,
  type DropAction,
} from "./appState";
import { demoSpeechLevel, parseDemoQuery } from "./demoParams";

export interface AppStateHandle {
  readonly state: AppState;
  readonly isTauri: boolean;
  readonly forcedHover: boolean;
  readonly forcedHoverAction: DropAction | null;
  readonly forceBriefError: boolean;
  readonly dismissNudge: () => void;
}

export function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export function useAppState(): AppStateHandle {
  const tauri = useMemo(() => isTauriRuntime(), []);
  const demo = useMemo(
    () => (tauri ? null : parseDemoQuery(window.location.search)),
    [tauri],
  );

  const [state, setState] = useState<AppState>(() =>
    demo ? demo.state : DEFAULT_APP_STATE,
  );

  useEffect(() => {
    if (!tauri) return;
    let active = true;
    let unlisten: (() => void) | null = null;

    void listen<unknown>("app-state", (event) => {
      if (!active) return;
      setState((prev) => parseAppState(event.payload, prev));
    }).then((fn) => {
      if (active) {
        unlisten = fn;
      } else {
        fn();
      }
    });

    return () => {
      active = false;
      unlisten?.();
    };
  }, [tauri]);

  useEffect(() => {
    if (tauri || !demo || !demo.simulateAudio) return;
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
  }, [tauri, demo]);

  const dismissNudge = () => {
    setState((prev) => (prev.nudge === "" ? prev : { ...prev, nudge: "" }));
  };

  return {
    state,
    isTauri: tauri,
    forcedHover: demo?.forcedHover ?? false,
    forcedHoverAction: demo?.forcedHoverAction ?? null,
    forceBriefError: demo?.forceBriefError ?? false,
    dismissNudge,
  };
}

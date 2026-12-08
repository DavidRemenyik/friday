import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { useEffect, useState } from "react";
import { resolveDropGlassSurface } from "../drop/glassStyle";
import { FridayFace } from "../face/FridayFace";
import { useReducedMotion } from "../island/useReducedMotion";
import { useAppState } from "../state/useAppState";
import {
  buildFieldFaceInputs,
  computeFieldFaceGaze,
  DEFAULT_WRITER_UI,
  parseWriterUiSnapshot,
  type FieldFaceSnapshot,
} from "./writerTypes";

function initialFaceFromSearch(): FieldFaceSnapshot {
  if (typeof window === "undefined") return DEFAULT_WRITER_UI.fieldFace;
  const params = new URLSearchParams(window.location.search);
  const phase = params.get("phase");
  if (!phase) return DEFAULT_WRITER_UI.fieldFace;
  return parseWriterUiSnapshot({
    mode: { kind: "hidden" },
    fieldFace: {
      visible: true,
      phase,
      micLevel: phase === "listening" ? 0.5 : 0,
      outLevel: phase === "speaking" ? 0.7 : 0,
    },
  }).fieldFace;
}

function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export function FieldFaceOverlay() {
  const { state } = useAppState();
  const reduceMotion = useReducedMotion();
  const [face, setFace] = useState<FieldFaceSnapshot>(initialFaceFromSearch);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let active = true;
    void invoke<unknown>("writer_state")
      .then((raw) => {
        if (active) setFace(parseWriterUiSnapshot(raw).fieldFace);
      })
      .catch(() => undefined);
    const unlisten = listen<unknown>("writer-state", (event) => {
      setFace(parseWriterUiSnapshot(event.payload).fieldFace);
    });
    return () => {
      active = false;
      void unlisten.then((fn) => fn());
    };
  }, []);

  if (!face.visible) return null;

  const surface = resolveDropGlassSurface(state.glass, state.appearance);
  const center = face.anchor
    ? {
        x: Math.max(2, face.anchor.x - 44) + 19,
        y: face.anchor.y + Math.min(face.anchor.height, 30) / 2,
      }
    : { x: 19, y: 13 };
  const gaze = computeFieldFaceGaze(face, center);

  return (
    <div className="field-face-stage">
      <div
        className={
          surface.useBlur
            ? "field-face-pill drop-bubble--glass"
            : "field-face-pill"
        }
        style={{
          backgroundColor: surface.backgroundColor,
          boxShadow: surface.boxShadow,
        }}
      >
        <FridayFace
          inputs={buildFieldFaceInputs(face)}
          width={30}
          height={22}
          avatar={state.face.avatar}
          color={state.face.color}
          mood={state.face.mood}
          isLight={state.appearance === "light"}
          reduceMotion={reduceMotion}
          gazeOverride={gaze}
        />
      </div>
    </div>
  );
}

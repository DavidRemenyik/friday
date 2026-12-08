import { describe, expect, test } from "bun:test";
import {
  buildFieldFaceInputs,
  computeFieldFaceGaze,
  DEFAULT_WRITER_UI,
  deriveWriterLayout,
  parseWriterUiSnapshot,
} from "./writerTypes";

describe("parseWriterUiSnapshot", () => {
  test("falls back to hidden defaults on malformed payloads", () => {
    expect(parseWriterUiSnapshot(null)).toEqual(DEFAULT_WRITER_UI);
    expect(parseWriterUiSnapshot({ mode: { kind: "unknown" } })).toEqual(
      DEFAULT_WRITER_UI,
    );
  });

  test("parses edit, clarify, thinking, and status modes with fieldFace state", () => {
    const clarify = parseWriterUiSnapshot({
      mode: {
        kind: "edit",
        hint: "Enter to apply · Hold Right Ctrl to dictate",
        listening: true,
        transcribing: false,
        micLevel: 0.62,
        clarifyMessages: [{ fromUser: true, text: "reply to alex" }],
        clarifyQuestion: "11:00 or 2:30?",
      },
      anchor: { x: 100, y: 200, width: 320, height: 40 },
      fieldFace: {
        visible: true,
        anchor: { x: 100, y: 200, width: 320, height: 40 },
        caret: { x: 140, y: 220 },
        phase: "listening",
        micClosed: false,
        micLevel: 0.62,
        outLevel: 0,
      },
    });
    expect(clarify.mode.kind).toBe("edit");
    if (clarify.mode.kind === "edit") {
      expect(clarify.mode.clarifyQuestion).toBe("11:00 or 2:30?");
      expect(clarify.mode.clarifyMessages).toEqual([
        { fromUser: true, text: "reply to alex" },
      ]);
      expect(clarify.mode.micLevel).toBe(0.62);
    }
    expect(clarify.fieldFace.visible).toBe(true);
    expect(clarify.fieldFace.phase).toBe("listening");

    const status = parseWriterUiSnapshot({
      mode: { kind: "status", text: "Friday doesn’t read password fields." },
    });
    expect(status.mode).toEqual({
      kind: "status",
      text: "Friday doesn’t read password fields.",
    });
  });
});

describe("writer layout and field face helpers", () => {
  test("distinguishes edit bar zero-input submit from clarify required reply", () => {
    const edit = deriveWriterLayout(
      {
        kind: "edit",
        hint: "This draft · Hold Right Ctrl to dictate",
        listening: false,
        transcribing: false,
        micLevel: 0,
        clarifyMessages: [],
        clarifyQuestion: null,
      },
      "",
    );
    expect(edit.width).toBe(320);
    expect(edit.canSubmit).toBe(true);

    const clarifyEmpty = deriveWriterLayout(
      {
        kind: "edit",
        hint: "Enter to apply · Hold Right Ctrl to dictate",
        listening: false,
        transcribing: false,
        micLevel: 0,
        clarifyMessages: [],
        clarifyQuestion: "Formal or casual?",
      },
      "   ",
    );
    expect(clarifyEmpty.width).toBe(340);
    expect(clarifyEmpty.isClarifying).toBe(true);
    expect(clarifyEmpty.canSubmit).toBe(false);
  });

  test("builds awake face inputs and bounded gaze toward the caret", () => {
    const face = {
      visible: true,
      anchor: { x: 100, y: 200, width: 300, height: 30 },
      caret: { x: 460, y: 215 },
      phase: "speaking" as const,
      micClosed: false,
      micLevel: 0,
      outLevel: 0.7,
    };
    const inputs = buildFieldFaceInputs(face);
    expect(inputs.awake).toBe(true);
    expect(inputs.phase).toBe("speaking");
    expect(inputs.outLevel).toBe(0.7);

    const gaze = computeFieldFaceGaze(face, { x: 75, y: 215 });
    expect(gaze !== null).toBe(true);
    if (gaze) {
      expect(gaze.x).toBeCloseTo(1, 5);
      expect(gaze.y).toBeCloseTo(0, 5);
    }
  });
});

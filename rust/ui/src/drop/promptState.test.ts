import { describe, expect, test } from "bun:test";
import type { IslandPromptItem, PromptQuestion } from "../state/appState";
import {
  buildPromptSubmission,
  canSubmitPrompt,
  createPromptDraftState,
  formattedAnswerSummary,
  setPromptQuestionText,
  togglePromptOption,
} from "./promptState";

const singleQ: PromptQuestion = {
  id: "mode",
  header: "Mode",
  question: "Pick one?",
  options: [
    { label: "Fast", description: "" },
    { label: "Safe", description: "" },
  ],
  multiSelect: false,
};

const multiQ: PromptQuestion = {
  id: "extras",
  header: "Extras",
  question: "Pick any?",
  options: [
    { label: "Logs", description: "" },
    { label: "Haptics", description: "" },
  ],
  multiSelect: true,
};

const agentQuestionItem: IslandPromptItem = {
  id: "req-99",
  kind: "agentQuestion",
  agent: "omo",
  sessionID: "s1",
  sessionTitle: "Build",
  cwd: "/repo",
  surface: "mac",
  preview: "Pick one?",
  summary: "",
  questions: [singleQ, multiQ],
  createdAt: "2026-12-07T12:00:00Z",
};

describe("promptState workflow", () => {
  test("handles single-select replacement/deselect and multi-select toggles", () => {
    let draft = createPromptDraftState("req-99");
    expect(canSubmitPrompt(draft, agentQuestionItem, "")).toBe(false);

    draft = togglePromptOption(draft, singleQ, "Fast");
    draft = togglePromptOption(draft, singleQ, "Safe");
    expect(draft.answers["mode"]?.selected).toEqual(["Safe"]);

    draft = togglePromptOption(draft, singleQ, "Safe");
    expect(draft.answers["mode"]?.selected).toEqual([]);

    draft = togglePromptOption(draft, multiQ, "Logs");
    draft = togglePromptOption(draft, multiQ, "Haptics");
    expect(draft.answers["extras"]?.selected).toEqual(["Logs", "Haptics"]);

    draft = togglePromptOption(draft, multiQ, "Logs");
    expect(draft.answers["extras"]?.selected).toEqual(["Haptics"]);
  });

  test("builds trimmed submissions and allows empty submit only in Ask Friday mode for agent prompts", () => {
    let draft = createPromptDraftState("req-99");
    expect(canSubmitPrompt({ ...draft, replyMode: "askFriday" }, agentQuestionItem, "")).toBe(true);

    const fridayItem: IslandPromptItem = {
      ...agentQuestionItem,
      kind: "fridayQuestion",
    };
    expect(canSubmitPrompt({ ...draft, replyMode: "askFriday" }, fridayItem, "")).toBe(false);

    draft = togglePromptOption(draft, singleQ, "Safe");
    draft = togglePromptOption(draft, multiQ, "Logs");
    draft = setPromptQuestionText(draft, "extras", "  verbose  ");
    draft = { ...draft, noteDraft: "  ship it  " };

    expect(formattedAnswerSummary(draft, multiQ)).toBe("Logs — verbose");
    expect(formattedAnswerSummary(createPromptDraftState("req-99"), singleQ)).toBe("Skipped");

    const submission = buildPromptSubmission(draft, agentQuestionItem, "");
    expect(submission).toEqual({
      itemID: "req-99",
      mode: "direct",
      answers: {
        mode: { selected: ["Safe"], text: "" },
        extras: { selected: ["Logs"], text: "verbose" },
      },
      text: "ship it",
    });

    const fridaySub = buildPromptSubmission(
      { ...draft, replyMode: "askFriday" },
      fridayItem,
      "",
    );
    expect(fridaySub.mode).toBe("direct");
  });
});

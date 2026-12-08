import { describe, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import type { IslandPromptItem } from "../state/appState";
import { ISLAND_PALETTE_DARK } from "../theme/tokens";
import { ComposerTrailingControls } from "./DropComposerControls";
import { DropPromptHeader } from "./DropPromptHeader";

const issuePrompt: IslandPromptItem = {
  id: "issue-1",
  kind: "fridayQuestion",
  agent: "Friday",
  sessionID: "",
  sessionTitle: "",
  cwd: "",
  surface: "desktop",
  preview: "Open this GitHub issue?",
  summary: "",
  questions: [
    {
      id: "file",
      header: "GitHub Issue",
      question: "Open this GitHub issue?",
      options: [
        { label: "Open issue", description: "" },
        { label: "Cancel", description: "" },
      ],
      multiSelect: false,
    },
  ],
  createdAt: "2026-12-08T12:00:00Z",
};

const finishedPrompt: IslandPromptItem = {
  ...issuePrompt,
  id: "fin-1",
  kind: "agentFinished",
  agent: "omo",
  questions: [],
};

describe("DropPromptHeader Cancel all button", () => {
  test("renders Cancel all only when 2+ prompts are queued", () => {
    const single = renderToStaticMarkup(
      <DropPromptHeader
        sourceLabel="Friday"
        accent="#40d67a"
        palette={ISLAND_PALETTE_DARK}
        totalCount={1}
        currentIndex={0}
        showLeaveUnread={false}
        onSelectIndex={() => {}}
        onDismiss={() => {}}
        onDismissAll={() => {}}
      />,
    );
    expect(single.includes("drop-prompt-cancel-all")).toBe(false);
    expect(single.includes("Cancel all")).toBe(false);

    const multiple = renderToStaticMarkup(
      <DropPromptHeader
        sourceLabel="Friday"
        accent="#40d67a"
        palette={ISLAND_PALETTE_DARK}
        totalCount={3}
        currentIndex={0}
        showLeaveUnread={false}
        onSelectIndex={() => {}}
        onDismiss={() => {}}
        onDismissAll={() => {}}
      />,
    );
    expect(multiple.includes("drop-prompt-cancel-all")).toBe(true);
    expect(multiple.includes("Cancel all")).toBe(true);
    expect(multiple.includes("1/3")).toBe(true);
  });
});

describe("ComposerTrailingControls final review Send pill", () => {
  test("renders labeled Send capsule pill on final review step and circle send on non-question prompts", () => {
    const reviewStep = renderToStaticMarkup(
      <ComposerTrailingControls
        activePrompt={issuePrompt}
        hasQuestions={true}
        promptStepIndex={1}
        isFinalStep={true}
        activeQuestionAnswered={true}
        promptReplyMode="direct"
        promptAccent="#40d67a"
        canSendChat={false}
        canSubmitPrompt={true}
        onSendChat={() => {}}
        onPromptStepBack={() => {}}
        onPromptStepNext={() => {}}
        onPromptSubmit={() => {}}
      />,
    );
    expect(reviewStep.includes("drop-prompt-send-btn drop-prompt-send-btn--ready")).toBe(true);
    expect(reviewStep.includes(">Send<")).toBe(true);

    const finishedReply = renderToStaticMarkup(
      <ComposerTrailingControls
        activePrompt={finishedPrompt}
        hasQuestions={false}
        promptStepIndex={0}
        isFinalStep={true}
        activeQuestionAnswered={false}
        promptReplyMode="direct"
        promptAccent="#40d67a"
        canSendChat={false}
        canSubmitPrompt={true}
        onSendChat={() => {}}
        onPromptStepBack={() => {}}
        onPromptStepNext={() => {}}
        onPromptSubmit={() => {}}
      />,
    );
    expect(finishedReply.includes("drop-send-btn drop-send-btn--ready")).toBe(true);
    expect(finishedReply.includes("drop-prompt-send-btn")).toBe(false);
  });
});

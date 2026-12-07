import { describe, expect, test } from "bun:test";
import { DEFAULT_APP_STATE, type IslandPromptItem } from "../state/appState";
import { resolveIslandLayout } from "../island/layout";
import {
  buildDropBubbleItems,
  computeColumnWidth,
  computeMaxStackHeight,
  computeReservedStackHeight,
} from "./dropSizing";

const basePrompt: IslandPromptItem = {
  id: "p1",
  kind: "agentFinished",
  agent: "omo",
  sessionID: "sess-1",
  sessionTitle: "Build",
  cwd: "/repo/FRIDAY",
  surface: "mac",
  preview: "Build 266 uploaded.",
  summary: "Build 266 uploaded to TestFlight.",
  questions: [],
  createdAt: "2026-12-07T12:00:00Z",
};

describe("computeColumnWidth (MiniChatSizing parity)", () => {
  test("buckets short/multi finished prompts and compact/long questions to exact Swift widths", () => {
    const multiFinished: IslandPromptItem = {
      ...basePrompt,
      id: "p2",
      summary:
        "- Mac app fixed and relaunched with accurate idle detection.\n- Gateway push routes are live on Cloud Run.\n- iOS build 266 is uploaded to TestFlight with Push enabled.\n- Zero context bloat verified.",
    };
    const compactQuestion: IslandPromptItem = {
      ...basePrompt,
      id: "q1",
      kind: "agentQuestion",
      summary: "",
      questions: [
        {
          id: "mode",
          header: "Mode",
          question: "Pick mode?",
          options: [
            { label: "Fast", description: "" },
            { label: "Safe", description: "" },
          ],
          multiSelect: false,
        },
      ],
    };
    const longQuestion: IslandPromptItem = {
      ...basePrompt,
      id: "q2",
      kind: "agentQuestion",
      summary: "Detailed context",
      questions: [
        {
          id: "sync",
          header: "Conflict Policy",
          question:
            "How should we handle conflicting offline edits across Mac and iPhone when both devices reconnect after working independently for several hours?",
          options: [
            {
              label: "Merge by UUID",
              description:
                "Preserves every turn chronologically and deduplicates cleanly across both devices.",
            },
            { label: "Fork branch", description: "Creates a sibling thread." },
            { label: "Last writer wins", description: "Saves backup first." },
            { label: "Ask each time", description: "Prompts user per conflict." },
          ],
          multiSelect: false,
        },
      ],
    };

    expect(
      computeColumnWidth({ chat: [], nudge: "", prompt: basePrompt, windowWidth: 1440 }),
    ).toBe(316);
    expect(
      computeColumnWidth({ chat: [], nudge: "", prompt: multiFinished, windowWidth: 1440 }),
    ).toBe(436);
    expect(
      computeColumnWidth({ chat: [], nudge: "", prompt: compactQuestion, windowWidth: 1440 }),
    ).toBe(376);
    expect(
      computeColumnWidth({ chat: [], nudge: "", prompt: longQuestion, windowWidth: 1440 }),
    ).toBe(456);
    expect(
      computeColumnWidth({ chat: [], nudge: "", prompt: longQuestion, windowWidth: 380 }),
    ).toBe(332);
  });

  test("scales compose drop width and ear radius for notchless top edge", () => {
    const layout = resolveIslandLayout(
      {
        ...DEFAULT_APP_STATE,
        chat: [{ id: "1", fromUser: false, text: "a".repeat(120) }],
      },
      {
        isHovered: false,
        isPointerOver: true,
        isComposing: true,
        measuredComposerHeight: 54,
        showsBriefError: false,
        windowWidth: 720,
        windowHeight: 420,
      },
    );
    expect(layout.canvasMode).toBe("compose");
    expect(layout.earRadius).toBe(11);
    expect(layout.outerCornerRadius).toBe(22);
    expect(layout.bubbleColumnWidth).toBe(372);
    expect(layout.dropWidth).toBe(394);
    expect(layout.dropHeight).toBe(54);
  });
});

describe("stack height and bubble assembly", () => {
  test("computes max and reserved stack heights without dead space", () => {
    const macMax = computeMaxStackHeight(88, 900);
    expect(macMax).toBe(580);
    expect(computeMaxStackHeight(48, 420)).toBe(336);
    expect(computeMaxStackHeight(74, 680)).toBe(570);
    expect(computeReservedStackHeight(0, macMax, false)).toBe(0);
    expect(computeReservedStackHeight(0, macMax, true)).toBe(164);
    expect(computeReservedStackHeight(92, macMax, true)).toBe(92);
    expect(computeReservedStackHeight(900, macMax, true)).toBe(macMax);
  });

  test("appends proactive nudge unless an identical assistant message already exists", () => {
    const withNudge = buildDropBubbleItems(
      [{ id: "1", fromUser: true, text: "Hi" }],
      "Gate changed to B14",
    );
    expect(withNudge.map((b) => [b.id, b.isNudge])).toEqual([
      ["1", false],
      ["proactive-nudge", true],
    ]);

    const deduped = buildDropBubbleItems(
      [{ id: "2", fromUser: false, text: "Gate changed to B14" }],
      "Gate changed to B14",
    );
    expect(deduped.length).toBe(1);
  });
});

import { describe, expect, test } from "bun:test";
import { parseMarkdownBlocks } from "./markdownBlocks";
import { shouldStartFreshDropChat } from "./useDropCompose";

describe("parseMarkdownBlocks (commit 42b0a8e markdown parity)", () => {
  test("parses heading, bullet list, fenced code block, rule, and paragraph", () => {
    const sample =
      "Yes, it's open in your second Chrome tab.\n\n### To revert the file\n* **Whole file:** press `Space g h R`\n* **One hunk:** press `Space g h r`\n\n```vim\n:e!\n```\n\n---\n\nPress **u** to undo step by step.";
    const blocks = parseMarkdownBlocks(sample);
    expect(blocks.map((b) => b.kind)).toEqual([
      "paragraph",
      "heading",
      "list",
      "code",
      "rule",
      "paragraph",
    ]);
    const heading = blocks[1];
    expect(heading?.kind === "heading" && heading.level).toBe(3);
    expect(heading?.kind === "heading" && heading.text).toBe("To revert the file");
    const code = blocks[3];
    expect(code?.kind === "code" && code.language).toBe("vim");
    expect(code?.kind === "code" && code.text).toBe(":e!");
  });

  test("parses tables, blockquotes, and task lists", () => {
    const text =
      "> Important note\n\n- [x] Done item\n- [ ] Open item\n\n| Name | Status |\n| --- | --- |\n| Chat | Ready |";
    const blocks = parseMarkdownBlocks(text);
    expect(blocks.map((b) => b.kind)).toEqual(["quote", "list", "table"]);
    const list = blocks[1];
    expect(list?.kind === "list" && list.items.map((i) => i.checked)).toEqual([true, false]);
    const table = blocks[2];
    expect(table?.kind === "table" && table.rows).toEqual([
      ["Name", "Status"],
      ["Chat", "Ready"],
    ]);
  });
});

describe("shouldStartFreshDropChat (60s auto-reset parity)", () => {
  test("resets only after more than 60s closed when idle with history and no Friday prompts", () => {
    const base = {
      isComposing: false,
      closedAtMs: 100_000,
      hasChat: true,
      chatReplying: false,
      hasFridayPrompts: false,
    };
    expect(
      shouldStartFreshDropChat({ ...base, nowMs: 100_000 + 60_000 }),
    ).toBe(false);
    expect(
      shouldStartFreshDropChat({ ...base, nowMs: 100_000 + 60_001 }),
    ).toBe(true);
    expect(
      shouldStartFreshDropChat({
        ...base,
        nowMs: 100_000 + 65_000,
        chatReplying: true,
      }),
    ).toBe(false);
    expect(
      shouldStartFreshDropChat({
        ...base,
        nowMs: 100_000 + 65_000,
        hasFridayPrompts: true,
      }),
    ).toBe(false);
    expect(
      shouldStartFreshDropChat({
        ...base,
        nowMs: 100_000 + 65_000,
        hasChat: false,
      }),
    ).toBe(false);
  });
});

import { describe, expect, test } from "bun:test";
import { DEFAULT_APP_STATE, parseAppState } from "./appState";
import defaultFixture from "./fixtures/default-app-state.json";
import populatedFixture from "./fixtures/populated-app-state.json";

function sortedKeys(obj: unknown): string[] {
  if (typeof obj !== "object" || obj === null || Array.isArray(obj)) {
    throw new Error(`Expected plain object, got ${typeof obj}`);
  }
  return Object.keys(obj as Record<string, unknown>).sort();
}

function assertDeepShapeMatches(raw: unknown, parsed: unknown, path = "$"): void {
  if (Array.isArray(parsed)) {
    expect(Array.isArray(raw)).toBe(true);
    const rawArr = raw as unknown[];
    expect(rawArr.length).toBe(parsed.length);
    for (let i = 0; i < parsed.length; i++) {
      assertDeepShapeMatches(rawArr[i], parsed[i], `${path}[${i}]`);
    }
    return;
  }
  if (typeof parsed === "object" && parsed !== null) {
    const rawKeys = sortedKeys(raw);
    const parsedKeys = sortedKeys(parsed);
    if (rawKeys.join(",") !== parsedKeys.join(",")) {
      throw new Error(
        `Shape drift at ${path}: Rust=[${rawKeys.join(", ")}] vs TS=[${parsedKeys.join(", ")}]`,
      );
    }
    const rawRec = raw as Record<string, unknown>;
    const parsedRec = parsed as Record<string, unknown>;
    for (const key of parsedKeys) {
      assertDeepShapeMatches(rawRec[key], parsedRec[key], `${path}.${key}`);
    }
    return;
  }
  expect(raw).toEqual(parsed);
}

describe("Rust <-> TypeScript AppState shape contract", () => {
  test("default fixture matches DEFAULT_APP_STATE keys and values exactly", () => {
    const parsed = parseAppState(defaultFixture);
    expect(parsed).toEqual(DEFAULT_APP_STATE);
    assertDeepShapeMatches(defaultFixture, parsed);
  });

  test("populated fixture parses with exact key sets and preserves non-default fields", () => {
    const parsed = parseAppState(populatedFixture);
    assertDeepShapeMatches(populatedFixture, parsed);
    expect(parsed.phase).toBe("acting");
    expect(parsed.prompts.length).toBeGreaterThan(0);
    expect(parsed.localAgentPrompts.length).toBeGreaterThan(0);
    expect(parsed.runningAgents.length).toBeGreaterThan(0);
    expect(parsed.chat.length).toBeGreaterThan(0);
    expect(parsed.projects.length).toBeGreaterThan(0);
    expect(parsed.face).toEqual({
      avatar: "sparkle",
      color: "mint",
      mood: "playful",
    });
    expect(parsed.glass).toEqual({ style: "clear", clarity: 0.8 });
    expect(parsed.appearance).toBe("light");
  });
});

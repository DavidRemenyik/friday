import { describe, expect, test } from "bun:test";
import {
  DEFAULT_APP_STATE,
  getActiveNotificationPrompt,
  parseAppState,
  type IslandPromptItem,
} from "./appState";
import { parseDemoQuery } from "./demoParams";

describe("parseAppState", () => {
  test("clamps numeric levels and ignores invalid enum values", () => {
    const parsed = parseAppState({
      phase: "listening",
      micLevel: 2.5,
      outLevel: -0.4,
      face: { avatar: "unknown", color: "mint", mood: "playful" },
      glass: { style: "clear", clarity: 1.8 },
    });

    expect(parsed.phase).toBe("listening");
    expect(parsed.micLevel).toBe(1);
    expect(parsed.outLevel).toBe(0);
    expect(parsed.face.avatar).toBe(DEFAULT_APP_STATE.face.avatar);
    expect(parsed.face.color).toBe("mint");
    expect(parsed.face.mood).toBe("playful");
    expect(parsed.glass.style).toBe("clear");
    expect(parsed.glass.clarity).toBe(1);
  });

  test("prioritizes fridayQuestion over agent prompts in notification lookup", () => {
    const agentPrompt: IslandPromptItem = {
      id: "a1",
      kind: "agentQuestion",
      agent: "omo",
      sessionID: "s1",
      sessionTitle: "Build",
      cwd: "/repo",
      surface: "mac",
      preview: "Continue?",
      summary: "Continue?",
      questions: [],
      createdAt: "2026-12-07T12:00:00Z",
    };
    const fridayPrompt: IslandPromptItem = {
      ...agentPrompt,
      id: "f1",
      kind: "fridayQuestion",
      createdAt: "2026-12-07T11:00:00Z",
    };

    const active = getActiveNotificationPrompt({
      ...DEFAULT_APP_STATE,
      prompts: [agentPrompt, fridayPrompt],
    });
    expect(active?.id).toBe("f1");
  });
});

describe("parseDemoQuery", () => {
  test("parses phase, mic-closed, hover, nudge, and face flags", () => {
    const cfg = parseDemoQuery(
      "?phase=listening&mic-closed=1&hover=1&hover-action=dashboard&avatar=pixel&eye-color=mint&mood=sassy",
    );
    expect(cfg.state.phase).toBe("listening");
    expect(cfg.state.micClosed).toBe(true);
    expect(cfg.state.micLevel).toBe(0);
    expect(cfg.forcedHover).toBe(true);
    expect(cfg.forcedHoverAction).toBe("dashboard");
    expect(cfg.state.face).toEqual({
      avatar: "pixel",
      color: "mint",
      mood: "sassy",
    });
  });

  test("supplies default nudge text when nudge=1 and preserves custom text", () => {
    const defaultNudge = parseDemoQuery("?phase=idle&nudge=1");
    expect(defaultNudge.state.nudge.length).toBeGreaterThan(0);

    const customNudge = parseDemoQuery("?phase=idle&nudge=Flight+leaves+in+20m");
    expect(customNudge.state.nudge).toBe("Flight leaves in 20m");
  });

  test("enables brief error peek by default on phase=error unless disabled", () => {
    const on = parseDemoQuery("?phase=error");
    expect(on.forceBriefError).toBe(true);
    expect(on.state.errorText.length).toBeGreaterThan(0);

    const off = parseDemoQuery("?phase=error&errorPeek=0");
    expect(off.forceBriefError).toBe(false);
  });
});

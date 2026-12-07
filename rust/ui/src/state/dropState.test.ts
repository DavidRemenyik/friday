import { describe, expect, test } from "bun:test";
import { deriveAgentEyeLook } from "../face/agentEyeLook";
import { EYE_COLORS } from "../face/faceTypes";
import {
  abbreviatePath,
  DEFAULT_APP_STATE,
  formatPromptSourceLabel,
  getDropProject,
  projectMatches,
  type DropProject,
} from "./appState";
import { DEMO_SAMPLE_FINISHED, DEMO_SAMPLE_QUESTION } from "./demoFixtures";
import { parseDemoQuery } from "./demoParams";

const PROJECTS: readonly DropProject[] = [
  { title: "FRIDAY", path: "/Users/alice/projects/FRIDAY" },
  { title: "friday-chat", path: "/Users/alice/projects/friday-chat" },
  { title: "musicroom", path: "/home/alice/work/musicroom" },
];

describe("project search, path abbreviation, and source labels", () => {
  test("filters projects case-insensitively across title and path", () => {
    expect(projectMatches(PROJECTS, "").length).toBe(3);
    expect(projectMatches(PROJECTS, "CHAT").map((p) => p.title)).toEqual([
      "friday-chat",
    ]);
    expect(projectMatches(PROJECTS, "work/music").map((p) => p.title)).toEqual([
      "musicroom",
    ]);
    expect(projectMatches(PROJECTS, "nonexistent")).toEqual([]);
  });

  test("resolves dropProject from list or falls back to path basename", () => {
    const matched = getDropProject({
      ...DEFAULT_APP_STATE,
      projects: PROJECTS,
      dropProjectPath: "/Users/alice/projects/FRIDAY",
    });
    expect(matched?.title).toBe("FRIDAY");

    const fallback = getDropProject({
      ...DEFAULT_APP_STATE,
      projects: PROJECTS,
      dropProjectPath: "/tmp/custom-repo/",
    });
    expect(fallback?.title).toBe("custom-repo");
  });

  test("abbreviates macOS, Linux, and Windows user home paths", () => {
    expect(abbreviatePath("/Users/alice/projects/FRIDAY")).toBe("~/projects/FRIDAY");
    expect(abbreviatePath("/home/alice/work/app")).toBe("~/work/app");
    expect(abbreviatePath("C:\\Users\\alice\\repos\\app")).toBe("~\\repos\\app");
    expect(abbreviatePath("/opt/shared/repo")).toBe("/opt/shared/repo");
  });

  test("formats prompt source labels for agent and Friday cards", () => {
    expect(formatPromptSourceLabel(DEMO_SAMPLE_QUESTION)).toBe(
      "omo · Island prompts · FRIDAY",
    );
    expect(
      formatPromptSourceLabel({ ...DEMO_SAMPLE_FINISHED, kind: "fridayQuestion" }),
    ).toBe("Friday");
  });
});

describe("deriveAgentEyeLook", () => {
  test("is deterministic and avoids resembling Friday's configured eye color", () => {
    const a = deriveAgentEyeLook("sess-auth-review", "white");
    const b = deriveAgentEyeLook("sess-auth-review", "white");
    expect(a).toEqual(b);

    const resembles: Record<string, string | null> = {
      coral: null,
      lime: null,
      cyan: "sky",
      tangerine: "amber",
      gold: "amber",
      violet: "lavender",
      magenta: "pink",
      emerald: "mint",
    };

    for (const fridayColor of EYE_COLORS) {
      if (fridayColor === "white") continue;
      for (let i = 0; i < 32; i++) {
        const look = deriveAgentEyeLook(`agent-${i}`, fridayColor);
        expect(resembles[look.swatch] === fridayColor).toBe(false);
      }
    }
  });
});

describe("parseDemoQuery drop chat flags", () => {
  test("maps compose, projects, replying, draft, and agent prompt flags", () => {
    const compose = parseDemoQuery("?compose=1");
    expect(compose.forcedCompose).toBe(true);
    expect(compose.state.chat.length).toBe(4);
    expect(compose.state.chatReplying).toBe(false);

    const projects = parseDemoQuery("?projects=1");
    expect(projects.forcedCompose).toBe(true);
    expect(projects.state.projectPickerOpen).toBe(true);
    expect(projects.state.dropProjectPath).toBe(
      projects.state.projects[0]?.path ?? null,
    );

    const replying = parseDemoQuery("?compose=1&replying=1");
    expect(replying.state.chatReplying).toBe(true);
    expect(replying.state.chatAction).toBe("Reading Google Chrome");

    const draft = parseDemoQuery("?compose=1&draft=Hello+Friday");
    expect(draft.initialDraft).toBe("Hello Friday");

    const notice = parseDemoQuery("?agent-notice=1");
    expect(notice.forcedCompose).toBe(false);
    expect(notice.state.prompts.length).toBe(2);

    const question = parseDemoQuery("?agent-question=1");
    expect(question.forcedCompose).toBe(true);
    expect(question.forcedComposeForPrompt).toBe(true);
    expect(question.state.prompts[0]?.kind).toBe("agentQuestion");

    const longQ = parseDemoQuery("?agent-long-question=1");
    expect(longQ.state.prompts[0]?.questions[0]?.options.length).toBe(4);

    const finished = parseDemoQuery("?agent-finished=1");
    expect(finished.state.prompts[0]?.kind).toBe("agentFinished");

    const shortFin = parseDemoQuery("?agent-short-finished=1");
    expect(shortFin.state.prompts[0]?.summary).toBe(
      "iOS build 266 is uploaded to TestFlight.",
    );
  });
});

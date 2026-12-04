import { describe, expect, test } from "bun:test";
import { createServer, type Socket } from "node:net";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  FridayBridgeClient,
  TurnTracker,
  detectSurface,
  installFridayQuestionBridge,
  readFirstUserTitle,
  readRecentTurnContext,
  type QuestionUI,
} from "./friday-connector";

describe("detectSurface", () => {
  test("accepts any terminal tui and OmO desktop app, rejects headless rpc and subagents", () => {
    expect(detectSurface({ mode: "tui", hasUI: true }, {})).toBe("tui");
    expect(detectSurface({ mode: "desktop", hasUI: true }, {})).toBe("desktop");
    expect(detectSurface({ mode: "rpc", hasUI: true }, { OMO_NATIVE_SURFACE: "desktop" })).toBe("desktop");
    expect(detectSurface({ mode: "rpc", hasUI: true }, { SENPI_DESKTOP_HOST_APP: "OmO" })).toBe("desktop");
    expect(detectSurface({ mode: "rpc", hasUI: true }, { OMO_DESKTOP: "1" })).toBe("desktop");
    expect(detectSurface({ mode: "rpc", hasUI: false }, { OMO_NATIVE_SURFACE: "desktop" })).toBeNull();
    expect(
      detectSurface(
        {
          mode: "rpc",
          hasUI: true,
          sessionManager: { getHeader: () => ({ spawnedBy: { parentSessionId: "parent-1" } }) },
        },
        { OMO_NATIVE_SURFACE: "desktop" },
      ),
    ).toBeNull();
    expect(
      detectSurface(
        { mode: "rpc", hasUI: true, sessionManager: { getHeader: () => ({ parentSession: "parent-1" }) } },
        { OMO_NATIVE_SURFACE: "desktop" },
      ),
    ).toBeNull();
    expect(detectSurface({ mode: "rpc", hasUI: false }, {})).toBeNull();
    expect(detectSurface({ mode: "print", hasUI: false }, {})).toBeNull();
    expect(detectSurface({ mode: "tui", hasUI: true }, { SENPI_SUBAGENT: "1" })).toBeNull();
    expect(detectSurface({ mode: "tui", hasUI: true, isSubagent: true }, {})).toBeNull();
  });
});

describe("TurnTracker (herdr-compatible turn finish)", () => {
  test("waits for wake sources before emitting finished and ignores abort", () => {
    const tracker = new TurnTracker();
    expect(tracker.startTurn()).toBe("working");
    expect(tracker.setWakeSource("omo.task", 2)).toEqual({ state: null, finished: false });
    expect(tracker.settleTurn()).toEqual({ state: null, finished: false });
    expect(tracker.setWakeSource("omo.task", 0)).toEqual({ state: "idle", finished: true });

    expect(tracker.startTurn()).toBe("working");
    expect(tracker.abortTurn()).toBe("idle");
    expect(tracker.settleTurn()).toEqual({ state: null, finished: false });
  });
});

describe("readRecentTurnContext", () => {
  test("extracts clean sessionPrompt, latest real user prompt, and assistant text stripping XML wrappers and skipping tool-heavy tails", () => {
    const dir = mkdtempSync(join(tmpdir(), "friday-conn-test-"));
    try {
      const file = join(dir, "session.jsonl");
      const bigToolPad = "x".repeat(80_000);
      writeFileSync(
        file,
        [
          JSON.stringify({
            role: "user",
            content: "<ultrawork-mode>LONG PROMPT</ultrawork-mode><environment_context>cwd</environment_context>Fix the login timeout bug",
          }),
          JSON.stringify({ message: { role: "assistant", content: [{ type: "text", text: "First reply" }] } }),
          JSON.stringify({ message: { role: "user", content: "<system-reminder>bg finished</system-reminder>Also check the iOS build" } }),
          JSON.stringify({ message: { role: "toolResult", content: [{ type: "text", text: bigToolPad }] } }),
          JSON.stringify({ message: { role: "user", content: "<system-reminder>Only a reminder, no human text</system-reminder>" } }),
          JSON.stringify({ message: { role: "assistant", content: [{ type: "text", text: "Login timeout fixed and iOS build 266 uploaded." }] } }),
        ].join("\n") + "\n",
      );
      expect(readRecentTurnContext(file)).toEqual({
        sessionPrompt: "Fix the login timeout bug",
        lastUserMessage: "Also check the iOS build",
        lastAssistantMessage: "Login timeout fixed and iOS build 266 uploaded.",
      });
      expect(readFirstUserTitle(file)).toBe("Fix the login timeout bug");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("FridayBridgeClient + question bridge round-trip", () => {
  test("races terminal overlay against Friday answer and aborts local overlay when Friday wins", async () => {
    const dir = mkdtempSync(join(tmpdir(), "friday-sock-test-"));
    const sockPath = join(dir, "agent-bridge.sock");
    const received: Record<string, unknown>[] = [];
    let serverConn: Socket | null = null;
    const server = createServer((conn) => {
      serverConn = conn;
      let buf = "";
      conn.on("data", (chunk) => {
        buf += chunk.toString("utf8");
        while (buf.includes("\n")) {
          const i = buf.indexOf("\n");
          const line = buf.slice(0, i).trim();
          buf = buf.slice(i + 1);
          if (!line) continue;
          const msg = JSON.parse(line) as Record<string, unknown>;
          received.push(msg);
          if (msg.type === "question_opened") {
            conn.write(
              JSON.stringify({
                type: "answer_question",
                request_id: msg.request_id,
                answers: { q1: { selected: ["Unix socket"], text: "" } },
                comment: "",
                cancelled: false,
              }) + "\n",
            );
          }
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(sockPath, resolve));
    const client = new FridayBridgeClient(sockPath);
    try {
      client.start({
        type: "hello",
        version: 1,
        agent: "omo",
        session_id: "sess-1",
        title: "Test",
        cwd: "/tmp/proj",
        surface: "tui",
        interactive: true,
        pid: process.pid,
      });

      let localAborted = false;
      const ui: QuestionUI = {
        question: (_req, opts) =>
          new Promise((resolve) => {
            opts?.signal?.addEventListener("abort", () => {
              localAborted = true;
              resolve({ status: "cancelled", answers: {}, unanswered: ["q1"] });
            });
          }),
      };

      installFridayQuestionBridge(ui, {
        client,
        getMeta: () => ({
          sessionId: "sess-1",
          title: "Test",
          cwd: "/tmp/proj",
          surface: "tui",
        }),
      });

      const response = await ui.question!({
        requestId: "req-42",
        waitForAnswer: true,
        timeoutMs: 60_000,
        questions: [
          {
            id: "q1",
            header: "Transport",
            question: "Pick transport?",
            multiSelect: false,
            options: [{ label: "Unix socket" }, { label: "HTTP" }],
          },
        ],
      });

      expect(localAborted).toBe(true);
      expect(response.status).toBe("answered");
      expect(response.resolvedBy).toBe("friday");
      expect(response.answers.q1?.selected).toEqual(["Unix socket"]);
      expect(received.some((m) => m.type === "hello")).toBe(true);
      expect(received.some((m) => m.type === "question_opened" && m.request_id === "req-42")).toBe(true);

      const uiLocal: QuestionUI = {
        question: async () => ({
          status: "answered",
          answers: { q1: { selected: ["HTTP"] } },
          unanswered: [],
        }),
      };
      installFridayQuestionBridge(uiLocal, {
        client,
        getMeta: () => ({
          sessionId: "sess-1",
          title: "Test",
          cwd: "/tmp/proj",
          surface: "tui",
        }),
      });
      const localResp = await uiLocal.question!({
        requestId: "req-local",
        waitForAnswer: true,
        timeoutMs: 60_000,
        questions: [
          { id: "q1", header: "Transport", question: "Pick?", multiSelect: false, options: [{ label: "HTTP" }] },
        ],
      });
      expect(localResp.status).toBe("answered");
      await Bun.sleep(40);
      expect(received.some((m) => m.type === "question_resolved" && m.request_id === "req-local")).toBe(true);

      // Multi-session OmO.app isolation: two concurrent UI instances route to their own sessions
      const uiA: QuestionUI = {
        question: async () => ({ status: "answered", answers: { q1: { selected: ["A"] } }, unanswered: [] }),
      };
      const uiB: QuestionUI = {
        question: async () => ({ status: "answered", answers: { q1: { selected: ["B"] } }, unanswered: [] }),
      };
      installFridayQuestionBridge(uiA, {
        client,
        getMeta: () => ({ sessionId: "desktop-A", title: "Thread A", cwd: "/tmp/a", surface: "desktop" }),
      });
      installFridayQuestionBridge(uiB, {
        client,
        getMeta: () => ({ sessionId: "desktop-B", title: "Thread B", cwd: "/tmp/b", surface: "desktop" }),
      });
      await uiA.question!({
        requestId: "req-desk-a",
        waitForAnswer: true,
        timeoutMs: 60_000,
        questions: [{ id: "q1", header: "H", question: "Q A?", multiSelect: false, options: [{ label: "A" }] }],
      });
      await uiB.question!({
        requestId: "req-desk-b",
        waitForAnswer: true,
        timeoutMs: 60_000,
        questions: [{ id: "q1", header: "H", question: "Q B?", multiSelect: false, options: [{ label: "B" }] }],
      });
      await Bun.sleep(40);
      expect(received.some((m) => m.type === "question_opened" && m.session_id === "desktop-A")).toBe(true);
      expect(received.some((m) => m.type === "question_opened" && m.session_id === "desktop-B")).toBe(true);
    } finally {
      client.close();
      serverConn?.destroy();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("coalesces queued session_update events and drops resolved questions while disconnected", async () => {
    const dir = mkdtempSync(join(tmpdir(), "friday-queue-test-"));
    const sockPath = join(dir, "agent-bridge.sock");
    const received: Record<string, unknown>[] = [];
    let resolveDone: (() => void) | null = null;
    const done = new Promise<void>((resolve) => { resolveDone = resolve; });
    let serverConn: Socket | null = null;

    const client = new FridayBridgeClient(sockPath);
    client.send({ type: "session_update", session_id: "s1", state: "working", title: "Old" });
    client.send({ type: "question_opened", request_id: "q-stale", session_id: "s1", questions: [] });
    client.send({ type: "question_resolved", request_id: "q-stale", session_id: "s1", status: "cancelled" });
    client.send({ type: "session_update", session_id: "s1", state: "idle", title: "Latest" });

    const server = createServer((conn) => {
      serverConn = conn;
      let buf = "";
      conn.on("data", (chunk) => {
        buf += chunk.toString("utf8");
        while (buf.includes("\n")) {
          const i = buf.indexOf("\n");
          const line = buf.slice(0, i).trim();
          buf = buf.slice(i + 1);
          if (!line) continue;
          const msg = JSON.parse(line) as Record<string, unknown>;
          received.push(msg);
          if (msg.type === "session_update" && msg.title === "Latest") resolveDone?.();
        }
      });
    });

    await new Promise<void>((resolve) => server.listen(sockPath, resolve));
    try {
      client.start({ type: "hello", version: 1, agent: "omo", session_id: "s1", surface: "tui", interactive: true, pid: process.pid });
      await Promise.race([
        done,
        new Promise<never>((_, reject) => setTimeout(() => reject(new Error("timed out waiting for flushed update")), 2000)),
      ]);
      const updates = received.filter((m) => m.type === "session_update");
      expect(updates).toHaveLength(1);
      expect(updates[0]?.title).toBe("Latest");
      expect(received.some((m) => m.request_id === "q-stale")).toBe(false);
    } finally {
      client.close();
      serverConn?.destroy();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

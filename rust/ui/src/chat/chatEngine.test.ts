import { describe, expect, test } from "bun:test";
import { ChatEngine } from "./chatEngine";
import { ChatStore, createMemoryChatStorage } from "./chatStore";
import type { ChatTools, TurnTransport } from "./chatTypes";

function makeTools(onRun?: (name: string, args: Record<string, unknown>) => Record<string, unknown>): ChatTools {
  return {
    declarations: async () => [{ name: "recall", description: "Check memory" }],
    label: (name) => (name === "recall" ? "Checking memory" : name),
    run: async (name, args) =>
      onRun ? onRun(name, args) : { status: "ok", memories: [{ text: "Uses Zed" }] },
  };
}

describe("ChatEngine (reused from friday-chat mobile)", () => {
  test("streams text, executes tools, forwards screenshot image parts, and persists to ChatStore", async () => {
    const storage = createMemoryChatStorage();
    const seenBodies: Record<string, unknown>[] = [];
    let round = 0;

    const turns: TurnTransport = {
      async *events(_model, body) {
        seenBodies.push(structuredClone(body));
        if (round === 0) {
          round += 1;
          yield {
            candidates: [
              {
                content: {
                  parts: [
                    { functionCall: { id: "c1", name: "recall", args: { query: "editor" } } },
                  ],
                },
              },
            ],
          };
          return;
        }
        yield { candidates: [{ content: { parts: [{ text: "You use " }] } }] };
        yield { candidates: [{ content: { parts: [{ text: "**Zed**." }] } }] };
      },
    };

    const learned: Array<{ user: string; assistant: string; actions: readonly string[] }> = [];
    const consolidated: string[] = [];

    const engine = new ChatEngine({
      storage,
      turns,
      tools: makeTools(() => ({ status: "ok", image: "BASE64IMG", memories: ["Zed"] })),
      persona: () => "You are Friday.",
      attach: async () => [{ text: "[Now: test]" }],
      flushIntervalMs: 0,
      onReplyFinished: (user, assistant, actions) => learned.push({ user, assistant, actions }),
      onConsolidate: (transcript) => consolidated.push(transcript),
    });

    engine.send("Which editor do I use?");
    await engine.currentWork;

    const snap = engine.getSnapshot();
    expect(snap.failure).toBe(null);
    expect(snap.replying).toBe(false);
    expect(snap.chat.messages.length).toBe(2);
    expect(snap.chat.messages[1]?.text).toBe("You use **Zed**.");
    expect(snap.chat.messages[1]?.actions).toEqual(["Checking memory"]);
    expect(learned).toEqual([
      { user: "Which editor do I use?", assistant: "You use **Zed**.", actions: ["Checking memory"] },
    ]);

    const secondContents = seenBodies[1]?.["contents"] as Array<Record<string, unknown>> | undefined;
    const toolTurnParts = secondContents?.[secondContents.length - 1]?.["parts"] as
      | Array<Record<string, unknown>>
      | undefined;
    expect(
      toolTurnParts?.some(
        (p) =>
          typeof p["inlineData"] === "object" &&
          (p["inlineData"] as Record<string, unknown>)["data"] === "BASE64IMG",
      ),
    ).toBe(true);

    const reloaded = new ChatStore(storage);
    const saved = reloaded.chat(snap.chat.id);
    expect(saved?.messages[1]?.text).toBe("You use **Zed**.");
    expect(reloaded.search("Zed").length).toBe(1);

    const firstId = snap.chat.id;
    engine.newChat();
    expect(engine.getSnapshot().chat.id !== firstId).toBe(true);
    expect(engine.getSnapshot().chat.messages.length).toBe(0);
    expect(consolidated.length).toBe(1);
    expect(Boolean(consolidated[0]?.includes("You use **Zed**."))).toBe(true);

    engine.open(firstId);
    expect(engine.getSnapshot().chat.id).toBe(firstId);
    expect(engine.getSnapshot().chat.messages.length).toBe(2);
  });

  test("stop() cancels an in-flight stream cleanly without recording a failure", async () => {
    const storage = createMemoryChatStorage();
    let startedResolve: (() => void) | null = null;
    const started = new Promise<void>((resolve) => {
      startedResolve = resolve;
    });

    const turns: TurnTransport = {
      async *events(_model, _body, signal) {
        yield { candidates: [{ content: { parts: [{ text: "Working..." }] } }] };
        startedResolve?.();
        await new Promise<void>((_resolve, reject) => {
          const onAbort = () => {
            const err = new Error("Aborted");
            err.name = "AbortError";
            reject(err);
          };
          if (signal?.aborted) {
            onAbort();
            return;
          }
          signal?.addEventListener("abort", onAbort, { once: true });
        });
      },
    };

    const engine = new ChatEngine({
      storage,
      turns,
      tools: makeTools(),
      persona: () => "You are Friday.",
      flushIntervalMs: 0,
    });

    engine.send("Long request");
    await started;
    engine.stop();
    await engine.currentWork;

    const snap = engine.getSnapshot();
    expect(snap.replying).toBe(false);
    expect(snap.failure).toBe(null);
    expect(snap.chat.messages[1]?.text).toBe("Working...");
  });
});

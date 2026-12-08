import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import type { ChatLine } from "../state/appState";
import { isTauriRuntime } from "../state/outbound";
import { createMemoryChatStorage, type ChatStorageAdapter } from "./chatStore";
import {
  createChatError,
  createUuid,
  type ChatTools,
  type TurnTransport,
} from "./chatTypes";

interface TurnStreamEvent {
  readonly turnId: string;
  readonly kind: "chunk" | "done" | "error";
  readonly data?: Record<string, unknown>;
  readonly error?: string;
}

interface StoreSnapshotPayload {
  readonly files: Readonly<Record<string, string>>;
  readonly activeChatId: string;
}

interface TurnContextPayload {
  readonly persona: string;
  readonly attachments: ReadonlyArray<Record<string, unknown>>;
}

function createAbortError(): Error {
  const err = new Error("Aborted");
  err.name = "AbortError";
  return err;
}

export class TauriTurnTransport implements TurnTransport {
  async *events(
    model: string,
    body: Record<string, unknown>,
    signal?: AbortSignal,
  ): AsyncGenerator<Record<string, unknown>> {
    if (signal?.aborted) throw createAbortError();
    const turnId = createUuid();
    const queue: Record<string, unknown>[] = [];
    let done = false;
    let failure: Error | null = null;
    let wake: (() => void) | null = null;
    const notify = () => {
      const fn = wake;
      wake = null;
      fn?.();
    };

    const unlisten = await listen<TurnStreamEvent>("chat-turn-event", (event) => {
      const payload = event.payload;
      if (!payload || payload.turnId !== turnId) return;
      if (payload.kind === "chunk" && payload.data) {
        queue.push(payload.data);
      } else if (payload.kind === "done") {
        done = true;
      } else if (payload.kind === "error") {
        failure = createChatError(payload.error ?? "Friday could not answer.");
        done = true;
      }
      notify();
    });

    const onAbort = () => {
      void invoke("chat_turn_cancel", { turnId });
      failure = createAbortError();
      done = true;
      notify();
    };
    signal?.addEventListener("abort", onAbort, { once: true });

    try {
      await invoke("chat_turn_start", { turnId, model, body });
      while (true) {
        while (queue.length > 0) {
          const item = queue.shift();
          if (item) yield item;
        }
        if (failure) throw failure;
        if (done) return;
        await new Promise<void>((resolve) => {
          wake = resolve;
        });
      }
    } finally {
      signal?.removeEventListener("abort", onAbort);
      unlisten();
      if (!done) {
        void invoke("chat_turn_cancel", { turnId });
      }
    }
  }
}

export class TauriChatTools implements ChatTools {
  #labels = new Map<string, string>();

  async declarations(): Promise<ReadonlyArray<Record<string, unknown>>> {
    return invoke<ReadonlyArray<Record<string, unknown>>>("chat_tool_declarations");
  }

  label(name: string, args: Record<string, unknown>): string {
    const cached = this.#labels.get(name);
    if (cached) return cached;
    void invoke<string>("chat_tool_label", { name, args }).then((resolved) => {
      this.#labels.set(name, resolved);
    });
    return fallbackToolLabel(name);
  }

  async run(name: string, args: Record<string, unknown>): Promise<Record<string, unknown>> {
    return invoke<Record<string, unknown>>("chat_tool_run", { name, args });
  }
}

function fallbackToolLabel(name: string): string {
  switch (name) {
    case "recall":
      return "Checking memory";
    case "remember":
      return "Saving to memory";
    case "list_files":
      return "Looking through files";
    case "read_file":
      return "Reading file";
    case "search_files":
      return "Searching files";
    case "run_shell":
      return "Running a command";
    case "friday_guide":
      return "Checking Friday's guide";
    default:
      return name;
  }
}

export class TauriChatStorage implements ChatStorageAdapter {
  readonly #cache: Map<string, string>;

  constructor(initial: Readonly<Record<string, string>>) {
    this.#cache = new Map<string, string>(Object.entries(initial));
  }

  replaceAll(files: Readonly<Record<string, string>>): void {
    this.#cache.clear();
    for (const [k, v] of Object.entries(files)) {
      this.#cache.set(k, v);
    }
  }

  readText(name: string): string | null {
    return this.#cache.get(name) ?? null;
  }

  writeText(name: string, content: string): void {
    this.#cache.set(name, content);
    void invoke("chat_store_write", { name, content });
  }

  deleteFile(name: string): void {
    this.#cache.delete(name);
    void invoke("chat_store_delete", { name });
  }
}

export async function loadTauriChatStore(): Promise<{
  readonly storage: TauriChatStorage;
  readonly activeChatId: string;
}> {
  const snapshot = await invoke<StoreSnapshotPayload>("chat_store_load");
  return {
    storage: new TauriChatStorage(snapshot.files),
    activeChatId: snapshot.activeChatId,
  };
}

export async function refreshTauriChatStore(storage: TauriChatStorage): Promise<string> {
  const snapshot = await invoke<StoreSnapshotPayload>("chat_store_load");
  storage.replaceAll(snapshot.files);
  return snapshot.activeChatId;
}

export async function fetchTurnContext(
  chatId: string,
  latestUserText: string,
): Promise<TurnContextPayload> {
  if (!isTauriRuntime()) {
    return {
      persona: "You are Friday, a helpful desktop assistant.",
      attachments: [],
    };
  }
  return invoke<TurnContextPayload>("chat_context", { chatId, latestUserText });
}

export function syncIslandFromChatWindow(payload: {
  readonly lines: ReadonlyArray<ChatLine>;
  readonly replying: boolean;
  readonly streaming: boolean;
  readonly action: string;
}): void {
  if (!isTauriRuntime()) return;
  void invoke("chat_sync_island", payload);
}

export function triggerChatLearn(
  user: string,
  assistant: string,
  actions: ReadonlyArray<string>,
): void {
  if (!isTauriRuntime()) return;
  void invoke("chat_learn", { user, assistant, actions });
}

export function triggerChatConsolidate(transcript: string): void {
  if (!isTauriRuntime()) return;
  void invoke("chat_consolidate", { transcript });
}

export function createDemoChatBundle(): {
  readonly storage: ChatStorageAdapter;
  readonly turns: TurnTransport;
  readonly tools: ChatTools;
} {
  return {
    storage: createMemoryChatStorage(),
    turns: {
      async *events(_model, body) {
        const contents = Array.isArray(body["contents"]) ? body["contents"] : [];
        const last = contents[contents.length - 1] as Record<string, unknown> | undefined;
        const parts = Array.isArray(last?.["parts"]) ? last["parts"] : [];
        const textPart = parts.find(
          (p): p is Record<string, unknown> =>
            typeof p === "object" && p !== null && typeof (p as Record<string, unknown>)["text"] === "string",
        );
        const prompt = typeof textPart?.["text"] === "string" ? textPart["text"] : "";
        yield {
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: `Demo reply to **${prompt || "your message"}**:\n\n- Markdown lists work\n- \`inline code\` works\n\n\`\`\`sh\necho "hello from Friday"\n\`\`\``,
                  },
                ],
              },
            },
          ],
        };
      },
    },
    tools: {
      declarations: async () => [],
      label: (name) => fallbackToolLabel(name),
      run: async (name) => ({ status: "error", message: `Tool '${name}' is unavailable in demo mode.` }),
    },
  };
}

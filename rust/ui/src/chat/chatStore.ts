// Source: ../friday-chat/apps/mobile/src/features/friday-chat/chatStore.ts @ e6fe2fd4a5c14c3fc3725e2619ee7da86ce0b28e

import {
  chatSummaryOf,
  normalizeChat,
  type Chat,
  type ChatSearchHit,
  type ChatSummary,
} from "./chatTypes";

export interface ChatStoreEntry {
  readonly summary: ChatSummary;
  readonly base: number | null;
  readonly dirty: boolean;
}

export interface ChatStorageAdapter {
  readText(name: string): string | null;
  writeText(name: string, content: string): void;
  deleteFile(name: string): void;
}

export function createMemoryChatStorage(
  initial?: Readonly<Record<string, string>>,
): ChatStorageAdapter {
  const files = new Map<string, string>(initial ? Object.entries(initial) : []);
  return {
    readText: (name) => files.get(name) ?? null,
    writeText: (name, content) => {
      files.set(name, content);
    },
    deleteFile: (name) => {
      files.delete(name);
    },
  };
}

function foldText(input: string): string {
  return input
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase();
}

export function excerptAround(text: string, matchStart: number | null, matchLength = 0): string {
  const start = matchStart === null ? 0 : Math.max(0, matchStart - 30);
  const end = Math.min(text.length, Math.max(start + 80, (matchStart ?? 0) + matchLength));
  const piece = text.slice(start, end).replace(/\n/g, " ").trim();
  return `${start > 0 ? "..." : ""}${piece}${end < text.length ? "..." : ""}`;
}

export class ChatStore {
  readonly #storage: ChatStorageAdapter;
  #entries: Record<string, ChatStoreEntry> = {};

  constructor(storage: ChatStorageAdapter) {
    this.#storage = storage;
    this.reload();
  }

  reload(): void {
    const raw = this.#storage.readText("index.json");
    if (!raw) {
      this.#entries = {};
      return;
    }
    try {
      const parsed: unknown = JSON.parse(raw);
      if (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) {
        this.#entries = parsed as Record<string, ChatStoreEntry>;
      }
    } catch (err) {
      if (err instanceof SyntaxError) {
        this.#entries = {};
        return;
      }
      throw err;
    }
  }

  get entries(): Readonly<Record<string, ChatStoreEntry>> {
    return this.#entries;
  }

  get summaries(): ReadonlyArray<ChatSummary> {
    return Object.values(this.#entries)
      .map((e) => e.summary)
      .filter((s) => !s.archived)
      .sort((a, b) => Number(b.pinned) - Number(a.pinned) || b.updated - a.updated);
  }

  get archived(): ReadonlyArray<ChatSummary> {
    return Object.values(this.#entries)
      .map((e) => e.summary)
      .filter((s) => s.archived)
      .sort((a, b) => b.updated - a.updated);
  }

  chat(id: string): Chat | null {
    const raw = this.#storage.readText(`${id}.json`);
    if (!raw) return null;
    try {
      const parsed: unknown = JSON.parse(raw);
      if (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) {
        return normalizeChat(parsed as Record<string, unknown>, id);
      }
      return null;
    } catch (err) {
      if (err instanceof SyntaxError) return null;
      throw err;
    }
  }

  put(chat: Chat, base: number | null, dirty: boolean): void {
    this.#storage.writeText(`${chat.id}.json`, JSON.stringify(chat));
    this.#entries = {
      ...this.#entries,
      [chat.id]: {
        summary: chatSummaryOf(chat),
        base,
        dirty,
      },
    };
    this.#writeIndex();
  }

  delete(id: string): void {
    this.#storage.deleteFile(`${id}.json`);
    const next = { ...this.#entries };
    delete next[id];
    this.#entries = next;
    this.#writeIndex();
  }

  search(query: string): ReadonlyArray<ChatSearchHit> {
    const trimmed = query.trim();
    if (!trimmed) return [];
    const needle = foldText(trimmed);
    const hits: ChatSearchHit[] = [];

    for (const summary of this.summaries) {
      const messages = this.chat(summary.id)?.messages ?? [];
      let matched = false;
      for (const message of messages) {
        const folded = foldText(message.text);
        const idx = folded.indexOf(needle);
        if (idx >= 0) {
          hits.push({
            id: `${summary.id}:${message.id}`,
            chat: summary.id,
            message: message.id,
            title: summary.title,
            excerpt: excerptAround(message.text, idx, trimmed.length),
            updated: summary.updated,
          });
          matched = true;
          break;
        }
      }
      if (matched) continue;
      const titleIdx = foldText(summary.title).indexOf(needle);
      if (titleIdx < 0) continue;
      const first = messages.find((m) => m.text.length > 0);
      const messageId = first?.id ?? "";
      hits.push({
        id: `${summary.id}:${messageId}`,
        chat: summary.id,
        message: messageId,
        title: summary.title,
        excerpt: first
          ? excerptAround(first.text, null)
          : excerptAround(summary.title, titleIdx, trimmed.length),
        updated: summary.updated,
      });
    }

    return hits;
  }

  #writeIndex(): void {
    this.#storage.writeText("index.json", JSON.stringify(this.#entries));
  }
}

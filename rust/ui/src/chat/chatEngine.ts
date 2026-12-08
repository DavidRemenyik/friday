// Source: ../friday-chat/apps/mobile/src/features/friday-chat/chatEngine.ts @ e6fe2fd4a5c14c3fc3725e2619ee7da86ce0b28e

import { ChatStore, type ChatStorageAdapter } from "./chatStore";
import {
  chatModelForMode,
  createChatError,
  createEmptyChat,
  createMessage,
  createUuid,
  deduplicatedSourcesAndCitations,
  type Chat,
  type ChatCitation,
  type ChatFile,
  type ChatMessage,
  type ChatMode,
  type ChatQuestion,
  type ChatQuestionAnswer,
  type ChatQuestionOption,
  type ChatSearchHit,
  type ChatSource,
  type ChatSummary,
  type ChatTools,
  type PendingChatQuestion,
  type TurnTransport,
} from "./chatTypes";
import {
  ASK_QUESTION_DECLARATION,
  CREATE_IMAGE_DECLARATION,
  FRIDAY_FORMATS_PROMPT,
  FRIDAY_IMAGE_MODEL,
  FRIDAY_TOOL_REPLIES,
} from "./fridayChatTools";

const SEARCHING_LABEL = "Searching the web";

type QuestionResolution =
  | {
      readonly kind: "answered";
      readonly answers: Record<string, ChatQuestionAnswer>;
      readonly text: string;
    }
  | { readonly kind: "cancelled" };

export interface ChatEngineSnapshot {
  readonly summaries: ReadonlyArray<ChatSummary>;
  readonly archived: ReadonlyArray<ChatSummary>;
  readonly chat: Chat;
  readonly replying: boolean;
  readonly action: string;
  readonly pendingQuestion: PendingChatQuestion | null;
  readonly failure: string | null;
  readonly mode: ChatMode;
  readonly replyID: string | null;
}

export interface ChatEngineOptions {
  readonly storage: ChatStorageAdapter;
  readonly turns: TurnTransport;
  readonly tools: ChatTools;
  readonly persona: () => string | Promise<string>;
  readonly attach?: (
    chatId: string,
    latestUserText: string,
  ) => Promise<ReadonlyArray<Record<string, unknown>>>;
  readonly model?: string;
  readonly initialMode?: ChatMode;
  readonly flushIntervalMs?: number;
  readonly onModeChange?: (mode: ChatMode) => void;
  readonly onReplyFinished?: (
    user: string,
    assistant: string,
    actions: ReadonlyArray<string>,
  ) => void;
  readonly onConsolidate?: (transcript: string) => void;
}

function isAbortError(error: unknown): boolean {
  return error instanceof Error && error.name === "AbortError";
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function asVariant(message: ChatMessage): ChatMessage {
  return {
    ...message,
    id: createUuid(),
    versions: [],
    version: 0,
  };
}

function showVariant(target: ChatMessage, variant: ChatMessage): ChatMessage {
  return {
    ...target,
    text: variant.text,
    actions: variant.actions,
    images: variant.images,
    thought: variant.thought,
    thoughtSeconds: variant.thoughtSeconds,
    queries: variant.queries,
    sources: variant.sources,
    citations: variant.citations,
    feedback: variant.feedback,
    mode: variant.mode,
  };
}

function parseGrounding(meta: Record<string, unknown>, offset: number) {
  const queries = Array.isArray(meta["webSearchQueries"])
    ? meta["webSearchQueries"].filter((q): q is string => typeof q === "string")
    : [];
  const sources: ChatSource[] = [];
  const position = new Map<number, number>();
  const chunks = Array.isArray(meta["groundingChunks"]) ? meta["groundingChunks"] : [];
  for (let idx = 0; idx < chunks.length; idx += 1) {
    const chunk = chunks[idx];
    if (!isRecord(chunk) || !isRecord(chunk["web"])) continue;
    const web = chunk["web"];
    const uri = typeof web["uri"] === "string" ? web["uri"] : null;
    if (!uri) continue;
    let fallbackHost = uri;
    try {
      fallbackHost = new URL(uri).hostname || uri;
    } catch (err) {
      if (!(err instanceof TypeError)) throw err;
    }
    const title =
      typeof web["title"] === "string" && web["title"].length > 0 ? web["title"] : fallbackHost;
    position.set(idx, offset + sources.length);
    sources.push({ url: uri, title, site: title });
  }
  const citations: ChatCitation[] = [];
  const supports = Array.isArray(meta["groundingSupports"]) ? meta["groundingSupports"] : [];
  for (const rawSupport of supports) {
    if (!isRecord(rawSupport) || !isRecord(rawSupport["segment"])) continue;
    const text =
      typeof rawSupport["segment"]["text"] === "string" ? rawSupport["segment"]["text"] : "";
    if (!text) continue;
    const indices = Array.isArray(rawSupport["groundingChunkIndices"])
      ? rawSupport["groundingChunkIndices"]
      : [];
    const cited: number[] = [];
    for (const rawIdx of indices) {
      if (typeof rawIdx === "number") {
        const mapped = position.get(rawIdx);
        if (mapped !== undefined) cited.push(mapped);
      }
    }
    if (cited.length > 0) citations.push({ text, sources: cited });
  }
  return { queries, sources, citations };
}

export class ChatEngine {
  readonly #turns: TurnTransport;
  readonly #tools: ChatTools;
  readonly #persona: () => string | Promise<string>;
  readonly #attach?: (
    chatId: string,
    latestUserText: string,
  ) => Promise<ReadonlyArray<Record<string, unknown>>>;
  readonly #model?: string;
  readonly #flushIntervalMs: number;
  readonly #onModeChange?: (mode: ChatMode) => void;
  readonly #onReplyFinished?: (
    user: string,
    assistant: string,
    actions: ReadonlyArray<string>,
  ) => void;
  readonly #onConsolidate?: (transcript: string) => void;
  readonly #store: ChatStore;

  #snapshot: ChatEngineSnapshot;
  #listeners = new Set<() => void>();
  #abortController: AbortController | null = null;
  #workPromise: Promise<void> | null = null;
  #questionResolver: ((resolution: QuestionResolution) => void) | null = null;
  #pendingText = "";
  #pendingThought = "";
  #thinkingSince: number | null = null;
  #flushTimer: ReturnType<typeof setTimeout> | null = null;
  #queued = false;
  #fresh = false;
  #consolidatedChatId: string | null = null;

  constructor(options: ChatEngineOptions) {
    this.#turns = options.turns;
    this.#tools = options.tools;
    this.#persona = options.persona;
    this.#attach = options.attach;
    this.#model = options.model;
    this.#flushIntervalMs = options.flushIntervalMs ?? 40;
    this.#onModeChange = options.onModeChange;
    this.#onReplyFinished = options.onReplyFinished;
    this.#onConsolidate = options.onConsolidate;
    this.#store = new ChatStore(options.storage);
    this.#snapshot = {
      summaries: this.#store.summaries,
      archived: this.#store.archived,
      chat: createEmptyChat(),
      replying: false,
      action: "",
      pendingQuestion: null,
      failure: null,
      mode: options.initialMode ?? "thinking",
      replyID: null,
    };
  }

  getSnapshot = (): ChatEngineSnapshot => this.#snapshot;

  subscribe = (listener: () => void): (() => void) => {
    this.#listeners.add(listener);
    return () => {
      this.#listeners.delete(listener);
    };
  };

  get currentWork(): Promise<void> {
    return this.#workPromise ?? Promise.resolve();
  }

  reloadFromStore(openChatId?: string): void {
    this.#store.reload();
    if (this.#snapshot.replying) {
      this.#relist();
      return;
    }
    const targetId = openChatId ?? this.#snapshot.chat.id;
    const loaded = this.#store.chat(targetId);
    this.#emit({
      summaries: this.#store.summaries,
      archived: this.#store.archived,
      ...(loaded ? { chat: loaded } : {}),
    });
  }

  #emit(patch: Partial<ChatEngineSnapshot>): void {
    this.#snapshot = { ...this.#snapshot, ...patch };
    for (const listener of this.#listeners) listener();
  }

  #relist(): void {
    this.#emit({
      summaries: this.#store.summaries,
      archived: this.#store.archived,
    });
  }

  setMode(mode: ChatMode): void {
    if (this.#snapshot.mode === mode) return;
    this.#emit({ mode });
    this.#onModeChange?.(mode);
  }

  send(
    rawText: string,
    images: ReadonlyArray<string> = [],
    files: ReadonlyArray<ChatFile> = [],
  ): void {
    const text = rawText.trim();
    if (!text && images.length === 0 && files.length === 0) return;

    const userMsg = createMessage("user", text, { images, files });
    const current = this.#snapshot.chat;
    const title =
      current.title.length > 0 ? current.title : (text || files[0]?.name || "Photo").slice(0, 60);
    this.#emit({
      chat: {
        ...current,
        title,
        messages: [...current.messages, userMsg],
      },
    });
    if (this.#snapshot.replying) {
      this.#queued = true;
      return;
    }
    this.#answer();
  }

  search(query: string): ReadonlyArray<ChatSearchHit> {
    return this.#store.search(query);
  }

  stop(): void {
    this.#queued = false;
    this.cancelQuestion();
    this.#abortController?.abort();
  }

  newChat(): void {
    this.#consolidateCurrent();
    this.#emit({ failure: null });
    this.cancelQuestion();
    if (this.#snapshot.replying) {
      this.#fresh = true;
      this.stop();
    } else {
      this.#emit({ chat: createEmptyChat() });
    }
  }

  open(id: string): void {
    if (this.#snapshot.replying || id === this.#snapshot.chat.id) return;
    this.#emit({ failure: null });
    const local = this.#store.chat(id);
    this.#emit({ chat: local ?? createEmptyChat(id) });
  }

  delete(id: string): void {
    this.#store.delete(id);
    this.#relist();
    if (this.#snapshot.chat.id === id) this.newChat();
  }

  submitQuestionAnswer(answers: Record<string, ChatQuestionAnswer>, text = ""): void {
    this.#finishQuestion({ kind: "answered", answers, text });
  }

  cancelQuestion(): void {
    this.#finishQuestion({ kind: "cancelled" });
  }

  #consolidateCurrent(): void {
    const current = this.#snapshot.chat;
    if (current.id === this.#consolidatedChatId) return;
    const hasReply = current.messages.some((m) => m.role === "friday" && m.text.length > 0);
    if (!hasReply) return;
    this.#consolidatedChatId = current.id;
    const transcript = current.messages
      .map((m) => `${m.role === "user" ? "User" : "Friday"}: ${m.text}`)
      .join("\n");
    this.#onConsolidate?.(transcript);
  }

  #finishQuestion(resolution: QuestionResolution): void {
    if (this.#snapshot.pendingQuestion !== null) {
      this.#emit({ pendingQuestion: null });
    }
    const resolver = this.#questionResolver;
    this.#questionResolver = null;
    resolver?.(resolution);
  }

  #answer(): void {
    const current = this.#snapshot.chat;
    const nextMessages = [...current.messages, createMessage("friday", "")];
    this.#emit({ chat: { ...current, messages: nextMessages } });
    this.#start(nextMessages.length - 1);
  }

  #start(index: number): void {
    const mode = this.#snapshot.mode;
    const messages = [...this.#snapshot.chat.messages];
    const existing = messages[index];
    if (!existing) return;
    const target: ChatMessage = { ...existing, mode };
    messages[index] = target;
    this.#emit({
      failure: null,
      replying: true,
      replyID: target.id,
      chat: { ...this.#snapshot.chat, messages },
    });
    const controller = new AbortController();
    this.#abortController = controller;
    this.#workPromise = this.#reply(index, mode, controller.signal);
  }

  #toContent(message: ChatMessage): Record<string, unknown> {
    const parts: Array<Record<string, unknown>> = [];
    for (const img of message.images) {
      parts.push({ inlineData: { mimeType: "image/jpeg", data: img } });
    }
    for (const file of message.files) {
      if (file.data.length > 0) {
        parts.push({ inlineData: { mimeType: file.mime, data: file.data } });
      }
    }
    if (message.text.length > 0) {
      parts.push({ text: message.text });
    }
    return {
      role: message.role === "user" ? "user" : "model",
      parts,
    };
  }

  #buildRequest(
    persona: string,
    contents: ReadonlyArray<Record<string, unknown>>,
    declarations: ReadonlyArray<Record<string, unknown>>,
    mode: ChatMode,
  ): Record<string, unknown> {
    const thinking: Record<string, unknown> = {
      thinkingLevel: mode === "fast" ? "low" : "high",
    };
    if (mode === "thinking") thinking["includeThoughts"] = true;
    return {
      systemInstruction: { parts: [{ text: `${persona}\n\n${FRIDAY_FORMATS_PROMPT}` }] },
      contents,
      generationConfig: { thinkingConfig: thinking },
      tools: [{ googleSearch: {} }, { functionDeclarations: declarations }],
      toolConfig: { includeServerSideToolInvocations: true },
    };
  }

  #updateReply(apply: (msg: ChatMessage) => ChatMessage): void {
    const replyID = this.#snapshot.replyID;
    if (!replyID) return;
    const messages = this.#snapshot.chat.messages;
    let index = -1;
    for (let i = messages.length - 1; i >= 0; i -= 1) {
      if (messages[i]?.id === replyID) {
        index = i;
        break;
      }
    }
    const current = messages[index];
    if (index < 0 || !current) return;
    const next = [...messages];
    next[index] = apply(current);
    this.#emit({ chat: { ...this.#snapshot.chat, messages: next } });
  }

  #note(label: string): void {
    this.#emit({ action: label });
    this.#updateReply((msg) =>
      msg.actions[msg.actions.length - 1] === label
        ? msg
        : { ...msg, actions: [...msg.actions, label] },
    );
  }

  #write(piece: string, thought = false): void {
    if (thought) this.#pendingThought += piece;
    else this.#pendingText += piece;
    if (this.#flushTimer !== null) return;
    if (this.#flushIntervalMs <= 0) {
      this.#flush();
      return;
    }
    this.#flushTimer = setTimeout(() => {
      this.#flush();
    }, this.#flushIntervalMs);
  }

  #flush(): void {
    if (this.#flushTimer !== null) {
      clearTimeout(this.#flushTimer);
      this.#flushTimer = null;
    }
    const text = this.#pendingText;
    const thought = this.#pendingThought;
    this.#pendingText = "";
    this.#pendingThought = "";
    if (!text && !thought) return;
    this.#updateReply((msg) => ({
      ...msg,
      text: msg.text + text,
      thought: msg.thought + thought,
    }));
  }

  #receivePart(part: Record<string, unknown>): void {
    if (part["toolCall"] !== undefined) {
      this.#note(SEARCHING_LABEL);
    }
    const piece = typeof part["text"] === "string" ? part["text"] : "";
    if (!piece) return;
    if (part["thought"] === true) {
      if (this.#thinkingSince === null) this.#thinkingSince = Date.now();
      this.#write(piece, true);
      return;
    }
    if (this.#thinkingSince !== null) {
      const elapsed = (Date.now() - this.#thinkingSince) / 1000;
      this.#updateReply((msg) =>
        msg.thoughtSeconds === undefined ? { ...msg, thoughtSeconds: elapsed } : msg,
      );
    }
    if (this.#snapshot.action !== "") this.#emit({ action: "" });
    this.#write(piece, false);
  }

  #applyGrounding(meta: Record<string, unknown>): void {
    const replyID = this.#snapshot.replyID;
    const currentMsg = this.#snapshot.chat.messages.find((m) => m.id === replyID);
    const offset = currentMsg?.sources.length ?? 0;
    const found = parseGrounding(meta, offset);
    if (found.queries.length > 0 && !currentMsg?.actions.includes(SEARCHING_LABEL)) {
      this.#note(SEARCHING_LABEL);
    }
    this.#updateReply((msg) => {
      const queries = [...msg.queries, ...found.queries.filter((q) => !msg.queries.includes(q))];
      const clean = deduplicatedSourcesAndCitations(
        [...msg.sources, ...found.sources],
        [...msg.citations, ...found.citations],
      );
      return {
        ...msg,
        queries,
        sources: clean.sources,
        citations: clean.citations,
      };
    });
  }

  async #createImage(prompt: string, signal: AbortSignal): Promise<Record<string, unknown>> {
    const body: Record<string, unknown> = {
      contents: [{ role: "user", parts: [{ text: prompt }] }],
      generationConfig: { responseModalities: ["TEXT", "IMAGE"] },
    };
    const made: string[] = [];
    try {
      for await (const chunk of this.#turns.events(FRIDAY_IMAGE_MODEL, body, signal)) {
        if (isRecord(chunk["error"])) {
          const msg = chunk["error"]["message"];
          throw createChatError(typeof msg === "string" ? msg : "The image failed");
        }
        const candidates = Array.isArray(chunk["candidates"]) ? chunk["candidates"] : [];
        const first = candidates[0];
        const content = isRecord(first) && isRecord(first["content"]) ? first["content"] : null;
        const parts = content && Array.isArray(content["parts"]) ? content["parts"] : [];
        for (const rawPart of parts) {
          if (!isRecord(rawPart) || !isRecord(rawPart["inlineData"])) continue;
          const data = rawPart["inlineData"]["data"];
          if (typeof data === "string" && data.length > 0) made.push(data);
        }
      }
    } catch (error) {
      if (signal.aborted || isAbortError(error)) throw error;
      return {
        status: "error",
        message: error instanceof Error ? error.message : FRIDAY_TOOL_REPLIES.imageFailed,
      };
    }
    if (made.length === 0) {
      return { status: "error", message: FRIDAY_TOOL_REPLIES.noImage };
    }
    this.#updateReply((msg) => ({ ...msg, images: [...msg.images, ...made] }));
    return { status: "ok", message: FRIDAY_TOOL_REPLIES.imagesCreated(made.length) };
  }

  async #askQuestion(
    args: Record<string, unknown>,
    signal: AbortSignal,
  ): Promise<Record<string, unknown>> {
    const rawQuestions = Array.isArray(args["questions"]) ? args["questions"] : [];
    const parsed: ChatQuestion[] = [];
    for (let i = 0; i < rawQuestions.length; i += 1) {
      const item = rawQuestions[i];
      if (!isRecord(item)) continue;
      const text = typeof item["question"] === "string" ? item["question"].trim() : "";
      if (!text) continue;
      const idRaw = typeof item["id"] === "string" ? item["id"].trim() : "";
      const header = typeof item["header"] === "string" ? item["header"] : "";
      const multiSelect = item["multi_select"] === true || item["multiSelect"] === true;
      const rawOptions = Array.isArray(item["options"]) ? item["options"] : [];
      const options: ChatQuestionOption[] = [];
      for (const rawOpt of rawOptions) {
        if (!isRecord(rawOpt)) continue;
        const label = typeof rawOpt["label"] === "string" ? rawOpt["label"].trim() : "";
        if (!label) continue;
        options.push({
          label,
          description: typeof rawOpt["description"] === "string" ? rawOpt["description"] : "",
        });
      }
      parsed.push({ id: idRaw || `q${i + 1}`, header, question: text, options, multiSelect });
    }
    if (parsed.length === 0) {
      return { status: "error", message: FRIDAY_TOOL_REPLIES.noQuestions };
    }
    this.#finishQuestion({ kind: "cancelled" });
    if (signal.aborted) return { status: "cancelled" };

    const pending: PendingChatQuestion = {
      id: createUuid(),
      title: typeof args["title"] === "string" ? args["title"] : "",
      questions: parsed,
    };

    const resolution = await new Promise<QuestionResolution>((resolve) => {
      const onAbort = () => this.#finishQuestion({ kind: "cancelled" });
      signal.addEventListener("abort", onAbort, { once: true });
      this.#questionResolver = (res) => {
        signal.removeEventListener("abort", onAbort);
        resolve(res);
      };
      this.#emit({ pendingQuestion: pending });
    });

    if (resolution.kind === "cancelled") return { status: "cancelled" };
    return { status: "answered", answers: resolution.answers, text: resolution.text };
  }

  async #reply(replyIndex: number, mode: ChatMode, signal: AbortSignal): Promise<void> {
    this.#thinkingSince = null;
    const priorMessages = this.#snapshot.chat.messages.slice(0, replyIndex);
    const latestUser = [...priorMessages].reverse().find((m) => m.role === "user");
    try {
      const contents: Array<Record<string, unknown>> = priorMessages
        .map((m) => this.#toContent(m))
        .filter((c) => Array.isArray(c["parts"]) && c["parts"].length > 0);
      if (this.#attach && contents.length > 0) {
        const last = contents[contents.length - 1];
        if (last && last["role"] === "user" && Array.isArray(last["parts"])) {
          const extra = await this.#attach(this.#snapshot.chat.id, latestUser?.text ?? "");
          if (extra.length > 0) {
            last["parts"] = [...last["parts"], ...extra];
          }
        }
      }
      const persona = await this.#persona();
      const toolDecls = await this.#tools.declarations();
      const declarations = [...toolDecls, CREATE_IMAGE_DECLARATION, ASK_QUESTION_DECLARATION];
      for (let round = 0; round < 8; round += 1) {
        const body = this.#buildRequest(persona, contents, declarations, mode);
        const parts: Array<Record<string, unknown>> = [];
        const grounding: Record<string, unknown> = {};
        for await (const chunk of this.#turns.events(
          this.#model ?? chatModelForMode(mode),
          body,
          signal,
        )) {
          if (isRecord(chunk["error"])) {
            const msg = chunk["error"]["message"];
            throw createChatError(typeof msg === "string" ? msg : "The reply failed");
          }
          const candidates = Array.isArray(chunk["candidates"]) ? chunk["candidates"] : [];
          const candidate = isRecord(candidates[0]) ? candidates[0] : null;
          const meta =
            candidate && isRecord(candidate["groundingMetadata"])
              ? candidate["groundingMetadata"]
              : null;
          if (meta && Object.keys(meta).length > 0) {
            Object.assign(grounding, meta);
            if (Array.isArray(meta["webSearchQueries"]) && meta["webSearchQueries"].length > 0) {
              this.#note(SEARCHING_LABEL);
            }
          }
          const content =
            candidate && isRecord(candidate["content"]) ? candidate["content"] : null;
          const newParts =
            content && Array.isArray(content["parts"]) ? content["parts"].filter(isRecord) : [];
          for (const part of newParts) {
            parts.push(part);
            this.#receivePart(part);
          }
        }
        this.#flush();
        if (Object.keys(grounding).length > 0) this.#applyGrounding(grounding);
        if (parts.length === 0) throw createChatError("Friday returned no answer");

        contents.push({
          role: "model",
          parts: parts.filter((p) => p["thought"] !== true),
        });
        const calls = parts
          .map((p) => p["functionCall"])
          .filter(isRecord);
        if (calls.length === 0) break;

        const responses: Array<Record<string, unknown>> = [];
        const images: Array<Record<string, unknown>> = [];
        for (const call of calls) {
          if (signal.aborted) {
            const abortErr = new Error("Aborted");
            abortErr.name = "AbortError";
            throw abortErr;
          }
          const name = typeof call["name"] === "string" ? call["name"] : "";
          const args = isRecord(call["args"]) ? call["args"] : {};
          let result: Record<string, unknown>;
          if (name === "create_image") {
            this.#note("Creating image");
            result = await this.#createImage(
              typeof args["prompt"] === "string" ? args["prompt"] : "",
              signal,
            );
          } else if (name === "ask_question") {
            this.#note("Waiting for your answer");
            result = await this.#askQuestion(args, signal);
          } else {
            this.#note(this.#tools.label(name, args));
            result = await this.#tools.run(name, args);
          }
          if (signal.aborted) {
            const abortErr = new Error("Aborted");
            abortErr.name = "AbortError";
            throw abortErr;
          }
          if (typeof result["image"] === "string" && result["image"].length > 0) {
            images.push({ inlineData: { mimeType: "image/jpeg", data: result["image"] } });
            const stripped = { ...result };
            delete stripped["image"];
            result = stripped;
          }
          const response: Record<string, unknown> = { name, response: result };
          if (call["id"] !== undefined) response["id"] = call["id"];
          responses.push({ functionResponse: response });
        }
        contents.push({ role: "user", parts: [...responses, ...images] });
        this.#emit({ action: "" });
        const replyMsg = this.#snapshot.chat.messages.find((m) => m.id === this.#snapshot.replyID);
        if (replyMsg && replyMsg.text.length > 0) {
          this.#write("\n\n");
        }
      }
    } catch (error) {
      if (!signal.aborted && !isAbortError(error)) {
        this.#emit({
          failure: error instanceof Error ? error.message : "Friday could not answer.",
        });
      }
    }

    this.#finishQuestion({ kind: "cancelled" });
    this.#flush();

    const messageID = this.#snapshot.replyID;
    const messages = [...this.#snapshot.chat.messages];
    const index = messageID ? messages.findIndex((m) => m.id === messageID) : -1;
    let finishedReply: ChatMessage | null = null;
    if (index >= 0) {
      const existing = messages[index];
      if (existing) {
        let msg = existing;
        const answered = msg.text.length > 0 || msg.images.length > 0 || msg.files.length > 0;
        if (answered) {
          if (msg.versions.length > 0) {
            const versions = [...msg.versions, asVariant(msg)];
            msg = { ...msg, versions, version: versions.length - 1 };
          }
          messages[index] = msg;
          finishedReply = msg;
        } else if (msg.versions.length === 0) {
          messages.splice(index, 1);
        } else {
          const fallback = msg.versions[msg.version];
          if (fallback) {
            let restored = showVariant(msg, fallback);
            if (restored.versions.length === 1) restored = { ...restored, versions: [] };
            messages[index] = restored;
          }
        }
      }
    }

    const updatedChat: Chat = {
      ...this.#snapshot.chat,
      messages,
      updated: Date.now() / 1000,
    };
    this.#store.put(updatedChat, this.#store.entries[updatedChat.id]?.base ?? null, true);
    this.#emit({
      chat: updatedChat,
      replyID: null,
      action: "",
      replying: false,
      summaries: this.#store.summaries,
      archived: this.#store.archived,
    });
    this.#abortController = null;

    if (finishedReply && latestUser) {
      this.#onReplyFinished?.(latestUser.text, finishedReply.text, finishedReply.actions);
    }

    if (this.#fresh) {
      this.#fresh = false;
      this.#queued = false;
      this.#emit({ chat: createEmptyChat() });
    } else if (this.#queued) {
      this.#queued = false;
      this.#answer();
    }
  }
}

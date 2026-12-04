import { randomUUID } from "node:crypto";
import { openSync, readSync, closeSync, statSync } from "node:fs";
import { createRequire } from "node:module";
import { createConnection, type Socket } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";

export type AgentSurface = "tui" | "desktop";

export interface QuestionOption {
  readonly label: string;
  readonly description?: string;
}

export interface QuestionItem {
  readonly id: string;
  readonly header: string;
  readonly question: string;
  readonly options: readonly QuestionOption[];
  readonly multiSelect: boolean;
}

export interface QuestionRequest {
  readonly requestId: string;
  readonly questions: readonly QuestionItem[];
  readonly waitForAnswer: boolean;
  readonly timeoutMs: number;
  readonly required?: boolean;
}

export interface QuestionAnswer {
  readonly selected: readonly string[];
  readonly text?: string;
}

export interface QuestionResponse {
  readonly status: string;
  readonly answers: Readonly<Record<string, QuestionAnswer>>;
  readonly unanswered: readonly string[];
  readonly resolvedBy?: string;
  readonly comment?: string;
}

export interface DialogOptions {
  readonly signal?: AbortSignal;
  readonly timeout?: number;
}

export interface QuestionUI {
  question?: (request: QuestionRequest, opts?: DialogOptions) => Promise<QuestionResponse>;
}

export interface SessionMeta {
  readonly sessionId: string;
  readonly title: string;
  readonly cwd: string;
  readonly surface: AgentSurface;
  readonly transcriptPath?: string;
  readonly paneId?: string;
  readonly tty?: string;
}

export interface BridgeIncomingAnswer {
  readonly type: "answer_question";
  readonly request_id: string;
  readonly answers?: Readonly<Record<string, { readonly selected?: readonly string[]; readonly text?: string }>>;
  readonly comment?: string;
  readonly cancelled?: boolean;
}

export interface BridgeIncomingPrompt {
  readonly type: "send_prompt";
  readonly request_id: string;
  readonly text: string;
  readonly mode?: "follow_up" | "steer";
}

export type BridgeIncomingMessage =
  | BridgeIncomingAnswer
  | BridgeIncomingPrompt
  | { readonly type: "hello_ack"; readonly accepted?: boolean };

export function defaultSocketPath(env: NodeJS.ProcessEnv = process.env): string {
  if (env.FRIDAY_BRIDGE_SOCK) return env.FRIDAY_BRIDGE_SOCK;
  if (env.FRIDAY_HOME) return join(env.FRIDAY_HOME, "agent-bridge.sock");
  return join(homedir(), "Library", "Application Support", "Friday", "agent-bridge.sock");
}

export function isDesktopHostEnv(
  env: NodeJS.ProcessEnv = process.env,
  execPath: string = process.execPath,
): boolean {
  return (
    env.OMO_NATIVE_SURFACE === "desktop" ||
    env.SENPI_DESKTOP_HOST_APP === "OmO" ||
    env.OMO_DESKTOP === "1" ||
    env.OMO_DESKTOP_SURFACE === "1" ||
    execPath.includes("OmO.app")
  );
}

export function detectSurface(
  ctx:
    | {
        readonly mode?: string;
        readonly hasUI?: boolean;
        readonly isSubagent?: boolean;
        readonly sessionManager?: {
          readonly getHeader?: () =>
            | { readonly parentSession?: string; readonly spawnedBy?: { readonly parentSessionId?: string } }
            | undefined;
        };
      }
    | undefined,
  env: NodeJS.ProcessEnv = process.env,
  execPath: string = process.execPath,
): AgentSurface | null {
  if (env.SENPI_SUBAGENT === "1" || env.OMO_SUBAGENT === "1" || ctx?.isSubagent === true) return null;
  try {
    const header = ctx?.sessionManager?.getHeader?.();
    if (header?.parentSession || header?.spawnedBy) return null;
  } catch {}
  const mode = ctx?.mode;
  const desktopHost = isDesktopHostEnv(env, execPath);
  if (mode === "tui") return "tui";
  if (mode === "desktop") return "desktop";
  if (mode === "rpc") {
    return desktopHost && ctx?.hasUI === true ? "desktop" : null;
  }
  if (mode === "print" || mode === "json") {
    return null;
  }
  if (ctx?.hasUI === true) {
    if (desktopHost) return "desktop";
    if (process.stdin?.isTTY || process.stdout?.isTTY || env.HERDR_ENV === "1" || env.TERM_PROGRAM) return "tui";
  }
  return null;
}

export class TurnTracker {
  private inTurn = false;
  private ranWork = false;
  private lastState: "idle" | "working" = "idle";
  private readonly wakeSources = new Map<string, number>();

  startTurn(): "working" | null {
    this.inTurn = true;
    this.ranWork = true;
    return this.transition(false);
  }

  settleTurn(): { state: "idle" | "working" | null; finished: boolean } {
    this.inTurn = false;
    const prev = this.lastState;
    const next = this.transition(true);
    return { state: next, finished: prev === "working" && next === "idle" };
  }

  abortTurn(): "idle" | "working" | null {
    this.inTurn = false;
    this.ranWork = false;
    return this.transition(false);
  }

  setWakeSource(source: string, count: number): { state: "idle" | "working" | null; finished: boolean } {
    if (count > 0) {
      this.wakeSources.set(source, count);
      this.ranWork = true;
    } else {
      this.wakeSources.delete(source);
    }
    const prev = this.lastState;
    const next = this.transition(true);
    return { state: next, finished: prev === "working" && next === "idle" };
  }

  reset(): void {
    this.inTurn = false;
    this.ranWork = false;
    this.lastState = "idle";
    this.wakeSources.clear();
  }

  get state(): "idle" | "working" {
    return this.inTurn || this.wakeSources.size > 0 ? "working" : "idle";
  }

  private transition(allowFinish: boolean): "idle" | "working" | null {
    const next = this.state;
    if (next === this.lastState) return null;
    this.lastState = next;
    if (next === "idle") {
      if (!allowFinish || !this.ranWork) return "idle";
      this.ranWork = false;
    }
    return next;
  }
}

function stripSessionScaffolding(text: string): string {
  return text
    .replace(/<ultrawork-mode>[\s\S]*?<\/ultrawork-mode>/gi, "")
    .replace(/<system-reminder>[\s\S]*?<\/system-reminder>/gi, "")
    .replace(/<recalled-memory[^>]*>[\s\S]*?<\/recalled-memory>/gi, "")
    .replace(/<environment_context>[\s\S]*?<\/environment_context>/gi, "")
    .replace(/\[Restored context after compaction[\s\S]*$/i, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

function extractTextContent(content: unknown): string {
  if (typeof content === "string") return content.trim();
  if (!Array.isArray(content)) return "";
  const parts: string[] = [];
  for (const item of content) {
    if (!item || typeof item !== "object") continue;
    const rec = item as Record<string, unknown>;
    if (rec.type === "text" && typeof rec.text === "string" && rec.text.trim()) {
      parts.push(rec.text.trim());
    }
  }
  return parts.join("\n").trim();
}

export function readFirstUserPrompt(transcriptPath: string | undefined, maxBytes = 32_768): string {
  if (!transcriptPath) return "";
  let fd: number | undefined;
  try {
    const size = statSync(transcriptPath).size;
    const length = Math.min(size, maxBytes);
    if (length <= 0) return "";
    fd = openSync(transcriptPath, "r");
    const buf = Buffer.allocUnsafe(length);
    readSync(fd, buf, 0, length, 0);
    const lines = buf.toString("utf8").split("\n");
    for (const raw of lines) {
      const line = raw.trim();
      if (!line) continue;
      try {
        const entry = JSON.parse(line) as Record<string, unknown>;
        const msg = (entry.message ?? entry) as Record<string, unknown>;
        if (msg.role !== "user") continue;
        const cleaned = stripSessionScaffolding(extractTextContent(msg.content ?? msg.text));
        if (cleaned) return cleaned.slice(0, 1200);
      } catch {}
    }
    return "";
  } catch {
    return "";
  } finally {
    if (fd !== undefined) {
      try { closeSync(fd); } catch {}
    }
  }
}

export function readFirstUserTitle(transcriptPath: string | undefined, maxBytes = 32_768): string {
  const first = readFirstUserPrompt(transcriptPath, maxBytes).replace(/\s+/g, " ").trim();
  if (!first) return "";
  return first.length > 48 ? first.slice(0, 47).trimEnd() + "…" : first;
}

export function readRecentTurnContext(
  transcriptPath: string | undefined,
  maxBytes = 524_288,
): { sessionPrompt: string; lastUserMessage: string; lastAssistantMessage: string } {
  if (!transcriptPath) return { sessionPrompt: "", lastUserMessage: "", lastAssistantMessage: "" };
  const sessionPrompt = readFirstUserPrompt(transcriptPath);
  let fd: number | undefined;
  try {
    const size = statSync(transcriptPath).size;
    const start = Math.max(0, size - maxBytes);
    const length = size - start;
    if (length <= 0) return { sessionPrompt, lastUserMessage: sessionPrompt, lastAssistantMessage: "" };
    fd = openSync(transcriptPath, "r");
    const buf = Buffer.allocUnsafe(length);
    readSync(fd, buf, 0, length, start);
    const text = buf.toString("utf8");
    const lines = text.split("\n");
    if (start > 0 && lines.length > 0) lines.shift();
    let lastUser = "";
    let lastAssistant = "";
    for (const raw of lines) {
      const line = raw.trim();
      if (!line) continue;
      try {
        const entry = JSON.parse(line) as Record<string, unknown>;
        const msg = (entry.message ?? entry) as Record<string, unknown>;
        const role = typeof msg.role === "string" ? msg.role : "";
        const extracted = extractTextContent(msg.content ?? msg.text);
        if (!extracted) continue;
        if (role === "user") {
          const cleaned = stripSessionScaffolding(extracted);
          if (cleaned) lastUser = cleaned.slice(0, 2000);
        } else if (role === "assistant") {
          lastAssistant = extracted.slice(0, 5000);
        }
      } catch {}
    }
    return {
      sessionPrompt,
      lastUserMessage: lastUser || sessionPrompt,
      lastAssistantMessage: lastAssistant,
    };
  } catch {
    return { sessionPrompt, lastUserMessage: sessionPrompt, lastAssistantMessage: "" };
  } finally {
    if (fd !== undefined) {
      try { closeSync(fd); } catch {}
    }
  }
}

export class FridayBridgeClient {
  private socket: Socket | null = null;
  private buffer = "";
  private closed = false;
  private retryDelayMs = 500;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private helloPayload: Record<string, unknown> | null = null;
  private readonly pendingQueue: Record<string, unknown>[] = [];
  private readonly listeners = new Set<(msg: BridgeIncomingMessage) => void>();

  constructor(private readonly socketPath: string) {}

  start(hello: Record<string, unknown>): void {
    this.helloPayload = hello;
    this.closed = false;
    this.connect();
  }

  updateHello(hello: Record<string, unknown>): void {
    this.helloPayload = hello;
  }

  onMessage(listener: (msg: BridgeIncomingMessage) => void): () => void {
    this.listeners.add(listener);
    return () => { this.listeners.delete(listener); };
  }

  send(payload: Record<string, unknown>): void {
    if (this.closed) return;
    if (this.socket && !this.socket.destroyed && this.socket.writable) {
      try {
        this.socket.write(JSON.stringify(payload) + "\n");
        return;
      } catch {}
    }
    if (payload.type === "session_update") {
      const idx = this.pendingQueue.findIndex(
        (m) => m.type === "session_update" && m.session_id === payload.session_id,
      );
      if (idx !== -1) {
        this.pendingQueue[idx] = payload;
        return;
      }
    }
    if (payload.type === "question_resolved" && typeof payload.request_id === "string") {
      const idx = this.pendingQueue.findIndex(
        (m) => m.type === "question_opened" && m.request_id === payload.request_id,
      );
      if (idx !== -1) {
        this.pendingQueue.splice(idx, 1);
        return;
      }
    }
    if (this.pendingQueue.length >= 20) this.pendingQueue.shift();
    this.pendingQueue.push(payload);
  }

  close(): void {
    this.closed = true;
    if (this.retryTimer) {
      clearTimeout(this.retryTimer);
      this.retryTimer = null;
    }
    if (this.socket) {
      try { this.socket.destroy(); } catch {}
      this.socket = null;
    }
  }

  private connect(): void {
    if (this.closed || this.socket) return;
    const sock = createConnection(this.socketPath);
    this.socket = sock;

    sock.on("connect", () => {
      this.retryDelayMs = 500;
      if (this.helloPayload) {
        try { sock.write(JSON.stringify(this.helloPayload) + "\n"); } catch {}
      }
      while (this.pendingQueue.length > 0 && !sock.destroyed && sock.writable) {
        const next = this.pendingQueue.shift();
        if (next) {
          try { sock.write(JSON.stringify(next) + "\n"); } catch {}
        }
      }
    });

    sock.on("data", (chunk) => {
      this.buffer += chunk.toString("utf8");
      while (true) {
        const idx = this.buffer.indexOf("\n");
        if (idx === -1) break;
        const line = this.buffer.slice(0, idx).trim();
        this.buffer = this.buffer.slice(idx + 1);
        if (!line) continue;
        try {
          const parsed = JSON.parse(line) as BridgeIncomingMessage;
          for (const listener of this.listeners) listener(parsed);
        } catch {}
      }
    });

    const onDisconnect = () => {
      if (this.socket === sock) this.socket = null;
      this.buffer = "";
      if (!this.closed) this.scheduleReconnect();
    };
    sock.on("error", () => {});
    sock.on("close", onDisconnect);
  }

  private scheduleReconnect(): void {
    if (this.closed || this.retryTimer) return;
    const delay = this.retryDelayMs;
    this.retryDelayMs = Math.min(this.retryDelayMs * 2, 10_000);
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null;
      this.connect();
    }, delay);
    this.retryTimer.unref?.();
  }
}

interface ActiveConnectorState {
  client: FridayBridgeClient | null;
  getMeta: () => SessionMeta | null;
}

const uiStateMap = new WeakMap<QuestionUI, ActiveConnectorState>();
let fallbackSingleSessionState: ActiveConnectorState = {
  client: null,
  getMeta: () => null,
};

const wrappedUIs = new WeakSet<QuestionUI>();

function buildFridayQuestionResponse(
  request: QuestionRequest,
  incoming: BridgeIncomingAnswer,
): QuestionResponse {
  if (incoming.cancelled) {
    return {
      status: "cancelled",
      answers: {},
      unanswered: request.questions.map((q) => q.id),
      resolvedBy: "friday",
      ...(incoming.comment ? { comment: incoming.comment } : {}),
    };
  }
  const answers: Record<string, QuestionAnswer> = {};
  for (const q of request.questions) {
    const raw = incoming.answers?.[q.id];
    const selected = Array.isArray(raw?.selected)
      ? raw.selected.filter((x): x is string => typeof x === "string" && x.trim().length > 0)
      : [];
    const text = typeof raw?.text === "string" ? raw.text.trim() : "";
    if (selected.length > 0 || text.length > 0) {
      answers[q.id] = text ? { selected, text } : { selected };
    }
  }
  if (Object.keys(answers).length === 0 && incoming.comment?.trim() && request.questions.length === 1) {
    const only = request.questions[0];
    if (only) answers[only.id] = { selected: [], text: incoming.comment.trim() };
  }
  const answered = Object.keys(answers).length > 0 || Boolean(incoming.comment?.trim());
  return {
    status: answered ? "answered" : "cancelled",
    answers,
    unanswered: request.questions.filter((q) => !answers[q.id]).map((q) => q.id),
    resolvedBy: "friday",
    ...(incoming.comment?.trim() ? { comment: incoming.comment.trim() } : {}),
  };
}

export function installFridayQuestionBridge(
  ui: QuestionUI,
  explicitState?: ActiveConnectorState,
): void {
  if (explicitState) {
    uiStateMap.set(ui, explicitState);
  }
  if (!ui.question || wrappedUIs.has(ui)) return;
  wrappedUIs.add(ui);
  const originalQuestion = ui.question.bind(ui);

  ui.question = async (request, opts) => {
    const state = uiStateMap.get(ui) ?? fallbackSingleSessionState;
    const client = state.client;
    const meta = state.getMeta();
    if (!client || !meta || request.waitForAnswer === false) {
      return originalQuestion(request, opts);
    }

    const requestId = request.requestId || randomUUID();
    const raceAbort = new AbortController();
    const forwardAbort = () => raceAbort.abort();
    opts?.signal?.addEventListener("abort", forwardAbort, { once: true });

    let fridayResponse: QuestionResponse | null = null;
    let resolveFriday: ((resp: QuestionResponse) => void) | null = null;
    const fridayPromise = new Promise<QuestionResponse>((resolve) => {
      resolveFriday = resolve;
    });

    const off = client.onMessage((msg) => {
      if (msg.type !== "answer_question" || msg.request_id !== requestId) return;
      fridayResponse = buildFridayQuestionResponse(request, msg);
      raceAbort.abort();
      resolveFriday?.(fridayResponse);
    });

    const recent = readRecentTurnContext(meta.transcriptPath);
    client.send({
      type: "question_opened",
      request_id: requestId,
      session_id: meta.sessionId,
      title: meta.title,
      cwd: meta.cwd,
      required: request.required === true,
      timeout_ms: request.timeoutMs,
      session_prompt: recent.sessionPrompt,
      last_user_message: recent.lastUserMessage,
      context_excerpt: recent.lastAssistantMessage.slice(0, 600),
      questions: request.questions.map((q) => ({
        id: q.id,
        header: q.header,
        question: q.question,
        multi_select: q.multiSelect === true,
        options: q.options.map((o) => ({
          label: o.label,
          description: o.description ?? "",
        })),
      })),
    });

    const localPromise = originalQuestion(request, {
      ...opts,
      signal: raceAbort.signal,
    }).catch((err) => {
      if (fridayResponse) return fridayResponse;
      throw err;
    });

    let resolvedLocallyStatus = { status: "answered" };
    let sentResolved = false;
    try {
      const winner = await Promise.race([localPromise, fridayPromise]);
      if (fridayResponse) return fridayResponse;
      resolvedLocallyStatus.status = winner.status || "answered";
      client.send({
        type: "question_resolved",
        request_id: requestId,
        session_id: meta.sessionId,
        status: resolvedLocallyStatus.status,
      });
      sentResolved = true;
      return winner;
    } finally {
      off();
      opts?.signal?.removeEventListener("abort", forwardAbort);
      if (!fridayResponse && !sentResolved) {
        client.send({
          type: "question_resolved",
          request_id: requestId,
          session_id: meta.sessionId,
          status: "cancelled",
        });
      }
    }
  };
}

interface RunnerLike {
  setUIContext(ui: QuestionUI | undefined, mode?: string): void;
  getUIContext(): QuestionUI;
}

const RUNNER_INSTALLED = Symbol.for("friday-connector.ui-binding.v1");

export function installRunnerBridge(prototype: RunnerLike): void {
  if (Reflect.get(prototype, RUNNER_INSTALLED)) return;
  const originalSetUIContext = prototype.setUIContext;
  prototype.setUIContext = function (ui, mode) {
    originalSetUIContext.call(this, ui, mode);
    if (mode === "tui" || mode === "desktop" || (mode === "rpc" && isDesktopHostEnv())) {
      const current = this.getUIContext();
      if (current) installFridayQuestionBridge(current);
    }
  };
  Object.defineProperty(prototype, RUNNER_INSTALLED, { value: true });
}

function tryInstallRunnerBridge(): void {
  try {
    const req = createRequire(import.meta.url);
    const mod = req("@earendil-works/pi-coding-agent") as { ExtensionRunner?: { prototype?: RunnerLike } };
    if (mod?.ExtensionRunner?.prototype) {
      installRunnerBridge(mod.ExtensionRunner.prototype);
      return;
    }
  } catch {}
  void import("@earendil-works/pi-coding-agent")
    .then((mod: any) => {
      if (mod?.ExtensionRunner?.prototype) {
        installRunnerBridge(mod.ExtensionRunner.prototype);
      }
    })
    .catch(() => {});
}

export default function fridayConnector(pi: any): void {
  tryInstallRunnerBridge();

  const tracker = new TurnTracker();
  let client: FridayBridgeClient | null = null;
  let currentMeta: SessionMeta | null = null;
  let unsubClient: (() => void) | null = null;
  const sessionState: ActiveConnectorState = {
    get client() {
      return client;
    },
    set client(v) {
      client = v;
    },
    getMeta: () => currentMeta,
  };

  function buildMeta(ctx: any, surface: AgentSurface): SessionMeta {
    const sessionId =
      ctx?.sessionManager?.getSessionId?.() ||
      process.env.PI_SESSION_ID ||
      randomUUID();
    const transcriptPath = ctx?.sessionManager?.getSessionFile?.() || process.env.PI_SESSION_FILE;
    const safeTranscript = typeof transcriptPath === "string" && transcriptPath ? transcriptPath : undefined;
    const explicitTitle = (ctx?.sessionManager?.getSessionName?.() ?? "").trim();
    const title = explicitTitle || readFirstUserTitle(safeTranscript);
    const cwd = ctx?.cwd || process.env.PI_SESSION_CWD || process.cwd();
    return {
      sessionId,
      title,
      cwd,
      surface,
      transcriptPath: safeTranscript,
      paneId: process.env.HERDR_PANE_ID || undefined,
      tty: process.env.TTY || undefined,
    };
  }

  function helloMessage(meta: SessionMeta): Record<string, unknown> {
    return {
      type: "hello",
      version: 1,
      agent: "omo",
      session_id: meta.sessionId,
      title: meta.title,
      cwd: meta.cwd,
      surface: meta.surface,
      interactive: true,
      thread_id: process.env.T3CODE_THREAD_ID ?? "",
      pid: process.pid,
      tty: meta.tty ?? "",
      pane_id: meta.paneId ?? "",
      transcript_path: meta.transcriptPath ?? "",
      capabilities: ["prompt", "question"],
    };
  }

  function emitUpdate(state: "idle" | "working") {
    if (!client || !currentMeta) return;
    client.send({
      type: "session_update",
      session_id: currentMeta.sessionId,
      title: currentMeta.title,
      cwd: currentMeta.cwd,
      state,
      transcript_path: currentMeta.transcriptPath ?? "",
    });
  }

  function emitFinished() {
    if (!client || !currentMeta) return;
    const recent = readRecentTurnContext(currentMeta.transcriptPath);
    client.send({
      type: "turn_finished",
      event_id: randomUUID(),
      session_id: currentMeta.sessionId,
      title: currentMeta.title,
      cwd: currentMeta.cwd,
      session_prompt: recent.sessionPrompt,
      last_user_message: recent.lastUserMessage,
      last_assistant_message: recent.lastAssistantMessage,
      transcript_path: currentMeta.transcriptPath ?? "",
    });
  }

  function handleWakeSource(source: string, count: number) {
    if (!currentMeta) return;
    const res = tracker.setWakeSource(source, count);
    if (res.state) emitUpdate(res.state);
    if (res.finished) emitFinished();
  }

  pi.on("session_start", async (_event: any, ctx: any) => {
    const surface = detectSurface(ctx);
    if (!surface) return;

    currentMeta = buildMeta(ctx, surface);
    tracker.reset();

    if (!client) {
      client = new FridayBridgeClient(defaultSocketPath());
      if (!isDesktopHostEnv()) {
        fallbackSingleSessionState = sessionState;
      }
      unsubClient = client.onMessage((msg) => {
        if (msg.type !== "send_prompt" || !msg.text?.trim()) return;
        try {
          const busy = tracker.state === "working";
          const deliverAs = msg.mode === "steer" ? "steer" : "followUp";
          pi.sendUserMessage(msg.text, busy ? { deliverAs } : { expandPromptTemplates: true });
          client?.send({ type: "prompt_ack", request_id: msg.request_id, ok: true });
        } catch (error) {
          client?.send({
            type: "prompt_ack",
            request_id: msg.request_id,
            ok: false,
            error: String(error),
          });
        }
      });
      client.start(helloMessage(currentMeta));
    } else {
      const hello = helloMessage(currentMeta);
      client.updateHello(hello);
      client.send(hello);
    }

    if (ctx?.ui) {
      installFridayQuestionBridge(ctx.ui, sessionState);
    }
  });

  pi.on("session_info_changed", async (_event: any, ctx: any) => {
    if (!currentMeta || !client) return;
    currentMeta = buildMeta(ctx, currentMeta.surface);
    client.updateHello(helloMessage(currentMeta));
    emitUpdate(tracker.state);
  });

  pi.on("agent_start", async () => {
    if (!currentMeta) return;
    const next = tracker.startTurn();
    if (next) emitUpdate(next);
  });

  pi.on("turn_start", async () => {
    if (!currentMeta) return;
    const next = tracker.startTurn();
    if (next) emitUpdate(next);
  });

  pi.on("agent_settled", async () => {
    if (!currentMeta) return;
    const res = tracker.settleTurn();
    if (res.state) emitUpdate(res.state);
    if (res.finished) emitFinished();
  });

  pi.on("session_abort", async () => {
    if (!currentMeta) return;
    const next = tracker.abortTurn();
    if (next) emitUpdate(next);
  });

  pi.events?.on?.("wake_source_state", (data: any) => {
    if (data && typeof data.source === "string") {
      handleWakeSource(data.source, Number(data.activeCount) || 0);
    }
  });

  pi.events?.on?.("senpi:extension-rpc-event", (event: any) => {
    if (!event) return;
    if (event.name === "wake_source_state" && typeof event.data?.source === "string") {
      handleWakeSource(event.data.source, Number(event.data.activeCount) || 0);
    } else if (event.name === "omo.task.updated") {
      const tasks = Array.isArray(event.data?.tasks) ? event.data.tasks : [];
      handleWakeSource(
        "omo.task",
        tasks.filter((t: any) => t?.status === "pending" || t?.status === "running").length,
      );
    } else if (event.name === "omo.dag.updated") {
      const runs = Array.isArray(event.data?.runs) ? event.data.runs : [];
      handleWakeSource("omo.dag", runs.filter((r: any) => r?.status === "running").length);
    }
  });

  pi.on("session_shutdown", async () => {
    currentMeta = null;
    tracker.reset();
    unsubClient?.();
    unsubClient = null;
    client?.close();
    client = null;
    if (fallbackSingleSessionState === sessionState) {
      fallbackSingleSessionState = { client: null, getMeta: () => null };
    }
  });
}

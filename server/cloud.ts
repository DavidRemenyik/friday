import { mkdtemp, rm, mkdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawn } from "node:child_process";

export type CloudTurn = {
  threadId: string;
  status: string;
  reply: string;
  error: string;
  pendingRequests: { requestId: string; questions: unknown[]; summary: string }[];
};

export type BoxSource = { tarGz?: Uint8Array; repo?: { url: string; branch?: string } };

export interface Box {
  readonly id: string;
  provision(): Promise<void>;
  seed(source: BoxSource): Promise<string>;
  thread(args: string[]): Promise<CloudTurn>;
  download(): Promise<Uint8Array | undefined>;
  dispose(): Promise<void>;
}

export type BoxFactory = (sessionId: string) => Box;

const parseTurn = (stdout: string, stderr: string): CloudTurn => {
  let json: Record<string, unknown> | null = null;
  try {
    json = JSON.parse(stdout) as Record<string, unknown>;
  } catch {
    json = null;
  }
  if (!json) {
    const message = (stderr.trim() || stdout.trim()).slice(0, 600);
    return { threadId: "", status: "failed", reply: "", error: message || "The box gave no answer.", pendingRequests: [] };
  }
  const requests = Array.isArray(json.pendingRequests) ? (json.pendingRequests as Record<string, unknown>[]) : [];
  return {
    threadId: typeof json.threadId === "string" ? json.threadId : "",
    status: typeof json.status === "string" ? json.status : "failed",
    reply: typeof json.reply === "string" ? json.reply : "",
    error: typeof json.error === "string" ? json.error : "",
    pendingRequests: requests.map((r) => ({
      requestId: typeof r.requestId === "string" ? r.requestId : "",
      questions: Array.isArray(r.questions) ? (r.questions as unknown[]) : [],
      summary: typeof r.summary === "string" ? r.summary : "",
    })),
  };
};

export class LocalBox implements Box {
  readonly id: string;
  private dir = "";
  private project = "";
  private readonly binPath: string;
  private readonly home: string;
  private readonly runner: (cmd: string[], cwd: string, home: string) => Promise<{ stdout: string; stderr: string }>;

  constructor(id: string, opts?: { binPath?: string; home?: string; runner?: LocalBox["runner"] }) {
    this.id = id;
    this.binPath = opts?.binPath ?? join(process.env.HOME ?? "", "projects/friday-desktop/apps/server/dist/bin.mjs");
    this.home = opts?.home ?? join(process.env.HOME ?? "", ".friday-desktop-dev");
    this.runner = opts?.runner ?? spawnThread;
  }

  async provision() {
    this.dir = await mkdtemp(join(tmpdir(), `friday-box-${this.id}-`));
    this.project = join(this.dir, "project");
    await mkdir(this.project, { recursive: true });
  }

  async seed(source: BoxSource) {
    if (source.repo?.url) {
      const args = ["clone", "--depth", "1", ...(source.repo.branch ? ["--branch", source.repo.branch] : []), source.repo.url, this.project];
      await new Promise<void>((resolve, reject) => {
        const child = spawn("git", args);
        child.on("error", reject);
        child.on("close", (code) => (code === 0 ? resolve() : reject(new Error(`git clone ${code}`))));
      });
    } else if (source.tarGz && source.tarGz.byteLength > 0) {
      await extractTarGz(source.tarGz, this.project);
    }
    return this.project;
  }

  async thread(args: string[]) {
    const { stdout, stderr } = await this.runner([this.binPath, "thread", ...args, "--wait", "--json"], this.dir, this.home);
    return parseTurn(stdout, stderr);
  }

  async download() {
    return this.project ? packTarGz(this.project) : undefined;
  }

  async dispose() {
    if (this.dir) await rm(this.dir, { recursive: true, force: true }).catch(() => {});
    this.dir = "";
  }
}

const spawnThread = (cmd: string[], cwd: string, home: string): Promise<{ stdout: string; stderr: string }> =>
  new Promise((resolve) => {
    const child = spawn("node", cmd, { cwd, env: { ...process.env, T3CODE_HOME: home } });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d) => (stdout += d));
    child.stderr.on("data", (d) => (stderr += d));
    child.on("error", (e) => resolve({ stdout, stderr: stderr + String(e) }));
    child.on("close", () => resolve({ stdout, stderr }));
  });

const extractTarGz = (tarGz: Uint8Array, dir: string): Promise<void> =>
  new Promise((resolve, reject) => {
    const child = spawn("tar", ["xzf", "-", "-C", dir]);
    child.on("error", reject);
    child.on("close", (code) => (code === 0 ? resolve() : reject(new Error(`tar extract ${code}`))));
    child.stdin.write(Buffer.from(tarGz));
    child.stdin.end();
  });

const packTarGz = (dir: string): Promise<Uint8Array> =>
  new Promise((resolve, reject) => {
    const child = spawn("tar", ["czf", "-", "-C", dir, "."]);
    const chunks: Buffer[] = [];
    child.stdout.on("data", (d) => chunks.push(Buffer.from(d)));
    child.on("error", reject);
    child.on("close", (code) => (code === 0 ? resolve(new Uint8Array(Buffer.concat(chunks))) : reject(new Error(`tar pack ${code}`))));
  });

type Session = { uid: string; box: Box; threadId: string; lastTurn: CloudTurn; changed?: Uint8Array };

const b64 = (bytes: Uint8Array) => Buffer.from(bytes).toString("base64");
const unb64 = (text: string) => new Uint8Array(Buffer.from(text, "base64"));
const uuid = () => crypto.randomUUID();

export type CloudNotify = (uid: string, sessionId: string, summary: string) => void | Promise<void>;

export class CloudSessions {
  private readonly sessions = new Map<string, Session>();
  private readonly factory: BoxFactory;
  private readonly notify?: CloudNotify;

  constructor(factory: BoxFactory, notify?: CloudNotify) {
    this.factory = factory;
    this.notify = notify;
  }

  private async announce(uid: string, sessionId: string, turn: CloudTurn) {
    const pending = turn.pendingRequests[0];
    if (pending && this.notify) await this.notify(uid, sessionId, pending.summary || "Your cloud task needs you.");
  }

  async start(uid: string, input: { goal: string; agent?: string; folderTarGz?: string; repo?: { url: string; branch?: string } }) {
    const goal = input.goal?.trim();
    if (!goal) return { error: "Say what the job is." };
    const sessionId = uuid();
    const box = this.factory(sessionId);
    await box.provision();
    const source: BoxSource = input.repo?.url ? { repo: input.repo } : { tarGz: input.folderTarGz ? unb64(input.folderTarGz) : undefined };
    const project = await box.seed(source);
    const choice = input.agent ? ["--provider", input.agent] : [];
    const turn = await box.thread(["start", project, goal, ...choice]);
    const changed = await box.download();
    this.sessions.set(sessionId, { uid, box, threadId: turn.threadId, lastTurn: turn, changed });
    await this.announce(uid, sessionId, turn);
    return this.view(sessionId, turn, changed);
  }

  async send(uid: string, sessionId: string, message: string) {
    const session = this.owned(uid, sessionId);
    if (!session) return { error: "That session is no longer available." };
    const turn = await session.box.thread(["send", session.threadId, message]);
    const changed = await session.box.download();
    session.lastTurn = turn;
    session.changed = changed;
    await this.announce(uid, sessionId, turn);
    return this.view(sessionId, turn, changed);
  }

  async answer(uid: string, sessionId: string, requestId: string, opts: { answers?: unknown; decision?: string; feedback?: string }) {
    const session = this.owned(uid, sessionId);
    if (!session) return { error: "That session is no longer available." };
    const base = ["answer", session.threadId, "--request", requestId];
    const args = opts.decision
      ? [...base, "--decision", opts.decision, ...(opts.feedback ? ["--feedback", opts.feedback] : [])]
      : [...base, "--answers", JSON.stringify(opts.answers ?? {})];
    const turn = await session.box.thread(args);
    const changed = await session.box.download();
    session.lastTurn = turn;
    session.changed = changed;
    await this.announce(uid, sessionId, turn);
    return this.view(sessionId, turn, changed);
  }

  poll(uid: string, sessionId: string) {
    const session = this.owned(uid, sessionId);
    if (!session) return { error: "That session is no longer available." };
    return this.view(sessionId, session.lastTurn, session.changed);
  }

  async dispose(uid: string, sessionId: string) {
    const session = this.owned(uid, sessionId);
    if (!session) return { disposed: false };
    await session.box.dispose();
    this.sessions.delete(sessionId);
    return { disposed: true };
  }

  private owned(uid: string, sessionId: string) {
    const session = this.sessions.get(sessionId);
    return session && session.uid === uid ? session : undefined;
  }

  private view(sessionId: string, turn: CloudTurn, changed?: Uint8Array) {
    return { sessionId, turn, ...(changed && changed.byteLength > 0 ? { changedTarGz: b64(changed) } : {}) };
  }
}

const MAX_BODY = 32 * 1024 * 1024;

export async function handleCloud(request: Request, uid: string, sessions: CloudSessions): Promise<Response> {
  const bail = (message: string, status: number) => Response.json({ error: message }, { status });
  const text = await request.text();
  if (text.length > MAX_BODY) return bail("Project snapshot too large", 413);
  let input: Record<string, unknown> | null = null;
  try {
    input = JSON.parse(text) as Record<string, unknown>;
  } catch {
    input = null;
  }
  if (!input || typeof input.action !== "string") return bail("Expected an action", 400);
  const str = (key: string) => (typeof input![key] === "string" ? (input![key] as string) : undefined);
  try {
    switch (input.action) {
      case "start": {
        const raw = input.action === "start" ? (input as Record<string, unknown>).repo : undefined;
        const repo = raw && typeof raw === "object" && !Array.isArray(raw) && typeof (raw as Record<string, unknown>).url === "string"
          ? { url: (raw as Record<string, unknown>).url as string, branch: typeof (raw as Record<string, unknown>).branch === "string" ? ((raw as Record<string, unknown>).branch as string) : undefined }
          : undefined;
        return Response.json(await sessions.start(uid, { goal: str("goal") ?? "", agent: str("agent"), folderTarGz: str("folderTarGz"), repo }));
      }
      case "send": {
        const sessionId = str("sessionId");
        const message = str("message");
        if (!sessionId || message === undefined) return bail("Expected sessionId and message", 400);
        return Response.json(await sessions.send(uid, sessionId, message));
      }
      case "answer": {
        const sessionId = str("sessionId");
        const requestId = str("requestId");
        if (!sessionId || !requestId) return bail("Expected sessionId and requestId", 400);
        return Response.json(await sessions.answer(uid, sessionId, requestId, { answers: input.answers, decision: str("decision"), feedback: str("feedback") }));
      }
      case "poll": {
        const sessionId = str("sessionId");
        if (!sessionId) return bail("Expected sessionId", 400);
        return Response.json(sessions.poll(uid, sessionId));
      }
      case "dispose": {
        const sessionId = str("sessionId");
        if (!sessionId) return bail("Expected sessionId", 400);
        return Response.json(await sessions.dispose(uid, sessionId));
      }
      default:
        return bail("Unknown action", 400);
    }
  } catch (error) {
    console.error(`cloud: ${error instanceof Error ? error.message : String(error)}`);
    return bail("Cloud hand-off failed", 500);
  }
}

export { parseTurn };

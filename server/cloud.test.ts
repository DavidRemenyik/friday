import { afterAll, expect, test } from "bun:test";
import { exportJWK, generateKeyPair, SignJWT } from "jose";
import { spawn } from "node:child_process";
import { mkdtemp, readdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CloudSessions, LocalBox } from "./cloud";
import type { Box, BoxSource, CloudTurn } from "./cloud";
import { gateway } from "./index";
import { MemoryInvites, MemoryQuota } from "./quota";

const turn = (threadId: string, status: string, reply: string, pending: CloudTurn["pendingRequests"]): CloudTurn => ({
  threadId, status, reply, error: "", pendingRequests: pending,
});

class FakeBox implements Box {
  readonly id: string;
  seeded?: BoxSource;
  calls: string[][] = [];
  disposed = false;
  constructor(id: string) {
    this.id = id;
  }
  async provision() {}
  async seed(source: BoxSource) {
    this.seeded = source;
    return "/box/project";
  }
  async thread(args: string[]) {
    this.calls.push(args);
    if (args[0] === "start") return turn("t1", "awaiting", "", [{ requestId: "r1", questions: [], summary: "pick one" }]);
    if (args[0] === "answer") return turn("t1", "completed", "done", []);
    return turn("t1", "completed", "ok", []);
  }
  async download() {
    return new TextEncoder().encode("CHANGED");
  }
  async dispose() {
    this.disposed = true;
  }
}

const gz = (dir: string): Promise<Uint8Array> =>
  new Promise((resolve, reject) => {
    const c = spawn("tar", ["czf", "-", "-C", dir, "."]);
    const chunks: Buffer[] = [];
    c.stdout.on("data", (d) => chunks.push(Buffer.from(d)));
    c.on("error", reject);
    c.on("close", () => resolve(new Uint8Array(Buffer.concat(chunks))));
  });

const ungz = (bytes: Uint8Array, dir: string): Promise<void> =>
  new Promise((resolve, reject) => {
    const c = spawn("tar", ["xzf", "-", "-C", dir]);
    c.on("error", reject);
    c.on("close", () => resolve());
    c.stdin.write(Buffer.from(bytes));
    c.stdin.end();
  });

test("cloud session start provisions, uploads the folder, runs thread start, surfaces a question, and returns changed files", async () => {
  const boxes: FakeBox[] = [];
  const sessions = new CloudSessions((id) => {
    const box = new FakeBox(id);
    boxes.push(box);
    return box;
  });
  const started = (await sessions.start("alice", { goal: "fix the bug", agent: "omo", folderTarGz: Buffer.from("TAR").toString("base64") })) as Record<string, unknown>;
  expect(typeof started.sessionId).toBe("string");
  expect((started.turn as CloudTurn).pendingRequests[0].requestId).toBe("r1");
  expect(started.changedTarGz).toBe(Buffer.from("CHANGED").toString("base64"));
  expect(boxes[0].calls[0]).toEqual(["start", "/box/project", "fix the bug", "--provider", "omo"]);
  expect(Buffer.from(boxes[0].seeded!.tarGz!).toString()).toBe("TAR");

  const id = started.sessionId as string;
  expect(((await sessions.send("mallory", id, "hi")) as Record<string, unknown>).error).toBeTruthy();
  const answered = (await sessions.answer("alice", id, "r1", { answers: { q: "a" } })) as Record<string, unknown>;
  expect((answered.turn as CloudTurn).status).toBe("completed");
  expect(boxes[0].calls.at(-1)).toEqual(["answer", "t1", "--request", "r1", "--answers", JSON.stringify({ q: "a" })]);
  expect((sessions.poll("alice", id) as { turn: CloudTurn }).turn.status).toBe("completed");
  expect(((await sessions.dispose("alice", id)) as Record<string, unknown>).disposed).toBe(true);
  expect(boxes[0].disposed).toBe(true);
  expect((sessions.poll("alice", id) as Record<string, unknown>).error).toBeTruthy();
});

test("cloud start refuses an empty goal", async () => {
  const sessions = new CloudSessions((id) => new FakeBox(id));
  expect(((await sessions.start("alice", { goal: "  " })) as Record<string, unknown>).error).toBeTruthy();
});

test("cloud answer forwards an approval decision to the box as --decision", async () => {
  const boxes: FakeBox[] = [];
  const sessions = new CloudSessions((id) => {
    const box = new FakeBox(id);
    boxes.push(box);
    return box;
  });
  const started = (await sessions.start("alice", { goal: "ship it" })) as Record<string, unknown>;
  await sessions.answer("alice", started.sessionId as string, "r1", { decision: "accept", feedback: "go" });
  expect(boxes[0].calls.at(-1)).toEqual(["answer", "t1", "--request", "r1", "--decision", "accept", "--feedback", "go"]);
});

test("LocalBox clones a git repo as the project source", async () => {
  const origin = await mkdtemp(join(tmpdir(), "friday-origin-"));
  const env = { ...process.env, GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
  const git = (args: string[]) =>
    new Promise<void>((resolve, reject) => {
      const c = spawn("git", args, { cwd: origin, env });
      c.on("error", reject);
      c.on("close", (code) => (code === 0 ? resolve() : reject(new Error(`git ${code}`))));
    });
  await git(["init", "-q"]);
  await writeFile(join(origin, "marker.txt"), "cloned");
  await git(["add", "."]);
  await git(["commit", "-qm", "init"]);
  const box = new LocalBox("c", { runner: async () => ({ stdout: "{}", stderr: "" }) });
  await box.provision();
  const project = await box.seed({ repo: { url: origin } });
  expect(await readdir(project)).toContain("marker.txt");
  await box.dispose();
  await rm(origin, { recursive: true, force: true });
});

test("LocalBox syncs a folder in and out through real tar and runs the bin.mjs thread command", async () => {
  const src = await mkdtemp(join(tmpdir(), "friday-src-"));
  await writeFile(join(src, "hello.txt"), "hi from mac");
  const tarGz = await gz(src);
  let ran: string[] | undefined;
  const box = new LocalBox("t", {
    runner: async (cmd) => {
      ran = cmd;
      return { stdout: JSON.stringify({ threadId: "t1", status: "completed", reply: "ok", pendingRequests: [] }), stderr: "" };
    },
  });
  await box.provision();
  const project = await box.seed({ tarGz });
  const result = await box.thread(["start", project, "do it"]);
  expect(result.status).toBe("completed");
  expect(ran![0]).toContain("bin.mjs");
  expect(ran!.slice(1)).toEqual(["thread", "start", project, "do it", "--wait", "--json"]);
  const back = await box.download();
  const dst = await mkdtemp(join(tmpdir(), "friday-dst-"));
  await ungz(back!, dst);
  expect(await readdir(dst)).toContain("hello.txt");
  await box.dispose();
  await rm(src, { recursive: true, force: true });
  await rm(dst, { recursive: true, force: true });
});

test("cloud notifies when a turn surfaces a pending question, and not when it settles", async () => {
  const notified: { uid: string; sessionId: string; summary: string }[] = [];
  const sessions = new CloudSessions((id) => new FakeBox(id), (uid, sessionId, summary) => {
    notified.push({ uid, sessionId, summary });
  });
  const started = (await sessions.start("alice", { goal: "x" })) as Record<string, unknown>;
  expect(notified.length).toBe(1);
  expect(notified[0].uid).toBe("alice");
  expect(notified[0].sessionId).toBe(started.sessionId);
  expect(notified[0].summary).toBe("pick one");
  await sessions.answer("alice", started.sessionId as string, "r1", { answers: {} });
  expect(notified.length).toBe(1);
});

const projectId = "friday-cloud-test";
const keys = await generateKeyPair("RS256");
const jwk = { ...(await exportJWK(keys.publicKey)), kid: "local", alg: "RS256" };
const jwks = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: () => Response.json({ keys: [jwk] }) });
const sign = (sub: string, email: string, verified = true) => {
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({ auth_time: now, email, email_verified: verified })
    .setProtectedHeader({ alg: "RS256", kid: "local" })
    .setIssuedAt(now)
    .setIssuer(`https://securetoken.google.com/${projectId}`)
    .setAudience(projectId)
    .setSubject(sub)
    .setExpirationTime(now + 3600)
    .sign(keys.privateKey);
};

const srv = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  ...gateway({
    firebase: { projectId, apiKey: "", authDomain: "" },
    jwksURL: new URL("/", jwks.url),
    quota: new MemoryQuota(),
    invites: new MemoryInvites(),
    owners: new Set(["alice@example.com"]),
    allowance: 2,
    budget: 1_000_000,
    limits: { invite: 5, generate: 5, live: 5 } as never,
    boxFactory: (id) => new FakeBox(id),
  }),
});

afterAll(() => {
  jwks.stop(true);
  srv.stop(true);
});

const post = (token: string | undefined, body: unknown) =>
  fetch(new URL("/v1/cloud", srv.url), {
    method: "POST",
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), "content-type": "application/json" },
    body: JSON.stringify(body),
  });

test("POST /v1/cloud needs a verified, approved token and starts a session for an owner", async () => {
  expect((await post(undefined, { action: "start", goal: "x" })).status).toBe(401);
  expect((await post(await sign("mallory", "mallory@example.com"), { action: "start", goal: "x" })).status).toBe(403);
  const res = await post(await sign("alice", "alice@example.com"), { action: "start", goal: "fix it", agent: "omo" });
  expect(res.status).toBe(200);
  const body = (await res.json()) as Record<string, unknown>;
  expect(typeof body.sessionId).toBe("string");
  expect((body.turn as CloudTurn).threadId).toBe("t1");
});

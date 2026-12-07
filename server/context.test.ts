import { expect, test } from "bun:test";
import { createLocalJWKSet, decodeJwt, jwtVerify } from "jose";
import { contextService, MemoryClients, MemoryGrants, MemoryVault, testVerifier, tools } from "./context";
import { MemoryInvites } from "./quota";
import { attestationIssuer, boxKey, localAttestor } from "./tee";

const base = "https://context.test";
const clock = { now: Date.parse("2026-11-29T12:00:00Z") };
const seconds = () => Math.floor(clock.now / 1000);
const key = await boxKey();
const attestor = await localAttestor(`sha256:${"a".repeat(64)}`);
const tlsHash = Buffer.from(new Uint8Array(32).fill(7)).toString("base64url");
const vault = new MemoryVault();
const invites = new MemoryInvites();
for (const name of ["alice", "bob"]) invites.approvals.add(`${name}@example.com`);
const grants = new MemoryGrants();
const start = (boxed = key) => contextService({
  base, firebase: { projectId: "friday-local", apiKey: "public-test-value", authDomain: "test.firebaseapp.com" },
  verify: testVerifier, invites, owners: new Set(), vault, grants, clients: new MemoryClients(),
  key: boxed, attest: attestor.attest, tls: () => tlsHash, now: () => clock.now,
});
const service = start();
const users = { alice: { uid: "alice-uid", id: "test:alice-uid:alice@example.com" }, bob: { uid: "bob-uid", id: "test:bob-uid:bob@example.com" } };

const call = (method: string, path: string, token?: string, body?: unknown, type = "application/json") =>
  service.fetch(new Request(base + path, {
    method,
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { "content-type": type } : {}) },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  }));
const random = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url");
async function release(send: typeof call, firebase: string, vaultKey: CryptoKey) {
  const { publicKey } = await (await send("GET", `/v1/attest?nonce=${random()}`)).json();
  const der = Buffer.from(publicKey.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64");
  const rsa = await crypto.subtle.importKey("spki", der, { name: "RSA-OAEP", hash: "SHA-256" }, false, ["encrypt"]);
  const wrapped = await crypto.subtle.encrypt({ name: "RSA-OAEP" }, rsa, await crypto.subtle.exportKey("raw", vaultKey));
  return send("PUT", "/v1/context/key", firebase, { wrapped: Buffer.from(wrapped).toString("base64") });
}
const sha = (data: string | Uint8Array) => Buffer.from(new Bun.CryptoHasher("sha256").update(data).digest()).toString("base64url");

async function mac(uid: string, firebase: string) {
  const key = await crypto.subtle.importKey("raw", crypto.getRandomValues(new Uint8Array(32)), "AES-GCM", true, ["encrypt", "decrypt"]);
  const aad = (id: string) => new TextEncoder().encode(`${uid}|${id}`);
  const seal = async (id: string, value: unknown) => {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: aad(id) }, key, new TextEncoder().encode(JSON.stringify(value)));
    return Buffer.concat([iv, new Uint8Array(sealed)]).toString("base64");
  };
  const unseal = async (id: string, data: string) => {
    const bytes = Buffer.from(data, "base64");
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: bytes.subarray(0, 12), additionalData: aad(id) }, key, bytes.subarray(12));
    return JSON.parse(new TextDecoder().decode(plain));
  };
  expect((await release(call, firebase, key)).status).toBe(200);
  const sync = async (records: Record<string, unknown>, deleteAfter: Record<string, number> = {}, deletes: string[] = []) => call("POST", "/v1/context/sync", firebase, {
    upserts: await Promise.all(Object.entries(records).map(async ([id, value]) =>
      ({ id, data: await seal(id, value), ...(deleteAfter[id] ? { deleteAfter: deleteAfter[id] } : {}) }))),
    deletes,
  });
  const token = async (tools: string[] = [], write = false, days = 30) =>
    (await (await call("POST", "/v1/context/tokens", firebase, { name: "agent", tools, write, days })).json()) as { id: string; token: string };
  return { sync, token, unseal, key };
}

const tool = async (token: string, name: string, args: Record<string, string> = {}) => {
  const reply = await call("POST", "/mcp", token, {
    jsonrpc: "2.0", id: 1, method: "tools/call",
    params: { name, arguments: args, _meta: { "io.modelcontextprotocol/protocolVersion": "2026-07-28" } },
  });
  return { status: reply.status, headers: reply.headers, body: await reply.json() as any };
};

const alice = await mac(users.alice.uid, users.alice.id);
const bob = await mac(users.bob.uid, users.bob.id);
const updated = seconds() - 3600;
expect((await alice.sync({
  meta: { timeZone: "Europe/Oslo", weekStart: 2, synced: seconds() },
  core: { text: "Kristian builds Friday." },
  today: { items: [{ id: "t1", text: "Ship cloud context", done: false }] },
  "note:1": { id: "1", kind: "preference", title: "Zed editor", text: "Kristian prefers the Zed editor", updated: updated + 10 },
  "note:2": { id: "2", kind: "fact", title: "Home", text: "Kristian lives on Finnøy", updated },
  "note:3": { id: "3", kind: "person", title: "Sara Berg", text: "Collaborator on the Northwind survey, leads the inspection", updated: updated + 20 },
  "chronicle:day:1795820400": { level: "day", period_key: 1795820400, summary_text: "Prepared the Friday MemFS migration." },
  "chronicle:day:1795906800": { level: "day", period_key: 1795906800, summary_text: "Worked on the confidential context service." },
})).status).toBe(200);
expect((await bob.sync({ "note:1": { id: "1", kind: "fact", title: "Plan", text: "Bob keeps a secret zebra plan", updated } })).status).toBe(200);

test("attest returns the token with nonces in contract order", async () => {
  const nonce = random();
  const reply = await call("GET", `/v1/attest?nonce=${nonce}`);
  expect(reply.status).toBe(200);
  const { token, publicKey, imageDigest } = await reply.json();
  const { payload } = await jwtVerify(token, createLocalJWKSet(attestor.jwks), { issuer: attestationIssuer, audience: base });
  const der = Buffer.from(publicKey.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64");
  expect(payload.eat_nonce).toEqual([nonce, tlsHash, sha(der)]);
  expect(imageDigest).toBe(`sha256:${"a".repeat(64)}`);
  expect((await call("GET", "/v1/attest?nonce=short")).status).toBe(400);
});

test("the memory key lives only in the running server: nothing stored, a restart needs the device again", async () => {
  expect(vault.dump()).not.toContain("wrapped");
  const restarted = start(await boxKey());
  const send: typeof call = (method, path, token, body, type = "application/json") => restarted.fetch(new Request(base + path, {
    method,
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { "content-type": type } : {}) },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  }));
  expect((await send("GET", "/v1/context/ids", users.alice.id)).status).toBe(409);
  expect((await send("POST", "/v1/context/tool", users.alice.id, { name: "friday_core_memory", arguments: {} })).status).toBe(409);
  expect((await release(send, users.alice.id, alice.key)).status).toBe(200);
  expect((await send("GET", "/v1/context/ids", users.alice.id)).status).toBe(200);
  const core = await (await send("POST", "/v1/context/tool", users.alice.id, { name: "friday_core_memory", arguments: {} })).json();
  expect(JSON.stringify(core)).toContain("Kristian builds Friday.");
});

test("context routes need an approved Firebase user and a stored key", async () => {
  expect((await call("GET", "/v1/context/ids")).status).toBe(401);
  expect((await call("GET", "/v1/context/ids", "test:carol-uid:carol@example.com")).status).toBe(403);
  const reply = await call("POST", "/v1/context/sync", "test:dave-uid:alice@example.com", { upserts: [], deletes: [] });
  expect(reply.status).toBe(409);
  expect((await reply.json()).error.message).toBeString();
});

test("exports exactly the 6 simplified MemFS tools and rejects removed tools and legacy record shapes", async () => {
  const expected = ["friday_core_memory", "friday_recall", "friday_remember", "friday_today", "friday_snapshots", "friday_chronicle"];
  expect(tools.map((entry) => entry.name)).toEqual(expected);
  const { token } = await alice.token([], true);
  const listed = await (await call("POST", "/mcp", token, { jsonrpc: "2.0", id: 1, method: "tools/list", params: {} })).json();
  expect(listed.result.tools.map((entry: any) => entry.name)).toEqual(expected);
  const removed = ["friday_about_me", "friday_wiki", "friday_time_report", "friday_recent_activity", "friday_search_activity"];
  for (const name of removed) {
    expect((await tool(token, name)).body.error.code).toBe(-32602);
    expect((await call("POST", "/v1/context/tool", users.alice.id, { name, arguments: {} })).status).toBe(400);
    expect((await call("POST", "/v1/context/tokens", users.alice.id, { name: "x", tools: [name], write: false, days: 3 })).status).toBe(400);
  }
  for (const legacy of ["profile", "memory:1", "wiki:sara-berg", "time:today"]) {
    expect((await alice.sync({ [legacy]: { text: "legacy" } })).status).toBe(400);
    expect((await alice.sync({}, {}, [legacy])).status).toBe(400);
  }
});

test("sync round trip answers friday_recall over /mcp, and later syncs update the index", async () => {
  const { token } = await alice.token();
  const recall = await tool(token, "friday_recall", { query: "editor", scope: "memory" });
  expect(recall.body.result.structuredContent.memories).toEqual([
    { id: "1", kind: "preference", title: "Zed editor", text: "Kristian prefers the Zed editor", updated: updated + 10 },
  ]);
  expect(JSON.parse(recall.body.result.content[0].text)).toEqual(recall.body.result.structuredContent);
  const recentNotes = (await tool(token, "friday_recall")).body.result.structuredContent;
  expect(recentNotes.memories.map((row: any) => row.id)).toEqual(["3", "1", "2"]);
  expect((await tool(token, "friday_recall", { query: "*" })).body.result.structuredContent.memories.map((row: any) => row.id))
    .toEqual(["3", "1", "2"]);
  expect((await tool(token, "friday_core_memory")).body.result.structuredContent).toEqual({ core: "Kristian builds Friday." });
  expect((await tool(token, "friday_today")).body.result.structuredContent.today[0].text).toBe("Ship cloud context");
  await alice.sync(
    { "note:4": { id: "4", kind: "fact", title: "Sync cadence", text: "Friday syncs every five minutes", updated: updated + 30 } },
    {},
    ["note:2"],
  );
  expect((await tool(token, "friday_recall", { query: "minutes", scope: "memory" })).body.result.structuredContent.memories[0].id).toBe("4");
  expect((await tool(token, "friday_recall", { query: "Finnøy", scope: "memory" })).body.result.structuredContent.memories).toEqual([]);
  const ids = (await (await call("GET", "/v1/context/ids", users.alice.id)).json()).ids;
  expect(ids).toContain("note:4");
  expect(ids).not.toContain("note:2");
});

test("chronicle and friday_recall scopes (all, memory, activity, recent, summary) follow the Mac's calendar", async () => {
  const { token } = await alice.token();
  const chronicle = (await tool(token, "friday_chronicle", { period: "2026-11-29" })).body.result.structuredContent;
  expect(chronicle.summaries.map((row: any) => row.summary_text)).toEqual(["Worked on the confidential context service."]);
  expect((await tool(token, "friday_chronicle", { period: "today" })).body.result.structuredContent.summaries).toHaveLength(1);
  expect((await tool(token, "friday_chronicle", { period: "this week" })).body.result.structuredContent.summaries.map((row: any) => row.summary_text))
    .toEqual(["Prepared the Friday MemFS migration.", "Worked on the confidential context service."]);
  expect((await tool(token, "friday_chronicle", { period: "someday" })).body.result.isError).toBe(true);

  const summaryScope = (await tool(token, "friday_recall", { scope: "summary" })).body.result.structuredContent;
  expect(summaryScope.period).toBe("today");
  expect(summaryScope.summaries.map((row: any) => row.summary_text)).toEqual(["Worked on the confidential context service."]);
  expect((await tool(token, "friday_recall", { query: "2026-11-28", scope: "summary" })).body.result.structuredContent.summaries[0].summary_text)
    .toBe("Prepared the Friday MemFS migration.");

  const allScope = (await tool(token, "friday_recall", { query: "confidential context" })).body.result.structuredContent;
  expect(allScope.memories).toEqual([]);
  expect(allScope.summaries).toHaveLength(1);
  expect(allScope.snapshots).toEqual([]);

  const activityScope = (await tool(token, "friday_recall", { query: "confidential context", scope: "activity", days: "7" })).body.result.structuredContent;
  expect(activityScope.summaries).toHaveLength(1);
  expect(activityScope.memories).toBeUndefined();

  const person = (await tool(token, "friday_recall", { query: "Sara", scope: "memory" })).body.result.structuredContent.memories;
  expect(person[0]).toMatchObject({ id: "3", kind: "person", title: "Sara Berg" });
});

test("a token without a tool is refused and does not list it", async () => {
  const { token } = await alice.token(["friday_core_memory"]);
  const refused = await tool(token, "friday_recall", { query: "editor" });
  expect(refused.body.error.code).toBe(-32602);
  const listed = await (await call("POST", "/mcp", token, { jsonrpc: "2.0", id: 2, method: "tools/list", params: {} })).json();
  expect(listed.result.tools.map((entry: any) => entry.name)).toEqual(["friday_core_memory"]);
  expect((await call("POST", "/v1/context/tokens", users.alice.id, { name: "x", tools: ["rm_rf"], write: false, days: 3 })).status).toBe(400);
});

test("missing, expired and revoked tokens get 401 with the resource metadata", async () => {
  const missing = await tool("", "friday_core_memory");
  expect(missing.status).toBe(401);
  expect(missing.headers.get("www-authenticate")).toBe(`Bearer resource_metadata="${base}/.well-known/oauth-protected-resource"`);
  const short = await alice.token([], false, 1);
  const revoked = await alice.token();
  expect((await tool(revoked.token, "friday_core_memory")).status).toBe(200);
  const listed = (await (await call("GET", "/v1/context/tokens", users.alice.id)).json()).tokens;
  expect(listed.find((entry: any) => entry.id === revoked.id)).toMatchObject({ kind: "token", write: false, lastUsed: seconds() });
  expect((await call("DELETE", `/v1/context/tokens/${revoked.id}`, users.bob.id)).status).toBe(404);
  expect((await call("DELETE", `/v1/context/tokens/${revoked.id}`, users.alice.id)).status).toBe(200);
  const gone = await tool(revoked.token, "friday_core_memory");
  expect(gone.status).toBe(401);
  expect(gone.headers.get("www-authenticate")).toContain('error="invalid_token"');
  clock.now += 2 * 86_400_000;
  try {
    const expired = await tool(short.token, "friday_core_memory");
    expect(expired.status).toBe(401);
    expect(expired.headers.get("www-authenticate")).toContain("resource_metadata=");
  } finally {
    clock.now -= 2 * 86_400_000;
  }
});

test("user A's token cannot read user B", async () => {
  const { token } = await alice.token();
  expect((await tool(token, "friday_recall", { query: "zebra" })).body.result.structuredContent.memories).toEqual([]);
  const own = await bob.token();
  expect((await tool(own.token, "friday_recall", { query: "zebra" })).body.result.structuredContent.memories[0].text).toBe("Bob keeps a secret zebra plan");
});

test("a snapshot past deleteAfter is never served and is deleted", async () => {
  const { token } = await alice.token();
  const snapshot = { id: 41, app: "Safari", title: "Quarterly numbers", url: "https://example.com/q", focused_role: "", focused_name: "",
    captured_at: seconds() - 60, last_seen_at: seconds() - 30, content: "Revenue grew eleven percent" };
  await alice.sync({ "snapshot:41": snapshot }, { "snapshot:41": seconds() + 3600 });
  expect((await tool(token, "friday_snapshots", { ids: "41" })).body.result.structuredContent.snapshots[0].content).toBe("Revenue grew eleven percent");
  expect((await tool(token, "friday_recall", { query: "5", scope: "recent" })).body.result.structuredContent.activity[0].id).toBe(41);
  expect((await tool(token, "friday_recall", { scope: "activity" })).body.result.structuredContent.activity[0].id).toBe(41);
  expect((await tool(token, "friday_recall", { query: "revenue", scope: "activity" })).body.result.structuredContent.snapshots[0].id).toBe(41);
  expect((await tool(token, "friday_recall", { scope: "all" })).body.result.structuredContent.activity[0].id).toBe(41);
  clock.now += 2 * 3600_000;
  try {
    expect((await tool(token, "friday_snapshots", { ids: "41" })).body.result.structuredContent.snapshots).toEqual([]);
    expect((await tool(token, "friday_recall", { query: "revenue", scope: "activity" })).body.result.structuredContent.snapshots).toEqual([]);
    expect((await (await call("GET", "/v1/context/ids", users.alice.id)).json()).ids).not.toContain("snapshot:41");
    expect(vault.dump()).not.toContain("snapshot:41");
    expect((await vault.ids(Buffer.from(new Bun.CryptoHasher("sha256").update(users.alice.uid).digest()).toString("hex")))
      .map((record) => record.id)).not.toContain("snapshot:41");
  } finally {
    clock.now -= 2 * 3600_000;
  }
});

test("friday_remember needs write scope and lands sealed in the inbox", async () => {
  const reader = await alice.token();
  expect((await tool(reader.token, "friday_remember", { text: "Prefers dark mode" })).body.error.code).toBe(-32602);
  const writer = await alice.token([], true);
  expect((await tool(writer.token, "friday_remember", { text: "Prefers dark mode" })).body.result.structuredContent).toEqual({ stored: true });
  expect((await tool(writer.token, "friday_remember", { text: "Uses Bun for server", kind: "core", title: "Runtime" })).body.result.structuredContent).toEqual({ stored: true });
  const { items } = await (await call("GET", "/v1/context/inbox", users.alice.id)).json();
  expect(items).toHaveLength(2);
  const opened = await Promise.all(items.map((item: any) => alice.unseal(item.id, item.data)));
  expect(opened).toContainEqual(expect.objectContaining({ tool: "friday_remember", kind: "fact", title: "", text: "Prefers dark mode", client: "agent" }));
  expect(opened).toContainEqual(expect.objectContaining({ tool: "friday_remember", kind: "core", title: "Runtime", text: "Uses Bun for server", client: "agent" }));
  expect((await call("POST", "/v1/context/inbox/ack", users.alice.id, { ids: items.map((item: any) => item.id) })).status).toBe(200);
  expect((await (await call("GET", "/v1/context/inbox", users.alice.id)).json()).items).toEqual([]);
  const { events } = await (await call("GET", "/v1/context/audit", users.alice.id)).json();
  expect(events).toContainEqual({ at: seconds(), client: "agent", tool: "friday_remember" });
  expect(events.map((event: any) => event.at)).toEqual(events.map((event: any) => event.at).toSorted((a: number, b: number) => b - a));
});

test("a signed-in device runs tools and keeps chats sealed, with a conflict when another device wrote first", async () => {
  const today = await call("POST", "/v1/context/tool", users.alice.id, { name: "friday_today", arguments: {} });
  expect((await today.json()).today[0].text).toBe("Ship cloud context");
  const recallEmpty = await call("POST", "/v1/context/tool", users.alice.id, { name: "friday_recall", arguments: {} });
  expect(recallEmpty.status).toBe(200);
  expect((await recallEmpty.json()).memories.length).toBeGreaterThan(0);
  expect((await call("POST", "/v1/context/tool", users.alice.id, { name: "friday_snapshots", arguments: {} })).status).toBe(400);
  const listed = (await (await call("GET", "/v1/context/tool", users.alice.id)).json()).tools;
  expect(listed.map((entry: any) => entry.name)).toEqual(tools.map((entry) => entry.name));
  expect(listed.find((entry: any) => entry.name === "friday_recall").inputSchema.required).toEqual([]);
  expect((await call("GET", "/v1/context/chats", "test:dave-uid:alice@example.com")).status).toBe(409);
  const id = "3f1c0c52-6a51-4c0e-9a57-0c7d2f4b8a11";
  const first = { title: "Pelican trip", updated: 100, pinned: false, archived: false, messages: [{ id: "m1", role: "user", text: "Plan the pelican trip" }] };
  expect((await call("PUT", `/v1/context/chats/${id}`, users.alice.id, first)).status).toBe(200);
  expect((await (await call("GET", "/v1/context/chats", users.alice.id)).json()).chats)
    .toEqual([{ id, title: "Pelican trip", updated: 100, pinned: false, archived: false }]);
  expect(await (await call("GET", `/v1/context/chats/${id}`, users.alice.id)).json()).toEqual(first);
  const stale = await call("PUT", `/v1/context/chats/${id}`, users.alice.id, { ...first, updated: 200, base: 50 });
  expect(stale.status).toBe(409);
  expect((await stale.json()).chat).toEqual(first);
  expect((await call("PUT", `/v1/context/chats/${id}`, users.alice.id, { ...first, updated: 200, base: 100 })).status).toBe(200);
  expect((await (await call("GET", "/v1/context/ids", users.alice.id)).json()).ids).toContain(`chat:${id}`);
  expect(vault.dump()).not.toContain("Pelican");
  expect((await (await call("GET", "/v1/context/chats", users.bob.id)).json()).chats).toEqual([]);
  expect((await call("GET", `/v1/context/chats/${id}`, users.bob.id)).status).toBe(404);
  expect((await call("PUT", "/v1/context/chats/not-an-id", users.alice.id, first)).status).toBe(404);
  expect((await call("DELETE", `/v1/context/chats/${id}`, users.alice.id)).status).toBe(200);
  expect((await (await call("GET", "/v1/context/chats", users.alice.id)).json()).chats).toEqual([]);
});

test("chats keep pinned and archived with rich replies, old records list as unpinned, and bad flags are refused", async () => {
  const id = "6b0f7c1e-2d4a-4f8e-9c3b-5a1d2e3f4a5b";
  const old = "0c9e8d7b-6a5f-4e3d-8c2b-1a0f9e8d7c6b";
  const reply = {
    id: "m2", role: "model", text: "Pelicans nest in colonies [1].", thought: "Look up nesting.", thoughtSeconds: 3, queries: ["pelican nesting"],
    sources: [{ url: "https://example.com/pelicans", title: "example.com", site: "Example", image: "https://example.com/p.jpg", snippet: "Colonies" }],
    citations: [{ text: "Pelicans nest in colonies", sources: [0] }], files: [{ name: "trip.pdf", mime: "application/pdf", size: 1200 }],
    feedback: 1, mode: "thinking", version: 1, versions: [{ id: "m2", role: "model", text: "An older answer", versions: [] }],
  };
  const chat = { title: "Pelicans", updated: 300, pinned: true, archived: true, messages: [{ id: "m1", role: "user", text: "Where do pelicans nest?" }, reply] };
  expect((await call("PUT", `/v1/context/chats/${id}`, users.alice.id, { ...chat, pinned: "yes" })).status).toBe(400);
  expect((await call("PUT", `/v1/context/chats/${id}`, users.alice.id, chat)).status).toBe(200);
  expect(await (await call("GET", `/v1/context/chats/${id}`, users.alice.id)).json()).toEqual(chat);
  expect((await alice.sync({ [`chat:${old}`]: { title: "Old chat", updated: 200, messages: [] } })).status).toBe(200);
  expect((await (await call("GET", "/v1/context/chats", users.alice.id)).json()).chats).toEqual([
    { id, title: "Pelicans", updated: 300, pinned: true, archived: true },
    { id: old, title: "Old chat", updated: 200, pinned: false, archived: false },
  ]);
  expect((await call("PUT", `/v1/context/chats/${id}`, users.alice.id, { ...chat, updated: 400, base: 300, pinned: undefined, archived: false })).status).toBe(200);
  expect((await (await call("GET", "/v1/context/chats", users.alice.id)).json()).chats[0]).toEqual({ id, title: "Pelicans", updated: 400, pinned: false, archived: false });
  for (const chatId of [id, old]) expect((await call("DELETE", `/v1/context/chats/${chatId}`, users.alice.id)).status).toBe(200);
});

test("a device hands the Mac a task through the sealed inbox", async () => {
  expect((await call("POST", "/v1/context/task", users.alice.id, { text: " " })).status).toBe(400);
  expect((await call("POST", "/v1/context/task", users.alice.id, { text: "Open the walrus report" })).status).toBe(200);
  const { items } = await (await call("GET", "/v1/context/inbox", users.alice.id)).json();
  expect(items).toHaveLength(1);
  expect(await alice.unseal(items[0].id, items[0].data)).toEqual({ tool: "friday_task", text: "Open the walrus report", at: seconds() });
  expect(vault.dump()).not.toContain("walrus");
  expect((await (await call("GET", "/v1/context/inbox", users.bob.id)).json()).items).toEqual([]);
  expect((await call("POST", "/v1/context/inbox/ack", users.alice.id, { ids: [items[0].id] })).status).toBe(200);
});

test("the Mac's link key reaches a signed-in device only, sealed at rest and hidden from agent tokens", async () => {
  expect((await call("GET", "/v1/context/relay", users.alice.id)).status).toBe(404);
  const link = { mac: "a".repeat(32), secret: "5e".repeat(32) };
  expect((await alice.sync({ relay: link })).status).toBe(200);
  const read = await call("GET", "/v1/context/relay", users.alice.id);
  expect(read.status).toBe(200);
  expect(await read.json()).toEqual(link);
  expect((await call("GET", "/v1/context/relay", users.bob.id)).status).toBe(404);
  expect(vault.dump()).not.toContain(link.secret);
  const { token } = await alice.token();
  expect((await call("GET", "/v1/context/relay", token)).status).toBe(401);
  for (const scope of ["all", "memory", "activity"]) {
    expect(JSON.stringify((await tool(token, "friday_recall", { query: "*", scope })).body)).not.toContain(link.secret);
  }
});

test("the fake store holds only ciphertext", () => {
  const stored = vault.dump();
  for (const plain of ["Zed", "Finnøy", "Kristian", "zebra", "Revenue", "dark mode", "Sara", "Europe/Oslo", "Ship cloud context"]) {
    expect(stored).not.toContain(plain);
  }
});

test("OAuth: register, authorize with PKCE, token, refresh rotation, /mcp", async () => {
  expect((await (await call("GET", "/.well-known/oauth-protected-resource")).json()).authorization_servers).toEqual([base]);
  const server = await (await call("GET", "/.well-known/oauth-authorization-server")).json();
  expect(server.code_challenge_methods_supported).toEqual(["S256"]);
  const redirect = "http://127.0.0.1:5555/callback";
  const registered = await call("POST", "/oauth/register", undefined, { redirect_uris: [redirect], client_name: "Test agent" });
  expect(registered.status).toBe(201);
  const client = (await registered.json()).client_id;
  expect((await call("POST", "/oauth/register", undefined, { redirect_uris: ["javascript:alert(1)"] })).status).toBe(400);

  const verifier = random() + random();
  const query = (extra: Record<string, string> = {}) => new URLSearchParams({ response_type: "code", client_id: client, redirect_uri: redirect,
    code_challenge: sha(verifier), code_challenge_method: "S256", state: "xyz", ...extra });
  const consent = await call("GET", `/oauth/authorize?${query()}`);
  expect(consent.status).toBe(200);
  expect(await consent.text()).toContain("Test agent");
  const noPKCE = await call("GET", `/oauth/authorize?${query({ code_challenge_method: "plain" })}`);
  expect(noPKCE.status).toBe(302);
  expect(new URL(noPKCE.headers.get("location")!).searchParams.get("error")).toBe("invalid_request");

  const approve = async (who: string, write: boolean) => call("POST", "/oauth/authorize", who,
    { client_id: client, redirect_uri: redirect, code_challenge: sha(verifier), code_challenge_method: "S256", state: "xyz", write });
  expect((await approve("test:carol-uid:carol@example.com", false)).status).toBe(403);
  const codeOf = async () => {
    const back = new URL((await (await approve(users.alice.id, false)).json()).redirect);
    expect(back.searchParams.get("state")).toBe("xyz");
    return back.searchParams.get("code")!;
  };
  const exchange = (code: string, codeVerifier: string) => call("POST", "/oauth/token", undefined,
    new URLSearchParams({ grant_type: "authorization_code", code, redirect_uri: redirect, client_id: client, code_verifier: codeVerifier }).toString(),
    "application/x-www-form-urlencoded");
  const wrong = await exchange(await codeOf(), random() + random());
  expect(wrong.status).toBe(400);
  expect((await wrong.json()).error).toBe("invalid_grant");
  const code = await codeOf();
  const granted = await (await exchange(code, verifier)).json();
  expect(granted.token_type).toBe("Bearer");
  expect((await exchange(code, verifier)).status).toBe(400);

  expect((await tool(granted.access_token, "friday_recall", { query: "editor" })).body.result.structuredContent.memories[0].id).toBe("1");
  expect((await tool(granted.access_token, "friday_remember", { text: "x" })).body.error.code).toBe(-32602);
  const tokens = (await (await call("GET", "/v1/context/tokens", users.alice.id)).json()).tokens;
  expect(tokens.filter((entry: any) => entry.kind === "oauth").map((entry: any) => entry.name)).toEqual(["Test agent"]);

  const refresh = (token: string) => call("POST", "/oauth/token", undefined,
    new URLSearchParams({ grant_type: "refresh_token", refresh_token: token, client_id: client }).toString(), "application/x-www-form-urlencoded");
  const rotated = await (await refresh(granted.refresh_token)).json();
  expect(rotated.refresh_token).not.toBe(granted.refresh_token);
  expect((await refresh(granted.refresh_token)).status).toBe(400);
  expect((await tool(rotated.access_token, "friday_core_memory")).status).toBe(200);
});

test("DELETE /v1/context wipes the caller only", async () => {
  const { token } = await bob.token();
  expect((await call("DELETE", "/v1/context", users.bob.id)).status).toBe(200);
  expect((await tool(token, "friday_core_memory")).status).toBe(401);
  expect((await call("GET", "/v1/context/ids", users.bob.id)).status).toBe(409);
  expect((await call("GET", "/v1/context/ids", users.alice.id)).status).toBe(200);
  expect(decodeJwt((await (await call("GET", `/v1/attest?nonce=${random()}`)).json()).token).aud).toBe(base);
});

test("device preferences sync validates, seals, and resolves last-write-wins", async () => {
  expect((await call("GET", "/v1/context/preferences", users.alice.id)).status).toBe(404);
  expect((await call("PUT", "/v1/context/preferences", users.alice.id, { avatar: "unknown", color: "lavender", mood: "playful", updated: 10 })).status).toBe(400);
  expect((await call("PUT", "/v1/context/preferences", users.alice.id, { avatar: "sparkle", color: "neon", mood: "playful", updated: 10 })).status).toBe(400);
  expect((await call("PUT", "/v1/context/preferences", users.alice.id, { avatar: "sparkle", color: "lavender", mood: "angry", updated: 10 })).status).toBe(400);
  expect((await call("PUT", "/v1/context/preferences", users.alice.id, { avatar: "sparkle", color: "lavender", mood: "playful", updated: -1 })).status).toBe(400);

  const first = { avatar: "sparkle", color: "lavender", mood: "playful", updated: 100 };
  const put1 = await call("PUT", "/v1/context/preferences", users.alice.id, first);
  expect(put1.status).toBe(200);
  expect(await put1.json()).toEqual({ ok: true, preferences: first });
  expect(await (await call("GET", "/v1/context/preferences", users.alice.id)).json()).toEqual(first);

  const raw = vault.dump();
  expect(raw).not.toContain("sparkle");
  expect(raw).not.toContain("lavender");

  const stale = { avatar: "classic", color: "white", mood: "happy", updated: 50 };
  const putStale = await call("PUT", "/v1/context/preferences", users.alice.id, stale);
  expect(putStale.status).toBe(200);
  expect(await putStale.json()).toEqual({ ok: true, preferences: first });
  expect(await (await call("GET", "/v1/context/preferences", users.alice.id)).json()).toEqual(first);

  const newer = { avatar: "glow", color: "sky", mood: "calm", updated: 200 };
  const put2 = await call("PUT", "/v1/context/preferences", users.alice.id, newer);
  expect(put2.status).toBe(200);
  expect(await put2.json()).toEqual({ ok: true, preferences: newer });
  expect(await (await call("GET", "/v1/context/preferences", users.alice.id)).json()).toEqual(newer);
});

test("E2EE agent events require a vault key, seal with 24h TTL, sort newest-first, delete, and deliver replies to inbox", async () => {
  const noKey = "test:dave-uid:alice@example.com";
  expect((await call("GET", "/v1/context/events", noKey)).status).toBe(409);
  expect((await call("POST", "/v1/context/events", noKey, { id: "e1", kind: "question", agent: "omo", preview: "p", summary: "s" })).status).toBe(409);
  expect((await call("DELETE", "/v1/context/events/e1", noKey)).status).toBe(409);
  expect((await call("POST", "/v1/context/events/e1/reply", noKey, { text: "ok" })).status).toBe(409);

  expect((await call("POST", "/v1/context/events", users.alice.id, { id: "bad/id", kind: "question", agent: "omo", preview: "p", summary: "s" })).status).toBe(400);
  expect((await call("POST", "/v1/context/events", users.alice.id, { id: "e1", kind: "", agent: "omo", preview: "p", summary: "s" })).status).toBe(400);

  const older = { id: "evt-1", kind: "question", agent: "omo", preview: "Approve migration?", summary: "SecretMigrationDetails", createdAt: seconds() - 10 };
  const newer = { id: "evt-2", kind: "done", agent: "codex", preview: "Tests green", summary: "All passed", createdAt: seconds() };
  expect(await (await call("POST", "/v1/context/events", users.alice.id, older)).json()).toEqual({ ok: true, id: "evt-1" });
  expect(await (await call("POST", "/v1/context/events", users.alice.id, newer)).json()).toEqual({ ok: true, id: "evt-2" });
  expect(vault.dump()).not.toContain("SecretMigrationDetails");

  const listed = (await (await call("GET", "/v1/context/events", users.alice.id)).json()).events;
  expect(listed.map((event: any) => event.id)).toEqual(["evt-2", "evt-1"]);

  expect((await call("POST", "/v1/context/events/evt-1/reply", users.alice.id, { mode: "invalid" })).status).toBe(400);
  expect((await call("POST", "/v1/context/events/evt-1/reply", users.alice.id, { answers: { q1: { selected: [1] } } })).status).toBe(400);
  const replied = await (await call("POST", "/v1/context/events/evt-1/reply", users.alice.id, {
    mode: "direct",
    answers: { q1: { selected: ["Yes"], text: "Proceed" } },
    text: "Ship it",
  })).json();
  expect(replied.ok).toBe(true);
  expect(replied.inboxId).toMatch(/^inbox:[0-9a-f-]{36}$/);

  expect((await (await call("GET", "/v1/context/events", users.alice.id)).json()).events.map((event: any) => event.id)).toEqual(["evt-2"]);
  const { items } = await (await call("GET", "/v1/context/inbox", users.alice.id)).json();
  expect(items).toHaveLength(1);
  expect(items[0].id).toBe(replied.inboxId);
  expect(await alice.unseal(items[0].id, items[0].data)).toEqual({
    tool: "agent_reply",
    eventId: "evt-1",
    mode: "direct",
    answers: { q1: { selected: ["Yes"], text: "Proceed" } },
    text: "Ship it",
    at: seconds(),
  });
  expect((await call("POST", "/v1/context/inbox/ack", users.alice.id, { ids: [replied.inboxId] })).status).toBe(200);

  expect((await call("DELETE", "/v1/context/events/evt-2", users.alice.id)).status).toBe(200);
  expect((await (await call("GET", "/v1/context/events", users.alice.id)).json()).events).toEqual([]);

  expect((await call("POST", "/v1/context/events", users.alice.id, {
    id: "evt-expiring", kind: "question", agent: "omo", preview: "Expiring", summary: "Will expire", createdAt: seconds(),
  })).status).toBe(200);
  clock.now += 25 * 3600_000;
  try {
    expect((await (await call("GET", "/v1/context/events", users.alice.id)).json()).events).toEqual([]);
  } finally {
    clock.now -= 25 * 3600_000;
  }
});

test("device-only friday_agent_reply tool queues sealed agent_reply in inbox and is unavailable to agent tokens", async () => {
  const { token } = await alice.token([], true);
  expect((await tool(token, "friday_agent_reply", { text: "hi" })).body.error.code).toBe(-32602);
  expect((await call("POST", "/v1/context/tool", users.alice.id, { name: "friday_agent_reply", arguments: {} })).status).toBe(400);

  const reply = await call("POST", "/v1/context/tool", users.alice.id, {
    name: "friday_agent_reply",
    arguments: {
      eventId: "evt-9",
      sessionId: "sess-42",
      answers: { confirm: { selected: ["Approve"] } },
      text: "Go ahead with release",
    },
  });
  expect(reply.status).toBe(200);
  const body = await reply.json();
  expect(body.ok).toBe(true);
  expect(body.inboxId).toMatch(/^inbox:[0-9a-f-]{36}$/);

  const { items } = await (await call("GET", "/v1/context/inbox", users.alice.id)).json();
  expect(items).toHaveLength(1);
  expect(await alice.unseal(items[0].id, items[0].data)).toEqual({
    tool: "agent_reply",
    eventId: "evt-9",
    mode: "direct",
    answers: { confirm: { selected: ["Approve"] } },
    text: "Go ahead with release",
    sessionId: "sess-42",
    at: seconds(),
  });
  expect((await call("POST", "/v1/context/inbox/ack", users.alice.id, { ids: [body.inboxId] })).status).toBe(200);
});

test("encrypted file routes validate hash and size, seal at rest, enforce auth/key, audit agents, and wipe on DELETE /v1/context", async () => {
  const bytes = new TextEncoder().encode("secret-recipe-photo-bytes");
  const digestHex = new Bun.CryptoHasher("sha256").update(bytes).digest("hex");
  const id = `file:${digestHex}`;
  const putRaw = (path: string, token: string | undefined, body: Uint8Array, type = "image/jpeg") =>
    service.fetch(new Request(base + path, {
      method: "PUT",
      headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), "content-type": type },
      body,
    }));

  // 409 without vault key in RAM
  expect((await putRaw(`/v1/context/files/${id}`, "test:dave-uid:alice@example.com", bytes)).status).toBe(409);
  expect((await call("GET", `/v1/context/files/${id}`, "test:dave-uid:alice@example.com")).status).toBe(409);

  // Bad id and hash mismatch -> 400
  expect((await putRaw("/v1/context/files/not-a-file", users.alice.id, bytes)).status).toBe(400);
  expect((await putRaw(`/v1/context/files/file:${"0".repeat(64)}`, users.alice.id, bytes)).status).toBe(400);

  // >20 MB -> 413
  const tooBig = new Uint8Array(20 * 1024 * 1024 + 1);
  const bigId = `file:${new Bun.CryptoHasher("sha256").update(tooBig).digest("hex")}`;
  expect((await putRaw(`/v1/context/files/${bigId}`, users.alice.id, tooBig, "application/octet-stream")).status).toBe(413);

  // Device upload, idempotency, ciphertext-only storage, fetch, missing 404
  const uploaded = await putRaw(`/v1/context/files/${id}`, users.alice.id, bytes, "image/jpeg");
  expect(uploaded.status).toBe(200);
  expect(await uploaded.json()).toEqual({ id, size: bytes.byteLength, type: "image/jpeg" });
  expect((await putRaw(`/v1/context/files/${id}`, users.alice.id, bytes, "image/jpeg")).status).toBe(200);
  expect(vault.dump()).not.toContain("secret-recipe-photo-bytes");
  expect(vault.dump()).not.toContain("image/jpeg");

  const fetched = await call("GET", `/v1/context/files/${id}`, users.alice.id);
  expect(fetched.status).toBe(200);
  expect(fetched.headers.get("content-type")).toBe("image/jpeg");
  expect(new Uint8Array(await fetched.arrayBuffer())).toEqual(bytes);
  expect((await call("GET", `/v1/context/files/file:${"1".repeat(64)}`, users.alice.id)).status).toBe(404);

  // Agent tokens: read-only may GET but not PUT; write token may PUT and GET, both audited
  const reader = await alice.token([], false);
  const writer = await alice.token([], true);
  expect((await putRaw(`/v1/context/files/${id}`, reader.token, bytes, "image/jpeg")).status).toBe(403);
  const readerGet = await call("GET", `/v1/context/files/${id}`, reader.token);
  expect(readerGet.status).toBe(200);
  expect(new Uint8Array(await readerGet.arrayBuffer())).toEqual(bytes);

  const pdfBytes = new TextEncoder().encode("%PDF-1.7-secret-doc");
  const pdfId = `file:${new Bun.CryptoHasher("sha256").update(pdfBytes).digest("hex")}`;
  const agentPut = await putRaw(`/v1/context/files/${pdfId}`, writer.token, pdfBytes, "application/pdf");
  expect(agentPut.status).toBe(200);
  expect(await agentPut.json()).toEqual({ id: pdfId, size: pdfBytes.byteLength, type: "application/pdf" });
  expect((await call("DELETE", `/v1/context/files/${pdfId}`, writer.token)).status).toBe(403);

  const { events } = await (await call("GET", "/v1/context/audit", users.alice.id)).json();
  expect(events).toContainEqual({ at: seconds(), client: "agent", tool: "file_get" });
  expect(events).toContainEqual({ at: seconds(), client: "agent", tool: "file_put" });

  // Device DELETE removes the file
  expect((await call("DELETE", `/v1/context/files/${pdfId}`, users.alice.id)).status).toBe(200);
  expect((await call("GET", `/v1/context/files/${pdfId}`, users.alice.id)).status).toBe(404);

  // DELETE /v1/context removes the user's files
  const carolUid = "carol-files-uid";
  const carolToken = `test:${carolUid}:alice@example.com`;
  const carol = await mac(carolUid, carolToken);
  expect((await putRaw(`/v1/context/files/${id}`, carolToken, bytes, "image/png")).status).toBe(200);
  expect((await call("GET", `/v1/context/files/${id}`, carolToken)).status).toBe(200);
  expect((await call("DELETE", "/v1/context", carolToken)).status).toBe(200);
  expect((await release(call, carolToken, carol.key)).status).toBe(200);
  expect((await call("GET", `/v1/context/files/${id}`, carolToken)).status).toBe(404);
  expect((await call("GET", `/v1/context/files/${id}`, users.alice.id)).status).toBe(200);
});

test("friday_remember round-trips source, collection and file into inbox, and friday_recall returns them from synced notes", async () => {
  const writer = await alice.token([], true);
  const fileId = `file:${"b".repeat(64)}`;
  expect((await tool(writer.token, "friday_remember", {
    text: "Sourdough focaccia with rosemary and olive oil",
    kind: "saved",
    title: "Rosemary focaccia",
    source: "https://example.com/focaccia",
    collection: "Recipes",
    file: fileId,
  })).body.result.structuredContent).toEqual({ stored: true });

  const { items } = await (await call("GET", "/v1/context/inbox", users.alice.id)).json();
  expect(items).toHaveLength(1);
  expect(await alice.unseal(items[0].id, items[0].data)).toEqual({
    tool: "friday_remember",
    kind: "saved",
    title: "Rosemary focaccia",
    text: "Sourdough focaccia with rosemary and olive oil",
    source: "https://example.com/focaccia",
    collection: "Recipes",
    file: fileId,
    client: "agent",
    at: seconds(),
  });
  expect((await call("POST", "/v1/context/inbox/ack", users.alice.id, { ids: [items[0].id] })).status).toBe(200);

  expect((await alice.sync({
    "note:saved-1": {
      id: "saved-1",
      kind: "saved",
      title: "Rosemary focaccia",
      text: "Sourdough focaccia with rosemary and olive oil",
      updated: updated + 50,
      source: "https://example.com/focaccia",
      collection: "Recipes",
      file: fileId,
    },
  })).status).toBe(200);

  const recalled = (await tool(writer.token, "friday_recall", { query: "focaccia", scope: "memory" })).body.result.structuredContent.memories;
  expect(recalled).toEqual([{
    id: "saved-1",
    kind: "saved",
    title: "Rosemary focaccia",
    text: "Sourdough focaccia with rosemary and olive oil",
    updated: updated + 50,
    source: "https://example.com/focaccia",
    collection: "Recipes",
    file: fileId,
  }]);
  const byCollection = (await tool(writer.token, "friday_recall", { query: "Recipes", scope: "memory" })).body.result.structuredContent.memories;
  expect(byCollection[0].id).toBe("saved-1");
});



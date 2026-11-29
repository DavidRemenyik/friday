import { expect, test } from "bun:test";
import { createLocalJWKSet, decodeJwt, jwtVerify } from "jose";
import { attestationIssuer, contextService, localAttestor, localKMS, MemoryClients, MemoryGrants, MemoryVault, testVerifier } from "./context";
import { MemoryInvites } from "./quota";

const base = "https://context.test";
const clock = { now: Date.parse("2026-11-29T12:00:00Z") };
const seconds = () => Math.floor(clock.now / 1000);
const kms = await localKMS();
const attestor = await localAttestor(`sha256:${"a".repeat(64)}`);
const tlsHash = Buffer.from(new Uint8Array(32).fill(7)).toString("base64url");
const vault = new MemoryVault();
const invites = new MemoryInvites();
for (const name of ["alice", "bob"]) invites.approvals.add(`${name}@example.com`);
const service = contextService({
  base, firebase: { projectId: "friday-local", apiKey: "public-test-value", authDomain: "test.firebaseapp.com" },
  verify: testVerifier, invites, owners: new Set(), vault, grants: new MemoryGrants(), clients: new MemoryClients(),
  kms, attest: attestor.attest, tls: () => tlsHash, now: () => clock.now,
});
const users = { alice: { uid: "alice-uid", id: "test:alice-uid:alice@example.com" }, bob: { uid: "bob-uid", id: "test:bob-uid:bob@example.com" } };

const call = (method: string, path: string, token?: string, body?: unknown, type = "application/json") =>
  service.fetch(new Request(base + path, {
    method,
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { "content-type": type } : {}) },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  }));
const random = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url");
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
  const { publicKey } = await (await call("GET", `/v1/context/attest?nonce=${random()}`)).json();
  const der = Buffer.from(publicKey.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64");
  const rsa = await crypto.subtle.importKey("spki", der, { name: "RSA-OAEP", hash: "SHA-256" }, false, ["encrypt"]);
  const wrapped = await crypto.subtle.encrypt({ name: "RSA-OAEP" }, rsa, await crypto.subtle.exportKey("raw", key));
  expect((await call("PUT", "/v1/context/key", firebase, { wrapped: Buffer.from(wrapped).toString("base64") })).status).toBe(200);
  const sync = async (records: Record<string, unknown>, deleteAfter: Record<string, number> = {}, deletes: string[] = []) => call("POST", "/v1/context/sync", firebase, {
    upserts: await Promise.all(Object.entries(records).map(async ([id, value]) =>
      ({ id, data: await seal(id, value), ...(deleteAfter[id] ? { deleteAfter: deleteAfter[id] } : {}) }))),
    deletes,
  });
  const token = async (tools: string[] = [], write = false, days = 30) =>
    (await (await call("POST", "/v1/context/tokens", firebase, { name: "agent", tools, write, days })).json()) as { id: string; token: string };
  return { sync, token, unseal };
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
const created = seconds() - 3600;
expect((await alice.sync({
  meta: { timeZone: "Europe/Oslo", weekStart: 2, synced: seconds() },
  core: { text: "Kristian builds Friday." },
  today: { items: [{ id: "t1", text: "Ship cloud context", done: false }] },
  "memory:1": { id: 1, kind: "preference", text: "Kristian prefers the Zed editor", created },
  "memory:2": { id: 2, kind: "fact", text: "Kristian lives on Finnøy", created },
  "chronicle:day:1795906800": { level: "day", period_key: 1795906800, summary_text: "Worked on the confidential context service." },
  "time:today": { range: "today", time: [{ name: "Friday", seconds: 5400 }], computed: seconds() - 60 },
  "wiki:sara-berg": { slug: "sara-berg", name: "Sara Berg", type: "person", summary: "Collaborator on the Northwind survey",
    facts: [{ date: "2026-11-20", text: "Leads the inspection" }], snapshot_ids: [7], updated: seconds() },
})).status).toBe(200);
expect((await bob.sync({ "memory:1": { id: 1, kind: "fact", text: "Bob keeps a secret zebra plan", created } })).status).toBe(200);

test("attest returns the token with nonces in contract order", async () => {
  const nonce = random();
  const reply = await call("GET", `/v1/context/attest?nonce=${nonce}`);
  expect(reply.status).toBe(200);
  const { token, publicKey, imageDigest } = await reply.json();
  const { payload } = await jwtVerify(token, createLocalJWKSet(attestor.jwks), { issuer: attestationIssuer, audience: base });
  const der = Buffer.from(publicKey.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64");
  expect(payload.eat_nonce).toEqual([nonce, sha(der), tlsHash]);
  expect(imageDigest).toBe(`sha256:${"a".repeat(64)}`);
  expect((await call("GET", "/v1/context/attest?nonce=short")).status).toBe(400);
});

test("context routes need an approved Firebase user and a stored key", async () => {
  expect((await call("GET", "/v1/context/ids")).status).toBe(401);
  expect((await call("GET", "/v1/context/ids", "test:carol-uid:carol@example.com")).status).toBe(403);
  const reply = await call("POST", "/v1/context/sync", "test:dave-uid:alice@example.com", { upserts: [], deletes: [] });
  expect(reply.status).toBe(409);
  expect((await reply.json()).error.message).toBeString();
});

test("sync round trip answers friday_recall over /mcp, and later syncs update the index", async () => {
  const { token } = await alice.token();
  const recall = await tool(token, "friday_recall", { query: "editor" });
  expect(recall.body.result.structuredContent.memories).toEqual([{ id: 1, kind: "preference", text: "Kristian prefers the Zed editor" }]);
  expect(JSON.parse(recall.body.result.content[0].text)).toEqual(recall.body.result.structuredContent);
  expect((await tool(token, "friday_core_memory")).body.result.structuredContent).toEqual({ core: "Kristian builds Friday." });
  expect((await tool(token, "friday_today")).body.result.structuredContent.today[0].text).toBe("Ship cloud context");
  await alice.sync({ "memory:3": { id: 3, kind: "fact", text: "Friday syncs every five minutes", created } }, {}, ["memory:2"]);
  expect((await tool(token, "friday_recall", { query: "minutes" })).body.result.structuredContent.memories[0].id).toBe(3);
  expect((await tool(token, "friday_recall", { query: "Finnøy" })).body.result.structuredContent.memories).toEqual([]);
  const ids = (await (await call("GET", "/v1/context/ids", users.alice.id)).json()).ids;
  expect(ids).toContain("memory:3");
  expect(ids).not.toContain("memory:2");
});

test("chronicle, time report and wiki follow the Mac's calendar and tools", async () => {
  const { token } = await alice.token();
  const chronicle = (await tool(token, "friday_chronicle", { period: "2026-11-29" })).body.result.structuredContent;
  expect(chronicle.summaries.map((row: any) => row.summary_text)).toEqual(["Worked on the confidential context service."]);
  expect((await tool(token, "friday_chronicle", { period: "today" })).body.result.structuredContent.summaries).toHaveLength(1);
  expect((await tool(token, "friday_chronicle", { period: "someday" })).body.result.isError).toBe(true);
  expect((await tool(token, "friday_time_report", { range: "today" })).body.result.structuredContent.time).toEqual([{ name: "Friday", seconds: 5400 }]);
  expect((await tool(token, "friday_search_activity", { query: "confidential context" })).body.result.structuredContent.summaries).toHaveLength(1);
  expect((await tool(token, "friday_wiki", { query: "Sara" })).body.result.structuredContent.pages[0].name).toBe("Sara Berg");
  const page = (await tool(token, "friday_wiki", { name: "sara berg" })).body.result.structuredContent.page;
  expect(page.facts).toEqual([{ date: "2026-11-20", text: "Leads the inspection" }]);
  expect(page.snapshot_ids).toEqual([7]);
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
  expect((await tool(token, "friday_recent_activity", { minutes: "5" })).body.result.structuredContent.activity[0].id).toBe(41);
  clock.now += 2 * 3600_000;
  try {
    expect((await tool(token, "friday_snapshots", { ids: "41" })).body.result.structuredContent.snapshots).toEqual([]);
    expect((await tool(token, "friday_search_activity", { query: "revenue" })).body.result.structuredContent.snapshots).toEqual([]);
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
  const { items } = await (await call("GET", "/v1/context/inbox", users.alice.id)).json();
  expect(items).toHaveLength(1);
  expect(await alice.unseal(items[0].id, items[0].data)).toMatchObject({ tool: "friday_remember", kind: "fact", text: "Prefers dark mode", client: "agent" });
  expect((await call("POST", "/v1/context/inbox/ack", users.alice.id, { ids: [items[0].id] })).status).toBe(200);
  expect((await (await call("GET", "/v1/context/inbox", users.alice.id)).json()).items).toEqual([]);
  const { events } = await (await call("GET", "/v1/context/audit", users.alice.id)).json();
  expect(events).toContainEqual({ at: seconds(), client: "agent", tool: "friday_remember" });
  expect(events.map((event: any) => event.at)).toEqual(events.map((event: any) => event.at).toSorted((a: number, b: number) => b - a));
});

test("a signed-in device runs tools and keeps chats sealed, with a conflict when another device wrote first", async () => {
  const today = await call("POST", "/v1/context/tool", users.alice.id, { name: "friday_today", arguments: {} });
  expect((await today.json()).today[0].text).toBe("Ship cloud context");
  expect((await call("POST", "/v1/context/tool", users.alice.id, { name: "friday_recall", arguments: {} })).status).toBe(400);
  const listed = (await (await call("GET", "/v1/context/tool", users.alice.id)).json()).tools;
  expect(listed.find((entry: any) => entry.name === "friday_recall").inputSchema.required).toEqual(["query"]);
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

test("chats keep pinned and archived with ChatGPT-style replies, old records list as unpinned, and bad flags are refused", async () => {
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

  expect((await tool(granted.access_token, "friday_recall", { query: "editor" })).body.result.structuredContent.memories[0].id).toBe(1);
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
  expect(decodeJwt((await (await call("GET", `/v1/context/attest?nonce=${random()}`)).json()).token).aud).toBe(base);
});

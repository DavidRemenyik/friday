import { Database } from "bun:sqlite";
import { ContextError, calendarOf, chatPath, clamp, clip, cors, createIndex, day, eventIdShape, eventPath, eventReplyPath, faceAvatars, faceColors, faceMoods, fail, fileIdShape, hex, index, isObject, json, parse, periodRange, random, readBytes, readText, recordOf, recordShape, rows, seal, sealBytes, textOf, toolNames, toolSchema, tools, unindex, unseal, unsealBytes, validAnswers, validArguments, whole, words } from "./context-index";
import type { Client, ContextConfig, Grant, Row, Stored } from "./context-index";
import { consentPage, page } from "./context-consent";
import { MemoryClients, MemoryGrants, MemoryVault, FirestoreClients, FirestoreGrants, FirestoreVault } from "./context-store";
import { firebaseVerifier, googleJWKS } from "./index";
import type { Caller } from "./index";
import { FirestoreInvites, MemoryInvites } from "./quota";
import { attestation, b64url, boxKey, digest, launcherToken, localAttestor, serveSealed } from "./tee";

export { periodRange, tools } from "./context-index";
export type { AuditEvent, Client, Clients, ContextConfig, Grant, Grants, Sealed, Stored, Vault } from "./context-index";
export { FirestoreClients, FirestoreGrants, FirestoreVault, MemoryClients, MemoryGrants, MemoryVault } from "./context-store";

const wire = {
  current: "2026-07-28",
  legacy: ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05", "2024-10-07"],
  prefix: "io.modelcontextprotocol/",
  identity: { name: "friday", version: "1.0.0" },
};
const idle = 30 * 60_000;
const syncLimit = 4 * 1024 * 1024;
const fileLimit = 20 * 1024 * 1024;
const accessLifetime = 3600;
const refreshLifetime = 30 * day;

export const testVerifier = async (request: Request): Promise<Caller | null> => {
  const match = /^Bearer test:([^:\s]{1,128}):(\S+@\S+)$/i.exec(request.headers.get("authorization") ?? "");
  return match ? { uid: match[1]!, email: match[2]!.toLowerCase() } : null;
};

type Session = { readonly key: CryptoKey; readonly db: Database; readonly uid: string; readonly user: string };
export function contextService(config: ContextConfig) {
  const now = config.now ?? Date.now;
  const seconds = () => Math.floor(now() / 1000);
  const base = config.base.replace(/\/$/, "");
  const metadataURL = `${base}/.well-known/oauth-protected-resource`;
  const sessions = new Map<string, { ready: Promise<Session>; used: number }>();
  const keys = new Map<string, CryptoKey>();
  const approvedUntil = new Map<string, number>();

  const allowed = async (email: string | null) => {
    if (!email) return false;
    if (config.owners.has(email) || (approvedUntil.get(email) ?? 0) > now()) return true;
    if (!(await config.invites.lookup(email))?.approved) return false;
    approvedUntil.set(email, now() + 5 * 60_000);
    return true;
  };

  const load = async (uid: string): Promise<Session> => {
    const user = hex(uid);
    const key = keys.get(uid);
    if (!key) throw new ContextError("Open Friday on your Mac so it can hand your memory key to the sealed server again.");
    const db = createIndex();
    const expired: string[] = [];
    let broken = 0;
    for (const record of await config.vault.records(user)) {
      if (record.deleteAfter !== undefined && record.deleteAfter <= seconds()) {
        expired.push(record.id);
        continue;
      }
      try {
        index(db, record.id, await unseal(key, uid, record.id, record.data), record.deleteAfter);
      } catch {
        broken++;
      }
    }
    if (broken) console.error(`context: ${broken} records did not open under the vault key`);
    if (expired.length) await config.vault.apply(user, [], expired);
    return { key, db, uid, user };
  };

  const drop = (uid: string) => {
    const entry = sessions.get(uid);
    sessions.delete(uid);
    entry?.ready.then((session) => session.db.close(), () => {});
  };
  const sweep = () => {
    for (const [uid, entry] of sessions) {
      if (now() - entry.used > idle) drop(uid);
    }
  };
  const deliverInbox = async (current: Session, payload: Row) => {
    const id = `inbox:${crypto.randomUUID()}`;
    const at = seconds();
    await config.vault.deliver(current.user, { id, data: await seal(current.key, current.uid, id, { ...payload, at }) }, at);
    return id;
  };
  const purge = async (session: Session) => {
    const expired = (rows(session.db, "SELECT id FROM records WHERE delete_after IS NOT NULL AND delete_after<=?", seconds()))
      .map((row) => String(row.id));
    if (!expired.length) return;
    for (const id of expired) unindex(session.db, id);
    await config.vault.apply(session.user, [], expired);
  };
  const session = async (uid: string) => {
    sweep();
    let entry = sessions.get(uid);
    if (!entry) {
      const created = { ready: load(uid), used: now() };
      created.ready.catch(() => {
        if (sessions.get(uid) === created) sessions.delete(uid);
      });
      sessions.set(uid, created);
      entry = created;
    }
    entry.used = now();
    const ready = await entry.ready;
    await purge(ready);
    return ready;
  };
  const loaded = async (uid: string) => {
    const entry = sessions.get(uid);
    if (!entry) return null;
    try {
      return await entry.ready;
    } catch {
      return null;
    }
  };

  const summaries = (db: Database, range: { start: number; end: number }) =>
    rows(db, "SELECT level,period_key,summary_text FROM chronicle WHERE level='day' AND period_key>=? AND period_key<? ORDER BY period_key",
      range.start, range.end);

  const run = async (grant: Pick<Grant, "uid" | "name">, name: string, args: Readonly<Record<string, string>>): Promise<Row> => {
    const current = await session(grant.uid);
    const db = current.db;
    const calendar = () => calendarOf(recordOf(db, "meta"));
    const chronicle = (period: string) => {
      const range = periodRange(period, now(), calendar());
      if (!range) throw new ContextError("Use today, yesterday, this week, last week, this month, last month, or YYYY-MM-DD.");
      return { period, summaries: summaries(db, range) };
    };
    const noteRow = (row: Row): Row => {
      const out: Row = { id: row.id, kind: row.kind, title: row.title, text: row.text, updated: row.updated };
      if (typeof row.source === "string" && row.source) out.source = row.source;
      if (typeof row.collection === "string" && row.collection) out.collection = row.collection;
      if (typeof row.file === "string" && row.file) out.file = row.file;
      return out;
    };
    const searchNotes = (query: string, limit: number) => {
      if (!query || query === "*") {
        return rows(db, "SELECT id,kind,title,text,updated,source,collection,file FROM notes ORDER BY updated DESC,n DESC LIMIT ?", limit).map(noteRow);
      }
      const terms = words(query.toLowerCase()).filter((word) => [...word].length > 1).map((word) => `"${clip(word, 60)}"*`);
      if (!terms.length) return [];
      return rows(db, `SELECT n.id,n.kind,n.title,n.text,n.updated,n.source,n.collection,n.file FROM notes_fts JOIN notes n ON n.n=notes_fts.rowid
        WHERE notes_fts MATCH ? ORDER BY bm25(notes_fts,3,1,2) LIMIT ?`, terms.join(" OR "), limit).map(noteRow);
    };
    const recentActivity = (minutes?: number) => {
      const window = clamp(minutes, 1, 720, 30);
      return {
        activity: rows(db, `SELECT id,app,title,url,focused_name AS focus,captured_at,last_seen_at,substr(content,1,1500) AS content
          FROM snapshots WHERE last_seen_at>=? ORDER BY last_seen_at DESC LIMIT 20`, seconds() - window * 60).reverse(),
      };
    };
    const searchActivity = (query: string, days: number) => {
      const tokens = words(query).slice(0, 16);
      if (!tokens.length) return { snapshots: [], summaries: [] };
      const match = tokens.map((token) => `"${clip(token, 60)}"`).join(" AND ");
      const after = seconds() - days * day;
      return {
        snapshots: rows(db, `SELECT s.id,s.app,s.title,s.url,s.last_seen_at AS time,snippet(snapshots_fts,-1,'','',' … ',27) AS excerpt
          FROM snapshots_fts JOIN snapshots s ON s.n=snapshots_fts.rowid
          WHERE snapshots_fts MATCH ? AND s.last_seen_at>=? ORDER BY rank,s.last_seen_at DESC LIMIT 15`, match, after),
        summaries: rows(db, `SELECT c.level,c.period_key AS time,snippet(chronicle_fts,0,'','',' … ',32) AS excerpt
          FROM chronicle_fts JOIN chronicle c ON c.n=chronicle_fts.rowid
          WHERE chronicle_fts MATCH ? AND c.level='day' AND c.period_key>=? ORDER BY rank LIMIT 8`, match, after),
      };
    };
    switch (name) {
      case "friday_core_memory": return { core: textOf(recordOf(db, "core")) };
      case "friday_today": {
        const today = recordOf(db, "today");
        if (today === null) return { today: [] };
        if (!isObject(today) || !Array.isArray(today.items)) throw new ContextError("today.json must contain an array of objects");
        return { today: today.items };
      }
      case "friday_recall": {
        const query = (args.query ?? "").trim();
        const rawScope = (args.scope ?? "").trim().toLowerCase();
        const days = clamp(whole(args.days), 1, 3650, 30);
        const scope = rawScope || (!query || query === "*" ? "memory" : "all");
        if (scope === "memory") return { memories: searchNotes(query, !query || query === "*" ? 50 : 10) };
        if (scope === "recent") return recentActivity(whole(query) ?? 30);
        if (scope === "summary") return chronicle(query || "today");
        if (scope === "activity") return !query ? recentActivity(30) : searchActivity(query, days);
        return {
          memories: searchNotes(query, !query || query === "*" ? 20 : 8),
          ...(!query || query === "*" ? recentActivity(30) : searchActivity(query, days)),
        };
      }
      case "friday_remember": {
        const title = args.title?.trim() || "";
        const source = args.source?.trim() || "";
        const collection = args.collection?.trim() || "";
        const file = args.file?.trim() || "";
        const kind = args.kind?.trim() || (source || collection || file ? "saved" : "fact");
        if (file && !fileIdShape.test(file)) throw new ContextError("file must match file:<64 hex>");
        await deliverInbox(current, {
          tool: name, kind, title, text: args.text ?? "", client: grant.name,
          ...(source ? { source } : {}),
          ...(collection ? { collection } : {}),
          ...(file ? { file } : {}),
        });
        return { stored: true };
      }
      case "friday_snapshots": {
        const ids = (args.ids ?? "").split(/[^0-9]+/).filter(Boolean).map(Number).slice(0, 8);
        if (!ids.length) throw new ContextError("Pass snapshot ids from a search, for example 12,15.");
        return { snapshots: rows(db, `SELECT id,app,title,url,focused_role,focused_name,captured_at,last_seen_at,content
          FROM snapshots WHERE id IN (${ids.map(() => "?").join(",")})`, ...ids) };
      }
      case "friday_chronicle": return chronicle(args.period ?? "");
      default: throw new ContextError(`Unknown tool ${name}`);
    }
  };

  const permitted = (grant: Grant, name: string) =>
    (grant.tools.length === 0 || grant.tools.includes(name)) && (name !== "friday_remember" || grant.write);

  const mcp = async (request: Request, grant: Grant) => {
    const raw = parse(await readText(request, 1024 * 1024));
    const failure = (id: unknown, code: number, message: string) => json({ jsonrpc: "2.0", id, error: { code, message } });
    if (raw === undefined) return failure(null, -32700, "Parse error");
    if (!isObject(raw) || raw.jsonrpc !== "2.0" || typeof raw.method !== "string") return failure(null, -32600, "Invalid request");
    if (raw.id === undefined) return new Response(null, { status: 202 });
    const id = raw.id;
    if (typeof id !== "string" && typeof id !== "number") return failure(null, -32600, "Invalid request ID");
    const params = raw.params ?? {};
    if (!isObject(params)) return failure(id, -32602, "Expected an object for params");
    const method = raw.method;
    const version = isObject(params._meta) ? params._meta[`${wire.prefix}protocolVersion`] : undefined;
    const modern = version !== undefined || method === "server/discover";
    const success = (result: Row) => json({ jsonrpc: "2.0", id,
      result: modern ? { ...result, _meta: { [`${wire.prefix}serverInfo`]: wire.identity }, resultType: "complete" } : result });
    const capabilities = { tools: {} };
    if (version !== undefined && version !== wire.current) {
      return json({ jsonrpc: "2.0", id, error: { code: -32022, message: "Unsupported protocol version",
        data: { requested: version, supported: [wire.current] } } });
    }
    if (method === "server/discover") return success({ supportedVersions: [wire.current], capabilities });
    if (method === "initialize" && !modern) {
      if (typeof params.protocolVersion !== "string") return failure(id, -32602, "Expected a string protocolVersion");
      return success({ protocolVersion: wire.legacy.includes(params.protocolVersion) ? params.protocolVersion : wire.legacy[0],
        capabilities, serverInfo: wire.identity });
    }
    if (method === "ping" && !modern) return success({});
    if (method === "tools/list") {
      if (params.cursor !== undefined) return failure(id, -32602, "Invalid cursor");
      return success({ tools: tools.filter((tool) => permitted(grant, tool.name)).map(toolSchema) });
    }
    if (method !== "tools/call") return failure(id, -32601, "Method not found");
    const tool = tools.find((candidate) => candidate.name === params.name);
    if (!tool) return failure(id, -32602, "Missing or unknown tool name");
    if (!permitted(grant, tool.name)) return failure(id, -32602, `This token cannot use ${tool.name}`);
    const args = params.arguments ?? {};
    if (!validArguments(tool, args)) return failure(id, -32602, `Invalid arguments for ${tool.name}`);
    let payload: Row;
    try {
      const result = await run(grant, tool.name, args);
      payload = { content: [{ type: "text", text: JSON.stringify(result) }], ...(modern ? { structuredContent: result } : {}) };
    } catch (error) {
      if (!(error instanceof ContextError)) console.error(`context: ${tool.name}: ${error instanceof Error ? error.message : String(error)}`);
      const message = error instanceof ContextError ? error.message : "Friday's cloud context is unavailable right now.";
      payload = { content: [{ type: "text", text: message }], isError: true };
    }
    try {
      await config.vault.audit(hex(grant.uid), { at: seconds(), client: grant.name, tool: tool.name });
    } catch (error) {
      console.error(`context: audit: ${error instanceof Error ? error.message : String(error)}`);
    }
    return success(payload);
  };

  const unauthorized = (invalid: boolean) => json(
    { error: invalid ? "invalid_token" : "unauthorized" }, 401,
    { "www-authenticate": `Bearer resource_metadata="${metadataURL}"${invalid ? ', error="invalid_token"' : ""}` },
  );
  const authenticateAgent = async (request: Request): Promise<Grant | Response> => {
    const bearer = /^Bearer (\S+)$/i.exec(request.headers.get("authorization") ?? "")?.[1];
    if (!bearer) return unauthorized(false);
    const grant = await config.grants.get(hex(bearer));
    if (!grant || (grant.kind !== "token" && grant.kind !== "access") || grant.expires <= seconds()) return unauthorized(true);
    if (!await allowed(grant.email)) return fail("Friday Cloud access for this account has ended", 403);
    if (grant.lastUsed === null || seconds() - grant.lastUsed >= 60) {
      try {
        await config.grants.touch(grant.hash, seconds());
      } catch (error) {
        console.error(`context: token use: ${error instanceof Error ? error.message : String(error)}`);
      }
    }
    return grant;
  };
  const agent = async (request: Request) => {
    const grant = await authenticateAgent(request);
    return grant instanceof Response ? grant : mcp(request, grant);
  };

  const fileRoutes = async (request: Request, path: string) => {
    const method = request.method;
    if (method !== "PUT" && method !== "GET" && method !== "DELETE") return fail("Not found", 404);
    const id = path.slice("/v1/context/files/".length);
    if (!id || id.includes("/")) return fail("Not found", 404);
    const bearer = /^Bearer (\S+)$/i.exec(request.headers.get("authorization") ?? "")?.[1];
    let uid: string;
    let grant: Grant | null = null;
    if (bearer?.startsWith("fri_")) {
      const checked = await authenticateAgent(request);
      if (checked instanceof Response) return checked;
      grant = checked;
      if (method === "DELETE" || (method === "PUT" && !grant.write)) return fail("This token cannot modify files", 403);
      uid = grant.uid;
    } else {
      const caller = await config.verify(request);
      if (!caller) return fail("Invalid or missing Firebase ID token", 401);
      if (!caller.email) return fail("Sign in with a verified email address", 403);
      if (!await allowed(caller.email)) return fail("Friday Cloud is invite-only and you're on the list. We'll email you when you're in.", 403);
      uid = caller.uid;
    }
    if (!fileIdShape.test(id)) return fail("File id must match file:<64 hex>", 400);
    const key = keys.get(uid);
    if (!key) return fail("Hand over the memory key first", 409);
    const user = hex(uid);
    const auditFile = async (tool: string) => {
      if (!grant) return;
      try {
        await config.vault.audit(user, { at: seconds(), client: grant.name, tool });
      } catch (error) {
        console.error(`context: audit: ${error instanceof Error ? error.message : String(error)}`);
      }
    };
    if (method === "PUT") {
      const bytes = await readBytes(request, fileLimit);
      if (bytes === null) return fail("Files are limited to 20 MB", 413);
      if (`file:${hex(bytes)}` !== id) return fail("File id does not match SHA-256 of body", 400);
      const type = (request.headers.get("content-type") ?? "").trim().slice(0, 200) || "application/octet-stream";
      await config.vault.putFile(user, id, await sealBytes(key, uid, id, type, bytes));
      await auditFile("file_put");
      return json({ id, size: bytes.byteLength, type });
    }
    if (method === "GET") {
      const sealed = await config.vault.getFile(user, id);
      if (!sealed) return fail("No such file", 404);
      let opened: { type: string; body: Uint8Array };
      try {
        opened = await unsealBytes(key, uid, id, sealed);
      } catch {
        return fail("File did not open under the vault key", 500);
      }
      await auditFile("file_get");
      return new Response(opened.body, {
        status: 200,
        headers: { "content-type": opened.type || "application/octet-stream", "cache-control": "no-store" },
      });
    }
    await config.vault.deleteFile(user, id);
    return json({ ok: true });
  };

  const attest = attestation(base, config.attest, config.tls, config.key);

  const sync = async (request: Request, caller: Caller, user: string) => {
    const text = await readText(request, syncLimit);
    if (text === null) return fail("Sync batches are limited to 4 MB", 413);
    const input = parse(text);
    if (!isObject(input)) return fail("Expected {upserts, deletes}", 400);
    const upserts = input.upserts ?? [];
    const deletes = input.deletes ?? [];
    if (!Array.isArray(upserts) || !Array.isArray(deletes) || upserts.length + deletes.length > 500) {
      return fail("Expected at most 500 upserts and deletes", 400);
    }
    const records: Stored[] = [];
    for (const item of upserts) {
      if (!isObject(item) || typeof item.id !== "string" || !recordShape.test(item.id) ||
          typeof item.data !== "string" || item.data.length > 1_000_000 || Buffer.from(item.data, "base64").length < 28 ||
          (item.deleteAfter !== undefined && (typeof item.deleteAfter !== "number" || !Number.isFinite(item.deleteAfter) || item.deleteAfter <= 0))) {
        return fail("Each upsert needs a record id, sealed base64 data and an optional deleteAfter", 400);
      }
      records.push(item.deleteAfter === undefined ? { id: item.id, data: item.data }
        : { id: item.id, data: item.data, deleteAfter: item.deleteAfter });
    }
    if (!deletes.every((id) => typeof id === "string" && recordShape.test(id))) return fail("Deletes must be record ids", 400);
    await config.vault.apply(user, records, deletes as string[]);
    const current = await loaded(caller.uid);
    if (current) {
      for (const id of deletes as string[]) unindex(current.db, id);
      for (const record of records) {
        try {
          index(current.db, record.id, await unseal(current.key, caller.uid, record.id, record.data), record.deleteAfter);
        } catch {
          unindex(current.db, record.id);
          console.error("context: a synced record did not open under the vault key");
        }
      }
    }
    return json({ ok: true });
  };

  const tokenRoutes = async (request: Request, path: string, caller: Caller & { email: string }) => {
    if (request.method === "POST" && path === "/v1/context/tokens") {
      const input = parse(await readText(request, 8192));
      const name = isObject(input) && typeof input.name === "string" ? input.name.trim() : "";
      const chosen = isObject(input) ? input.tools ?? [] : null;
      const days = isObject(input) ? input.days : null;
      if (!name || name.length > 80 || !Array.isArray(chosen) || !chosen.every((tool) => typeof tool === "string" && toolNames.has(tool)) ||
          !isObject(input) || typeof input.write !== "boolean" || !Number.isInteger(days) || Number(days) < 1 || Number(days) > 365) {
        return fail("Expected {name, tools: [tool names], write: boolean, days: 1-365}", 400);
      }
      const token = `fri_${random()}`;
      const id = crypto.randomUUID();
      await config.grants.put({ hash: hex(token), id, uid: caller.uid, email: caller.email, kind: "token", name,
        tools: [...new Set(chosen as string[])], write: input.write, expires: seconds() + Number(days) * day, lastUsed: null });
      return json({ id, token });
    }
    const grants = await config.grants.list(caller.uid);
    if (request.method === "GET" && path === "/v1/context/tokens") {
      const nowSeconds = seconds();
      const lastUsed = new Map<string, number>();
      for (const grant of grants) {
        if (grant.lastUsed !== null) lastUsed.set(grant.id, Math.max(lastUsed.get(grant.id) ?? 0, grant.lastUsed));
      }
      return json({ tokens: grants.filter((grant) => (grant.kind === "token" || grant.kind === "refresh") && grant.expires > nowSeconds)
        .map((grant) => ({ id: grant.id, name: grant.name, kind: grant.kind === "token" ? "token" : "oauth", tools: grant.tools,
          write: grant.write, expires: grant.expires, lastUsed: lastUsed.get(grant.id) ?? null })) });
    }
    const id = /^\/v1\/context\/tokens\/([^/]+)$/.exec(path)?.[1];
    if (request.method !== "DELETE" || !id) return fail("Not found", 404);
    const targetId = decodeURIComponent(id);
    const matches = grants.filter((grant) => grant.id === targetId);
    if (!matches.length) return fail("No such token", 404);
    await config.grants.remove(matches.map((grant) => grant.hash));
    return json({ ok: true });
  };

  const device = async (request: Request, path: string, caller: Caller) => {
    let current: Session;
    try {
      current = await session(caller.uid);
    } catch (error) {
      if (error instanceof ContextError) return fail(error.message, 409);
      throw error;
    }
    const { db } = current;
    const method = request.method;
    if (method === "GET" && path === "/v1/context/tool") return json({ tools: tools.map(toolSchema) });
    if (method === "POST" && path === "/v1/context/tool") {
      const input = parse(await readText(request, 65536));
      if (isObject(input) && input.name === "friday_agent_reply") {
        const raw = input.arguments ?? {};
        if (!isObject(raw)) return fail("Expected {name, arguments: object}", 400);
        const eventId = raw.eventId === undefined ? "" : raw.eventId;
        const sessionId = raw.sessionId === undefined ? "" : raw.sessionId;
        const text = raw.text === undefined ? "" : raw.text;
        const answers = raw.answers === undefined ? {} : raw.answers;
        if (typeof eventId !== "string" || eventId.length > 128 ||
            typeof sessionId !== "string" || sessionId.length > 128 ||
            typeof text !== "string" || text.length > 8000 ||
            !validAnswers(answers) || (!text.trim() && Object.keys(answers).length === 0)) {
          return fail("Expected {eventId?, sessionId?, text?, answers?}", 400);
        }
        const inboxId = await deliverInbox(current, {
          tool: "agent_reply", eventId, mode: "direct", answers, text, sessionId,
        });
        return json({ ok: true, inboxId });
      }
      const tool = isObject(input) ? tools.find((candidate) => candidate.name === input.name) : undefined;
      const args = isObject(input) ? input.arguments ?? {} : null;
      if (!tool || !validArguments(tool, args)) return fail("Expected {name: tool name, arguments: {string fields}}", 400);
      try {
        return json(await run({ uid: caller.uid, name: "Friday on iPhone" }, tool.name, args));
      } catch (error) {
        if (error instanceof ContextError) return fail(error.message, 400);
        throw error;
      }
    }
    if (method === "POST" && path === "/v1/context/task") {
      const input = parse(await readText(request, 16384));
      const text = isObject(input) && typeof input.text === "string" ? input.text.trim() : "";
      if (!text || text.length > 4000) return fail("Expected {text: what the Mac should do}", 400);
      await deliverInbox(current, { tool: "friday_task", text });
      return json({ ok: true });
    }
    if (method === "GET" && path === "/v1/context/relay") {
      const stored = recordOf(db, "relay");
      return isObject(stored) ? json(stored) : fail("No Mac link stored", 404);
    }
    if (path === "/v1/context/preferences") {
      const stored = recordOf(db, "preferences");
      if (method === "GET") return isObject(stored) ? json(stored) : fail("No preferences stored", 404);
      if (method !== "PUT") return fail("Not found", 404);
      const input = parse(await readText(request, 8192));
      if (!isObject(input) || typeof input.avatar !== "string" || !faceAvatars.has(input.avatar) ||
          typeof input.color !== "string" || !faceColors.has(input.color) ||
          typeof input.mood !== "string" || !faceMoods.has(input.mood) ||
          typeof input.updated !== "number" || !Number.isFinite(input.updated) || input.updated < 0) {
        return fail("Expected {avatar, color, mood, updated}", 400);
      }
      if (isObject(stored) && typeof stored.updated === "number" && stored.updated > input.updated) {
        return json({ ok: true, preferences: stored });
      }
      const preferences = { avatar: input.avatar, color: input.color, mood: input.mood, updated: input.updated };
      await config.vault.apply(current.user, [{ id: "preferences", data: await seal(current.key, current.uid, "preferences", preferences) }], []);
      index(db, "preferences", preferences);
      return json({ ok: true, preferences });
    }
    if (method === "GET" && path === "/v1/context/events") {
      const events = rows(db, "SELECT json FROM records WHERE id LIKE 'event:%'")
        .map((row) => parse(typeof row.json === "string" ? row.json : null))
        .filter(isObject)
        .sort((a, b) => (typeof b.createdAt === "number" ? b.createdAt : 0) - (typeof a.createdAt === "number" ? a.createdAt : 0));
      return json({ events });
    }
    if (method === "POST" && path === "/v1/context/events") {
      const raw = await readText(request, 256_000);
      if (raw === null) return fail("Events are limited to 256 KB", 413);
      const input = parse(raw);
      if (!isObject(input) || typeof input.id !== "string" || !eventIdShape.test(input.id) ||
          typeof input.kind !== "string" || !input.kind.trim() || input.kind.length > 64 ||
          typeof input.agent !== "string" || !input.agent.trim() || input.agent.length > 128 ||
          typeof input.preview !== "string" || input.preview.length > 2000 ||
          typeof input.summary !== "string" || input.summary.length > 10_000 ||
          (input.createdAt !== undefined && (typeof input.createdAt !== "number" || !Number.isFinite(input.createdAt)))) {
        return fail("Expected {id, kind, agent, preview, summary, ...}", 400);
      }
      const record = `event:${input.id}`;
      const deleteAfter = seconds() + day;
      const event = { ...input, createdAt: typeof input.createdAt === "number" ? input.createdAt : seconds() };
      await config.vault.apply(current.user, [{ id: record, data: await seal(current.key, current.uid, record, event), deleteAfter }], []);
      index(db, record, event, deleteAfter);
      return json({ ok: true, id: input.id });
    }
    const replyId = eventReplyPath.exec(path)?.[1];
    if (replyId) {
      if (method !== "POST") return fail("Not found", 404);
      const input = parse(await readText(request, 65_536));
      if (!isObject(input)) return fail("Expected {mode?, answers?, text?}", 400);
      const mode = input.mode === undefined ? "direct" : input.mode;
      const answers = input.answers === undefined ? {} : input.answers;
      const text = input.text === undefined ? "" : input.text;
      if ((mode !== "direct" && mode !== "ask_friday") || !validAnswers(answers) ||
          typeof text !== "string" || text.length > 8000) {
        return fail("Expected {mode?: 'direct'|'ask_friday', answers?, text?}", 400);
      }
      const inboxId = await deliverInbox(current, {
        tool: "agent_reply", eventId: replyId, mode, answers, text,
      });
      const record = `event:${replyId}`;
      await config.vault.apply(current.user, [], [record]);
      unindex(db, record);
      return json({ ok: true, inboxId });
    }
    const eventId = eventPath.exec(path)?.[1];
    if (eventId) {
      if (method !== "DELETE") return fail("Not found", 404);
      const record = `event:${eventId}`;
      await config.vault.apply(current.user, [], [record]);
      unindex(db, record);
      return json({ ok: true });
    }
    if (method === "GET" && path === "/v1/context/chats") {
      const chats = rows(db, `SELECT substr(id,6) AS id,json_extract(json,'$.title') AS title,json_extract(json,'$.updated') AS updated,
        json_extract(json,'$.pinned') IS 1 AS pinned,json_extract(json,'$.archived') IS 1 AS archived
        FROM records WHERE id LIKE 'chat:%' ORDER BY updated DESC,id`);
      return json({ chats: chats.map((chat) => ({ ...chat, pinned: chat.pinned === 1, archived: chat.archived === 1 })) });
    }
    const id = chatPath.exec(path)?.[1];
    if (!id) return fail("Not found", 404);
    const record = `chat:${id}`;
    const stored = recordOf(db, record);
    if (method === "GET") return isObject(stored) ? json(stored) : fail("No such chat", 404);
    if (method === "DELETE") {
      await config.vault.apply(current.user, [], [record]);
      unindex(db, record);
      return json({ ok: true });
    }
    if (method !== "PUT") return fail("Not found", 404);
    const text = await readText(request, 700_000);
    if (text === null) return fail("Chats are limited to 700 KB", 413);
    const input = parse(text);
    if (!isObject(input) || typeof input.title !== "string" || input.title.length > 200 || typeof input.updated !== "number" ||
        !Number.isFinite(input.updated) || !Array.isArray(input.messages) || input.messages.length > 2000 || !input.messages.every(isObject) ||
        ![input.pinned, input.archived].every((flag) => flag === undefined || typeof flag === "boolean")) {
      return fail("Expected {title, updated, messages: [objects], base, pinned?, archived?}", 400);
    }
    if (isObject(stored) && stored.updated !== input.base) {
      return json({ error: { message: "This chat changed on another device" }, chat: stored }, 409);
    }
    const chat = { title: input.title, updated: input.updated, pinned: input.pinned === true, archived: input.archived === true, messages: input.messages };
    await config.vault.apply(current.user, [{ id: record, data: await seal(current.key, current.uid, record, chat) }], []);
    index(db, record, chat);
    return json({ ok: true });
  };

  const signedIn = async (request: Request, path: string) => {
    const caller = await config.verify(request);
    if (!caller) return fail("Invalid or missing Firebase ID token", 401);
    const email = caller.email;
    if (!email) return fail("Sign in with a verified email address", 403);
    if (!await allowed(email)) return fail("Friday Cloud is invite-only and you're on the list. We'll email you when you're in.", 403);
    const user = hex(caller.uid);
    const route = `${request.method} ${path}`;
    if (path.startsWith("/v1/context/tokens")) return tokenRoutes(request, path, { ...caller, email });
    if (["/v1/context/tool", "/v1/context/task", "/v1/context/preferences", "/v1/context/relay"].includes(path) ||
        path.startsWith("/v1/context/chats") || path.startsWith("/v1/context/events")) return device(request, path, caller);
    if (["POST /v1/context/sync", "GET /v1/context/ids", "GET /v1/context/inbox", "POST /v1/context/inbox/ack"].includes(route) &&
        !keys.has(caller.uid)) {
      return fail("Hand over the memory key first", 409);
    }
    switch (route) {
      case "PUT /v1/context/key": {
        const input = parse(await readText(request, 8192));
        const wrapped = isObject(input) && typeof input.wrapped === "string" ? Buffer.from(input.wrapped, "base64") : null;
        if (!wrapped || wrapped.length !== 384) return fail("Expected {wrapped: base64 RSA-OAEP-3072 ciphertext}", 400);
        let raw: Uint8Array<ArrayBuffer>;
        try {
          raw = await config.key.decrypt(new Uint8Array(wrapped));
        } catch {
          return fail("The vault key did not unwrap with this server's key", 400);
        }
        if (raw.length !== 32) return fail("The vault key must be 32 bytes", 400);
        keys.set(caller.uid, await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]));
        await config.vault.forgetStoredKey(user);
        drop(caller.uid);
        return json({ ok: true });
      }
      case "DELETE /v1/context": {
        await config.vault.wipe(user);
        await config.grants.remove((await config.grants.list(caller.uid)).map((grant) => grant.hash));
        keys.delete(caller.uid);
        drop(caller.uid);
        return json({ ok: true });
      }
      case "POST /v1/context/sync": return sync(request, caller, user);
      case "GET /v1/context/ids":
        return json({ ids: (await config.vault.ids(user))
          .filter((record) => record.deleteAfter === undefined || record.deleteAfter > seconds()).map((record) => record.id) });
      case "GET /v1/context/inbox": return json({ items: await config.vault.inbox(user) });
      case "POST /v1/context/inbox/ack": {
        const input = parse(await readText(request, 65536));
        const ids = isObject(input) ? input.ids : null;
        if (!Array.isArray(ids) || ids.length > 500 || !ids.every((id) => typeof id === "string" && /^inbox:[0-9a-f-]{36}$/.test(id))) {
          return fail("Expected {ids: [inbox ids]}", 400);
        }
        await config.vault.ack(user, ids as string[]);
        return json({ ok: true });
      }
      case "GET /v1/context/audit":
        return json({ events: (await config.vault.events(user, 100)).filter((event) => event.at > seconds() - 30 * day) });
      default: return fail("Not found", 404);
    }
  };

  const loopback = new Set(["localhost", "127.0.0.1", "[::1]"]);
  const blockedSchemes = new Set(["javascript:", "data:", "file:", "vbscript:", "blob:", "about:", "ftp:", "ws:", "wss:"]);
  const validRedirect = (value: string) => {
    const url = URL.parse(value);
    if (!url || url.hash || value.length > 500) return false;
    if (url.protocol === "https:") return true;
    if (url.protocol === "http:") return loopback.has(url.hostname);
    return /^[a-z][a-z0-9+.-]*:$/.test(url.protocol) && !blockedSchemes.has(url.protocol);
  };
  const redirectMatches = (registered: string, given: string) => {
    if (registered === given) return true;
    const a = URL.parse(registered);
    const b = URL.parse(given);
    return a !== null && b !== null && a.protocol === "http:" && b.protocol === "http:" &&
      loopback.has(a.hostname) && a.hostname === b.hostname && a.pathname === b.pathname && a.search === b.search;
  };
  const oauthError = (error: string, description: string, status = 400) =>
    json({ error, error_description: description }, status, { pragma: "no-cache" });

  const register = async (request: Request) => {
    const input = parse(await readText(request, 16384));
    const redirects = isObject(input) ? input.redirect_uris : null;
    if (!Array.isArray(redirects) || redirects.length < 1 || redirects.length > 10 ||
        !redirects.every((uri) => typeof uri === "string" && validRedirect(uri))) {
      return oauthError("invalid_redirect_uri", "Register 1-10 https, loopback http or app-scheme redirect URIs without fragments");
    }
    const name = isObject(input) && typeof input.client_name === "string" && input.client_name.trim()
      ? input.client_name.trim().slice(0, 100) : "MCP client";
    const client: Client = { id: random(16), name, redirects: redirects as string[], created: seconds() };
    await config.clients.add(client);
    return json({ client_id: client.id, client_id_issued_at: client.created, client_name: name, redirect_uris: client.redirects,
      grant_types: ["authorization_code", "refresh_token"], response_types: ["code"], token_endpoint_auth_method: "none" }, 201);
  };

  type Authorization = { client: Client; redirect: string; challenge: string; state: string };
  const checkAuthorization = async (input: Record<string, unknown>): Promise<Authorization | string | Response> => {
    const client = typeof input.client_id === "string" ? await config.clients.get(input.client_id) : null;
    if (!client) return page("Unknown app", "<p class=\"note\">This app is not registered with Friday. Start the connection again from the app.</p>", 400);
    const asked = typeof input.redirect_uri === "string" ? input.redirect_uri : client.redirects.length === 1 ? client.redirects[0]! : "";
    const registered = client.redirects.find((uri) => redirectMatches(uri, asked));
    if (!registered) return page("Unknown redirect", "<p class=\"note\">This app asked to return somewhere it did not register.</p>", 400);
    const state = typeof input.state === "string" ? input.state : "";
    const back = { client, redirect: asked, challenge: "", state };
    if (input.response_type !== undefined && input.response_type !== "code") return backWith(back, "unsupported_response_type");
    if (typeof input.code_challenge !== "string" || !/^[A-Za-z0-9_-]{43}$/.test(input.code_challenge) || input.code_challenge_method !== "S256") {
      return backWith(back, "invalid_request", "PKCE with S256 is required");
    }
    if (input.resource !== undefined && input.resource !== "" && ![base, `${base}/mcp`].includes(String(input.resource).replace(/\/$/, ""))) {
      return backWith(back, "invalid_target");
    }
    return { ...back, challenge: input.code_challenge };
  };
  const redirectTo = (target: Authorization, values: Record<string, string>) => {
    const url = new URL(target.redirect);
    for (const [key, value] of Object.entries(values)) url.searchParams.set(key, value);
    if (target.state) url.searchParams.set("state", target.state);
    url.searchParams.set("iss", base);
    return url.href;
  };
  const backWith = (target: Authorization, error: string, description?: string) =>
    redirectTo(target, description ? { error, error_description: description } : { error });

  const authorizePage = async (url: URL) => {
    const input = Object.fromEntries(url.searchParams);
    const checked = await checkAuthorization(input);
    if (checked instanceof Response) return checked;
    if (typeof checked === "string") return Response.redirect(checked, 302);
    const request = { client_id: checked.client.id, redirect_uri: checked.redirect, code_challenge: checked.challenge,
      code_challenge_method: "S256", state: checked.state, ...(input.resource ? { resource: input.resource } : {}) };
    return consentPage(config.firebase, checked.client.name, request, backWith(checked, "access_denied"),
      (input.scope ?? "").split(" ").includes("friday.write"));
  };

  const approve = async (request: Request) => {
    const caller = await config.verify(request);
    if (!caller) return fail("Sign in again", 401);
    if (!caller.email) return fail("Sign in with a verified email address", 403);
    if (!await allowed(caller.email)) return fail("Friday Cloud is invite-only and you're on the list. We'll email you when you're in.", 403);
    const input = parse(await readText(request, 8192));
    if (!isObject(input) || typeof input.write !== "boolean") return fail("Expected the authorization request", 400);
    const checked = await checkAuthorization(input);
    if (checked instanceof Response || typeof checked === "string") return fail("This authorization request is not valid", 400);
    const code = random();
    await config.grants.put({ hash: hex(code), id: crypto.randomUUID(), uid: caller.uid, email: caller.email, kind: "code",
      name: checked.client.name, tools: [], write: input.write, expires: seconds() + 300, lastUsed: null,
      client: checked.client.id, redirect: checked.redirect, challenge: checked.challenge });
    return json({ redirect: redirectTo(checked, { code }) });
  };

  const issue = async (from: Grant) => {
    const access = `fri_${random()}`;
    const refresh = `fri_${random()}`;
    const shared = { id: from.kind === "code" ? crypto.randomUUID() : from.id, uid: from.uid, email: from.email, name: from.name,
      tools: [], write: from.write, client: from.client, lastUsed: null };
    await config.grants.put({ ...shared, hash: hex(access), kind: "access", expires: seconds() + accessLifetime });
    await config.grants.put({ ...shared, hash: hex(refresh), kind: "refresh", expires: seconds() + refreshLifetime });
    return json({ access_token: access, token_type: "Bearer", expires_in: accessLifetime, refresh_token: refresh,
      scope: from.write ? "friday.read friday.write" : "friday.read" }, 200, { pragma: "no-cache" });
  };

  const token = async (request: Request) => {
    const text = await readText(request, 16384) ?? "";
    const raw = (request.headers.get("content-type") ?? "").includes("application/json") ? parse(text) : Object.fromEntries(new URLSearchParams(text));
    const form = isObject(raw) ? Object.fromEntries(Object.entries(raw).filter(([, value]) => typeof value === "string")) as Record<string, string> : {};
    if (form.grant_type === "authorization_code") {
      const code = await config.grants.take(hex(form.code ?? ""));
      if (!code || code.kind !== "code" || code.expires <= seconds() || code.client !== form.client_id || code.redirect !== form.redirect_uri) {
        return oauthError("invalid_grant", "The code is invalid, used or expired");
      }
      const verifier = form.code_verifier ?? "";
      if (!/^[A-Za-z0-9._~-]{43,128}$/.test(verifier) || b64url(digest(verifier)) !== code.challenge) {
        return oauthError("invalid_grant", "The PKCE verifier does not match");
      }
      return issue(code);
    }
    if (form.grant_type === "refresh_token") {
      const old = await config.grants.take(hex(form.refresh_token ?? ""));
      if (!old || old.kind !== "refresh" || old.expires <= seconds() || old.client !== form.client_id) {
        return oauthError("invalid_grant", "The refresh token is invalid or expired");
      }
      if (!await allowed(old.email)) return oauthError("invalid_grant", "Friday Cloud access for this account has ended");
      return issue(old);
    }
    return oauthError("unsupported_grant_type", "Use authorization_code or refresh_token");
  };

  const resourceMetadata = { resource: base, authorization_servers: [base], bearer_methods_supported: ["header"],
    scopes_supported: ["friday.read", "friday.write"], resource_name: "Friday" };
  const serverMetadata = {
    issuer: base, authorization_endpoint: `${base}/oauth/authorize`, token_endpoint: `${base}/oauth/token`,
    registration_endpoint: `${base}/oauth/register`, response_types_supported: ["code"],
    grant_types_supported: ["authorization_code", "refresh_token"], code_challenge_methods_supported: ["S256"],
    token_endpoint_auth_methods_supported: ["none"], scopes_supported: ["friday.read", "friday.write"],
    authorization_response_iss_parameter_supported: true,
  };
  const open = new Set(["/.well-known/oauth-protected-resource", "/.well-known/oauth-protected-resource/mcp",
    "/.well-known/oauth-authorization-server", "/oauth/register", "/oauth/token", "/mcp"]);

  const route = async (request: Request) => {
    const url = new URL(request.url);
    const path = url.pathname;
    const method = request.method;
    if (method === "OPTIONS" && open.has(path)) return cors(new Response(null, { status: 204 }));
    if (method === "GET" && path === "/health") return json({ ok: true });
    if (method === "GET" && path === "/source") return Response.redirect("https://github.com/kristianvast/friday", 302);
    if (method === "GET" && path.startsWith("/.well-known/oauth-protected-resource")) {
      return open.has(path) ? cors(json(resourceMetadata)) : fail("Not found", 404);
    }
    if (method === "GET" && path === "/.well-known/oauth-authorization-server") return cors(json(serverMetadata));
    if (method === "POST" && path === "/oauth/register") return cors(await register(request));
    if (method === "GET" && path === "/oauth/authorize") return authorizePage(url);
    if (method === "POST" && path === "/oauth/authorize") return approve(request);
    if (method === "POST" && path === "/oauth/token") return cors(await token(request));
    if (path === "/mcp") return cors(method === "POST" ? await agent(request) : json({ error: "Use POST" }, 405, { allow: "POST" }));
    if (method === "GET" && path === "/v1/attest") return attest(url);
    if (path.startsWith("/v1/context/files/")) return fileRoutes(request, path);
    if (path === "/v1/context" || path.startsWith("/v1/context/")) return signedIn(request, path);
    return fail("Not found", 404);
  };

  return {
    sweep,
    async fetch(request: Request) {
      try {
        return await route(request);
      } catch (error) {
        console.error(`context: ${error instanceof Error ? error.message : String(error)}`);
        return fail("Friday's cloud context is unavailable right now", 503);
      }
    },
  };
}

if (import.meta.main) {
  const env = process.env;
  const owners = new Set((env.OWNER_EMAILS ?? "").split(/[,;]/).map((email) => email.trim().toLowerCase()).filter(Boolean));
  const limits = { idleTimeout: 120, maxRequestBodySize: fileLimit + 1024 * 1024 };
  const firebase = { projectId: env.FIREBASE_PROJECT_ID ?? "", apiKey: env.FIREBASE_API_KEY ?? "", authDomain: env.FIREBASE_AUTH_DOMAIN ?? "friday.vastveit.dev" };
  if (env.CONTEXT_LOCAL === "1") {
    const hostname = env.HOST ?? "127.0.0.1";
    const port = Number(env.PORT ?? 8787);
    const attestor = await localAttestor(env.CONTEXT_DIGEST ?? `sha256:${"0".repeat(64)}`);
    const approved = Object.assign(new MemoryInvites(), { lookup: async () => ({ approved: true, joined: true }) });
    const service = contextService({
      base: env.CONTEXT_BASE ?? `http://${hostname}:${port}`,
      firebase, verify: testVerifier, invites: approved, owners,
      vault: new MemoryVault(), grants: new MemoryGrants(), clients: new MemoryClients(),
      key: await boxKey(), attest: attestor.attest, tls: () => b64url(digest(new Uint8Array())),
    });
    const server = Bun.serve({ hostname, port, ...limits,
      fetch: (request) => new URL(request.url).pathname === "/test/jwks" ? Response.json(attestor.jwks) : service.fetch(request) });
    setInterval(service.sweep, 60_000);
    console.log(`Friday context (local) listening on ${server.port}`);
  } else if (env.CONTEXT_HOST) {
    const host = env.CONTEXT_HOST;
    const project = env.FIRESTORE_PROJECT_ID ?? firebase.projectId;
    if (!firebase.projectId || !project) throw new Error("Set FIREBASE_PROJECT_ID");
    const tls = { hash: "" };
    const service = contextService({
      base: `https://${host}`,
      firebase, verify: firebaseVerifier(firebase.projectId, new URL(googleJWKS)), invites: new FirestoreInvites(project), owners,
      vault: new FirestoreVault(project), grants: new FirestoreGrants(project), clients: new FirestoreClients(project),
      key: await boxKey(), attest: launcherToken, tls: () => tls.hash,
    });
    await serveSealed(host, { fetch: service.fetch }, tls, limits, { directory: env.ACME_DIRECTORY, email: env.ACME_EMAIL });
    setInterval(service.sweep, 60_000);
    console.log(`Friday context listening on ${host}`);
  } else {
    throw new Error("Set CONTEXT_HOST, or CONTEXT_LOCAL=1 for a local run");
  }
}

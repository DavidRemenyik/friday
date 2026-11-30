import { Database } from "bun:sqlite";
import type { Server } from "bun";
import { X509Certificate } from "node:crypto";
import { calculateJwkThumbprint, decodeJwt, exportJWK, FlattenedSign, generateKeyPair, SignJWT } from "jose";
import { firebaseVerifier, googleJWKS } from "./index";
import type { Caller } from "./index";
import { FirestoreInvites, googleHeaders, MemoryInvites } from "./quota";
import type { Invites } from "./quota";
import { eyes, font } from "./signin";
import type { FirebaseConfig } from "./signin";

export const attestationIssuer = "https://confidentialcomputing.googleapis.com";
const wire = {
  current: "2026-07-28",
  legacy: ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05", "2024-10-07"],
  prefix: "io.modelcontextprotocol/",
  identity: { name: "friday", version: "1.0.0" },
};
const day = 86_400;
const idle = 30 * 60_000;
const syncLimit = 4 * 1024 * 1024;
const accessLifetime = 3600;
const refreshLifetime = 30 * day;

export type Stored = { readonly id: string; readonly data: string; readonly deleteAfter?: number };
export type Sealed = { readonly id: string; readonly data: string };
export type AuditEvent = { readonly at: number; readonly client: string; readonly tool: string };

export interface Vault {
  key(user: string): Promise<string | null>;
  setKey(user: string, wrapped: string): Promise<void>;
  records(user: string): Promise<Stored[]>;
  ids(user: string): Promise<{ id: string; deleteAfter?: number }[]>;
  apply(user: string, upserts: readonly Stored[], deletes: readonly string[]): Promise<void>;
  inbox(user: string): Promise<Sealed[]>;
  deliver(user: string, item: Sealed, at: number): Promise<void>;
  ack(user: string, ids: readonly string[]): Promise<void>;
  audit(user: string, event: AuditEvent): Promise<void>;
  events(user: string, limit: number): Promise<AuditEvent[]>;
  wipe(user: string): Promise<void>;
}

export type Grant = {
  readonly hash: string;
  readonly id: string;
  readonly uid: string;
  readonly email: string;
  readonly kind: "token" | "access" | "refresh" | "code";
  readonly name: string;
  readonly tools: readonly string[];
  readonly write: boolean;
  readonly expires: number;
  readonly lastUsed: number | null;
  readonly client?: string;
  readonly redirect?: string;
  readonly challenge?: string;
};

export interface Grants {
  put(grant: Grant): Promise<void>;
  get(hash: string): Promise<Grant | null>;
  take(hash: string): Promise<Grant | null>;
  list(uid: string): Promise<Grant[]>;
  remove(hashes: readonly string[]): Promise<void>;
  touch(hash: string, at: number): Promise<void>;
}

export type Client = { readonly id: string; readonly name: string; readonly redirects: readonly string[]; readonly created: number };

export interface Clients {
  add(client: Client): Promise<void>;
  get(id: string): Promise<Client | null>;
}

export type KMS = {
  publicKey(): Promise<string>;
  decrypt(ciphertext: Uint8Array<ArrayBuffer>): Promise<Uint8Array<ArrayBuffer>>;
};

export type ContextConfig = {
  readonly base: string;
  readonly firebase: FirebaseConfig;
  readonly verify: (request: Request) => Promise<Caller | null>;
  readonly invites: Invites;
  readonly owners: ReadonlySet<string>;
  readonly vault: Vault;
  readonly grants: Grants;
  readonly clients: Clients;
  readonly kms: KMS;
  readonly attest: (audience: string, nonces: readonly string[]) => Promise<string>;
  readonly tls: () => string;
  readonly now?: () => number;
};

class ContextError extends Error {}

const encoder = new TextEncoder();
const b64url = (bytes: Uint8Array | ArrayBuffer) => Buffer.from(bytes instanceof ArrayBuffer ? new Uint8Array(bytes) : bytes).toString("base64url");
const digest = (data: string | Uint8Array) => new Uint8Array(new Bun.CryptoHasher("sha256").update(data).digest());
const hex = (data: string) => new Bun.CryptoHasher("sha256").update(data).digest("hex");
const random = (size = 32) => b64url(crypto.getRandomValues(new Uint8Array(size)));
const pemBytes = (pem: string) => new Uint8Array(Buffer.from(pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64"));
const toPEM = (label: string, der: ArrayBuffer | Uint8Array) =>
  `-----BEGIN ${label}-----\n${Buffer.from(der instanceof ArrayBuffer ? new Uint8Array(der) : der).toString("base64").replace(/(.{64})/g, "$1\n").trimEnd()}\n-----END ${label}-----\n`;
const encodeId = (id: string) => Buffer.from(id).toString("base64url");
const decodeId = (name: string) => Buffer.from(name.split("/").at(-1) ?? "", "base64url").toString();
function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
const parse = (text: string | null): unknown => {
  if (text === null) return undefined;
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
};
const readText = async (request: Request, limit: number) => {
  if (Number(request.headers.get("content-length") ?? 0) > limit) return null;
  const text = await request.text();
  return text.length > limit ? null : text;
};
const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  Response.json(body, { status, headers: { "cache-control": "no-store", ...headers } });
const fail = (message: string, status: number) => json({ error: { message } }, status);
const cors = (response: Response) => {
  response.headers.set("access-control-allow-origin", "*");
  response.headers.set("access-control-allow-methods", "GET, POST, OPTIONS");
  response.headers.set("access-control-allow-headers", "authorization, content-type, mcp-protocol-version");
  response.headers.set("access-control-max-age", "86400");
  return response;
};
const escapeHTML = (text: string) => text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

export const testVerifier = async (request: Request): Promise<Caller | null> => {
  const match = /^Bearer test:([^:\s]{1,128}):(\S+@\S+)$/i.exec(request.headers.get("authorization") ?? "");
  return match ? { uid: match[1]!, email: match[2]!.toLowerCase() } : null;
};

type Tool = { readonly name: string; readonly description: string; readonly fields?: Readonly<Record<string, string>>; readonly required?: readonly string[] };

export const tools: readonly Tool[] = [
  { name: "friday_core_memory", description: "Read Friday's short standing core notes about the user (memory/core.md)." },
  { name: "friday_recall",
    description: "Search Friday's Markdown memory (facts, preferences, procedures, people), daily summaries, and screen activity. Open snapshot ids with friday_snapshots before quoting.",
    fields: {
      query: "Terms to look up, empty or '*' for recent notes, or minutes for scope=recent",
      scope: "all, memory, activity, recent, or summary",
      days: "Days back for activity search, default 30",
    },
    required: [] },
  { name: "friday_remember",
    description: "Save a durable note to Friday's Markdown memory, or kind 'core' to add a standing core note.",
    fields: {
      text: "One self-contained note",
      kind: "fact, preference, procedure, person, or core; defaults to fact",
      title: "Optional short title",
    },
    required: ["text"] },
  { name: "friday_today", description: "Read Friday's current Today list, including done items." },
  { name: "friday_snapshots",
    description: "Read the full captured text of activity snapshots by comma-separated id.",
    fields: { ids: "Comma-separated snapshot ids from friday_recall" },
    required: ["ids"] },
  { name: "friday_chronicle",
    description: "Read Friday's daily summaries of what the user did in a period.",
    fields: { period: "today, yesterday, this week, last week, this month, last month, or YYYY-MM-DD" },
    required: ["period"] },
];
const toolNames = new Set(tools.map((tool) => tool.name));
const toolSchema = (tool: Tool) => ({
  name: tool.name,
  description: tool.description,
  inputSchema: {
    type: "object",
    properties: Object.fromEntries(Object.entries(tool.fields ?? {}).map(([key, description]) => [key, { type: "string", description }])),
    required: tool.required ?? [],
    additionalProperties: false,
  },
});
const validArguments = (tool: Tool, args: unknown): args is Record<string, string> =>
  isObject(args) && Object.entries(args).every(([key, value]) => tool.fields?.[key] !== undefined && typeof value === "string") &&
  (tool.required ?? []).every((key) => typeof args[key] === "string" && (args[key] as string).trim() !== "");

type Cell = string | number | null;
type Row = Record<string, unknown>;
type Session = { readonly key: CryptoKey; readonly db: Database; readonly uid: string; readonly user: string };

const indexed = {
  note: { table: "notes", columns: ["id", "kind", "title", "text", "updated"], text: ["title", "text"] },
  snapshot: { table: "snapshots", columns: ["id", "app", "title", "url", "focused_role", "focused_name", "captured_at", "last_seen_at", "content"],
    text: ["app", "title", "url", "content"] },
  chronicle: { table: "chronicle", columns: ["level", "period_key", "summary_text"], text: ["summary_text"] },
} as const;
type Kind = keyof typeof indexed;
const kindOf = (id: string) => {
  const prefix = id.slice(0, id.indexOf(":"));
  return prefix in indexed ? indexed[prefix as Kind] : null;
};

function createIndex() {
  const db = new Database(":memory:");
  db.run("CREATE TABLE records(id TEXT PRIMARY KEY, json TEXT NOT NULL, delete_after REAL)");
  for (const kind of Object.values(indexed)) {
    db.run(`CREATE TABLE ${kind.table}(n INTEGER PRIMARY KEY, rid TEXT UNIQUE, ${kind.columns.join(",")})`);
    db.run(`CREATE VIRTUAL TABLE ${kind.table}_fts USING fts5(${kind.text.join(",")})`);
  }
  return db;
}

function unindex(db: Database, id: string) {
  db.query("DELETE FROM records WHERE id=?").run(id);
  const kind = kindOf(id);
  const row = kind && db.query(`SELECT n FROM ${kind.table} WHERE rid=?`).get(id) as { n: number } | null;
  if (!kind || !row) return;
  db.query(`DELETE FROM ${kind.table} WHERE n=?`).run(row.n);
  db.query(`DELETE FROM ${kind.table}_fts WHERE rowid=?`).run(row.n);
}

function index(db: Database, id: string, value: unknown, deleteAfter?: number) {
  unindex(db, id);
  db.query("INSERT INTO records VALUES(?,?,?)").run(id, JSON.stringify(value), deleteAfter ?? null);
  const kind = kindOf(id);
  if (!kind || !isObject(value)) return;
  const cell = (field: unknown): Cell => field === undefined || field === null ? null
    : typeof field === "object" ? JSON.stringify(field) : typeof field === "boolean" ? Number(field)
    : typeof field === "number" || typeof field === "string" ? field : String(field);
  const marks = (count: number) => Array(count).fill("?").join(",");
  const { lastInsertRowid } = db.query(`INSERT INTO ${kind.table}(rid,${kind.columns.join(",")}) VALUES(?,${marks(kind.columns.length)})`)
    .run(id, ...kind.columns.map((column) => cell(value[column])));
  db.query(`INSERT INTO ${kind.table}_fts(rowid,${kind.text.join(",")}) VALUES(?,${marks(kind.text.length)})`)
    .run(Number(lastInsertRowid), ...kind.text.map((column) => String(cell(value[column]) ?? "")));
}

const recordOf = (db: Database, id: string): unknown => {
  const row = db.query("SELECT json FROM records WHERE id=?").get(id) as { json: string } | null;
  return row ? JSON.parse(row.json) : null;
};
const rows = (db: Database, sql: string, ...params: Cell[]) => db.query(sql).all(...params) as Row[];
const textOf = (value: unknown) => isObject(value) && typeof value.text === "string" ? value.text : "";
const words = (text: string) => text.split(/[^\p{L}\p{N}]+/u).filter(Boolean);
const clip = (word: string, size: number) => [...word].slice(0, size).join("");
const whole = (value?: string) => {
  const text = value?.trim() ?? "";
  return /^[+-]?\d+$/.test(text) ? Number(text) : undefined;
};
const clamp = (value: number | undefined, low: number, high: number, fallback: number) => Math.min(high, Math.max(low, value ?? fallback));

type Calendar = { readonly zone: string; readonly first: number };
const formatters = new Map<string, Intl.DateTimeFormat>();
const wall = (ms: number, zone: string) => {
  let format = formatters.get(zone);
  if (!format) {
    format = new Intl.DateTimeFormat("en-US", { timeZone: zone, hourCycle: "h23", year: "numeric", month: "numeric",
      day: "numeric", hour: "numeric", minute: "numeric", second: "numeric" });
    formatters.set(zone, format);
  }
  const parts = Object.fromEntries(format.formatToParts(ms).map((part) => [part.type, Number(part.value)]));
  return { y: parts.year!, m: parts.month!, d: parts.day!, h: parts.hour!, mi: parts.minute!, s: parts.second! };
};
const offset = (ms: number, zone: string) => {
  const p = wall(ms, zone);
  return Date.UTC(p.y, p.m - 1, p.d, p.h, p.mi, p.s) - Math.floor(ms / 1000) * 1000;
};
const midnight = (y: number, m: number, d: number, zone: string) => {
  const guess = Date.UTC(y, m - 1, d);
  return (guess - offset(guess - offset(guess, zone), zone)) / 1000;
};
const calendarOf = (meta: unknown): Calendar => {
  let zone = isObject(meta) && typeof meta.timeZone === "string" ? meta.timeZone : "UTC";
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: zone });
  } catch {
    zone = "UTC";
  }
  const weekStart = isObject(meta) && Number.isInteger(meta.weekStart) && Number(meta.weekStart) >= 1 && Number(meta.weekStart) <= 7
    ? Number(meta.weekStart) : 2;
  return { zone, first: weekStart - 1 };
};

export function periodRange(name: string, ms: number, calendar: Calendar) {
  const { y, m, d } = wall(ms, calendar.zone);
  const at = (yy: number, mm: number, dd: number) => midnight(yy, mm, dd, calendar.zone);
  const days = (from: number, length: number, level: string) => ({ start: at(y, m, d + from), end: at(y, m, d + from + length), level });
  const back = (new Date(Date.UTC(y, m - 1, d)).getUTCDay() - calendar.first + 7) % 7;
  switch (name) {
    case "today": return days(0, 1, "day");
    case "yesterday": return days(-1, 1, "day");
    case "this week": return days(-back, 7, "week");
    case "last week": return days(-back - 7, 7, "week");
    case "this month": return { start: at(y, m, 1), end: at(y, m + 1, 1), level: "month" };
    case "last month": return { start: at(y, m - 1, 1), end: at(y, m, 1), level: "month" };
    default: {
      const date = /^(\d{4})-(\d{2})-(\d{2})$/.exec(name);
      if (!date) return null;
      const [yy, mm, dd] = [Number(date[1]), Number(date[2]), Number(date[3])];
      if (new Date(Date.UTC(yy, mm - 1, dd)).toISOString().slice(0, 10) !== name) return null;
      return { start: at(yy, mm, dd), end: at(yy, mm, dd + 1), level: "day" };
    }
  }
}

async function seal(key: CryptoKey, uid: string, id: string, value: unknown) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: encoder.encode(`${uid}|${id}`) },
    key, encoder.encode(JSON.stringify(value)));
  return Buffer.concat([iv, new Uint8Array(sealed)]).toString("base64");
}

async function unseal(key: CryptoKey, uid: string, id: string, data: string): Promise<unknown> {
  const bytes = Buffer.from(data, "base64");
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: bytes.subarray(0, 12), additionalData: encoder.encode(`${uid}|${id}`) },
    key, bytes.subarray(12));
  return JSON.parse(new TextDecoder().decode(plain));
}

const recordShape = /^(meta|core|today|preferences|(note|snapshot|chronicle|chat|event):[^\x00-\x1f]{1,200})$/;
const chatPath = /^\/v1\/context\/chats\/([0-9a-f-]{36})$/;
const eventIdShape = /^[A-Za-z0-9._:-]{1,128}$/;
const eventPath = /^\/v1\/context\/events\/([A-Za-z0-9._:-]{1,128})$/;
const eventReplyPath = /^\/v1\/context\/events\/([A-Za-z0-9._:-]{1,128})\/reply$/;
type AgentAnswer = { readonly selected: readonly string[]; readonly text?: string };
function validAnswers(value: unknown): value is Record<string, AgentAnswer> {
  if (!isObject(value)) return false;
  for (const entry of Object.values(value)) {
    if (!isObject(entry) || !Array.isArray(entry.selected) ||
        !entry.selected.every((item) => typeof item === "string") ||
        (entry.text !== undefined && typeof entry.text !== "string")) return false;
  }
  return true;
}
const faceAvatars = new Set(["classic", "glow", "sparkle", "pixel", "beads"]);
const faceColors = new Set(["white", "mint", "sky", "lavender", "pink", "amber"]);
const faceMoods = new Set(["happy", "playful", "calm", "sassy"]);

export function contextService(config: ContextConfig) {
  const now = config.now ?? Date.now;
  const seconds = () => Math.floor(now() / 1000);
  const base = config.base.replace(/\/$/, "");
  const metadataURL = `${base}/.well-known/oauth-protected-resource`;
  const sessions = new Map<string, { ready: Promise<Session>; used: number }>();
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
    const wrapped = await config.vault.key(user);
    if (!wrapped) throw new ContextError("Friday on the Mac has not uploaded its vault key yet.");
    const raw = await config.kms.decrypt(Buffer.from(wrapped, "base64"));
    const key = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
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

  const sweep = () => {
    for (const [uid, entry] of sessions) {
      if (now() - entry.used <= idle) continue;
      sessions.delete(uid);
      entry.ready.then((session) => session.db.close(), () => {});
    }
  };
  const drop = (uid: string) => {
    const entry = sessions.get(uid);
    sessions.delete(uid);
    entry?.ready.then((session) => session.db.close(), () => {});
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
    const searchNotes = (query: string, limit: number) => {
      if (!query || query === "*") {
        return rows(db, "SELECT id,kind,title,text,updated FROM notes ORDER BY updated DESC,n DESC LIMIT ?", limit);
      }
      const terms = words(query.toLowerCase()).filter((word) => [...word].length > 1).map((word) => `"${clip(word, 60)}"*`);
      if (!terms.length) return [];
      return rows(db, `SELECT n.id,n.kind,n.title,n.text,n.updated FROM notes_fts JOIN notes n ON n.n=notes_fts.rowid
        WHERE notes_fts MATCH ? ORDER BY bm25(notes_fts,3,1) LIMIT ?`, terms.join(" OR "), limit);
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
        const kind = args.kind?.trim() || "fact";
        const title = args.title?.trim() || "";
        const id = `inbox:${crypto.randomUUID()}`;
        const at = seconds();
        await config.vault.deliver(current.user,
          { id, data: await seal(current.key, current.uid, id, { tool: name, kind, title, text: args.text ?? "", client: grant.name, at }) }, at);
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
  const agent = async (request: Request) => {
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
    return mcp(request, grant);
  };

  const attest = async (url: URL) => {
    const nonce = url.searchParams.get("nonce") ?? "";
    if (!/^[A-Za-z0-9_-]{43}$/.test(nonce) || Buffer.from(nonce, "base64url").length !== 32) {
      return fail("Expected nonce: base64url of 32 random bytes", 400);
    }
    const publicKey = await config.kms.publicKey();
    const token = await config.attest(base, [nonce, b64url(digest(pemBytes(publicKey))), config.tls()]);
    const claims = decodeJwt(token) as { submods?: { container?: { image_digest?: string } } };
    return json({ token, publicKey, imageDigest: claims.submods?.container?.image_digest ?? "" });
  };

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
      const valid = isObject(item) && typeof item.id === "string" && recordShape.test(item.id) &&
        typeof item.data === "string" && item.data.length <= 1_000_000 && Buffer.from(item.data, "base64").length >= 28 &&
        (item.deleteAfter === undefined || (typeof item.deleteAfter === "number" && Number.isFinite(item.deleteAfter) && item.deleteAfter > 0));
      if (!valid) return fail("Each upsert needs a record id, sealed base64 data and an optional deleteAfter", 400);
      records.push(item.deleteAfter === undefined ? { id: item.id as string, data: item.data as string }
        : { id: item.id as string, data: item.data as string, deleteAfter: item.deleteAfter as number });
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
      const used = (id: string) => grants.filter((grant) => grant.id === id && grant.lastUsed !== null)
        .reduce<number | null>((last, grant) => Math.max(last ?? 0, grant.lastUsed!), null);
      return json({ tokens: grants.filter((grant) => (grant.kind === "token" || grant.kind === "refresh") && grant.expires > seconds())
        .map((grant) => ({ id: grant.id, name: grant.name, kind: grant.kind === "token" ? "token" : "oauth", tools: grant.tools,
          write: grant.write, expires: grant.expires, lastUsed: used(grant.id) })) });
    }
    const id = /^\/v1\/context\/tokens\/([^/]+)$/.exec(path)?.[1];
    if (request.method !== "DELETE" || !id) return fail("Not found", 404);
    const matches = grants.filter((grant) => grant.id === decodeURIComponent(id));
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
        const inboxId = `inbox:${crypto.randomUUID()}`;
        const at = seconds();
        await config.vault.deliver(current.user, {
          id: inboxId,
          data: await seal(current.key, current.uid, inboxId, {
            tool: "agent_reply", eventId, mode: "direct", answers, text, sessionId, at,
          }),
        }, at);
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
      const id = `inbox:${crypto.randomUUID()}`;
      const at = seconds();
      await config.vault.deliver(current.user, { id, data: await seal(current.key, current.uid, id, { tool: "friday_task", text, at }) }, at);
      return json({ ok: true });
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
      const inboxId = `inbox:${crypto.randomUUID()}`;
      const at = seconds();
      await config.vault.deliver(current.user, {
        id: inboxId,
        data: await seal(current.key, current.uid, inboxId, {
          tool: "agent_reply", eventId: replyId, mode, answers, text, at,
        }),
      }, at);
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
    if (["/v1/context/tool", "/v1/context/task", "/v1/context/preferences"].includes(path) ||
        path.startsWith("/v1/context/chats") || path.startsWith("/v1/context/events")) return device(request, path, caller);
    if (["POST /v1/context/sync", "GET /v1/context/ids", "GET /v1/context/inbox", "POST /v1/context/inbox/ack"].includes(route) &&
        !await config.vault.key(user)) {
      return fail("Upload the vault key first", 409);
    }
    switch (route) {
      case "PUT /v1/context/key": {
        const input = parse(await readText(request, 8192));
        const wrapped = isObject(input) && typeof input.wrapped === "string" ? Buffer.from(input.wrapped, "base64") : null;
        if (!wrapped || wrapped.length !== 384) return fail("Expected {wrapped: base64 RSA-OAEP-3072 ciphertext}", 400);
        let raw: Uint8Array;
        try {
          raw = await config.kms.decrypt(wrapped);
        } catch {
          return fail("The vault key did not unwrap with the service key", 400);
        }
        if (raw.length !== 32) return fail("The vault key must be 32 bytes", 400);
        await config.vault.setKey(user, wrapped.toString("base64"));
        drop(caller.uid);
        return json({ ok: true });
      }
      case "DELETE /v1/context": {
        await config.vault.wipe(user);
        await config.grants.remove((await config.grants.list(caller.uid)).map((grant) => grant.hash));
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

  const validRedirect = (value: string) => {
    let url: URL;
    try {
      url = new URL(value);
    } catch {
      return false;
    }
    if (url.hash || value.length > 500) return false;
    if (url.protocol === "https:") return true;
    if (url.protocol === "http:") return ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    return /^[a-z][a-z0-9+.-]*:$/.test(url.protocol) &&
      !["javascript:", "data:", "file:", "vbscript:", "blob:", "about:", "ftp:", "ws:", "wss:"].includes(url.protocol);
  };
  const redirectMatches = (registered: string, given: string) => {
    if (registered === given) return true;
    try {
      const [a, b] = [new URL(registered), new URL(given)];
      return a.protocol === "http:" && b.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(a.hostname) &&
        a.hostname === b.hostname && a.pathname === b.pathname && a.search === b.search;
    } catch {
      return false;
    }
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
    if (method === "GET" && path === "/v1/context/attest") return attest(url);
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

const styles = `@font-face { font-family: "Doto"; src: url("${font}") format("woff2"); font-weight: 100 900; font-display: swap; }
:root { --bg: #050505; --ink: #fff; --dim: rgb(255 255 255 / .6); --line: rgb(255 255 255 / .5); --glow: 0 0 .375rem rgb(230 230 230 / .7); color-scheme: dark; }
*, *::before, *::after { box-sizing: border-box; }
html { font-size: clamp(15px, 1.2037vw, 24px); background: var(--bg); }
body { margin: 0; min-height: 100dvh; display: grid; place-items: center; padding: 2rem 1.2rem; background: var(--bg); color: var(--ink); font: 400 1rem/1.5 "Doto", ui-monospace, SFMono-Regular, Menlo, monospace; text-transform: uppercase; -webkit-font-smoothing: antialiased; }
h1, p { margin: 0; }
button { font: inherit; color: inherit; text-transform: inherit; background: none; border: 0; padding: 0; cursor: pointer; }
:focus-visible { outline: 1px solid var(--ink); outline-offset: .25rem; }
[hidden] { display: none !important; }
main { width: min(29.4rem, 100%); display: grid; justify-items: center; gap: 2.2rem; }
.mark { width: 2.4rem; color: #e6e6e6; filter: drop-shadow(0 0 .3rem rgb(230 230 230 / .6)); }
h1 { font-size: 2.15rem; font-weight: 900; line-height: 1.1; text-align: center; text-shadow: var(--glow); }
.card { width: 100%; display: grid; gap: 1.6rem; padding: 3rem 2.8rem 2.6rem; border: 1px solid var(--line); border-radius: 3.2rem / 2.6rem; }
.note { font-size: .75rem; font-weight: 700; line-height: 1.2; color: var(--dim); text-align: center; }
.note b { color: var(--ink); text-transform: none; }
.primary { display: flex; justify-content: center; align-items: center; gap: .6rem; width: 100%; min-height: 2.2rem; padding: .5rem .8rem; background: var(--ink); color: #000; border-radius: .3rem; font-size: .875rem; font-weight: 900; line-height: 1; }
.primary::before { content: ">"; }
.primary::after { content: "<"; }
.primary:disabled { background: #8a8a8a; cursor: default; }
.ghost { justify-self: center; min-height: 2.2rem; font-size: .875rem; font-weight: 700; }
.ghost::before { content: "> "; color: rgb(255 255 255 / .5); }
fieldset { display: grid; gap: .6rem; margin: 0; padding: 0; border: 0; font-size: .75rem; font-weight: 700; }
label { display: flex; gap: .6rem; align-items: center; cursor: pointer; }
input { accent-color: #fff; }
@media (hover: hover) { .primary:not(:disabled):hover { box-shadow: var(--glow); } .ghost:hover { text-shadow: var(--glow); } }
@media (max-width: 40rem) { .card { padding: 2.6rem 1.4rem 2.4rem; border-radius: 2.4rem; } .primary, .ghost { min-height: 2.95rem; } .note, fieldset { font-size: .87rem; } }`;

function page(title: string, body: string, status = 200, script = "", nonce = crypto.randomUUID()) {
  return new Response(`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHTML(title)}</title>
<style nonce="${nonce}">${styles}</style>
</head>
<body>
<main>
<span class="mark">${eyes}</span>
<h1>${escapeHTML(title)}</h1>
<section class="card">${body}</section>
</main>
${script ? `<script nonce="${nonce}" type="module">${script}</script>` : ""}
</body>
</html>`, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "cross-origin-opener-policy": "same-origin-allow-popups",
      "x-content-type-options": "nosniff",
      "content-security-policy": `base-uri 'none'; frame-ancestors 'none'; object-src 'none'; form-action 'none'; script-src 'nonce-${nonce}' https://www.gstatic.com https://apis.google.com https://www.google.com https://www.recaptcha.net; style-src 'nonce-${nonce}'`,
    },
  });
}

function consentPage(firebase: FirebaseConfig, client: string, request: Record<string, string>, deny: string, write: boolean) {
  const data = JSON.stringify({ config: firebase, request, deny }).replaceAll("<", "\\u003c");
  return page("Connect to Friday", `
<p class="note"><b>${escapeHTML(client)}</b> wants to use your Friday context.</p>
<p id="status" class="note" role="status">Waking up…</p>
<button type="button" id="google" class="primary" disabled>Continue with Google</button>
<fieldset id="choice" hidden>
<label><input type="radio" name="access" value="read"${write ? "" : " checked"}> Read only</label>
<label><input type="radio" name="access" value="write"${write ? " checked" : ""}> Read and save memories</label>
</fieldset>
<button type="button" id="allow" class="primary" hidden>Allow</button>
<button type="button" id="deny" class="ghost">Deny</button>`, 200, `
const { config, request, deny } = ${data};
const $ = (selector) => document.querySelector(selector);
const [status, google, choice, allow, refuse] = ["#status", "#google", "#choice", "#allow", "#deny"].map($);
refuse.onclick = () => location.assign(deny);
const begin = async () => {
  const { initializeApp } = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-app.js");
  const sdk = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-auth.js");
  const auth = sdk.getAuth(initializeApp(config));
  await sdk.setPersistence(auth, sdk.browserLocalPersistence);
  await auth.authStateReady();
  const ready = (user) => {
    status.textContent = "Signed in as " + (user.email ?? "you") + ".";
    google.hidden = true;
    choice.hidden = allow.hidden = false;
    allow.onclick = async () => {
      allow.disabled = true;
      try {
        const reply = await fetch("/oauth/authorize", {
          method: "POST",
          headers: { authorization: "Bearer " + await user.getIdToken(), "content-type": "application/json" },
          body: JSON.stringify({ ...request, write: $("input[name=access]:checked").value === "write" }),
          signal: AbortSignal.timeout(15000),
        });
        const body = await reply.json().catch(() => ({}));
        if (!reply.ok) throw new Error(body.error?.message ?? "");
        location.assign(body.redirect);
      } catch (error) {
        status.textContent = error.message || "Couldn’t connect. Try again.";
        allow.disabled = false;
      }
    };
  };
  if (auth.currentUser) return ready(auth.currentUser);
  status.textContent = "Sign in with the account you use in Friday.";
  google.disabled = false;
  google.onclick = async () => {
    google.disabled = true;
    try {
      ready((await sdk.signInWithPopup(auth, new sdk.GoogleAuthProvider())).user);
    } catch {
      status.textContent = "Google sign-in didn’t finish. Try again.";
      google.disabled = false;
    }
  };
};
begin().catch(() => { status.textContent = "Couldn’t load Friday sign-in. Reload to try again."; });`);
}

export class MemoryVault implements Vault {
  private readonly spaces = new Map<string, { key: string | null; records: Map<string, Stored>; inbox: Map<string, string>; audit: AuditEvent[] }>();

  private space(user: string) {
    let space = this.spaces.get(user);
    if (!space) {
      space = { key: null, records: new Map(), inbox: new Map(), audit: [] };
      this.spaces.set(user, space);
    }
    return space;
  }

  dump() {
    return JSON.stringify([...this.spaces].map(([user, space]) => ({ user, key: space.key, records: [...space.records.values()],
      inbox: [...space.inbox], audit: space.audit })));
  }

  raw(user: string) {
    return JSON.stringify([...(this.spaces.get(user)?.records.values() ?? [])]);
  }

  async key(user: string) { return this.spaces.get(user)?.key ?? null; }
  async setKey(user: string, wrapped: string) { this.space(user).key = wrapped; }
  async records(user: string) { return [...this.space(user).records.values()]; }
  async ids(user: string) {
    return [...this.space(user).records.values()].map(({ id, deleteAfter }) => deleteAfter === undefined ? { id } : { id, deleteAfter });
  }
  async apply(user: string, upserts: readonly Stored[], deletes: readonly string[]) {
    const records = this.space(user).records;
    for (const record of upserts) records.set(record.id, record);
    for (const id of deletes) records.delete(id);
  }
  async inbox(user: string) { return [...this.space(user).inbox].map(([id, data]) => ({ id, data })); }
  async deliver(user: string, item: Sealed) { this.space(user).inbox.set(item.id, item.data); }
  async ack(user: string, ids: readonly string[]) { for (const id of ids) this.space(user).inbox.delete(id); }
  async audit(user: string, event: AuditEvent) { this.space(user).audit.push(event); }
  async events(user: string, limit: number) { return [...this.space(user).audit].sort((a, b) => b.at - a.at).slice(0, limit); }
  async wipe(user: string) { this.spaces.delete(user); }
}

export class MemoryGrants implements Grants {
  readonly entries = new Map<string, Grant>();

  async put(grant: Grant) { this.entries.set(grant.hash, grant); }
  async get(hash: string) { return this.entries.get(hash) ?? null; }
  async take(hash: string) {
    const grant = this.entries.get(hash) ?? null;
    this.entries.delete(hash);
    return grant;
  }
  async list(uid: string) { return [...this.entries.values()].filter((grant) => grant.uid === uid); }
  async remove(hashes: readonly string[]) { for (const hash of hashes) this.entries.delete(hash); }
  async touch(hash: string, at: number) {
    const grant = this.entries.get(hash);
    if (grant) this.entries.set(hash, { ...grant, lastUsed: at });
  }
}

export class MemoryClients implements Clients {
  readonly entries = new Map<string, Client>();

  async add(client: Client) { this.entries.set(client.id, client); }
  async get(id: string) { return this.entries.get(id) ?? null; }
}

type Value = { stringValue?: string; integerValue?: string; booleanValue?: boolean; timestampValue?: string; nullValue?: null;
  arrayValue?: { values?: Value[] } };
type Doc = { name: string; fields?: Record<string, Value>; updateTime?: string };
const text = (value: string): Value => ({ stringValue: value });
const integer = (value: number): Value => ({ integerValue: String(Math.trunc(value)) });
const time = (unix: number): Value => ({ timestampValue: new Date(unix * 1000).toISOString() });
const strings = (values: readonly string[]): Value => ({ arrayValue: { values: values.map(text) } });
const unix = (value?: Value) => value?.timestampValue ? Date.parse(value.timestampValue) / 1000 : undefined;
const firestoreAPI = "https://firestore.googleapis.com/v1";

class Firestore {
  readonly root: string;

  constructor(project: string) {
    this.root = `projects/${project}/databases/(default)/documents`;
  }

  name(path: string) {
    return `${this.root}/${path}`;
  }

  private async call(path: string, init: RequestInit = {}) {
    return fetch(`${firestoreAPI}/${path}`, { ...init, headers: await googleHeaders(), signal: AbortSignal.timeout(10_000) });
  }

  async get(path: string): Promise<Doc | null> {
    const response = await this.call(this.name(path));
    if (response.status === 404) return null;
    if (!response.ok) throw new Error(`Firestore read failed (${response.status})`);
    return await response.json() as Doc;
  }

  async list(collection: string, mask?: readonly string[]) {
    const docs: Doc[] = [];
    let page = "";
    do {
      const query = new URLSearchParams({ pageSize: "300" });
      if (page) query.set("pageToken", page);
      for (const field of mask ?? []) query.append("mask.fieldPaths", field);
      const response = await this.call(`${this.name(collection)}?${query}`);
      if (!response.ok) throw new Error(`Firestore list failed (${response.status})`);
      const body = await response.json() as { documents?: Doc[]; nextPageToken?: string };
      docs.push(...body.documents ?? []);
      page = body.nextPageToken ?? "";
    } while (page);
    return docs;
  }

  async commit(writes: readonly unknown[]) {
    return this.call(`${this.root}:commit`, { method: "POST", body: JSON.stringify({ writes }) });
  }

  async write(writes: readonly unknown[]) {
    for (let start = 0; start < writes.length; start += 500) {
      const response = await this.commit(writes.slice(start, start + 500));
      if (!response.ok) throw new Error(`Firestore write failed (${response.status})`);
    }
  }

  async query(parent: string, structuredQuery: unknown) {
    const response = await this.call(`${parent ? this.name(parent) : this.root}:runQuery`, {
      method: "POST", body: JSON.stringify({ structuredQuery }),
    });
    if (!response.ok) throw new Error(`Firestore query failed (${response.status})`);
    return (await response.json() as { document?: Doc }[]).flatMap((item) => item.document ?? []);
  }
}

export class FirestoreVault implements Vault {
  private readonly store: Firestore;

  constructor(project: string) {
    this.store = new Firestore(project);
  }

  private doc(user: string, collection?: string, id?: string) {
    return this.store.name(`fridayVault/${user}${collection ? `/${collection}/${encodeId(id!)}` : ""}`);
  }

  async key(user: string) {
    return (await this.store.get(`fridayVault/${user}`))?.fields?.wrapped?.stringValue ?? null;
  }

  async setKey(user: string, wrapped: string) {
    await this.store.write([{ update: { name: this.doc(user), fields: { wrapped: text(wrapped), updated: time(Date.now() / 1000) } } }]);
  }

  async records(user: string) {
    return (await this.store.list(`fridayVault/${user}/records`)).map((doc): Stored => {
      const deleteAfter = unix(doc.fields?.deleteAfter);
      const record = { id: decodeId(doc.name), data: doc.fields?.data?.stringValue ?? "" };
      return deleteAfter === undefined ? record : { ...record, deleteAfter };
    });
  }

  async ids(user: string) {
    return (await this.store.list(`fridayVault/${user}/records`, ["deleteAfter"])).map((doc) => {
      const deleteAfter = unix(doc.fields?.deleteAfter);
      return deleteAfter === undefined ? { id: decodeId(doc.name) } : { id: decodeId(doc.name), deleteAfter };
    });
  }

  async apply(user: string, upserts: readonly Stored[], deletes: readonly string[]) {
    const updated = time(Date.now() / 1000);
    await this.store.write([
      ...upserts.map((record) => ({ update: { name: this.doc(user, "records", record.id), fields: {
        data: text(record.data), updated, ...(record.deleteAfter === undefined ? {} : { deleteAfter: time(record.deleteAfter) }),
      } } })),
      ...deletes.map((id) => ({ delete: this.doc(user, "records", id) })),
    ]);
  }

  async inbox(user: string) {
    return (await this.store.list(`fridayVault/${user}/inbox`))
      .map((doc) => ({ id: decodeId(doc.name), data: doc.fields?.data?.stringValue ?? "" }));
  }

  async deliver(user: string, item: Sealed, at: number) {
    await this.store.write([{ update: { name: this.doc(user, "inbox", item.id), fields: {
      data: text(item.data), at: time(at), deleteAfter: time(at + 30 * day),
    } } }]);
  }

  async ack(user: string, ids: readonly string[]) {
    await this.store.write(ids.map((id) => ({ delete: this.doc(user, "inbox", id) })));
  }

  async audit(user: string, event: AuditEvent) {
    await this.store.write([{ update: { name: this.doc(user, "audit", crypto.randomUUID()), fields: {
      at: integer(event.at), client: text(event.client), tool: text(event.tool), deleteAfter: time(event.at + 30 * day),
    } } }]);
  }

  async events(user: string, limit: number) {
    return (await this.store.query(`fridayVault/${user}`, {
      from: [{ collectionId: "audit" }], orderBy: [{ field: { fieldPath: "at" }, direction: "DESCENDING" }], limit,
    })).map((doc) => ({ at: Number(doc.fields?.at?.integerValue ?? 0), client: doc.fields?.client?.stringValue ?? "",
      tool: doc.fields?.tool?.stringValue ?? "" }));
  }

  async wipe(user: string) {
    const names: string[] = [];
    for (const collection of ["records", "inbox", "audit"]) {
      names.push(...(await this.store.list(`fridayVault/${user}/${collection}`, ["deleteAfter"])).map((doc) => doc.name));
    }
    await this.store.write([...names, this.doc(user)].map((name) => ({ delete: name })));
  }
}

export class FirestoreGrants implements Grants {
  private readonly store: Firestore;

  constructor(project: string) {
    this.store = new Firestore(project);
  }

  private static read(doc: Doc): Grant {
    const f = doc.fields ?? {};
    const optional = (key: "client" | "redirect" | "challenge") => f[key]?.stringValue ? { [key]: f[key]!.stringValue! } : {};
    return {
      hash: doc.name.split("/").at(-1) ?? "", id: f.id?.stringValue ?? "", uid: f.uid?.stringValue ?? "", email: f.email?.stringValue ?? "",
      kind: (f.kind?.stringValue ?? "token") as Grant["kind"], name: f.name?.stringValue ?? "",
      tools: (f.tools?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []), write: f.write?.booleanValue === true,
      expires: Number(f.expires?.integerValue ?? 0), lastUsed: f.lastUsed?.integerValue ? Number(f.lastUsed.integerValue) : null,
      ...optional("client"), ...optional("redirect"), ...optional("challenge"),
    };
  }

  async put(grant: Grant) {
    await this.store.write([{ update: { name: this.store.name(`fridayAgentTokens/${grant.hash}`), fields: {
      id: text(grant.id), uid: text(grant.uid), email: text(grant.email), kind: text(grant.kind), name: text(grant.name),
      tools: strings(grant.tools), write: { booleanValue: grant.write }, expires: integer(grant.expires), deleteAfter: time(grant.expires),
      ...(grant.lastUsed === null ? {} : { lastUsed: integer(grant.lastUsed) }),
      ...(grant.client ? { client: text(grant.client) } : {}), ...(grant.redirect ? { redirect: text(grant.redirect) } : {}),
      ...(grant.challenge ? { challenge: text(grant.challenge) } : {}),
    } } }]);
  }

  async get(hash: string) {
    const doc = /^[0-9a-f]{64}$/.test(hash) ? await this.store.get(`fridayAgentTokens/${hash}`) : null;
    return doc ? FirestoreGrants.read(doc) : null;
  }

  async take(hash: string) {
    const doc = /^[0-9a-f]{64}$/.test(hash) ? await this.store.get(`fridayAgentTokens/${hash}`) : null;
    if (!doc) return null;
    const response = await this.store.commit([{ delete: doc.name, currentDocument: { updateTime: doc.updateTime } }]);
    if (response.ok) return FirestoreGrants.read(doc);
    const status = ((await response.json()) as { error?: { status?: string } }).error?.status;
    if (status === "FAILED_PRECONDITION" || status === "NOT_FOUND") return null;
    throw new Error(`Firestore token take failed (${response.status})`);
  }

  async list(uid: string) {
    return (await this.store.query("", {
      from: [{ collectionId: "fridayAgentTokens" }],
      where: { fieldFilter: { field: { fieldPath: "uid" }, op: "EQUAL", value: text(uid) } },
    })).map(FirestoreGrants.read);
  }

  async remove(hashes: readonly string[]) {
    await this.store.write(hashes.map((hash) => ({ delete: this.store.name(`fridayAgentTokens/${hash}`) })));
  }

  async touch(hash: string, at: number) {
    const response = await this.store.commit([{
      update: { name: this.store.name(`fridayAgentTokens/${hash}`), fields: { lastUsed: integer(at) } },
      updateMask: { fieldPaths: ["lastUsed"] }, currentDocument: { exists: true },
    }]);
    if (!response.ok && response.status !== 404 && response.status !== 400) throw new Error(`Firestore token use failed (${response.status})`);
  }
}

export class FirestoreClients implements Clients {
  private readonly store: Firestore;

  constructor(project: string) {
    this.store = new Firestore(project);
  }

  async add(client: Client) {
    await this.store.write([{ update: { name: this.store.name(`fridayOAuthClients/${client.id}`), fields: {
      name: text(client.name), redirects: strings(client.redirects), created: integer(client.created),
    } } }]);
  }

  async get(id: string) {
    const doc = /^[A-Za-z0-9_-]{22}$/.test(id) ? await this.store.get(`fridayOAuthClients/${id}`) : null;
    if (!doc) return null;
    return { id, name: doc.fields?.name?.stringValue ?? "", created: Number(doc.fields?.created?.integerValue ?? 0),
      redirects: (doc.fields?.redirects?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []) };
  }
}

export async function localKMS(): Promise<KMS> {
  const pair = await crypto.subtle.generateKey({ name: "RSA-OAEP", modulusLength: 3072, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true, ["encrypt", "decrypt"]);
  const pem = toPEM("PUBLIC KEY", await crypto.subtle.exportKey("spki", pair.publicKey));
  return {
    publicKey: async () => pem,
    decrypt: async (ciphertext) => new Uint8Array(await crypto.subtle.decrypt({ name: "RSA-OAEP" }, pair.privateKey, ciphertext)),
  };
}

export async function localAttestor(imageDigest: string) {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const jwks = { keys: [{ ...await exportJWK(publicKey), kid: "local", alg: "RS256", use: "sig" }] };
  const attest = (audience: string, nonces: readonly string[]) => new SignJWT({
    eat_nonce: [...nonces], swname: "CONFIDENTIAL_SPACE", dbgstat: "disabled-since-boot",
    submods: { container: { image_digest: imageDigest } },
  }).setProtectedHeader({ alg: "RS256", kid: "local", typ: "JWT" }).setIssuer(attestationIssuer).setAudience(audience)
    .setSubject("local").setIssuedAt().setExpirationTime("1h").sign(privateKey);
  return { attest, jwks };
}

const launcher = "/run/container_launcher";

async function launcherToken(audience: string, nonces: readonly string[]) {
  const response = await fetch("http://localhost/v1/token", {
    unix: `${launcher}/teeserver.sock`,
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ audience, token_type: "OIDC", nonces }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error(`Attestation token failed (${response.status})`);
  return (await response.text()).trim();
}

function cloudKMS(version: string, provider: string): KMS {
  let federated: { value: string; expiresAt: number } | undefined;
  let pem: string | undefined;
  const headers = async () => {
    if (!federated || federated.expiresAt < Date.now() + 60_000) {
      const response = await fetch("https://sts.googleapis.com/v1/token", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          grantType: "urn:ietf:params:oauth:grant-type:token-exchange",
          audience: `//iam.googleapis.com/${provider}`,
          scope: "https://www.googleapis.com/auth/cloud-platform",
          requestedTokenType: "urn:ietf:params:oauth:token-type:access_token",
          subjectTokenType: "urn:ietf:params:oauth:token-type:jwt",
          subjectToken: (await Bun.file(`${launcher}/attestation_verifier_claims_token`).text()).trim(),
        }),
        signal: AbortSignal.timeout(10_000),
      });
      const body = await response.json() as { access_token?: string; expires_in?: number };
      if (!response.ok || typeof body.access_token !== "string") throw new Error(`STS exchange failed (${response.status})`);
      federated = { value: body.access_token, expiresAt: Date.now() + (body.expires_in ?? 3600) * 1000 };
    }
    return { authorization: `Bearer ${federated.value}`, "content-type": "application/json" };
  };
  return {
    async publicKey() {
      if (!pem) {
        const response = await fetch(`https://cloudkms.googleapis.com/v1/${version}/publicKey`, { headers: await headers(), signal: AbortSignal.timeout(10_000) });
        const body = await response.json() as { pem?: string; algorithm?: string };
        if (!response.ok || !body.pem || body.algorithm !== "RSA_DECRYPT_OAEP_3072_SHA256") throw new Error(`KMS public key failed (${response.status})`);
        pem = body.pem;
      }
      return pem;
    },
    async decrypt(ciphertext) {
      const response = await fetch(`https://cloudkms.googleapis.com/v1/${version}:asymmetricDecrypt`, {
        method: "POST", headers: await headers(), body: JSON.stringify({ ciphertext: Buffer.from(ciphertext).toString("base64") }),
        signal: AbortSignal.timeout(10_000),
      });
      const body = await response.json() as { plaintext?: string };
      if (!response.ok || typeof body.plaintext !== "string") throw new Error(`KMS decrypt failed (${response.status})`);
      return new Uint8Array(Buffer.from(body.plaintext, "base64"));
    },
  };
}

const concat = (parts: readonly Uint8Array[]) => new Uint8Array(Buffer.concat(parts));
const der = (tag: number, ...parts: Uint8Array[]) => {
  const body = concat(parts);
  const size = body.length < 128 ? [body.length] : body.length < 256 ? [0x81, body.length] : [0x82, body.length >> 8, body.length & 255];
  return concat([Uint8Array.of(tag, ...size), body]);
};
const derInteger = (bytes: Uint8Array) => {
  let start = 0;
  while (start < bytes.length - 1 && bytes[start] === 0) start++;
  const trimmed = bytes.subarray(start);
  return der(0x02, trimmed[0]! & 0x80 ? concat([Uint8Array.of(0), trimmed]) : trimmed);
};

async function certificateRequest(host: string, key: CryptoKey, spki: Uint8Array) {
  const oid = (...bytes: number[]) => der(0x06, Uint8Array.from(bytes));
  const name = encoder.encode(host);
  const info = der(0x30,
    Uint8Array.of(0x02, 0x01, 0x00),
    der(0x30, der(0x31, der(0x30, oid(0x55, 0x04, 0x03), der(0x0c, name)))),
    spki,
    der(0xa0, der(0x30, oid(0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x0e),
      der(0x31, der(0x30, der(0x30, oid(0x55, 0x1d, 0x11), der(0x04, der(0x30, der(0x82, name)))))))),
  );
  const raw = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, info));
  const signature = der(0x30, derInteger(raw.subarray(0, 32)), derInteger(raw.subarray(32)));
  return der(0x30, info, der(0x30, oid(0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02)), der(0x03, concat([Uint8Array.of(0), signature])));
}

async function acmeCertificate(host: string, challenges: Map<string, string>, directoryURL: string, email?: string) {
  const directory = await (await fetch(directoryURL, { signal: AbortSignal.timeout(15_000) })).json() as
    { newNonce: string; newAccount: string; newOrder: string };
  const account = await generateKeyPair("ES256");
  const jwk = await exportJWK(account.publicKey);
  const thumbprint = await calculateJwkThumbprint(jwk, "sha256");
  let nonce = "";
  let kid = "";
  const post = async (url: string, payload?: unknown, accept?: string): Promise<Response> => {
    for (let attempt = 0; ; attempt++) {
      if (!nonce) nonce = (await fetch(directory.newNonce, { method: "HEAD" })).headers.get("replay-nonce") ?? "";
      const jws = await new FlattenedSign(encoder.encode(payload === undefined ? "" : JSON.stringify(payload)))
        .setProtectedHeader({ alg: "ES256", nonce, url, ...(kid ? { kid } : { jwk }) })
        .sign(account.privateKey);
      const response = await fetch(url, {
        method: "POST",
        headers: { "content-type": "application/jose+json", ...(accept ? { accept } : {}) },
        body: JSON.stringify(jws),
        signal: AbortSignal.timeout(30_000),
      });
      nonce = response.headers.get("replay-nonce") ?? "";
      if (response.ok) return response;
      const problem = await response.json().catch(() => ({})) as { type?: string; detail?: string };
      if (problem.type === "urn:ietf:params:acme:error:badNonce" && attempt < 3) continue;
      throw new Error(`ACME ${response.status}: ${problem.detail ?? problem.type ?? "request failed"}`);
    }
  };
  const poll = async (url: string) => {
    for (let attempt = 0; attempt < 90; attempt++) {
      const body = await (await post(url)).json() as { status: string; certificate?: string };
      if (body.status === "valid") return body;
      if (body.status === "invalid") throw new Error(`ACME ${url} is invalid`);
      await Bun.sleep(2000);
    }
    throw new Error(`ACME ${url} did not finish`);
  };
  kid = (await post(directory.newAccount, { termsOfServiceAgreed: true, ...(email ? { contact: [`mailto:${email}`] } : {}) }))
    .headers.get("location") ?? "";
  const ordered = await post(directory.newOrder, { identifiers: [{ type: "dns", value: host }] });
  const orderURL = ordered.headers.get("location") ?? "";
  const order = await ordered.json() as { authorizations: string[]; finalize: string };
  try {
    for (const authorization of order.authorizations) {
      const authz = await (await post(authorization)).json() as { status: string; challenges: { type: string; url: string; token: string }[] };
      if (authz.status === "valid") continue;
      const challenge = authz.challenges.find((candidate) => candidate.type === "http-01");
      if (!challenge) throw new Error("ACME offered no http-01 challenge");
      challenges.set(challenge.token, `${challenge.token}.${thumbprint}`);
      await post(challenge.url, {});
      await poll(authorization);
    }
  } finally {
    challenges.clear();
  }
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", pair.publicKey));
  await post(order.finalize, { csr: b64url(await certificateRequest(host, pair.privateKey, spki)) });
  const valid = await poll(orderURL);
  if (!valid.certificate) throw new Error("ACME order has no certificate");
  const cert = await (await post(valid.certificate, undefined, "application/pem-certificate-chain")).text();
  return { cert, key: toPEM("PRIVATE KEY", await crypto.subtle.exportKey("pkcs8", pair.privateKey)), spki };
}

if (import.meta.main) {
  const env = process.env;
  const owners = new Set((env.OWNER_EMAILS ?? "").split(/[,;]/).map((email) => email.trim().toLowerCase()).filter(Boolean));
  const limits = { idleTimeout: 120, maxRequestBodySize: syncLimit + 1024 * 1024 };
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
      kms: await localKMS(), attest: attestor.attest, tls: () => b64url(digest(new Uint8Array())),
    });
    const server = Bun.serve({ hostname, port, ...limits,
      fetch: (request) => new URL(request.url).pathname === "/test/jwks" ? Response.json(attestor.jwks) : service.fetch(request) });
    setInterval(service.sweep, 60_000);
    console.log(`Friday context (local) listening on ${server.port}`);
  } else if (env.CONTEXT_HOST) {
    const host = env.CONTEXT_HOST;
    const project = env.FIRESTORE_PROJECT_ID ?? firebase.projectId;
    if (!firebase.projectId || !project || !env.KMS_KEY_VERSION || !env.WIP_PROVIDER) {
      throw new Error("Set FIREBASE_PROJECT_ID, KMS_KEY_VERSION and WIP_PROVIDER");
    }
    let tlsHash = "";
    const service = contextService({
      base: `https://${host}`,
      firebase, verify: firebaseVerifier(firebase.projectId, new URL(googleJWKS)), invites: new FirestoreInvites(project), owners,
      vault: new FirestoreVault(project), grants: new FirestoreGrants(project), clients: new FirestoreClients(project),
      kms: cloudKMS(env.KMS_KEY_VERSION, env.WIP_PROVIDER), attest: launcherToken, tls: () => tlsHash,
    });
    const challenges = new Map<string, string>();
    Bun.serve({
      hostname: "0.0.0.0", port: 80,
      fetch(request) {
        const url = new URL(request.url);
        const token = /^\/\.well-known\/acme-challenge\/([A-Za-z0-9_-]+)$/.exec(url.pathname)?.[1];
        if (token) {
          const answer = challenges.get(token);
          return answer ? new Response(answer, { headers: { "content-type": "application/octet-stream" } }) : new Response("Not found", { status: 404 });
        }
        return Response.redirect(`https://${host}${url.pathname}${url.search}`, 301);
      },
    });
    let secure: Server<undefined> | undefined;
    const renew = async () => {
      const issued = await acmeCertificate(host, challenges, env.ACME_DIRECTORY ?? "https://acme-v02.api.letsencrypt.org/directory", env.ACME_EMAIL);
      const certificate = new X509Certificate(issued.cert);
      const from = Date.parse(certificate.validFrom);
      const to = Date.parse(certificate.validTo);
      const next = Bun.serve({ hostname: "0.0.0.0", port: 443, reusePort: true, ...limits, tls: { cert: issued.cert, key: issued.key }, fetch: service.fetch });
      tlsHash = b64url(digest(issued.spki));
      secure?.stop();
      secure = next;
      console.log(`Friday context certificate valid until ${certificate.validTo}`);
      return from + (to - from) * 2 / 3;
    };
    const schedule = (due: number) => setTimeout(() => Date.now() >= due ? cycle() : schedule(due), Math.max(60_000, Math.min(due - Date.now(), day * 1000)));
    const cycle = async () => {
      try {
        schedule(await renew());
      } catch (error) {
        console.error(`context: certificate: ${error instanceof Error ? error.message : String(error)}`);
        schedule(Date.now() + 3600_000);
      }
    };
    await cycle();
    setInterval(service.sweep, 60_000);
    console.log(`Friday context listening on ${host}`);
  } else {
    throw new Error("Set CONTEXT_HOST, or CONTEXT_LOCAL=1 for a local run");
  }
}

import { Database } from "bun:sqlite";
import type { Caller } from "./index";
import type { Invites } from "./quota";
import type { FirebaseConfig } from "./signin";
import { b64url } from "./tee";
import type { Attest, BoxKey } from "./tee";

export const day = 86_400;

export type Stored = { readonly id: string; readonly data: string; readonly deleteAfter?: number };
export type Sealed = { readonly id: string; readonly data: string };
export type AuditEvent = { readonly at: number; readonly client: string; readonly tool: string };

export interface Vault {
  forgetStoredKey(user: string): Promise<void>;
  records(user: string): Promise<Stored[]>;
  ids(user: string): Promise<{ id: string; deleteAfter?: number }[]>;
  apply(user: string, upserts: readonly Stored[], deletes: readonly string[]): Promise<void>;
  inbox(user: string): Promise<Sealed[]>;
  deliver(user: string, item: Sealed, at: number): Promise<void>;
  ack(user: string, ids: readonly string[]): Promise<void>;
  audit(user: string, event: AuditEvent): Promise<void>;
  events(user: string, limit: number): Promise<AuditEvent[]>;
  putFile(user: string, id: string, data: Uint8Array): Promise<void>;
  getFile(user: string, id: string): Promise<Uint8Array | null>;
  deleteFile(user: string, id: string): Promise<void>;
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

export type ContextConfig = {
  readonly base: string;
  readonly firebase: FirebaseConfig;
  readonly verify: (request: Request) => Promise<Caller | null>;
  readonly invites: Invites;
  readonly owners: ReadonlySet<string>;
  readonly vault: Vault;
  readonly grants: Grants;
  readonly clients: Clients;
  readonly key: BoxKey;
  readonly attest: Attest;
  readonly tls: () => string;
  readonly now?: () => number;
};

export class ContextError extends Error {}

const encoder = new TextEncoder();
const decoder = new TextDecoder();
export const hex = (data: string | Uint8Array) => new Bun.CryptoHasher("sha256").update(data).digest("hex");
export const random = (size = 32) => b64url(crypto.getRandomValues(new Uint8Array(size)));
export const encodeId = (id: string) => Buffer.from(id).toString("base64url");
export const decodeId = (name: string) => Buffer.from(name.split("/").at(-1) ?? "", "base64url").toString();
export function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
export const parse = (text: string | null): unknown => {
  if (text === null) return undefined;
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
};
export const readText = async (request: Request, limit: number) => {
  if (Number(request.headers.get("content-length") ?? 0) > limit) return null;
  const text = await request.text();
  return text.length > limit ? null : text;
};
export const readBytes = async (request: Request, limit: number) => {
  if (Number(request.headers.get("content-length") ?? 0) > limit) return null;
  const bytes = new Uint8Array(await request.arrayBuffer());
  return bytes.byteLength > limit ? null : bytes;
};
export const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  Response.json(body, { status, headers: { "cache-control": "no-store", ...headers } });
export const fail = (message: string, status: number) => json({ error: { message } }, status);
export const cors = (response: Response) => {
  response.headers.set("access-control-allow-origin", "*");
  response.headers.set("access-control-allow-methods", "GET, POST, OPTIONS");
  response.headers.set("access-control-allow-headers", "authorization, content-type, mcp-protocol-version");
  response.headers.set("access-control-max-age", "86400");
  return response;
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
      kind: "fact, preference, procedure, person, saved, or core; defaults to fact",
      title: "Optional short title",
      source: "Optional URL or origin description",
      collection: "Optional short label such as Recipes, Ideas, Reads",
      file: "Optional file:<sha256> id previously uploaded",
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
export const toolNames = new Set(tools.map((tool) => tool.name));
export const toolSchema = (tool: Tool) => ({
  name: tool.name,
  description: tool.description,
  inputSchema: {
    type: "object",
    properties: Object.fromEntries(Object.entries(tool.fields ?? {}).map(([key, description]) => [key, { type: "string", description }])),
    required: tool.required ?? [],
    additionalProperties: false,
  },
});
export const validArguments = (tool: Tool, args: unknown): args is Record<string, string> =>
  isObject(args) && Object.entries(args).every(([key, value]) => tool.fields?.[key] !== undefined && typeof value === "string") &&
  (tool.required ?? []).every((key) => typeof args[key] === "string" && (args[key] as string).trim() !== "");

type Cell = string | number | null;
export type Row = Record<string, unknown>;

const indexed = {
  note: { table: "notes", columns: ["id", "kind", "title", "text", "updated", "source", "collection", "file"], text: ["title", "text", "collection"] },
  snapshot: { table: "snapshots", columns: ["id", "app", "title", "url", "focused_role", "focused_name", "captured_at", "last_seen_at", "content"],
    text: ["app", "title", "url", "content"] },
  chronicle: { table: "chronicle", columns: ["level", "period_key", "summary_text"], text: ["summary_text"] },
} as const;
type Kind = keyof typeof indexed;
const kindOf = (id: string) => {
  const prefix = id.slice(0, id.indexOf(":"));
  return prefix in indexed ? indexed[prefix as Kind] : null;
};

export function createIndex() {
  const db = new Database(":memory:");
  db.run("CREATE TABLE records(id TEXT PRIMARY KEY, json TEXT NOT NULL, delete_after REAL)");
  for (const kind of Object.values(indexed)) {
    db.run(`CREATE TABLE ${kind.table}(n INTEGER PRIMARY KEY, rid TEXT UNIQUE, ${kind.columns.join(",")})`);
    db.run(`CREATE VIRTUAL TABLE ${kind.table}_fts USING fts5(${kind.text.join(",")})`);
  }
  return db;
}

export function unindex(db: Database, id: string) {
  db.query("DELETE FROM records WHERE id=?").run(id);
  const kind = kindOf(id);
  const row = kind && db.query(`SELECT n FROM ${kind.table} WHERE rid=?`).get(id) as { n: number } | null;
  if (!kind || !row) return;
  db.query(`DELETE FROM ${kind.table} WHERE n=?`).run(row.n);
  db.query(`DELETE FROM ${kind.table}_fts WHERE rowid=?`).run(row.n);
}

function toCell(field: unknown): Cell {
  if (field === undefined || field === null) return null;
  if (typeof field === "object") return JSON.stringify(field);
  if (typeof field === "boolean") return Number(field);
  if (typeof field === "number" || typeof field === "string") return field;
  return String(field);
}

const placeholders = (count: number) => Array(count).fill("?").join(",");

export function index(db: Database, id: string, value: unknown, deleteAfter?: number) {
  unindex(db, id);
  db.query("INSERT INTO records VALUES(?,?,?)").run(id, JSON.stringify(value), deleteAfter ?? null);
  const kind = kindOf(id);
  if (!kind || !isObject(value)) return;
  const { lastInsertRowid } = db.query(`INSERT INTO ${kind.table}(rid,${kind.columns.join(",")}) VALUES(?,${placeholders(kind.columns.length)})`)
    .run(id, ...kind.columns.map((column) => toCell(value[column])));
  db.query(`INSERT INTO ${kind.table}_fts(rowid,${kind.text.join(",")}) VALUES(?,${placeholders(kind.text.length)})`)
    .run(Number(lastInsertRowid), ...kind.text.map((column) => String(toCell(value[column]) ?? "")));
}

export const recordOf = (db: Database, id: string): unknown => {
  const row = db.query("SELECT json FROM records WHERE id=?").get(id) as { json: string } | null;
  return row ? JSON.parse(row.json) : null;
};
export const rows = (db: Database, sql: string, ...params: Cell[]) => db.query(sql).all(...params) as Row[];
export const textOf = (value: unknown) => isObject(value) && typeof value.text === "string" ? value.text : "";
export const words = (text: string) => text.split(/[^\p{L}\p{N}]+/u).filter(Boolean);
export const clip = (word: string, size: number) => [...word].slice(0, size).join("");
export const whole = (value?: string) => {
  const text = value?.trim() ?? "";
  return /^[+-]?\d+$/.test(text) ? Number(text) : undefined;
};
export const clamp = (value: number | undefined, low: number, high: number, fallback: number) => Math.min(high, Math.max(low, value ?? fallback));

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
export const calendarOf = (meta: unknown): Calendar => {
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

export async function seal(key: CryptoKey, uid: string, id: string, value: unknown) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: encoder.encode(`${uid}|${id}`) },
    key, encoder.encode(JSON.stringify(value)));
  return Buffer.concat([iv, new Uint8Array(sealed)]).toString("base64");
}

export async function unseal(key: CryptoKey, uid: string, id: string, data: string): Promise<unknown> {
  const bytes = Buffer.from(data, "base64");
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: bytes.subarray(0, 12), additionalData: encoder.encode(`${uid}|${id}`) },
    key, bytes.subarray(12));
  return JSON.parse(decoder.decode(plain));
}

export async function sealBytes(key: CryptoKey, uid: string, id: string, type: string, body: Uint8Array): Promise<Uint8Array> {
  const typeBytes = encoder.encode(type);
  const plain = new Uint8Array(2 + typeBytes.byteLength + body.byteLength);
  plain[0] = (typeBytes.byteLength >> 8) & 0xff;
  plain[1] = typeBytes.byteLength & 0xff;
  plain.set(typeBytes, 2);
  plain.set(body, 2 + typeBytes.byteLength);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = new Uint8Array(await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData: encoder.encode(`${uid}|${id}`) },
    key,
    plain,
  ));
  const out = new Uint8Array(12 + sealed.byteLength);
  out.set(iv, 0);
  out.set(sealed, 12);
  return out;
}

export async function unsealBytes(key: CryptoKey, uid: string, id: string, data: Uint8Array): Promise<{ type: string; body: Uint8Array }> {
  const plain = new Uint8Array(await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: data.subarray(0, 12), additionalData: encoder.encode(`${uid}|${id}`) },
    key,
    data.subarray(12),
  ));
  const length = (plain[0]! << 8) | plain[1]!;
  return {
    type: decoder.decode(plain.subarray(2, 2 + length)),
    body: plain.subarray(2 + length),
  };
}

export const recordShape = /^(meta|core|today|preferences|relay|(note|snapshot|chronicle|chat|event):[^\x00-\x1f]{1,200})$/;
export const fileIdShape = /^file:[0-9a-f]{64}$/;
export const chatPath = /^\/v1\/context\/chats\/([0-9a-f-]{36})$/;
export const eventIdShape = /^[A-Za-z0-9._:-]{1,128}$/;
export const eventPath = /^\/v1\/context\/events\/([A-Za-z0-9._:-]{1,128})$/;
export const eventReplyPath = /^\/v1\/context\/events\/([A-Za-z0-9._:-]{1,128})\/reply$/;
type AgentAnswer = { readonly selected: readonly string[]; readonly text?: string };
export function validAnswers(value: unknown): value is Record<string, AgentAnswer> {
  if (!isObject(value)) return false;
  for (const entry of Object.values(value)) {
    if (!isObject(entry) || !Array.isArray(entry.selected) ||
        !entry.selected.every((item) => typeof item === "string") ||
        (entry.text !== undefined && typeof entry.text !== "string")) return false;
  }
  return true;
}
export const faceAvatars = new Set(["classic", "glow", "sparkle", "pixel", "beads"]);
export const faceColors = new Set(["white", "mint", "sky", "lavender", "pink", "amber"]);
export const faceMoods = new Set(["happy", "playful", "calm", "sassy"]);

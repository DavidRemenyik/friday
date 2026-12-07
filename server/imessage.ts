import { timingSafeEqual } from "node:crypto";

export type IMessageConfig = { readonly secret: string; readonly address: string };
type Link = { readonly uid: string; readonly email: string; readonly context: string; readonly expires: number };
type Deps = {
  readonly allowed: (email: string) => Promise<boolean>;
  readonly generate: (uid: string, model: string, body: Record<string, unknown>) => Promise<Response>;
  readonly models: ReadonlySet<string>;
  readonly now?: () => number;
};

const codeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const codeLifetime = 10 * 60_000;
const contextShape = /^[\x21-\x7e]{0,200}$/;
const json = (body: unknown, status = 200) => Response.json(body, { status, headers: { "cache-control": "no-store" } });
const fail = (message: string, status: number) => json({ error: { message } }, status);
const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const read = async (request: Request, limit: number): Promise<unknown> => {
  const text = await request.text();
  if (text.length > limit) return null;
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
};

export function imessageRoutes(config: IMessageConfig, deps: Deps) {
  const now = deps.now ?? Date.now;
  const codes = new Map<string, Link>();
  const expected = Buffer.from(`Bearer ${config.secret}`);
  const fromRelay = (request: Request) => {
    const given = Buffer.from(request.headers.get("authorization") ?? "");
    return given.length === expected.length && timingSafeEqual(given, expected);
  };
  const newCode = () => {
    for (const [code, link] of codes) if (link.expires <= now()) codes.delete(code);
    let code = "";
    do {
      code = [...crypto.getRandomValues(new Uint8Array(6))].map((byte) => codeAlphabet[byte % codeAlphabet.length]).join("");
    } while (codes.has(code));
    return code;
  };

  return {
    relayPaths: new Set(["/v1/imessage/claim", "/v1/imessage/generate"]),

    async link(request: Request, uid: string, email: string) {
      const input = await read(request, 2000);
      const context = isObject(input) && typeof input.context === "string" ? input.context : "";
      if (!isObject(input) || !contextShape.test(context)) return fail("Expected {context?: context token}", 400);
      const code = newCode();
      codes.set(code, { uid, email, context, expires: now() + codeLifetime });
      return json({ code, address: config.address, expires: Math.floor(codeLifetime / 1000) });
    },

    async relay(request: Request, path: string) {
      if (request.method !== "POST") return fail("Not found", 404);
      if (!fromRelay(request)) return fail("Relay secret required", 401);
      if (path === "/v1/imessage/claim") {
        const input = await read(request, 200);
        const code = isObject(input) && typeof input.code === "string" ? input.code.trim().toUpperCase() : "";
        const link = codes.get(code);
        if (!link || link.expires <= now()) return fail("That code is unknown or expired", 404);
        codes.delete(code);
        return json({ uid: link.uid, email: link.email, context: link.context });
      }
      const input = await read(request, 4 * 1024 * 1024);
      if (!isObject(input) || typeof input.uid !== "string" || typeof input.email !== "string" ||
          typeof input.model !== "string" || !deps.models.has(input.model) || !isObject(input.body)) {
        return fail("Expected {uid, email, model, body}", 400);
      }
      try {
        if (!await deps.allowed(input.email.toLowerCase())) return fail("Friday Cloud access for this account has ended", 403);
      } catch {
        return fail("Invite store unavailable", 503);
      }
      return deps.generate(input.uid, input.model, input.body);
    },
  };
}

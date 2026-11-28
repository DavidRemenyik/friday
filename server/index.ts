import { createRemoteJWKSet, jwtVerify } from "jose";
import { FirestoreInvites, FirestoreQuota, MemoryInvites, MemoryQuota } from "./quota";
import type { Invites, Meter, Quota } from "./quota";
import { sendMail, signInLink, signInMail } from "./email";
import type { Mail } from "./email";
import { signInPage } from "./signin";
import type { FirebaseConfig } from "./signin";

const googleJWKS = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken%40system.gserviceaccount.com";
const gemini = "https://generativelanguage.googleapis.com";
const liveModel = "gemini-3.8-live";
const generateModels = new Set(["gemini-3.8-flash", "gemini-3.5-flash-lite"]);

export type Caller = { readonly uid: string; readonly email: string | null };

export function firebaseVerifier(project: string, jwksURL: URL) {
  const jwks = createRemoteJWKSet(jwksURL);
  return async (request: Request): Promise<Caller | null> => {
    const token = /^Bearer (\S+)$/i.exec(request.headers.get("authorization") ?? "")?.[1];
    if (!token || !project) return null;
    try {
      const { payload, protectedHeader } = await jwtVerify(token, jwks, {
        algorithms: ["RS256"],
        issuer: `https://securetoken.google.com/${project}`,
        audience: project,
        requiredClaims: ["exp", "sub", "iat", "auth_time"],
      });
      const now = Math.floor(Date.now() / 1000);
      if (!protectedHeader.kid || payload.aud !== project ||
          !payload.sub || payload.sub.length > 128 ||
          typeof payload.iat !== "number" || payload.iat > now ||
          typeof payload.auth_time !== "number" || payload.auth_time > now) return null;
      const email = payload.email_verified === true && typeof payload.email === "string" &&
        payload.email.length <= 254 ? payload.email.toLowerCase() : null;
      return { uid: payload.sub, email };
    } catch {
      return null;
    }
  };
}

const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: { "cache-control": "no-store" } });
const fail = (message: string, status: number) => json({ error: { message } }, status);
const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-allow-headers": "content-type",
  "access-control-max-age": "86400",
};
const open = (response: Response) => {
  for (const [name, value] of Object.entries(cors)) response.headers.set(name, value);
  return response;
};
const emailShape = /^[^\s@]{1,64}@[^\s@.]+(\.[^\s@.]+)+$/;
const stateShape = /^[a-f0-9]{64}$/;
const readJSON = async (request: Request): Promise<unknown> => {
  const text = await request.text();
  try {
    return text.length <= 2000 ? JSON.parse(text) : null;
  } catch {
    return null;
  }
};
const callerOf = (request: Request) => request.headers.get("x-forwarded-for")?.split(",").at(-1)?.trim() || "local";
const githubShape = /^[A-Za-z0-9-]{1,39}$/;

type Gateway = {
  readonly firebase: FirebaseConfig;
  readonly jwksURL: URL;
  readonly quota: Quota;
  readonly invites: Invites;
  readonly owners: ReadonlySet<string>;
  readonly limits: Readonly<Record<Meter, number>>;
  readonly apiKey?: string;
  readonly upstream?: typeof fetch;
  readonly mail?: {
    link(email: string, continueUrl: string): Promise<string>;
    send(to: string, message: Mail): Promise<void>;
  };
};

export function gateway(config: Gateway) {
  const verify = firebaseVerifier(config.firebase.projectId, config.jwksURL);
  const upstream = config.upstream ?? fetch;
  const approvedUntil = new Map<string, number>();
  const allowed = async (email: string | null) => {
    if (!email) return false;
    if (config.owners.has(email) || (approvedUntil.get(email) ?? 0) > Date.now()) return true;
    if (!await config.invites.approved(email)) return false;
    approvedUntil.set(email, Date.now() + 5 * 60_000);
    return true;
  };
  const waitlisted = "Friday Cloud is invite-only and you're on the list. We'll email you when you're in.";
  const send = (path: string, body: unknown) => upstream(`${gemini}/${path}`, {
    method: "POST",
    headers: { "x-goog-api-key": config.apiKey ?? "", "content-type": "application/json" },
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(100_000),
  });

  const emailLink = async (request: Request) => {
    const input = await readJSON(request);
    const email = isObject(input) && typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    const state = isObject(input) && input.state !== undefined ? input.state : "";
    if (email.length > 254 || !emailShape.test(email) || typeof state !== "string" || (state !== "" && !stateShape.test(state))) {
      return fail("Expected an email address", 400);
    }
    if (!config.mail) return fail("Email sign-in is not configured", 503);
    try {
      if (!await config.quota.take(callerOf(request), "emailCaller", config.limits.emailCaller) ||
          !await config.quota.take(email, "email", config.limits.email)) {
        return fail("Too many sign-in emails today. Try again tomorrow.", 429);
      }
    } catch {
      return fail("Quota store unavailable", 503);
    }
    const page = new URL(request.url);
    page.protocol = page.hostname === "localhost" || page.hostname === "127.0.0.1" ? page.protocol : "https:";
    page.pathname = "/signin";
    page.search = "";
    try {
      const oob = new URL(await config.mail.link(email, page.href)).searchParams;
      for (const name of ["apiKey", "mode", "oobCode", "lang"]) {
        const value = oob.get(name);
        if (value) page.searchParams.set(name, value);
      }
      if (state) page.searchParams.set("state", state);
      await config.mail.send(email, signInMail(email, page.href));
    } catch (error) {
      console.error(`email-link: ${error instanceof Error ? error.message : String(error)}`);
      return fail("Couldn't send the sign-in email. Try again in a moment.", 502);
    }
    return json({ ok: true });
  };

  const invite = async (request: Request) => {
    const input = await readJSON(request);
    const email = isObject(input) && typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    const github = isObject(input) && input.github !== undefined ? input.github : "";
    if (email.length > 254 || !emailShape.test(email) ||
        typeof github !== "string" || (github !== "" && !githubShape.test(github))) {
      return fail("Expected an email and an optional GitHub username", 400);
    }
    try {
      if (!await config.quota.take(callerOf(request), "invite", config.limits.invite)) {
        return fail("Too many invite requests today", 429);
      }
      await config.invites.add(github ? { email, github } : { email });
    } catch {
      return fail("Invite store unavailable", 503);
    }
    return json({ ok: true });
  };

  return async (request: Request) => {
    const path = new URL(request.url).pathname;
    if (request.method === "GET" && path === "/health") return json({ ok: true });
    if (request.method === "GET" && path === "/signin") return signInPage(config.firebase);
    if (request.method === "POST" && path === "/v1/email-link") return emailLink(request);
    if (path === "/v1/invite") {
      if (request.method === "OPTIONS") return open(new Response(null, { status: 204 }));
      if (request.method === "POST") return open(await invite(request));
    }
    const meter = path === "/v1/live-token" ? "live" : path === "/v1/generate" ? "generate" : null;
    if ((!meter && path !== "/v1/access") || request.method !== "POST") return fail("Not found", 404);
    const caller = await verify(request);
    if (!caller) return fail("Invalid or missing Firebase ID token", 401);
    if (!caller.email) return fail("Sign in with a verified email address", 403);
    let access: boolean;
    try {
      access = await allowed(caller.email);
    } catch {
      return fail("Invite store unavailable", 503);
    }
    if (!meter) {
      if (access) return json({ email: caller.email, access: "approved" });
      try {
        if (await config.quota.take(caller.uid, "invite", config.limits.invite)) {
          await config.invites.add({ email: caller.email });
        }
      } catch {
        return fail("Invite store unavailable", 503);
      }
      return json({ email: caller.email, access: "waitlist" });
    }
    if (!access) return fail(waitlisted, 403);
    const uid = caller.uid;
    if (!config.apiKey) return fail("Gemini API key is not configured", 503);

    let generation: { model: string; body: Record<string, unknown> } | undefined;
    if (meter === "generate") {
      const input: unknown = await request.json().catch(() => null);
      if (!isObject(input) || typeof input.model !== "string" || !generateModels.has(input.model) ||
          !isObject(input.body)) return fail("Expected an allowlisted model and a JSON body", 400);
      generation = { model: input.model, body: input.body };
    }
    try {
      if (!await config.quota.take(uid, meter, config.limits[meter])) {
        return fail("Daily quota exceeded (resets at midnight UTC)", 429);
      }
    } catch {
      return fail("Quota store unavailable", 503);
    }
    try {
      if (generation) {
        const reply = await send(`v1beta/models/${generation.model}:generateContent`, generation.body);
        const body: unknown = await reply.json();
        return json(body, reply.status);
      }
      const now = Date.now();
      const expiresAt = new Date(now + 30 * 60_000).toISOString();
      const reply = await send("v1beta/auth_tokens", {
        uses: 1,
        expireTime: expiresAt,
        newSessionExpireTime: new Date(now + 60_000).toISOString(),
        bidiGenerateContentSetup: {
          model: `models/${liveModel}`,
          generationConfig: { responseModalities: ["AUDIO"] },
        },
        fieldMask: "model,generationConfig.responseModalities",
      });
      if (!reply.ok) return fail("Gemini Live token mint failed", reply.status === 429 ? 429 : 502);
      const body: unknown = await reply.json();
      if (!isObject(body) || typeof body.name !== "string" || !body.name.startsWith("auth_tokens/")) {
        return fail("Invalid Gemini Live token response", 502);
      }
      return json({ token: body.name, model: liveModel, expiresAt });
    } catch {
      return fail("Gemini request failed", 502);
    }
  };
}

function limit(name: string, fallback: number) {
  const value = Number(process.env[name] ?? fallback);
  if (!Number.isSafeInteger(value) || value < 0) throw new Error(`Invalid ${name}`);
  return value;
}

if (import.meta.main) {
  const env = process.env;
  const cloud = !!env.K_SERVICE;
  const projectId = env.FIREBASE_PROJECT_ID ?? "";
  const firestoreProject = env.FIRESTORE_PROJECT_ID ?? projectId;
  if (cloud && (!projectId || !firestoreProject || env.JWKS_URL)) {
    throw new Error("Cloud Run requires project IDs and the Google JWKS");
  }
  const server = Bun.serve({
    hostname: cloud ? "0.0.0.0" : (env.HOST ?? "127.0.0.1"),
    port: Number(env.PORT ?? 8080),
    idleTimeout: 120,
    maxRequestBodySize: 8 * 1024 * 1024,
    fetch: gateway({
      firebase: { projectId, apiKey: env.FIREBASE_API_KEY ?? "", authDomain: env.FIREBASE_AUTH_DOMAIN ?? "" },
      jwksURL: new URL(env.JWKS_URL ?? googleJWKS),
      quota: cloud || env.FIRESTORE_PROJECT_ID ? new FirestoreQuota(firestoreProject) : new MemoryQuota(),
      invites: cloud || env.FIRESTORE_PROJECT_ID ? new FirestoreInvites(firestoreProject) : new MemoryInvites(),
      owners: new Set((env.OWNER_EMAILS ?? "").split(",").map((email) => email.trim().toLowerCase()).filter(Boolean)),
      limits: {
        live: limit("LIVE_SESSIONS_PER_DAY", 10),
        generate: limit("GENERATE_CALLS_PER_DAY", 100),
        invite: limit("INVITES_PER_DAY", 5),
        email: limit("EMAILS_PER_ADDRESS_PER_DAY", 5),
        emailCaller: limit("EMAILS_PER_CALLER_PER_DAY", 20),
      },
      apiKey: env.GEMINI_API_KEY?.trim(),
      mail: env.RESEND_API_KEY ? {
        link: (email, continueUrl) => signInLink(projectId, email, continueUrl),
        send: (to, message) => sendMail(env.RESEND_API_KEY!.trim(), to, message),
      } : undefined,
    }),
  });
  console.log(`Friday gateway listening on ${server.port}`);
}

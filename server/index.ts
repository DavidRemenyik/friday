import { createRemoteJWKSet, jwtVerify } from "jose";
import { FirestoreInvites, FirestoreQuota, MemoryInvites, MemoryQuota } from "./quota";
import type { Invites, Meter, Quota } from "./quota";
import { inviteMail, sendMail, signInLink, signInMail } from "./email";
import type { Mail } from "./email";
import { signInPage } from "./signin";
import type { FirebaseConfig } from "./signin";

const googleJWKS = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken%40system.gserviceaccount.com";
const gemini = "https://generativelanguage.googleapis.com";
const liveModel = "gemini-3.8-live";
const generateModels = new Set(["gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.5-flash-lite"]);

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
const site = "https://friday.vastveit.dev";
const fromSite = {
  "access-control-allow-origin": site,
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-allow-headers": "authorization, content-type",
  "access-control-max-age": "86400",
  vary: "origin",
};
const sitePaths = new Set(["/v1/email-link", "/v1/access", "/v1/invites", "/v1/invites/send"]);
const open = (response: Response, headers: Record<string, string> = cors) => {
  for (const [name, value] of Object.entries(headers)) response.headers.set(name, value);
  return response;
};
const origin = (request: Request) => {
  const url = new URL(request.url);
  if (url.hostname !== "localhost" && url.hostname !== "127.0.0.1") url.protocol = "https:";
  return url.origin;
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
  readonly allowance: number;
  readonly limits: Readonly<Record<Meter, number>>;
  readonly apiKey?: string;
  readonly upstream?: typeof fetch;
  readonly mail?: {
    link(email: string, continueUrl: string): Promise<string>;
    send(to: string, message: Mail, replyTo?: string): Promise<void>;
  };
};

export function gateway(config: Gateway) {
  const verify = firebaseVerifier(config.firebase.projectId, config.jwksURL);
  const upstream = config.upstream ?? fetch;
  const approvedUntil = new Map<string, number>();
  const allowed = async (email: string | null) => {
    if (!email) return false;
    if (config.owners.has(email) || (approvedUntil.get(email) ?? 0) > Date.now()) return true;
    if (!(await config.invites.lookup(email))?.approved) return false;
    approvedUntil.set(email, Date.now() + 5 * 60_000);
    return true;
  };
  const waitlisted = "Friday Cloud is invite-only and you're on the list. We'll email you when you're in.";
  const allowance = (email: string) => config.owners.has(email) ? null : config.allowance;
  const inviteList = async (email: string) => {
    const sent = await config.invites.sent(email);
    const statuses = await Promise.all(sent.map((invitee) => config.invites.lookup(invitee)));
    const limit = allowance(email);
    return json({
      left: limit === null ? null : Math.max(0, limit - sent.length),
      sent: sent.map((invitee, index) => ({ email: invitee, joined: statuses[index]?.joined ?? false })),
    });
  };
  const sendInvite = async (request: Request, inviter: string) => {
    const input = await readJSON(request);
    const invitee = isObject(input) && typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    if (invitee.length > 254 || !emailShape.test(invitee)) return fail("Expected an email address", 400);
    if (invitee === inviter || config.owners.has(invitee) || (await config.invites.lookup(invitee))?.approved) {
      return fail(`${invitee} already has Friday Cloud`, 409);
    }
    if (!config.mail) return fail("Email is not configured", 503);
    if (!await config.invites.grant(inviter, invitee, allowance(inviter))) return fail("You have no invites left", 403);
    try {
      await config.mail.send(invitee, inviteMail(invitee, inviter), inviter);
    } catch (error) {
      console.error(`invite: ${error instanceof Error ? error.message : String(error)}`);
      return fail("The invite is saved, but the email didn't go out. Ask them to sign in at friday.vastveit.dev.", 502);
    }
    return inviteList(inviter);
  };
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
    const page = new URL(!state && request.headers.get("origin") === site ? `${site}/account` : `${origin(request)}/signin`);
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

  const handle = async (request: Request) => {
    const path = new URL(request.url).pathname;
    if (request.method === "GET" && path === "/health") return json({ ok: true });
    if (request.method === "GET" && path === "/source") return Response.redirect("https://github.com/kristianvast/friday", 302);
    if (request.method === "GET" && path === "/signin") return signInPage(config.firebase, origin(request));
    if (request.method === "POST" && path === "/v1/email-link") return emailLink(request);
    if (path === "/v1/invite") {
      if (request.method === "OPTIONS") return open(new Response(null, { status: 204 }));
      if (request.method === "POST") return open(await invite(request));
    }
    const meter = path === "/v1/live-token" ? "live" : path === "/v1/generate" ? "generate" : null;
    const signedIn = meter !== null || ["/v1/access", "/v1/invites", "/v1/invites/send"].includes(path);
    if (!signedIn || request.method !== "POST") return fail("Not found", 404);
    const caller = await verify(request);
    if (!caller) return fail("Invalid or missing Firebase ID token", 401);
    const email = caller.email;
    if (!email) return fail("Sign in with a verified email address", 403);
    let access: boolean;
    try {
      access = await allowed(email);
    } catch {
      return fail("Invite store unavailable", 503);
    }
    if (path === "/v1/access") {
      if (access) {
        if (!config.owners.has(email)) {
          try {
            const status = await config.invites.lookup(email);
            if (status && !status.joined) await config.invites.joined(email);
          } catch (error) {
            console.error(`access: ${error instanceof Error ? error.message : String(error)}`);
          }
        }
        return json({ email, access: "approved" });
      }
      try {
        if (await config.quota.take(caller.uid, "invite", config.limits.invite)) {
          await config.invites.add({ email });
        }
      } catch {
        return fail("Invite store unavailable", 503);
      }
      return json({ email, access: "waitlist" });
    }
    if (!access) return fail(waitlisted, 403);
    if (!meter) {
      try {
        return path === "/v1/invites" ? await inviteList(email) : await sendInvite(request, email);
      } catch {
        return fail("Invite store unavailable", 503);
      }
    }
    const uid = caller.uid;
    if (!config.apiKey) return fail("Gemini API key is not configured", 503);

    let generation: { model: string; body: Record<string, unknown>; stream: boolean } | undefined;
    if (meter === "generate") {
      const input: unknown = await request.json().catch(() => null);
      if (!isObject(input) || typeof input.model !== "string" || !generateModels.has(input.model) ||
          !isObject(input.body) || (input.stream !== undefined && typeof input.stream !== "boolean")) {
        return fail("Expected an allowlisted model and a JSON body", 400);
      }
      generation = { model: input.model, body: input.body, stream: input.stream === true };
    }
    try {
      if (!await config.quota.take(uid, meter, config.limits[meter])) {
        return fail("Daily quota exceeded (resets at midnight UTC)", 429);
      }
    } catch {
      return fail("Quota store unavailable", 503);
    }
    try {
      if (generation?.stream) {
        const reply = await send(`v1beta/models/${generation.model}:streamGenerateContent?alt=sse`, generation.body);
        if (!reply.ok || !reply.body) return json(await reply.json(), reply.ok ? 502 : reply.status);
        return new Response(reply.body, { headers: { "content-type": "text/event-stream", "cache-control": "no-store" } });
      }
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

  return async (request: Request) => {
    if (!sitePaths.has(new URL(request.url).pathname)) return handle(request);
    if (request.method === "OPTIONS") return open(new Response(null, { status: 204 }), fromSite);
    return open(await handle(request), fromSite);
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
      allowance: limit("INVITES_PER_USER", 3),
      owners: new Set((env.OWNER_EMAILS ?? "").split(/[,;]/).map((email) => email.trim().toLowerCase()).filter(Boolean)),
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
        send: (to, message, replyTo) => sendMail(env.RESEND_API_KEY!.trim(), to, message, replyTo),
      } : undefined,
    }),
  });
  console.log(`Friday gateway listening on ${server.port}`);
}

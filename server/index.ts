import { createRemoteJWKSet, jwtVerify } from "jose";
import { FirestoreQuota, MemoryQuota } from "./quota";
import type { Meter, Quota } from "./quota";
import { signInPage } from "./signin";
import type { FirebaseConfig } from "./signin";

const googleJWKS = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken%40system.gserviceaccount.com";
const gemini = "https://generativelanguage.googleapis.com";
const liveModel = "gemini-3.8-live";
const generateModels = new Set(["gemini-3.8-flash", "gemini-3.5-flash-lite"]);

export function firebaseVerifier(project: string, jwksURL: URL) {
  const jwks = createRemoteJWKSet(jwksURL);
  return async (request: Request): Promise<string | null> => {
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
      return payload.sub;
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

type Gateway = {
  readonly firebase: FirebaseConfig;
  readonly jwksURL: URL;
  readonly quota: Quota;
  readonly limits: Readonly<Record<Meter, number>>;
  readonly apiKey?: string;
  readonly upstream?: typeof fetch;
};

export function gateway(config: Gateway) {
  const verify = firebaseVerifier(config.firebase.projectId, config.jwksURL);
  const upstream = config.upstream ?? fetch;
  const send = (path: string, body: unknown) => upstream(`${gemini}/${path}`, {
    method: "POST",
    headers: { "x-goog-api-key": config.apiKey ?? "", "content-type": "application/json" },
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(100_000),
  });

  return async (request: Request) => {
    const path = new URL(request.url).pathname;
    if (request.method === "GET" && path === "/healthz") return json({ ok: true });
    if (request.method === "GET" && path === "/signin") return signInPage(config.firebase);
    const meter = path === "/v1/live-token" ? "live" : path === "/v1/generate" ? "generate" : null;
    if (!meter || request.method !== "POST") return fail("Not found", 404);
    const uid = await verify(request);
    if (!uid) return fail("Invalid or missing Firebase ID token", 401);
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
      limits: { live: limit("LIVE_SESSIONS_PER_DAY", 10), generate: limit("GENERATE_CALLS_PER_DAY", 100) },
      apiKey: env.GEMINI_API_KEY?.trim(),
    }),
  });
  console.log(`Friday gateway listening on ${server.port}`);
}

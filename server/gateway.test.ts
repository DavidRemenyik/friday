import { afterAll, beforeAll, expect, test } from "bun:test";
import { exportJWK, generateKeyPair, SignJWT } from "jose";
import type { Mail } from "./email";
import { gateway } from "./index";
import { MemoryInvites, MemoryQuota } from "./quota";

const projectId = "friday-local";
const issuer = `https://securetoken.google.com/${projectId}`;
const keys = await generateKeyPair("RS256");
const { privateKey: unrelated } = await generateKeyPair("RS256");
const jwk = { ...await exportJWK(keys.publicKey), kid: "local", alg: "RS256" };
const streamed = 'data: {"candidates":[{"content":{"parts":[{"text":"ans"}]}}]}\r\n\r\ndata: {"candidates":[{"content":{"parts":[{"text":"wer"}]}}]}\r\n\r\n';
const upstream = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  async fetch(request) {
    const path = new URL(request.url).pathname;
    if (path === "/jwks") return Response.json({ keys: [jwk] });
    if (request.method !== "POST" || request.headers.get("x-goog-api-key") !== "test-value") {
      return Response.json({ error: { message: "Wrong upstream method or auth" } }, { status: 400 });
    }
    const body = await request.json();
    if (path === "/v1beta/auth_tokens" && body.uses === 1 &&
        body.bidiGenerateContentSetup?.model === "models/gemini-3.8-live" &&
        body.fieldMask === "model,generationConfig.responseModalities" &&
        body.bidiGenerateContentSetup.generationConfig?.responseModalities?.[0] === "AUDIO" &&
        Math.abs(Date.parse(body.expireTime) - Date.now() - 1_800_000) < 5000 &&
        Math.abs(Date.parse(body.newSessionExpireTime) - Date.now() - 60_000) < 5000) {
      return Response.json({ name: "auth_tokens/test-ephemeral" });
    }
    if (path === "/v1beta/models/gemini-3.8-flash:generateContent" && body.contents?.[0] === "test prompt") {
      return Response.json({ candidates: [{ content: { parts: [{ text: "answer" }] } }] });
    }
    if (path === "/v1beta/models/gemini-4-hydrogen:streamGenerateContent" && body.contents?.[0] === "test prompt") {
      return new Response(streamed, { headers: { "content-type": "text/event-stream" } });
    }
    return Response.json({ error: { message: "Unexpected upstream payload" } }, { status: 400 });
  },
});
const config = {
  firebase: { apiKey: "public-test-value", authDomain: "test.firebaseapp.com", projectId },
  jwksURL: new URL("/jwks", upstream.url),
  limits: { live: 1, generate: 1, invite: 2, email: 2, emailCaller: 10 },
  upstream: Object.assign(
    (input: Parameters<typeof fetch>[0], init?: RequestInit) => fetch(new URL(new URL(String(input)).pathname, upstream.url), init),
    { preconnect: fetch.preconnect },
  ),
};
const invites = new MemoryInvites();
for (const name of ["alice", "bob", "generate-user", "stream-user"]) invites.approvals.add(`${name}@example.com`);
const sent: ({ to: string; replyTo?: string } & Mail)[] = [];
const mail = {
  link: async (email: string, continueUrl: string) =>
    `https://friday-local.firebaseapp.com/__/auth/action?apiKey=web-key&mode=signIn&oobCode=code-${encodeURIComponent(email)}&continueUrl=${encodeURIComponent(continueUrl)}&lang=en`,
  send: async (to: string, message: Mail, replyTo?: string) => { sent.push({ to, replyTo, ...message }); },
};
const server = (apiKey?: string) => Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  fetch: gateway({ ...config, quota: new MemoryQuota(), invites, owners: new Set(["owner@example.com"]), allowance: 2, apiKey,
    mail: apiKey ? mail : undefined }),
});
const keyed = server("test-value");
const unkeyed = server();

function sign(subject: string, audience = projectId, expiresIn = 3600, correctKey = true, verified = true) {
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({ auth_time: now, email: `${subject}@Example.com`, email_verified: verified })
    .setProtectedHeader({ alg: "RS256", kid: "local" })
    .setIssuedAt(now)
    .setIssuer(issuer)
    .setAudience(audience)
    .setSubject(subject)
    .setExpirationTime(now + expiresIn)
    .sign(correctKey ? keys.privateKey : unrelated);
}

const post = (base: URL, path: string, token?: string, body?: unknown) => fetch(new URL(path, base), {
  method: "POST",
  headers: {
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
    ...(body ? { "content-type": "application/json" } : {}),
  },
  body: body ? JSON.stringify(body) : undefined,
});
const live = "/v1/live-token";
const generate = "/v1/generate";
let alice: string;
let bob: string;

beforeAll(async () => {
  [alice, bob] = await Promise.all([sign("alice"), sign("bob")]);
});

afterAll(async () => {
  await Promise.all([keyed.stop(true), unkeyed.stop(true), upstream.stop(true)]);
});

test("health, source and sign-in are served without credentials", async () => {
  const health = await fetch(new URL("/health", unkeyed.url));
  const signin = await fetch(new URL("/signin", unkeyed.url));
  const source = await fetch(new URL("/source", unkeyed.url), { redirect: "manual" });
  expect(source.status).toBe(302);
  expect(source.headers.get("location")).toBe("https://github.com/kristianvast/friday");
  expect(health.status).toBe(200);
  expect(await health.json()).toEqual({ ok: true });
  expect(signin.status).toBe(200);
  expect(signin.headers.get("content-type")).toContain("text/html");
  expect(await signin.text()).toContain("public-test-value");
});

test("invite requests need no sign-in, answer the browser preflight, validate input and are capped per caller", async () => {
  const invite = "/v1/invite";
  const from = (address: string, body: unknown) => fetch(new URL(invite, unkeyed.url), {
    method: "POST",
    headers: { "content-type": "application/json", "x-forwarded-for": `10.0.0.1, ${address}` },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
  const preflight = await fetch(new URL(invite, unkeyed.url), { method: "OPTIONS" });
  expect(preflight.status).toBe(204);
  expect(preflight.headers.get("access-control-allow-origin")).toBe("*");

  for (const bad of ["not json", {}, { email: "no-at-sign" }, { email: "a@b" }, { email: "a@b.co", github: "bad name" },
    { email: `${"x".repeat(2000)}@b.co` }]) {
    expect((await from("1.1.1.1", bad)).status).toBe(400);
  }
  expect(invites.entries.size).toBe(0);

  const accepted = await from("2.2.2.2", { email: " Maya@Example.com ", github: "maya-dev" });
  expect(accepted.status).toBe(200);
  expect(accepted.headers.get("access-control-allow-origin")).toBe("*");
  expect(await accepted.json()).toEqual({ ok: true });
  expect((await from("2.2.2.2", { email: "maya@example.com" })).status).toBe(200);
  expect((await from("2.2.2.2", { email: "third@example.com" })).status).toBe(429);
  expect((await from("3.3.3.3", { email: "jonas@example.com" })).status).toBe(200);
  expect([...invites.entries.values()]).toEqual([{ email: "maya@example.com" }, { email: "jonas@example.com" }]);
});

test("email sign-in links go out through the mailer to /signin with the app state, escaped and capped per address", async () => {
  const send = (base: URL, body: unknown) => fetch(new URL("/v1/email-link", base), {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body),
  });
  expect((await send(unkeyed.url, { email: "a@b.co" })).status).toBe(503);
  for (const bad of [{}, { email: "nope" }, { email: "a@b.co", state: "short" }]) {
    expect((await send(keyed.url, bad)).status).toBe(400);
  }
  const state = "ab".repeat(32);
  const accepted = await send(keyed.url, { email: " Mail<x>@Example.com ", state });
  expect(accepted.status).toBe(200);
  const [message] = sent;
  expect(message?.to).toBe("mail<x>@example.com");
  expect(message?.html).toContain("mail&#60;x&#62;@example.com");
  expect(message?.html).not.toContain("<x>");
  const link = new URL(/Sign in: (\S+)/.exec(message?.text ?? "")?.[1] ?? "");
  expect(link.origin).toBe(new URL(keyed.url).origin);
  expect(link.pathname).toBe("/signin");
  expect(Object.fromEntries(link.searchParams)).toEqual({
    apiKey: "web-key", mode: "signIn", oobCode: "code-mail<x>@example.com", lang: "en", state,
  });
  expect((await send(keyed.url, { email: "mail<x>@example.com" })).status).toBe(200);
  expect((await send(keyed.url, { email: "mail<x>@example.com" })).status).toBe(429);
  expect(sent.length).toBe(2);
});

test("the website's account page calls the gateway across origins and its sign-in links return to /account", async () => {
  const site = "https://friday.vastveit.dev";
  const page = await (await fetch(new URL("/signin", keyed.url))).text();
  expect(page).toContain(`const api = ${JSON.stringify(new URL(keyed.url).origin)};`);
  const preflight = await fetch(new URL("/v1/access", keyed.url), { method: "OPTIONS" });
  expect(preflight.status).toBe(204);
  expect(preflight.headers.get("access-control-allow-origin")).toBe(site);
  expect(preflight.headers.get("access-control-allow-headers")).toContain("authorization");
  const unsigned = await post(keyed.url, "/v1/invites");
  expect(unsigned.status).toBe(401);
  expect(unsigned.headers.get("access-control-allow-origin")).toBe(site);
  expect((await fetch(new URL(live, keyed.url), { method: "OPTIONS" })).headers.get("access-control-allow-origin")).toBeNull();
  const before = sent.length;
  const reply = await fetch(new URL("/v1/email-link", keyed.url), {
    method: "POST", headers: { "content-type": "application/json", origin: site }, body: JSON.stringify({ email: "site@example.com" }),
  });
  expect(reply.status).toBe(200);
  const link = new URL(/Sign in: (\S+)/.exec(sent[before]?.text ?? "")?.[1] ?? "");
  expect(link.origin + link.pathname).toBe(`${site}/account`);
  expect(link.searchParams.get("oobCode")).toBe("code-site@example.com");
});

test.each(["missing", "garbage", "expired", "wrong audience", "wrong signature"])("rejects %s JWT before looking for a Gemini key", async (kind) => {
  const token = kind === "missing" ? undefined : kind === "garbage" ? "garbage" :
    kind === "expired" ? await sign("alice", projectId, -60) :
    kind === "wrong audience" ? await sign("alice", "other-project") :
    await sign("alice", projectId, 3600, false);
  const result = await post(unkeyed.url, live, token);
  expect(result.status).toBe(401);
});

test("valid signed JWT reaches the missing-key gate on both POSTs", async () => {
  for (const path of [live, generate]) {
    const response = await post(unkeyed.url, path, alice);
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ error: { message: "Gemini API key is not configured" } });
  }
});

test("only approved, verified emails and owners reach Gemini; others are told they are on the list", async () => {
  const waiting = await post(keyed.url, live, await sign("stranger"));
  expect(waiting.status).toBe(403);
  expect((await waiting.json()).error.message).toContain("on the list");
  expect((await post(keyed.url, generate, await sign("stranger"), { model: "gemini-3.8-flash", body: {} })).status).toBe(403);
  expect((await post(keyed.url, live, await sign("alice", projectId, 3600, true, false))).status).toBe(403);
  expect((await post(keyed.url, live, await sign("owner"))).status).toBe(200);
});

test("access reports approval and puts unapproved callers on the waitlist", async () => {
  const access = "/v1/access";
  expect((await post(unkeyed.url, access)).status).toBe(401);
  const approved = await post(unkeyed.url, access, await sign("alice"));
  expect(await approved.json()).toEqual({ email: "alice@example.com", access: "approved" });
  const waiting = await post(unkeyed.url, access, await sign("newcomer"));
  expect(await waiting.json()).toEqual({ email: "newcomer@example.com", access: "waitlist" });
  expect(invites.entries.get("newcomer@example.com")).toEqual({ email: "newcomer@example.com" });
  expect(invites.approvals.has("newcomer@example.com")).toBe(false);
});

test("only one concurrent mint succeeds per UID, and another UID can mint", async () => {
  const requests = await Promise.all([post(keyed.url, live, alice), post(keyed.url, live, alice)]);
  expect(requests.map((response) => response.status).sort()).toEqual([200, 429]);
  const success = requests.find((response) => response.ok);
  expect(await success?.json()).toEqual({
    token: "auth_tokens/test-ephemeral", model: "gemini-3.8-live", expiresAt: expect.any(String),
  });
  expect((await post(keyed.url, live, bob)).status).toBe(200);
});

test("generation allowlists models, forwards the body and meters independently of Live", async () => {
  const token = await sign("generate-user");
  expect((await post(keyed.url, live, token)).status).toBe(200);
  const body = { contents: ["test prompt"] };
  expect((await post(keyed.url, generate, token, { model: "gemini-3.8-live", body })).status).toBe(400);
  const allowed = { model: "gemini-3.8-flash", body };
  const response = await post(keyed.url, generate, token, allowed);
  expect(response.status).toBe(200);
  expect(await response.json()).toEqual({ candidates: [{ content: { parts: [{ text: "answer" }] } }] });
  expect((await post(keyed.url, generate, token, allowed)).status).toBe(429);
});

test("generation streams server-sent events when asked", async () => {
  const token = await sign("stream-user");
  const body = { contents: ["test prompt"] };
  expect((await post(keyed.url, generate, token, { model: "gemini-4-hydrogen", body, stream: "yes" })).status).toBe(400);
  const response = await post(keyed.url, generate, token, { model: "gemini-4-hydrogen", body, stream: true });
  expect(response.status).toBe(200);
  expect(response.headers.get("content-type")).toBe("text/event-stream");
  expect(await response.text()).toBe(streamed);
});

test("Cloud users invite up to their allowance; invitees get Friday Cloud, show as joined, and owners are unlimited", async () => {
  const list = async (token: string) => post(keyed.url, "/v1/invites", token);
  const invite = (token: string, email: string) => post(keyed.url, "/v1/invites/send", token, { email });
  expect((await list(await sign("waiting-user"))).status).toBe(403);
  invites.approvals.add("inviter@example.com");
  const inviter = await sign("inviter");
  expect(await (await list(inviter)).json()).toEqual({ left: 2, sent: [] });
  expect((await invite(inviter, "nope")).status).toBe(400);
  expect((await invite(inviter, "inviter@example.com")).status).toBe(409);
  expect((await invite(inviter, "alice@example.com")).status).toBe(409);
  const first = await invite(inviter, " Friend1@Example.com ");
  expect(first.status).toBe(200);
  expect(await first.json()).toEqual({ left: 1, sent: [{ email: "friend1@example.com", joined: false }] });
  const mail = sent.at(-1);
  expect(mail?.to).toBe("friend1@example.com");
  expect(mail?.replyTo).toBe("inviter@example.com");
  expect(mail?.subject).toBe("inviter@example.com invited you to Friday");
  expect(await (await post(keyed.url, "/v1/access", await sign("friend1"))).json()).toEqual({ email: "friend1@example.com", access: "approved" });
  expect((await (await list(inviter)).json()).sent).toEqual([{ email: "friend1@example.com", joined: true }]);
  expect((await invite(inviter, "friend2@example.com")).status).toBe(200);
  const over = await invite(inviter, "friend3@example.com");
  expect(over.status).toBe(403);
  expect((await over.json()).error.message).toBe("You have no invites left");
  expect(await invites.lookup("friend3@example.com")).toBeNull();
  expect((await list(await sign("friend1"))).status).toBe(200);
  const owner = await sign("owner");
  for (const name of ["o1", "o2", "o3"]) expect((await invite(owner, `${name}@example.com`)).status).toBe(200);
  expect((await (await list(owner)).json()).left).toBeNull();
});

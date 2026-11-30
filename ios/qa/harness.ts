import { exportJWK, generateKeyPair, SignJWT } from "../../server/node_modules/jose";
import { gateway, firebaseVerifier } from "../../server/index";
import { contextService, localAttestor, localKMS, MemoryClients, MemoryGrants, MemoryVault } from "../../server/context";
import { MemoryInvites, MemoryQuota } from "../../server/quota";

const projectId = "friday-local";
const port = Number(process.env.PORT_BASE ?? 8800);
const keys = await generateKeyPair("RS256");
const jwk = { ...await exportJWK(keys.publicKey), kid: "local", alg: "RS256" };
const now = Math.floor(Date.now() / 1000);
const token = await new SignJWT({ auth_time: now, email: "qa@example.com", email_verified: true })
  .setProtectedHeader({ alg: "RS256", kid: "local" }).setIssuedAt(now).setIssuer(`https://securetoken.google.com/${projectId}`)
  .setAudience(projectId).setSubject("qa-uid").setExpirationTime(now + 6 * 3600).sign(keys.privateKey);

const answer = `## Your day\n\nYou have **two things** on Today, and one is done.\n\n- Ship the iPhone app\n- ~~Book the ferry~~\n\n| Item | State |\n|---|---|\n| iPhone app | open |\n| Ferry | done |\n\n\`\`\`swift\nlet friday = "on your phone"\nprint(friday)\n\`\`\`\n\n> Saved on your Mac, read from here.`;
const long = answer + "\n\n" +
  Array.from({ length: 30 }, (_, i) => `Paragraph ${i + 1}: Friday keeps one memory for the Mac and the phone, so a long answer like this one should scroll smoothly while it streams.`).join("\n\n");
const encoder = new TextEncoder();
const sse = (value: unknown) => encoder.encode(`data: ${JSON.stringify(value)}\r\n\r\n`);
const tone = Buffer.from(Int16Array.from({ length: 24000 * 0.8 }, (_, i) => Math.round(Math.sin(2 * Math.PI * 440 * i / 24000) * 9000)).buffer);
const upstream = Bun.serve<{ inputs: number }>({
  hostname: "127.0.0.1", port, idleTimeout: 120,
  async fetch(request, server) {
    const path = new URL(request.url).pathname;
    if (path === "/jwks") return Response.json({ keys: [jwk] });
    if (path === "/live" && server.upgrade(request, { data: { inputs: 0 } })) return;
    const body = await request.json() as any;
    const last = body.contents.at(-1);
    const asked = (last.parts ?? []).map((part: any) => part.text ?? "").join(" ").toLowerCase();
    const called = (last.parts ?? []).some((part: any) => part.functionResponse);
    return new Response(new ReadableStream({
      async start(controller) {
        if (!called && asked.includes("question")) {
          controller.enqueue(sse({
            candidates: [{
              content: {
                role: "model",
                parts: [{
                  functionCall: {
                    name: "ask_question",
                    args: {
                      title: "Quick preference",
                      questions: [{
                        id: "approach",
                        header: "Approach",
                        question: "How should we roll out the change?",
                        multi_select: false,
                        options: [
                          { label: "Ship now", description: "Deploy directly to TestFlight" },
                          { label: "Stage first", description: "Run one more simulator pass first" },
                        ],
                      }],
                    },
                  },
                }],
              },
            }],
          }));
        } else if (!called && asked.includes("on my mac")) {
          controller.enqueue(sse({ candidates: [{ content: { role: "model", parts: [{ functionCall: { name: "friday_mac_task", args: { text: "Open the ferry timetable" } } }] } }] }));
        } else if (!called && asked.includes("today")) {
          controller.enqueue(sse({ candidates: [{ content: { role: "model", parts: [{ functionCall: { name: "friday_today", args: {} } }] } }] }));
        } else {
          const questionReply = (last.parts ?? []).find((part: any) => part.functionResponse?.name === "ask_question")?.functionResponse?.response;
          const text = questionReply
            ? (questionReply.status === "cancelled"
              ? "Okay, skipped the question."
              : `Got it — recorded your answer: ${JSON.stringify(questionReply.answers ?? {})}${questionReply.text ? ` (${questionReply.text})` : ""}.`)
            : asked.includes("short") ? "Short answer: **yes**." : asked.includes("long") ? long : answer;
          for (let at = 0; at < text.length; at += 24) {
            controller.enqueue(sse({ candidates: [{ content: { role: "model", parts: [{ text: text.slice(at, at + 24) }] } }] }));
            await Bun.sleep(Number(process.env.CHUNK_MS ?? 25));
          }
        }
        controller.enqueue(sse({ candidates: [{ content: { role: "model", parts: [] }, finishReason: "STOP" }], usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 10 } }));
        controller.close();
      },
    }), { headers: { "content-type": "text/event-stream" } });
  },
  websocket: {
    message(socket, raw) {
      const message = JSON.parse(String(raw));
      const send = (value: unknown) => socket.send(JSON.stringify(value));
      if (message.setup) {
        console.log("live setup", JSON.stringify({ model: message.setup.model, tools: message.setup.tools?.[0]?.functionDeclarations?.length ?? 0,
          inputAudioTranscription: !!message.setup.inputAudioTranscription, outputAudioTranscription: !!message.setup.outputAudioTranscription }));
        send({ setupComplete: {} });
      }
      if (message.toolResponse) console.log("live toolResponse", message.toolResponse.functionResponses?.length);
      if (!message.realtimeInput?.audio) return;
      socket.data.inputs += 1;
      if (socket.data.inputs % 50 === 1) console.log("live realtimeInput audio", socket.data.inputs, message.realtimeInput.audio.mimeType, Buffer.from(message.realtimeInput.audio.data, "base64").length, "bytes");
      if (socket.data.inputs !== 1) return;
      send({ serverContent: { inputTranscription: { text: "What's on my list today?" } } });
      for (let at = 0; at < tone.length; at += 9600) {
        send({ serverContent: { modelTurn: { parts: [{ inlineData: { mimeType: "audio/pcm;rate=24000", data: tone.subarray(at, at + 9600).toString("base64") } }] } } });
      }
      send({ serverContent: { outputTranscription: { text: "Hello from Friday" } } });
      send({ serverContent: { turnComplete: true }, usageMetadata: { promptTokenCount: 100, promptTokensDetails: [{ modality: "AUDIO", tokenCount: 100 }],
        responseTokenCount: 20, responseTokensDetails: [{ modality: "AUDIO", tokenCount: 20 }] } });
    },
    close(socket) {
      console.log("live closed after", socket.data.inputs, "realtimeInput audio messages");
    },
  },
});
const jwksURL = new URL("/jwks", upstream.url);
const invites = new MemoryInvites();
invites.approvals.add("qa@example.com");
const firebase = { apiKey: "public-test-value", authDomain: "test.firebaseapp.com", projectId };
const pushTokens: unknown[] = [];
const agentEvents = new Map<string, Record<string, unknown>>();
if (process.env.SEED_AGENT_EVENT === "1") {
  agentEvents.set("qa-agent-q1", {
    id: "qa-agent-q1",
    kind: "agent_question",
    agent: "omo",
    sessionId: "sess-qa-1",
    sessionTitle: "FRIDAY",
    cwd: "/Users/kristianvastveit/projects/FRIDAY",
    surface: "ios",
    preview: "Which caching strategy should we use for offline chats?",
    summary: "The agent paused before editing ChatStore and wants your call on offline persistence.",
    questions: [{
      id: "cache",
      header: "Storage",
      question: "Which caching strategy should we use for offline chats?",
      multiSelect: false,
      options: [
        { label: "SQLite WAL", description: "Fast incremental queries and atomic writes" },
        { label: "JSON per chat", description: "Simple files, easy to inspect and sync" },
      ],
    }],
    createdAt: now,
  });
}

const gw = gateway({
  firebase, jwksURL, quota: new MemoryQuota(), invites, owners: new Set(), allowance: 3, budget: 3_000_000,
  limits: { invite: 5, email: 5, emailCaller: 20 }, apiKey: "test-value",
  liveURL: new URL("/live", upstream.url).href.replace(/^http/, "ws"),
  upstream: Object.assign((input: Parameters<typeof fetch>[0], init?: RequestInit) => fetch(new URL(new URL(String(input)).pathname, upstream.url), init),
    { preconnect: fetch.preconnect }),
});
Bun.serve({
  hostname: "127.0.0.1", port: port + 1, idleTimeout: 120,
  websocket: gw.websocket,
  async fetch(request, server) {
    const pathname = new URL(request.url).pathname;
    if (pathname === "/v1/push/register" && request.method === "POST") {
      const body = await request.json();
      pushTokens.push(body);
      console.log("push register", JSON.stringify(body));
      return Response.json({ ok: true });
    }
    if (pathname === "/v1/push/send" && request.method === "POST") {
      const body = await request.json();
      console.log("push send", JSON.stringify(body));
      return Response.json({ ok: true, sent: pushTokens.length });
    }
    return gw.fetch(request, server);
  },
});
const base = `http://127.0.0.1:${port + 2}`;
const kms = await localKMS();
const attestor = await localAttestor(`sha256:${"a".repeat(64)}`);
const service = contextService({
  base, firebase, verify: firebaseVerifier(projectId, jwksURL), invites, owners: new Set(), vault: new MemoryVault(),
  grants: new MemoryGrants(), clients: new MemoryClients(), kms, attest: attestor.attest, tls: () => "",
});
Bun.serve({
  hostname: "127.0.0.1", port: port + 2, idleTimeout: 120,
  async fetch(request) {
    const pathname = new URL(request.url).pathname;
    if (pathname === "/v1/context/events" && request.method === "GET") {
      return Response.json({ events: Array.from(agentEvents.values()) });
    }
    if (pathname === "/v1/context/events" && request.method === "POST") {
      const event = await request.json() as Record<string, unknown>;
      const id = String(event.id ?? crypto.randomUUID());
      agentEvents.set(id, { ...event, id });
      return Response.json({ ok: true, id });
    }
    const replyMatch = pathname.match(/^\/v1\/context\/events\/([^/]+)\/reply$/);
    if (replyMatch && request.method === "POST") {
      const id = decodeURIComponent(replyMatch[1]);
      const reply = await request.json();
      console.log("agent event reply", id, JSON.stringify(reply));
      agentEvents.delete(id);
      return Response.json({ ok: true });
    }
    const itemMatch = pathname.match(/^\/v1\/context\/events\/([^/]+)$/);
    if (itemMatch && request.method === "DELETE") {
      const id = decodeURIComponent(itemMatch[1]);
      agentEvents.delete(id);
      return Response.json({ ok: true });
    }
    return service.fetch(request);
  },
});

const call = (method: string, path: string, body?: unknown) => fetch(base + path, {
  method, headers: { authorization: `Bearer ${token}`, ...(body ? { "content-type": "application/json" } : {}) },
  body: body ? JSON.stringify(body) : undefined,
});
const key = await crypto.subtle.importKey("raw", crypto.getRandomValues(new Uint8Array(32)), "AES-GCM", true, ["encrypt"]);
const { publicKey } = await (await fetch(`${base}/v1/context/attest?nonce=${Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url")}`)).json() as any;
const rsa = await crypto.subtle.importKey("spki", Buffer.from(publicKey.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64"),
  { name: "RSA-OAEP", hash: "SHA-256" }, false, ["encrypt"]);
const wrapped = Buffer.from(await crypto.subtle.encrypt({ name: "RSA-OAEP" }, rsa, await crypto.subtle.exportKey("raw", key))).toString("base64");
console.log("key", (await call("PUT", "/v1/context/key", { wrapped })).status);
const seal = async (id: string, value: unknown) => {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: encoder.encode(`qa-uid|${id}`) }, key, encoder.encode(JSON.stringify(value)));
  return { id, data: Buffer.concat([iv, new Uint8Array(sealed)]).toString("base64") };
};
const records: Record<string, unknown> = {
  meta: { timeZone: "Europe/Oslo", weekStart: 2, synced: now },
  core: { text: "Kristian builds Friday, a voice assistant for the Mac, from Finnøy." },
  today: { items: [{ id: "t1", text: "Ship the iPhone app", done: false }, { id: "t2", text: "Book the ferry", done: true }] },
  "note:notes/zed.md": { id: "notes/zed.md", kind: "preference", title: "Zed editor", text: "Kristian prefers the Zed editor", updated: now - 3600 },
  "note:notes/finnoy.md": { id: "notes/finnoy.md", kind: "fact", title: "Finnøy", text: "Kristian lives on Finnøy", updated: now - 7200 },
  "note:people/sara.md": { id: "people/sara.md", kind: "person", title: "Sara", text: "Product designer collaborating on the Friday iPhone app.", updated: now - 1800 },
  [`chronicle:day:${now}`]: { level: "day", period_key: now - (now % 86400) - 3600, summary_text: "Worked on Friday's iPhone app and the shared chat." },
};
console.log("sync", (await call("POST", "/v1/context/sync", { upserts: await Promise.all(Object.entries(records).map(([id, value]) => seal(id, value))), deletes: [] })).status);
await Bun.write(process.env.TOKEN_FILE ?? `${import.meta.dir}/token.txt`, token);
console.log("READY");

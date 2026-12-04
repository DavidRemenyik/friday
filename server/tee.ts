import type { Serve, Server, WebSocketHandler } from "bun";
import { X509Certificate } from "node:crypto";
import { calculateJwkThumbprint, decodeJwt, exportJWK, FlattenedSign, generateKeyPair, SignJWT } from "jose";
import { googleHeaders } from "./quota";

export const attestationIssuer = "https://confidentialcomputing.googleapis.com";

const encoder = new TextEncoder();
export const b64url = (bytes: Uint8Array | ArrayBuffer) => Buffer.from(bytes instanceof ArrayBuffer ? new Uint8Array(bytes) : bytes).toString("base64url");
export const digest = (data: string | Uint8Array) => new Uint8Array(new Bun.CryptoHasher("sha256").update(data).digest());
const pemBytes = (pem: string) => new Uint8Array(Buffer.from(pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, ""), "base64"));
const toPEM = (label: string, der: ArrayBuffer | Uint8Array) =>
  `-----BEGIN ${label}-----\n${Buffer.from(der instanceof ArrayBuffer ? new Uint8Array(der) : der).toString("base64").replace(/(.{64})/g, "$1\n").trimEnd()}\n-----END ${label}-----\n`;

export type Attest = (audience: string, nonces: readonly string[]) => Promise<string>;

export type BoxKey = {
  readonly publicKey: string;
  decrypt(ciphertext: Uint8Array<ArrayBuffer>): Promise<Uint8Array<ArrayBuffer>>;
};

export async function boxKey(): Promise<BoxKey> {
  const pair = await crypto.subtle.generateKey({ name: "RSA-OAEP", modulusLength: 3072, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    false, ["encrypt", "decrypt"]);
  return {
    publicKey: toPEM("PUBLIC KEY", await crypto.subtle.exportKey("spki", pair.publicKey)),
    decrypt: async (ciphertext) => new Uint8Array(await crypto.subtle.decrypt({ name: "RSA-OAEP" }, pair.privateKey, ciphertext)),
  };
}

export function attestation(base: string, attest: Attest, tls: () => string, key?: BoxKey) {
  return async (url: URL) => {
    const nonce = url.searchParams.get("nonce") ?? "";
    if (!/^[A-Za-z0-9_-]{43}$/.test(nonce) || Buffer.from(nonce, "base64url").length !== 32) {
      return Response.json({ error: { message: "Expected nonce: base64url of 32 random bytes" } }, { status: 400, headers: { "cache-control": "no-store" } });
    }
    const token = await attest(base, [nonce, tls(), ...(key ? [b64url(digest(pemBytes(key.publicKey)))] : [])]);
    const claims = decodeJwt(token) as { submods?: { container?: { image_digest?: string } } };
    return Response.json({ token, ...(key ? { publicKey: key.publicKey } : {}), imageDigest: claims.submods?.container?.image_digest ?? "" },
      { headers: { "cache-control": "no-store" } });
  };
}

export async function localAttestor(imageDigest: string) {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const jwks = { keys: [{ ...await exportJWK(publicKey), kid: "local", alg: "RS256", use: "sig" }] };
  const attest: Attest = (audience, nonces) => new SignJWT({
    eat_nonce: [...nonces], swname: "CONFIDENTIAL_SPACE", dbgstat: "disabled-since-boot",
    submods: { container: { image_digest: imageDigest } },
  }).setProtectedHeader({ alg: "RS256", kid: "local", typ: "JWT" }).setIssuer(attestationIssuer).setAudience(audience)
    .setSubject("local").setIssuedAt().setExpirationTime("1h").sign(privateKey);
  return { attest, jwks };
}

export const launcherToken: Attest = async (audience, nonces) => {
  const response = await fetch("http://localhost/v1/token", {
    unix: "/run/container_launcher/teeserver.sock",
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ audience, token_type: "OIDC", nonces }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error(`Attestation token failed (${response.status})`);
  return (await response.text()).trim();
};

export async function secret(project: string, name: string) {
  const response = await fetch(`https://secretmanager.googleapis.com/v1/projects/${project}/secrets/${name}/versions/latest:access`,
    { headers: await googleHeaders(), signal: AbortSignal.timeout(10_000) });
  const body = await response.json() as { payload?: { data?: string } };
  if (!response.ok || typeof body.payload?.data !== "string") throw new Error(`Secret ${name} unavailable (${response.status})`);
  return Buffer.from(body.payload.data, "base64").toString().trim();
}

type Handlers<T> = { fetch: (request: Request, server: Server<T>) => Response | undefined | Promise<Response | undefined>; websocket?: WebSocketHandler<T> };

export async function serveSealed<T>(host: string, handlers: Handlers<T>, tls: { hash: string }, limits: Partial<Serve.Options<T>>,
  acme: { directory?: string; email?: string }) {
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
  let secure: Server<T> | undefined;
  const renew = async () => {
    const issued = await acmeCertificate(host, challenges, acme.directory ?? "https://acme-v02.api.letsencrypt.org/directory", acme.email);
    const certificate = new X509Certificate(issued.cert);
    const from = Date.parse(certificate.validFrom);
    const to = Date.parse(certificate.validTo);
    const next = Bun.serve({ ...limits, hostname: "0.0.0.0", port: 443, reusePort: true, tls: { cert: issued.cert, key: issued.key }, ...handlers } as Serve.Options<T>);
    tls.hash = b64url(digest(issued.spki));
    secure?.stop();
    secure = next;
    console.log(`${host} certificate valid until ${certificate.validTo}`);
    return from + (to - from) * 2 / 3;
  };
  const day = 86_400_000;
  const schedule = (due: number) => setTimeout(() => Date.now() >= due ? cycle() : schedule(due), Math.max(60_000, Math.min(due - Date.now(), day)));
  const cycle = async () => {
    try {
      schedule(await renew());
    } catch (error) {
      console.error(`certificate: ${error instanceof Error ? error.message : String(error)}`);
      schedule(Date.now() + 3600_000);
    }
  };
  await cycle();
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

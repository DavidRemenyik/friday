import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";
import http2 from "node:http2";
import { googleHeaders } from "./quota";

export type DeviceRegistration = {
  readonly token: string;
  readonly environment: "production" | "sandbox";
  readonly deviceId: string;
  readonly platform: "ios";
  readonly updatedAt: number;
};

export interface DeviceStore {
  list(userHash: string): Promise<DeviceRegistration[]>;
  upsert(userHash: string, reg: DeviceRegistration): Promise<void>;
  remove(userHash: string, token: string): Promise<void>;
}

export type PushPayload = {
  readonly title: string;
  readonly body: string;
  readonly eventId?: string;
  readonly kind?: string;
  readonly agent?: string;
  readonly sessionId?: string;
};

export type ApnsConfig = {
  readonly keyId: string;
  readonly teamId: string;
  readonly keyP8: string;
  readonly bundleId: string;
};

export type ApnsSendResult = {
  readonly ok: boolean;
  readonly status: number;
  readonly invalidToken?: boolean;
  readonly reason?: string;
};

export type ApnsSender = (device: DeviceRegistration, payload: PushPayload) => Promise<ApnsSendResult>;
export type PushSummary = { readonly sent: number; readonly failed: number; readonly removed: number; readonly configured: boolean };

class PushStoreUnavailable extends Error {}

const firestore = "https://firestore.googleapis.com/v1";
const sha256 = (value: string) => new Bun.CryptoHasher("sha256").update(value).digest("hex");
export const hashUser = (uid: string) => sha256(uid);

export class MemoryDevices implements DeviceStore {
  private readonly byUser = new Map<string, Map<string, DeviceRegistration>>();

  async list(userHash: string): Promise<DeviceRegistration[]> {
    return [...(this.byUser.get(userHash)?.values() ?? [])];
  }

  async upsert(userHash: string, reg: DeviceRegistration): Promise<void> {
    let devices = this.byUser.get(userHash);
    if (!devices) {
      devices = new Map();
      this.byUser.set(userHash, devices);
    }
    devices.set(reg.token, reg);
  }

  async remove(userHash: string, token: string): Promise<void> {
    this.byUser.get(userHash)?.delete(token);
  }
}

type FirestoreFields = Record<string, { stringValue?: string; integerValue?: string }>;
type FirestoreDoc = { readonly fields?: FirestoreFields };

export class FirestoreDevices implements DeviceStore {
  private readonly database: string;

  constructor(project: string) {
    this.database = `projects/${project}/databases/(default)`;
  }

  private docName(userHash: string, token: string) {
    return `${this.database}/documents/fridayDevices/${userHash}-${sha256(token).slice(0, 16)}`;
  }

  private async commit(writes: readonly unknown[], message: string): Promise<void> {
    const response = await fetch(`${firestore}/${this.database}/documents:commit`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({ writes }),
    });
    if (!response.ok) throw new PushStoreUnavailable(message);
  }

  async list(userHash: string): Promise<DeviceRegistration[]> {
    const response = await fetch(`${firestore}/${this.database}/documents:runQuery`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({
        structuredQuery: {
          from: [{ collectionId: "fridayDevices" }],
          where: { fieldFilter: { field: { fieldPath: "userHash" }, op: "EQUAL", value: { stringValue: userHash } } },
        },
      }),
    });
    if (!response.ok) throw new PushStoreUnavailable("Device list failed");
    const rows = (await response.json()) as { document?: FirestoreDoc }[];
    const devices: DeviceRegistration[] = [];
    for (const row of rows) {
      const f = row.document?.fields;
      const token = f?.token?.stringValue;
      const environment = f?.environment?.stringValue;
      if (!token || (environment !== "production" && environment !== "sandbox")) continue;
      devices.push({
        token,
        environment,
        deviceId: f?.deviceId?.stringValue ?? "",
        platform: "ios",
        updatedAt: Number(f?.updatedAt?.integerValue ?? 0),
      });
    }
    return devices;
  }

  async upsert(userHash: string, reg: DeviceRegistration): Promise<void> {
    await this.commit([{
      update: {
        name: this.docName(userHash, reg.token),
        fields: {
          userHash: { stringValue: userHash },
          token: { stringValue: reg.token },
          environment: { stringValue: reg.environment },
          deviceId: { stringValue: reg.deviceId },
          platform: { stringValue: reg.platform },
          updatedAt: { integerValue: String(Math.trunc(reg.updatedAt)) },
        },
      },
    }], "Device write failed");
  }

  async remove(userHash: string, token: string): Promise<void> {
    await this.commit([{ delete: this.docName(userHash, token) }], "Device delete failed");
  }
}

const b64url = (data: string | Buffer) => Buffer.from(data).toString("base64url");
const invalidReasons = new Set(["BadDeviceToken", "Unregistered"]);

export function readApnsConfig(env: Readonly<Record<string, string | undefined>>): ApnsConfig | undefined {
  const keyId = env.APNS_KEY_ID?.trim();
  const teamId = env.APNS_TEAM_ID?.trim();
  let keyP8 = env.APNS_KEY_P8?.trim();
  if (!keyP8 && env.APNS_KEY_PATH?.trim()) {
    try {
      keyP8 = readFileSync(env.APNS_KEY_PATH.trim(), "utf8").trim();
    } catch (error) {
      if (error instanceof Error) return undefined;
      throw error;
    }
  }
  if (!keyId || !teamId || !keyP8) return undefined;
  return { keyId, teamId, keyP8: keyP8.replaceAll("\\n", "\n"), bundleId: env.APNS_BUNDLE_ID?.trim() || "com.kristianvastveit.friday" };
}

export function createApnsSender(config: ApnsConfig): ApnsSender {
  let cached: { readonly token: string; readonly expiresAt: number } | undefined;

  const jwt = () => {
    const nowSec = Math.floor(Date.now() / 1000);
    if (cached && cached.expiresAt > nowSec) return cached.token;
    const input = `${b64url(JSON.stringify({ alg: "ES256", kid: config.keyId }))}.${b64url(JSON.stringify({ iss: config.teamId, iat: nowSec }))}`;
    const signer = createSign("SHA256").update(input);
    signer.end();
    const token = `${input}.${b64url(signer.sign({ key: config.keyP8, dsaEncoding: "ieee-p1363" }))}`;
    cached = { token, expiresAt: nowSec + 3000 };
    return token;
  };

  return (device, payload) => new Promise<ApnsSendResult>((resolve) => {
    const authority = device.environment === "sandbox" ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
    const body = JSON.stringify({
      aps: { alert: { title: payload.title, body: payload.body }, sound: "default", ...(payload.kind ? { category: payload.kind } : {}) },
      ...(payload.eventId ? { eventId: payload.eventId } : {}),
      ...(payload.kind ? { kind: payload.kind } : {}),
      ...(payload.agent ? { agent: payload.agent } : {}),
      ...(payload.sessionId ? { sessionId: payload.sessionId } : {}),
    });

    let settled = false;
    const client = http2.connect(authority);
    const finish = (result: ApnsSendResult) => {
      if (settled) return;
      settled = true;
      client.close();
      resolve(result);
    };

    client.on("error", () => finish({ ok: false, status: 0, reason: "ConnectionError" }));
    const req = client.request({
      ":method": "POST",
      ":path": `/3/device/${device.token}`,
      authorization: `bearer ${jwt()}`,
      "apns-topic": config.bundleId,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    });
    req.setTimeout(10_000, () => {
      req.close();
      finish({ ok: false, status: 0, reason: "Timeout" });
    });

    let status = 0;
    const chunks: Buffer[] = [];
    req.on("response", (headers) => {
      const code = headers[":status"];
      status = typeof code === "number" ? code : Number(code ?? 0);
    });
    req.on("data", (chunk: Buffer | string) => chunks.push(typeof chunk === "string" ? Buffer.from(chunk) : chunk));
    req.on("error", () => finish({ ok: false, status, reason: "RequestError" }));
    req.on("end", () => {
      const ok = status >= 200 && status < 300;
      let reason: string | undefined;
      if (!ok && chunks.length > 0) {
        try {
          const parsed: unknown = JSON.parse(Buffer.concat(chunks).toString("utf8"));
          if (typeof parsed === "object" && parsed !== null && "reason" in parsed && typeof parsed.reason === "string") reason = parsed.reason;
        } catch (error) {
          if (error instanceof SyntaxError) reason = undefined;
          else throw error;
        }
      }
      const invalidToken = status === 410 || (reason !== undefined && invalidReasons.has(reason));
      finish({ ok, status, ...(invalidToken ? { invalidToken: true } : {}), ...(reason ? { reason } : {}) });
    });
    req.end(body);
  });
}

export async function sendPushToUser(
  store: DeviceStore,
  sender: ApnsSender | undefined,
  userHash: string,
  payload: PushPayload,
): Promise<PushSummary> {
  if (!sender) return { sent: 0, failed: 0, removed: 0, configured: false };
  const devices = await store.list(userHash);
  let sent = 0;
  let failed = 0;
  let removed = 0;
  const results = await Promise.all(devices.map(async (device) => ({ device, result: await sender(device, payload) })));
  for (const { device, result } of results) {
    if (result.ok) {
      sent++;
    } else {
      failed++;
      if (result.invalidToken === true) {
        await store.remove(userHash, device.token);
        removed++;
      }
    }
  }
  return { sent, failed, removed, configured: true };
}

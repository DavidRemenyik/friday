export type Meter = "live" | "generate" | "invite" | "email" | "emailCaller";

export interface Quota {
  take(uid: string, meter: Meter, limit: number): Promise<boolean>;
}

const utcDay = () => new Date().toISOString().slice(0, 10);

export class MemoryQuota implements Quota {
  private day = "";
  private counts = new Map<string, number>();

  async take(uid: string, meter: Meter, limit: number) {
    const day = utcDay();
    if (day !== this.day) {
      this.counts.clear();
      this.day = day;
    }
    const key = `${meter}:${uid}`;
    const used = this.counts.get(key) ?? 0;
    if (used >= limit) return false;
    this.counts.set(key, used + 1);
    return true;
  }
}

class QuotaUnavailable extends Error {}

const firestore = "https://firestore.googleapis.com/v1";
let token: { readonly value: string; readonly expiresAt: number } | undefined;

export async function googleHeaders() {
  if (!token || token.expiresAt < Date.now() + 60_000) {
    const response = await fetch(
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token",
      { headers: { "Metadata-Flavor": "Google" }, signal: AbortSignal.timeout(3000) },
    );
    if (!response.ok) throw new QuotaUnavailable("Metadata token unavailable");
    const body = await response.json();
    if (typeof body.access_token !== "string" || typeof body.expires_in !== "number") {
      throw new QuotaUnavailable("Invalid metadata response");
    }
    token = { value: body.access_token, expiresAt: Date.now() + body.expires_in * 1000 };
  }
  return { authorization: `Bearer ${token.value}`, "content-type": "application/json" };
}

const sha256 = (value: string) => new Bun.CryptoHasher("sha256").update(value).digest("hex");

export type Invite = { readonly email: string; readonly github?: string };

export interface Invites {
  add(invite: Invite): Promise<void>;
  approved(email: string): Promise<boolean>;
}

export class MemoryInvites implements Invites {
  readonly entries = new Map<string, Invite>();
  readonly approvals = new Set<string>();

  async add(invite: Invite) {
    this.entries.set(invite.email, invite);
  }

  async approved(email: string) {
    return this.approvals.has(email);
  }
}

export class FirestoreInvites implements Invites {
  private readonly database: string;

  constructor(project: string) {
    this.database = `projects/${project}/databases/(default)`;
  }

  async approved(email: string) {
    const read = await fetch(`${firestore}/${this.database}/documents/fridayInvites/${sha256(email)}`, {
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
    });
    if (read.status === 404) return false;
    if (!read.ok) throw new QuotaUnavailable("Invite read failed");
    const doc = await read.json();
    return doc.fields?.approved?.booleanValue === true && doc.fields?.email?.stringValue === email;
  }

  async add(invite: Invite) {
    const write = await fetch(`${firestore}/${this.database}/documents:commit`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({
        writes: [{
          update: { name: `${this.database}/documents/fridayInvites/${sha256(invite.email)}`, fields: {
            email: { stringValue: invite.email },
            github: { stringValue: invite.github ?? "" },
            requestedAt: { timestampValue: new Date().toISOString() },
          } },
          updateMask: { fieldPaths: ["email", "github", "requestedAt"] },
        }],
      }),
    });
    if (!write.ok) throw new QuotaUnavailable("Invite write failed");
  }
}

export class FirestoreQuota implements Quota {
  private readonly database: string;

  constructor(project: string) {
    this.database = `projects/${project}/databases/(default)`;
  }

  async take(uid: string, meter: Meter, limit: number) {
    if (limit === 0) return false;
    const day = utcDay();
    const name = `${this.database}/documents/fridayQuota/${sha256(uid)}-${day}-${meter}`;
    const base = firestore;
    const headers = await googleHeaders();
    for (let attempt = 0; attempt < 6; attempt++) {
      const read = await fetch(`${base}/${name}`, { headers, signal: AbortSignal.timeout(5000) });
      if (!read.ok && read.status !== 404) throw new QuotaUnavailable("Counter read failed");
      const doc = read.ok ? await read.json() : null;
      const used = doc ? Number(doc.fields?.count?.integerValue) : 0;
      if (!Number.isSafeInteger(used) || used < 0 || (doc && typeof doc.updateTime !== "string")) {
        throw new QuotaUnavailable("Invalid counter document");
      }
      if (used >= limit) return false;
      const write = await fetch(`${base}/${this.database}/documents:commit`, {
        method: "POST",
        headers,
        signal: AbortSignal.timeout(5000),
        body: JSON.stringify({
          writes: [{
            update: { name, fields: {
              count: { integerValue: String(used + 1) },
              deleteAfter: { timestampValue: new Date(Date.parse(day) + 2 * 86_400_000).toISOString() },
            } },
            currentDocument: doc ? { updateTime: doc.updateTime } : { exists: false },
          }],
        }),
      });
      if (write.ok) return true;
      const status = (await write.json()).error?.status;
      if (!["ABORTED", "ALREADY_EXISTS", "FAILED_PRECONDITION", "NOT_FOUND"].includes(status)) {
        throw new QuotaUnavailable("Counter write failed");
      }
      await Bun.sleep(10 * (attempt + 1) + Math.random() * 20);
    }
    throw new QuotaUnavailable("Counter contention");
  }
}

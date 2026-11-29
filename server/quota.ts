export type Meter = "invite" | "email" | "emailCaller" | "preview";

export interface Quota {
  take(uid: string, meter: Meter, limit: number): Promise<boolean>;
  spent(uid: string): Promise<number>;
  charge(uid: string, microdollars: number): Promise<void>;
}

const utcDay = () => new Date().toISOString().slice(0, 10);
const expiry = (day: string) => new Date(Date.parse(day) + 2 * 86_400_000).toISOString();

export class MemoryQuota implements Quota {
  private day = "";
  private counts = new Map<string, number>();

  private today() {
    const day = utcDay();
    if (day !== this.day) {
      this.counts.clear();
      this.day = day;
    }
  }

  async take(uid: string, meter: Meter, limit: number) {
    this.today();
    const key = `${meter}:${uid}`;
    const used = this.counts.get(key) ?? 0;
    if (used >= limit) return false;
    this.counts.set(key, used + 1);
    return true;
  }

  async spent(uid: string) {
    this.today();
    return this.counts.get(`usage:${uid}`) ?? 0;
  }

  async charge(uid: string, microdollars: number) {
    this.today();
    this.counts.set(`usage:${uid}`, (this.counts.get(`usage:${uid}`) ?? 0) + microdollars);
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

export type InviteStatus = { readonly approved: boolean; readonly joined: boolean };

export interface Invites {
  add(invite: Invite): Promise<void>;
  lookup(email: string): Promise<InviteStatus | null>;
  joined(email: string): Promise<void>;
  sent(inviter: string): Promise<string[]>;
  grant(inviter: string, invitee: string, limit: number | null): Promise<boolean>;
}

export class MemoryInvites implements Invites {
  readonly entries = new Map<string, Invite>();
  readonly approvals = new Set<string>();
  readonly joins = new Set<string>();
  readonly sentBy = new Map<string, string[]>();

  async add(invite: Invite) {
    this.entries.set(invite.email, invite);
  }

  async lookup(email: string) {
    if (!this.approvals.has(email) && !this.entries.has(email)) return null;
    return { approved: this.approvals.has(email), joined: this.joins.has(email) };
  }

  async joined(email: string) {
    this.joins.add(email);
  }

  async sent(inviter: string) {
    return this.sentBy.get(inviter) ?? [];
  }

  async grant(inviter: string, invitee: string, limit: number | null) {
    const sent = this.sentBy.get(inviter) ?? [];
    if (!sent.includes(invitee)) {
      if (limit !== null && sent.length >= limit) return false;
      this.sentBy.set(inviter, [...sent, invitee]);
    }
    this.approvals.add(invitee);
    return true;
  }
}

type Fields = Record<string, { stringValue?: string; booleanValue?: boolean; timestampValue?: string;
  arrayValue?: { values?: { stringValue?: string }[] } }>;
type Doc = { fields?: Fields; updateTime?: string };
const contention = ["ABORTED", "ALREADY_EXISTS", "FAILED_PRECONDITION", "NOT_FOUND"];

export class FirestoreInvites implements Invites {
  private readonly database: string;

  constructor(project: string) {
    this.database = `projects/${project}/databases/(default)`;
  }

  private name(collection: string, email: string) {
    return `${this.database}/documents/${collection}/${sha256(email)}`;
  }

  private async read(name: string): Promise<Doc | null> {
    const read = await fetch(`${firestore}/${name}`, { headers: await googleHeaders(), signal: AbortSignal.timeout(5000) });
    if (read.status === 404) return null;
    if (!read.ok) throw new QuotaUnavailable("Invite read failed");
    return await read.json() as Doc;
  }

  private async commit(writes: unknown[]) {
    return fetch(`${firestore}/${this.database}/documents:commit`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({ writes }),
    });
  }

  async lookup(email: string) {
    const doc = await this.read(this.name("fridayInvites", email));
    if (doc?.fields?.email?.stringValue !== email) return null;
    return { approved: doc.fields.approved?.booleanValue === true, joined: !!doc.fields.joinedAt };
  }

  async joined(email: string) {
    const write = await this.commit([{
      update: { name: this.name("fridayInvites", email), fields: { joinedAt: { timestampValue: new Date().toISOString() } } },
      updateMask: { fieldPaths: ["joinedAt"] },
      currentDocument: { exists: true },
    }]);
    if (!write.ok) throw new QuotaUnavailable("Join write failed");
  }

  async sent(inviter: string) {
    const doc = await this.read(this.name("fridayInviters", inviter));
    return (doc?.fields?.sent?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []);
  }

  async grant(inviter: string, invitee: string, limit: number | null) {
    const name = this.name("fridayInviters", inviter);
    for (let attempt = 0; attempt < 6; attempt++) {
      const doc = await this.read(name);
      const sent = (doc?.fields?.sent?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []);
      if (sent.includes(invitee)) return true;
      if (limit !== null && sent.length >= limit) return false;
      const write = await this.commit([
        {
          update: { name, fields: {
            email: { stringValue: inviter },
            sent: { arrayValue: { values: [...sent, invitee].map((email) => ({ stringValue: email })) } },
          } },
          currentDocument: doc?.updateTime ? { updateTime: doc.updateTime } : { exists: false },
        },
        {
          update: { name: this.name("fridayInvites", invitee), fields: {
            email: { stringValue: invitee },
            approved: { booleanValue: true },
            approvedAt: { timestampValue: new Date().toISOString() },
            invitedBy: { stringValue: inviter },
          } },
          updateMask: { fieldPaths: ["email", "approved", "approvedAt", "invitedBy"] },
        },
      ]);
      if (write.ok) return true;
      if (!contention.includes((await write.json()).error?.status)) throw new QuotaUnavailable("Invite grant failed");
      await Bun.sleep(10 * (attempt + 1) + Math.random() * 20);
    }
    throw new QuotaUnavailable("Invite contention");
  }

  async add(invite: Invite) {
    const write = await this.commit([{
      update: { name: this.name("fridayInvites", invite.email), fields: {
        email: { stringValue: invite.email },
        github: { stringValue: invite.github ?? "" },
        requestedAt: { timestampValue: new Date().toISOString() },
      } },
      updateMask: { fieldPaths: ["email", "github", "requestedAt"] },
    }]);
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
              deleteAfter: { timestampValue: expiry(day) },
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

  private usage(uid: string, day: string) {
    return `${this.database}/documents/fridayQuota/${sha256(uid)}-${day}-usage`;
  }

  async spent(uid: string) {
    const read = await fetch(`${firestore}/${this.usage(uid, utcDay())}`, {
      headers: await googleHeaders(), signal: AbortSignal.timeout(5000),
    });
    if (read.status === 404) return 0;
    if (!read.ok) throw new QuotaUnavailable("Usage read failed");
    const spent = Number((await read.json()).fields?.spent?.integerValue ?? 0);
    if (!Number.isSafeInteger(spent) || spent < 0) throw new QuotaUnavailable("Invalid usage document");
    return spent;
  }

  async charge(uid: string, microdollars: number) {
    const day = utcDay();
    const write = await fetch(`${firestore}/${this.database}/documents:commit`, {
      method: "POST",
      headers: await googleHeaders(),
      signal: AbortSignal.timeout(5000),
      body: JSON.stringify({
        writes: [{
          update: { name: this.usage(uid, day), fields: { deleteAfter: { timestampValue: expiry(day) } } },
          updateMask: { fieldPaths: ["deleteAfter"] },
          updateTransforms: [{ fieldPath: "spent", increment: { integerValue: String(microdollars) } }],
        }],
      }),
    });
    if (!write.ok) throw new QuotaUnavailable("Usage write failed");
  }
}

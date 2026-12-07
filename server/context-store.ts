import { day, decodeId, encodeId, hex } from "./context-index";
import type { AuditEvent, Client, Clients, Grant, Grants, Sealed, Stored, Vault } from "./context-index";
import { googleHeaders } from "./quota";

export class MemoryVault implements Vault {
  private readonly spaces = new Map<string, { records: Map<string, Stored>; inbox: Map<string, string>; audit: AuditEvent[]; files: Map<string, Uint8Array> }>();

  private space(user: string) {
    let space = this.spaces.get(user);
    if (!space) {
      space = { records: new Map(), inbox: new Map(), audit: [], files: new Map() };
      this.spaces.set(user, space);
    }
    return space;
  }

  dump() {
    return JSON.stringify([...this.spaces].map(([user, space]) => ({ user, records: [...space.records.values()],
      inbox: [...space.inbox], audit: space.audit,
      files: [...space.files].map(([id, data]) => [id, Buffer.from(data).toString("base64")]) })));
  }

  raw(user: string) {
    return JSON.stringify([...(this.spaces.get(user)?.records.values() ?? [])]);
  }

  async forgetStoredKey() {}
  async records(user: string) { return [...this.space(user).records.values()]; }
  async ids(user: string) {
    return [...this.space(user).records.values()].map(({ id, deleteAfter }) => deleteAfter === undefined ? { id } : { id, deleteAfter });
  }
  async apply(user: string, upserts: readonly Stored[], deletes: readonly string[]) {
    const records = this.space(user).records;
    for (const record of upserts) records.set(record.id, record);
    for (const id of deletes) records.delete(id);
  }
  async inbox(user: string) { return [...this.space(user).inbox].map(([id, data]) => ({ id, data })); }
  async deliver(user: string, item: Sealed) { this.space(user).inbox.set(item.id, item.data); }
  async ack(user: string, ids: readonly string[]) { for (const id of ids) this.space(user).inbox.delete(id); }
  async audit(user: string, event: AuditEvent) { this.space(user).audit.push(event); }
  async events(user: string, limit: number) { return [...this.space(user).audit].sort((a, b) => b.at - a.at).slice(0, limit); }
  async putFile(user: string, id: string, data: Uint8Array) { this.space(user).files.set(hex(id), new Uint8Array(data)); }
  async getFile(user: string, id: string) { return this.space(user).files.get(hex(id)) ?? null; }
  async deleteFile(user: string, id: string) { this.space(user).files.delete(hex(id)); }
  async wipe(user: string) { this.spaces.delete(user); }
}

export class MemoryGrants implements Grants {
  readonly entries = new Map<string, Grant>();

  async put(grant: Grant) { this.entries.set(grant.hash, grant); }
  async get(hash: string) { return this.entries.get(hash) ?? null; }
  async take(hash: string) {
    const grant = this.entries.get(hash) ?? null;
    this.entries.delete(hash);
    return grant;
  }
  async list(uid: string) { return [...this.entries.values()].filter((grant) => grant.uid === uid); }
  async remove(hashes: readonly string[]) { for (const hash of hashes) this.entries.delete(hash); }
  async touch(hash: string, at: number) {
    const grant = this.entries.get(hash);
    if (grant) this.entries.set(hash, { ...grant, lastUsed: at });
  }
}

export class MemoryClients implements Clients {
  readonly entries = new Map<string, Client>();

  async add(client: Client) { this.entries.set(client.id, client); }
  async get(id: string) { return this.entries.get(id) ?? null; }
}

type Value = { stringValue?: string; integerValue?: string; booleanValue?: boolean; timestampValue?: string; nullValue?: null;
  arrayValue?: { values?: Value[] } };
type Doc = { name: string; fields?: Record<string, Value>; updateTime?: string };
const text = (value: string): Value => ({ stringValue: value });
const integer = (value: number): Value => ({ integerValue: String(Math.trunc(value)) });
const time = (unix: number): Value => ({ timestampValue: new Date(unix * 1000).toISOString() });
const strings = (values: readonly string[]): Value => ({ arrayValue: { values: values.map(text) } });
const unix = (value?: Value) => value?.timestampValue ? Date.parse(value.timestampValue) / 1000 : undefined;
const firestoreAPI = "https://firestore.googleapis.com/v1";

class Firestore {
  readonly root: string;

  constructor(project: string) {
    this.root = `projects/${project}/databases/(default)/documents`;
  }

  name(path: string) {
    return `${this.root}/${path}`;
  }

  private async call(path: string, init: RequestInit = {}) {
    return fetch(`${firestoreAPI}/${path}`, { ...init, headers: await googleHeaders(), signal: AbortSignal.timeout(10_000) });
  }

  async get(path: string): Promise<Doc | null> {
    const response = await this.call(this.name(path));
    if (response.status === 404) return null;
    if (!response.ok) throw new Error(`Firestore read failed (${response.status})`);
    return await response.json() as Doc;
  }

  async list(collection: string, mask?: readonly string[]) {
    const docs: Doc[] = [];
    let page = "";
    do {
      const query = new URLSearchParams({ pageSize: "300" });
      if (page) query.set("pageToken", page);
      for (const field of mask ?? []) query.append("mask.fieldPaths", field);
      const response = await this.call(`${this.name(collection)}?${query}`);
      if (!response.ok) throw new Error(`Firestore list failed (${response.status})`);
      const body = await response.json() as { documents?: Doc[]; nextPageToken?: string };
      docs.push(...body.documents ?? []);
      page = body.nextPageToken ?? "";
    } while (page);
    return docs;
  }

  async commit(writes: readonly unknown[]) {
    return this.call(`${this.root}:commit`, { method: "POST", body: JSON.stringify({ writes }) });
  }

  async write(writes: readonly unknown[]) {
    for (let start = 0; start < writes.length; start += 500) {
      const response = await this.commit(writes.slice(start, start + 500));
      if (!response.ok) throw new Error(`Firestore write failed (${response.status})`);
    }
  }

  async query(parent: string, structuredQuery: unknown) {
    const response = await this.call(`${parent ? this.name(parent) : this.root}:runQuery`, {
      method: "POST", body: JSON.stringify({ structuredQuery }),
    });
    if (!response.ok) throw new Error(`Firestore query failed (${response.status})`);
    return (await response.json() as { document?: Doc }[]).flatMap((item) => item.document ?? []);
  }
}

const gcsAPI = "https://storage.googleapis.com";

export class FirestoreVault implements Vault {
  private readonly store: Firestore;
  private readonly bucket: string;

  constructor(project: string) {
    this.store = new Firestore(project);
    this.bucket = `${project}-friday-vault`;
  }

  private object(user: string, id: string) {
    return `fridayVault/${user}/files/${hex(id)}`;
  }

  private async gcsAuth() {
    return { authorization: (await googleHeaders()).authorization };
  }

  private doc(user: string, collection?: string, id?: string) {
    return this.store.name(`fridayVault/${user}${collection ? `/${collection}/${encodeId(id!)}` : ""}`);
  }

  async forgetStoredKey(user: string) {
    await this.store.write([{ update: { name: this.doc(user), fields: { updated: time(Date.now() / 1000) } },
      updateMask: { fieldPaths: ["wrapped", "updated"] } }]);
  }

  async records(user: string) {
    return (await this.store.list(`fridayVault/${user}/records`)).map((doc): Stored => {
      const deleteAfter = unix(doc.fields?.deleteAfter);
      const record = { id: decodeId(doc.name), data: doc.fields?.data?.stringValue ?? "" };
      return deleteAfter === undefined ? record : { ...record, deleteAfter };
    });
  }

  async ids(user: string) {
    return (await this.store.list(`fridayVault/${user}/records`, ["deleteAfter"])).map((doc) => {
      const id = decodeId(doc.name);
      const deleteAfter = unix(doc.fields?.deleteAfter);
      return deleteAfter === undefined ? { id } : { id, deleteAfter };
    });
  }

  async apply(user: string, upserts: readonly Stored[], deletes: readonly string[]) {
    const updated = time(Date.now() / 1000);
    await this.store.write([
      ...upserts.map((record) => ({ update: { name: this.doc(user, "records", record.id), fields: {
        data: text(record.data), updated, ...(record.deleteAfter === undefined ? {} : { deleteAfter: time(record.deleteAfter) }),
      } } })),
      ...deletes.map((id) => ({ delete: this.doc(user, "records", id) })),
    ]);
  }

  async inbox(user: string) {
    return (await this.store.list(`fridayVault/${user}/inbox`))
      .map((doc) => ({ id: decodeId(doc.name), data: doc.fields?.data?.stringValue ?? "" }));
  }

  async deliver(user: string, item: Sealed, at: number) {
    await this.store.write([{ update: { name: this.doc(user, "inbox", item.id), fields: {
      data: text(item.data), at: time(at), deleteAfter: time(at + 30 * day),
    } } }]);
  }

  async ack(user: string, ids: readonly string[]) {
    await this.store.write(ids.map((id) => ({ delete: this.doc(user, "inbox", id) })));
  }

  async audit(user: string, event: AuditEvent) {
    await this.store.write([{ update: { name: this.doc(user, "audit", crypto.randomUUID()), fields: {
      at: integer(event.at), client: text(event.client), tool: text(event.tool), deleteAfter: time(event.at + 30 * day),
    } } }]);
  }

  async events(user: string, limit: number) {
    return (await this.store.query(`fridayVault/${user}`, {
      from: [{ collectionId: "audit" }], orderBy: [{ field: { fieldPath: "at" }, direction: "DESCENDING" }], limit,
    })).map((doc) => ({ at: Number(doc.fields?.at?.integerValue ?? 0), client: doc.fields?.client?.stringValue ?? "",
      tool: doc.fields?.tool?.stringValue ?? "" }));
  }

  async putFile(user: string, id: string, data: Uint8Array) {
    const name = encodeURIComponent(this.object(user, id));
    const response = await fetch(`${gcsAPI}/upload/storage/v1/b/${encodeURIComponent(this.bucket)}/o?uploadType=media&name=${name}`, {
      method: "POST",
      headers: { ...await this.gcsAuth(), "content-type": "application/octet-stream" },
      body: data,
      signal: AbortSignal.timeout(30_000),
    });
    if (!response.ok) throw new Error(`GCS upload failed (${response.status})`);
  }

  async getFile(user: string, id: string) {
    const name = encodeURIComponent(this.object(user, id));
    const response = await fetch(`${gcsAPI}/storage/v1/b/${encodeURIComponent(this.bucket)}/o/${name}?alt=media`, {
      headers: await this.gcsAuth(),
      signal: AbortSignal.timeout(30_000),
    });
    if (response.status === 404) return null;
    if (!response.ok) throw new Error(`GCS read failed (${response.status})`);
    return new Uint8Array(await response.arrayBuffer());
  }

  async deleteFile(user: string, id: string) {
    const name = encodeURIComponent(this.object(user, id));
    const response = await fetch(`${gcsAPI}/storage/v1/b/${encodeURIComponent(this.bucket)}/o/${name}`, {
      method: "DELETE",
      headers: await this.gcsAuth(),
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok && response.status !== 404) throw new Error(`GCS delete failed (${response.status})`);
  }

  async wipe(user: string) {
    const names: string[] = [];
    for (const collection of ["records", "inbox", "audit"]) {
      names.push(...(await this.store.list(`fridayVault/${user}/${collection}`, ["deleteAfter"])).map((doc) => doc.name));
    }
    await this.store.write([...names, this.doc(user)].map((name) => ({ delete: name })));
    const prefix = `fridayVault/${user}/files/`;
    let page = "";
    do {
      const query = new URLSearchParams({ prefix, fields: "items(name),nextPageToken" });
      if (page) query.set("pageToken", page);
      const response = await fetch(`${gcsAPI}/storage/v1/b/${encodeURIComponent(this.bucket)}/o?${query}`, {
        headers: await this.gcsAuth(),
        signal: AbortSignal.timeout(10_000),
      });
      if (response.status === 404) break;
      if (!response.ok) throw new Error(`GCS list failed (${response.status})`);
      const body = await response.json() as { items?: { name: string }[]; nextPageToken?: string };
      for (const item of body.items ?? []) {
        const del = await fetch(`${gcsAPI}/storage/v1/b/${encodeURIComponent(this.bucket)}/o/${encodeURIComponent(item.name)}`, {
          method: "DELETE",
          headers: await this.gcsAuth(),
          signal: AbortSignal.timeout(10_000),
        });
        if (!del.ok && del.status !== 404) throw new Error(`GCS delete failed (${del.status})`);
      }
      page = body.nextPageToken ?? "";
    } while (page);
  }
}

export class FirestoreGrants implements Grants {
  private readonly store: Firestore;

  constructor(project: string) {
    this.store = new Firestore(project);
  }

  private static read(doc: Doc): Grant {
    const f = doc.fields ?? {};
    const optional = (key: "client" | "redirect" | "challenge") => f[key]?.stringValue ? { [key]: f[key]!.stringValue! } : {};
    return {
      hash: doc.name.split("/").at(-1) ?? "", id: f.id?.stringValue ?? "", uid: f.uid?.stringValue ?? "", email: f.email?.stringValue ?? "",
      kind: (f.kind?.stringValue ?? "token") as Grant["kind"], name: f.name?.stringValue ?? "",
      tools: (f.tools?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []), write: f.write?.booleanValue === true,
      expires: Number(f.expires?.integerValue ?? 0), lastUsed: f.lastUsed?.integerValue ? Number(f.lastUsed.integerValue) : null,
      ...optional("client"), ...optional("redirect"), ...optional("challenge"),
    };
  }

  async put(grant: Grant) {
    await this.store.write([{ update: { name: this.store.name(`fridayAgentTokens/${grant.hash}`), fields: {
      id: text(grant.id), uid: text(grant.uid), email: text(grant.email), kind: text(grant.kind), name: text(grant.name),
      tools: strings(grant.tools), write: { booleanValue: grant.write }, expires: integer(grant.expires), deleteAfter: time(grant.expires),
      ...(grant.lastUsed === null ? {} : { lastUsed: integer(grant.lastUsed) }),
      ...(grant.client ? { client: text(grant.client) } : {}), ...(grant.redirect ? { redirect: text(grant.redirect) } : {}),
      ...(grant.challenge ? { challenge: text(grant.challenge) } : {}),
    } } }]);
  }

  async get(hash: string) {
    const doc = /^[0-9a-f]{64}$/.test(hash) ? await this.store.get(`fridayAgentTokens/${hash}`) : null;
    return doc ? FirestoreGrants.read(doc) : null;
  }

  async take(hash: string) {
    const doc = /^[0-9a-f]{64}$/.test(hash) ? await this.store.get(`fridayAgentTokens/${hash}`) : null;
    if (!doc) return null;
    const response = await this.store.commit([{ delete: doc.name, currentDocument: { updateTime: doc.updateTime } }]);
    if (response.ok) return FirestoreGrants.read(doc);
    const status = ((await response.json()) as { error?: { status?: string } }).error?.status;
    if (status === "FAILED_PRECONDITION" || status === "NOT_FOUND") return null;
    throw new Error(`Firestore token take failed (${response.status})`);
  }

  async list(uid: string) {
    return (await this.store.query("", {
      from: [{ collectionId: "fridayAgentTokens" }],
      where: { fieldFilter: { field: { fieldPath: "uid" }, op: "EQUAL", value: text(uid) } },
    })).map(FirestoreGrants.read);
  }

  async remove(hashes: readonly string[]) {
    await this.store.write(hashes.map((hash) => ({ delete: this.store.name(`fridayAgentTokens/${hash}`) })));
  }

  async touch(hash: string, at: number) {
    const response = await this.store.commit([{
      update: { name: this.store.name(`fridayAgentTokens/${hash}`), fields: { lastUsed: integer(at) } },
      updateMask: { fieldPaths: ["lastUsed"] }, currentDocument: { exists: true },
    }]);
    if (!response.ok && response.status !== 404 && response.status !== 400) throw new Error(`Firestore token use failed (${response.status})`);
  }
}

export class FirestoreClients implements Clients {
  private readonly store: Firestore;

  constructor(project: string) {
    this.store = new Firestore(project);
  }

  async add(client: Client) {
    await this.store.write([{ update: { name: this.store.name(`fridayOAuthClients/${client.id}`), fields: {
      name: text(client.name), redirects: strings(client.redirects), created: integer(client.created),
    } } }]);
  }

  async get(id: string) {
    const doc = /^[A-Za-z0-9_-]{22}$/.test(id) ? await this.store.get(`fridayOAuthClients/${id}`) : null;
    if (!doc) return null;
    return { id, name: doc.fields?.name?.stringValue ?? "", created: Number(doc.fields?.created?.integerValue ?? 0),
      redirects: (doc.fields?.redirects?.arrayValue?.values ?? []).flatMap((value) => value.stringValue ?? []) };
  }
}

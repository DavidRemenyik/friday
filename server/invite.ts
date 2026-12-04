import { $ } from "bun";
import { tmpdir } from "node:os";
import { inviteMail, sender } from "./email";

const project = process.env.FIRESTORE_PROJECT_ID ?? "friday-voice-tvomt";
const replyTo = process.env.INVITE_REPLY_TO ?? "kristian@agrointel.no";
const args = process.argv.slice(2);
const emails = args.filter((arg) => !arg.startsWith("--")).map((email) => email.trim().toLowerCase());
if (emails.some((email) => !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) || (emails.length === 0 && !args.includes("--list"))) {
  console.error("Usage: bun invite.ts <email>...    approve and email an invite\n       bun invite.ts --list        show who is waiting\n       --no-email                  approve without emailing");
  process.exit(1);
}

const token = (await $`gcloud auth print-access-token`.text()).trim();
const database = `projects/${project}/databases/(default)`;
const headers = { authorization: `Bearer ${token}`, "content-type": "application/json", "x-goog-user-project": project };
const documentName = (email: string) =>
  `${database}/documents/fridayInvites/${new Bun.CryptoHasher("sha256").update(email).digest("hex")}`;

if (emails.length === 0) {
  type Field = { stringValue?: string; booleanValue?: boolean; timestampValue?: string };
  const rows: { email: string; approved: boolean; requestedAt: string }[] = [];
  let page = "";
  do {
    const reply = await fetch(`https://firestore.googleapis.com/v1/${database}/documents/fridayInvites?pageSize=300${page ? `&pageToken=${page}` : ""}`, { headers });
    if (!reply.ok) throw new Error(`Listing failed (${reply.status}): ${await reply.text()}`);
    const body = await reply.json() as { documents?: { fields: Record<string, Field> }[]; nextPageToken?: string };
    for (const { fields } of body.documents ?? []) {
      rows.push({
        email: fields.email?.stringValue ?? "?",
        approved: fields.approved?.booleanValue === true,
        requestedAt: fields.requestedAt?.timestampValue?.slice(0, 16).replace("T", " ") ?? "",
      });
    }
    page = body.nextPageToken ?? "";
  } while (page);
  const waiting = rows.filter((row) => !row.approved).sort((a, b) => a.requestedAt.localeCompare(b.requestedAt));
  console.log(`${waiting.length} waiting, ${rows.length - waiting.length} approved`);
  for (const row of waiting) console.log(`${row.requestedAt}  ${row.email}`);
  process.exit(0);
}

const approval = await fetch(`https://firestore.googleapis.com/v1/${database}/documents:commit`, {
  method: "POST",
  headers,
  body: JSON.stringify({
    writes: emails.map((email) => ({
      update: {
        name: documentName(email),
        fields: { email: { stringValue: email }, approved: { booleanValue: true }, approvedAt: { timestampValue: new Date().toISOString() } },
      },
      updateMask: { fieldPaths: ["email", "approved", "approvedAt"] },
    })),
  }),
});
if (!approval.ok) {
  console.error(`Approval failed (${approval.status}): ${await approval.text()}`);
  process.exit(1);
}
console.log(`Approved ${emails.join(", ")}`);
if (args.includes("--no-email")) process.exit(0);

let failed = false;
for (const email of emails) {
  const message = inviteMail(email);
  const html = `${tmpdir()}/friday-invite-${crypto.randomUUID()}.html`;
  const text = `${html}.txt`;
  await Bun.write(html, message.html);
  await Bun.write(text, message.text);
  const sent = await $`resend emails send --json --from ${sender} --to ${email} --reply-to ${replyTo} --subject ${message.subject} --html-file ${html} --text-file ${text}`.nothrow().quiet();
  await Promise.all([Bun.file(html).delete(), Bun.file(text).delete()]);
  if (sent.exitCode === 0) console.log(`Invited ${email} (${JSON.parse(sent.stdout.toString()).id})`);
  else {
    failed = true;
    console.error(`Invite email to ${email} failed: ${sent.stderr.toString().trim() || sent.stdout.toString().trim()}`);
  }
}
process.exit(failed ? 1 : 0);

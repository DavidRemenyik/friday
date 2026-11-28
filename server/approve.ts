import { $ } from "bun";

const project = process.env.FIRESTORE_PROJECT_ID ?? "friday-voice-tvomt";
const emails = process.argv.slice(2).map((email) => email.trim().toLowerCase());
if (emails.length === 0 || emails.some((email) => !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) {
  console.error("Usage: bun approve.ts <email> [email...]");
  process.exit(1);
}
const token = (await $`gcloud auth print-access-token`.text()).trim();
const database = `projects/${project}/databases/(default)`;
const reply = await fetch(`https://firestore.googleapis.com/v1/${database}/documents:commit`, {
  method: "POST",
  headers: { authorization: `Bearer ${token}`, "content-type": "application/json", "x-goog-user-project": project },
  body: JSON.stringify({
    writes: emails.map((email) => ({
      update: {
        name: `${database}/documents/fridayInvites/${new Bun.CryptoHasher("sha256").update(email).digest("hex")}`,
        fields: {
          email: { stringValue: email },
          approved: { booleanValue: true },
          approvedAt: { timestampValue: new Date().toISOString() },
        },
      },
      updateMask: { fieldPaths: ["email", "approved", "approvedAt"] },
    })),
  }),
});
if (!reply.ok) {
  console.error(`Approval failed (${reply.status}): ${await reply.text()}`);
  process.exit(1);
}
console.log(`Approved ${emails.join(", ")}`);

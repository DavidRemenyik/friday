import { $ } from "bun";
import { mintInviteLink } from "./invitelink";

const project = process.env.FIRESTORE_PROJECT_ID ?? "friday-voice-tvomt";
const site = process.env.SITE_URL ?? "https://friday.vastveit.dev";
const args = process.argv.slice(2);
const daysAt = args.indexOf("--days");
const days = daysAt >= 0 ? Number(args[daysAt + 1]) : 7;
if (!Number.isFinite(days) || days <= 0 || days > 90) {
  console.error("Usage: bun invite-link.ts [--days 7]    print a link that approves everyone who signs in with it until it expires");
  process.exit(1);
}

const secret = process.env.INVITE_LINK_SECRET?.trim()
  || (await $`gcloud secrets versions access latest --secret=friday-invite-link-secret --project=${project}`.nothrow().quiet().text()).trim();
if (!secret) {
  console.error(
    "No signing secret. Create it once, give the gateway's service account secretAccessor on it, and redeploy the gateway box:\n" +
    `  openssl rand -base64 32 | gcloud secrets create friday-invite-link-secret --data-file=- --project=${project}`,
  );
  process.exit(1);
}

const expiresAt = Date.now() + days * 24 * 60 * 60 * 1000;
console.log(`${site}/account?invite=${mintInviteLink(secret, expiresAt)}`);
console.log(`Approves anyone who signs in with it until ${new Date(expiresAt).toISOString()}.`);

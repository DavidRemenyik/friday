# server/ - Friday gateway

Bun + TypeScript proxy on Cloud Run that lets signed-in users run Friday without their own Google Cloud project. It verifies a Firebase ID token, meters a daily usage budget, and calls the Gemini API with a server-held key. Distinct runtime, deploy and test suite from the Swift app, so it has its own file.

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Routes, auth, env parsing | `index.ts` `gateway()` | `/health`, `/source` (302 to the repo, AGPL section 13), `/signin`, public `POST /v1/email-link`, `POST /v1/access`, `POST /v1/invites`, `POST /v1/invites/send`, `GET /v1/live` (WebSocket relay), `POST /v1/generate`, public `POST /v1/invite` (the old site's invite form) |
| Emails | `email.ts` | `signInMail`, `inviteMail` (one table layout in the site's style, icon at `site-v2/media/mail-icon.png`), `signInLink` (Identity Toolkit `sendOobCode` with `returnOobLink`), `sendMail` (Resend API). Sender `EMAIL_FROM`, default `Friday <friday@vastveit.dev>` (Resend domain id `9ea70b07-86fe-4078-aed4-323306ae9bc0`, eu-west-1; its DKIM, `send` MX/SPF and `rsend` CNAME records are on Cloudflare) |
| Send invites | `invite.ts` | `bun invite.ts <email>...` approves in `fridayInvites` and emails the invite through the logged-in `resend` CLI (reply-to `INVITE_REPLY_TO`); `--list` shows who is waiting; `--no-email` only approves |
| Quota | `quota.ts` | `MemoryQuota` locally, `FirestoreQuota` (collection `fridayQuota`, TTL `deleteAfter`) on Cloud Run: abuse counters (`take`) and the per-user `<uid hash>-<day>-usage` document (`spent` microdollars, `spent`/`charge` with a Firestore increment) |
| Invite requests and user invites | `quota.ts` `Invites` | `MemoryInvites` locally, `FirestoreInvites` on Cloud Run: `fridayInvites` (one document per email: `approved`, `invitedBy`, `joinedAt`) and `fridayInviters` (one per inviter: `sent` list); `grant` appends to `sent` and approves the invitee in one commit guarded by `updateTime` |
| Browser sign-in page | `signin.ts` | Firebase Google + email link, CSP, no-store. With `?state=` it hands off to the app; without it it is the account page (also served as friday.vastveit.dev/account by the site Worker): Friday Cloud access, the DMG download (`download`), invites. It calls the gateway at the absolute `api` origin |
| Tests | `gateway.test.ts` | local JWKS + fake Gemini upstream |
| Deploy | `deploy.sh` | `gcloud run deploy --source`, service `friday-gateway`, europe-west1 (next to where Gemini serves Live for European users; Firestore stays in us-central1) |
| Owner-only setup | `README.md` | GCP/Firestore/IAM/secret commands |
| Swift client | `../Sources/Friday/Account.swift` | `request(_:body:)` builds `<gatewayURL>/v1/<path>`; `LiveSession.swift` opens `Account.liveRequest()` (`wss://<gateway>/v1/live`) |
| Gateway URL / Firebase key in the app | `../Sources/Friday/Support.swift` | UserDefaults `gatewayURL`/`firebaseAPIKey`, else Info.plist `FridayGatewayURL`/`FirebaseAPIKey` written by `scripts/bundle.sh` |

## CONVENTIONS
- Cloud mode is detected by `K_SERVICE`; `JWKS_URL` is local-test only and throws on Cloud Run.
- `/v1/generate` allows only `gemini-4-hydrogen` (chat), `gemini-3.8-flash` and `gemini-3.5-flash-lite`; with `stream: true` it passes the Gemini SSE stream (`streamGenerateContent?alt=sse`) through. `/v1/live` relays the app's Live socket to Gemini and pins the setup's model to `gemini-3.8-live`; the app never gets a Gemini token.
- Errors: 401 bad auth, 429 usage spent, 503 missing key or quota store, 502 upstream. A Live session that runs out closes with 1008 and the reason; the app stops reconnecting on 1008 or a 4xx handshake.
- Usage is one budget per user per UTC day, owners included: `DAILY_BUDGET_USD` (3). `cost()` prices each `usageMetadata` (prompt and response by modality, thoughts at the text output rate) from `prices`, USD per 1M tokens from ai.google.dev/gemini-api/docs/pricing; update it when Google changes prices (`gemini-3.8-flash` doubles on 2027-01-01). Generate is charged when the reply (or the stream) ends, Live on every turn. A call starts while any budget is left, so the last one can overshoot.
- `/v1/invite` needs no token and answers CORS preflight; it is capped per calling address (last `x-forwarded-for` entry) by `INVITES_PER_DAY` (5) through the same quota store. `site/main.js` holds the gateway URL it posts to.
- `/v1/email-link`, `/v1/access`, `/v1/invites`, `/v1/invites/send` allow CORS from `https://friday.vastveit.dev` only. An email link asked for from there without `state` returns to `friday.vastveit.dev/account`.
- Firebase's auth domain is `friday.vastveit.dev` (`deploy.sh`); the site Worker proxies `/__/auth/*` to firebaseapp.com. It must stay in Firebase's authorized domains and its `/__/auth/handler` in the Google OAuth client's redirect URIs.
- Health is `/health`: Cloud Run reserves paths ending in `z`.
- Service is public (`--no-invoker-iam-check`, required by the org policy); access control is the Firebase token plus the invite allowlist: `live` and `generate` need a verified email that is in `OWNER_EMAILS` or has `approved: true` in `fridayInvites` (approvals cached 5 min), else 403. `POST /v1/access` answers `{email, access: approved|waitlist}` and records a waitlist request.
- Invite writes use an `updateMask`, so a repeat request never clears `approved`.
- User invites (the dashboard's Account page): every Cloud user gets `INVITES_PER_USER` (3); `OWNER_EMAILS` (set in `deploy.sh`, `;`-separated) are unlimited. `/v1/invites` answers `{left (null = unlimited), sent: [{email, joined}]}`; `/v1/invites/send {email}` approves the invitee, emails `inviteMail(invitee, inviter)` with reply-to the inviter, and answers the new list. 409 when the invitee already has Cloud, 403 when no invites are left. `/v1/access` sets `joinedAt` the first time an approved user checks in, which the inviter sees as Joined.
- Email sign-in never uses Firebase's own mailer: `/v1/email-link` asks Identity Toolkit for the link (runtime SA has the custom role `fridayEmailLinks`, only `firebaseauth.users.sendEmail`), rewrites it to this service's `/signin` with the app's `state`, and sends it through Resend (`RESEND_API_KEY` from secret `friday-resend-api-key`, a send-only key restricted to vastveit.dev). Capped by `EMAILS_PER_ADDRESS_PER_DAY` (5) and `EMAILS_PER_CALLER_PER_DAY` (20). The page completes the link by itself when the same browser asked for it.
- The sign-in page keeps the Firebase session in the browser; when it already has one, the app handoff still needs a click, so no other site can push a refresh token into a `friday://` launch.

## ANTI-PATTERNS
- Never ship the Gemini key to the app; it lives only in Secret Manager (`friday-gemini-api-key`).
- Do not run the README's gcloud/Firestore/IAM/secret commands without the owner's approval.
- Do not use an HTTP-referrer-restricted browser key for the macOS token refresh.
- Keep client access to `fridayQuota` and `fridayInvites` denied in Firestore rules.
- Sign-in must start and finish on the same Mac; its nonce expires after 30 minutes.
- `gcloud run deploy --source` prompts to create the Artifact Registry repo unless `CLOUDSDK_CORE_DISABLE_PROMPTS=1` is set.
- Resend refuses a domain-scoped key until that domain's status is exactly `verified` (`partially_verified` is not enough); deploying with such a key breaks every sign-in email. Check `resend domains get <id>` first.

## COMMANDS
```bash
cd server && bun test
cd server && bun index.ts           # local, HOST 127.0.0.1, PORT 8080
server/deploy.sh                    # owner only
bun server/invite.ts a@b.com        # owner only: approve and email an invite
bun server/invite.ts --list         # who is waiting
```

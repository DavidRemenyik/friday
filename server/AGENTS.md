# server/ - Friday gateway

Bun + TypeScript proxy on Cloud Run that lets signed-in users run Friday without their own Google Cloud project. It verifies a Firebase ID token, meters a daily quota, and calls the Gemini API with a server-held key. Distinct runtime, deploy and test suite from the Swift app, so it has its own file.

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Routes, auth, env parsing | `index.ts` `gateway()` | `/health`, `/signin`, `POST /v1/live-token`, `POST /v1/generate`, public `POST /v1/invite` (the website's invite form) |
| Quota | `quota.ts` | `MemoryQuota` locally, `FirestoreQuota` (collection `fridayQuota`, TTL `deleteAfter`) on Cloud Run |
| Invite requests | `quota.ts` `Invites` | `MemoryInvites` locally, `FirestoreInvites` (collection `fridayInvites`, one document per email) on Cloud Run |
| Browser sign-in page | `signin.ts` | Firebase Google + email link, CSP, no-store |
| Tests | `gateway.test.ts` | local JWKS + fake Gemini upstream |
| Deploy | `deploy.sh` | `gcloud run deploy --source`, service `friday-gateway`, us-central1 |
| Owner-only setup | `README.md` | GCP/Firestore/IAM/secret commands |
| Swift client | `../Sources/Friday/Account.swift` | `request(_:body:)` builds `<gatewayURL>/v1/<path>`; `LiveSession.swift` calls `live-token` |
| Gateway URL / Firebase key in the app | `../Sources/Friday/Support.swift` | UserDefaults `gatewayURL`/`firebaseAPIKey`, else Info.plist `FridayGatewayURL`/`FirebaseAPIKey` written by `scripts/bundle.sh` |

## CONVENTIONS
- Cloud mode is detected by `K_SERVICE`; `JWKS_URL` is local-test only and throws on Cloud Run.
- `/v1/generate` allows only `gemini-3.8-flash` and `gemini-3.5-flash-lite`; `live-token` mints `gemini-3.8-live` tokens (30 min).
- Errors: 401 bad auth, 429 quota, 503 missing key or quota store, 502 upstream.
- Quota is per user per UTC day (`LIVE_SESSIONS_PER_DAY` 10, `GENERATE_CALLS_PER_DAY` 100); attempts count even when upstream fails.
- `/v1/invite` needs no token and answers CORS preflight; it is capped per calling address (last `x-forwarded-for` entry) by `INVITES_PER_DAY` (5) through the same quota store. `site/main.js` holds the gateway URL it posts to.
- Health is `/health`: Cloud Run reserves paths ending in `z`.
- Service is public (`--no-invoker-iam-check`, required by the org policy); access control is the in-app Firebase check alone.

## ANTI-PATTERNS
- Never ship the Gemini key to the app; it lives only in Secret Manager (`friday-gemini-api-key`).
- Do not run the README's gcloud/Firestore/IAM/secret commands without the owner's approval.
- Do not use an HTTP-referrer-restricted browser key for the macOS token refresh.
- Keep client access to `fridayQuota` and `fridayInvites` denied in Firestore rules.
- Sign-in must start and finish on the same Mac; its nonce expires after 30 minutes.
- `gcloud run deploy --source` prompts to create the Artifact Registry repo unless `CLOUDSDK_CORE_DISABLE_PROMPTS=1` is set.

## COMMANDS
```bash
cd server && bun test
cd server && bun index.ts           # local, HOST 127.0.0.1, PORT 8080
server/deploy.sh                    # owner only
```

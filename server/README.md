# Friday gateway

Run locally with `bun install`, `bun test`, and `bun run start`. The default listener is `127.0.0.1:8080`; `PORT=0` picks a free port. Local mode uses volatile quota; `JWKS_URL` may point to a local test JWKS. Cloud Run uses Firestore and only Google's verifier keys.

| Request | Response |
| --- | --- |
| `GET /health` | `200 {"ok":true}` (Cloud Run reserves paths ending in `z`, so not `/healthz`) |
| `GET /source` | `302` to the GitHub repository, the source offer AGPL-3.0 section 13 asks of a network service. A hosted fork must point it at its own modified source |
| `GET /signin?state=<app nonce>` | Firebase Google and email-link sign-in page |
| `GET /signin` | Website sign-in: Friday Cloud access status and the DMG download |
| `POST /v1/email-link` with `{email,state?}` | `{ok:true}`; emails a Friday-styled sign-in link through Resend (no Firebase mailer), 429 past the daily caps |
| `POST /v1/invites` | `{left,sent:[{email,joined}]}` for a Cloud user; `left` is null for `OWNER_EMAILS` |
| `POST /v1/invites/send` with `{email}` | Approves and emails the invitee, answers the updated list; 403 when none are left (`INVITES_PER_USER`, default 3), 409 when they already have Cloud |
| `POST /v1/access` | `{email,access:"approved"|"waitlist"}`; a waitlisted caller is recorded in `fridayInvites` |
| `GET /v1/plan` | `{plan,budget,used,purchasable:false}` for the signed-in account (`budget` and `used` in microdollars; default plan `free`) |
| `POST /v1/plan` with `{plan}` | Sets `free` (200) or records `planInterest` for `mini`/`pro`/`max` and answers 409 `{status:"coming_soon",plan}` without changing the plan |
| `POST /v1/admin/plan` with `{uid,plan}` | Owner-only (`OWNER_EMAILS`); grants any plan (`free`, `mini`, `pro`, `max`) to a Firebase UID |
| `POST /v1/account/discovery` with `{channel,detail?}` | `{ok:true,stored:boolean}`; stores the optional onboarding attribution answer once per account (first write wins; 14 allowed channels, `detail` max 200 chars) |
| `GET /v1/live` (WebSocket, `Authorization: Bearer`) | Relays Gemini Live with the model pinned to `gemini-3.8-live`, charges each turn's `usageMetadata`, closes with 1008 when the day's budget is spent; 403 unless the verified email is approved (`bun invite.ts <email>`) or in `OWNER_EMAILS` |
| `POST /v1/generate` with `{model,body,stream?}` | Gemini `generateContent` JSON and status, or the SSE stream; charged from `usageMetadata` |
| `POST /v1/invite` with `{email,github?}` | `{ok:true}`; no sign-in, CORS open for the website's form |

Invite requests are stored in the Firestore collection `fridayInvites` (one document per email, so a repeat overwrites) and capped by `INVITES_PER_DAY` (default 5) per calling address and UTC day; read them in the Firebase console. Live and generate require `Authorization: Bearer <Firebase ID token>`. `401` means invalid/missing authentication; `429` means the day's usage is spent or Gemini rate-limited; `503` means missing Gemini key or unavailable quota storage. Every Firebase UID has an account plan (`free` by default, stored in `fridayQuota/<sha256 uid>-account` without a `deleteAfter` TTL) with a per-plan daily budget per UTC day, owners included, priced from each reply's real token counts at the paid-tier rates in `index.ts` `prices`. Defaults scale from `DAILY_BUDGET_USD` (default 3 for `free`): `free` 1x ($3), `mini` 2x ($6), `pro` 5x ($15, 2.5x mini), `max` 25x ($75, 5x pro), overridable with `PLAN_BUDGET_FREE_USD`, `PLAN_BUDGET_MINI_USD`, `PLAN_BUDGET_PRO_USD`, and `PLAN_BUDGET_MAX_USD`. Paid plans currently keep the same daily UTC reset (monthly reset is out of scope until a payment provider is added). A request or Live session starts only while some budget is left, so the last one can overshoot slightly. Per-user budgets are not a project-wide spend cap.

## Owner-approved setup only

Confirm billing is enabled on `friday-voice-tvomt`. Run these from the repository root only after approval:

```bash
PROJECT=friday-voice-tvomt
REGION=europe-west1
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com \
  firestore.googleapis.com secretmanager.googleapis.com generativelanguage.googleapis.com \
  firebase.googleapis.com identitytoolkit.googleapis.com securetoken.googleapis.com --project="$PROJECT"

# Only if the project does not already have a (default) database.
gcloud firestore databases create --database='(default)' --type=firestore-native --location="$REGION" --project="$PROJECT"
gcloud firestore fields ttls update deleteAfter --collection-group=fridayQuota --database='(default)' \
  --enable-ttl --project="$PROJECT"

gcloud iam service-accounts create friday-gateway --project="$PROJECT"
RUNTIME="friday-gateway@$PROJECT.iam.gserviceaccount.com"
gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$RUNTIME" --role=roles/datastore.user
BUILD_SA="$(gcloud builds get-default-service-account --project="$PROJECT")"
gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$BUILD_SA" --role=roles/run.builder
```

In Firebase Console, add Firebase to `friday-voice-tvomt` if needed and register a web app. Under Authentication → Sign-in method, enable Google (select a support email) and Email/Password → Email link (passwordless sign-in). Use the web app's `apiKey`, `authDomain`, and `projectId`. Do not use an HTTP-referrer-only browser key for the macOS refresh request; restrict the Firebase API key to the required Firebase APIs. Deny Firebase clients direct access to `fridayQuota` and `fridayInvites` in Firestore Security Rules; the Cloud Run service account uses IAM.

In Google AI Studio → API keys, import/select `friday-voice-tvomt` and create a dedicated Gemini API key. Store it and the Firebase web key via hidden input (Bash; no key files):

```bash
(
  set +x
  read -r -s -p "Gemini API key: " KEY; printf '\n'
  printf %s "$KEY" | gcloud secrets create friday-gemini-api-key --data-file=- --replication-policy=automatic --project="$PROJECT"
  read -r -s -p "Firebase web API key: " KEY; printf '\n'
  printf %s "$KEY" | gcloud secrets create friday-firebase-web-api-key --data-file=- --replication-policy=automatic --project="$PROJECT"
)
for SECRET in friday-gemini-api-key friday-firebase-web-api-key; do
  gcloud secrets add-iam-policy-binding "$SECRET" --project="$PROJECT" \
    --member="serviceAccount:$RUNTIME" --role=roles/secretmanager.secretAccessor
done

PROJECT="$PROJECT" REGION="$REGION" bash server/deploy.sh
gcloud run services describe friday-gateway --region="$REGION" --project="$PROJECT" --format='value(status.url)'
```

The deploying principal needs permission to deploy Cloud Run source and act as the runtime service account. After deploying, add the gateway **hostname** in Firebase Authentication → Settings → Authorized domains for email links and Google sign-in. Set the app's `gatewayURL` to the HTTPS origin and `firebaseAPIKey` to the public Firebase web key (or provide `FirebaseAPIKey` in Info.plist). Never give the Gemini key to the app. Start and finish the browser sign-in on the same Mac with Friday running; the in-memory callback nonce expires after 30 minutes.

## Context service (owner-approved setup only)

The encrypted cloud context (`context.ts`) runs on a Confidential Space VM. Its vault-wrapping key can only be used by a workload whose attestation shows the production Confidential Space image, debugging disabled since boot, and an image digest listed in `scripts/context-digests.txt`. Run once, after approval:

```bash
PROJECT=friday-voice-tvomt
REGION=europe-west1
NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
gcloud services enable compute.googleapis.com confidentialcomputing.googleapis.com cloudkms.googleapis.com \
  iamcredentials.googleapis.com sts.googleapis.com artifactregistry.googleapis.com --project="$PROJECT"
gcloud artifacts repositories create friday --repository-format=docker --location="$REGION" --project="$PROJECT"

gcloud kms keyrings create friday --location="$REGION" --project="$PROJECT"
gcloud kms keys create friday-vault-wrap --keyring=friday --location="$REGION" --project="$PROJECT" \
  --purpose=asymmetric-encryption --default-algorithm=rsa-decrypt-oaep-3072-sha256 --protection-level=software

gcloud iam workload-identity-pools create friday-context --location=global --project="$PROJECT"
gcloud iam workload-identity-pools providers create-oidc attestation-verifier --location=global \
  --workload-identity-pool=friday-context --project="$PROJECT" \
  --issuer-uri=https://confidentialcomputing.googleapis.com/ --allowed-audiences=https://sts.googleapis.com \
  --attribute-mapping="google.subject=assertion.sub" \
  --attribute-condition="assertion.swname == 'CONFIDENTIAL_SPACE' && assertion.dbgstat == 'disabled-since-boot' && assertion.submods.container.image_digest in ['sha256:none']"
POOL="principalSet://iam.googleapis.com/projects/$NUMBER/locations/global/workloadIdentityPools/friday-context/*"
for ROLE in roles/cloudkms.cryptoKeyDecrypter roles/cloudkms.publicKeyViewer; do
  gcloud kms keys add-iam-policy-binding friday-vault-wrap --keyring=friday --location="$REGION" --project="$PROJECT" \
    --member="$POOL" --role="$ROLE"
done

gcloud iam service-accounts create friday-context --project="$PROJECT"
VM_SA="friday-context@$PROJECT.iam.gserviceaccount.com"
for ROLE in roles/datastore.user roles/logging.logWriter roles/confidentialcomputing.workloadUser; do
  gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$VM_SA" --role="$ROLE"
done
gcloud artifacts repositories add-iam-policy-binding friday --location="$REGION" --project="$PROJECT" \
  --member="serviceAccount:$VM_SA" --role=roles/artifactregistry.reader

for GROUP in records inbox audit fridayAgentTokens; do
  gcloud firestore fields ttls update deleteAfter --collection-group="$GROUP" --database='(default)' --enable-ttl --project="$PROJECT"
done

gcloud compute addresses create friday-context --region="$REGION" --project="$PROJECT"
gcloud compute firewall-rules create friday-context-web --project="$PROJECT" --network=default \
  --direction=INGRESS --allow=tcp:80,tcp:443 --target-tags=friday-context --source-ranges=0.0.0.0/0
gcloud compute addresses describe friday-context --region="$REGION" --project="$PROJECT" --format='value(address)'
```

The service account gets no KMS role: only the attested workload (the pool principal) can decrypt or read the key. Point `context.friday.vastveit.dev` at the static address with a DNS-only (grey cloud) A record on Cloudflare, since a proxied record would end TLS outside the TEE. Add `context.friday.vastveit.dev` to Firebase Authentication's authorized domains so the OAuth consent page can sign in. Deny Firebase clients access to `fridayVault`, `fridayAgentTokens` and `fridayOAuthClients` in the Firestore rules. Then deploy with `server/deploy-context.sh`; it rewrites the provider's attribute condition to the digests in `scripts/context-digests.txt` on every run, so remove a digest there (and deploy) to stop that image from unwrapping keys. The VM's first boot issues the certificate; check `gcloud compute instances get-serial-port-output friday-context` or Cloud Logging, then `curl "https://context.friday.vastveit.dev/v1/context/attest?nonce=$(head -c32 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=')"`.

## Protocol sources

- Live `gemini-3.8-live`: [ephemeral token guide](https://aistudio.google.com/docs/live-api/ephemeral-tokens), [Live wire reference](https://aistudio.google.com/api-reference/live), [v1beta REST discovery](https://generativelanguage.googleapis.com/$discovery/rest?version=v1beta). The REST `AuthToken` schema uses `bidiGenerateContentSetup` and a `fieldMask` for the SDK's `liveConnectConstraints`; it locks model and audio modality while leaving voice, tools, and resumption handles client-settable. WebSocket: `v1beta` `BidiGenerateContentConstrained`, `access_token` query parameter. The current guide specifies `v1beta` for ephemeral tokens, not the older `v1alpha` endpoint.
- Generation: [gemini-4-neon](https://aistudio.google.com/docs/models/gemini-4-neon), [gemini-3.8-flash](https://aistudio.google.com/docs/models/gemini-3.8-flash), [gemini-3.5-flash-lite](https://aistudio.google.com/docs/models/gemini-3.5-flash-lite), [generateContent](https://aistudio.google.com/api-reference/generate-content).
- Firebase: [ID token verification](https://firebase.google.com/docs/auth/admin/verify-id-tokens), [Google sign-in](https://firebase.google.com/docs/auth/web/google-signin), [email-link sign-in](https://firebase.google.com/docs/auth/web/email-link-auth), [REST refresh](https://firebase.google.com/docs/reference/rest/auth#section-refresh-token).
- Cloud: [Firestore commit](https://cloud.google.com/firestore/docs/reference/rest/v1/projects.databases.documents/commit), [write preconditions](https://cloud.google.com/firestore/docs/reference/rest/v1/Precondition), [Cloud Run source deploy](https://cloud.google.com/run/docs/deploying-source-code).

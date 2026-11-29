#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

PROJECT="${PROJECT:-friday-voice-tvomt}"
REGION="${REGION:-europe-west1}"
ZONE="${ZONE:-europe-west1-b}"
VM="${VM:-friday-context}"
CONTEXT_HOST="${CONTEXT_HOST:-context.friday.vastveit.dev}"
OWNER_EMAILS="${OWNER_EMAILS:-kristian@agrointel.no;kristianvastveit@gmail.com}"
IDENTITY="friday-context@$PROJECT.iam.gserviceaccount.com"
IMAGE="$REGION-docker.pkg.dev/$PROJECT/friday/context"
DIGESTS=../scripts/context-digests.txt
NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
KMS_KEY_VERSION="projects/$PROJECT/locations/$REGION/keyRings/friday/cryptoKeys/friday-vault-wrap/cryptoKeyVersions/${KMS_VERSION:-1}"
WIP_PROVIDER="projects/$NUMBER/locations/global/workloadIdentityPools/friday-context/providers/attestation-verifier"
FIREBASE_API_KEY="$(gcloud secrets versions access latest --secret=friday-firebase-web-api-key --project="$PROJECT")"

TAG="$IMAGE:$(git rev-parse --short HEAD)"
CONFIG="$(mktemp)"
trap 'rm -f "$CONFIG"' EXIT
printf 'steps:\n- name: gcr.io/cloud-builders/docker\n  args: [build, -f, Dockerfile.context, -t, "%s", .]\nimages: ["%s"]\n' "$TAG" "$TAG" > "$CONFIG"
gcloud builds submit --project="$PROJECT" --region="$REGION" --config="$CONFIG" .
DIGEST="$(gcloud artifacts docker images describe "$TAG" --project="$PROJECT" --format='value(image_summary.digest)')"
[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "No image digest for $TAG" >&2; exit 1; }
echo "Image digest: $DIGEST"
if grep -q . "$DIGESTS" 2>/dev/null; then
  grep -qx "$DIGEST" "$DIGESTS" || echo "$DIGEST" >> "$DIGESTS"
else
  echo "$DIGEST" > "$DIGESTS"
fi

ALLOWED="$(grep -E '^sha256:[0-9a-f]{64}$' "$DIGESTS" | sed "s/.*/'&'/" | paste -sd, -)"
gcloud iam workload-identity-pools providers update-oidc attestation-verifier \
  --project="$PROJECT" --location=global --workload-identity-pool=friday-context \
  --attribute-condition="assertion.swname == 'CONFIDENTIAL_SPACE' && assertion.dbgstat == 'disabled-since-boot' && assertion.submods.container.image_digest in [$ALLOWED]"

METADATA="^~^tee-image-reference=$IMAGE@$DIGEST~tee-restart-policy=Always~tee-container-log-redirect=true"
for NAME in CONTEXT_HOST OWNER_EMAILS KMS_KEY_VERSION WIP_PROVIDER FIREBASE_API_KEY; do
  METADATA+="~tee-env-$NAME=${!NAME}"
done
METADATA+="~tee-env-FIREBASE_PROJECT_ID=$PROJECT~tee-env-FIRESTORE_PROJECT_ID=$PROJECT~tee-env-FIREBASE_AUTH_DOMAIN=friday.vastveit.dev"
[[ -n "${ACME_EMAIL:-}" ]] && METADATA+="~tee-env-ACME_EMAIL=$ACME_EMAIL"

if gcloud compute instances describe "$VM" --project="$PROJECT" --zone="$ZONE" >/dev/null 2>&1; then
  gcloud compute instances add-metadata "$VM" --project="$PROJECT" --zone="$ZONE" --metadata="$METADATA"
  gcloud compute instances reset "$VM" --project="$PROJECT" --zone="$ZONE"
else
  gcloud compute instances create "$VM" --project="$PROJECT" --zone="$ZONE" \
    --machine-type=n2d-standard-2 --confidential-compute-type=SEV --maintenance-policy=TERMINATE --shielded-secure-boot \
    --image-project=confidential-space-images --image-family=confidential-space \
    --service-account="$IDENTITY" --scopes=cloud-platform \
    --address=friday-context --tags=friday-context \
    --metadata="$METADATA"
fi
echo "Deployed $IMAGE@$DIGEST to $VM; commit $DIGESTS and rebuild the app so it trusts the new digest."

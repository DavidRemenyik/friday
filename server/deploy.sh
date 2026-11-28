#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

PROJECT="${PROJECT:-friday-voice-tvomt}"
REGION="${REGION:-us-central1}"
SERVICE="${SERVICE:-friday-gateway}"
FIREBASE_PROJECT_ID="${FIREBASE_PROJECT_ID:-$PROJECT}"
FIREBASE_AUTH_DOMAIN="${FIREBASE_AUTH_DOMAIN:-$FIREBASE_PROJECT_ID.firebaseapp.com}"
IDENTITY="friday-gateway@$PROJECT.iam.gserviceaccount.com"

gcloud run deploy "$SERVICE" \
  --project="$PROJECT" --region="$REGION" --source=. --service-account="$IDENTITY" \
  --no-invoker-iam-check --max-instances=5 --timeout=120s \
  --set-env-vars="FIREBASE_PROJECT_ID=$FIREBASE_PROJECT_ID,FIREBASE_AUTH_DOMAIN=$FIREBASE_AUTH_DOMAIN,FIRESTORE_PROJECT_ID=$PROJECT,LIVE_SESSIONS_PER_DAY=${LIVE_SESSIONS_PER_DAY:-10},GENERATE_CALLS_PER_DAY=${GENERATE_CALLS_PER_DAY:-100},OWNER_EMAILS=${OWNER_EMAILS:-kristian@agrointel.no;kristianvastveit@gmail.com}" \
  --set-secrets="GEMINI_API_KEY=friday-gemini-api-key:latest,FIREBASE_API_KEY=friday-firebase-web-api-key:latest,RESEND_API_KEY=friday-resend-api-key:latest"

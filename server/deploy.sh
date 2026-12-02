#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

PROJECT="${PROJECT:-friday-voice-tvomt}"
REGION="${REGION:-europe-west1}"
SERVICE="${SERVICE:-friday-gateway}"
FIREBASE_PROJECT_ID="${FIREBASE_PROJECT_ID:-$PROJECT}"
FIREBASE_AUTH_DOMAIN="${FIREBASE_AUTH_DOMAIN:-friday.vastveit.dev}"
IDENTITY="friday-gateway@$PROJECT.iam.gserviceaccount.com"

gcloud run deploy "$SERVICE" \
  --project="$PROJECT" --region="$REGION" --source=. --service-account="$IDENTITY" \
  --no-invoker-iam-check --max-instances=5 --timeout=3600s \
  --set-env-vars="FIREBASE_PROJECT_ID=$FIREBASE_PROJECT_ID,FIREBASE_AUTH_DOMAIN=$FIREBASE_AUTH_DOMAIN,FIRESTORE_PROJECT_ID=$PROJECT,DAILY_BUDGET_USD=${DAILY_BUDGET_USD:-3},OWNER_EMAILS=${OWNER_EMAILS:-kristian@agrointel.no;kristianvastveit@gmail.com},APNS_KEY_ID=${APNS_KEY_ID:-9X7FH892H8},APNS_TEAM_ID=${APNS_TEAM_ID:-CVJWS3US42},APNS_BUNDLE_ID=${APNS_BUNDLE_ID:-com.kristianvastveit.friday},E2B_TEMPLATE=${E2B_TEMPLATE:-}" \
  --set-secrets="GEMINI_API_KEY=friday-gemini-api-key:latest,FIREBASE_API_KEY=friday-firebase-web-api-key:latest,RESEND_API_KEY=friday-resend-api-key:latest,APNS_KEY_P8=friday-apns-key:latest,E2B_API_KEY=friday-e2b-api-key:latest"

#!/usr/bin/env bash
set -euo pipefail

ENDPOINT="${AZURE_TRUSTED_SIGNING_ENDPOINT:-https://neu.codesigning.azure.net}"
ACCOUNT="${AZURE_TRUSTED_SIGNING_ACCOUNT:-orbit-codesign}"
PROFILE="${AZURE_TRUSTED_SIGNING_PROFILE:-orbit-public}"
TSA_URL="${FRIDAY_TSA_URL:-http://timestamp.acs.microsoft.com}"
APP_NAME="Friday"
APP_URL="https://friday.vastveit.dev"

usage() {
  cat <<'EOF' >&2
Usage: sign-windows.sh [--endpoint URL] [--account NAME] [--profile NAME] [--name TITLE] FILE [FILE...]

Authenticode-signs Windows PE binaries with Azure Artifact Signing (Trusted Signing) via jsign.
Auth order:
  1. AZURE_TENANT_ID + AZURE_CLIENT_ID + AZURE_CLIENT_SECRET (CI service principal)
  2. Logged-in Azure CLI (`az account get-access-token --resource https://codesigning.azure.net`)
EOF
  exit 2
}

FILES=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --endpoint) ENDPOINT="${2:-}"; shift 2 ;;
    --account) ACCOUNT="${2:-}"; shift 2 ;;
    --profile) PROFILE="${2:-}"; shift 2 ;;
    --name) APP_NAME="${2:-}"; shift 2 ;;
    --url) APP_URL="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    --) shift; FILES+=("$@"); break ;;
    -*) echo "error: unknown option: $1" >&2; usage ;;
    *) FILES+=("$1"); shift ;;
  esac
done

[ "${#FILES[@]}" -gt 0 ] || usage
for f in "${FILES[@]}"; do
  [ -f "$f" ] || { echo "error: file not found: $f" >&2; exit 1; }
done

command -v jsign >/dev/null 2>&1 || {
  echo "error: jsign is required (macOS: brew install jsign)" >&2
  exit 1
}

KEYSTORE="${ENDPOINT#https://}"
KEYSTORE="${KEYSTORE#http://}"
KEYSTORE="${KEYSTORE%/}"
ALIAS="${ACCOUNT}/${PROFILE}"

TOKEN_FILE=""
cleanup() {
  if [ -n "$TOKEN_FILE" ]; then
    rm -f "$TOKEN_FILE"
  fi
}
trap cleanup EXIT INT TERM

AUTH_ARGS=()
if [ -n "${AZURE_TENANT_ID:-}" ] && [ -n "${AZURE_CLIENT_ID:-}" ] && [ -n "${AZURE_CLIENT_SECRET:-}" ]; then
  :
else
  command -v az >/dev/null 2>&1 || {
    echo "error: set AZURE_TENANT_ID/AZURE_CLIENT_ID/AZURE_CLIENT_SECRET or log in with az CLI" >&2
    exit 1
  }
  TOKEN_FILE="$(mktemp)"
  chmod 0600 "$TOKEN_FILE"
  env -u SSL_CERT_FILE -u SSL_CERT_DIR \
    az account get-access-token \
      --resource https://codesigning.azure.net \
      --query accessToken -o tsv > "$TOKEN_FILE"
  [ -s "$TOKEN_FILE" ] || { echo "error: failed to acquire Azure Artifact Signing token" >&2; exit 1; }
  AUTH_ARGS=(--storepass "file:${TOKEN_FILE}")
fi

env -u SSL_CERT_FILE -u SSL_CERT_DIR \
  jsign \
    --storetype TRUSTEDSIGNING \
    --keystore "$KEYSTORE" \
    "${AUTH_ARGS[@]}" \
    --alias "$ALIAS" \
    --alg SHA-256 \
    --tsaurl "$TSA_URL" \
    --tsmode RFC3161 \
    --name "$APP_NAME" \
    --url "$APP_URL" \
    "${FILES[@]}"

#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SWIFT_SETUP="${1:-$REPO_ROOT/Sources/Friday/Setup.swift}"

exec bun "$SCRIPT_DIR/check-setup-parity.ts" "$SWIFT_SETUP" "$REPO_ROOT"

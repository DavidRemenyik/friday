#!/usr/bin/env bash
set -euo pipefail

REPO="kristianvast/friday"
STAGE_DIR=""
TAG=""
TARGET=""
TITLE=""
DRY_RUN=0

usage() {
  cat <<'EOF' >&2
Usage: publish-release.sh --dir DIR [OPTIONS]

Creates a non-Latest GitHub Release for Friday Windows/Linux and uploads all
staged files in safe order using flat `<os>--<filename>` asset names:
  1. Immutable versioned artifacts (.exe/.tar.gz, .sha256, .sig)
  2. Mutable aliases (windows--FridaySetup.exe*)
  3. Manifest signatures (*--latest.json.sig)
  4. Manifests (*--latest.json, *--latest.txt)

Local release procedure:
  1. Build Windows release friday.exe and FridaySetup.exe (with signed friday.exe embedded)
  2. Sign Windows binaries on macOS:
       rust/scripts/sign-windows.sh --name "Friday" friday.exe
       rust/scripts/sign-windows.sh --name "Friday Setup" FridaySetup.exe
  3. Build/download signed Linux tarball (release-desktop CI or build-tarball.sh)
  4. Stage and sign manifests:
       rust/scripts/stage-release.sh --out /tmp/friday-release \
         --windows-exe FridaySetup.exe --linux-tarball friday-<ver>-linux-x86_64.tar.gz \
         --base-url https://friday.vastveit.dev
  5. Publish GitHub Release (keeps Mac release as Latest):
       rust/scripts/publish-release.sh --dir /tmp/friday-release
  6. Update `desktopRelease` in site-v2/worker.js to the new tag and push main.

Options:
  --dir DIR          Staged release directory from stage-release.sh (required)
  --tag TAG          GitHub release tag (default: desktop-<version>-<build>)
  --target SHA       Git commit/branch for the tag (default: commit in latest.json)
  --title TITLE      Release title (default: Friday for Windows and Linux <version>)
  --repo OWNER/REPO  GitHub repository (default: kristianvast/friday)
  --dry-run          Print release metadata and upload order without calling GitHub
  -h, --help         Show this help
EOF
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir) STAGE_DIR="${2:-}"; shift 2 ;;
    --tag) TAG="${2:-}"; shift 2 ;;
    --target) TARGET="${2:-}"; shift 2 ;;
    --title) TITLE="${2:-}"; shift 2 ;;
    --repo) REPO="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage ;;
    *) echo "error: unknown option: $1" >&2; usage ;;
  esac
done

[ -n "$STAGE_DIR" ] || usage
[ -d "$STAGE_DIR/releases" ] || { echo "error: missing releases/ directory in $STAGE_DIR" >&2; exit 1; }
STAGE_DIR="$(cd "$STAGE_DIR" && pwd)"

command -v gh >/dev/null 2>&1 || { echo "error: gh CLI is required" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "error: python3 is required" >&2; exit 1; }

run_gh() {
  env -u SSL_CERT_FILE -u SSL_CERT_DIR gh "$@"
}

MANIFEST=""
for cand in "$STAGE_DIR/releases/windows/latest.json" "$STAGE_DIR/releases/linux/latest.json"; do
  if [ -f "$cand" ]; then
    MANIFEST="$cand"
    break
  fi
done
[ -n "$MANIFEST" ] || { echo "error: no latest.json found under $STAGE_DIR/releases" >&2; exit 1; }

read_manifest_field() {
  python3 - "$MANIFEST" "$1" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
val = data.get(sys.argv[2], "")
print("" if val is None else val)
PY
}

VERSION="$(read_manifest_field version)"
BUILD="$(read_manifest_field build)"
COMMIT="$(read_manifest_field commit)"

[ -n "$VERSION" ] || { echo "error: version missing from $MANIFEST" >&2; exit 1; }
[ -n "$TAG" ] || TAG="desktop-${VERSION}-${BUILD}"
[ -n "$TARGET" ] || TARGET="$COMMIT"
[ -n "$TITLE" ] || TITLE="Friday for Windows and Linux ${VERSION}"
[ -n "$TARGET" ] || { echo "error: pass --target or ensure commit is set in $MANIFEST" >&2; exit 1; }

TMP_STAGE="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_STAGE"
}
trap cleanup EXIT INT TERM

IMMUTABLE=()
MUTABLE_ALIAS=()
MUTABLE_SIGS=()
MUTABLE_MANIFEST=()

while IFS= read -r rel_path; do
  [ -n "$rel_path" ] || continue
  rest="${rel_path#releases/}"
  os_dir="${rest%%/*}"
  base_name="${rest#*/}"
  case "$base_name" in
    */*) echo "error: nested release path not supported: $rel_path" >&2; exit 1 ;;
  esac
  asset_name="${os_dir}--${base_name}"
  src="$STAGE_DIR/$rel_path"
  dst="$TMP_STAGE/$asset_name"
  ln "$src" "$dst" 2>/dev/null || cp "$src" "$dst"
  case "$base_name" in
    FridaySetup.exe|FridaySetup.exe.sha256|FridaySetup.exe.sig)
      MUTABLE_ALIAS+=("$dst") ;;
    latest.json.sig)
      MUTABLE_SIGS+=("$dst") ;;
    latest.json|latest.txt)
      MUTABLE_MANIFEST+=("$dst") ;;
    *)
      IMMUTABLE+=("$dst") ;;
  esac
done < <(cd "$STAGE_DIR" && find releases -type f | LC_ALL=C sort)

[ "${#IMMUTABLE[@]}" -gt 0 ] || { echo "error: no release artifacts found under $STAGE_DIR/releases" >&2; exit 1; }

upload_batch() {
  local f
  for f in "$@"; do
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '[dry-run] upload %s -> %s (%s)\n' "$(basename "$f")" "$TAG" "$REPO"
    else
      run_gh release upload "$TAG" "$f" --repo "$REPO" --clobber
    fi
  done
}

NOTES="Friday ${VERSION} (build ${BUILD}, commit ${TARGET:0:7}) for Windows and Linux. Download via https://friday.vastveit.dev."

if [ "$DRY_RUN" -eq 1 ]; then
  printf '[dry-run] release create %s (repo=%s target=%s title=%s latest=false)\n' "$TAG" "$REPO" "$TARGET" "$TITLE"
else
  if ! run_gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    run_gh release create "$TAG" \
      --repo "$REPO" \
      --target "$TARGET" \
      --title "$TITLE" \
      --notes "$NOTES" \
      --latest=false
  fi
fi

upload_batch "${IMMUTABLE[@]}"
[ "${#MUTABLE_ALIAS[@]}" -eq 0 ] || upload_batch "${MUTABLE_ALIAS[@]}"
[ "${#MUTABLE_SIGS[@]}" -eq 0 ] || upload_batch "${MUTABLE_SIGS[@]}"
[ "${#MUTABLE_MANIFEST[@]}" -eq 0 ] || upload_batch "${MUTABLE_MANIFEST[@]}"

total=$(( ${#IMMUTABLE[@]} + ${#MUTABLE_ALIAS[@]} + ${#MUTABLE_SIGS[@]} + ${#MUTABLE_MANIFEST[@]} ))
echo "Published ${total} assets to GitHub release ${TAG} on ${REPO} (--latest=false)"
echo "Next: set desktopRelease = \"${TAG}\" in site-v2/worker.js and push main."

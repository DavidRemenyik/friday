#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${FRIDAY_SIGN_IDENTITY:-Developer ID Application: Kristian Vastveit (CVJWS3US42)}"
PROFILE="${FRIDAY_NOTARY_PROFILE:-friday-notary}"
APP=".build/Friday.app"

if [ "$(git branch --show-current)" != main ]; then
    echo "Release only from main."
    exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
    echo "Commit or remove these first, so the release is exactly main:"
    git status --short
    exit 1
fi

if [ -n "${FRIDAY_NOTARY_KEY:-}" ]; then
    NOTARY=(--key "$FRIDAY_NOTARY_KEY" --key-id "$FRIDAY_NOTARY_KEY_ID" --issuer "$FRIDAY_NOTARY_ISSUER")
else
    NOTARY=(--keychain-profile "$PROFILE")
fi
if ! xcrun notarytool history "${NOTARY[@]}" >/dev/null 2>&1; then
    echo "Notary credentials don't work. Set FRIDAY_NOTARY_KEY, FRIDAY_NOTARY_KEY_ID and FRIDAY_NOTARY_ISSUER, or create the profile '$PROFILE' once with:"
    echo "  xcrun notarytool store-credentials $PROFILE --key <AuthKey_ID.p8> --key-id <KEY_ID> --issuer <ISSUER_ID>"
    exit 1
fi

[ -n "${GITHUB_ACTIONS:-}" ] || git push origin main
scripts/bundle.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG=".build/Friday-$VERSION.dmg"

STAGE="$(mktemp -d)"
ditto "$APP" "$STAGE/Friday.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname Friday -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait
xcrun stapler staple "$DMG"
xcrun stapler staple "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
spctl --assess --type execute --verbose=2 "$APP"

mkdir -p site-v2/download
cp "$DMG" site-v2/download/Friday.dmg
(cd site-v2 && env -u SSL_CERT_FILE -u SSL_CERT_DIR wrangler deploy)
LOCAL=$(shasum "$DMG" | cut -d' ' -f1)
LIVE=$(env -u SSL_CERT_FILE -u SSL_CERT_DIR curl -fsSL -H 'Cache-Control: no-cache' https://friday.vastveit.dev/download/Friday.dmg | shasum | cut -d' ' -f1)
if [ "$LIVE" != "$LOCAL" ]; then
    echo "friday.vastveit.dev serves $LIVE, not this release ($LOCAL)"
    exit 1
fi
echo "RELEASED $DMG, build $(git rev-list --count HEAD) at $(git rev-parse --short HEAD), live on friday.vastveit.dev"

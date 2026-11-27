#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${FRIDAY_SIGN_IDENTITY:-Developer ID Application: Kristian Vastveit (CVJWS3US42)}"
PROFILE="${FRIDAY_NOTARY_PROFILE:-friday-notary}"
APP=".build/Friday.app"

if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    echo "No notary profile '$PROFILE'. Create it once with:"
    echo "  xcrun notarytool store-credentials $PROFILE --key <AuthKey_ID.p8> --key-id <KEY_ID> --issuer <ISSUER_ID>"
    exit 1
fi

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

xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler staple "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
spctl --assess --type execute --verbose=2 "$APP"
echo "RELEASED $DMG"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${FRIDAY_SIGN_IDENTITY:-Developer ID Application: Kristian Vastveit (CVJWS3US42)}"
APP=".build/Friday.app"
INSTALL="/Applications/Friday.app"

swift build -c release --product Friday
BIN="$(swift build -c release --show-bin-path)/Friday"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Friday"
cp site-v2/fonts/Doto-latin.woff2 site-v2/fonts/Doto-OFL.txt "$APP/Contents/Resources/"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Friday</string>
    <key>CFBundleDisplayName</key><string>Friday</string>
    <key>CFBundleIdentifier</key><string>com.kristianvastveit.friday</string>
    <key>CFBundleExecutable</key><string>Friday</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>com.kristianvastveit.friday.auth</string>
        <key>CFBundleURLSchemes</key><array><string>friday</string></array>
    </dict></array>
    <key>FridayGatewayURL</key><string>https://friday-gateway-620690384067.europe-west1.run.app</string>
    <key>FirebaseAPIKey</key><string>AIzaSyBOFFWj9kmKo8rGsPKNRG9eu3t_eOhTa54</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Friday listens for her name on this Mac and hears you while a conversation is open.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>Friday recognizes her name on this Mac, without sending audio anywhere.</string>
    <key>NSAppleEventsUsageDescription</key><string>Friday controls apps on your behalf when you ask it to.</string>
</dict>
</plist>
PLIST

codesign --force --options runtime --timestamp --entitlements scripts/Friday.entitlements \
    --sign "$IDENTITY" --identifier com.kristianvastveit.friday "$APP"
codesign --verify --deep --strict "$APP"
rm -rf "$INSTALL"
ditto "$APP" "$INSTALL"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL"
echo "INSTALLED $INSTALL"

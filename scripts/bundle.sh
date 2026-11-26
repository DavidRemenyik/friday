#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${FRIDAY_SIGN_IDENTITY:-Apple Development: Kristian Vastveit (ZDX5PWZ3D7)}"
APP="build/Friday.app"

swift build -c release --product Friday
BIN="$(swift build -c release --show-bin-path)/Friday"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Friday"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Friday</string>
    <key>CFBundleDisplayName</key><string>Friday</string>
    <key>CFBundleIdentifier</key><string>com.kristianvastveit.friday</string>
    <key>CFBundleExecutable</key><string>Friday</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>com.kristianvastveit.friday.auth</string>
        <key>CFBundleURLSchemes</key><array><string>friday</string></array>
    </dict></array>
    <key>FridayGatewayURL</key><string>https://friday-gateway-620690384067.us-central1.run.app</string>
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

codesign --force --sign "$IDENTITY" --identifier com.kristianvastveit.friday "$APP"
codesign --verify --deep --strict "$APP"
echo "BUNDLED $APP"

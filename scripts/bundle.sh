#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="release"
RELAUNCH=0
SKIP_INSTALL="${FRIDAY_SKIP_INSTALL:-0}"
for arg in "$@"; do
    case "$arg" in
        --debug) CONFIG="debug" ;;
        --release) CONFIG="release" ;;
        --relaunch) RELAUNCH=1 ;;
        --no-install) SKIP_INSTALL=1 ;;
        -h|--help)
            echo "Usage: scripts/bundle.sh [--debug|--release] [--relaunch] [--no-install]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

cert_authority() {
    codesign -dvv "$1" 2>&1 | awk -F= '/^Authority=/{print $2; exit}'
}

identity() {
    if [ -n "${FRIDAY_SIGN_IDENTITY:-}" ]; then echo "$FRIDAY_SIGN_IDENTITY"; return; fi
    local valid kind dir
    valid=$(security find-identity -v -p codesigning)
    for kind in "Developer ID Application" "Apple Development"; do
        if grep -q "\"$kind: " <<<"$valid"; then
            grep -o "\"$kind: [^\"]*\"" <<<"$valid" | head -1 | tr -d '"'
            return
        fi
    done
    if ! security find-identity -p codesigning | grep -q '"Friday Local"'; then
        dir=$(mktemp -d)
        /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Friday Local" \
            -keyout "$dir/key.pem" -out "$dir/cert.pem" -addext "keyUsage=critical,digitalSignature" \
            -addext "extendedKeyUsage=critical,codeSigning" -addext "basicConstraints=critical,CA:false" 2>/dev/null
        /usr/bin/openssl pkcs12 -export -inkey "$dir/key.pem" -in "$dir/cert.pem" -name "Friday Local" \
            -passout pass:friday -out "$dir/id.p12"
        security import "$dir/id.p12" -P friday -T /usr/bin/codesign >/dev/null
        rm -rf "$dir"
        echo "Created the signing certificate \"Friday Local\" in your login keychain" >&2
    fi
    echo "Friday Local"
}

IDENTITY="$(identity)"
TIMESTAMP="--timestamp=none"
[[ "$IDENTITY" == "Developer ID Application:"* ]] && TIMESTAMP="--timestamp"
echo "Building ($CONFIG) and signing with $IDENTITY"
APP=".build/Friday.app"
INSTALL="/Applications/Friday.app"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
CHANNEL="${FRIDAY_BUILD_CHANNEL:-local}"
COMMIT="$(git rev-parse HEAD 2>/dev/null || true)"
BRANCH="$(git branch --show-current 2>/dev/null || true)"
DIRTY_TAG="<false/>"
if [ -n "$(git status --porcelain 2>/dev/null || true)" ]; then DIRTY_TAG="<true/>"; fi
xml_escape() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
SOURCE_REPO_LINE=""
if [ "$CHANNEL" != "release" ] && [ -d .git ]; then
    SOURCE_REPO_LINE="    <key>FridaySourceRepo</key><string>$(xml_escape "$(pwd)")</string>"
fi
PREV_AUTHORITY=""
[ -d "$INSTALL" ] && PREV_AUTHORITY="$(cert_authority "$INSTALL" || true)"

swift build -c "$CONFIG" --product Friday
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Friday"

AGENT_CHAT_APP="${FRIDAY_AGENT_CHAT_APP:-}"
AGENT_CHAT_STAGE=""
cleanup_agent_chat() {
    if [ -n "$AGENT_CHAT_STAGE" ]; then
        rm -rf "$AGENT_CHAT_STAGE"
    fi
}
trap cleanup_agent_chat EXIT

if [ -z "$AGENT_CHAT_APP" ] && [ "${FRIDAY_SKIP_AGENT_CHAT:-0}" != "1" ]; then
    AGENT_CHAT_SOURCE="${FRIDAY_AGENT_CHAT_SOURCE:-../friday-desktop}"
    if [ -f "$AGENT_CHAT_SOURCE/scripts/build-desktop-artifact.ts" ]; then
        AGENT_CHAT_STAGE="$(mktemp -d)"
        echo "Building Friday Agent Chat from $AGENT_CHAT_SOURCE"
        (
            cd "$AGENT_CHAT_SOURCE"
            if ! command -v pnpm >/dev/null; then
                mkdir -p "$AGENT_CHAT_STAGE/bin"
                printf '#!/bin/sh\nexec corepack pnpm "$@"\n' > "$AGENT_CHAT_STAGE/bin/pnpm"
                chmod +x "$AGENT_CHAT_STAGE/bin/pnpm"
                PATH="$AGENT_CHAT_STAGE/bin:$PATH"
            fi
            CSC_NAME="${IDENTITY#*: }" PATH="$PWD/node_modules/.bin:$PATH" \
                node scripts/build-desktop-artifact.ts --platform mac --target dir --arch arm64 --signed --output-dir "$AGENT_CHAT_STAGE"
        )
        AGENT_CHAT_APP="$(find "$AGENT_CHAT_STAGE" -maxdepth 3 -name 'Friday Agent Chat.app' -type d | head -1 || true)"
    fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN" "$APP/Contents/MacOS/Friday"
if [ -n "$AGENT_CHAT_APP" ] && [ -d "$AGENT_CHAT_APP" ]; then
    ditto "$AGENT_CHAT_APP" "$APP/Contents/Helpers/Friday Agent Chat.app"
fi
for bundle in "$(dirname "$BIN")"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
cp site-v2/fonts/Doto-latin.woff2 site-v2/fonts/Doto-OFL.txt scripts/local-server.sh scripts/manim-render.sh "$APP/Contents/Resources/"
[ -f CLA.md ] && cp CLA.md "$APP/Contents/Resources/CLA.md"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
CONTEXT_DIGESTS="$(awk '/^sha256:[[:xdigit:]]+$/ && length($0) == 71 { print "        <string>" $0 "</string>" }' scripts/context-digests.txt 2>/dev/null || true)"
cat > "$APP/Contents/Info.plist" <<PLIST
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
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>com.kristianvastveit.friday.auth</string>
        <key>CFBundleURLSchemes</key><array><string>friday</string></array>
    </dict></array>
    <key>FridayGatewayURL</key><string>https://friday-gateway-620690384067.europe-west1.run.app</string>
    <key>FridayContextURL</key><string>https://context.friday.vastveit.dev</string>
    <key>FridayTestFlightURL</key><string>https://testflight.apple.com/join/wg38agYN</string>
    <key>FridayUpdateURL</key><string>https://friday.vastveit.dev/download/latest.json</string>
    <key>FridayRepoURL</key><string>https://github.com/kristianvast/friday</string>
    <key>FridayTeamID</key><string>CVJWS3US42</string>
    <key>FridayBuildChannel</key><string>$(xml_escape "$CHANNEL")</string>
    <key>FridayBuildCommit</key><string>$(xml_escape "$COMMIT")</string>
    <key>FridayBuildBranch</key><string>$(xml_escape "$BRANCH")</string>
    <key>FridayBuildDirty</key>$DIRTY_TAG
$SOURCE_REPO_LINE
    <key>FridayContextDigests</key><array>
$CONTEXT_DIGESTS
    </array>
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

codesign --force --options runtime "$TIMESTAMP" --entitlements scripts/Friday.entitlements \
    --sign "$IDENTITY" --identifier com.kristianvastveit.friday "$APP"
codesign --verify --deep --strict "$APP"
NEW_AUTHORITY="$(cert_authority "$APP" || true)"

if [ "$SKIP_INSTALL" = "1" ]; then
    echo "BUNDLED $APP"
    exit 0
fi

if [ "$RELAUNCH" = "1" ]; then
    pkill -f "^$INSTALL/Contents/MacOS/Friday" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -f "^$INSTALL/Contents/MacOS/Friday" >/dev/null 2>&1 || break
        sleep 0.2
    done
fi

rm -rf "$INSTALL"
ditto "$APP" "$INSTALL"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL"
echo "INSTALLED $INSTALL"

if [ -n "$PREV_AUTHORITY" ] && [ -n "$NEW_AUTHORITY" ] && [ "$PREV_AUTHORITY" != "$NEW_AUTHORITY" ]; then
    echo ""
    echo "Signing certificate changed:"
    echo "  before: $PREV_AUTHORITY"
    echo "  now:    $NEW_AUTHORITY"
    echo "macOS ties Accessibility and Screen Recording to the signing certificate."
    echo "If permissions stop working, remove Friday in System Settings -> Privacy & Security"
    echo "or run once:"
    echo "  tccutil reset Accessibility com.kristianvastveit.friday && tccutil reset ScreenCapture com.kristianvastveit.friday"
fi

if [ "$RELAUNCH" = "1" ]; then
    TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" open "$INSTALL"
fi

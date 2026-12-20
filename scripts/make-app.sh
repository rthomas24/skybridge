#!/bin/bash
# Builds dist/Skybridge.app from the SwiftPM executable and signs it.
#
# Signing matters here: macOS ties Screen Recording and Accessibility grants to the code
# signature, so an unsigned or ad-hoc build loses its grants on every rebuild.
#
#   SKYBRIDGE_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/make-app.sh
#
# With no identity set, the first valid codesigning identity in the keychain is used
# (an Apple Development certificate is enough for local testing), then ad-hoc as a last
# resort. Release builds need a Developer ID identity plus notarisation, which this
# script does not do. The app is not sandboxed: a sandboxed app cannot use Accessibility.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
BUNDLE_ID="${SKYBRIDGE_BUNDLE_ID:-dev.skybridge.Skybridge}"
APP="dist/Skybridge.app"

swift build -c "$CONFIG" --product Skybridge
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Skybridge"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Skybridge"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Skybridge</string>
    <key>CFBundleDisplayName</key><string>Skybridge</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>Skybridge</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

IDENTITY="${SKYBRIDGE_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) .*/\1/p' | head -1)"
fi
if [ -n "$IDENTITY" ]; then
    codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
    echo "Signed with: $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "Signed ad hoc: permission grants will reset on every rebuild."
fi
codesign --verify --strict "$APP"
echo "Built $APP"

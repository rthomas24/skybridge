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
# resort. This script is for building on your own Mac. The download for other people is
# made by scripts/package.sh, which calls this one with SKYBRIDGE_STRICT_SIGN=1.
# The app is not sandboxed: a sandboxed app cannot use Accessibility.
#
#   SKYBRIDGE_UNIVERSAL=1      build for Apple silicon and Intel, not just this Mac
#   SKYBRIDGE_APP=path.app     where to put the app (default dist/Skybridge.app)
#   SKYBRIDGE_APP_NAME=name    the name macOS shows (default Skybridge)
#   SKYBRIDGE_VERSION, SKYBRIDGE_BUILD
#   SKYBRIDGE_DEVELOPER=1      include the measuring and debugging switches; never in a release
#   SKYBRIDGE_STRICT_SIGN=1    switch on updates (see Resources/sparkle-public-key.txt), use SKYBRIDGE_SIGN_IDENTITY exactly, with a secure timestamp,
#                              and stop on any problem instead of falling back to ad hoc
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
BUNDLE_ID="${SKYBRIDGE_BUNDLE_ID:-dev.skybridge.Skybridge}"
APP="${SKYBRIDGE_APP:-dist/Skybridge.app}"
APP_NAME="${SKYBRIDGE_APP_NAME:-Skybridge}"
VERSION="${SKYBRIDGE_VERSION:-0.1.0}"
BUILD="${SKYBRIDGE_BUILD:-1}"
STRICT="${SKYBRIDGE_STRICT_SIGN:-0}"
if [ "$STRICT" = 1 ] && [ -z "${SKYBRIDGE_SIGN_IDENTITY:-}" ]; then
    echo "SKYBRIDGE_STRICT_SIGN needs SKYBRIDGE_SIGN_IDENTITY." >&2
    exit 1
fi

BUILD_ARGS=(-c "$CONFIG")
SCRATCH=.build
if [ "${SKYBRIDGE_UNIVERSAL:-0}" = 1 ]; then BUILD_ARGS+=(--arch arm64 --arch x86_64); fi
if [ "${SKYBRIDGE_DEVELOPER:-0}" = 1 ]; then
    if [ "$STRICT" = 1 ]; then echo "A release cannot include the developer switches." >&2; exit 1; fi
    # Kept apart, so that nothing compiled this way can end up in another build.
    SCRATCH=.build/developer
    BUILD_ARGS+=(-Xswiftc -DSKYBRIDGE_DEVELOPER --scratch-path "$SCRATCH")
fi
swift build "${BUILD_ARGS[@]}" --product Skybridge
BIN="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/Skybridge"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Skybridge"
# The linker notes where each file was compiled, which includes the account name of whoever
# built it. Nothing needs that in the app.
strip -S "$APP/Contents/MacOS/Skybridge"

# App icon and the monochrome menu bar template (Resources/, from the v2 logo).
mkdir -p "$APP/Contents/Resources"
cp Resources/Skybridge.icns Resources/SkybridgeTemplate.png Resources/SkybridgeTemplate@2x.png \
    "$APP/Contents/Resources/"

# Sparkle, for one-click updates. Its XPC services are only for sandboxed apps.
SPARKLE="$SCRATCH/artifacts/sparkle/Sparkle"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$FRAMEWORK"
rm -rf "$FRAMEWORK/XPCServices" "$FRAMEWORK/Versions/B/XPCServices"
cp "$SPARKLE/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"

# Only a release updates itself, and only to something signed with the matching private
# key. A build of your own is never replaced by the published one.
UPDATE_KEYS=""
KEY_FILE="Resources/sparkle-public-key.txt"
if [ "$STRICT" = 1 ] && [ -f "$KEY_FILE" ]; then
    UPDATE_KEYS="<key>SUFeedURL</key><string>https://github.com/rthomas24/skybridge/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key><string>$(tr -d '[:space:]' < "$KEY_FILE")</string>
    <key>SUVerifyUpdateBeforeExtraction</key><true/>
    <key>SURequireSignedFeed</key><true/>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>Skybridge</string>
    <key>CFBundleIconFile</key><string>Skybridge</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSUIElement</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    ${UPDATE_KEYS}
</dict>
</plist>
PLIST

# Signs from the inside out, as macOS requires. Arguments are passed to codesign.
sign_all() {
    local part
    for part in "$FRAMEWORK/Versions/B/Autoupdate" "$FRAMEWORK/Versions/B/Updater.app" "$FRAMEWORK" "$APP"; do
        codesign --force "$@" "$part" || return 1
    done
}

IDENTITY="${SKYBRIDGE_SIGN_IDENTITY:-}"
if [ "$STRICT" = 1 ]; then
    sign_all --options runtime --timestamp --sign "$IDENTITY"
    codesign --verify --deep --strict "$APP"
    echo "Built $APP, signed with: $IDENTITY"
    exit 0
fi
if [ -z "$IDENTITY" ]; then
    # `security` lists revoked and expired certificates as "valid identities" with a
    # CSSMERR_ note. Signing with one succeeds but the result fails verification and
    # will not launch, so skip them.
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep -v 'CSSMERR_' \
        | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) .*/\1/p' | head -1)"
fi
sign_ad_hoc() {
    sign_all --sign -
    echo "Signed ad hoc: permission grants will reset on every rebuild."
}
if [ -n "$IDENTITY" ]; then
    if sign_all --options runtime --timestamp=none --sign "$IDENTITY" \
        && codesign --verify --deep --strict "$APP" 2>/dev/null; then
        echo "Signed with: $IDENTITY"
    else
        echo "Identity $IDENTITY did not produce a verifiable signature." >&2
        sign_ad_hoc
    fi
else
    sign_ad_hoc
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP"

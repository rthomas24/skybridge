#!/bin/bash
# Makes the Skybridge disk image that other people can download.
#
#   scripts/package.sh check      say what is still missing for a release (changes nothing)
#   scripts/package.sh release    build, sign, notarize, staple and verify the download
#   scripts/package.sh verify F   check a finished release disk image again
#   scripts/package.sh local      LOCAL TEST ONLY image: ad hoc signed, never for users
#
# A release needs three things on this Mac:
#   1. A "Developer ID Application" certificate with its private key in the keychain.
#      With more than one, name it: SKYBRIDGE_SIGN_IDENTITY="Developer ID Application: …"
#   2. Notary credentials saved in the keychain under a profile name. Run it yourself, it
#      asks for the Apple Account, the Team ID and an app-specific password:
#          xcrun notarytool store-credentials skybridge-notary
#      Another profile name can be given with SKYBRIDGE_NOTARY_PROFILE.
#   3. The key that signs updates, in the keychain, with its public half committed in
#      Resources/sparkle-public-key.txt. See Docs/RELEASING.md.
#
# The finished file only appears under dist/release once every check has passed. Nothing
# here publishes anything.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${SKYBRIDGE_VERSION:-0.1.0}"
BUILD="${SKYBRIDGE_BUILD:-$(git rev-list --count HEAD)}"
PROFILE="${SKYBRIDGE_NOTARY_PROFILE:-skybridge-notary}"
RELEASE_ID="dev.skybridge.Skybridge"
MIN_MACOS="14.0"
FEED="https://github.com/rthomas24/skybridge/releases/latest/download/appcast.xml"
PUBLIC_KEY="Resources/sparkle-public-key.txt"
WORK="$PWD/dist/work"
MOUNT=""

fail() { echo "error: $*" >&2; exit 1; }
unmount() { if [ -n "$MOUNT" ]; then hdiutil detach "$MOUNT" -quiet || true; rmdir "$MOUNT" 2>/dev/null || true; MOUNT=""; fi; }
trap unmount EXIT

# Developer ID Application identities that macOS does not mark as revoked or expired,
# as "HASH name" lines.
developer_ids() {
    security find-identity -v -p codesigning 2>/dev/null | grep -v 'CSSMERR_' \
        | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "\(Developer ID Application: .*\)".*/\1 \2/p'
}

IDENTITY=""
MISSING=0
missing() { echo "MISSING  $*"; MISSING=1; }
preflight() {
    local found count
    found="$(developer_ids || true)"
    if [ -n "${SKYBRIDGE_SIGN_IDENTITY:-}" ]; then
        found="$(grep -F -- "$SKYBRIDGE_SIGN_IDENTITY" <<<"$found" || true)"
    fi
    count="$(grep -c . <<<"$found" || true)"
    if [ "$count" = 1 ]; then
        IDENTITY="${found%% *}"
        echo "ok       certificate: ${found#* }"
    elif [ "$count" = 0 ]; then
        missing "a usable \"Developer ID Application\" certificate in the keychain."
        echo "         Only the Account Holder of a paid Apple Developer Program team can create one:"
        echo "         https://developer.apple.com/help/account/certificates/create-developer-id-certificates/"
        echo "         Apple Development certificates cannot sign a download."
    else
        missing "a choice of certificate. Set SKYBRIDGE_SIGN_IDENTITY to one of:"
        sed 's/^/         /' <<<"$found"
    fi

    local answer
    if answer="$(xcrun notarytool history --keychain-profile "$PROFILE" 2>&1)"; then
        echo "ok       notary credentials: profile $PROFILE"
    else
        missing "working notary credentials in keychain profile \"$PROFILE\". notarytool said:"
        head -5 <<<"$answer" | sed 's/^/         /'
        echo "         To save them, run: xcrun notarytool store-credentials $PROFILE"
    fi

    # Without it, people who install this version could never update from inside the app.
    if [ -f "$PUBLIC_KEY" ] && [ "$(tr -d '[:space:]' < "$PUBLIC_KEY" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" = 32 ]; then
        echo "ok       update key: $PUBLIC_KEY"
    else
        missing "the public half of the update-signing key in $PUBLIC_KEY. See Docs/RELEASING.md."
    fi

    if [ -z "$(git status --porcelain)" ]; then
        echo "ok       source: clean at $(git rev-parse --short HEAD)"
    else
        missing "a clean checkout. Commit or set aside local changes first."
    fi
    [ "$MISSING" = 0 ]
}

make_image() { # app, image, volume name
    local stage="$WORK/stage"
    rm -rf "$stage" "$2"
    mkdir -p "$stage"
    ditto "$1" "$stage/$(basename "$1")"
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -volname "$3" -srcfolder "$stage" -fs HFS+ -format UDZO "$2"
    hdiutil verify -quiet "$2"
}

notarize() { # file. The exit status alone does not say whether Apple accepted it.
    local result="$WORK/notary.plist" id status
    echo "Sending $(basename "$1") to Apple's notary service…"
    xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --timeout 1h \
        --output-format plist > "$result" || { cat "$result" >&2; fail "the notary service did not finish."; }
    status="$(plutil -extract status raw "$result" 2>/dev/null || echo unknown)"
    id="$(plutil -extract id raw "$result" 2>/dev/null || echo unknown)"
    if [ "$status" != Accepted ]; then
        xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
        fail "notarization of $(basename "$1") ended as \"$status\" (submission $id)."
    fi
    echo "Accepted: $id"
}

check_app() { # app, bundle id. True for release and local builds alike.
    local bin="$1/Contents/MacOS/Skybridge" plist="$1/Contents/Info.plist" arch info entitlements
    codesign --verify --deep --strict "$1" || fail "the signature does not verify."
    [ "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$2" ] || fail "unexpected bundle identifier."
    [ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" = "$MIN_MACOS" ] || fail "unexpected minimum macOS."
    for arch in arm64 x86_64; do
        lipo "$bin" -verify_arch "$arch" || fail "the app has no $arch code."
        info="$(vtool -arch "$arch" -show-build "$bin")"
        grep -q "minos $MIN_MACOS\$" <<<"$info" \
            || fail "the $arch code does not target macOS $MIN_MACOS."
    done
    # Everything it links must come with macOS or sit inside the app, or it would only
    # start on the build Mac.
    if otool -L "$bin" | sed '/:$/d' | awk '{print $1}' \
        | grep -vE '^(/usr/lib/|/System/Library/|@rpath/Sparkle\.framework/)'; then
        fail "the app links the libraries above, which are not part of macOS."
    fi
    info="$(otool -l "$bin")"
    grep -q '@executable_path/../Frameworks' <<<"$info" || fail "the app would not find Sparkle."
    for arch in arm64 x86_64; do
        lipo "$1/Contents/Frameworks/Sparkle.framework/Sparkle" -verify_arch "$arch" || fail "Sparkle has no $arch code."
    done
    info="$(codesign -dv "$1" 2>&1)"
    grep -q 'flags=.*runtime' <<<"$info" || fail "the hardened runtime is off."
    entitlements="$(codesign -d --entitlements - "$1" 2>/dev/null)"
    if grep -q get-task-allow <<<"$entitlements"; then
        fail "the debugging entitlement is on."
    fi
    echo "ok       $(basename "$1"): Apple silicon and Intel, macOS $MIN_MACOS or later, hardened runtime"
}

mount_image() {
    unmount
    MOUNT="$(mktemp -d "${TMPDIR:-/tmp}/skybridge-image.XXXXXX")"
    hdiutil attach "$1" -readonly -nobrowse -mountpoint "$MOUNT" -quiet || fail "the image does not open."
}

verify_release() { # image
    local image="$1" app signature key
    [ -f "$image" ] || fail "no such file: $image"
    codesign --verify --strict "$image" || fail "the disk image is not signed."
    xcrun stapler validate "$image" || fail "no notarization ticket is stapled to the image."
    spctl --assess --type open --context context:primary-signature "$image" \
        || fail "Gatekeeper rejects the disk image."
    mount_image "$image"
    app="$MOUNT/Skybridge.app"
    [ -L "$MOUNT/Applications" ] || fail "the image has no Applications shortcut."
    check_app "$app" "$RELEASE_ID"
    signature="$(codesign -dvv "$app" 2>&1)"
    grep -q '^Authority=Developer ID Application: ' <<<"$signature" || fail "the app is not signed with a Developer ID."
    grep -q '^Timestamp=' <<<"$signature" || fail "the signature has no secure timestamp."
    [ "$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist" 2>/dev/null)" = "$(tr -d '[:space:]' < "$PUBLIC_KEY")" ] \
        || fail "the app does not carry the update key, so it could not update itself."
    [ "$(plutil -extract SUFeedURL raw "$app/Contents/Info.plist" 2>/dev/null)" = "$FEED" ] || fail "unexpected update address."
    for key in SURequireSignedFeed SUVerifyUpdateBeforeExtraction; do
        [ "$(plutil -extract $key raw "$app/Contents/Info.plist" 2>/dev/null)" = true ] || fail "$key is off."
    done
    if grep -aq SKYBRIDGE_BENCH "$app/Contents/MacOS/Skybridge"; then fail "the app has the developer switches."; fi
    if grep -rqa "/Users/" "$app/Contents/MacOS"; then fail "the app contains a path from the Mac that built it."; fi
    xcrun stapler validate "$app" || fail "no notarization ticket is stapled to the app."
    spctl --assess --type execute "$app" || fail "Gatekeeper rejects the app."
    unmount
    echo "ok       $image is signed, notarized, stapled and accepted by Gatekeeper on this Mac"
}

release() {
    preflight || fail "nothing was built. A release needs everything marked MISSING above."
    local app="$WORK/Skybridge.app" image="$WORK/Skybridge-$VERSION.dmg" final="dist/release/Skybridge-$VERSION.dmg"
    [ ! -e "$final" ] || fail "$final already exists. Move it away or raise SKYBRIDGE_VERSION."
    local source; source="$(git rev-parse HEAD)"
    rm -rf "$WORK"; mkdir -p "$WORK"
    SKYBRIDGE_DEVELOPER=0 SKYBRIDGE_UNIVERSAL=1 SKYBRIDGE_STRICT_SIGN=1 SKYBRIDGE_SIGN_IDENTITY="$IDENTITY" \
        SKYBRIDGE_BUNDLE_ID="$RELEASE_ID" SKYBRIDGE_APP="$app" SKYBRIDGE_APP_NAME=Skybridge \
        SKYBRIDGE_VERSION="$VERSION" SKYBRIDGE_BUILD="$BUILD" CONFIG=release scripts/make-app.sh
    check_app "$app" "$RELEASE_ID"
    [ -z "$(git status --porcelain)" ] && [ "$(git rev-parse HEAD)" = "$source" ] \
        || fail "the source changed during the build."

    # The app gets its own ticket first, so it still opens offline once it has been copied
    # out of the image. A zip can be notarized but not stapled; it is only the envelope.
    ditto -c -k --keepParent "$app" "$WORK/Skybridge.zip"
    notarize "$WORK/Skybridge.zip"
    xcrun stapler staple "$app"

    make_image "$app" "$image" Skybridge
    codesign --force --timestamp --sign "$IDENTITY" "$image"
    notarize "$image"
    xcrun stapler staple "$image"
    verify_release "$image"

    # The feed that installed copies read. Signed with the private key in the keychain.
    local feed="$WORK/feed"
    mkdir -p "$feed" dist/release
    cp "$image" "$feed/"
    .build/artifacts/sparkle/Sparkle/bin/generate_appcast \
        --download-url-prefix "https://github.com/rthomas24/skybridge/releases/download/v$VERSION/" \
        -o "$feed/appcast.xml" "$feed"
    grep -q 'sparkle:edSignature=' "$feed/appcast.xml" || fail "the download is not signed in the update feed."
    grep -q '^edSignature: ' "$feed/appcast.xml" || fail "the update feed itself is not signed."
    mv "$feed/appcast.xml" dist/release/appcast.xml
    mv "$image" "$final"
    (cd dist/release && shasum -a 256 "$(basename "$final")" > "$(basename "$final").sha256")
    rm -rf "$WORK" # or macOS may open this spare copy instead of the installed app
    echo "Ready to publish: $final"
}

# Same build and layout, but with its own name and identifier so that it cannot be taken
# for the download and does not touch the permissions of an installed Skybridge.
local_test() {
    local id="dev.skybridge.LocalTest" name="Skybridge Local Test"
    local app="$WORK/$name.app" final="dist/local-test/LOCAL-TEST-ONLY-Skybridge-$VERSION.dmg"
    rm -rf "$WORK"; mkdir -p "$WORK" dist/local-test
    SKYBRIDGE_UNIVERSAL=1 SKYBRIDGE_BUNDLE_ID="$id" SKYBRIDGE_APP="$app" SKYBRIDGE_APP_NAME="$name" \
        SKYBRIDGE_VERSION="$VERSION" SKYBRIDGE_BUILD="$BUILD" CONFIG=release scripts/make-app.sh
    # An ad hoc signature has no team, so the hardened runtime would refuse Sparkle.
    cat > "$WORK/local.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
PLIST
    codesign --force --options runtime --entitlements "$WORK/local.entitlements" --sign - "$app"
    check_app "$app" "$id"
    make_image "$app" "$final" "$name"
    mount_image "$final"
    check_app "$MOUNT/$name.app" "$id"
    unmount
    rm -rf "$WORK"
    echo "LOCAL TEST ONLY, not notarized, do not give this to anyone: $final"
}

case "${1:-}" in
    check) if preflight; then echo "Ready: scripts/package.sh release"; else echo "Not ready for a release."; exit 1; fi ;;
    release) release ;;
    verify) [ $# = 2 ] || fail "usage: scripts/package.sh verify Skybridge-$VERSION.dmg"; verify_release "$2" ;;
    local) local_test ;;
    *) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/SkybridgeFixtures.app
mkdir -p "$app/Contents/MacOS"
swiftc -parse-as-library probes/Fixtures.swift -o "$app/Contents/MacOS/SkybridgeFixtures"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.skybridge.Fixtures</string>
<key>CFBundleExecutable</key><string>SkybridgeFixtures</string>
<key>CFBundleName</key><string>Skybridge Fixtures</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/SkybridgeFixtures" --check
echo "Built $app"

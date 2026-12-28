#!/bin/bash
# Measures how fast Skybridge feels: previews appearing, a clicked window coming to the
# front, coming back to the grid, and how busy the app is while idle.
#
#   scripts/bench.sh [label]      writes dist/bench/<label>.json and prints a summary
#
# It builds a signed test copy at dist/bench/Skybridge.app (never the installed app),
# opens two fictional fixture apps, runs the scripted measurements for about a minute and
# quits all three. The test copy takes over the screen while it runs. Screen Recording and
# Accessibility must already be allowed for Skybridge; the script changes no permission.
set -euo pipefail
cd "$(dirname "$0")/.."
LABEL="${1:-run}"
OUT="$PWD/dist/bench"
mkdir -p "$OUT"

fixture() { # name, bundle id
    local app="$OUT/$1.app"
    mkdir -p "$app/Contents/MacOS"
    cp "$OUT/fixtures-bin" "$app/Contents/MacOS/SkybridgeFixtures"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>SkybridgeFixtures</string>
<key>CFBundleName</key><string>$1</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
    codesign --force --sign - "$app" 2>/dev/null
}
swiftc -O -parse-as-library probes/Fixtures.swift -o "$OUT/fixtures-bin"
fixture "Bench Fixtures" dev.skybridge.BenchFixtures
fixture "Bench Fixtures Late" dev.skybridge.BenchFixturesLate

if [ "${SKYBRIDGE_BENCH_SKIP_BUILD:-0}" != 1 ]; then
    SKYBRIDGE_APP="$OUT/Skybridge.app" scripts/make-app.sh > "$OUT/build.log" 2>&1 || { tail -30 "$OUT/build.log"; exit 1; }
fi

RESULT="$OUT/$LABEL.json"
rm -f "$RESULT"
open -n "$OUT/Bench Fixtures.app" --args --fast
sleep 2
open -n "$OUT/Skybridge.app" --env SKYBRIDGE_BENCH="$RESULT" --env SKYBRIDGE_BENCH_QUICK="${SKYBRIDGE_BENCH_QUICK:-0}" --env SKYBRIDGE_BENCH_OLDSHOW="${SKYBRIDGE_BENCH_OLDSHOW:-0}" --env SKYBRIDGE_BENCH_LAUNCH="$OUT/Bench Fixtures Late.app"
sleep 5
for _ in $(seq 1 300); do pgrep -f "$OUT/Skybridge.app" > /dev/null || break; sleep 1; done
pkill -f "$OUT/Skybridge.app" && echo "Stopped the test copy after 5 minutes." >&2
pkill -f "$OUT/Bench Fixtures" || true
[ -f "$RESULT" ] || { echo "No result." >&2; exit 1; }
python3 - "$RESULT" <<'PY'
import json, sys
report = json.load(open(sys.argv[1]))
if "error" in report: print("ERROR:", report["error"])
print("finished phase:", report.get("phase"))
print(f"{'metric':38} {'n':>4} {'median':>9} {'p90':>9} {'max':>9}")
for name, m in sorted(report["metricsMs"].items()):
    print(f"{name:38} {m['n']:4d} {m['median']:9.1f} {m['p90']:9.1f} {m['max']:9.1f}")
for name, n in sorted(report["counts"].items()): print(f"{name:38} {n:4d}")
PY

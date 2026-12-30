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
    SKYBRIDGE_DEVELOPER=1 SKYBRIDGE_APP="$OUT/Skybridge.app" scripts/make-app.sh > "$OUT/build.log" 2>&1 || { tail -30 "$OUT/build.log"; exit 1; }
fi

# Never in anyone's way: not while another copy of Skybridge shows anything, and not while
# somebody uses the Mac. Any copy counts, whatever its name, so look at the program itself.
cat > "$OUT/busy.swift" <<'SWIFT'
import AppKit
let own = CommandLine.arguments[1]
let copies = Set(NSWorkspace.shared.runningApplications.filter {
    ($0.bundleIdentifier ?? "").lowercased().contains("skybridge") || $0.executableURL?.lastPathComponent.hasPrefix("Skybridge") == true
}.filter { $0.executableURL?.path.hasPrefix(own) != true }.map { Int($0.processIdentifier) })
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let shows = list.contains { row in
    guard let pid = row[kCGWindowOwnerPID as String] as? Int, copies.contains(pid), let layer = row[kCGWindowLayer as String] as? Int,
          let box = row[kCGWindowBounds as String] as? [String: Double] else { return false }
    return layer < 25 && (box["Height"] ?? 0) > 60
}
exit(shows ? 1 : 0)
SWIFT
swiftc -O "$OUT/busy.swift" -o "$OUT/busy"
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF / 1e9); exit}'; }
"$OUT/busy" "$OUT" || { echo "NOT RUN: another copy of Skybridge is on the screen." >&2; exit 3; }
[ "$(idle)" -ge "${SKYBRIDGE_BENCH_IDLE:-120}" ] || { echo "NOT RUN: the Mac is in use." >&2; exit 3; }

RESULT="$OUT/$LABEL.json"
rm -f "$RESULT"
open -n "$OUT/Bench Fixtures.app" --args --fast --windows "${SKYBRIDGE_BENCH_WINDOWS:-4}"
# CPU time that WindowServer has used, twice a second, to set beside Skybridge's own.
SERVER="$(pgrep -x WindowServer | head -1)"
(while sleep 0.5; do echo "$(perl -MTime::HiRes=time -e 'printf "%.3f", time') $(ps -o time= -p "$SERVER")"; done) > "$OUT/server.log" &
SAMPLER=$!
trap 'kill $SAMPLER 2>/dev/null || true' EXIT
sleep 2
open -n "$OUT/Skybridge.app" --env SKYBRIDGE_BENCH="$RESULT" --env SKYBRIDGE_BENCH_QUICK="${SKYBRIDGE_BENCH_QUICK:-0}" --env SKYBRIDGE_BENCH_LOOP="${SKYBRIDGE_BENCH_LOOP:-}" --env SKYBRIDGE_BENCH_LAUNCH="$OUT/Bench Fixtures Late.app"
sleep 5
for _ in $(seq 1 600); do
    pgrep -f "$OUT/Skybridge.app" > /dev/null || break
    if [ "$(idle)" -lt 2 ] || ! "$OUT/busy" "$OUT"; then
        pkill -f "$OUT/Skybridge.app" || true
        pkill -f "$OUT/Bench Fixtures" || true
        rm -f "$RESULT"
        echo "STOPPED: somebody came back to the Mac." >&2
        exit 4
    fi
    sleep 0.5
done
pkill -f "$OUT/Skybridge.app" && echo "Stopped the test copy after 5 minutes." >&2
pkill -f "$OUT/Bench Fixtures" || true
[ -f "$RESULT" ] || { echo "No result." >&2; exit 1; }
python3 - "$RESULT" "$OUT/server.log" <<'PY'
import json, sys
report = json.load(open(sys.argv[1]))
rows = []
for line in open(sys.argv[2]):
    at, used = line.split()
    total = 0.0
    for part in used.split(":"): total = total * 60 + float(part)
    rows.append((float(at), total))
for name, (start, end) in report.get("spans", {}).items():
    inside = [r for r in rows if start <= r[0] <= end]
    if len(inside) > 2:
        value = (inside[-1][1] - inside[0][1]) / (inside[-1][0] - inside[0][0]) * 100
        report["metricsMs"][name + ".windowServerPercent"] = dict(n=1, min=value, median=value, p90=value, p95=value, max=value, total=value)
json.dump(report, open(sys.argv[1], "w"), indent=1, sort_keys=True)
if "error" in report: print("ERROR:", report["error"])
print("finished phase:", report.get("phase"))
print(f"{'metric':38} {'n':>4} {'median':>9} {'p95':>9} {'max':>9}")
for name, m in sorted(report["metricsMs"].items()):
    print(f"{name:38} {m['n']:4d} {m['median']:9.1f} {m['p95']:9.1f} {m['max']:9.1f}")
for name, n in sorted(report["counts"].items()): print(f"{name:38} {n:4d}")
PY

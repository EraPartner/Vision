#!/usr/bin/env bash
# TEMPORARY: opens and scrolls every page of the Demo with the app's own page tour, for this build
# and for the one kept as the baseline, and samples the pages that miss the most frames.
set -uo pipefail
OUT="$RUNNER_TEMP/measure"
mkdir -p "$OUT"
{ sw_vers; sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu; system_profiler SPDisplaysDataType; } > "$OUT/machine.txt" 2>&1

# The runner image asks for less transparency, which leaves out the aurora and the materials.
for key in reduceTransparency reduceMotion; do
  defaults write com.apple.universalaccess "$key" -bool false || sudo defaults write com.apple.universalaccess "$key" -bool false
done
cat > "$OUT/access.swift" <<'SWIFT'
import AppKit
let space = NSWorkspace.shared
print("reduceTransparency", space.accessibilityDisplayShouldReduceTransparency, "reduceMotion", space.accessibilityDisplayShouldReduceMotion)
SWIFT
xcrun swift "$OUT/access.swift" 2>&1 | tail -2 >> "$OUT/machine.txt"
cat "$OUT/machine.txt"

# tour <app> <folder> <pages> [sample]
tour() {
  local app="$1" run="$2" pages="$3" pid="" last="" phase started
  mkdir -p "$run"
  started="$(date +%s)"
  open -n "$app" --args -VisionPerfRun "$run" -VisionPerfTour "$pages"
  for _ in $(seq 1 60); do
    pid="$(pgrep -x "Vision Native Demo" | head -1)"
    [ -n "$pid" ] && break
    sleep 1
  done
  [ -n "$pid" ] || { echo "The app did not start."; return 1; }
  while kill -0 "$pid" 2>/dev/null; do
    phase="$(cat "$run/phase.txt" 2>/dev/null || true)"
    if [ "$phase" != "$last" ]; then
      last="$phase"
      if [ "${4:-}" = "sample" ]; then
        sudo sample "$pid" 12 1 -mayDie -file "$run/sample.txt" > /dev/null 2>&1
      elif [ "${4:-}" = "pictures" ]; then
        (sleep 2; screencapture -x -t jpg "$run/$(echo "$phase" | tr -c 'a-z\n-' '_').jpg") &
      fi
    fi
    [ $(($(date +%s) - started)) -gt 1200 ] && { echo "The tour hangs in: $last"; kill "$pid"; }
    sleep 0.5
  done
  [ -f "$run/results.json" ] || { echo "No results.json"; return 1; }
}

unpack() { mkdir -p "$2" && ditto -x -k "$1" "$2"; }
unpack "$RUNNER_TEMP/head/app.zip" "$RUNNER_TEMP/app"
HEAD="$RUNNER_TEMP/app/Vision Native Demo.app"
BASE=""
if [ -f baseline/app.zip ]; then
  unpack baseline/app.zip "$RUNNER_TEMP/base"
  BASE="$RUNNER_TEMP/base/Vision Native Demo.app"
fi

tour "$HEAD" "$OUT/warm" /transactions
if [ -n "$BASE" ]; then tour "$BASE" "$OUT/base-1" all; fi
tour "$HEAD" "$OUT/head-1" all pictures
if [ -n "$BASE" ]; then tour "$BASE" "$OUT/base-2" all; fi
tour "$HEAD" "$OUT/head-2" all

python3 .github/measure/report.py "$OUT"
n=0
for page in $(cat "$OUT/worst.txt"); do
  n=$((n + 1))
  tour "$HEAD" "$OUT/sample-$n" "$page" sample
  echo "$page" > "$OUT/sample-$n/page.txt"
done
sudo chown -R "$(id -u)" "$OUT"
cd "$OUT" || exit 1
find . -name '*.jpg' -exec sips -Z 700 -s formatOptions 45 {} \; > /dev/null 2>&1
tar -cJf ../measure.tar.xz tour.json worst.txt machine.txt sample-*/sample.txt sample-*/page.txt
echo "ARCHIVE-BEGIN"; base64 -b 4000 -i ../measure.tar.xz; echo "ARCHIVE-END"

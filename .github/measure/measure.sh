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

# tour <app> <folder> <pages> <parts to switch off, or -> [sample|pictures]
tour() {
  local app="$1" run="$2" pages="$3" pid="" last="" phase started
  mkdir -p "$run"
  started="$(date +%s)"
  open -n "$app" --args -VisionPerfRun "$run" -VisionPerfTour "$pages" -VisionPerfTry "${4/#-/none}"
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
      if [ "${5:-}" = "sample" ]; then
        sudo sample "$pid" 22 1 -mayDie -file "$run/sample.txt" > /dev/null 2>&1
      elif [ "${5:-}" = "pictures" ]; then
        (sleep 2; screencapture -x -t jpg "$run/$(echo "$phase" | tr -c 'a-z\n-' '_').jpg") &
      fi
    fi
    # The app has quit by itself since the perf run asks for it from the run loop; if not, do not wait.
    [ -f "$run/results.json" ] && { sleep 8; kill -0 "$pid" 2>/dev/null && { echo "still open"; kill -9 "$pid"; }; break; }
    [ $(($(date +%s) - started)) -gt 1800 ] && { echo "The tour hangs in: $last"; kill -9 "$pid"; }
    sleep 0.5
  done
  [ -f "$run/results.json" ] || { echo "No results.json"; return 1; }
}

unpack() { mkdir -p "$2" && ditto -x -k "$1" "$2"; }
unpack "$RUNNER_TEMP/head/app.zip" "$RUNNER_TEMP/app"
HEAD="$RUNNER_TEMP/app/Vision Native Demo.app"
CARDS=/portfolio,/portfolio/net-worth,/tax,/statistics,/
tour "$HEAD" "$OUT/warm" /transactions -
n=0
for page in /portfolio/net-worth /transactions /portfolio /research/markets; do
  n=$((n + 1))
  tour "$HEAD" "$OUT/sample-$n" "$page" - sample
  echo "$page" > "$OUT/sample-$n/page.txt"
done
tour "$HEAD" "$OUT/all-1" all -
for round in 1 2 3; do
  tour "$HEAD" "$OUT/new-$round" "$CARDS" -
  for part in - plainMoney; do
    tour "$HEAD" "$OUT/row-${part/#-/light}-$round" /transactions,/portfolio/net-worth "$part"
  done
done

python3 .github/measure/report.py "$OUT"
sudo chown -R "$(id -u)" "$OUT"
cd "$OUT" || exit 1
find . -name '*.jpg' -exec sips -Z 700 -s formatOptions 45 {} \; > /dev/null 2>&1
tar -cJf ../measure.tar.xz tour.json worst.txt machine.txt sample-*/sample.txt sample-*/page.txt
echo "ARCHIVE-BEGIN"; base64 -b 4000 -i ../measure.tar.xz; echo "ARCHIVE-END"

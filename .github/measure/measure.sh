#!/usr/bin/env bash
# TEMPORARY: runs the Demo's own perf run and looks at the process from outside meanwhile.
set -uo pipefail
OUT="$RUNNER_TEMP/measure"
RUN="$OUT/run"
mkdir -p "$OUT"
ditto -x -k "$RUNNER_TEMP"/package/*.zip "$RUNNER_TEMP/app"
APP="$RUNNER_TEMP/app/Vision Native Demo.app"
{ sw_vers; sysctl -n machdep.cpu.brand_string hw.memsize; system_profiler SPDisplaysDataType; } > "$OUT/machine.txt" 2>&1

# The runner image asks for less transparency, which leaves out the aurora and the materials.
defaults read com.apple.universalaccess > "$OUT/universalaccess.txt" 2>&1
for key in reduceTransparency reduceMotion; do
  defaults write com.apple.universalaccess "$key" -bool false || sudo defaults write com.apple.universalaccess "$key" -bool false
done
cat > "$OUT/access.swift" <<'SWIFT'
import AppKit
let space = NSWorkspace.shared
print("reduceTransparency", space.accessibilityDisplayShouldReduceTransparency, "reduceMotion", space.accessibilityDisplayShouldReduceMotion)
SWIFT
xcrun swift "$OUT/access.swift" 2>&1 | tail -2 | tee -a "$OUT/machine.txt"

open -n "$APP" --args -VisionPerfRun "$RUN" -VisionPerfIdleSeconds 5 -VisionPerfRenderSeconds 15 \
  -VisionPerfSustainedSeconds 600
PID=""
for _ in $(seq 1 60); do
  PID="$(pgrep -x "Vision Native Demo" | head -1)"
  [ -n "$PID" ] && break
  sleep 1
done
[ -n "$PID" ] || { echo "The app did not start."; exit 1; }
SERVER="$(pgrep -x WindowServer | head -1)"

last=""
sustained=0
while kill -0 "$PID" 2>/dev/null; do
  phase="$(cat "$RUN/phase.txt" 2>/dev/null || echo start)"
  now="$(date +%s)"
  echo "$now $phase $(ps -o time=,rss= -p "$PID" | xargs) windowserver $(ps -o time=,rss= -p "$SERVER" | xargs)" >> "$OUT/ps.txt"
  if [ "$phase" != "$last" ]; then
    last="$phase"
    screencapture -x "$OUT/$phase.png" || true
    case "$phase" in
      shipped | still)
        sudo powermetrics --samplers tasks -n 1 -i 8000 2>&1 | grep -E "^Name|Vision|WindowServer" > "$OUT/tasks-$phase.txt"
        sudo sample "$PID" 4 -file "$OUT/sample-$phase.txt" > /dev/null 2>&1
        ;;
      sustained)
        sustained="$now"
        sleep 30
        sudo vmmap --summary "$PID" > "$OUT/vmmap-early.txt" 2>&1
        sudo heap -s "$PID" > "$OUT/heap-early.txt" 2>&1
        ;;
    esac
  fi
  if [ "$sustained" -gt 0 ] && [ $((now - sustained)) -ge 540 ]; then
    sustained=-1
    sudo vmmap --summary "$PID" > "$OUT/vmmap-late.txt" 2>&1
    sudo heap -s "$PID" > "$OUT/heap-late.txt" 2>&1
    sudo leaks "$PID" > "$OUT/leaks.txt" 2>&1
  fi
  sleep 2
done
sudo chown -R "$(id -u)" "$OUT"
ls -la "$OUT" "$RUN"
[ -f "$RUN/results.json" ] || { echo "No results.json"; exit 1; }
jq '{error, machine, afterLaunch, renders, phases: [.phases[] | {name, wallMs, cpuSeconds, footprintStartMb, footprintEndMb, frames, cycles, windowVisibleAtEnd, appActiveAtEnd}]}' "$RUN/results.json"
jq -r '.censuses[] | "CENSUS \(.path) \(.layers) layers", (.costs[:40][] | "  \(.cost) x\(.count) \(.points | floor) pt2 \(.layer) \(.detail)")' "$RUN/results.json" | cut -c1-220
grep -E "Physical footprint|leaks for" "$OUT"/vmmap-*.txt "$OUT/leaks.txt"
cat "$OUT"/tasks-*.txt

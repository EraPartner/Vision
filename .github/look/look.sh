#!/usr/bin/env bash
# Drives the Demo app through its vision-demo:// links and prints JPEG screenshots as base64.
set -uo pipefail
APP="/Applications/Vision Native Demo.app"
OUT="$RUNNER_TEMP/look"; mkdir -p "$OUT"
system_profiler SPDisplaysDataType | grep -i -E "resolution|display" || true
cat > "$OUT/win.swift" <<'SWIFT'
import AppKit
let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
  let owner = w[kCGWindowOwnerName as String] as? String ?? ""
  guard owner.contains("Vision") else { continue }
  print(w[kCGWindowNumber as String] ?? 0, owner, w[kCGWindowName as String] ?? "", w[kCGWindowBounds as String] ?? "", w[kCGWindowIsOnscreen as String] ?? 0, w[kCGWindowLayer as String] ?? 0)
}
SWIFT
xcrun swiftc "$OUT/win.swift" -o "$OUT/win" 2>&1 | tail -3
emit() { # name file width
  sips -s format jpeg -s formatOptions 55 --resampleWidth "${3:-1280}" "$2" --out "$OUT/$1.jpg" >/dev/null 2>&1
  echo "@@IMG $1 $(stat -f %z "$OUT/$1.jpg")"
  base64 -b 4000 -i "$OUT/$1.jpg"
  echo "@@END $1"
}
shot() { screencapture -x "$OUT/$1.png" && emit "$1" "$OUT/$1.png" "${2:-1280}"; }
open "$APP"
for i in $(seq 1 40); do sleep 3; "$OUT/win" | grep -q " 1 0$" && break; done
sleep 25
"$OUT/win"
osascript -e 'tell application "System Events" to tell process "Vision Native Demo" to get name of every menu bar item of menu bar 1' || true
shot launch
while read -r name path; do
  [ -z "$name" ] && continue
  open "vision-demo://open$path"; sleep 5; shot "$name"
done < .github/look/pages.txt
[ -f .github/look/extra.sh ] && source .github/look/extra.sh
tail -20 "$HOME/Library/Application Support/Vision Native Demo/logs/main.log" || true
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | head
exit 0

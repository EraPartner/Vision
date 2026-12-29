osa() { osascript -e "tell application \"System Events\" to tell process \"Vision Native Demo\"" -e "$1" -e "end tell" 2>&1 | cut -c1-6000; }
cat > "$OUT/mouse.swift" <<'SWIFT'
// mouse <left|right|hold|double> x y [seconds]
import AppKit
let a = CommandLine.arguments
let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
func post(_ t: CGEventType, _ b: CGMouseButton, clicks: Int64 = 1) {
  let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)
  e?.setIntegerValueField(.mouseEventClickState, value: clicks); e?.post(tap: .cghidEventTap)
}
post(.mouseMoved, .left); Thread.sleep(forTimeInterval: 0.3)
switch a[1] {
case "right": post(.rightMouseDown, .right); Thread.sleep(forTimeInterval: 0.1); post(.rightMouseUp, .right)
case "hold": post(.leftMouseDown, .left); Thread.sleep(forTimeInterval: Double(a[4])!); post(.leftMouseUp, .left)
case "double": for n in 1...2 { post(.leftMouseDown, .left, clicks: Int64(n)); post(.leftMouseUp, .left, clicks: Int64(n)) }
case "move": Thread.sleep(forTimeInterval: Double(a[4])!)
default: post(.leftMouseDown, .left); Thread.sleep(forTimeInterval: 0.1); post(.leftMouseUp, .left)
}
SWIFT
xcrun swiftc "$OUT/mouse.swift" -o "$OUT/mouse" 2>&1 | grep error
mouse() { "$OUT/mouse" "$@"; }
osa 'set frontmost to true'
osa 'get {position, size} of window 1'
open "vision-demo://open/portfolio"; sleep 5
for xy in "700 500" "900 420" "900 560" "1100 480"; do set -- $xy; mouse move $1 $2 1.5; shot "hover-$1-$2" 1400; done
osa 'click menu item "Back Up Now" of menu 1 of menu bar item "File" of menu bar 1'; sleep 1; shot notice 1600; sleep 4; shot notice2 1600
osa 'click menu item "Check for Updates…" of menu 1 of menu bar item 2 of menu bar 1'; sleep 2; shot notice3 1600; osa 'key code 53'
open "vision-demo://open/portfolio/tax"; sleep 5; shot tax
mouse move 800 560 1.5; shot taxhover 1400
echo "== aurora frames"; mouse move 700 200 1; open "vision-demo://open/"; sleep 3; shot aurora1; sleep 6; shot aurora2
echo "== light"; osa 'click menu item "Light" of menu 1 of menu item "Appearance" of menu 1 of menu bar item "View" of menu bar 1'; sleep 3
open "vision-demo://open/portfolio"; sleep 4; mouse move 900 480 1.5; shot lighthover 1400
osa 'click menu item "Back Up Now" of menu 1 of menu bar item "File" of menu bar 1'; sleep 1; shot lightnotice 1600
echo "== files"; ls "$APP/Contents/Resources" | head -30
P=$(pgrep -f "Vision Native Demo.app/Contents/MacOS" | head -1); sample "$P" 3 -file "$OUT/s.txt" >/dev/null 2>&1
grep -nE "vision\.aurora|AuroraRenderer|Thread_.*main" "$OUT/s.txt" | cut -c1-200 | head -20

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
menu() { osa "click menu item \"$1\" of menu 1 of menu bar item \"$2\" of menu bar 1"; }
theme() { osa "click menu item \"$1\" of menu 1 of menu item \"Appearance\" of menu 1 of menu bar item \"View\" of menu bar 1"; sleep 3; }
update() { osa 'click menu item "Check for Updates…" of menu 1 of menu bar item 2 of menu bar 1'; sleep 3; }
palette() { osa 'keystroke "k" using command down'; sleep 2; shot "$1" 1600; osa 'key code 53'; sleep 1; }
open "vision-demo://open/transactions"; sleep 5; mouse move 700 60 0.5
shot darkside 1600; update; shot darknotice 1600; palette darkpalette
open "vision-demo://open/"; sleep 4; shot aurora1 1600; sleep 6; mouse move 720 60 0.5; shot aurora2 1600
P=$(pgrep -f "Vision Native Demo.app/Contents/MacOS" | head -1); sample "$P" 3 -file "$OUT/s.txt" >/dev/null 2>&1
grep -nE "vision\.aurora|AuroraRenderer|DispatchQueue_1:" "$OUT/s.txt" | cut -c1-200 | head -20
theme Light
shot lighthome 1600; open "vision-demo://open/transactions"; sleep 4
shot lightside 1600; update; shot lightnotice 1600; palette lightpalette

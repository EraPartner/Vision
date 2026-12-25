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
osa 'keystroke "w" using command down'; sleep 1
osa 'get name of windows'
echo "== add date"; open "vision-demo://open/transactions"; sleep 4; osa 'keystroke "n" using command down'; sleep 3; mouse left 789 605; sleep 2; shot otherdate; osa 'key code 53'; sleep 1; osa 'key code 53'; sleep 2
echo "== analysis"; open "vision-demo://open/analysis"; sleep 5; mouse left 345 368; sleep 5; shot analysistemplate
osa 'keystroke return using command down'; sleep 5; shot analysisrun
i=0; while [ $i -lt 6 ]; do osa 'key code 121'; i=$((i+1)); done; sleep 2; shot analysisdown
echo "== light"; osa 'click menu item "Light" of menu 1 of menu item "Appearance" of menu 1 of menu bar item "View" of menu bar 1'; sleep 3
osa 'keystroke "," using command down'; sleep 3; shot settingslight

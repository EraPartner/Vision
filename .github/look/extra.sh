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
case "scroll": for _ in 1...8 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(a[4])!, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: 0.05) }
case "move": Thread.sleep(forTimeInterval: Double(a[4])!)
default: post(.leftMouseDown, .left); Thread.sleep(forTimeInterval: 0.1); post(.leftMouseUp, .left)
}
SWIFT
xcrun swiftc "$OUT/mouse.swift" -o "$OUT/mouse" 2>&1 | grep error
mouse() { "$OUT/mouse" "$@"; }
osa 'set frontmost to true'
menu() { osa "click menu item \"$1\" of menu 1 of menu bar item \"$2\" of menu bar 1"; }
theme() { osa "click menu item \"$1\" of menu 1 of menu item \"Appearance\" of menu 1 of menu bar item \"View\" of menu bar 1"; sleep 3; }
esc() { osa 'key code 53'; sleep 1; }
set_() { # shots of one appearance
  open "vision-demo://open/"; sleep 4; mouse scroll 640 500 -40; sleep 1; shot "$1-scroll" 1600
  open "vision-demo://open/transactions"; sleep 4
  mouse left 640 312; sleep 1.5; shot "$1-suggest" 1600; esc
  mouse left 560 430; sleep 2; shot "$1-side" 1600; esc
  osa 'keystroke "n" using command down'; sleep 2.5; shot "$1-dialog" 1600; esc; esc
  mouse scroll 640 500 -60; sleep 1; shot "$1-table" 1600
  osa 'keystroke "b" using command down'; sleep 2; shot "$1-rail" 1600; osa 'keystroke "b" using command down'; sleep 2
}
open "vision-demo://open/"; mouse move 700 60 1; sleep 3; shot aurora1 1600; sleep 6; shot aurora2 1600
set_ dark; theme Light; set_ light

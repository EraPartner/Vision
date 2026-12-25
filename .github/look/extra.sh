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
echo "== payees rows"; open "vision-demo://open/recipients"; sleep 5; mouse left 700 480; sleep 1; osa 'key code 125 using shift down'; sleep 1; shot payeesselected
echo "== categories"; open "vision-demo://open/categories"; sleep 5; mouse left 700 480; sleep 1; osa 'key code 124'; sleep 1; shot categorytree
echo "== add"; open "vision-demo://open/transactions"; sleep 4; osa 'keystroke "n" using command down'; sleep 3; shot addform; osa 'key code 53'; sleep 2
echo "== settings"; osa 'keystroke "," using command down'; sleep 4; shot settings
mouse left 750 170; sleep 2; osa 'key code 53'; osa 'keystroke "w" using command down'; sleep 1
echo "== report"; open "vision-demo://open/statistics?export=pdf"; sleep 6; shot reportsheet
osa 'get {role, description, title} of every UI element of window 1'
osa 'key code 36'; sleep 15; shot savepanel; osa 'get name of windows'; osa 'key code 36'; sleep 5; shot reportsaved
cat > "$OUT/pdf.swift" <<'SWIFT'
import AppKit
import PDFKit
let d = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1]))!
print("pages", d.pageCount, "outline", d.outlineRoot?.numberOfChildren ?? -1)
for i in 0..<d.pageCount {
  let image = d.page(at: i)!.thumbnail(of: NSSize(width: 1000, height: 1414), for: .mediaBox)
  try! image.tiffRepresentation!.write(to: URL(fileURLWithPath: "\(CommandLine.arguments[2])/pdf\(i + 1).tiff"))
}
SWIFT
pdf=$(find ~/Documents ~/Desktop ~/Downloads -name 'vision-*.pdf' 2>/dev/null | head -1); echo "pdf: $pdf"
if [ -n "$pdf" ]; then
  xcrun swift "$OUT/pdf.swift" "$pdf" "$OUT"
  for i in 1 2 3 4 5 6 7 8 9 10; do [ -f "$OUT/pdf$i.tiff" ] && emit "report$i" "$OUT/pdf$i.tiff" 800; done
fi
echo "== half screen"; osa 'set size of window 1 to {735, 800}'; osa 'get size of window 1'; sleep 2; shot narrow
osa 'set size of window 1 to {1280, 800}'
echo "== light"; osa 'click menu item "Light" of menu 1 of menu item "Appearance" of menu 1 of menu bar item "View" of menu bar 1'; sleep 3
open "vision-demo://open/"; sleep 4; shot light
echo "== outline probe"
cat > "$OUT/outline.swift" <<'SWIFT'
import AppKit
import PDFKit
func make(_ name: String, early: Bool, _ outline: [CFString: Any]) {
  let data = NSMutableData(); var box = CGRect(x: 0, y: 0, width: 200, height: 200)
  let c = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
  if early { CGPDFContextSetOutline(c, outline as CFDictionary) }
  for _ in 0..<3 { c.beginPDFPage(nil); c.fill(CGRect(x: 10, y: 10, width: 20, height: 20)); c.endPDFPage() }
  if !early { CGPDFContextSetOutline(c, outline as CFDictionary) }
  c.closePDF()
  let d = PDFDocument(data: data as Data)!
  let raw = String(decoding: data as Data, as: UTF8.self)
  print(name, "root", d.outlineRoot?.numberOfChildren ?? -1, d.outlineRoot?.child(at: 0)?.label ?? "-", d.outlineRoot?.child(at: 0)?.destination.map { "\($0)" } ?? "-", "raw", raw.contains("/Outlines"))
}
let T = kCGPDFOutlineTitle, D = kCGPDFOutlineDestination, C = kCGPDFOutlineChildren
let kids: [[CFString: Any]] = [[T: "One", D: 1], [T: "Two", D: 2]]
let rect = CGRect(x: 0, y: 0, width: 200, height: 200).dictionaryRepresentation
let rects: [[CFString: Any]] = [[T: "One", D: 1, kCGPDFOutlineDestinationRect: rect], [T: "Two", D: 2, kCGPDFOutlineDestinationRect: rect]]
make("late", early: false, [T: "Root", C: kids]); make("early", early: true, [T: "Root", C: kids])
make("late-rootdest", early: false, [T: "Root", D: 1, C: kids]); make("early-rootdest", early: true, [T: "Root", D: 1, C: kids])
make("late-notitle", early: false, [C: kids]); make("early-notitle", early: true, [C: kids])
make("late-rects", early: false, [T: "Root", C: rects]); make("early-rects", early: true, [T: "Root", C: rects])
let e = PDFDocument(); e.insert(PDFPage(), at: 0); let root = PDFOutline(); let kid = PDFOutline(); kid.label = "K"
kid.destination = PDFDestination(page: e.page(at: 0)!, at: .zero); root.insertChild(kid, at: 0); e.outlineRoot = root
print("pdfkit", PDFDocument(data: e.dataRepresentation()!)!.outlineRoot?.numberOfChildren ?? -1)
SWIFT
xcrun swift "$OUT/outline.swift" 2>&1 | head -30
osa 'keystroke "," using command down'; sleep 3; shot settingslight

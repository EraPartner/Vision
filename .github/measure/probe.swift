import AppKit
import Charts
import SwiftUI

// What Text.Scale.secondary draws: the size and weight of a plain font that gives the same picture.
@MainActor func width(_ text: Text) -> CGFloat { NSHostingView(rootView: text.fixedSize()).fittingSize.width }
@MainActor func picture(_ view: some View) -> [UInt8] {
    let renderer = ImageRenderer(content: view.foregroundStyle(.black).frame(width: 700, height: 40, alignment: .leading).background(.white))
    renderer.scale = 2
    guard let image = renderer.cgImage else { return [] }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height)
    let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return bytes
}
func apart(_ a: [UInt8], _ b: [UInt8]) -> (Int, Double) {
    var largest = 0, sum = 0
    for (x, y) in zip(a, b) { let d = abs(Int(x) - Int(y)); largest = max(largest, d); sum += d }
    return (largest, Double(sum) / Double(max(1, a.count)))
}
let sample = "0123456789,00 €USD0123456789,00 €USD0123456789"
let weights: [(String, Font.Weight)] = [("regular", .regular), ("medium", .medium), ("semibold", .semibold), ("bold", .bold), ("heavy", .heavy)]
// A line chart mark by mark and as one plot: the same picture, and what each costs.
struct DrawnPoint { let series: String; let x: Int; let floor: Double; let y: Double; let label: String; let value: String }
struct LineOfPoints: Identifiable { let id: String; let points: [DrawnPoint]; let color: Color; let dashed: Bool }
let lines: [LineOfPoints] = ["a", "b", "c"].enumerated().map { position, id in
    LineOfPoints(id: id, points: (0..<900).map { x in
        let y = 1000 + Double(position) * 220 + 160 * sin(Double(x) / 40) + 25 * sin(Double(x) * 1.7)
        return DrawnPoint(series: id, x: x, floor: 700, y: y, label: "\(id). day \(x)", value: "\(y)")
    }, color: [.blue, .green, .orange][position], dashed: position == 2)
}
func stroke(_ line: LineOfPoints) -> StrokeStyle {
    StrokeStyle(lineWidth: line.dashed ? 1.5 : 2.5, lineCap: .round, lineJoin: .round, dash: line.dashed ? [4, 4] : [])
}
func gradient(_ color: Color) -> LinearGradient {
    LinearGradient(colors: [color.opacity(0.22), color.opacity(0)], startPoint: .top, endPoint: .bottom)
}
struct Marks: View {
    let area: Bool
    var body: some View {
        Chart {
            ForEach(lines) { line in
                ForEach(line.points.indices, id: \.self) { position in
                    let point = line.points[position]
                    if area && !line.dashed {
                        AreaMark(x: .value("t", point.x), yStart: .value(line.id, point.floor), yEnd: .value(line.id, point.y), series: .value("t", line.id))
                            .foregroundStyle(gradient(line.color)).interpolationMethod(.monotone).accessibilityHidden(true)
                    }
                    LineMark(x: .value("t", point.x), y: .value(line.id, point.y), series: .value("t", line.id))
                        .foregroundStyle(line.color).lineStyle(stroke(line)).interpolationMethod(.monotone)
                        .accessibilityLabel(point.label).accessibilityValue(point.value)
                }
            }
        }
        .chartXScale(domain: 0...899).chartYScale(domain: 700...1700).chartLegend(.hidden)
    }
}
struct Plots: View {
    let area: Bool
    var body: some View {
        Chart {
            ForEach(lines) { line in
                if area && !line.dashed {
                    AreaPlot(line.points, x: .value("t", \.x), yStart: .value(line.id, \.floor), yEnd: .value(line.id, \.y))
                        .foregroundStyle(gradient(line.color)).interpolationMethod(.monotone).accessibilityHidden(true)
                }
                LinePlot(line.points, x: .value("t", \.x), y: .value(line.id, \.y))
                    .accessibilityLabel(\.label).accessibilityValue(\.value)
                    .foregroundStyle(line.color).lineStyle(stroke(line)).interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: 0...899).chartYScale(domain: 700...1700).chartLegend(.hidden)
    }
}
@MainActor func chartPicture(_ view: some View) -> [UInt8] {
    let renderer = ImageRenderer(content: view.frame(width: 900, height: 280).background(.white))
    renderer.scale = 2
    guard let image = renderer.cgImage else { return [] }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return bytes
}
@MainActor func charts() {
    for area in [false, true] {
        let one = chartPicture(Marks(area: area)), other = chartPicture(Plots(area: area))
        print("chart area", area, "marks against plots", apart(one, other), "size", one.count)
        let clock = ContinuousClock()
        for turn in 1...3 {
            print("chart area", area, "turn", turn, "marks", clock.measure { _ = chartPicture(Marks(area: area)) }, "plots", clock.measure { _ = chartPicture(Plots(area: area)) })
        }
    }
}

struct PlotsBySeries: View {
    let area: Bool
    var body: some View {
        Chart {
            ForEach(lines) { line in
                if area && !line.dashed {
                    AreaPlot(line.points, x: .value("t", \.x), yStart: .value(line.id, \.floor), yEnd: .value(line.id, \.y), series: .value("t", \.series))
                        .foregroundStyle(gradient(line.color)).interpolationMethod(.monotone).accessibilityHidden(true)
                }
                LinePlot(line.points, x: .value("t", \.x), y: .value(line.id, \.y), series: .value("t", \.series))
                    .accessibilityLabel(\.label).accessibilityValue(\.value)
                    .foregroundStyle(line.color).lineStyle(stroke(line)).interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: 0...899).chartYScale(domain: 700...1700).chartLegend(.hidden)
    }
}
@MainActor func jpeg(_ name: String, _ view: some View, scale: CGFloat = 1) {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    guard let image = renderer.cgImage, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("no picture", name) }
    print("PNG", name, data.base64EncodedString())
}
@MainActor func glyphs(_ text: Text, scale: CGFloat = 8) -> [UInt8] {
    let renderer = ImageRenderer(content: text.foregroundStyle(.black).fixedSize().frame(width: 60, height: 32, alignment: .leading).background(.white))
    renderer.scale = scale
    guard let image = renderer.cgImage else { return [] }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height)
    let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return bytes
}
func constant(_ name: String) -> String? {
    for library in ["UIFoundation.framework/UIFoundation", "UIFoundation.framework/Versions/A/UIFoundation"] {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/" + library, RTLD_NOW), let found = dlsym(handle, name) else { continue }
        return found.assumingMemoryBound(to: Optional<NSString>.self).pointee as String?
    }
    return nil
}
let scaleKey = constant("NSTextScaleAttributeName").map(NSAttributedString.Key.init(_:))
let scaleValue = constant("NSTextScaleSecondary")
func secondaryFont(of base: NSFont) -> CTFont? {
    let text = NSAttributedString(string: "8", attributes: [.font: base, scaleKey ?? .init("NSTextScale"): scaleValue ?? "NSTextScaleSecondary"])
    // Straight from CoreText, then through the text system, which translates the attribute.
    let line = CTLineCreateWithAttributedString(text)
    for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
        if let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] {
            let made = font as! CTFont
            if CTFontGetSize(made) != base.pointSize { return made }
        }
    }
    let storage = NSTextContentStorage(), manager = NSTextLayoutManager(), box = NSTextContainer(size: CGSize(width: 200, height: 100))
    storage.addTextLayoutManager(manager); manager.textContainer = box
    storage.textStorage?.setAttributedString(text)
    manager.ensureLayout(for: storage.documentRange)
    var found: CTFont?
    manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
        for line in fragment.textLineFragments {
            line.attributedString.enumerateAttributes(in: NSRange(location: 0, length: line.attributedString.length)) { attributes, _, _ in
                if let font = attributes[.font] as? NSFont { found = font }
                print("text kit", attributes.keys.map(\.rawValue).sorted())
            }
        }
        return true
    }
    return found
}
struct Figures: View {
    let turn: Int
    let make: (String) -> Text
    var body: some View {
        VStack { ForEach(0..<200, id: \.self) { row in
            let part = make(",\(10 + (row + turn) % 90)")
            Text("\(Text(verbatim: "\(row + turn * 7)"))\(part)").monospacedDigit().lineLimit(1)
        } }
    }
}
MainActor.assumeIsolated {
    let clock = ContinuousClock()
    for area in [false, true] {
        let one = chartPicture(Marks(area: area))
        print("chart area", area, "against plots", apart(one, chartPicture(Plots(area: area))), "by series", apart(one, chartPicture(PlotsBySeries(area: area))), "marks again", apart(one, chartPicture(Marks(area: area))))
        jpeg("marks-\(area)", Marks(area: area).frame(width: 600, height: 200).background(.white))
        jpeg("plots-\(area)", Plots(area: area).frame(width: 600, height: 200).background(.white))
        jpeg("series-\(area)", PlotsBySeries(area: area).frame(width: 600, height: 200).background(.white))
    }
    // The font that the text system itself makes for the secondary scale.
    print("key", scaleKey?.rawValue ?? "none", "value", scaleValue ?? "none")
    for size in [11.0, 12, 13, 14, 17] {
        for (name, weight) in [("regular", NSFont.Weight.regular), ("medium", .medium), ("semibold", .semibold)] {
            let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            guard let secondary = secondaryFont(of: base) else { print("base", size, name, "no font"); continue }
            let traits = CTFontCopyTraits(secondary) as NSDictionary
            let swiftWeight: Font.Weight = name == "regular" ? .regular : name == "medium" ? .medium : .semibold
            func target(_ text: String) -> Text { Text(verbatim: text).font(.system(size: size).weight(swiftWeight)).monospacedDigit().textScale(.secondary) }
            func made(_ text: String) -> Text { Text(verbatim: text).font(Font(secondary)) }
            func again(_ text: String) -> Text { Text(verbatim: text).font(Font(secondary)).monospacedDigit() }
            let text = "8,56 €"
            print("base", size, name, "is", base.pointSize, "secondary", CTFontGetSize(secondary), CTFontCopyPostScriptName(secondary), "weight", traits[kCTFontWeightTrait] ?? "-", "picture", apart(glyphs(target(text)), glyphs(made(text))), "with digits", apart(glyphs(target(text)), glyphs(again(text))), "long", apart(picture(target(sample)), picture(made(sample))))
            if size == 14 { print("descriptor", CTFontCopyFontDescriptor(secondary)) }
        }
    }
    for size in [10.0, 11, 12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 28, 34] {
        for (name, weight) in [("regular", NSFont.Weight.regular), ("medium", .medium), ("semibold", .semibold), ("bold", .bold)] {
            guard let made = secondaryFont(of: .monospacedDigitSystemFont(ofSize: size, weight: weight)) else { continue }
            let weightTrait = (CTFontCopyTraits(made) as NSDictionary)[kCTFontWeightTrait] as? Double ?? 0
            let plain = NSFont.monospacedDigitSystemFont(ofSize: CTFontGetSize(made), weight: NSFont.Weight(rawValue: weightTrait))
            func line(_ small: Font) -> Text { Text("\(Text(verbatim: "1.234").font(.system(size: size)))\(Text(verbatim: ",56 €").font(small))").monospacedDigit() }
            print("table", size, name, "size", CTFontGetSize(made), "weight", weightTrait, "axes", CTFontCopyVariation(made).map { "\($0)".replacingOccurrences(of: "\n", with: " ") } ?? "-", "plain font", apart(glyphs(line(Font(made))), glyphs(line(Font(plain)))))
        }
    }
    // The same within one line of two sizes, and what a baseline does.
    let two = Text("\(Text(verbatim: "1.234"))\(Text(verbatim: ",56 €").textScale(.secondary))").font(.system(size: 14)).monospacedDigit()
    if let secondary = secondaryFont(of: .monospacedDigitSystemFont(ofSize: 14, weight: .regular)) {
        let other = Text("\(Text(verbatim: "1.234"))\(Text(verbatim: ",56 €").font(Font(secondary)))").font(.system(size: 14)).monospacedDigit()
        print("joined", apart(glyphs(two), glyphs(other)), NSHostingView(rootView: two).fittingSize, NSHostingView(rootView: other).fittingSize)
    }
    for turn in 1...4 {
        let ways: [(String, (String) -> Text)] = [
            ("textScale", { Text(verbatim: $0).textScale(.secondary) }),
            ("font", { Text(verbatim: $0).font(.system(size: 11.5)) }),
            ("made", { [font = secondaryFont(of: .monospacedDigitSystemFont(ofSize: 14, weight: .regular)).map { Font($0) } ?? .body] in Text(verbatim: $0).font(font) }),
            ("one size", { Text(verbatim: $0) }),
        ]
        for (name, make) in turn % 2 == 0 ? ways.reversed() : ways {
            print("cost", turn, name, clock.measure { _ = ImageRenderer(content: Figures(turn: turn, make: make).font(.system(size: 14))).cgImage })
        }
    }
    jpeg("money", VStack(alignment: .leading) {
        Text(verbatim: "1.234,56 € 789").font(.system(size: 14)).monospacedDigit().textScale(.secondary)
        Text(verbatim: "1.234,56 € 789").font(.system(size: 12)).monospacedDigit()
        Text(verbatim: "1.234,56 € 789").font(.system(size: 14).weight(.medium)).monospacedDigit().textScale(.secondary)
        Text(verbatim: "1.234,56 € 789").font(.system(size: 12).weight(.medium)).monospacedDigit()
        Text(verbatim: "1.234,56 € 789").font(.system(size: 12).weight(.semibold)).monospacedDigit()
    }.foregroundStyle(.black).padding(4).background(.white), scale: 4)
}

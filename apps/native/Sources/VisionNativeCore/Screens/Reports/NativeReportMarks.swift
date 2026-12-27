public import CoreGraphics
import Foundation

/// A colour of the report's palette, as opaque as it is drawn.
public struct NativeReportShade: Equatable, Sendable {
    public let ink: NativeReportInk
    public let opacity: Double

    public init(_ ink: NativeReportInk, opacity: Double = 1) {
        self.ink = ink
        self.opacity = opacity
    }
}

public struct NativeReportTextStyle: Hashable, Sendable {
    public enum Weight: Sendable { case regular, medium, semibold, bold }

    public var size: Double
    public var weight: Weight
    /// Space between letters, as a share of the size.
    public var tracking: Double
    /// Digits of one width, for figures under each other.
    public var hasEvenDigits: Bool

    public init(size: Double, weight: Weight = .regular, tracking: Double = 0, hasEvenDigits: Bool = false) {
        self.size = size
        self.weight = weight
        self.tracking = tracking
        self.hasEvenDigits = hasEvenDigits
    }

    func scaled(_ factor: Double) -> NativeReportTextStyle {
        var style = self
        style.size *= factor
        return style
    }
}

/// One line of text at its baseline. `x` is its left, middle or right by `side`.
public struct NativeReportLine: Equatable, Sendable {
    public enum Side: Sendable { case left, middle, right }

    public let text: String
    public var style: NativeReportTextStyle
    public let shade: NativeReportShade
    public var x: Double
    public var baseline: Double
    public let side: Side
}

/// What a part of the page is, for VoiceOver and for reading the PDF as text.
public enum NativeReportTag: Sendable {
    case chapter, title, heading, paragraph, table, row, headCell, cell, figure
    /// Drawing that says nothing, such as the footer and rules.
    case decoration
}

/// One thing drawn on a page. Places count from the top left, in CSS pixels (96 an inch).
public enum NativeReportMark: Equatable, Sendable {
    case box(CGRect, NativeReportShade, radius: Double)
    case path([CGPoint], NativeReportShade, width: Double)
    case dot(CGPoint, NativeReportShade, radius: Double)
    case text(NativeReportLine)
    /// The marks up to the matching `close` are one part of the document.
    case open(NativeReportTag, describedAs: String?)
    case close

    func placed(x: Double, y: Double, scale: Double = 1) -> NativeReportMark {
        func point(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale + x, y: point.y * scale + y) }
        switch self {
        case .box(let frame, let shade, let radius):
            let size = CGSize(width: frame.width * scale, height: frame.height * scale)
            return .box(CGRect(origin: point(frame.origin), size: size), shade, radius: radius * scale)
        case .path(let points, let shade, let width): return .path(points.map(point), shade, width: width * scale)
        case .dot(let center, let shade, let radius): return .dot(point(center), shade, radius: radius * scale)
        case .text(var line):
            line.x = line.x * scale + x
            line.baseline = line.baseline * scale + y
            line.style = line.style.scaled(scale)
            return .text(line)
        case .open, .close: return self
        }
    }
}

/// A finished page, its marks in drawing order.
public struct NativeReportPage: Equatable, Sendable {
    /// The chapter that starts here, for the outline of the PDF.
    public let title: String?
    public let marks: [NativeReportMark]
}

/// How wide texts are, which only the system's fonts can say.
public protocol NativeReportTextMeasuring: Sendable {
    func width(_ text: String, _ style: NativeReportTextStyle) -> Double
    /// How many characters of `text` stand on a line this wide, broken between words when it can.
    func charactersFitting(_ text: String, _ style: NativeReportTextStyle, width: Double) -> Int
}

extension NativeReportTextMeasuring {
    /// `text` over lines this wide. Text past the last line allowed ends in an ellipsis.
    func lines(
        _ text: String, _ style: NativeReportTextStyle, width: Double, firstWidth: Double? = nil, limit: Int = .max
    ) -> [String] {
        var lines: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            let room = lines.isEmpty ? firstWidth ?? width : width
            if lines.count == limit - 1, self.width(String(rest), style) > room {
                lines.append(clipped(String(rest), style, width: room))
                break
            }
            let count = max(1, charactersFitting(String(rest), style, width: room))
            lines.append(rest.prefix(count).trimmingCharacters(in: .whitespacesAndNewlines))
            rest = rest.dropFirst(count).drop { $0.isWhitespace }
        }
        return lines
    }

    private func clipped(_ text: String, _ style: NativeReportTextStyle, width: Double) -> String {
        var low = 0
        var high = text.count
        while low < high {
            let middle = (low + high + 1) / 2
            if self.width(text.prefix(middle) + "…", style) <= width { low = middle } else { high = middle - 1 }
        }
        return text.prefix(low).trimmingCharacters(in: .whitespaces) + "…"
    }
}

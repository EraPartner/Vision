import CoreGraphics
import Foundation

/// Puts a report on A4 pages: what stands where, in CSS pixels from the top left. The drawing
/// itself needs the system's fonts and is in `VisionNativeUI`; everything about pages is here,
/// where it is tested without them.
public struct NativeReportLayout: Sendable {
    public static let pageWidth = 794.0
    public static let pageHeight = 1123.0
    static let margin = 52.0
    static let contentWidth = pageWidth - 2 * margin
    static let contentTop = 44.0
    /// Where a page's content ends; the footer and some air are below.
    static let contentBottom = pageHeight - footerHeight - 20
    static let footerHeight = 28.0

    let blocks: NativeReportBlockLayout
    private var writer: NativeReportWriter { blocks.writer }
    private var strings: any Localizing { blocks.writer.strings }

    public init(strings: any Localizing, measuring: any NativeReportTextMeasuring) {
        blocks = NativeReportBlockLayout(writer: NativeReportWriter(strings: strings), measuring: measuring)
    }

    public func pages(of document: NativeReportDocument) -> [NativeReportPage] {
        var pages = [NativeReportPage(title: writer.text(document.cover.title), marks: cover(document.cover))]
        for chapter in document.chapters { pages += self.pages(of: chapter) }
        return pages.enumerated().map { index, page in
            NativeReportPage(title: page.title, marks: background + page.marks + footer(page: index + 1, of: pages.count))
        }
    }

    // MARK: - Chapters

    private func pages(of chapter: NativeReportChapter) -> [NativeReportPage] {
        let title = writer.text(chapter.title)
        let head = blocks.chapterHead(title: title, subtitle: writer.text(chapter.subtitle), width: Self.contentWidth)
        var filler = PageFiller(top: Self.contentTop, bottom: Self.contentBottom, left: Self.margin)
        for (index, part) in chapter.blocks.split(separator: .newPage, omittingEmptySubsequences: false).enumerated() {
            if index > 0 { filler.turnPage() }
            filler.add((index == 0 ? [head] : []) + part.flatMap { blocks.pieces(of: $0, width: Self.contentWidth) })
        }
        return filler.finished().enumerated().map { index, marks in
            NativeReportPage(title: index == 0 ? title : nil, marks: band(height: 4) + [.open(.chapter, describedAs: title)] + marks + [.close])
        }
    }

    // MARK: - What every page has

    private var background: [NativeReportMark] {
        [
            .open(.decoration, describedAs: nil),
            .box(CGRect(x: 0, y: 0, width: Self.pageWidth, height: Self.pageHeight), NativeReportShade(.surface), radius: 0),
            .close,
        ]
    }

    private func band(height: Double) -> [NativeReportMark] {
        [
            .open(.decoration, describedAs: nil),
            .box(CGRect(x: 0, y: 0, width: Self.pageWidth, height: height), NativeReportShade(.primary), radius: 0),
            .close,
        ]
    }

    private func footer(page: Int, of count: Int) -> [NativeReportMark] {
        let top = Self.pageHeight - Self.footerHeight
        let style = NativeReportTextStyle(size: 9, hasEvenDigits: true)
        let baseline = top + 17
        func text(_ text: String, _ ink: NativeReportInk, x: Double, _ side: NativeReportLine.Side, bold: Bool = false) -> NativeReportMark {
            let style = bold ? NativeReportTextStyle(size: 9, weight: .semibold) : style
            return .text(NativeReportLine(text: text, style: style, shade: NativeReportShade(ink), x: x, baseline: baseline, side: side))
        }
        return [
            .open(.decoration, describedAs: nil),
            .path([CGPoint(x: 0, y: top), CGPoint(x: Self.pageWidth, y: top)], NativeReportShade(.border), width: 1),
            text("Vision", .primary, x: Self.margin, .left, bold: true),
            text(strings.t(.reportConfidential), .muted, x: Self.pageWidth / 2, .middle),
            text("\(page)\u{2009}/\u{2009}\(count)", .muted, x: Self.pageWidth - Self.margin, .right),
            .close,
        ]
    }

    // MARK: - The cover

    private func cover(_ cover: NativeReportCover) -> [NativeReportMark] {
        let width = Self.contentWidth
        var stack = NativeReportStack(measuring: blocks.measuring, width: width)
        stack.add("Vision".uppercased(), NativeReportTextStyle(size: 10, weight: .bold, tracking: 0.12), .primary, tag: .paragraph)
        stack.space(12)
        stack.add(writer.text(cover.title), NativeReportTextStyle(size: 40, weight: .bold), .text, leading: 1.1, tag: .title)
        stack.space(10)
        stack.add(writer.text(cover.subtitle), NativeReportTextStyle(size: 15), .muted, tag: .paragraph)
        stack.space(56)
        stack.marks.append(.box(CGRect(x: 0, y: stack.height, width: 48, height: 3), NativeReportShade(.primary), radius: 1.5))
        stack.space(43)
        let label = NativeReportTextStyle(size: 10, weight: .bold, tracking: 0.1)
        let value = NativeReportTextStyle(size: 14, weight: .medium)
        let facts = cover.facts.map { (writer.text($0.label).uppercased(), writer.text($0.value)) }
        let column = max(72, facts.map { blocks.measuring.width($0.0, label) }.max() ?? 0) + 16
        for (name, text) in facts {
            let lines = blocks.measuring.lines(text, value, width: width - column)
            stack.marks.append(.open(.paragraph, describedAs: nil))
            for (index, line) in lines.enumerated() {
                let baseline = stack.height + 15 + Double(index) * 21
                if index == 0 {
                    stack.marks.append(
                        .text(NativeReportLine(text: name, style: label, shade: NativeReportShade(.muted), x: 0, baseline: baseline, side: .left)))
                }
                stack.marks.append(
                    .text(NativeReportLine(text: line, style: value, shade: NativeReportShade(.text), x: column, baseline: baseline, side: .left)))
            }
            stack.marks.append(.close)
            stack.space(Double(max(lines.count, 1)) * 21 + 14)
        }
        let foot = Self.pageHeight - Self.footerHeight - 40
        let small = NativeReportTextStyle(size: 10)
        let confidential = strings.t(.reportConfidentialYear, ["year": String(cover.year)])
        return band(height: 8) + stack.marks.map { $0.placed(x: Self.margin, y: 72) } + [
            .open(.decoration, describedAs: nil),
            .path(
                [CGPoint(x: Self.margin, y: foot - 40), CGPoint(x: Self.pageWidth - Self.margin, y: foot - 40)],
                NativeReportShade(.border), width: 1),
            .text(
                NativeReportLine(
                    text: "Vision", style: NativeReportTextStyle(size: 10, weight: .semibold), shade: NativeReportShade(.primary),
                    x: Self.margin, baseline: foot - 6, side: .left)),
            .text(
                NativeReportLine(
                    text: confidential, style: small, shade: NativeReportShade(.muted), x: Self.pageWidth - Self.margin,
                    baseline: foot - 6, side: .right)),
            .close,
        ]
    }
}

/// Part of a block that stays on one page, its marks from its own top left.
struct NativeReportPiece {
    var marks: [NativeReportMark]
    var height: Double
    /// Air above it, unless it opens the page.
    var before = 0.0
    var after = 0.0
    /// A heading does not stand alone at the foot of a page.
    var staysWithNext = false
    /// The head a table repeats on every page it runs over to; its rows carry it.
    var tableHead: [NativeReportPiece]?
    var startsTable = false
}

/// Fills pages from top to bottom.
private struct PageFiller {
    let top: Double
    let bottom: Double
    let left: Double
    private var pages: [[NativeReportMark]] = [[]]
    private var y: Double
    /// A table of which rows stand on this page.
    private var isInTable = false

    init(top: Double, bottom: Double, left: Double) {
        self.top = top
        self.bottom = bottom
        self.left = left
        y = top
    }

    mutating func add(_ pieces: [NativeReportPiece]) {
        for (index, piece) in pieces.enumerated() {
            if piece.tableHead == nil || piece.startsTable { closeTable() }
            // The piece and everything it has to stay with, and the head of a table that starts here.
            var needed = 0.0
            for next in pieces[index...] {
                if next.startsTable { needed += (next.tableHead ?? []).reduce(0) { $0 + $1.height } }
                needed += next.before + next.height
                if !next.staysWithNext { break }
                needed += next.after
            }
            if y > top, y + needed > bottom { turnPage() }
            if let head = piece.tableHead, !isInTable {
                pages[pages.count - 1].append(.open(.table, describedAs: nil))
                isInTable = true
                for piece in head { place(piece) }
            }
            place(piece)
        }
        closeTable()
    }

    mutating func turnPage() {
        closeTable()
        if pages.last?.isEmpty == false { pages.append([]) }
        y = top
    }

    func finished() -> [[NativeReportMark]] { pages.filter { !$0.isEmpty } }

    private mutating func closeTable() {
        if isInTable { pages[pages.count - 1].append(.close) }
        isInTable = false
    }

    private mutating func place(_ piece: NativeReportPiece) {
        if y > top { y += piece.before }
        pages[pages.count - 1] += piece.marks.map { $0.placed(x: left, y: y) }
        y += piece.height + piece.after
    }
}

/// Texts under each other in one column.
struct NativeReportStack {
    let measuring: any NativeReportTextMeasuring
    let width: Double
    var marks: [NativeReportMark] = []
    private(set) var height = 0.0

    init(measuring: any NativeReportTextMeasuring, width: Double) {
        self.measuring = measuring
        self.width = width
    }

    mutating func space(_ height: Double) { self.height += height }

    /// `text` over as many lines as it needs; `leading` is the height of a line per point of size.
    mutating func add(
        _ text: String, _ style: NativeReportTextStyle, _ ink: NativeReportInk, x: Double = 0, side: NativeReportLine.Side = .left,
        leading: Double = 1.5, limit: Int = .max, tag: NativeReportTag? = nil
    ) {
        if let tag { marks.append(.open(tag, describedAs: nil)) }
        for line in measuring.lines(text, style, width: width - x, limit: limit) {
            let place = side == .left ? x : side == .middle ? width / 2 : width
            marks.append(
                .text(
                    NativeReportLine(
                        text: line, style: style, shade: NativeReportShade(ink), x: place,
                        baseline: height + Self.baseline(of: style, leading: leading), side: side)))
            height += style.size * leading
        }
        if tag != nil { marks.append(.close) }
    }

    /// The baseline under the top of a line, for the ascent and descent of the system font.
    static func baseline(of style: NativeReportTextStyle, leading: Double = 1.5) -> Double {
        style.size * (leading / 2 + 0.355)
    }
}

import CoreGraphics
import Foundation

@testable import VisionBackend
@testable import VisionNativeCore

/// Compares a report with one the retired HTML renderer recorded: every word, figure and
/// tone in reading order, and the shape of every chart. Layout, capitals and the few words
/// listed here differ on purpose.
enum ReportWords {
    /// The app's own English table.
    static let english: any Localizing = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/VisionNativeUI/Resources/Strings/en.json")
        let table = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:]
        return DictionaryStrings(language: .en, table: table)
    }()
    static let writer = NativeReportWriter(strings: english)

    // MARK: - The recorded HTML

    static func recorded(_ html: String) -> String {
        var words = ""
        var tones: [NativeReportTone] = []
        var rest = html[...]
        while let open = rest.firstIndex(of: "<") {
            words += mark(tones.last ?? .plain, String(rest[..<open]))
            guard let close = rest[open...].firstIndex(of: ">") else { break }
            let tag = rest[rest.index(after: open)..<close]
            rest = rest[rest.index(after: close)...]
            if tag.hasPrefix("/") {
                _ = tones.popLast()
            } else if !tag.hasSuffix("/") && !tag.hasPrefix("hr") {
                let isGood = tag.contains(" pos\"") || tag.contains("\"pos\"") || tag.contains("badge-pos")
                let isBad = tag.contains(" neg\"") || tag.contains("\"neg\"") || tag.contains("badge-neg\"")
                tones.append(isGood ? .positive : isBad ? .negative : tones.last ?? .plain)
            }
        }
        return normal(words + String(rest))
    }

    private static func mark(_ tone: NativeReportTone, _ text: String) -> String {
        if text.allSatisfy(\.isWhitespace) { return "" }
        switch tone {
        case .positive: return "⊕" + text
        case .negative: return "⊖" + text
        case .plain, .muted, .warning: return text
        }
    }

    private static func normal(_ text: String) -> String {
        var text = text
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#039;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        // A valuation date was printed as it is stored.
        text = text.replacingOccurrences(of: #"(as of \d{4}-\d\d-\d\d)T[^;]*;"#, with: "$1;", options: .regularExpression)
        while let match = text.range(of: #"(?<=Valuation as of )\d{4}-\d\d-\d\d"#, options: .regularExpression) {
            let day = ReportFormat.date(.string(String(text[match])), zone: .gmt)
            text.replaceSubrange(match, with: writer.text(day))
        }
        text = text.lowercased()
        for (old, new) in [
            // The app says payee, and names regions in full.
            ("merchants", "payees"), ("recipient", "payee"), ("flanders (vlaanderen)", "flanders"),
            ("wallonia (wallonie)", "wallonia"), ("brussels-capital region", "brussels"), ("invalid date", "—"),
            ("real_estate", "real estate"),
        ] {
            text = text.replacingOccurrences(of: old, with: new)
        }
        return String(text.unicodeScalars.filter { !$0.properties.isWhitespace }.map(Character.init))
    }

    // MARK: - The report

    static func told(_ chapters: [NativeReportChapter]) -> String { normal(chapters.map(words).joined(separator: " ")) }

    /// The report as it reads, with its capitals and spaces.
    static func text(_ chapters: [NativeReportChapter]) -> String { chapters.map(words).joined(separator: " ") }

    static func told(_ cover: NativeReportCover) -> String {
        let facts = cover.facts.map { plain($0.label) + " " + plain($0.value) }.joined(separator: " ")
        return normal("Vision \(plain(cover.title)) \(plain(cover.subtitle)) \(facts) Vision Confidential · \(cover.year)")
    }

    private static func plain(_ text: NativeReportText) -> String { writer.text(text) }
    private static func cell(_ cell: NativeReportCell) -> String { mark(cell.tone, plain(cell.text)) }

    private static func words(_ chapter: NativeReportChapter) -> String {
        ([plain(chapter.title), plain(chapter.subtitle)] + chapter.blocks.map(words)).joined(separator: " ")
    }

    private static func words(_ block: NativeReportBlock) -> String {
        let parts: [String]
        switch block {
        case .missing(let heading, let message): parts = [heading.map(plain) ?? "", plain(message)]
        case .paragraph(let paragraph): parts = [paragraph.lead.map(plain) ?? "", plain(paragraph.text)]
        case .remark(let text), .caption(let text): parts = [plain(text)]
        case .heading(let title, let detail): parts = [plain(title), detail.map(plain) ?? ""]
        case .cards(let cards, _), .accounts(let cards):
            parts = cards.flatMap { [plain($0.label), cell($0.value), $0.detail.map(cell) ?? ""] }
        case .table(let table):
            let head = table.showsHead ? table.columns.map { plain($0.title) } : []
            parts = head + (table.rows + (table.total.map { [$0] } ?? [])).flatMap { $0.map(cell) }
        case .bars(let bars):
            parts = bars.flatMap { bar -> [String] in
                let units = Array(plain(bar.label).utf16)
                let label = units.count > 26 ? String(decoding: Array(units.prefix(24)), as: UTF16.self) + "…" : plain(bar.label)
                return [label, plain(bar.amount)]
            }
        case .comparison(let charts): parts = charts.flatMap { [plain($0.label), words(.bars($0.bars))] }
        case .chart(let chart) where chart.labels.isEmpty: parts = []
        case .chart(let chart):
            let step = chart.labels.count > 12 ? 3 : chart.labels.count > 6 ? 2 : 1
            parts =
                chart.series.map { plain($0.label) }
                + chart.labels.enumerated().filter { $0.offset.isMultiple(of: step) }.map { plain($0.element) }
        case .figures(let figures): parts = figures.flatMap { [plain($0.label), cell($0.value)] }
        case .days(let days):
            parts = days.flatMap { day in
                [plain(day.day)]
                    + day.entries.flatMap { [plain($0.name), $0.isRecurring ? "recurring" : "", $0.category, cell($0.amount)] }
            }
        case .sideBySide(let columns): parts = columns.flatMap { $0.map(words) }
        case .newPage: parts = []
        }
        return parts.joined(separator: " ")
    }

    // MARK: - The charts

    /// Each bar's length and column's height as a share of the largest beside it, and the points
    /// of every line.
    static func recordedShapes(_ html: String) -> [Double] {
        html.components(separatedBy: "<svg ").dropFirst().flatMap { part -> [Double] in
            let svg = part.components(separatedBy: "</svg>")[0]
            func number(_ tag: String, _ name: String) -> Double {
                Double(tag.components(separatedBy: " \(name)=\"").dropFirst().first?.prefix { $0 != "\"" } ?? "") ?? .nan
            }
            let tags = svg.components(separatedBy: "<rect").dropFirst().map { String($0.prefix { $0 != ">" }) }
            let bars = tags.filter { number($0, "rx") == 3 }.map { number($0, "width") }
            let columns = tags.filter { number($0, "rx") == 2 && number($0, "width") != 8 || $0.contains("opacity=\"0.85\"") }
                .map { number($0, "height") }
            let lines = svg.components(separatedBy: "points=\"").dropFirst().flatMap { points in
                points.prefix { $0 != "\"" }.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            }
            return shares(bars) + shares(columns) + lines
        }
    }

    static func toldShapes(_ chapters: [NativeReportChapter]) -> [Double] { chapters.flatMap { $0.blocks.flatMap(shapes) } }

    private struct Ruler: NativeReportTextMeasuring {
        func width(_ text: String, _ style: NativeReportTextStyle) -> Double { Double(text.count) * style.size / 2 }
        func charactersFitting(_ text: String, _ style: NativeReportTextStyle, width: Double) -> Int { text.count }
    }

    private static func shapes(_ block: NativeReportBlock) -> [Double] {
        let drawing = NativeReportChartDrawing(writer: writer, measuring: Ruler())
        switch block {
        case .bars(let bars):
            return shares(drawing.bars(bars).marks.compactMap { if case .box(let frame, _, _) = $0 { frame.width } else { nil } })
        case .comparison(let charts): return charts.flatMap { shapes(.bars($0.bars)) }
        case .chart(let chart):
            let marks = drawing.chart(chart).marks
            guard chart.kind == .lines else {
                return shares(marks.compactMap { if case .box(let frame, let shade, _) = $0, shade.opacity < 1 { frame.height } else { nil } })
            }
            return marks.flatMap { mark -> [Double] in
                if case .path(let points, let shade, _) = mark, points[0].y != 8, shade.ink != .border { points.flatMap { [$0.x, $0.y] } } else { [] }
            }
        default: return []
        }
    }

    private static func shares(_ heights: [Double]) -> [Double] {
        let highest = heights.max() ?? 1
        return heights.map { $0 / highest * 100 }
    }

    /// Nil when both shapes are the same to within what the recorded decimal keeps.
    static func difference(_ recorded: [Double], _ told: [Double]) -> String? {
        if recorded.count != told.count { return "\(recorded.count) shapes, now \(told.count)" }
        return zip(recorded, told).first { abs($0 - $1) > 0.6 }.map { "\($0.0), now \($0.1)" }
    }
}

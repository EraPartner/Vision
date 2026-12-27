import Foundation
import Testing

@testable import VisionBackend
@testable import VisionNativeCore

/// Replays `parity/plans/reports.jsonl`: report bodies and whole documents the retired HTML
/// renderer recorded from given data. The report has to say the same (`ReportWords`).
@Suite struct ReportParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("reports.jsonl")

    private struct UnknownOperation: Error { let name: String }

    /// The cases were recorded in the default application zone on a machine in UTC.
    private static func context(_ wire: WireValue?, nowMs: WireValue?) throws -> ReportContext {
        ReportContext(
            currency: wire["currency"].s, period: ReportPeriod(wire["period"]), nowMs: Int(nowMs.n), zone: try AppTimeZone(),
            localZone: TimeZone(identifier: "UTC") ?? .current)
    }

    /// The part of two texts around the first place they differ.
    private static func difference(_ want: String, _ got: String) -> String? {
        if want == got { return nil }
        let common = want.commonPrefix(with: got).count
        func around(_ text: String) -> String { String(text.dropFirst(max(0, common - 40)).prefix(120)) }
        return "want …\(around(want))\n  got  …\(around(got))"
    }

    private static func failure(_ op: [WireValue], recorded: WireValue?) throws -> String? {
        func at(_ index: Int) -> WireValue? { op.count > index ? op[index] : nil }
        switch op.first?.stringValue {
        case "body":
            guard let kind = ReportKind(rawValue: at(1).s) else { throw UnknownOperation(name: at(1).s) }
            let chapters = ReportDocument.chapters(
                kind, sections: at(2).items.map(\.s), data: at(3), context: try context(at(4), nowMs: at(5)))
            // The recorder's impossible currency stood unescaped in some tables.
            let html = recorded.s.replacingOccurrences(of: "<X>", with: "&lt;X&gt;")
            // An empty dividend chart said so in its own frame; the page no longer has one.
            let words = ReportWords.recorded(html.replacingOccurrences(of: #"<svg[^>]*><text[^>]*>No data</text></svg>"#, with: "", options: .regularExpression))
            return difference(words, ReportWords.told(chapters))
                ?? ReportWords.difference(ReportWords.recordedShapes(html), ReportWords.toldShapes(chapters))
        case "document":
            let options = at(1)
            guard let kind = ReportKind(rawValue: options["type"].s) else { throw UnknownOperation(name: options["type"].s) }
            let request = ReportDocument.Request(
                kind: kind, context: try context(options, nowMs: at(3)), theme: options["theme"],
                generatedAtMs: Int(XLSXWorkbook.isoTime(options["generatedAt"].s) ?? 0), pricesAsOf: options["pricesAsOf"]?.stringValue,
                excludedCategoryCount: options["excludedCategoryIds"].items.count,
                excludedRecipientCount: options["excludedRecipientIds"].items.count)
            let document = ReportDocument.assemble(request, chapters: [])
            let html = recorded["html"].s
            let cover = html.components(separatedBy: "<body>").last?.replacingOccurrences(of: at(2).s, with: "") ?? ""
            return difference(recorded["filename"].s, document.filename)
                ?? difference(ReportWords.recorded(cover), ReportWords.told(document.cover))
                ?? colors(html, document.palette)
        default: throw UnknownOperation(name: op.first?.stringValue ?? "")
        }
    }

    /// The colours the recorded style sheet ends up with.
    private static func colors(_ html: String, _ palette: NativeReportPalette) -> String? {
        for ink in NativeReportInk.allCases where ink != .warning {
            let name = ink.rawValue.hasPrefix("chart") ? "chart-\(ink.rawValue.suffix(1))" : ink.rawValue
            let recorded = html.components(separatedBy: "  --\(name): ").last?.components(separatedBy: ";").first ?? ""
            if HSLColor.parse(recorded) != palette.color(ink) { return "\(name): \(recorded), now \(palette.color(ink))" }
        }
        return nil
    }

    @Test func everyRecordedReportSaysTheSame() throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8).split(separator: "\n")
        var failures: [String] = []
        var compared = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"], op.first != .string("baseCss") else { continue }
            compared += 1
            if let failure = try Self.failure(op, recorded: recorded["r"]) {
                failures.append("line \(index + 1) \(String(line.prefix(120)))\n  \(failure)")
            }
        }
        #expect(failures.isEmpty, "\(failures.count) of \(compared)\n\(failures.prefix(12).joined(separator: "\n"))")
        #expect(compared > 300)
    }
}

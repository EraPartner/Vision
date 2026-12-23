import Foundation
import Testing

@testable import VisionBackend

/// The rules behind the backend's hot helpers: sizes measured without encoding, rows dropped to
/// a byte limit, and rate lookups by day.
@Suite struct BackendHotPathTests {
    /// Strings that need every escape JSON has, and text of each UTF-8 width.
    private static let strings = [
        "", "plain", "a\"b\\c", "line\nbreak\r\t", "\u{08}\u{0C}\u{01}\u{1F}", "é", "漢字", "🧾 receipt", "/", "\u{7F}\u{2028}",
    ]

    private static func row(_ index: Int) -> WireObject {
        var row = WireObject()
        row["id"] = .int(index)
        row["amount"] = .number(Double(index) * 0.1 - 3)
        row["odd"] = .bool(index % 2 == 1)
        row["missing"] = .null
        row["name"] = .string(strings[index % strings.count])
        row["ke\"y\n"] = .array([.string(strings[(index + 3) % strings.count]), .number(1e21), .number(-0.0), .array([])])
        row["nested"] = .object(WireObject())
        return row
    }

    @Test func jsonByteCountIsTheSizeOfTheText() {
        let rows = (0..<40).map(Self.row)
        for count in [0, 1, 2, 40] {
            let page = Array(rows.prefix(count))
            let text = WireValue.array(page.map(WireValue.object)).jsonText
            #expect(WireValue.jsonByteCount(of: page) == text.utf8.count)
        }
        for row in rows { #expect(row.jsonByteCount == WireValue.object(row).jsonText.utf8.count) }
        for text in Self.strings {
            #expect(WireValue.string(text).jsonByteCount == WireValue.string(text).jsonText.utf8.count)
            #expect(WireValue.parse(WireValue.string(text).jsonText) == .string(text))
        }
    }

    @Test func droppedRowsLeaveTheMeasuredSize() {
        let rows = (0..<30).map(Self.row)
        let full = WireValue.jsonByteCount(of: rows)
        for limit in [0, 1, 2, 3, full / 3, full - 1, full] {
            var kept = rows
            let (bytes, truncated) = AnalysisExecutor.dropRows(&kept, over: limit)
            #expect(bytes == WireValue.jsonByteCount(of: kept))
            #expect(truncated == (limit < full))
            #expect(bytes <= limit || kept.isEmpty)
            // No more is dropped than the limit asks.
            if truncated { #expect(WireValue.jsonByteCount(of: Array(rows.prefix(kept.count + 1))) > limit) }
        }
    }

    @Test func aRateIsTheLastUsableOneOnOrBeforeTheDay() {
        let index = PortfolioTransactionsArea.buildRateIndex([
            .init(currency: "USD", date: "2026-01-02", rate: 0.9), .init(currency: "usd", date: "2026-01-05", rate: 0),
            .init(currency: "USD", date: "2026-01-07", rate: 0.8), .init(currency: "GBP", date: "2026-01-03", rate: 1.1),
        ])
        func rate(_ currency: String, _ day: String) -> Double? {
            PortfolioTransactionsArea.rateOnOrBefore(index, currency, day)
        }
        #expect(rate("USD", "2026-01-02") == 0.9)
        #expect(rate("USD", "2026-01-06") == 0.9, "the unusable rate of the fifth is passed over")
        #expect(rate("USD", "2026-01-07") == 0.8)
        #expect(rate("USD", "2030-01-01") == 0.8)
        #expect(rate("USD", "2025-12-31") == 0.8, "a day before the history takes the latest rate")
        #expect(rate("GBP", "2026-01-03") == 1.1)
        #expect(rate("EUR", "2026-01-03") == 1)
        #expect(rate("CHF", "2026-01-03") == nil)
    }

    @Test func theByteFormsOfTheSandboxMatchTheirPatterns() {
        for text in ["2026-01-31T12:00:00.000000Z", "9999-99-99T99:99:99.999999Z"] {
            #expect(AnalysisSandbox.isStoredTimestamp(text))
        }
        for text in ["", "2026-01-31", "2026-01-31T12:00:00.000Z", "2026-01-31 12:00:00.000000Z", "2026-01-31T12:00:00.000000z"] {
            #expect(!AnalysisSandbox.isStoredTimestamp(text))
        }
        for text in ["0", "-1", "12.50", "-0.1", "007"] { #expect(AnalysisSandbox.isASCIIDecimal(text)) }
        for text in ["", "-", ".", ".5", "5.", "1.2.3", "--1", "1-", "-.5", "1e3", "+1", " 1", "1\n"] {
            #expect(!AnalysisSandbox.isASCIIDecimal(text), "\(text)")
        }
    }
}

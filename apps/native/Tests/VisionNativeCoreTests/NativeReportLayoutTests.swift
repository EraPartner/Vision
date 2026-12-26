import CoreGraphics
import Foundation
import Testing

@testable import VisionNativeCore

/// What the pages of a report hold, measured with letters of one width.
@Suite struct NativeReportLayoutTests {
    struct Ruler: NativeReportTextMeasuring {
        func width(_ text: String, _ style: NativeReportTextStyle) -> Double { Double(text.count) * style.size * 0.55 }

        func charactersFitting(_ text: String, _ style: NativeReportTextStyle, width: Double) -> Int {
            let room = Int(width / (style.size * 0.55))
            if text.count <= room { return text.count }
            let line = text.prefix(max(room, 1))
            return line.lastIndex(of: " ").map { text.distance(from: text.startIndex, to: $0) + 1 } ?? line.count
        }
    }

    static func document(_ blocks: [NativeReportBlock]) -> NativeReportDocument {
        NativeReportDocument(
            filename: "vision-test-2026-12-24.pdf", palette: NativeReportPalette(isDark: false),
            cover: NativeReportCover(
                title: .words(.reportTitleTax), subtitle: .words(.reportAboutTax),
                facts: [.init(label: .words(.reportCoverPeriod), value: .words(.reportPeriodAll))], year: 2026),
            chapters: [NativeReportChapter(id: "test", title: .verbatim("Chapter"), subtitle: .verbatim("About it"), blocks: blocks)])
    }

    private static func pages(_ blocks: [NativeReportBlock]) -> [NativeReportPage] {
        NativeReportLayout(strings: DictionaryStrings(language: .en, table: [:]), measuring: Ruler()).pages(of: document(blocks))
    }

    private static func lines(_ page: NativeReportPage) -> [NativeReportLine] {
        page.marks.compactMap { if case .text(let line) = $0 { line } else { nil } }
    }

    private static func table(rows: Int, name: String = "Row", total: Bool = false) -> NativeReportBlock {
        .table(
            NativeReportTable(
                columns: [.init(.verbatim("Name")), .init(.verbatim("Amount"), isNumber: true)],
                rows: (0..<rows).map { [NativeReportCell(.verbatim("\(name) \($0)")), NativeReportCell(.money(Double($0), "EUR"))] },
                total: total ? [NativeReportCell(.verbatim("Sum")), NativeReportCell(.money(1, "EUR"))] : nil))
    }

    @Test func aLongTableRunsOverPagesWithItsHeadOnEach() {
        let pages = Self.pages([Self.table(rows: 100, total: true)])
        #expect(pages.count > 3)
        for page in pages.dropFirst() { #expect(Self.lines(page).contains { $0.text == "NAME" }) }
        let names = pages.flatMap { Self.lines($0).map(\.text) }.filter { $0.hasPrefix("Row ") }
        #expect(names == (0..<100).map { "Row \($0)" })
        // The total never stands alone.
        let last = pages.last.map { Self.lines($0).map(\.text) } ?? []
        #expect(last.contains("Sum") && last.contains("Row 99"))
    }

    @Test func nothingRunsIntoTheFooterOrOffThePage() {
        let long = String(repeating: "A name that goes on and on ", count: 12)
        let cards = (0..<40).map { NativeReportCard(label: .verbatim("Account \($0)"), value: NativeReportCell(.money(1_234_567_890.12, "EUR"))) }
        let pages = Self.pages([.accounts(cards), Self.table(rows: 60, name: long), .paragraph(.init(text: .verbatim(long)))])
        for page in pages.dropFirst() {
            for line in Self.lines(page).dropLast(3) {
                let width = Ruler().width(line.text, line.style)
                let left = line.side == .left ? line.x : line.side == .right ? line.x - width : line.x - width / 2
                #expect(left >= 51 && left + width <= NativeReportLayout.pageWidth - 51, "\(line.text)")
                #expect(line.baseline < NativeReportLayout.contentBottom, "\(line.text)")
            }
        }
    }

    /// Letters that stand wider apart when small, as the system font's do.
    private struct SpacedRuler: NativeReportTextMeasuring {
        func width(_ text: String, _ style: NativeReportTextStyle) -> Double { Double(text.count) * (style.size * 0.5 + 1.5) }
        func charactersFitting(_ text: String, _ style: NativeReportTextStyle, width: Double) -> Int { text.count }
    }

    @Test func anAmountOnACardOrBarIsNeverCut() {
        let amount = NativeReportText.money(1_234_567.89, "EUR")
        let card = NativeReportCard(label: .verbatim("Income"), value: NativeReportCell(amount))
        let bar = NativeReportBar(label: .verbatim("Salary"), value: 1_234_567.89, amount: amount)
        let layout = NativeReportLayout(strings: DictionaryStrings(language: .en, table: [:]), measuring: SpacedRuler())
        let lines = layout.pages(of: Self.document([.cards([card, card, card, card], columns: 4), .bars([bar])])).flatMap(Self.lines)
        let amounts = lines.filter { $0.text.contains("1,234,567") }
        #expect(amounts.count == 5 && amounts.allSatisfy { $0.text.hasSuffix(".89") })
        for line in amounts { #expect(line.x + SpacedRuler().width(line.text, line.style) <= NativeReportLayout.pageWidth - 51) }
    }

    @Test func aHeadingStaysWithItsTable() {
        // Every height of the text above puts the heading at another place of the page.
        for count in 20..<34 {
            let pages = Self.pages([Self.table(rows: count), .heading(.verbatim("Next"), detail: nil), Self.table(rows: 3, name: "After")])
            let page = pages.first { Self.lines($0).contains { $0.text == "Next" } }
            #expect(page.map { Self.lines($0).contains { $0.text == "After 0" } } == true, "\(count) rows")
        }
    }

    @Test func everyPageIsNumberedAndEveryPartIsClosed() {
        let pages = Self.pages([Self.table(rows: 70), .newPage, .missing(heading: nil, message: .verbatim("Nothing"))])
        for (index, page) in pages.enumerated() {
            #expect(Self.lines(page).last?.text == "\(index + 1)\u{2009}/\u{2009}\(pages.count)")
            var depth = 0
            for mark in page.marks {
                if case .open = mark { depth += 1 }
                if case .close = mark { depth -= 1 }
                #expect(depth >= 0)
            }
            #expect(depth == 0)
        }
        #expect(pages.map(\.title) == ["report.title.tax", "Chapter"] + Array(repeating: nil, count: pages.count - 2))
    }

    @Test func figuresTooWideForThePageAreWrittenSmallerAndNotCut() {
        let columns = [NativeReportTable.Column(.verbatim("Name"))] + (0..<8).map { .init(.verbatim("C\($0)"), isNumber: true) }
        let row = [NativeReportCell(.verbatim("A fund with a long name"))] + (0..<8).map { _ in NativeReportCell(.money(123_456_789.12, "EUR")) }
        let lines = Self.lines(Self.pages([.table(NativeReportTable(columns: columns, rows: [row]))])[1])
        let amounts = lines.filter { $0.text == "EUR\u{00A0}123,456,789.12" }
        #expect(amounts.count == 8)
        for (left, right) in zip(amounts, amounts.dropFirst()) {
            #expect(right.x - Ruler().width(right.text, right.style) >= left.x)
        }
    }

    // MARK: - Texts

    @Test func theTwoLanguagesWriteNumbersAndDaysTheirOwnWay() {
        let day = NativeReportDay(year: 2026, month: 3, day: 5, weekday: 4)
        let cases: [(NativeReportText, String, String)] = [
            (.money(-1234.5, "EUR"), "-\u{202F}EUR\u{00A0}1,234.50", "-\u{202F}EUR\u{00A0}1.234,50"),
            (.percent(12.35, digits: 1, isSigned: true), "+12.4%", "+12,4%"), (.count(1_234_567), "1,234,567", "1.234.567"),
            (.count(.nan), "—", "—"), (.day(day, .table), "5 Mar 2026", "5 mrt 2026"),
            (.day(day, .weekday), "Thursday, March 5, 2026", "donderdag 5 maart 2026"), (.month(year: 2025, month: 3), "Mar'25", "mrt'25"),
        ]
        for (text, english, dutch) in cases {
            #expect(NativeReportWriter(strings: DictionaryStrings(language: .en, table: [:])).text(text) == english)
            #expect(NativeReportWriter(strings: DictionaryStrings(language: .nl, table: [:])).text(text) == dutch)
        }
    }

    @Test func aColourThatIsNoneKeepsTheDefault() {
        let palette = NativeReportPalette(isDark: true, theme: [.primary: "10 20% 30%", .text: "red"])
        #expect(palette.color(.primary) == HSLColor(hue: 10, saturation: 20, lightness: 30))
        #expect(palette.color(.text) == NativeReportPalette(isDark: true).color(.text))
    }
}

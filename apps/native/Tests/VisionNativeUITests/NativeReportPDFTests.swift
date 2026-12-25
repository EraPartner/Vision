#if canImport(AppKit)
    import AppKit
    import PDFKit
    import Testing
    import VisionNativeCore
    @testable import VisionNativeUI

    /// A report as the PDF a reader opens.
    @Suite struct NativeReportPDFTests {
        private static func report(_ language: NativeLanguage) async throws -> PDFDocument {
            let rows = (0..<60).map { [NativeReportCell(.verbatim("Payee \($0)")), NativeReportCell(.money(Double($0), "EUR"))] }
            let table = NativeReportTable(
                columns: [.init(.verbatim("Name")), .init(.verbatim("Amount"), isNumber: true)], rows: rows, total: nil)
            let document = NativeReportDocument(
                filename: "vision-test.pdf", palette: NativeReportPalette(isDark: false),
                cover: NativeReportCover(
                    title: .words(.reportTitleTax), subtitle: .words(.reportAboutTax),
                    facts: [.init(label: .words(.reportCoverPeriod), value: .words(.reportPeriodAll))], year: 2026),
                chapters: [
                    NativeReportChapter(id: "long", title: .verbatim("Long chapter"), subtitle: .verbatim("Rows"), blocks: [.table(table)]),
                    NativeReportChapter(id: "short", title: .verbatim("Short chapter"), subtitle: .verbatim("Words"), blocks: []),
                ])
            return try #require(PDFDocument(data: try await NativeReportPDF.data(for: document, language: language)))
        }

        private static func text(_ document: PDFDocument, page: Int) -> String {
            // The thin spaces of "1 / 5" come back in more than one form.
            (document.page(at: page)?.string ?? "").filter { !$0.isWhitespace }
        }

        @Test func thePagesHoldTheReportAndTheirNumber() async throws {
            let document = try await Self.report(.en)
            #expect(document.pageCount >= 4)
            let all = (0..<document.pageCount).map { Self.text(document, page: $0) }
            for (index, page) in all.enumerated() { #expect(page.contains("\(index + 1)/\(document.pageCount)")) }
            for row in 0..<60 { #expect(all.contains { $0.contains("Payee\(row)") }) }
            let size = try #require(document.page(at: 0)).bounds(for: .mediaBox).size
            #expect(abs(size.width - 595.28) < 0.1 && abs(size.height - 841.89) < 0.1)
        }

        @Test func theOutlineOpensTheChapters() async throws {
            let document = try await Self.report(.en)
            let outline = try #require(document.outlineRoot)
            let entries = (0..<outline.numberOfChildren).compactMap { outline.child(at: $0) }
            // Core Graphics puts the title of the report above its chapters.
            let chapters = entries.count == 1 ? (0..<entries[0].numberOfChildren).compactMap { entries[0].child(at: $0) } : entries
            #expect(chapters.map(\.label).suffix(2) == ["Long chapter", "Short chapter"])
            let last = try #require(chapters.last?.destination?.page)
            #expect(document.index(for: last) == document.pageCount - 1)
        }

        @Test func theReportSpeaksTheLanguageOfTheApp() async throws {
            let english = CatalogStrings(language: .en).t(.reportTitleTax)
            let dutch = CatalogStrings(language: .nl).t(.reportTitleTax)
            #expect(english != dutch)
            let title = try await Self.report(.nl).documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
            #expect(title == dutch)
        }

        @Test func aLineBreaksBetweenWords() {
            let fonts = NativeReportFonts()
            let style = NativeReportTextStyle(size: 12)
            let text = "één twee drie vier vijf zes zeven acht negen tien"
            let count = fonts.charactersFitting(text, style, width: 100)
            let line = String(text.prefix(count))
            #expect(count > 0 && count < text.count && line.hasSuffix(" "))
            #expect(fonts.width(line.trimmingCharacters(in: .whitespaces), style) <= 100)
        }
    }
#endif

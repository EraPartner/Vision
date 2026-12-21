import PDFKit
import SwiftUI
import Testing
import VisionNativeCore
@testable import VisionNativeUI

/// Check the text that reaches the rendered surface, including diagnostics a user could copy.
@MainActor struct NativeResearchPresentationTests {
    private func render(_ content: some View, width: CGFloat = 340) throws -> String {
        let renderer = ImageRenderer(content: content.frame(width: width).fixedSize(horizontal: false, vertical: true))
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data))
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }
        let pdf = try #require(PDFDocument(data: data as Data))
        let text = try #require(pdf.string)
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func disconnectedStatusAndDiagnosticsKeepProviderDetailsPrivate(_ language: NativeLanguage) throws {
        let strings = CatalogStrings(language: language)
        let status = try AIChatOllamaStatus(raw: .object([
            "ok": .bool(false), "enabled": .bool(true), "defaultModel": .string("example"),
            "baseUrl": .string("https://example.invalid/private-endpoint"),
            "displayUrl": .string("private-endpoint"), "hint": .string("private-hint"),
            "error": .string("private-provider-error")
        ]))
        let text = try render(VStack {
            OllamaStatusLine(status: status, checking: false, strings: strings)
            OllamaDiagnosticSummary(status: status, strings: strings)
        })
        #expect(text.contains(strings.t(.settingsAiChatStatusUnreachable)))
        #expect(text.contains(strings.t(.settingsAiChatOtherHost)))
        #expect(!text.contains("private"))
        #expect(!text.contains("example.invalid"))
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func quoteStatesExplainGapsAndSeparateOfflineFromFailure(_ language: NativeLanguage) throws {
        let strings = CatalogStrings(language: language)
        for (online, failed, key) in [
            (false, true, NativeTextKey.researchQuotesOffline),
            (true, true, .researchQuotesFailed),
            (true, false, .researchQuotesMissing)
        ] {
            let text = try render(ResearchQuoteStatus(
                received: nil, online: online, loading: false, failed: failed, missing: true, strings: strings))
            #expect(text.contains(strings.t(key)))
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func marketObservationRetainsTimestampWhenSessionIsSuppressed(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .dark)
        let quote = try ResearchQuote(raw: .object([
            "symbol": .string("SAMPLE"), "currency": .string("EUR"), "price": .number(103),
            "marketObservation": .object([
                "time": .number(1_790_000_000), "from": .number(1_789_999_600), "state": .string("REGULAR"),
                "prices": .array([.number(100), .number(98), .number(103)])
            ])
        ]))
        for available in [true, false] {
            let view = ResearchQuoteContext(quote: quote, shell: shell, showSession: available)
            let text = try render(view, width: 180)
            #expect(text.contains("2026"))
            #expect(text.contains(shell.strings.t(.researchMarketRegular)) == available)
            #expect(view.description.contains("2026"))
        }
    }
}

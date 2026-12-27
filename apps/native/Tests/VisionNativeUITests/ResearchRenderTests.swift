import PDFKit
import SwiftUI
import Testing
import VisionNativeCore
import VisionNativeTestSupport
@testable import VisionNativeUI

@MainActor struct ResearchRenderTests {
    private struct Unavailable: APITransport {
        func send(_ request: APIRequest) async throws -> APIResponse {
            throw URLError(.notConnectedToInternet)
        }
    }

    private var client: APIClient {
        APIClient(baseURL: { URL(string: "https://example.invalid") }, transport: Unavailable())
    }

    private func render(_ content: some View, width: CGFloat) throws -> String {
        // ImageRenderer captures only SwiftUI content. Native scroll views require a separate app check.
        let renderer = ImageRenderer(content: content.frame(width: width))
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
        let document = try #require(PDFDocument(data: data as Data))
        let text = try #require(document.string)
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func emptyComparisonExplainsTheNextAction(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let text = try render(VisionEmptyState(
            symbol: "arrow.triangle.swap", title: shell.strings.t(.researchCompareStartTitle),
            description: shell.strings.t(.researchCompareStartHint), compact: true
        ) { Button(shell.strings.t(.researchCompareTitle)) {} }, width: 330)
        #expect(text.contains(shell.strings.t(.researchCompareTitle)))
        #expect(text.contains(shell.strings.t(.researchCompareStartTitle)))
        #expect(text.contains(shell.strings.t(.researchCompareStartHint)))
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func dossierKeepsQuestionsAndConclusionDistinct(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .dark)
        let model = ResearchDossiersModel(client: client)
        model.requestNew()
        for width: CGFloat in [430, 940] {
            let text = try render(ResearchDossierEditorView(model: model, shell: shell), width: width)
            for key in ["dossiers.field.assumptions", "dossiers.field.openQuestions", "dossiers.field.conclusion"] {
                #expect(text.contains(shell.strings.t(key)))
            }
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func appearanceShowsBothFinancialDirections(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let model = NativeSettingsModel(service: client)
        let text = try render(NativeSettingsAppearanceView(model: model, shell: shell), width: 620)
        #expect(text.contains("Vision"))
        #expect(text.contains("+2"))
        #expect(text.contains("-1"))
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func forecastKeepsBothBandsAndCapitalReferenceAtNarrowWidths(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .dark)
        let points = try [1, 2, 3].map { month in
            try ResearchForecastPoint(raw: .object([
                "monthIndex": .number(Decimal(month)), "date": .string("2026-0\(month)-01"),
                "netInvested": .number(100), "p10": .number(80), "p25": .number(90),
                "p50": .number(105), "p75": .number(120), "p90": .number(150),
            ]))
        }
        let currency = try #require(CurrencyCode(rawValue: "EUR"))
        let text = try render(ResearchForecastChart(
            points: points, currency: currency, shell: shell, isLoading: false), width: 420)
        for key in [NativeTextKey.researchForecastP50, .researchForecastNetInvested,
                    .researchForecastMiddle, .researchForecastOuter] {
            #expect(text.contains(shell.strings.t(key)))
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func chartIndicatorsHaveGuidanceAndPresetsRequirePriceData(_ language: NativeLanguage) async throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let model = ResearchChartBuilderModel(client: client)
        #expect(model.presetRequirement(.priceVolume) == .researchBuilderNeedPrice)
        await model.load()
        model.addSeries(symbol: "SAMPLE")
        #expect(model.canApply(.priceVolume))
        let text = try render(ResearchChartBuilderIndicatorsView(model: model, shell: shell), width: 410)
        #expect(text.contains(shell.strings.t(.researchBuilderIndicatorHelp)))
        for indicator in ["SMA", "EMA", "BOLLINGER"] {
            #expect(text.contains(indicator))
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func selectedCategoryRetainsItsHierarchy(_ language: NativeLanguage) throws {
        let strings = CatalogStrings(language: language)
        let node = OpenAPI.CategoryNode(id: CategoryID(2), name: "Books", parentId: CategoryID(1),
            pathIds: [CategoryID(1), CategoryID(2)], path: ["Study", "Books"], categoryName: "Books",
            depth: 1, isActive: true, hierarchyOnly: false, legacyCompatible: true)
        let text = try render(NativeSettingsBehaviorCategoryPicker(categories: [node], value: node.id,
            disabled: false, label: "Category", strings: strings, select: { _ in }), width: 280)
        #expect(text.contains("Study"))
        #expect(text.contains("Books"))
    }
}

import PDFKit
import SwiftUI
import Testing
import VisionNativeCore
import VisionNativeTestSupport
@testable import VisionNativeUI

/// Render production SwiftUI views with synthetic readings. PDF text geometry lets the
/// tests distinguish visible labels from values available only on the underlying model.
@MainActor struct WealthRenderTests {
    private let service = APIClient(baseURL: { nil })

    private func render(_ content: some View, width: CGFloat) throws -> PDFPage {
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
        let doc = try #require(PDFDocument(data: data as Data))
        let page = try #require(doc.page(at: 0))
        return page
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func chooserExplainsEachTypeWithoutClipping(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let editing = PortfolioEditingModel(service: service)
        editing.beginAddInvestment()
        let page = try render(PortfolioInvestmentForm(model: editing, shell: shell), width: 464)
        let text = try #require(page.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for kind in PortfolioAssetKinds.all {
            let detail = shell.strings.t("addInv.desc." + kind.rawValue)
            #expect(text.contains(detail))
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func rebalanceActions(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let model = RebalanceModel(service: service)
        for width: CGFloat in [480, 1150] {
            let card = RebalanceView(model: model, shell: shell).inputsCard
            let page = try render(card.environment(\.adminCardIsSection, true), width: width)
            let text = try #require(page.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            #expect(text.contains(shell.strings.t(.rebalanceTarget)))
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func taxStepsRemainDistinct(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let model = TaxProfileModel(service: service, settings: service, overview: TaxOverviewModel(service: service))
        let sheet = TaxProfileSheet(model: model, shell: shell)
        for step in TaxProfileStep.allCases {
            let view = switch step {
            case .household: AnyView(sheet.householdStep)
            case .income: AnyView(sheet.incomeStep)
            case .home: AnyView(sheet.homeStep)
            case .incomeSources: AnyView(sheet.sourcesStep)
            case .exemptions: AnyView(sheet.exemptionsStep)
            case .region: AnyView(sheet.regionStep)
            }
            let page = try render(view, width: 520)
            let text = try #require(page.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let heading = step == .household
                ? shell.strings.t(.taxHouseholdSectionTitle) : shell.strings.t("tax.profile.section.\(step.rawValue).title")
            #expect(text.contains(heading))
        }
    }
}

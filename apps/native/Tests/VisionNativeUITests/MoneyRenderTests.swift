import PDFKit
import SwiftUI
import Testing
import VisionNativeCore
@testable import VisionNativeUI

/// Render the financial values and contextual labels rather than just checking that
/// the view reports a nonzero fitting size. All services are synthetic.
@MainActor struct MoneyRenderTests {
    private func render(_ content: some View, in shell: NativeShellModel, width: CGFloat = 600, height: CGFloat? = nil) throws -> String {
        let renderer = ImageRenderer(content: content
            .environment(\.visionTheme, VisionTheme(selection: shell.theme))
            .environment(\.adminCardIsSection, true)
            .foregroundStyle(VisionTheme(selection: shell.theme).foreground)
            .background(VisionTheme(selection: shell.theme).background)
            .frame(width: width, height: height)
            .fixedSize(horizontal: false, vertical: height == nil))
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
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return normalized
    }

    /// The cents are drawn in a font of the app's own, because the system's `textScale` slows a table
    /// down. They must look as the system draws them, also after a macOS update.
    @Test(arguments: [Font.Weight.regular, .medium, .semibold, .bold], [Font.visionBody, .visionCallout, .visionFootnote, .visionCaption])
    func centsLookAsTheSystemDrawsThem(_ weight: Font.Weight, _ role: Font) throws {
        func ink(_ small: Text) throws -> [UInt8] {
            let line = Text("\(Text(verbatim: "1.234"))\(small)").font(role.weight(weight)).monospacedDigit()
            let renderer = ImageRenderer(
                content: line.foregroundStyle(.black).fixedSize().frame(width: 100, height: 30, alignment: .leading)
                    .background(.white))
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height)
            let context = try #require(
                CGContext(
                    data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return bytes
        }
        func apart(_ first: [UInt8], _ second: [UInt8]) -> Int {
            zip(first, second).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        }
        let cents = Text(verbatim: ",56 €")
        let fonts = try #require(
            MoneySmallFonts.fonts(beside: role.weight(weight), weight: nil, in: EnvironmentValues().fontResolutionContext))
        let system = try ink(cents.textScale(.secondary))
        let missing = apart(system, try ink(Text(verbatim: " ")))
        #expect(apart(system, try ink(fonts.fraction.applied(to: cents))) * 50 < missing)
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func duplicateCountsAndMissingDates(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        for count in [nil, 0, 7] {
            let text = try render(ImportReviewFacts(
                shell: shell, dates: ["2026-03-05", nil, "2025-01-03"],
                institutions: ["Fixture Bank", "Fixture Bank"], duplicates: count, needsReview: 3
            ), in: shell, width: 340)
            #expect(text.contains("Fixture Bank"))
            #expect(text.contains("(2/3)"))
            #expect(text.contains(shell.strings.t(.importReviewDuplicatesAtCommit)) == (count == nil))
        }
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func recurringChangesAndCandidateComparison(_ language: NativeLanguage) async throws {
        let shell = NativeScreenStructureTests().makeShell(
            language: language, appearance: .dark, planned: StaticPlannedService(rows: StaticPlannedService.sample))
        let model = shell.planned
        shell.show("/planned")
        await model.appear(showAll: false, defaultCurrency: fixtureCurrency("EUR"))
        await model.loadSuggestions()
        await model.recurring.load()
        await model.pickers.load()
        model.recurring.alertsExpanded = true
        model.recurring.patternsExpanded = true
        for width: CGFloat in [456, 840] {
            let text = try render(VStack {
                PlannedRecurringPanel(model: model, strings: shell.strings, settings: shell.settings)
            }, in: shell, width: width)
            for key: NativeTextKey in [.recurringBeforeAmount, .recurringAfterAmount, .recurringPercentDelta,
                                        .recurringTrack, .recurringDismissBtn] {
                #expect(text.contains(shell.strings.t(key)))
            }
        }
        model.reviewSuggestion()
        let link = try #require(model.link)
        await link.resolveCluster()
        await link.load()
        link.setMatchAmount(true)
        link.select(31)
        let summary = try render(PlannedLinkSheet(model: model, link: link, shell: shell), in: shell, width: 660, height: 680)
        #expect(summary.contains(shell.strings.t(.plannedPageLinkSameAmount)))
        #expect(summary.contains("STREAMING 4411"))
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func debtDetailsAndSettlementScope(_ language: NativeLanguage) async throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        shell.show("/owes")
        await shell.settingsSettled()
        let model = shell.owes
        await model.appear()
        let row = try #require(model.summary?.first)
        await model.open(row)
        _ = try #require(model.person)
        model.requestSettleAll()
        let confirmation = try #require(model.confirmationText())
        #expect(confirmation.title.contains("Anna"))
        #expect(confirmation.message.contains("21,50") || confirmation.message.contains("21.50"))
        model.cancelConfirmation()
        #expect(model.confirmationText() == nil)
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func allocationPreviews(_ language: NativeLanguage) async throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let model = shell.transactions
        shell.show("/transactions")
        await shell.settingsSettled()
        await model.sync()
        let row = try #require(model.rows?.first)
        model.requestSplit(row)
        let split = try #require(model.splitForm)
        await split.load()
        await model.pickers.load()
        let view = TransactionSplitSheet(model: model, form: split, shell: shell, fitsContent: true)
        let before = try render(view, in: shell)
        #expect(before.contains(shell.strings.t(.splitDialogSelectPerson)))
        let entry = try #require(split.entries.first)
        split.setRecipient(entry.id, to: 2)
        let equal = try render(view, in: shell)
        split.setSplitType(.full)
        let full = try render(view, in: shell)
        #expect(equal != full)
        split.addEntry()
        let second = try #require(split.entries.last)
        split.setRecipient(second.id, to: 1)
        let two = try render(view, in: shell)
        #expect(two.contains("Streaming service"))
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func balanceTimeline(_ language: NativeLanguage) async throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .dark)
        shell.show("/accounts/1")
        await shell.settingsSettled()
        let model = shell.accounts
        await model.appear(.detail(1))
        let text = try render(VStack {
            AccountDetailContent(model: model, account: StaticAccountsService.sample[0], shell: shell)
        }, in: shell, width: 840)
        #expect(text.contains("Zichtrekening"))
        #expect(text.contains("01/10/2026 – 10/10/2026"))
        #expect(text.contains("1.276,56"))
        #expect(text.contains("1.234,56"))
        #expect(text.contains("+10,00"))
        #expect(text.contains(shell.strings.t(.accountsDetailSparklineAria)))
    }

    @Test(arguments: [NativeLanguage.en, .nl])
    func distantCalendarDate(_ language: NativeLanguage) throws {
        let shell = NativeScreenStructureTests().makeShell(language: language, appearance: .light)
        let text = try render(VisionDatePopover(
            day: PlannedDay(fixtureDay("2010-03-01")), allowClear: true, clearLabel: "Clear",
            settings: shell.settings, strings: shell.strings, calendar: PlannedDates.local,
            onChange: { _ in }, close: {}
        ), in: shell, width: 340)
        // ImageRenderer leaves out the AppKit month and year menus on some macOS runners, so the
        // grid proves the month: March 2010 starts on a Monday and fills 31 + 11 April cells.
        #expect(text.contains("29 30 31 1 2"))
        #expect(text.contains("31 1 2 3 4 5 6 7 8 9 10 11"))
        #expect(!text.contains("28 1 2"), "no leading cells from February")
    }
}

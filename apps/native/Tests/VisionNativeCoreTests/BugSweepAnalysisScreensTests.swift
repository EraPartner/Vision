import Foundation
import Testing

@testable import VisionNativeCore

/// Numbers, privacy and names on the analysis, monitor and AI chat screens (bug sweep, area A25).
@Suite struct BugSweepAnalysisScreensCoreTests {
    // MARK: - Typed numbers (A25-8)

    @Test func aThresholdIsReadInTheUsersFormat() throws {
        var draft = AnalysisMonitorDraft(numberFormat: .eu)
        draft.kind = .threshold
        for (typed, sent) in [("1.000", "1000"), ("1000,50", "1000.5"), ("-12,5", "-12.5"), ("250", "250")] {
            draft.threshold = typed
            #expect(try draft.createPayload()["threshold"] == .string(sent))
        }
        draft.threshold = "1.5"
        #expect(!AnalysisMonitorDraft.exactDecimal(draft.thresholdValue))
        draft.threshold = "1.000"
        draft.convert(to: .us)
        #expect(draft.threshold == "1000" && draft.thresholdValue == "1000")
        #expect(AnalysisNumberText.shown("1000.50", format: .eu) == "1000,50")
        #expect(AnalysisNumberText.canonical("1,000.5", format: .us) == "1000.5")
        #expect(AnalysisNumberText.canonical("EUR", format: .eu) == "EUR")
    }

    // MARK: - Hide balances (A25-5) and the numbers of AI tables (A25-12)

    @Test func hiddenBalancesHideRawValuesMonitorsAndToolResults() {
        let mask = BalancePrivacy.mask
        let locale = Locale(identifier: "en_US")
        BalancePrivacy.$override.withValue(true) {
            #expect(
                AnalysisPresentation.format(
                    value: .string("12345.67"), type: "decimal", id: "total", numberFormat: "eu", mode: .raw) == mask)
            #expect(AnalysisMonitorPresentation.value("48210.55") == mask)
            #expect(AnalysisMonitorPresentation.value(nil) == "—")
            #expect(AIChatText.cell(.string("48210.55"), column: "balance", locale: locale) == mask)
            #expect(AIChatText.cell(.number(2025), column: "year", locale: locale) == "2025")
            #expect(AIChatText.cell(.string("Main"), column: "name", locale: locale) == "Main")
            let json = AIChatText.json(
                .object(["account_id": .number(3), "balance": .number(12), "list": .array([.string("9.5")])]),
                pretty: false)
            #expect(json == #"{"account_id":3,"balance":"\#(mask)","list":["\#(mask)"]}"#)
        }
    }

    @Test func aiTablesKeepSmallQuantitiesAndYears() throws {
        let locale = Locale(identifier: "en_US")
        func cell(_ text: String, _ column: String) throws -> String {
            AIChatText.cell(.number(try #require(Decimal(string: text))), column: column, locale: locale)
        }
        #expect(try cell("0.0042", "units") == "0.0042")
        #expect(try cell("12.3333333", "units") == "12.3333333")
        #expect(try cell("1.08345", "exchangeRate") == "1.08345")
        #expect(try cell("0.0042", "balance") == "0.0042")
        #expect(try cell("1234.567", "balance") == "1,234.57")
        #expect(try cell("2025", "year") == "2025")
        #expect(try cell("1200", "investment_id") == "1200")
    }

    // MARK: - Names of new formulas (A25-14)

    @Test func aNewFormulaNeverTakesAnExistingName() {
        var draft = AnalysisWorkbenchDraft()
        for _ in 0..<3 {
            draft.addFormula()
            draft.addAssumption()
        }
        draft.setAssumptionValue(at: 2, text: "5")
        draft.formulas.remove(at: 0)
        draft.assumptions.remove(at: 0)
        draft.addFormula()
        draft.addAssumption()
        #expect(Set(draft.formulas.compactMap { $0["id"]?.stringValue }).count == 3)
        #expect(Set(draft.assumptions.compactMap { $0["id"]?.stringValue }).count == 3)
        draft.assumptions.remove(at: 1)
        draft.addAssumption()
        #expect(draft.resolvedAssumptions["input_3"] == .string("0"))
    }
}

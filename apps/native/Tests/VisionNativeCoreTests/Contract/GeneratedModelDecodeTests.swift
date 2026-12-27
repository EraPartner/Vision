// Hand-maintained Swift source (ADR-280). It was once generated from openapi.yaml;
// that generator is gone and this file is now the source of truth: edit it directly.

import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

// One fixture-driven decode test per generated OpenAPI model (WP-4). Each schema has a
// minimal (`.min`) and a maximal (`.max`) JSON sample under `Fixtures/api`; the test decodes
// the sample into `OpenAPI.<Schema>`, encodes it again and compares the two as JSON values.
// Calendar days (`CalendarDay`) and timestamps (`Instant`) are typed, so the tests below also
// pin a malformed day and a zone-less timestamp; identifiers accept any integer, so there is
// no id-0 case.

/// One generated model: decodes JSON bytes into it and encodes the value back.
struct GeneratedModelDecoder: Sendable {
    let name: String
    let roundTrip: @Sendable (Data) throws -> Data

    init(name: String, roundTrip: @escaping @Sendable (Data) throws -> Data) {
        self.name = name
        self.roundTrip = roundTrip
    }
}

/// A fixture to round-trip: `name` is the schema, `kind` is `min` or `max`.
struct GeneratedModelCase: Sendable, CustomTestStringConvertible {
    let name: String
    let kind: String
    let roundTrip: @Sendable (Data) throws -> Data

    var testDescription: String { "\(name).\(kind)" }

    static let all: [GeneratedModelCase] = GeneratedModelDecoder.all.flatMap { decoder in
        ["min", "max"].map { kind in
            GeneratedModelCase(name: decoder.name, kind: kind, roundTrip: decoder.roundTrip)
        }
    }
}

enum GeneratedFixtureError: Error {
    case missing(String)
    case notAnObject
}

enum GeneratedFixtures {
    /// The bytes of `Fixtures/api/<name>.<kind>.json` (copied into the test bundle).
    static func data(_ name: String, _ kind: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: "\(name).\(kind)", withExtension: "json", subdirectory: "api") else {
            throw GeneratedFixtureError.missing("\(name).\(kind).json")
        }
        return try Data(contentsOf: url)
    }

    /// `data` (a JSON object) with `key` set to `value`.
    static func replacing(_ data: Data, key: String, with value: JSONValue) throws -> Data {
        guard case .object(var fields) = try JSONValue.parse(data) else {
            throw GeneratedFixtureError.notAnObject
        }
        fields[key] = value
        return try JSONEncoder().encode(JSONValue.object(fields))
    }
}

enum GeneratedModelCodec {
    static func roundTrip<T: Codable>(_ type: T.Type, _ data: Data) throws -> Data {
        try JSONEncoder().encode(try JSONDecoder().decode(type, from: data))
    }

    /// JSON equality where `1` and `1.0` are the same number.
    static func equivalent(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.array(let a), .array(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { equivalent($0.0, $0.1) }
        case (.object(let a), .object(let b)):
            return a.count == b.count
                && a.allSatisfy { pair in b[pair.key].map { equivalent(pair.value, $0) } ?? false }
        default:
            guard let a = number(lhs), let b = number(rhs) else { return false }
            return a == b
        }
    }

    private static func number(_ value: JSONValue) -> Double? {
        switch value {
        case .int(let number): return Double(number)
        case .double(let number): return number
        default: return nil
        }
    }
}

struct GeneratedModelDecodeTests {
    @Test("Fixture decodes, re-encodes and matches its input", arguments: GeneratedModelCase.all)
    func fixtureRoundTrips(_ fixture: GeneratedModelCase) throws {
        let input = try GeneratedFixtures.data(fixture.name, fixture.kind)
        let output = try fixture.roundTrip(input)
        let expected = try JSONValue.parse(input)
        let actual = try JSONValue.parse(output)
        #expect(GeneratedModelCodec.equivalent(expected, actual), "\(fixture.testDescription) changed in the round trip")
    }

    @Test("Every generated model has a fixture case")
    func everyModelHasACase() {
        #expect(GeneratedModelDecoder.all.count == 264)
    }

    @Test("Only three capital letters decode as a currency code")
    func currencyCodeRejectsMalformedText() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(CurrencyCode.self, from: Data(#""EUR""#.utf8)).rawValue == "EUR")
        for text in ["eur", "Eur", "EURO", "EU", "", "E1R", " EU"] {
            let json = Data("\"\(text)\"".utf8)
            #expect(throws: DecodingError.self) { try decoder.decode(CurrencyCode.self, from: json) }
        }
    }

    @Test("A lowercase currency in a payload is a decoding error")
    func lowercaseCurrencyInPayloadThrows() throws {
        let data = try GeneratedFixtures.data("Account", "max")
        let bad = try GeneratedFixtures.replacing(data, key: "currency", with: .string("eur"))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(OpenAPI.Account.self, from: bad) }
    }

    @Test("A string where an integer id belongs is a decoding error")
    func mistypedIdThrows() throws {
        let data = try GeneratedFixtures.data("Account", "max")
        let bad = try GeneratedFixtures.replacing(data, key: "id", with: .string("abc"))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(OpenAPI.Account.self, from: bad) }
    }

    @Test("A calendar day that does not exist is a decoding error")
    func impossibleCalendarDayThrows() throws {
        let data = try GeneratedFixtures.data("Account", "max")
        for text in ["2024-02-30", "2023-02-29", "2024-13-01", "2024-1-5", "15/01/2024", "2024-01-15T10:30:00Z", ""] {
            let bad = try GeneratedFixtures.replacing(data, key: "anchor_date", with: .string(text))
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(OpenAPI.Account.self, from: bad) }
        }
        let leap = try GeneratedFixtures.replacing(data, key: "anchor_date", with: .string("2024-02-29"))
        _ = try JSONDecoder().decode(OpenAPI.Account.self, from: leap)
    }

    @Test("A timestamp without a zone or with a bad time is a decoding error")
    func malformedInstantThrows() throws {
        let data = try GeneratedFixtures.data("Account", "max")
        for text in ["2024-01-15T10:30:00", "2024-01-15", "2024-01-15T25:00:00Z", "2024-02-30T10:30:00Z", "yesterday", ""] {
            let bad = try GeneratedFixtures.replacing(data, key: "closed_at", with: .string(text))
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(OpenAPI.Account.self, from: bad) }
        }
        // The text a value was read from is what is written back.
        for text in ["2024-01-15T10:30:00Z", "2024-01-15T10:30:00.123456+00:00", "2024-01-15T12:30:00+02:00"] {
            let good = try GeneratedFixtures.replacing(data, key: "closed_at", with: .string(text))
            let decoded = try JSONDecoder().decode(OpenAPI.Account.self, from: good)
            let encoded = try JSONValue.parse(try JSONEncoder().encode(decoded))
            #expect(encoded["closed_at"] == .string(text))
        }
    }

    @Test("An enum value the client does not know decodes to unknown and encodes back")
    func unknownEnumValueSurvives() throws {
        let decoded = try JSONDecoder().decode(OpenAPI.AssetClass.self, from: Data(#""not-a-known-value""#.utf8))
        #expect(decoded.rawValue == "not-a-known-value")
        let encoded = try JSONEncoder().encode(decoded)
        #expect(String(decoding: encoded, as: UTF8.self) == #""not-a-known-value""#)
    }

    /// The platform `JSONDecoder` (the one `APIClient` uses, default strategies) must keep every
    /// digit of a JSON number that decodes into a `Decimal`. If Foundation parses the number as a
    /// `Double` first, the exact comparisons below fail; that would need a custom decoding strategy.
    private struct Amount: Codable, Equatable {
        let amount: Decimal
    }

    @Test("Decimal keeps all digits of a long fractional number")
    func decimalKeepsLongDigits() throws {
        let json = Data(#"{"amount":12345678901234.123456}"#.utf8)
        let decoded = try JSONDecoder().decode(Amount.self, from: json)
        #expect(decoded.amount == Decimal(string: "12345678901234.123456"))
        #expect(decoded.amount.description == "12345678901234.123456")
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(encoded.contains("12345678901234.123456"))
    }

    @Test("Decimal decodes 0.1 and 0.2 exactly, so they add to 0.3")
    func decimalSumsWithoutBinaryError() throws {
        let tenth = try JSONDecoder().decode(Amount.self, from: Data(#"{"amount":0.1}"#.utf8)).amount
        let fifth = try JSONDecoder().decode(Amount.self, from: Data(#"{"amount":0.2}"#.utf8)).amount
        #expect(tenth == Decimal(string: "0.1"))
        #expect(fifth == Decimal(string: "0.2"))
        #expect(tenth + fifth == Decimal(string: "0.3"))
        #expect((tenth + fifth).description == "0.3")
    }

    @Test("Decimal keeps a large integer-valued amount and a tiny fraction")
    func decimalKeepsExtremes() throws {
        let json = Data(#"{"amount":9007199254740993.01}"#.utf8)
        let decoded = try JSONDecoder().decode(Amount.self, from: json)
        #expect(decoded.amount.description == "9007199254740993.01")
        let tiny = try JSONDecoder().decode(Amount.self, from: Data(#"{"amount":0.000000000000000001}"#.utf8))
        #expect(tiny.amount == Decimal(string: "0.000000000000000001"))
    }
}

extension GeneratedModelDecoder {
    /// Every model the OpenAPI generator emits, sorted by schema name.
    static let all: [GeneratedModelDecoder] = [
        GeneratedModelDecoder(name: "Account") { try GeneratedModelCodec.roundTrip(OpenAPI.Account.self, $0) },
        GeneratedModelDecoder(name: "AccountCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.AccountCreate.self, $0) },
        GeneratedModelDecoder(name: "AccountGroupTotal") { try GeneratedModelCodec.roundTrip(OpenAPI.AccountGroupTotal.self, $0) },
        GeneratedModelDecoder(name: "AccountList") { try GeneratedModelCodec.roundTrip(OpenAPI.AccountList.self, $0) },
        GeneratedModelDecoder(name: "AccountTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.AccountTotals.self, $0) },
        GeneratedModelDecoder(name: "AccountUpdate") { try GeneratedModelCodec.roundTrip(OpenAPI.AccountUpdate.self, $0) },
        GeneratedModelDecoder(name: "AggregationCategoryPivot") { try GeneratedModelCodec.roundTrip(OpenAPI.AggregationCategoryPivot.self, $0) },
        GeneratedModelDecoder(name: "AggregationForecast") { try GeneratedModelCodec.roundTrip(OpenAPI.AggregationForecast.self, $0) },
        GeneratedModelDecoder(name: "AggregationMeta") { try GeneratedModelCodec.roundTrip(OpenAPI.AggregationMeta.self, $0) },
        GeneratedModelDecoder(name: "AggregationPeriodPivot") { try GeneratedModelCodec.roundTrip(OpenAPI.AggregationPeriodPivot.self, $0) },
        GeneratedModelDecoder(name: "AggregationUnconverted") { try GeneratedModelCodec.roundTrip(OpenAPI.AggregationUnconverted.self, $0) },
        GeneratedModelDecoder(name: "AiAnalysisEditProposal") { try GeneratedModelCodec.roundTrip(OpenAPI.AiAnalysisEditProposal.self, $0) },
        GeneratedModelDecoder(name: "AiConversation") { try GeneratedModelCodec.roundTrip(OpenAPI.AiConversation.self, $0) },
        GeneratedModelDecoder(name: "AiConversationDetail") { try GeneratedModelCodec.roundTrip(OpenAPI.AiConversationDetail.self, $0) },
        GeneratedModelDecoder(name: "AiInvestigationRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.AiInvestigationRequest.self, $0) },
        GeneratedModelDecoder(name: "AiMessage") { try GeneratedModelCodec.roundTrip(OpenAPI.AiMessage.self, $0) },
        GeneratedModelDecoder(name: "AiModelFit") { try GeneratedModelCodec.roundTrip(OpenAPI.AiModelFit.self, $0) },
        GeneratedModelDecoder(name: "AiModelResidencyRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.AiModelResidencyRequest.self, $0) },
        GeneratedModelDecoder(name: "AiToolPresentation") { try GeneratedModelCodec.roundTrip(OpenAPI.AiToolPresentation.self, $0) },
        GeneratedModelDecoder(name: "AnalysisColumnRef") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisColumnRef.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitor") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitor.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorCreate.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorEnvelope.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorListEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorListEnvelope.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorNotification") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorNotification.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorNotificationEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorNotificationEnvelope.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorNotificationListEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorNotificationListEnvelope.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorObservation") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorObservation.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorObservationEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorObservationEnvelope.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorObservationListEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorObservationListEnvelope.self, $0) },
        GeneratedModelDecoder(name: "AnalysisMonitorUpdate") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisMonitorUpdate.self, $0) },
        GeneratedModelDecoder(name: "AnalysisQuerySpec") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisQuerySpec.self, $0) },
        GeneratedModelDecoder(name: "AnalysisVisualFilter") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisVisualFilter.self, $0) },
        GeneratedModelDecoder(name: "AnalysisVisualPlan") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisVisualPlan.self, $0) },
        GeneratedModelDecoder(name: "AnalysisWorkbenchInput") { try GeneratedModelCodec.roundTrip(OpenAPI.AnalysisWorkbenchInput.self, $0) },
        GeneratedModelDecoder(name: "AssetClass") { try GeneratedModelCodec.roundTrip(OpenAPI.AssetClass.self, $0) },
        GeneratedModelDecoder(name: "Attachment") { try GeneratedModelCodec.roundTrip(OpenAPI.Attachment.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxAssetCosts") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxAssetCosts.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxBadgePercent") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxBadgePercent.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxCostEntry") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxCostEntry.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxDashboard") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxDashboard.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxDividend") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxDividend.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxEstimates") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxEstimates.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxInvestmentCosts") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxInvestmentCosts.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxMonthlyCosts") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxMonthlyCosts.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxRates") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxRates.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxSummary") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxSummary.self, $0) },
        GeneratedModelDecoder(name: "BelgianPortfolioTaxTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianPortfolioTaxTotals.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxActivityTaxResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxActivityTaxResult.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxAssessmentDecision") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxAssessmentDecision.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxBracketTax") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxBracketTax.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxCalculation") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxCalculation.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxCategoryTaxResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxCategoryTaxResult.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxComputation") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxComputation.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxDashboard") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxDashboard.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxDashboardHouseholdRow") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxDashboardHouseholdRow.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxDashboardMonthlyIncome") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxDashboardMonthlyIncome.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxDashboardRuleSection") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxDashboardRuleSection.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxDashboardYearCalculation") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxDashboardYearCalculation.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxDashboardYearlyIncome") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxDashboardYearlyIncome.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxExemptionAllocation") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxExemptionAllocation.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxHistoricalCalculation") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxHistoricalCalculation.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxHouseholdCsssResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxHouseholdCsssResult.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxHouseholdInput") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxHouseholdInput.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxHouseholdTaxIssue") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxHouseholdTaxIssue.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxHouseholdTaxResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxHouseholdTaxResult.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxHouseholdTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxHouseholdTotals.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputDependents") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputDependents.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputHome") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputHome.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputHomeAdditionalResidence") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputHomeAdditionalResidence.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputMigratedFrom") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputMigratedFrom.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputMigratedFromUnmappedField") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputMigratedFromUnmappedField.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputPartner") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputPartner.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputPartnerActivity") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputPartnerActivity.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputPartnerReductions") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputPartnerReductions.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputRelationship") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputRelationship.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxInputRelationshipEvent") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxInputRelationshipEvent.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxMaritalQuotientResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxMaritalQuotientResult.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxOverview") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxOverview.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxPartnerTaxResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxPartnerTaxResult.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxSettingsWarning") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxSettingsWarning.self, $0) },
        GeneratedModelDecoder(name: "BelgianTaxTaxReductionBreakdown") { try GeneratedModelCodec.roundTrip(OpenAPI.BelgianTaxTaxReductionBreakdown.self, $0) },
        GeneratedModelDecoder(name: "BulkSelection") { try GeneratedModelCodec.roundTrip(OpenAPI.BulkSelection.self, $0) },
        GeneratedModelDecoder(name: "BulkSplitResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BulkSplitResult.self, $0) },
        GeneratedModelDecoder(name: "BulkTagRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.BulkTagRequest.self, $0) },
        GeneratedModelDecoder(name: "BulkTagResult") { try GeneratedModelCodec.roundTrip(OpenAPI.BulkTagResult.self, $0) },
        GeneratedModelDecoder(name: "BulkTransactionFilter") { try GeneratedModelCodec.roundTrip(OpenAPI.BulkTransactionFilter.self, $0) },
        GeneratedModelDecoder(name: "CashForecastInsight") { try GeneratedModelCodec.roundTrip(OpenAPI.CashForecastInsight.self, $0) },
        GeneratedModelDecoder(name: "Category") { try GeneratedModelCodec.roundTrip(OpenAPI.Category.self, $0) },
        GeneratedModelDecoder(name: "CategoryCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryCreate.self, $0) },
        GeneratedModelDecoder(name: "CategoryList") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryList.self, $0) },
        GeneratedModelDecoder(name: "CategoryNode") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryNode.self, $0) },
        GeneratedModelDecoder(name: "CategoryNodeCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryNodeCreate.self, $0) },
        GeneratedModelDecoder(name: "CategoryNodeEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryNodeEnvelope.self, $0) },
        GeneratedModelDecoder(name: "CategoryNodeUpdate") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryNodeUpdate.self, $0) },
        GeneratedModelDecoder(name: "CategoryPivotData") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryPivotData.self, $0) },
        GeneratedModelDecoder(name: "CategoryTreeEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.CategoryTreeEnvelope.self, $0) },
        GeneratedModelDecoder(name: "CsvNumberFormat") { try GeneratedModelCodec.roundTrip(OpenAPI.CsvNumberFormat.self, $0) },
        GeneratedModelDecoder(name: "CustomParserConfig") { try GeneratedModelCodec.roundTrip(OpenAPI.CustomParserConfig.self, $0) },
        GeneratedModelDecoder(name: "DbEditorColumn") { try GeneratedModelCodec.roundTrip(OpenAPI.DbEditorColumn.self, $0) },
        GeneratedModelDecoder(name: "DbEditorMutationResult") { try GeneratedModelCodec.roundTrip(OpenAPI.DbEditorMutationResult.self, $0) },
        GeneratedModelDecoder(name: "DbEditorRows") { try GeneratedModelCodec.roundTrip(OpenAPI.DbEditorRows.self, $0) },
        GeneratedModelDecoder(name: "DbEditorStatement") { try GeneratedModelCodec.roundTrip(OpenAPI.DbEditorStatement.self, $0) },
        GeneratedModelDecoder(name: "DbEditorTableSchema") { try GeneratedModelCodec.roundTrip(OpenAPI.DbEditorTableSchema.self, $0) },
        GeneratedModelDecoder(name: "DbStats") { try GeneratedModelCodec.roundTrip(OpenAPI.DbStats.self, $0) },
        GeneratedModelDecoder(name: "DbTableStat") { try GeneratedModelCodec.roundTrip(OpenAPI.DbTableStat.self, $0) },
        GeneratedModelDecoder(name: "DbVacuumResult") { try GeneratedModelCodec.roundTrip(OpenAPI.DbVacuumResult.self, $0) },
        GeneratedModelDecoder(name: "EndpointEntry") { try GeneratedModelCodec.roundTrip(OpenAPI.EndpointEntry.self, $0) },
        GeneratedModelDecoder(name: "EndpointList") { try GeneratedModelCodec.roundTrip(OpenAPI.EndpointList.self, $0) },
        GeneratedModelDecoder(name: "Envelope") { try GeneratedModelCodec.roundTrip(OpenAPI.Envelope.self, $0) },
        GeneratedModelDecoder(name: "ErrorPayload") { try GeneratedModelCodec.roundTrip(OpenAPI.ErrorPayload.self, $0) },
        GeneratedModelDecoder(name: "ExchangeRate") { try GeneratedModelCodec.roundTrip(OpenAPI.ExchangeRate.self, $0) },
        GeneratedModelDecoder(name: "ExchangeRates") { try GeneratedModelCodec.roundTrip(OpenAPI.ExchangeRates.self, $0) },
        GeneratedModelDecoder(name: "FundHoldingRow") { try GeneratedModelCodec.roundTrip(OpenAPI.FundHoldingRow.self, $0) },
        GeneratedModelDecoder(name: "FundHoldingsDocument") { try GeneratedModelCodec.roundTrip(OpenAPI.FundHoldingsDocument.self, $0) },
        GeneratedModelDecoder(name: "FundHoldingsIdentity") { try GeneratedModelCodec.roundTrip(OpenAPI.FundHoldingsIdentity.self, $0) },
        GeneratedModelDecoder(name: "FundHoldingsShareClass") { try GeneratedModelCodec.roundTrip(OpenAPI.FundHoldingsShareClass.self, $0) },
        GeneratedModelDecoder(name: "ImportBatch") { try GeneratedModelCodec.roundTrip(OpenAPI.ImportBatch.self, $0) },
        GeneratedModelDecoder(name: "InfoMessage") { try GeneratedModelCodec.roundTrip(OpenAPI.InfoMessage.self, $0) },
        GeneratedModelDecoder(name: "InsightDismissalRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.InsightDismissalRequest.self, $0) },
        GeneratedModelDecoder(name: "InsightsCountData") { try GeneratedModelCodec.roundTrip(OpenAPI.InsightsCountData.self, $0) },
        GeneratedModelDecoder(name: "InsightsCountEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.InsightsCountEnvelope.self, $0) },
        GeneratedModelDecoder(name: "InsightsDigestData") { try GeneratedModelCodec.roundTrip(OpenAPI.InsightsDigestData.self, $0) },
        GeneratedModelDecoder(name: "InsightsDigestEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.InsightsDigestEnvelope.self, $0) },
        GeneratedModelDecoder(name: "InstrumentProviderMapping") { try GeneratedModelCodec.roundTrip(OpenAPI.InstrumentProviderMapping.self, $0) },
        GeneratedModelDecoder(name: "Investment") { try GeneratedModelCodec.roundTrip(OpenAPI.Investment.self, $0) },
        GeneratedModelDecoder(name: "InvestmentCreateRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.InvestmentCreateRequest.self, $0) },
        GeneratedModelDecoder(name: "InvestmentList") { try GeneratedModelCodec.roundTrip(OpenAPI.InvestmentList.self, $0) },
        GeneratedModelDecoder(name: "InvestmentPriceHistoryData") { try GeneratedModelCodec.roundTrip(OpenAPI.InvestmentPriceHistoryData.self, $0) },
        GeneratedModelDecoder(name: "InvestmentPriceHistoryPoint") { try GeneratedModelCodec.roundTrip(OpenAPI.InvestmentPriceHistoryPoint.self, $0) },
        GeneratedModelDecoder(name: "InvestmentUpdateRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.InvestmentUpdateRequest.self, $0) },
        GeneratedModelDecoder(name: "Link") { try GeneratedModelCodec.roundTrip(OpenAPI.Link.self, $0) },
        GeneratedModelDecoder(name: "MarketNewsData") { try GeneratedModelCodec.roundTrip(OpenAPI.MarketNewsData.self, $0) },
        GeneratedModelDecoder(name: "MarketNewsItem") { try GeneratedModelCodec.roundTrip(OpenAPI.MarketNewsItem.self, $0) },
        GeneratedModelDecoder(name: "MarketQuoteData") { try GeneratedModelCodec.roundTrip(OpenAPI.MarketQuoteData.self, $0) },
        GeneratedModelDecoder(name: "MarketQuoteItem") { try GeneratedModelCodec.roundTrip(OpenAPI.MarketQuoteItem.self, $0) },
        GeneratedModelDecoder(name: "MarketSearchData") { try GeneratedModelCodec.roundTrip(OpenAPI.MarketSearchData.self, $0) },
        GeneratedModelDecoder(name: "MarketSearchResult") { try GeneratedModelCodec.roundTrip(OpenAPI.MarketSearchResult.self, $0) },
        GeneratedModelDecoder(name: "NetWorthByAccountResponse") { try GeneratedModelCodec.roundTrip(OpenAPI.NetWorthByAccountResponse.self, $0) },
        GeneratedModelDecoder(name: "NetWorthByAccountRow") { try GeneratedModelCodec.roundTrip(OpenAPI.NetWorthByAccountRow.self, $0) },
        GeneratedModelDecoder(name: "NetWorthResponse") { try GeneratedModelCodec.roundTrip(OpenAPI.NetWorthResponse.self, $0) },
        GeneratedModelDecoder(name: "NetWorthSnapshot") { try GeneratedModelCodec.roundTrip(OpenAPI.NetWorthSnapshot.self, $0) },
        GeneratedModelDecoder(name: "OllamaModel") { try GeneratedModelCodec.roundTrip(OpenAPI.OllamaModel.self, $0) },
        GeneratedModelDecoder(name: "OllamaStatus") { try GeneratedModelCodec.roundTrip(OpenAPI.OllamaStatus.self, $0) },
        GeneratedModelDecoder(name: "OwedTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.OwedTotals.self, $0) },
        GeneratedModelDecoder(name: "PeriodPivotConversion") { try GeneratedModelCodec.roundTrip(OpenAPI.PeriodPivotConversion.self, $0) },
        GeneratedModelDecoder(name: "PlannedLoanScheduleEntry") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedLoanScheduleEntry.self, $0) },
        GeneratedModelDecoder(name: "PlannedLoanType") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedLoanType.self, $0) },
        GeneratedModelDecoder(name: "PlannedTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedTotals.self, $0) },
        GeneratedModelDecoder(name: "PlannedTransaction") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedTransaction.self, $0) },
        GeneratedModelDecoder(name: "PlannedTransactionCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedTransactionCreate.self, $0) },
        GeneratedModelDecoder(name: "PlannedTransactionExecution") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedTransactionExecution.self, $0) },
        GeneratedModelDecoder(name: "PlannedTransactionList") { try GeneratedModelCodec.roundTrip(OpenAPI.PlannedTransactionList.self, $0) },
        GeneratedModelDecoder(name: "PortfolioAssetClassTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioAssetClassTotals.self, $0) },
        GeneratedModelDecoder(name: "PortfolioAssetGroupTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioAssetGroupTotals.self, $0) },
        GeneratedModelDecoder(name: "PortfolioBrokerRetagReceipt") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioBrokerRetagReceipt.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposure") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposure.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposureBundle") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposureBundle.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposureClassification") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposureClassification.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposureClassifications") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposureClassifications.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposureContribution") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposureContribution.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposureDimension") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposureDimension.self, $0) },
        GeneratedModelDecoder(name: "PortfolioExposureFundSource") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioExposureFundSource.self, $0) },
        GeneratedModelDecoder(name: "PortfolioImportBatch") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioImportBatch.self, $0) },
        GeneratedModelDecoder(name: "PortfolioImportPreviewData") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioImportPreviewData.self, $0) },
        GeneratedModelDecoder(name: "PortfolioImportPreviewEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioImportPreviewEnvelope.self, $0) },
        GeneratedModelDecoder(name: "PortfolioImportReconciliationCommitResult") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioImportReconciliationCommitResult.self, $0) },
        GeneratedModelDecoder(name: "PortfolioImportReconciliationPlan") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioImportReconciliationPlan.self, $0) },
        GeneratedModelDecoder(name: "PortfolioImportReconciliationRequest") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioImportReconciliationRequest.self, $0) },
        GeneratedModelDecoder(name: "PortfolioManualClassificationChanges") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioManualClassificationChanges.self, $0) },
        GeneratedModelDecoder(name: "PortfolioParserConfig") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioParserConfig.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSecurityIdentifier") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSecurityIdentifier.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSummaryAccountTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSummaryAccountTotals.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSummaryByAccountItem") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSummaryByAccountItem.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSummaryData") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSummaryData.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSummaryEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSummaryEnvelope.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSummaryItem") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSummaryItem.self, $0) },
        GeneratedModelDecoder(name: "PortfolioSummaryTotals") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioSummaryTotals.self, $0) },
        GeneratedModelDecoder(name: "PortfolioTransaction") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioTransaction.self, $0) },
        GeneratedModelDecoder(name: "PortfolioTransactionList") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioTransactionList.self, $0) },
        GeneratedModelDecoder(name: "PortfolioTxnType") { try GeneratedModelCodec.roundTrip(OpenAPI.PortfolioTxnType.self, $0) },
        GeneratedModelDecoder(name: "PriceProvider") { try GeneratedModelCodec.roundTrip(OpenAPI.PriceProvider.self, $0) },
        GeneratedModelDecoder(name: "ProbeResult") { try GeneratedModelCodec.roundTrip(OpenAPI.ProbeResult.self, $0) },
        GeneratedModelDecoder(name: "ProviderHealth") { try GeneratedModelCodec.roundTrip(OpenAPI.ProviderHealth.self, $0) },
        GeneratedModelDecoder(name: "ProviderHealthList") { try GeneratedModelCodec.roundTrip(OpenAPI.ProviderHealthList.self, $0) },
        GeneratedModelDecoder(name: "Recipient") { try GeneratedModelCodec.roundTrip(OpenAPI.Recipient.self, $0) },
        GeneratedModelDecoder(name: "RecipientCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.RecipientCreate.self, $0) },
        GeneratedModelDecoder(name: "RecipientList") { try GeneratedModelCodec.roundTrip(OpenAPI.RecipientList.self, $0) },
        GeneratedModelDecoder(name: "RecipientPattern") { try GeneratedModelCodec.roundTrip(OpenAPI.RecipientPattern.self, $0) },
        GeneratedModelDecoder(name: "RecipientUpdate") { try GeneratedModelCodec.roundTrip(OpenAPI.RecipientUpdate.self, $0) },
        GeneratedModelDecoder(name: "RecurrenceInterval") { try GeneratedModelCodec.roundTrip(OpenAPI.RecurrenceInterval.self, $0) },
        GeneratedModelDecoder(name: "ResearchAnalystAction") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchAnalystAction.self, $0) },
        GeneratedModelDecoder(name: "ResearchAnalystConsensus") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchAnalystConsensus.self, $0) },
        GeneratedModelDecoder(name: "ResearchAnalystData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchAnalystData.self, $0) },
        GeneratedModelDecoder(name: "ResearchAnalystEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchAnalystEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchChartData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchChartData.self, $0) },
        GeneratedModelDecoder(name: "ResearchChartEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchChartEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchChartPoint") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchChartPoint.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossier") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossier.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierContent") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierContent.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierEvidence") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierEvidence.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierExport") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierExport.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierExportEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierExportEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierLinks") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierLinks.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierListEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierListEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierSource") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierSource.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierSummary") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierSummary.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierVersion") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierVersion.self, $0) },
        GeneratedModelDecoder(name: "ResearchDossierVersionsEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchDossierVersionsEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchForecastForwardHolding") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchForecastForwardHolding.self, $0) },
        GeneratedModelDecoder(name: "ResearchForecastPoint") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchForecastPoint.self, $0) },
        GeneratedModelDecoder(name: "ResearchForecastProjected") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchForecastProjected.self, $0) },
        GeneratedModelDecoder(name: "ResearchFundamentals") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchFundamentals.self, $0) },
        GeneratedModelDecoder(name: "ResearchMacroSearchData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMacroSearchData.self, $0) },
        GeneratedModelDecoder(name: "ResearchMacroSearchEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMacroSearchEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchMacroSeriesData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMacroSeriesData.self, $0) },
        GeneratedModelDecoder(name: "ResearchMacroSeriesEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMacroSeriesEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchMacroSeriesItem") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMacroSeriesItem.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingAuditData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingAuditData.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingAuditEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingAuditEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingProposal") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingProposal.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingResolveData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingResolveData.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingResolveEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingResolveEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingsData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingsData.self, $0) },
        GeneratedModelDecoder(name: "ResearchMappingsEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMappingsEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchMeta") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchMeta.self, $0) },
        GeneratedModelDecoder(name: "ResearchNewsArticle") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchNewsArticle.self, $0) },
        GeneratedModelDecoder(name: "ResearchNewsData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchNewsData.self, $0) },
        GeneratedModelDecoder(name: "ResearchNewsEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchNewsEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchPortfolioForecastData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchPortfolioForecastData.self, $0) },
        GeneratedModelDecoder(name: "ResearchPortfolioForecastEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchPortfolioForecastEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchProviderKeyStatus") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchProviderKeyStatus.self, $0) },
        GeneratedModelDecoder(name: "ResearchProviderKeysData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchProviderKeysData.self, $0) },
        GeneratedModelDecoder(name: "ResearchProviderKeysEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchProviderKeysEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchScorecard") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchScorecard.self, $0) },
        GeneratedModelDecoder(name: "ResearchScorecardData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchScorecardData.self, $0) },
        GeneratedModelDecoder(name: "ResearchScorecardEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchScorecardEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchScorecardFlag") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchScorecardFlag.self, $0) },
        GeneratedModelDecoder(name: "ResearchSearchData") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchSearchData.self, $0) },
        GeneratedModelDecoder(name: "ResearchSearchEnvelope") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchSearchEnvelope.self, $0) },
        GeneratedModelDecoder(name: "ResearchSearchItem") { try GeneratedModelCodec.roundTrip(OpenAPI.ResearchSearchItem.self, $0) },
        GeneratedModelDecoder(name: "RouteMetric") { try GeneratedModelCodec.roundTrip(OpenAPI.RouteMetric.self, $0) },
        GeneratedModelDecoder(name: "RouteMetricList") { try GeneratedModelCodec.roundTrip(OpenAPI.RouteMetricList.self, $0) },
        GeneratedModelDecoder(name: "SavedChart") { try GeneratedModelCodec.roundTrip(OpenAPI.SavedChart.self, $0) },
        GeneratedModelDecoder(name: "Setting") { try GeneratedModelCodec.roundTrip(OpenAPI.Setting.self, $0) },
        GeneratedModelDecoder(name: "SettingBaseline") { try GeneratedModelCodec.roundTrip(OpenAPI.SettingBaseline.self, $0) },
        GeneratedModelDecoder(name: "Split") { try GeneratedModelCodec.roundTrip(OpenAPI.Split.self, $0) },
        GeneratedModelDecoder(name: "SplitList") { try GeneratedModelCodec.roundTrip(OpenAPI.SplitList.self, $0) },
        GeneratedModelDecoder(name: "SplitOwed") { try GeneratedModelCodec.roundTrip(OpenAPI.SplitOwed.self, $0) },
        GeneratedModelDecoder(name: "SplitOwedDetail") { try GeneratedModelCodec.roundTrip(OpenAPI.SplitOwedDetail.self, $0) },
        GeneratedModelDecoder(name: "SplitPayment") { try GeneratedModelCodec.roundTrip(OpenAPI.SplitPayment.self, $0) },
        GeneratedModelDecoder(name: "Tag") { try GeneratedModelCodec.roundTrip(OpenAPI.Tag.self, $0) },
        GeneratedModelDecoder(name: "TagCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.TagCreate.self, $0) },
        GeneratedModelDecoder(name: "TagList") { try GeneratedModelCodec.roundTrip(OpenAPI.TagList.self, $0) },
        GeneratedModelDecoder(name: "Transaction") { try GeneratedModelCodec.roundTrip(OpenAPI.Transaction.self, $0) },
        GeneratedModelDecoder(name: "TransactionCreate") { try GeneratedModelCodec.roundTrip(OpenAPI.TransactionCreate.self, $0) },
        GeneratedModelDecoder(name: "TransactionList") { try GeneratedModelCodec.roundTrip(OpenAPI.TransactionList.self, $0) },
        GeneratedModelDecoder(name: "TransactionParserConfig") { try GeneratedModelCodec.roundTrip(OpenAPI.TransactionParserConfig.self, $0) },
        GeneratedModelDecoder(name: "TransactionTagRef") { try GeneratedModelCodec.roundTrip(OpenAPI.TransactionTagRef.self, $0) },
        GeneratedModelDecoder(name: "TransactionUpdate") { try GeneratedModelCodec.roundTrip(OpenAPI.TransactionUpdate.self, $0) },
        GeneratedModelDecoder(name: "UnconvertedAmounts") { try GeneratedModelCodec.roundTrip(OpenAPI.UnconvertedAmounts.self, $0) },
        GeneratedModelDecoder(name: "WatchlistData") { try GeneratedModelCodec.roundTrip(OpenAPI.WatchlistData.self, $0) },
        GeneratedModelDecoder(name: "WatchlistItem") { try GeneratedModelCodec.roundTrip(OpenAPI.WatchlistItem.self, $0) },
    ]
}

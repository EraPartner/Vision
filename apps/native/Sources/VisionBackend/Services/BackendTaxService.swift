import Foundation
public import VisionNativeCore

/// The native tax service of ADR-275: the Belgian tax screens' computation, dashboard,
/// deductions, settings and widget-preference protocols served from the in-process
/// `BelgianTax`, `DeductionCandidates` and `Settings` areas. The areas' route parsers
/// still read a request value the service builds from typed inputs (`InProcessRequest.make`, ADR-276),
/// until each gets its typed core.
extension BackendHomeService: TaxComputationService, TaxDashboardService, TaxDeductionsService,
    TaxSettingsService, TaxWidgetSettingsService {
    // MARK: - TaxComputationService

    public func taxOverview(year: Int?) async throws -> OpenAPI.BelgianTaxOverview {
        try await call { session in
            return try BelgianTaxArea.taxOverview(session, year: year)
                .decode(OpenAPI.BelgianTaxOverview.self)
        }
    }

    public func computeTax(household: OpenAPI.BelgianTaxHouseholdInput) async throws
        -> OpenAPI.BelgianTaxComputation
    {
        // The tax engine computes over its household object; the typed input crosses at this
        // seam with one JSON encode (ADR-276).
        let body = try BelgianTaxArea.computeBody(
            try RequestBody.parseJavaScript(
                try APIBody.encode(OpenAPIOperations.ComputeBelgianTax.Body(household: household))))
        return try BelgianTaxArea.compute(body).decode(OpenAPI.BelgianTaxComputation.self)
    }

    // MARK: - TaxDashboardService

    public func taxDashboard(year: Int?, query: StatisticsQuery) async throws -> TaxDashboardData {
        try await call { session in
            var items = query.queryItems()
            if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
            let request = InProcessRequest(
                operationId: "getBelgianTaxDashboard", method: .get,
                pathParameters: [:], queryItems: items, headers: [:], body: nil)
            let options = try BelgianTaxArea.dashboardOptions(request)
            return try BelgianTaxArea.taxDashboard(session, options: options)
                .decode(TaxDashboardData.self)
        }
    }

    // MARK: - TaxDeductionsService

    public func deductionCandidates(year: Int) async throws -> TaxDeductionCandidates {
        let result: TaxDeductionCandidates = try await call { session in
            return try DeductionCandidates.deductionCandidates(session, year: year).data
                .decode(TaxDeductionCandidates.self)
        }
        guard result.year == year else {
            throw DomainError.internal("the deduction candidates lost their year or currency")
        }
        return result
    }

    // MARK: - TaxSettingsService

    public func saveTaxSettings(_ patch: TaxSettingsPatch) async throws {
        let saved: Int = try await call { session in
            let (settings, expected) = try SettingsArea.bulkBody(
                try RequestBody.parseJavaScript(try APIBody.encode(patch)))
            var validated = JSObject()
            for (key, value) in settings.entries {
                validated[key] = try SettingsArea.validate(key: key, value: value)
            }
            try SettingsArea.replaceMany(session, validated, expected: expected)
            return validated.entries.count
        }
        guard saved == patch.settings.count else {
            throw DomainError.internal("the settings save lost some of its records")
        }
    }

    // MARK: - TaxWidgetSettingsService

    public func readTaxWidgets() async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.get(session, key: TaxWidgetsModel.settingsKey.rawValue).envelopeValue
                .decode(OpenAPI.Setting.self)
        }
    }

    public func saveTaxWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await call { session in
            let key = TaxWidgetsModel.settingsKey.rawValue
            try SettingsArea.checkWriteKey(key)
            let body = OpenAPIOperations.SaveSetting.Body(
                value: value, expected: try OpenAPI.SettingBaseline(json: expected))
            let (value, baseline) = try SettingsArea.putBody(try RequestBody.parseJavaScript(try APIBody.encode(body)))
            let validated = try SettingsArea.validate(key: key, value: value)
            return try SettingsArea.replace(session, key: key, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }
}

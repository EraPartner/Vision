import Foundation
public import VisionNativeCore

/// The native tax service of ADR-275: the Belgian tax screens' computation, dashboard,
/// deductions, settings and widget-preference protocols served from the in-process
/// `BelgianTax`, `DeductionCandidates` and `Settings` areas. The areas' route parsers
/// still read a request value the service builds from typed inputs (`NativeRequest`),
/// until each gets its typed core.
extension BackendHomeService: TaxComputationService, TaxDashboardService, TaxDeductionsService,
    TaxSettingsService, TaxWidgetSettingsService {
    // MARK: - TaxComputationService

    public func taxOverview(year: Int?) async throws -> OpenAPI.BelgianTaxOverview {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetBelgianTaxOverview(year: year))
            return try BelgianTaxArea.taxOverview(session, year: try BelgianTaxArea.overviewYear(request))
                .envelopeValue.decode(OpenAPI.BelgianTaxOverview.self)
        }
    }

    public func computeTax(household: OpenAPI.BelgianTaxHouseholdInput) async throws
        -> OpenAPI.BelgianTaxComputation
    {
        let request = try NativeRequest.make(OpenAPIOperations.ComputeBelgianTax(body: .init(household: household)))
        let body = try BelgianTaxArea.computeBody(try RequestBody.parseJavaScript(request.body))
        return try BelgianTaxArea.compute(body).envelopeValue.decode(OpenAPI.BelgianTaxComputation.self)
    }

    // MARK: - TaxDashboardService

    public func taxDashboard(year: Int?, query: StatisticsQuery) async throws -> TaxDashboardData {
        try await call { session in
            var items = query.queryItems()
            if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
            let request = try NativeRequest.make(OpenAPIOperations.GetBelgianTaxDashboard(), query: items)
            let options = try BelgianTaxArea.dashboardOptions(request)
            return try BelgianTaxArea.taxDashboard(session, options: options).envelopeValue
                .decode(TaxDashboardData.self)
        }
    }

    // MARK: - TaxDeductionsService

    public func deductionCandidates(year: Int) async throws -> TaxDeductionCandidates {
        let result: TaxDeductionCandidates = try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetDeductionCandidates(year: year))
            return try DeductionCandidates.deductionCandidates(session, request: request).data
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
            let request = try NativeRequest.make(
                // lint:allow raw-id an OpenAPI operationId, not an entity identifier
                operationId: "saveSettings", method: .post, template: "/api/settings", path: "/api/settings",
                body: try NativeRequest.body(patch))
            let (settings, expected) = try SettingsArea.bulkBody(try RequestBody.parseJavaScript(request.body))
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
            let request = try NativeRequest.make(
                OpenAPIOperations.SaveSetting(
                    key: TaxWidgetsModel.settingsKey,
                    body: OpenAPIOperations.SaveSetting.Body(
                        value: value, expected: try OpenAPI.SettingBaseline(json: expected))))
            let (value, baseline) = try SettingsArea.putBody(try RequestBody.parseJavaScript(request.body))
            let validated = try SettingsArea.validate(key: key, value: value)
            return try SettingsArea.replace(session, key: key, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }
}

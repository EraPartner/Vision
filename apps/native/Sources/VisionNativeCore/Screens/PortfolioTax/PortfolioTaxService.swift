import Foundation

public protocol PortfolioTaxService: Sendable {
    func portfolioTaxDashboard(year: Int, currency: CurrencyCode) async throws -> PortfolioTaxDashboard
    func savePortfolioTaxSettings(_ patch: PortfolioTaxSettingsPatch) async throws
    func portfolioTaxWidgetSetting() async throws -> OpenAPI.Setting
    func savePortfolioTaxWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting
}

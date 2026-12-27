import Foundation

public protocol SavedChartsService: Sendable {
    func savedCharts() async throws -> [OpenAPI.SavedChart]
    func saveChart(id: SavedChartID?, draft: CustomChartDraft) async throws -> OpenAPI.SavedChart
    func deleteSavedChart(id: SavedChartID) async throws
    /// The categories over the chart's own dates, whatever window and exclusions the page has.
    func customCategoryPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> StatisticsCategoryPivot
    func customRecipientPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> CustomRecipientPivot
    func customTagPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> CustomTagPivot
    func customChartRecipients() async throws -> [OpenAPI.Recipient]
    func customChartTags() async throws -> [OpenAPI.Tag]
}

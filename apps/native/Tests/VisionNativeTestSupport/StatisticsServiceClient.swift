import Foundation
public import VisionNativeCore

extension APIClient: StatisticsService {
    public func statisticsMonthly(_ query: StatisticsQuery) async throws -> InsightMonthlySummary {
        try await sendAggregation(
            OpenAPIOperations.GetMonthlySummary(), query: query.queryItems(includeAllTime: true))
    }
    public func statisticsCategories(_ query: StatisticsQuery) async throws -> StatisticsCategoryPivot {
        try await sendAggregation(
            OpenAPIOperations.GetCategoryPivot(), query: query.queryItems())
    }
    public func statisticsRecipients(_ query: StatisticsQuery) async throws -> StatisticsRecipientInsights {
        try await sendAggregation(
            OpenAPIOperations.GetRecipientInsights(), query: query.queryItems())
    }
    public func statisticsRecipientYears(_ query: StatisticsQuery) async throws -> StatisticsRecipientYears {
        try await sendAggregation(
            OpenAPIOperations.GetRecipientByYear(), query: query.queryItems())
    }
    public func statisticsFlow(currency: CurrencyCode, year: Int, exclusions: InsightExclusions) async throws
        -> StatisticsFlow
    {
        try await sendAggregation(
            OpenAPIOperations.GetSankey(),
            query: [
                URLQueryItem(name: "currency", value: currency.rawValue),
                URLQueryItem(name: "year", value: String(year)),
            ] + exclusions.queryItems)
    }
}

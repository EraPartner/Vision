import Foundation

public protocol TaxDashboardService: Sendable {
    func homeExclusions(scope: String) async throws -> InsightExclusions
    func taxDashboard(year: Int?, query: StatisticsQuery) async throws -> TaxDashboardData
}

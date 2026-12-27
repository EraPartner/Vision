import Foundation
public import VisionNativeCore

extension APIClient: TaxDashboardService {
    public func taxDashboard(year: Int?, query: StatisticsQuery) async throws -> TaxDashboardData {
        var items = query.queryItems()
        if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
        return try await send(
            InsightRequest<OpenAPIOperations.GetBelgianTaxDashboard, TaxDashboardData>(
                OpenAPIOperations.GetBelgianTaxDashboard(), query: items))
    }
}

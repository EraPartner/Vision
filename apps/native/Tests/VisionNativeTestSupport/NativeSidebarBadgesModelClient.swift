import Foundation
public import VisionNativeCore

extension APIClient: NativeSidebarBadgeService {
    /// `useNeedsCategoryCount`: the list endpoint's total for a one-row uncategorised page.
    public func sidebarNeedsCategoryCount() async throws -> Int {
        try await send(OpenAPIOperations.GetTransactions(limit: 1, active: true, uncategorised: true))
            .total
    }
    public func sidebarInsightsCount() async throws -> OpenAPI.InsightsCountData {
        try await send(
            InsightRequest<OpenAPIOperations.GetInsightsCount, OpenAPI.InsightsCountData>(
                OpenAPIOperations.GetInsightsCount(), query: []),
            )
    }
    /// The persisted unread count is calculated server-side across every inbox page.
    public func sidebarMonitorUnreadCount() async throws -> Int {
        let operation = OpenAPIOperations.ListAnalysisMonitorNotifications(offset: 0)
        let value: MonitorUnreadCount = try await send(
            InsightRequest(operation, query: operation.queryItems))
        return value.unreadCount
    }
}

private struct MonitorUnreadCount: Decodable, Sendable {
    let unreadCount: Int
}

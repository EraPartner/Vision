import Foundation
public import VisionNativeCore

extension APIClient: ShellNotificationsService {
    public func notificationExchangeRates() async throws -> OpenAPI.ExchangeRates {
        try await send(OpenAPIOperations.GetExchangeRates(dbOnly: true))
    }
    public func notificationRefreshExchangeRates() async throws {
        _ = try await refreshExchangeRates()
    }
    public func notificationUpcoming(start: String, end: String) async throws -> [OpenAPI.PlannedTransaction] {
        try await homePlanned(start: start, end: end, limit: 100)
    }
}

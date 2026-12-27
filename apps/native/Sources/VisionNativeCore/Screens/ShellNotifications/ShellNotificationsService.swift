import Foundation

public protocol ShellNotificationsService: Sendable {
    func notificationExchangeRates() async throws -> OpenAPI.ExchangeRates
    func notificationRefreshExchangeRates() async throws
    func notificationUpcoming(start: String, end: String) async throws -> [OpenAPI.PlannedTransaction]
}

public import Foundation
public import VisionNativeCore

/// The native shell service of ADR-275: the shell's notification reads and the sidebar's badge
/// counts served from the in-process areas — the stored rates and their refresh, the
/// upcoming-planned window, the uncategorised count, the insights count and the monitor
/// inbox's unread count — Swift values in and out, `DomainError` failures, no envelope, no
/// path, no status.
public struct BackendShellService: Sendable, ShellNotificationsService, NativeSidebarBadgeService {
    private let database: BackendDatabase
    private let ungated: any ProviderFetching

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, fetcher: URLSessionProviderFetcher())
    }

    init(database: BackendDatabase, fetcher: any ProviderFetching) {
        self.database = database
        self.ungated = fetcher
    }

    // MARK: - ShellNotificationsService

    public func notificationExchangeRates() async throws -> OpenAPI.ExchangeRates {
        try await call { session in
            let listed = try ExchangeRatesArea.list(session)
            return try JSONDecoder().decode(OpenAPI.ExchangeRates.self, from: Data(listed.body.jsonText.utf8))
        }
    }

    public func notificationRefreshExchangeRates() async throws {
        let fetcher = NetworkPolicyFetcher(ungated, source: .exchangeRates, database: database)
        guard await ExchangeRatesArea.refresh(database: database, fetcher: fetcher) else {
            throw DomainError.internal("No exchange-rate provider returned rates")
        }
    }

    public func notificationUpcoming(start: String, end: String) async throws -> [OpenAPI.PlannedTransaction] {
        try await call { session in
            let operation = OpenAPIOperations.GetPlannedTransactions(limit: 100, active: true)
            let request = try NativeRequest.make(
                operation,
                query: operation.queryItems + [
                    URLQueryItem(name: "start_date", value: start),
                    URLQueryItem(name: "end_date", value: end),
                ])
            let query = try PlannedArea.listQuery(request)
            let page = try PlannedArea.getAll(session, query, limit: 100, offset: 0)
            return try JSONValue.array(page.0.map(\.json)).decode(OpenAPI.PlannedTransactionList.self).items
        }
    }

    // MARK: - NativeSidebarBadgeService

    public func sidebarNeedsCategoryCount() async throws -> Int {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetTransactions(limit: 1, active: true, uncategorised: true))
            return try TransactionsArea.list(session, try TransactionsArea.listQuery(request)).data
                .decode(OpenAPI.TransactionList.self).total
        }
    }

    public func sidebarInsightsCount() async throws -> OpenAPI.InsightsCountData {
        try await call { session in
            try InsightsArea.count(session).data.decode(OpenAPI.InsightsCountData.self)
        }
    }

    public func sidebarMonitorUnreadCount() async throws -> Int {
        struct Unread: Decodable, Sendable {
            let unreadCount: Int
        }
        return try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.ListAnalysisMonitorNotifications(offset: 0))
            let page = try AnalysisMonitors.page(request, name: "notifications")
            return try AnalysisMonitors.notifications(session, page: page).data.decode(Unread.self).unreadCount
        }
    }

    // MARK: - The seam's helpers

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}

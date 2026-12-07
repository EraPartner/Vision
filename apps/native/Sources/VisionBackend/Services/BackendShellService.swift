import Foundation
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
            var issues: [String] = []
            var filters = PlannedArea.Filters()
            filters.startDate = TransactionsArea.ymd(start, "start_date", &issues)
            filters.endDate = TransactionsArea.ymd(end, "end_date", &issues)
            if let issue = issues.first { throw BackendHTTPError.validation(issue) }
            let page = try PlannedArea.getAll(session, filters, limit: 100, offset: 0)
            return try JSONValue.array(page.0.map(\.json)).decode(OpenAPI.PlannedTransactionList.self).items
        }
    }

    // MARK: - NativeSidebarBadgeService

    public func sidebarNeedsCategoryCount() async throws -> Int {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.active = true
            query.uncategorised = true
            query.limit = JavaScriptInteger(value: 1)
            return try TransactionsArea.list(session, query).data.decode(OpenAPI.TransactionList.self).total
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
            try AnalysisMonitors.notifications(session, page: (limit: 50, offset: 0)).data
                .decode(Unread.self).unreadCount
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

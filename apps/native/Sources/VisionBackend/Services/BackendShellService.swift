import Foundation
public import VisionNativeCore

/// The native shell service of ADR-275: the shell's notification reads and the sidebar's badge
/// counts served from the in-process areas — the stored rates and their refresh, the
/// upcoming-planned window, the uncategorised count, the insights count and the monitor
/// inbox's unread count — Swift values in and out, `DomainError` failures, no envelope, no
/// path, no status.
public struct BackendShellService: Sendable, ShellNotificationsService, NativeSidebarBadgeService {
    let database: BackendDatabase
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
            return try listed.body.envelopeValue.decode(OpenAPI.ExchangeRates.self)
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
            return try JSONValue.array(page.0.map(\.json)).decode([OpenAPI.PlannedTransaction].self)
        }
    }

    // MARK: - The admin overview

    /// The overview's two database figures, without the rows and pages of every table that the
    /// maintenance screen shows (consolidated-95 #95).
    public func databaseSummary() async throws -> AdminDatabaseSummary {
        let path = await database.filePath
        return try await call { session in
            AdminDatabaseSummary(
                size: AdminDatabaseArea.prettySize(try AdminDatabaseArea.readDatabaseBytes(session, path: path)),
                tableCount: try AdminDatabaseArea.listUserTables(session).count)
        }
    }

    // MARK: - NativeSidebarBadgeService

    public func sidebarNeedsCategoryCount() async throws -> Int {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.active = true
            query.uncategorised = true
            return try TransactionsArea.uncategorisedCount(session, query)
        }
    }

    public func sidebarInsightsCount() async throws -> OpenAPI.InsightsCountData {
        let result = try await call { session in try InsightsArea.count(session) }
        InsightsCountRefresh.ensure(result, database: database, caches: nil)
        return try result.data.decode(OpenAPI.InsightsCountData.self)
    }

    public func sidebarMonitorUnreadCount() async throws -> Int {
        try await call { session in try AnalysisMonitors.unreadCount(session) }
    }

    // MARK: - The seam's helpers
}

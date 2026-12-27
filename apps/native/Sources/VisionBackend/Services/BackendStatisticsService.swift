import Foundation
public import VisionNativeCore

/// The native statistics service of ADR-275: the Statistics screen's `StatisticsService`,
/// `SavedChartsService` and `StatisticsDigestService` served from the in-process
/// aggregation, sankey, saved-charts, tags and insights areas, on top of the home service's
/// reads. The aggregation reads take their typed options directly (ADR-276); the saved-chart
/// draft is a zod-validated user document and crosses as a value, without a request.
extension BackendHomeService: StatisticsService, SavedChartsService, StatisticsDigestService {
    // MARK: - StatisticsService

    public func statisticsMonthly(_ query: StatisticsQuery) async throws -> InsightMonthlySummary {
        try await read { session in
            let (startDate, endDate) = query.window.dateBounds(now: query.today, calendar: query.calendar)
            return try AggregationsArea.monthlySummaryData(
                session, target: query.currency.rawValue,
                excludedCategoryIds: query.exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: query.exclusions.recipientIds.map(\.rawValue),
                startDate: startDate, endDate: endDate, allTime: query.window == .all).screenValue
        }
    }

    /// The window's days. All time ends with this month, as its monthly totals do: a transaction
    /// known ahead for a later month is in neither.
    private static func period(
        _ session: BackendSession, _ query: StatisticsQuery
    ) throws -> (startDate: String?, endDate: String?) {
        let (startDate, endDate) = query.window.dateBounds(now: query.today, calendar: query.calendar)
        guard endDate == nil else { return (startDate, endDate) }
        let nextMonth = try CalendarDays.firstOfMonth(session.today(), monthOffset: 1)
        return (startDate, try CalendarDays.adding(-1, to: nextMonth))
    }

    public func statisticsCategories(_ query: StatisticsQuery) async throws -> StatisticsCategoryPivot {
        try await read { session in
            let (startDate, endDate) = try Self.period(session, query)
            return try AggregationsArea.categoryPivotData(
                session, target: query.currency.rawValue,
                excludedCategoryIds: query.exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: query.exclusions.recipientIds.map(\.rawValue),
                startDate: startDate, endDate: endDate, caches: caches).value
        }
    }

    public func statisticsRecipients(_ query: StatisticsQuery) async throws -> StatisticsRecipientInsights {
        try await read { session in
            let (startDate, endDate) = try Self.period(session, query)
            return try AggregationsArea.recipientInsightsData(
                session, target: query.currency.rawValue,
                excludedCategoryIds: query.exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: query.exclusions.recipientIds.map(\.rawValue),
                startDate: startDate, endDate: endDate).value
        }
    }

    public func statisticsRecipientYears(_ query: StatisticsQuery) async throws -> StatisticsRecipientYears {
        try await read { session in
            let (startDate, endDate) = try Self.period(session, query)
            return try AggregationsArea.recipientByYear(
                session, target: query.currency.rawValue,
                excludedCategoryIds: query.exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: query.exclusions.recipientIds.map(\.rawValue),
                startDate: startDate, endDate: endDate, caches: caches).value.data
        }
    }

    public func statisticsFlow(currency: CurrencyCode, year: Int, exclusions: InsightExclusions) async throws
        -> StatisticsFlow
    {
        try await read { session in
            return try SankeyArea.sankey(
                session, target: currency.rawValue,
                excludedCategoryIds: exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: exclusions.recipientIds.map(\.rawValue),
                // The picker lists ledger years, so any positive year is honoured; the HTTP
                // route keeps Bun's "2000 or earlier means this year" query rule.
                yearFilter: year > 0 ? year : nil).value
        }
    }

    // MARK: - SavedChartsService

    public func savedCharts() async throws -> [OpenAPI.SavedChart] {
        try await call { session in
            let page = try SavedChartsArea.list(
                session, page: PageParams.optional(limit: nil, offset: nil, maxLimit: 1000))
            return page.value.items
                .filter { !$0.name.hasPrefix(CustomChartDraft.reservedNamePrefix) }
        }
    }

    public func saveChart(id: SavedChartID?, draft: CustomChartDraft) async throws -> OpenAPI.SavedChart {
        // A name the list hides would make the saved chart vanish at once (Astra report 11 #18).
        if id == nil, draft.nameIsReserved {
            throw BackendHTTPError.validation("name: Names starting with autochart: are reserved")
        }
        return try await call { session in
            let body = WireValue(try JSONValue(encoding: draft))
            let result: Answer<OpenAPI.SavedChart>
            if let id {
                let input = try SavedChartsArea.updateInput(body)
                result = try Self.withMembershipError { try SavedChartsArea.update(session, id: id.rawValue, input: input) }
            } else {
                let input = try SavedChartsArea.createInput(body)
                result = try Self.withMembershipError { try SavedChartsArea.create(session, input) }
            }
            return result.value
        }
    }

    public func deleteSavedChart(id: SavedChartID) async throws {
        try await call { session in
            _ = try SavedChartsArea.delete(session, id: id.rawValue)
        }
    }

    public func customCategoryPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws
        -> StatisticsCategoryPivot
    {
        try await call { session in
            try AggregationsArea.categoryPivotData(
                session, target: currency.rawValue, excludedCategoryIds: [], excludedRecipientIds: [],
                startDate: draft.dateRangeStart, endDate: draft.dateRangeEnd, caches: caches).value
        }
    }

    public func customRecipientPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws
        -> CustomRecipientPivot
    {
        try await call { session in
            return try AggregationsArea.recipientPivot(
                session, target: currency.rawValue, excludedRecipientIds: [],
                recipientIds: draft.allRecipients ? [] : draft.recipientIds.map(\.rawValue),
                bucketName: draft.timeBucket == .yearly ? "yearly" : "monthly",  // lint:allow string-literal-compare the bucket query's two fixed spellings
                startDate: draft.dateRangeStart, endDate: draft.dateRangeEnd, caches: caches).value.data
        }
    }

    public func customTagPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> CustomTagPivot {
        try await call { session in
            return try AggregationsArea.tagPivot(
                session, target: currency.rawValue, startDate: draft.dateRangeStart, endDate: draft.dateRangeEnd,
                bucketName: draft.timeBucket == .yearly ? "yearly" : "monthly",  // lint:allow string-literal-compare the bucket query's two fixed spellings
                tagIds: draft.allTags ? [] : draft.tagIds.map(\.rawValue), all: draft.allTags, caches: caches).value.data
        }
    }

    public func customChartRecipients() async throws -> [OpenAPI.Recipient] {
        try await call { session in
            try RecipientsArea.allActive(session)
        }
    }

    public func customChartTags() async throws -> [OpenAPI.Tag] {
        try await call { session in
            try TagsArea.list(session, active: QueryInput.activeOrAll("true"), page: nil).value.items
        }
    }

    // MARK: - StatisticsDigestService

    public func statisticsDigest() async throws -> StatisticsDigest {
        try await call { session in
            // The route's intentional graceful degradation: any failure answers the empty
            // digest, so the Statistics screen stays usable.
            let digest = (try? InsightsArea.digest(session, caches: caches)) ?? InsightsArea.emptyDigest
            return digest.value
        }
    }

    public func dismissStatisticsInsight(_ body: JSONValue) async throws {
        try await call { session in
            let input = try InsightsArea.dismissalInput(WireValue(body))
            _ = try InsightsArea.dismiss(session, body: input, caches: caches)
        }
    }

    // MARK: - The seam's helpers

    /// The routes' `membershipError` catch: a foreign-key failure becomes its typed message.
    private static func withMembershipError<Value>(_ work: () throws -> Value) throws -> Value {
        do {
            return try work()
        } catch {
            throw SavedChartsArea.membershipError(error)
        }
    }
}

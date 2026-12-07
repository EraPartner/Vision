public import Foundation
public import VisionNativeCore

/// The native statistics service of ADR-275: the Statistics screen's `StatisticsService`,
/// `SavedChartsService` and `StatisticsDigestService` served from the in-process
/// aggregation, sankey, saved-charts, tags and insights areas, on top of the home service's
/// reads. The areas' route parsers still read a request value the service builds from typed
/// inputs (`NativeRequest`), until each gets its typed core.
extension BackendHomeService: StatisticsService, SavedChartsService, StatisticsDigestService {
    // MARK: - StatisticsService

    public func statisticsMonthly(_ query: StatisticsQuery) async throws -> InsightMonthlySummary {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetMonthlySummary(), query: query.queryItems(includeAllTime: true))
            return try AggregationsArea.monthlySummary(session, request: request).data
                .decode(AggregationEnvelope<InsightMonthlySummary>.self).data
        }
    }

    public func statisticsCategories(_ query: StatisticsQuery) async throws -> StatisticsCategoryPivot {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetCategoryPivot(), query: query.queryItems())
            return try AggregationsArea.categoryPivot(session, request: request, caches: caches).data
                .decode(AggregationEnvelope<StatisticsCategoryPivot>.self).data
        }
    }

    public func statisticsRecipients(_ query: StatisticsQuery) async throws -> StatisticsRecipientInsights {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetRecipientInsights(), query: query.queryItems())
            return try AggregationsArea.recipientInsights(session, request: request).data
                .decode(AggregationEnvelope<StatisticsRecipientInsights>.self).data
        }
    }

    public func statisticsRecipientYears(_ query: StatisticsQuery) async throws -> StatisticsRecipientYears {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetRecipientByYear(), query: query.queryItems())
            return try AggregationsArea.recipientByYear(session, request: request, caches: caches).data
                .decode(AggregationEnvelope<StatisticsRecipientYears>.self).data
        }
    }

    public func statisticsFlow(currency: CurrencyCode, year: Int, exclusions: InsightExclusions) async throws
        -> StatisticsFlow
    {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetSankey(),
                query: [
                    URLQueryItem(name: "currency", value: currency.rawValue),
                    URLQueryItem(name: "year", value: String(year)),
                ] + exclusions.queryItems)
            return try AggregationsArea.envelope(
                session, data: .object(try SankeyArea.sankey(session, request: request)), source: "live")
                .decode(AggregationEnvelope<StatisticsFlow>.self).data
        }
    }

    // MARK: - SavedChartsService

    public func savedCharts() async throws -> [OpenAPI.SavedChart] {
        try await call { session in
            let page = try SavedChartsArea.list(
                session, page: PageParams.optional(limit: nil, offset: nil, maxLimit: 1000))
            return try page.data.decode(OpenAPIOperations.GetSavedCharts.Response.self).items
                .filter { !$0.name.hasPrefix("autochart:") }
        }
    }

    public func saveChart(id: SavedChartID?, draft: CustomChartDraft) async throws -> OpenAPI.SavedChart {
        try await call { session in
            let body = try APIBody.encode(draft)
            let result: HandlerResult
            if let id {
                let request = try NativeRequest.make(
                    OpenAPIOperations.UpdateSavedChart(id: id, body: OpenAPIOperations.UpdateSavedChart.Body()),
                    body: body)
                let input = try SavedChartsArea.updateInput(try RequestBody.parseJavaScript(request.body))
                let id = try SplitsArea.pathId(request)
                result = try Self.withMembershipError { try SavedChartsArea.update(session, id: id, input: input) }
            } else {
                let request = try NativeRequest.make(
                    OpenAPIOperations.CreateSavedChart(
                        body: OpenAPIOperations.CreateSavedChart.Body(name: draft.name)),
                    body: body)
                let input = try SavedChartsArea.createInput(try RequestBody.parseJavaScript(request.body))
                result = try Self.withMembershipError { try SavedChartsArea.create(session, input) }
            }
            return try result.data.decode(OpenAPI.SavedChart.self)
        }
    }

    public func deleteSavedChart(id: SavedChartID) async throws {
        try await call { session in
            _ = try SavedChartsArea.delete(session, id: try Self.savedChartId(id))
        }
    }

    public func customRecipientPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws
        -> CustomRecipientPivot
    {
        try await call { session in
            var items = Self.customPivotQuery(currency: currency, draft: draft)
            if !draft.allRecipients {
                items += draft.recipientIds.map { URLQueryItem(name: "recipient_ids", value: String($0.rawValue)) }
            }
            let request = try NativeRequest.make(OpenAPIOperations.GetRecipientPivot(), query: items)
            return try AggregationsArea.recipientPivot(session, request: request, caches: caches).data
                .decode(AggregationEnvelope<CustomRecipientPivot>.self).data
        }
    }

    public func customTagPivot(currency: CurrencyCode, draft: CustomChartDraft) async throws -> CustomTagPivot {
        try await call { session in
            var items = Self.customPivotQuery(currency: currency, draft: draft)
            items.append(URLQueryItem(name: "all", value: draft.allTags ? "true" : "false"))
            if !draft.allTags {
                items += draft.tagIds.map { URLQueryItem(name: "tag_ids", value: String($0.rawValue)) }
            }
            let request = try NativeRequest.make(OpenAPIOperations.GetTagPivot(), query: items)
            return try AggregationsArea.tagPivot(session, request: request, caches: caches).data
                .decode(AggregationEnvelope<CustomTagPivot>.self).data
        }
    }

    public func customChartRecipients() async throws -> [OpenAPI.Recipient] {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetRecipients(limit: 200, active: true))
            return try RecipientsArea.list(session, try RecipientsArea.listFilters(request)).data
                .decode(OpenAPIOperations.GetRecipients.Response.self).items
        }
    }

    public func customChartTags() async throws -> [OpenAPI.Tag] {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetTags(active: "true"))
            return try TagsArea.list(session, active: QueryInput.activeOrAll("true"), page: nil).data
                .decode(OpenAPIOperations.GetTags.Response.self).items
        }
    }

    // MARK: - StatisticsDigestService

    public func statisticsDigest() async throws -> StatisticsDigest {
        try await call { session in
            // The route's intentional graceful degradation: any failure answers the empty
            // digest, so the Statistics page stays usable.
            let digest = (try? InsightsArea.digest(session, caches: caches)) ?? InsightsArea.emptyDigest()
            return try digest.data.decode(StatisticsDigest.self)
        }
    }

    public func dismissStatisticsInsight(_ body: JSONValue) async throws {
        try await call { session in
            let input = try InsightsArea.dismissalInput(try RequestBody.parseJavaScript(try APIBody.encode(body)))
            _ = try InsightsArea.dismiss(session, body: input, caches: caches)
        }
    }

    // MARK: - The seam's helpers

    private static func customPivotQuery(currency: CurrencyCode, draft: CustomChartDraft) -> [URLQueryItem] {
        var result = [
            URLQueryItem(name: "currency", value: currency.rawValue),
            URLQueryItem(name: "bucket", value: draft.timeBucket.rawValue),
        ]
        if let start = draft.dateRangeStart { result.append(URLQueryItem(name: "start_date", value: start)) }
        if let end = draft.dateRangeEnd { result.append(URLQueryItem(name: "end_date", value: end)) }
        return result
    }

    private static func savedChartId(_ id: SavedChartID) throws -> Int {
        let request = try NativeRequest.make(OpenAPIOperations.DeleteSavedChart(id: id))
        return try SplitsArea.pathId(request)
    }

    /// The routes' `membershipError` catch: a foreign-key failure becomes its typed message.
    private static func withMembershipError(_ work: () throws -> HandlerResult) throws -> HandlerResult {
        do {
            return try work()
        } catch {
            throw SavedChartsArea.membershipError(error)
        }
    }
}

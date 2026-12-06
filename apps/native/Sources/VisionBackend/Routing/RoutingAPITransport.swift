public import Foundation
public import VisionNativeCore

/// The operations the Swift backend serves in-process (ADR-270 decision 2). Moving an
/// operation is one reviewed change: its id here and its handler in `InProcessBackend.live`.
/// Every other operation still goes to the Bun backend.
public enum PortedOperations {
    public static let ids: Set<String> = [
        "getTags", "createTag", "getSettings", "getSetting", "saveSetting", "saveSettings", "getExchangeRates",
        "refreshExchangeRates", "getAccountTotals", "getAccounts", "getBankBalances", "createAccount", "updateAccount", "deleteAccount",
        "setAccountStatementBalance", "previewAccountPortfolioLots", "closeAccount", "previewAccountMerge",
        "mergeAccounts", "setAccountOpeningBalance", "reconcileAccount",
        "getSplitsByTransaction", "createSplit", "createSplitBatch", "createBulkSplits",
        "getSplitsOwed", "getSplitOwedByRecipient", "exportSplitsOwedCsv", "paySplit",
        "getSplitPayments", "settleSplit", "settleAllSplitsForRecipient", "deleteSplit",
        "getCategoryTree", "createCategoryNode", "updateCategoryNode",
        "deleteCategoryNode", "mergeCategoryNode", "getCategories", "createCategory", "getRecipients", "getRecipient",
        "createRecipient", "updateRecipient", "deleteRecipient", "mergeRecipient", "unmergeRecipient",
        "getRecipientPatterns", "createRecipientPattern", "previewRecipientPattern", "updateRecipientPattern",
        "deleteRecipientPattern", "getTransactions", "getTransaction", "createTransaction",
        "updateTransaction", "deleteTransaction", "markTransfer", "bulkTagTransactions",
        "bulkUpdateTransactions", "bulkDeleteTransactions",
        "getTransactionAttachments", "downloadAttachment", "deleteAttachment", "uploadAttachment",
        "exportTransactionsCsv", "exportTransactionsJson", "bulkExportTransactions",
        "getPlannedTransactions", "getPlannedTotals", "getPlannedMatchSuggestions",
        "createPlannedTransaction", "updatePlannedTransaction",
        "executePlannedTransaction", "deletePlannedTransaction",
        "getCustomParsers", "createCustomParser", "updateCustomParser", "deleteCustomParser",
        "getImportBatches", "deleteImportBatch",
        "previewImportBatch", "overrideImportRow", "overrideImportRowCategory", "commitImportBatch",
        "uploadAttachment", "getSupportedAdapters", "getInfoBanks", "getRecurringPatterns",
        "getTransactionCount", "getDeductionCandidates", "getInsightsDigest", "dismissInsight", "getInsightsCount",
        "getPortfolioPerformanceByBroker", "getPortfolioSummary", "getPortfolioPerformance",
        "getNetWorth", "getNetWorthByAccount",
        "importCsv", "importCsvCustom", "importCsvStream", "importRecipients", "importCategories",
        "getInvestments", "getInvestmentSummary", "getInvestmentTransactions",
        "getBulkPortfolioTransactions", "listInvestmentProviders",
        "createInvestment", "updateInvestment", "deleteInvestment", "generateAnalysisProposal",
        "createInvestmentTransaction", "updatePortfolioTransaction", "deletePortfolioTransaction",
        "bulkRetagPortfolioTransactions", "refreshInvestmentPrices", "getInvestmentPriceHistory",
        "getPortfolioExposure", "upsertPortfolioExposureSources", "getPortfolioExposureClassifications",
        "savePortfolioExposureClassifications", "getInvestment",
        "getPortfolioParsers", "createPortfolioParser", "updatePortfolioParser", "deletePortfolioParser",
        "getPortfolioImportBatches", "getPortfolioImportBatch", "deletePortfolioImportBatch",
        "previewPortfolioImportBatch",
        "portfolioImportRowInvestmentOverride", "portfolioImportRowsInvestmentOverride",
        "previewPortfolioImportReconciliation", "commitReviewedPortfolioImports",
        "commitPortfolioImportBatch", "portfolioImportCsvCustom", "portfolioImportCsvStream",
        "probePortfolioImport", "generateNativeReportPDF",
        "getSavedCharts", "createSavedChart", "updateSavedChart", "deleteSavedChart",
        "computeRebalance", "computeCommitmentAwareCash",
        "getMonthlySummary", "getAverageVsCurrent", "getRecipientInsights", "getCategoryPivot",
        "getRecipientByYear", "getRecipientPivot", "getTagPivot", "getSankey",
        "getCashflowForecastMethods", "getCashflowForecastRolling", "getCashflowForecastAccuracy",
        "computeBelgianTax", "getBelgianTaxOverview", "getBelgianTaxDashboard",
        "getBelgianPortfolioTaxDashboard", "getAnalysisCatalog",
        "listSavedAnalyses", "getSavedAnalysis", "deleteSavedAnalysis", "listSavedAnalysisVersions",
        "createSavedAnalysis", "updateSavedAnalysis", "restoreSavedAnalysisVersion",
        "executeAnalysis", "cancelAnalysis", "drillAnalysis", "executeAnalysisPivot", "runSavedAnalysis",
        "evaluateAnalysisExtension", "previewAnalysisProposal", "applyAnalysisProposal",
        "listAnalysisMonitors", "createAnalysisMonitor", "patchAnalysisMonitor", "deleteAnalysisMonitor",
        "checkAnalysisMonitor", "listAnalysisMonitorObservations", "listAnalysisMonitorNotifications",
        "readAnalysisMonitorNotification",
        "getWatchlist", "addToWatchlist", "updateWatchlistItem", "deleteWatchlistItem",
        "marketSearch", "marketQuote", "marketChart", "marketNews",
        "researchListProviderKeys", "researchSetProviderKey", "researchClearProviderKey",
        "listResearchDossiers", "createResearchDossier", "getResearchDossier",
        "updateResearchDossier", "deleteResearchDossier", "listResearchDossierVersions",
        "restoreResearchDossier", "exportResearchDossiers", "exportResearchDossier",
        "researchSearch", "researchChart", "researchAnalyst", "researchNews", "researchScorecard",
        "researchMacroSearch", "researchMacroSeries", "researchPortfolioForecast",
        "researchListMappings", "researchResolveMappings", "researchSaveMappings",
        "researchDeleteMapping", "researchAuditMappings",
        "getAiConversations", "createAiConversation", "getAiConversation",
        "updateAiConversation", "deleteAiConversation",
        "getAiStatus", "getAiModels", "getAiModelFit", "warmAiModel", "releaseAiModel",
        "aiChatStream",
        "listAiResearchDocuments", "createAiResearchDocument", "deleteAiResearchDocument",
        "createAiInvestigation", "getAiInvestigation", "deleteAiInvestigation",
        "resumeAiInvestigation", "cancelAiInvestigation",
        "adminDatabaseStats", "adminDatabaseVacuum", "adminGetTableSchema", "adminGetTableRows",
        "adminMutateTableRows", "adminProvidersHealth", "adminProviderProbe",
        "adminMetricsRequests", "adminListEndpoints",
    ]
}

/// One request as a handler sees it: the matched operation, its decoded path parameters,
/// the query and the body.
public struct InProcessRequest: Sendable {
    // lint:allow raw-id an OpenAPI operationId, not an entity identifier
    public let operationId: String
    public let method: HTTPMethod
    public let pathParameters: [String: String]
    public let queryItems: [URLQueryItem]
    public let headers: [String: String]
    public let body: Data?

    /// The query value of `name` as the routes read it: Express's `req.query` holds an array for a
    /// repeated key, which `String()`, `parseInt` and `looseString` see comma-joined.
    public func query(_ name: String) -> String? {
        let values = queryItems.filter { $0.name == name }.map { $0.value ?? "" }
        return values.isEmpty ? nil : values.joined(separator: ",")
    }
}

/// `querystring.parse` of Node, Express 5's default query parser: pairs split on `&`, the first
/// `=` splits name from value, `+` is a space, and `%XX` escapes decode as UTF-8 bytes (invalid
/// sequences become U+FFFD and a malformed escape stays as written). Empty pairs (`&&`) are
/// skipped; at most 1,000 pairs are read.
enum NodeQueryString {
    static func parse(_ query: String) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        for pair in query.split(separator: "&", omittingEmptySubsequences: true).prefix(1000) {
            let name: Substring
            let value: Substring
            if let equals = pair.firstIndex(of: "=") {
                name = pair[..<equals]
                value = pair[pair.index(after: equals)...]
            } else {
                name = pair
                value = ""
            }
            items.append(URLQueryItem(name: unescape(name), value: unescape(value)))
        }
        return items
    }

    static func unescape(_ text: Substring) -> String {
        var bytes: [UInt8] = []
        let source = Array(text.utf8)
        var index = 0
        while index < source.count {
            let byte = source[index]
            if byte == UInt8(ascii: "+") {
                bytes.append(UInt8(ascii: " "))
            } else if byte == UInt8(ascii: "%"), index + 2 < source.count,
                let high = hexValue(source[index + 1]), let low = hexValue(source[index + 2])
            {
                bytes.append(high << 4 | low)
                index += 2
            } else {
                bytes.append(byte)
            }
            index += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}

/// The Swift handler of one ported operation: the request in, the same status and JSON
/// envelope the TypeScript route answers with out.
public typealias InProcessHandler = @Sendable (InProcessRequest) async throws -> APIResponse

/// The ported operations' handlers, matched by method and path template.
public struct InProcessBackend: Sendable {
    struct Route: Sendable {
        // lint:allow raw-id an OpenAPI operationId, not an entity identifier
        let operationId: String
        let method: HTTPMethod
        /// Template segments; `{name}` captures one path segment.
        let segments: [String]
        let handler: InProcessHandler
    }

    private(set) var routes: [Route] = []
    /// Whether the handlers can run: false while the app has no database file of its own (a
    /// debug build pointed at another backend), and every request then goes to the fallback.
    let isActive: @Sendable () async -> Bool

    public init(isActive: @escaping @Sendable () async -> Bool = { true }) {
        self.isActive = isActive
    }

    /// The handlers the app uses: one per id in `PortedOperations.ids`, in inventory order.
    public static func live(
        database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher()
    ) -> InProcessBackend {
        live(database: database, fetcher: fetcher, views: MaterializedViewRefresher(database: database))
    }

    static func live(
        database: BackendDatabase, fetcher: any ProviderFetching, views: MaterializedViewRefresher
    ) -> InProcessBackend {
        var backend = InProcessBackend(isActive: { await database.isConfigured })
        let caches = BackendResponseCaches()
        let followUps = LedgerFollowUps(database: database, views: views)
        TagsArea.register(&backend, database: database)
        SettingsArea.register(&backend, database: database)
        ExchangeRatesArea.register(&backend, database: database, fetcher: fetcher)
        AccountsArea.register(&backend, database: database, followUps: followUps)
        SplitsArea.register(&backend, database: database)
        CategoriesArea.register(&backend, database: database, views: views)
        RecipientsArea.register(&backend, database: database, views: views)
        TransactionsArea.register(&backend, database: database, followUps: followUps)
        PlannedArea.register(&backend, database: database)
        TransfersArea.register(&backend, database: database, followUps: followUps)
        TransactionBulkArea.register(&backend, database: database, followUps: followUps)
        AttachmentsArea.register(&backend, database: database)
        TransactionExportArea.register(&backend, database: database)
        ImportParsersArea.register(&backend, database: database)
        ImportBatchesArea.register(&backend, database: database, followUps: followUps)
        ImportReviewArea.register(&backend, database: database)
        ImportCommitArea.register(&backend, database: database, followUps: followUps)
        ImportUploadsArea.register(&backend, database: database, followUps: followUps)
        InfoArea.register(&backend, database: database, caches: caches)
        InfoFiguresArea.register(&backend, database: database, caches: caches)
        AggregationsArea.register(&backend, database: database, caches: caches)
        InvestmentsArea.register(&backend, database: database, caches: caches)
        let prices = PricesArea.gatedService(fetcher: fetcher, database: database)
        PortfolioTransactionsArea.register(
            &backend, database: database, quotes: QuoteRefresher(database: database, service: prices))
        PricesArea.register(&backend, database: database, service: prices)
        ExposureArea.register(&backend, database: database)
        ImportParsersArea.registerPortfolio(&backend, database: database)
        PortfolioImportBatchesArea.register(&backend, database: database, followUps: followUps)
        PortfolioImportOverridesArea.register(&backend, database: database)
        PortfolioImportReconciliationArea.register(&backend, database: database)
        PortfolioImportCommitArea.register(&backend, database: database)
        PortfolioImportUploadsArea.register(&backend, database: database)
        PortfolioImportProbeArea.register(&backend)
        ReportsArea.register(&backend, database: database)
        SavedChartsArea.register(&backend, database: database)
        CrossWorkspaceArea.register(&backend, database: database)
        InsightsArea.register(&backend, database: database, caches: caches)
        SankeyArea.register(&backend, database: database)
        BelgianTaxArea.register(&backend, database: database)
        ForecastRoutesArea.register(&backend, database: database, caches: caches)
        AnalysisCatalogArea.register(&backend, database: database)
        AnalysisExtensionsArea.register(&backend)
        SavedAnalysesArea.register(&backend, database: database)
        AnalysisExecutionArea.register(&backend, database: database)
        AnalysisProposals.register(&backend, database: database)
        AnalysisMonitors.register(&backend, database: database)
        WatchlistArea.register(&backend, database: database)
        MarketLookupArea.register(&backend, database: database, fetcher: fetcher)
        let providerKeyService = ResearchProviderKeyService(database: database)
        ResearchProviderKeysArea.register(&backend, service: providerKeyService)
        ResearchDossiersArea.register(&backend, database: database)
        let researchStack = ResearchStack(database: database, fetcher: fetcher, keys: providerKeyService)
        ResearchReadsArea.register(&backend, stack: researchStack)
        ResearchMacroArea.register(&backend, stack: researchStack)
        ResearchForecastArea.register(&backend, stack: researchStack)
        ResearchMappingsArea.register(&backend, stack: researchStack)
        let aiStack = AiChatStack(fetcher: fetcher as? any OllamaFetching ?? UnavailableOllamaFetcher())
        AiModelsArea.register(&backend, stack: aiStack)
        AnalysisProposals.registerGenerate(&backend, database: database, stack: aiStack)
        AiChatArea.register(
            &backend, database: database,
            service: AiChatService(database: database, stack: aiStack, research: researchStack))
        AiResearchDocumentsArea.register(&backend, database: database, stack: aiStack)
        AiInvestigationsArea.register(
            &backend,
            service: AiInvestigationService(database: database, stack: aiStack, research: researchStack))
        AdminDatabaseArea.register(
            &backend, database: database, state: AdminDatabaseArea.State(), followUps: followUps)
        let manifest = AdminRouteManifest()
        AdminMonitoringArea.register(
            &backend, database: database, fetcher: fetcher, keys: providerKeyService,
            manifest: manifest)
        // `buildRouteManifest`: scanned once, after every route is registered.
        manifest.set(backend.routes.map { ($0.method.rawValue, Self.expressPath($0.segments)) })
        return backend
    }

    public var operationIds: Set<String> { Set(routes.map(\.operationId)) }

    /// Serves `Operation` with `handler`, using the generated operation's method and template.
    public mutating func register<Operation: APIOperation>(
        _ operation: Operation.Type, _ handler: @escaping InProcessHandler
    ) {
        routes.append(
            Route(
                operationId: Operation.operationId, method: Operation.method,
                segments: Self.segments(Operation.pathTemplate), handler: handler))
    }

    static func segments(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
    }

    /// The Express spelling of a route template (`:param`), the way the TypeScript route
    /// manifest and the request metrics' route keys write their paths.
    static func expressPath(_ segments: [String]) -> String {
        "/" + segments.map { segment in
            segment.hasPrefix("{") && segment.hasSuffix("}")
                ? ":" + String(segment.dropFirst().dropLast()) : segment
        }.joined(separator: "/")
    }

    /// Literal paths the TypeScript backend serves beside a ported `{id}` route of the same
    /// method and depth. Express registers them first, so they win there; here they must not
    /// reach the ID handler (Astra report 1, finding 16) and go to the fallback, which in the
    /// app finds no backend (ADR-272). `RoutingTests` checks this list against `openapi.yaml`;
    /// drop an entry when its operation is ported.
    static let bunStaticPaths: Set<String> = [
        "GET /api/transactions/transfer-suggestions",
        "GET /api/recipients/clusters",
    ]

    /// The route and path parameters for a request, or nil when no ported operation matches.
    /// A literal segment beats a `{name}` capture, left to right, as Express's order of
    /// registration does for the TypeScript routes.
    func match(_ request: APIRequest) -> (Route, [String: String])? {
        guard let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false) else { return nil }
        let path = Self.segments(components.percentEncodedPath)
        let literalPath = "\(request.method.rawValue) /" + path.joined(separator: "/")
        if Self.bunStaticPaths.contains(literalPath) { return nil }
        var best: (route: Route, parameters: [String: String], literals: [Bool])?
        for route in routes where route.method == request.method && route.segments.count == path.count {
            var parameters: [String: String] = [:]
            var literals: [Bool] = []
            var matched = true
            for (template, segment) in zip(route.segments, path) {
                if template.hasPrefix("{"), template.hasSuffix("}") {
                    guard let value = segment.removingPercentEncoding, !value.isEmpty else {
                        matched = false
                        break
                    }
                    parameters[String(template.dropFirst().dropLast())] = value
                    literals.append(false)
                } else if template != segment {
                    matched = false
                    break
                } else {
                    literals.append(true)
                }
            }
            guard matched else { continue }
            if let current = best, !Self.isMoreSpecific(literals, than: current.literals) { continue }
            best = (route, parameters, literals)
        }
        return best.map { ($0.route, $0.parameters) }
    }

    /// The first segment where the two differ decides: a literal beats a capture.
    static func isMoreSpecific(_ candidate: [Bool], than current: [Bool]) -> Bool {
        for (a, b) in zip(candidate, current) where a != b { return a }
        return false
    }
}

/// The app's API transport: ported operations run in-process. The rest go to `fallback`:
/// `UnavailableAPITransport` in the app (ADR-272), or loopback HTTP for a debug build
/// pointed at another backend.
public struct RoutingAPITransport: APITransport, APIStreamTransport {
    private let backend: InProcessBackend
    private let fallback: any APITransport
    private let streamFallback: any APIStreamTransport

    public init(
        backend: InProcessBackend, fallback: any APITransport, streamFallback: any APIStreamTransport
    ) {
        self.backend = backend
        self.fallback = fallback
        self.streamFallback = streamFallback
    }

    public func send(_ request: APIRequest) async throws -> APIResponse {
        let startedMs = AdminRequestMetrics.nowMs()
        guard let (route, parameters) = backend.match(request), await backend.isActive() else {
            return try await fallback.send(request)
        }
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
        let items = NodeQueryString.parse(query)
        let response = try await route.handler(
            InProcessRequest(
                operationId: route.operationId, method: request.method, pathParameters: parameters,
                queryItems: items, headers: request.headers, body: request.body))
        // The request metrics middleware records what the HTTP plane served itself.
        AdminRequestMetrics.shared.record(
            routeKey: "\(route.method.rawValue) \(InProcessBackend.expressPath(route.segments))",
            status: response.status, startedMs: startedMs,
            finishedMs: AdminRequestMetrics.nowMs())
        return response
    }

    /// A ported event-stream operation answers its whole event text at once; the client's
    /// reader gets it fed in one chunk. Everything else streams from Bun.
    public func stream(_ request: APIRequest, receive: (Data) async throws -> Void) async throws -> APIResponse {
        guard let matched = backend.match(request), await backend.isActive() else {
            return try await streamFallback.stream(request, receive: receive)
        }
        _ = matched
        let response = try await send(request)
        if !response.body.isEmpty {
            try await receive(response.body)
        }
        return response
    }
}

public import Foundation
public import VisionNativeCore

/// The native portfolio service of ADR-275: the portfolio screens' `PortfolioService`,
/// `PortfolioEditingService` (with its classifications), `RebalanceService`,
/// `NetWorthService` and `PortfolioTaxService` served from the in-process investments,
/// transactions, exposure, cross-workspace, figures, market and settings areas, sharing
/// the routes' gated price fetchers and quote refresher — Swift values in and out,
/// `DomainError` failures, no envelope, no path, no status. The areas' route parsers
/// still read a request value the service builds from typed inputs (`InProcessRequest.make`, ADR-276),
/// until each gets its typed core.
public struct BackendPortfolioService: Sendable, PortfolioService, PortfolioEditingService,
    RebalanceService, NetWorthService, PortfolioTaxService {
    private let database: BackendDatabase
    private let caches: BackendResponseCaches
    private let prices: PricesService
    private let quotes: QuoteRefresher
    private let market: MarketLookupService

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, caches: dependencies.caches, fetcher: dependencies.fetcher)
    }

    init(database: BackendDatabase, caches: BackendResponseCaches, fetcher: any ProviderFetching) {
        self.database = database
        self.caches = caches
        self.prices = PricesArea.gatedService(fetcher: fetcher, database: database)
        self.quotes = QuoteRefresher(database: database, service: self.prices)
        self.market = MarketLookupService(fetcher: fetcher, database: database)
    }

    // MARK: - PortfolioService

    public func portfolioSummary(currency: CurrencyCode, includeArchived: Bool) async throws -> PortfolioSummaryData {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetPortfolioSummary(),
                query: Self.currencyItems(currency)
                    + (includeArchived ? [URLQueryItem(name: "active", value: "false")] : []))
            return try InfoFiguresArea.portfolioSummary(session, request: request, caches: caches).data
                .decode(PortfolioSummaryData.self)
        }
    }

    public func portfolioInvestments(limit: Int, offset: Int) async throws -> PortfolioPage<PortfolioInvestment> {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetInvestments(),
                query: [
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "offset", value: String(offset)),
                    // `false` means all rows; inactive holdings are selected from their explicit flag.
                    URLQueryItem(name: "active", value: "false"),
                ])
            return try InvestmentsArea.list(session, try InvestmentsArea.listQuery(request), caches: caches).data
                .decode(PortfolioPage<PortfolioInvestment>.self)
        }
    }

    public func portfolioTransactions(id: InvestmentID, limit: Int, offset: Int) async throws -> PortfolioPage<
        PortfolioTransaction
    > {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetInvestmentTransactions(id: id),
                query: [
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "offset", value: String(offset)),
                ])
            return try InvestmentsArea.transactions(
                session, try InvestmentsArea.transactionsQuery(request, try InvestmentsArea.pathId(request))
            ).data.decode(PortfolioPage<PortfolioTransaction>.self)
        }
    }

    public func portfolioAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("all"), page: nil)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    public func portfolioPerformance(currency: CurrencyCode, period: PortfolioPeriod) async throws
        -> PortfolioPerformanceData
    {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetPortfolioPerformance(),
                query: Self.currencyItems(currency) + [URLQueryItem(name: "period", value: period.rawValue)])
            return try InfoFiguresArea.performance(session, request: request, caches: caches).data
                .decode(PortfolioPerformanceData.self)
        }
    }

    public func portfolioBrokerPerformance(currency: CurrencyCode) async throws -> PortfolioBrokerPerformance {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetPortfolioPerformanceByBroker(), query: Self.currencyItems(currency))
            return try InfoArea.brokerPerformance(session, request: request).data
                .decode(PortfolioBrokerPerformance.self)
        }
    }

    public func portfolioExposure(currency: CurrencyCode) async throws -> PortfolioExposureData {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetPortfolioExposure(), query: Self.currencyItems(currency))
            let target = try ExposureArea.currencyQuery(request)
            let summary = try PortfolioSummaryService.summary(session, target: target)
            let stored = try ExposureArea.sources(session)
            return try HandlerResult(data: .object(try ExposureArea.aggregate(summary, stored))).data
                .decode(PortfolioExposureData.self)
        }
    }

    public func portfolioQuotes(symbols: [String]) async throws -> [PortfolioQuote] {
        guard !symbols.isEmpty else { return [] }
        let joined = symbols.joined(separator: ",")
        let request = try InProcessRequest.make(
            OpenAPIOperations.MarketQuote(symbols: joined),
            query: [
                URLQueryItem(name: "symbols", value: joined),
                URLQueryItem(name: "detail", value: MarketLookupArea.basicDetail),
            ])
        let basic = try MarketLookupArea.text(request, "detail").map { JavaScriptWhitespace.trim($0) }
            == MarketLookupArea.basicDetail
        let list = try MarketLookupArea.symbolList(request, "symbols")?
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { JavaScriptWhitespace.trim(String($0)) }
            .filter { !$0.isEmpty } ?? []
        let quotes = await market.getQuotes(list, basic: basic)
        return try JSONValue.object(quotes).decode(PortfolioPage<PortfolioQuote>.self).items
    }

    public func portfolioNews(symbols: [String]) async throws -> [PortfolioNewsArticle] {
        var query = [URLQueryItem(name: "count", value: "12")]
        if !symbols.isEmpty { query.append(URLQueryItem(name: "symbols", value: symbols.joined(separator: ","))) }
        let request = try InProcessRequest.make(OpenAPIOperations.MarketNews(), query: query)
        let news = await market.getNews(
            try MarketLookupArea.symbolList(request, "symbols") ?? "",
            count: try MarketLookupArea.text(request, "count"))
        return try JSONValue.object(news).decode(PortfolioPage<PortfolioNewsArticle>.self).items
    }

    public func portfolioRefreshPrices() async throws -> PortfolioPriceRefresh {
        try await PricesArea.refresh(database: database, service: prices).data
            .decode(PortfolioPriceRefresh.self)
    }

    public func portfolioWidgetSetting() async throws -> OpenAPI.Setting {
        try await readTaxWidgets(key: "widget_visibility")
    }

    public func savePortfolioWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await saveSettingValue(key: "widget_visibility", value: value, expected: expected)
    }

    // MARK: - PortfolioEditingService

    public func portfolioCreateInvestment(_ payload: PortfolioEditingPayload) async throws -> PortfolioInvestment {
        try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.CreateInvestment.self, path: "/api/investments", payload: payload)
            let body = try InvestmentWrites.parseBody(try RequestBody.parseJavaScript(request.body))
            guard case .object(let fields)? = body else {
                throw UnhandledJSError("Cannot destructure property 'name' of 'body' as it is undefined.")
            }
            guard InvestmentWrites.isTruthy(fields["name"]), InvestmentWrites.isTruthy(fields["asset_class"]) else {
                throw BackendHTTPError.validation("name and asset_class are required")
            }
            try InvestmentWrites.validateProviderUrls(fields)
            return try InvestmentWrites.create(session, fields).data.decode(PortfolioInvestment.self)
        }
    }

    public func portfolioUpdateInvestment(id: InvestmentID, payload: PortfolioEditingPayload) async throws
        -> PortfolioInvestment
    {
        try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.UpdateInvestment.self, path: "/api/investments/\(id.rawValue)", payload: payload)
            let id = try InvestmentsArea.pathId(request)
            let body = try InvestmentWrites.parseBody(try RequestBody.parseJavaScript(request.body))
            guard case .object(let fields)? = body else {
                throw UnhandledJSError(
                    "Cannot read properties of undefined (reading 'price_provider_url')")
            }
            try InvestmentWrites.validateProviderUrls(fields)
            return try InvestmentWrites.update(session, id, fields).data.decode(PortfolioInvestment.self)
        }
    }

    public func portfolioDeleteInvestment(id: InvestmentID) async throws {
        try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.DeleteInvestment.self, path: "/api/investments/\(id.rawValue)")
            let removed = try session.write(
                "DELETE FROM investments WHERE id = ?", [InvestmentWrites.idValue(try InvestmentsArea.pathId(request))])
            guard removed > 0 else { throw BackendHTTPError.notFound("Investment not found") }
        }
    }

    public func portfolioCreateTransaction(investmentId: InvestmentID, payload: PortfolioEditingPayload) async throws
        -> PortfolioTransaction
    {
        let result: PortfolioTransaction = try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.CreateInvestmentTransaction.self,
                path: "/api/investments/\(investmentId.rawValue)/transactions", payload: payload)
            let id = try InvestmentsArea.pathId(request)
            return try PortfolioTransactionsArea.create(
                session, Int(id.rawValue), try RequestBody.parseJavaScript(request.body)
            ).data.decode(PortfolioTransaction.self)
        }
        quotes.schedule(investment: Int(investmentId.rawValue))
        return result
    }

    public func portfolioUpdateTransaction(id: PortfolioTransactionID, payload: PortfolioEditingPayload) async throws
        -> PortfolioTransaction
    {
        let result: PortfolioTransaction = try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.UpdatePortfolioTransaction.self,
                path: "/api/investments/transactions/\(id.rawValue)", payload: payload)
            let row = try PortfolioTransactionsArea.updatedRow(
                session, try PortfolioTransactionsArea.txnPathId(request),
                try RequestBody.parseJavaScript(request.body))
            return try JSONValue.object(row.json).decode(PortfolioTransaction.self)
        }
        quotes.schedule(investment: result.investmentId.rawValue)
        return result
    }

    public func portfolioDeleteTransaction(id: PortfolioTransactionID) async throws {
        let investment = try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.DeletePortfolioTransaction.self,
                path: "/api/investments/transactions/\(id.rawValue)")
            return try PortfolioTransactionsArea.removeRow(
                session, try PortfolioTransactionsArea.txnPathId(request))
        }
        quotes.schedule(investment: investment)
    }

    public func portfolioPriceProviders() async throws -> [PortfolioPriceProvider] {
        try HandlerResult(
            data: .object([
                "providers": .array(Self.priceProviders.map { provider in
                    .object([
                        "key": .string(provider.key), "name": .string(provider.name),
                        "description": .string(provider.description),
                    ])
                })
            ])
        ).data.decode(PortfolioProviders.self).providers
    }

    public func portfolioEditingTransactions(investmentIds: [InvestmentID]) async throws -> [PortfolioTransaction] {
        guard !investmentIds.isEmpty else { return [] }
        do {
            return try await call { session in
                let request = try Self.editingRequest(
                    OpenAPIOperations.GetBulkPortfolioTransactions.self,
                    path: "/api/investments/transactions",
                    query: [
                        URLQueryItem(
                            name: "investment_ids",
                            value: investmentIds.map { String($0.rawValue) }.joined(separator: ",")),
                        URLQueryItem(name: "per_investment_limit", value: "1000"),
                    ])
                return try InvestmentsArea.bulk(session, try InvestmentsArea.bulkQuery(request), caches: caches).data
                    .decode(PortfolioPage<PortfolioTransaction>.self).items
            }
        } catch {
            try Task.checkCancellation()
            return try await withThrowingTaskGroup(of: [PortfolioTransaction].self) { group in
                for id in investmentIds {
                    group.addTask {
                        try await self.call { session in
                            let request = try Self.editingRequest(
                                OpenAPIOperations.GetInvestmentTransactions.self,
                                path: "/api/investments/\(id.rawValue)/transactions",
                                query: [URLQueryItem(name: "limit", value: "1000")])
                            return try InvestmentsArea.transactions(
                                session,
                                try InvestmentsArea.transactionsQuery(request, try InvestmentsArea.pathId(request))
                            ).data.decode(PortfolioPage<PortfolioTransaction>.self).items
                        }
                    }
                }
                var rows: [PortfolioTransaction] = []
                for try await values in group { rows.append(contentsOf: values) }
                return rows
            }
        }
    }

    public func portfolioEditingAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("true"), page: nil)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    public func portfolioRetagLots(_ payload: PortfolioEditingPayload) async throws
        -> OpenAPI.PortfolioBrokerRetagReceipt
    {
        try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.BulkRetagPortfolioTransactions.self,
                path: "/api/investments/transactions/broker", payload: payload)
            return try PortfolioTransactionsArea.retag(
                session, try RequestBody.parseJavaScript(request.body)
            ).data.decode(OpenAPI.PortfolioBrokerRetagReceipt.self)
        }
    }

    public func portfolioImportExposure(_ data: Data) async throws -> Int {
        let result = try await call { session in
            let request = try Self.editingRequest(
                OpenAPIOperations.UpsertPortfolioExposureSources.self,
                path: "/api/investments/exposure/sources", body: data)
            let bundle = try ExposureArea.bundleBody(try RequestBody.parseJavaScript(request.body))
            return try ExposureArea.upsert(session, bundle)
        }
        // Imports skip classifications set by hand and report them (ADR-267).
        return result.data["keptManualInvestmentIds"]?.arrayValue?.count ?? 0
    }

    // MARK: - PortfolioClassificationService

    public func portfolioClassifications() async throws -> OpenAPI.PortfolioExposureClassifications {
        try await call { session in
            try HandlerResult(data: .object(try ExposureArea.classifications(session))).data
                .decode(OpenAPI.PortfolioExposureClassifications.self)
        }
    }

    public func portfolioSaveClassifications(_ changes: PortfolioClassificationChanges) async throws
        -> OpenAPI.PortfolioExposureClassifications
    {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.SavePortfolioExposureClassifications(body: changes.body))
            let parsed = try ExposureArea.changesBody(try RequestBody.parseJavaScript(request.body))
            return try ExposureArea.save(session, parsed).data
                .decode(OpenAPI.PortfolioExposureClassifications.self)
        }
    }

    // MARK: - RebalanceService

    public func rebalance(_ request: RebalanceRequest) async throws -> RebalanceResult {
        let result: RebalanceResult = try await call { session in
            let body = try CrossWorkspaceArea.rebalanceBody(
                try RequestBody.parseJavaScript(try APIBody.encode(request)) ?? JSValue.object(JSObject()))
            return try CrossWorkspaceArea.rebalance(session, body).data.decode(RebalanceResult.self)
        }
        guard result.currency == request.currency,
            result.cashAccounts.allSatisfy({ $0.id.rawValue > 0 && $0.balanceCurrency == result.currency })
        else {
            throw DomainError.internal(
                "rebalance values or converted cash accounts do not match the requested currency")
        }
        return result
    }

    public func rebalanceCash(currency: CurrencyCode, reserveFloor: Decimal) async throws -> RebalanceCashProjection {
        let body = RebalanceCashBody(currency: currency, reserveFloor: reserveFloor)
        let result: RebalanceCashProjection = try await call { session in
            let input = try CrossWorkspaceArea.commitmentAwareCashBody(
                try RequestBody.parseJavaScript(try APIBody.encode(body)) ?? JSValue.object(JSObject()))
            return try CrossWorkspaceArea.commitmentAwareCash(session, input).data
                .decode(RebalanceCashProjection.self)
        }
        guard result.currency == currency, result.horizonDays > 0,
            result.occurrenceCount >= 0, result.candidateCashCap >= 0, result.reserveFloor == reserveFloor
        else {
            throw DomainError.internal("invalid currency, reserve floor, cap or horizon")
        }
        return result
    }

    public func rebalancePlans() async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.get(session, key: SettingKey.rebalancePlans.rawValue).envelopeValue
                .decode(OpenAPI.Setting.self)
        }
    }

    public func saveRebalancePlans(_ plans: [RebalancePlan], expected: JSONValue) async throws -> OpenAPI.Setting {
        let value = try JSONValue.parse(try APIBody.encode(plans))
        return try await saveSettingValue(key: SettingKey.rebalancePlans.rawValue, value: value, expected: expected)
    }

    public func ratesToEur() async throws -> [CurrencyCode: Decimal] {
        let listed = try await call { session in try ExchangeRatesArea.list(session) }
        let rates = try JSONDecoder().decode(OpenAPI.ExchangeRates.self, from: Data(listed.body.jsonText.utf8))
        var result: [CurrencyCode: Decimal] = [.eur: 1]
        for rate in rates.rates where rate.rateToEur > 0 { result[rate.currency] = rate.rateToEur }
        return result
    }

    // MARK: - NetWorthService

    public func netWorth(currency: CurrencyCode, limit: Int?, offset: Int?) async throws -> OpenAPI.NetWorthResponse {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetNetWorth(currency: currency, limit: limit, offset: offset))
            return try InfoFiguresArea.netWorth(session, request: request).data
                .decode(OpenAPI.NetWorthResponse.self)
        }
    }

    public func netWorthByAccount(currency: CurrencyCode) async throws -> OpenAPI.NetWorthByAccountResponse {
        try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.GetNetWorthByAccount(currency: currency))
            return try InfoFiguresArea.netWorthByAccount(session, request: request).data
                .decode(OpenAPI.NetWorthByAccountResponse.self)
        }
    }

    public func netWorthPrices() async throws -> [NetWorthInvestmentPrice] {
        var rows: [NetWorthInvestmentPrice] = []
        var offset = 0
        while true {
            let current = offset
            let page = try await call { session in
                let request = try InProcessRequest.make(
                    OpenAPIOperations.GetInvestments(),
                    query: [
                        URLQueryItem(name: "active", value: "true"),
                        URLQueryItem(name: "limit", value: "1000"),
                        URLQueryItem(name: "offset", value: String(current)),
                    ])
                return try InvestmentsArea.list(session, try InvestmentsArea.listQuery(request)).data
                    .decode(NetWorthPricePage.self)
            }
            guard page.offset == offset, page.total >= offset + page.items.count, page.limit > 0,
                !page.items.isEmpty || offset >= page.total
            else {
                throw DomainError.internal("Incomplete investment price history")
            }
            rows += page.items
            offset += page.items.count
            if offset >= page.total { return rows }
        }
    }

    public func refreshNetWorthPrices() async throws -> PortfolioPriceRefresh {
        try await PricesArea.refresh(database: database, service: prices).data
            .decode(PortfolioPriceRefresh.self)
    }

    // MARK: - PortfolioTaxService

    public func portfolioTaxDashboard(year: Int, currency: CurrencyCode) async throws
        -> VisionNativeCore.PortfolioTaxDashboard
    {
        let result: VisionNativeCore.PortfolioTaxDashboard = try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetBelgianPortfolioTaxDashboard(),
                query: [
                    URLQueryItem(name: "year", value: String(year)),
                    URLQueryItem(name: "currency", value: currency.rawValue),
                ])
            let (year, currency) = try BelgianTaxArea.portfolioOptions(request)
            return try BelgianTaxArea.portfolioTaxDashboard(session, year: year, currency: currency)
                .decode(VisionNativeCore.PortfolioTaxDashboard.self)
        }
        try result.validate(year: year, currency: currency)
        return result
    }

    public func savePortfolioTaxSettings(_ patch: PortfolioTaxSettingsPatch) async throws {
        let saved = try await bulkSaveSettings(try APIBody.encode(patch))
        guard saved == patch.settings.count else {
            throw DomainError.internal("the settings save lost some of its records")
        }
    }

    public func portfolioTaxWidgetSetting() async throws -> OpenAPI.Setting {
        try await readTaxWidgets(key: PortfolioTaxWidgetsModel.settingsKey.rawValue)
    }

    public func savePortfolioTaxWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await saveSettingValue(key: PortfolioTaxWidgetsModel.settingsKey.rawValue, value: value, expected: expected)
    }

    // MARK: - The seam's helpers

    private static func currencyItems(_ code: CurrencyCode) -> [URLQueryItem] {
        [URLQueryItem(name: "currency", value: code.rawValue)]
    }

    private static func items(of page: HandlerResult) throws -> JSONValue {
        guard let items = page.data.objectValue?["items"] else {
            throw DomainError.internal("the accounts page lost its shape")
        }
        return items
    }

    /// `GET /api/settings/:key`, as the widget and plan readers see it.
    private func readTaxWidgets(key: String) async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.get(session, key: key).envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    /// `PUT /api/settings/:key` with its concurrency baseline.
    private func saveSettingValue(key: String, value: JSONValue, expected: JSONValue) async throws
        -> OpenAPI.Setting
    {
        try await call { session in
            try SettingsArea.checkWriteKey(key)
            let request = try InProcessRequest.make(
                OpenAPIOperations.SaveSetting(
                    key: SettingKey(rawValue: key) ?? .widgetVisibility,
                    body: OpenAPIOperations.SaveSetting.Body(
                        value: value, expected: try OpenAPI.SettingBaseline(json: expected))))
            let (value, baseline) = try SettingsArea.putBody(try RequestBody.parseJavaScript(request.body))
            let validated = try SettingsArea.validate(key: key, value: value)
            return try SettingsArea.replace(session, key: key, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    /// `POST /api/settings`: the bulk save, answering how many records went in.
    private func bulkSaveSettings(_ body: Data) async throws -> Int {
        try await call { session in
            let request = try InProcessRequest.make(
                // lint:allow raw-id an OpenAPI operationId, not an entity identifier
                operationId: "saveSettings", method: .post, template: "/api/settings", path: "/api/settings",
                body: body)
            let (settings, expected) = try SettingsArea.bulkBody(try RequestBody.parseJavaScript(request.body))
            var validated = JSObject()
            for (key, value) in settings.entries {
                validated[key] = try SettingsArea.validate(key: key, value: value)
            }
            try SettingsArea.replaceMany(session, validated, expected: expected)
            return validated.entries.count
        }
    }

    /// The price providers the route lists, as the editing sheet reads them.
    private static let priceProviders: [(key: String, name: String, description: String)] = [
        ("manual", "Manual", "Set price manually"),
        ("binance", "Binance", "Free crypto prices (use symbol, e.g. \"BTCUSDT\", \"ETHUSDT\", \"BNBEUR\")"),
        ("yahoo", "Yahoo Finance", "Stocks, ETFs & metals (use ticker, e.g. \"AAPL\", \"VWCE.DE\", \"GC=F\")"),
        ("custom", "Custom JSON", "Any JSON endpoint with a configurable price path"),
        ("kinesis", "Kinesis", "Precious metals & commodities (use symbol, e.g. \"KAU_USD\", \"XAU_USD\", \"XAG_USD\")"),
    ]

    /// A hand-built portfolio request: the editing payloads travel as their operation's
    /// own body, on the operation's path.
    private static func editingRequest<Operation: APIOperation>(
        _ operation: Operation.Type, path: String, payload: PortfolioEditingPayload? = nil,
        body: Data? = nil, query: [URLQueryItem] = []
    ) throws -> InProcessRequest {
        let encoded = try body ?? payload.map { try APIBody.encode($0) }
        return try InProcessRequest.make(
            operationId: Operation.operationId, method: Operation.method, template: Operation.pathTemplate,
            path: path, query: query, body: encoded,
            headers: encoded == nil ? [:] : ["Content-Type": "application/json"])
    }

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}

private struct PortfolioProviders: Decodable, Sendable {
    let providers: [PortfolioPriceProvider]
}

private struct NetWorthPricePage: Decodable, Sendable {
    let items: [NetWorthInvestmentPrice]
    let total: Int
    let limit: Int
    let offset: Int
}

/// The rebalance cash projection's body, as the route's schema reads it.
private struct RebalanceCashBody: Encodable {
    let currency: CurrencyCode
    let reserveFloor: Decimal

    enum CodingKeys: String, CodingKey {
        case currency
        case reserveFloor = "reserveFloor"
    }
}

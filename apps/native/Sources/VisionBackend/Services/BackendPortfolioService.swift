public import Foundation
public import VisionNativeCore

/// The native portfolio service of ADR-275: the portfolio screens' `PortfolioService`,
/// `PortfolioEditingService` (with its classifications), `RebalanceService`,
/// `NetWorthService` and `PortfolioTaxService` served from the in-process investments,
/// transactions, exposure, cross-workspace, figures, market and settings areas, sharing
/// the routes' gated price fetchers and quote refresher — Swift values in and out,
/// `DomainError` failures, no envelope, no path, no status. The reads take their typed
/// options directly and the dynamic bodies cross as values (ADR-276); the wire parses stay
/// on the parity envelope.
public struct BackendPortfolioService: Sendable, PortfolioService, PortfolioEditingService,
    RebalanceService, NetWorthService, PortfolioTaxService {
    let scope: ServiceScope
    private let caches: BackendResponseCaches
    private let prices: PricesService
    private let quotes: QuoteRefresher
    private let market: MarketLookupService

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        caches = dependencies.caches
        prices = dependencies.prices
        quotes = dependencies.quotes
        market = dependencies.market
    }

    // MARK: - PortfolioService

    public func portfolioSummary(currency: CurrencyCode, includeArchived: Bool) async throws -> PortfolioSummaryData {
        try await read { session in
            try InfoFiguresArea.portfolioSummary(session, target: currency.rawValue, all: includeArchived, caches: caches)
                .data.decode(PortfolioSummaryData.self)
        }
    }

    public func portfolioInvestments(limit: Int, offset: Int) async throws -> PortfolioPage<PortfolioInvestment> {
        try await call { session in
            let options = InvestmentsArea.ListOptions(
                limit: IntegralDouble.clamped(String(limit), min: 1, max: 1000, fallback: 200),
                offset: IntegralDouble.clamped(String(offset), min: 0, fallback: 0),
                assetClass: nil,
                // `false` means all rows; inactive holdings are selected from their explicit flag.
                active: false)
            return try InvestmentsArea.list(session, options, caches: caches).data
                .decode(PortfolioPage<PortfolioInvestment>.self)
        }
    }

    public func portfolioTransactions(id: InvestmentID, limit: Int, offset: Int) async throws -> PortfolioPage<
        PortfolioTransaction
    > {
        try await call { session in
            let options = InvestmentsArea.TransactionsOptions(
                investmentId: id,
                type: nil,
                limit: IntegralDouble.clamped(String(limit), min: 1, max: 1000, fallback: 200),
                offset: IntegralDouble.clamped(String(offset), min: 0, fallback: 0))
            return try InvestmentsArea.transactions(session, options).data
                .decode(PortfolioPage<PortfolioTransaction>.self)
        }
    }

    public func portfolioOpenLots(id: InvestmentID) async throws -> [PortfolioOpenLot]? {
        try await call { session -> [PortfolioOpenLot]? in
            let today = session.today()
            var events = try PortfolioSummaryService.mathRows(session, activeOnly: false, investment: id)
                .filter { $0.date <= today }.map(PortfolioSummaryService.txn)
            // The portfolio summary pools partially assigned positions. Do not assign their
            // remaining units to a broker or invent an allocation for unresolved transfers.
            if !PortfolioCore.areLotsFullyAssigned(events) {
                guard !events.contains(where: { PortfolioCustody.custodyEventTypes.contains($0.type) }) else { return nil }
                for index in events.indices { events[index].accountId = nil }
            }
            let replay = try PortfolioCustody.projectAssetTransferPartitions(
                events, method: PortfolioSummaryService.costBasisMethod(session), includeOpenLots: true)
            var remaining: [PortfolioOpenLot] = []
            for entry in replay.openLots {
                guard let units = Decimal(string: entry.lot.units.description, locale: Locale(identifier: "en_US_POSIX"))
                else { return nil }
                let account: AccountID?
                if let key = entry.account {
                    guard let number = Int(exactly: key) else { return nil }
                    account = AccountID(number)
                } else {
                    account = nil
                }
                remaining.append(PortfolioOpenLot(accountId: account, acquiredDate: entry.lot.acquiredDate, units: units))
            }
            return remaining
        }
    }

    public func portfolioAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("all"), page: nil, caches: caches)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    public func portfolioPerformance(currency: CurrencyCode, period: PortfolioPeriod) async throws
        -> PortfolioPerformanceData
    {
        try await read { session in
            try InfoFiguresArea.performance(session, target: currency.rawValue, period: period.rawValue, caches: caches)
                .data.decode(PortfolioPerformanceData.self)
        }
    }

    public func portfolioBrokerPerformance(currency: CurrencyCode) async throws -> PortfolioBrokerPerformance {
        try await read { session in
            try InfoArea.brokerPerformance(session, target: currency.rawValue, from: nil, to: nil).data
                .decode(PortfolioBrokerPerformance.self)
        }
    }

    public func portfolioExposure(currency: CurrencyCode) async throws -> PortfolioExposureData {
        try await read { session in
            let summary = try PortfolioSummaryService.summary(session, target: currency.rawValue)
            let stored = try ExposureArea.sources(session)
            return try HandlerResult(data: .object(try ExposureArea.aggregate(summary, stored))).data
                .decode(PortfolioExposureData.self)
        }
    }

    public func portfolioQuotes(symbols: [String]) async throws -> [PortfolioQuote] {
        try await perform {
            guard !symbols.isEmpty else { return [] }
            let joined = symbols.joined(separator: ",")
            let list = joined
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { TextWhitespace.trim(String($0)) }
                .filter { !$0.isEmpty }
            let quotes = await market.getQuotes(list, basic: true)
            return try JSONValue.object(quotes).decode(PortfolioPage<PortfolioQuote>.self).items
        }
    }

    public func portfolioNews(symbols: [String]) async throws -> [PortfolioNewsArticle] {
        try await perform {
            let news = await market.getNews(symbols.joined(separator: ","), count: "12")
            return try JSONValue.object(news).decode(PortfolioPage<PortfolioNewsArticle>.self).items
        }
    }

    public func portfolioRefreshPrices() async throws -> PortfolioPriceRefresh {
        try await perform {
            try await PricesArea.refresh(database: database, service: prices).data
                .decode(PortfolioPriceRefresh.self)
        }
    }

    public func portfolioWidgetSetting() async throws -> OpenAPI.Setting {
        try await perform {
            try await readTaxWidgets(key: "widget_visibility")
        }
    }

    public func savePortfolioWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await perform {
            try await saveSettingValue(key: "widget_visibility", value: value, expected: expected)
        }
    }

    // MARK: - PortfolioEditingService

    public func portfolioCreateInvestment(
        _ payload: PortfolioEditingPayload, firstPurchase: PortfolioEditingPayload?
    ) async throws -> PortfolioInvestment {
        defer { quotes.snapshots.schedule() }
        let created: PortfolioInvestment = try await call { session in
            let body = try InvestmentWrites.parseBody(WireValue(try JSONValue(encoding: payload)))
            guard case .object(let fields)? = body else {
                throw UnhandledJSError("Cannot destructure property 'name' of 'body' as it is undefined.")
            }
            guard InvestmentWrites.isTruthy(fields["name"]), InvestmentWrites.isTruthy(fields["asset_class"]) else {
                throw BackendHTTPError.validation("name and asset_class are required")
            }
            try InvestmentWrites.validateProviderUrls(fields)
            return try session.transaction {
                let created = try InvestmentWrites.create(session, fields).data.decode(PortfolioInvestment.self)
                if let firstPurchase {
                    _ = try PortfolioTransactionsArea.create(
                        session, created.id.rawValue, WireValue(try JSONValue(encoding: firstPurchase)))
                }
                return created
            }
        }
        if firstPurchase != nil { quotes.schedule(investment: created.id.rawValue) }
        return created
    }

    public func portfolioUpdateInvestment(id: InvestmentID, payload: PortfolioEditingPayload) async throws
        -> PortfolioInvestment
    {
        defer { quotes.snapshots.schedule() }
        let (result, isRepriced) = try await call { session in
            let body = try InvestmentWrites.parseBody(WireValue(try JSONValue(encoding: payload)))
            guard case .object(let fields)? = body else {
                throw UnhandledJSError(
                    "Cannot read properties of undefined (reading 'price_provider_url')")
            }
            try InvestmentWrites.validateProviderUrls(fields)
            func source() throws -> String? {
                guard let stored = try PricesArea.investment(session, id), let source = PricesArea.closeSource(stored)
                else { return nil }
                return "\(QuoteCurrency.own(stored)) \(source)"
            }
            let before = try source()
            let updated = try InvestmentWrites.update(session, id, fields).data.decode(PortfolioInvestment.self)
            let after = try source()
            return (updated, after != nil && after != before)
        }
        // The closes of the new source or in the new currency, in place of the old ones.
        if isRepriced { quotes.schedule(investment: id.rawValue) }
        return result
    }

    public func portfolioDeleteInvestment(id: InvestmentID) async throws {
        defer { quotes.snapshots.schedule() }
        try await call { session in
            try InvestmentWrites.remove(session, id)
        }
    }

    public func portfolioCreateTransaction(investmentId: InvestmentID, payload: PortfolioEditingPayload) async throws
        -> PortfolioTransaction
    {
        let result: PortfolioTransaction = try await call { session in
            try PortfolioTransactionsArea.create(
                session, investmentId.rawValue, WireValue(try JSONValue(encoding: payload))
            ).data.decode(PortfolioTransaction.self)
        }
        quotes.schedule(investment: Int(investmentId.rawValue))
        return result
    }

    public func portfolioUpdateTransaction(id: PortfolioTransactionID, payload: PortfolioEditingPayload) async throws
        -> PortfolioTransaction
    {
        let result: PortfolioTransaction = try await call { session in
            let row = try PortfolioTransactionsArea.updatedRow(
                session, id.rawValue, WireValue(try JSONValue(encoding: payload)))
            return try JSONValue.object(row.json).decode(PortfolioTransaction.self)
        }
        quotes.schedule(investment: result.investmentId.rawValue)
        return result
    }

    public func portfolioDeleteTransaction(id: PortfolioTransactionID) async throws {
        let investment = try await call { session in
            try PortfolioTransactionsArea.removeRow(session, id.rawValue)
        }
        quotes.schedule(investment: investment)
    }

    public func portfolioPriceProviders() async throws -> [PortfolioPriceProvider] {
        try await perform {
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
    }

    public func portfolioEditingTransactions(investmentIds: [InvestmentID]) async throws -> [PortfolioTransaction] {
        guard !investmentIds.isEmpty else { return [] }
        do {
            return try await call { session in
                var distinct: [InvestmentID] = []
                for id in investmentIds where !distinct.contains(id) { distinct.append(id) }
                let options = InvestmentsArea.BulkOptions(
                    investmentIds: distinct, type: nil, perInvestmentLimit: 1000, limit: nil, offset: 0)
                return try InvestmentsArea.bulk(session, options, caches: caches).data
                    .decode(PortfolioPage<PortfolioTransaction>.self).items
            }
        } catch {
            try Task.checkCancellation()
            return try await withThrowingTaskGroup(of: [PortfolioTransaction].self) { group in
                for id in investmentIds {
                    group.addTask {
                        try await self.call { session in
                            let options = InvestmentsArea.TransactionsOptions(
                                investmentId: id, type: nil,
                                limit: IntegralDouble.clamped("1000", min: 1, max: 1000, fallback: 200),
                                offset: IntegralDouble(value: 0))
                            return try InvestmentsArea.transactions(session, options).data
                                .decode(PortfolioPage<PortfolioTransaction>.self).items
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
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("true"), page: nil, caches: caches)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    public func portfolioRetagLots(_ payload: PortfolioEditingPayload) async throws
        -> OpenAPI.PortfolioBrokerRetagReceipt
    {
        defer { quotes.snapshots.schedule() }
        return try await call { session in
            try PortfolioTransactionsArea.retag(session, WireValue(try JSONValue(encoding: payload)))
                .data.decode(OpenAPI.PortfolioBrokerRetagReceipt.self)
        }
    }

    public func portfolioImportExposure(_ data: Data) async throws -> Int {
        let result = try await call { session in
            let bundle = try ExposureArea.bundleBody(try RequestBody.parseWire(data))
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
            let parsed = try ExposureArea.changesBody(WireValue(try JSONValue(encoding: changes.body)))
            return try ExposureArea.save(session, parsed).data
                .decode(OpenAPI.PortfolioExposureClassifications.self)
        }
    }

    // MARK: - RebalanceService

    public func rebalance(_ request: RebalanceRequest) async throws -> RebalanceResult {
        try await perform {
            let result: RebalanceResult = try await run { session in
                let body = try CrossWorkspaceArea.rebalanceBody(WireValue(try JSONValue(encoding: request)))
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
    }

    public func rebalanceCash(currency: CurrencyCode, reserveFloor: Decimal) async throws -> RebalanceCashProjection {
        try await perform {
            let body = RebalanceCashBody(currency: currency, reserveFloor: reserveFloor)
            let result: RebalanceCashProjection = try await run { session in
                let input = try CrossWorkspaceArea.commitmentAwareCashBody(WireValue(try JSONValue(encoding: body)))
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
    }

    public func rebalancePlans() async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.get(session, key: SettingKey.rebalancePlans.rawValue).envelopeValue
                .decode(OpenAPI.Setting.self)
        }
    }

    public func saveRebalancePlans(_ plans: [RebalancePlan], expected: JSONValue) async throws -> OpenAPI.Setting {
        try await perform {
            let value = try JSONValue(encoding: plans)
            return try await saveSettingValue(key: SettingKey.rebalancePlans.rawValue, value: value, expected: expected)
        }
    }

    public func ratesToEur() async throws -> [CurrencyCode: Decimal] {
        try await perform {
            let listed = try await run { session in try ExchangeRatesArea.list(session) }
            let rates = try listed.body.envelopeValue.decode(OpenAPI.ExchangeRates.self)
            var result: [CurrencyCode: Decimal] = [.eur: 1]
            for rate in rates.rates where rate.rateToEur > 0 { result[rate.currency] = rate.rateToEur }
            return result
        }
    }

    // MARK: - NetWorthService

    public func netWorth(currency: CurrencyCode, limit: Int?, offset: Int?) async throws -> OpenAPI.NetWorthResponse {
        try await read { session in
            let page: PageParams?
            if limit == nil && offset == nil {
                page = nil
            } else {
                page = PageParams(
                    limit: IntegralDouble.clamped(limit.map(String.init), min: 1, max: 5000, fallback: 50),
                    offset: IntegralDouble.clamped(offset.map(String.init), min: 0, fallback: 0))
            }
            return try InfoFiguresArea.netWorth(session, target: currency.rawValue, page: page, caches: caches).data
                .decode(OpenAPI.NetWorthResponse.self)
        }
    }

    public func netWorthByAccount(currency: CurrencyCode) async throws -> OpenAPI.NetWorthByAccountResponse {
        try await read { session in
            try InfoFiguresArea.netWorthByAccount(session, target: currency.rawValue).data
                .decode(OpenAPI.NetWorthByAccountResponse.self)
        }
    }

    public func netWorthPrices() async throws -> [NetWorthInvestmentPrice] {
        try await perform {
            var rows: [NetWorthInvestmentPrice] = []
            var offset = 0
            while true {
                let current = offset
                let page = try await run { session in
                    let options = InvestmentsArea.ListOptions(
                        limit: IntegralDouble.clamped("1000", min: 1, max: 1000, fallback: 200),
                        offset: IntegralDouble.clamped(String(current), min: 0, fallback: 0),
                        assetClass: nil, active: true)
                    return try InvestmentsArea.list(session, options).data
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
    }

    public func refreshNetWorthPrices() async throws -> PortfolioPriceRefresh {
        try await perform {
            try await PricesArea.refresh(database: database, service: prices).data
                .decode(PortfolioPriceRefresh.self)
        }
    }

    // MARK: - PortfolioTaxService

    public func portfolioTaxDashboard(year: Int, currency: CurrencyCode) async throws
        -> VisionNativeCore.PortfolioTaxDashboard
    {
        try await perform {
            let result: VisionNativeCore.PortfolioTaxDashboard = try await database.read { session in
                try BelgianTaxArea.portfolioTaxDashboard(session, year: year, currency: currency.rawValue)
                    .decode(VisionNativeCore.PortfolioTaxDashboard.self)
            }
            try result.validate(year: year, currency: currency)
            return result
        }
    }

    public func savePortfolioTaxSettings(_ patch: PortfolioTaxSettingsPatch) async throws {
        try await perform {
            let saved = try await bulkSaveSettings(WireValue(try JSONValue(encoding: patch)))
            guard saved == patch.settings.count else {
                throw DomainError.internal("the settings save lost some of its records")
            }
        }
    }

    public func portfolioTaxWidgetSetting() async throws -> OpenAPI.Setting {
        try await perform {
            try await readTaxWidgets(key: PortfolioTaxWidgetsModel.settingsKey.rawValue)
        }
    }

    public func savePortfolioTaxWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await perform {
            try await saveSettingValue(key: PortfolioTaxWidgetsModel.settingsKey.rawValue, value: value, expected: expected)
        }
    }

    // MARK: - The seam's helpers

    private static func items(of page: HandlerResult) throws -> JSONValue {
        guard let items = page.data.objectValue?["items"] else {
            throw DomainError.internal("the accounts page lost its shape")
        }
        return items
    }

    /// `GET /api/settings/:key`, as the widget and plan readers see it.
    private func readTaxWidgets(key: String) async throws -> OpenAPI.Setting {
        try await run { session in
            try SettingsArea.get(session, key: key).envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    /// `PUT /api/settings/:key` with its concurrency baseline.
    private func saveSettingValue(key: String, value: JSONValue, expected: JSONValue) async throws
        -> OpenAPI.Setting
    {
        try await run { session in
            try SettingsArea.checkWriteKey(key)
            let body = OpenAPIOperations.SaveSetting.Body(
                value: value, expected: try OpenAPI.SettingBaseline(json: expected))
            let (value, baseline) = try SettingsArea.putBody(WireValue(try JSONValue(encoding: body)))
            let validated = try SettingsArea.validate(key: key, value: value)
            return try SettingsArea.replace(session, key: key, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    /// `POST /api/settings`: the bulk save, answering how many records went in.
    private func bulkSaveSettings(_ body: WireValue?) async throws -> Int {
        try await run { session in
            let (settings, expected) = try SettingsArea.bulkBody(body)
            var validated = WireObject()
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

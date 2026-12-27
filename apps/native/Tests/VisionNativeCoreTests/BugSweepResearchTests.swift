import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

/// Research, watchlist and market lookup (bug sweep, area A09).
@Suite @MainActor struct BugSweepResearchTests {
    // MARK: A09-11: the watchlist compares in the target's currency

    /// 0.85 euro per dollar and 1.20 euro per pound.
    @Test func theChartWindowComparesInTheTargetsCurrency() async throws {
        let api = ResearchAPI(target: 230, currency: "EUR", quoted: 250, unit: "USD")
        let model = ResearchWatchlistModel(service: api.service, cache: .stopped())
        await model.load()
        await model.openChart(id: 1)
        #expect(model.chartPrice == Decimal(string: "212.5"))
        #expect(model.chartMetrics?.isAtOrBelowTarget == true)
        let distance = try #require(model.chartMetrics?.distancePercent)
        #expect(abs(distance - Decimal(string: "-7.6")!) < Decimal(string: "0.1")!)
        #expect(model.chartPoints.map(\.close) == [Decimal(string: "212.5")] && model.chartUnit == nil)
    }

    @Test func theChartWindowReadsPenceAsPounds() async throws {
        let api = ResearchAPI(target: Decimal(string: "2.6")!, currency: "GBP", quoted: 250, unit: "GBp")
        let model = ResearchWatchlistModel(service: api.service, cache: .stopped())
        await model.load()
        await model.openChart(id: 1)
        #expect(model.chartPrice == Decimal(string: "2.5") && model.chartMetrics?.isAtOrBelowTarget == true)
        #expect(model.chartPoints.first?.close == Decimal(string: "2.5"))
    }

    /// Without a stored rate the closes stay in dollars and nothing is compared.
    @Test func theChartWindowComparesNothingWithoutARate() async throws {
        let api = ResearchAPI(target: 230, currency: "EUR", quoted: 250, unit: "CHF")
        let model = ResearchWatchlistModel(service: api.service, cache: .stopped())
        await model.load()
        await model.openChart(id: 1)
        #expect(model.chartPrice == nil && model.chartQuote?.price == 250)
        #expect(model.chartMetrics?.distancePercent == nil && model.chartMetrics?.isAtOrBelowTarget == false)
        #expect(model.chartPoints.first?.close == 250 && model.chartUnit == "CHF")
    }

    @Test func aNewTargetIsComparedAndTypedInTheSharesCurrency() async throws {
        let api = ResearchAPI(target: 1, currency: "EUR", quoted: 250, unit: "USD")
        let model = ResearchWatchlistAddModel(service: api.service)
        model.begin(numberFormat: .us)
        model.select(try ResearchSearchItem(raw: .object(["symbol": .string("AAPL"), "name": .string("Apple")])))
        await eventually { !model.isQuoteLoading }
        #expect(model.draft.currency == "USD" && model.currentPrice == 250)
        model.update { $0.currency = "EUR"; $0.targetPrice = "170" }
        await eventually { model.preview != nil }
        // 170 euro against 212.50 euro, not against 250 dollar.
        #expect(model.currentPrice == Decimal(string: "212.5"))
        let percent = try #require(model.preview?.absolutePercent)
        #expect(model.preview?.direction == "below" && abs(percent - 20) < Decimal(string: "0.0001")!)
    }

    @Test func aPenceShareIsAddedInPounds() async throws {
        let api = ResearchAPI(target: 1, currency: "EUR", quoted: 250, unit: "GBp")
        let model = ResearchWatchlistAddModel(service: api.service)
        model.begin(numberFormat: .us)
        model.select(try ResearchSearchItem(raw: .object(["symbol": .string("VOD.L"), "name": .string("Vodafone")])))
        await eventually { !model.isQuoteLoading }
        #expect(model.draft.currency == "GBP" && model.currentPrice == Decimal(string: "2.5"))
        model.close()
        model.begin(
            prefill: .init(symbol: "VOD.L", name: "Vodafone", currency: "GBp", price: 250), numberFormat: .us)
        #expect(model.draft.currency == "GBP" && model.draft.targetPrice == "2.5")
    }

    // MARK: A24-1: a trade is booked in the holding's currency

    @Test func aTradePriceIsPrefilledInTheHoldingsCurrency() async throws {
        let api = ResearchAPI(target: 1, currency: "EUR", quoted: 190, unit: "USD")
        for (held, price) in [("EUR", "161.5"), ("GBP", "134.5833"), ("USD", "190"), ("CHF", "")] {
            let model = ResearchMarketActionModel(service: api.service)
            model.configure(
                quote: try Self.quote("AAPL", 190, "USD"), holding: try Self.holding(currency: held), numberFormat: .us)
            await model.begin(notes: "")
            #expect(model.trade.price == price && !model.isDirty)
            // A new investment is in the share's own currency.
            #expect(model.investment.currentPrice == "190" && model.investment.currency == "USD")
        }
    }

    @Test func anotherBookingCurrencyConvertsAnUntouchedPrice() async throws {
        let api = ResearchAPI(target: 1, currency: "EUR", quoted: 190, unit: "USD")
        let model = ResearchMarketActionModel(service: api.service)
        let quote = try Self.quote("AAPL", 190, "USD")
        model.configure(quote: quote, holding: try Self.holding(currency: "USD"), numberFormat: .us)
        await model.begin(notes: "")
        model.configure(quote: quote, holding: try Self.holding(currency: "EUR"), numberFormat: .us)
        #expect(model.trade.price == "161.5")
        model.trade.price = "160"
        model.configure(quote: quote, holding: try Self.holding(currency: "USD"), numberFormat: .us)
        #expect(model.trade.price == "160")
    }

    // MARK: A24-5: one rule for "already held"

    @Test func aHoldingIsFoundByItsPriceSource() throws {
        func match(_ quoted: String, _ symbol: String?, _ id: String?) -> ResearchHeldSymbol? {
            ResearchHeldSymbol.match(quoted, symbol: symbol, provider: id == nil ? nil : .yahoo, source: id)
        }
        #expect(match("IWDA.AS", "IWDA", "IWDA.AS") == .priceSource)
        #expect(match("iwda", "IWDA", nil) == .ticker)
        #expect(match("BTC-USD", "BTC", nil) == .coin)
        #expect(match("BTC-EUR", "BTC", nil) == nil && match("SWDA.L", "IWDA", "IWDA.AS") == nil)
        #expect(ResearchHeldSymbol.match("X.AS", symbol: "X", provider: .manual, source: "X.AS") == nil)
    }

    // MARK: A24-7: an indicator period while it is typed

    @Test func aHalfTypedPeriodDoesNotCount() async throws {
        let model = ResearchChartBuilderModel(
            client: APIClient(baseURL: { nil }, transport: ResearchAPI(target: 1, currency: "EUR", quoted: 1, unit: "EUR")))
        await model.load()
        model.addSeries(symbol: "AAPL")
        model.addIndicator(type: .sma)
        let id = try #require(model.state.indicators.first?.id)
        for (typed, period) in [("1", 50), ("14", 14), ("", 14), ("1", 14), ("10", 10), ("100", 100), ("1000", 100)] {
            model.typeIndicatorPeriod(id: id, raw: typed)
            #expect(model.state.indicators.first?.period == period)
        }
        model.didDisappear()
    }

    // MARK: A24-13: chart layouts this version cannot read

    @Test func unreadableChartLayoutsAreKeptUntilTheUserSavesOne() async throws {
        let stored = Data(#"{"version":3,"layouts":[]}"#.utf8)
        let store = ResearchChartLayoutMemoryStore(data: stored)
        let model = ResearchChartBuilderModel(
            client: APIClient(baseURL: { nil }, transport: ResearchAPI(target: 1, currency: "EUR", quoted: 1, unit: "EUR")),
            store: store)
        await model.load()
        model.state.range = "3mo"
        await model.flushStorage()
        #expect(store.data == stored)
        #expect(model.storageStatus == .failed && model.canEdit && model.state.range == "3mo")
        model.layoutName = "Mine"
        #expect(await model.saveAs())
        #expect(try ResearchChartLayoutCodec.load(store.data).layouts.map(\.name) == ["Mine"])
        model.state.range = "6mo"
        await model.flushStorage()
        #expect(try ResearchChartLayoutCodec.load(store.data).activeState.range == "6mo")
        model.didDisappear()
    }

    // MARK: A24-14: a search that failed

    @Test func aFailedWatchlistSearchIsNoEmptyAnswer() async throws {
        let api = ResearchAPI(target: 1, currency: "EUR", quoted: 1, unit: "EUR")
        let model = ResearchWatchlistAddModel(service: api.service)
        model.begin(numberFormat: .us)
        model.updateSearch("AAPL")
        for _ in 0..<500 where !model.searchFailed {
            try await Task.sleep(for: .milliseconds(10))  // lint:allow test-sleep polls until the debounced search has failed
        }
        #expect(model.searchFailed && !model.isSearching)
        model.updateSearch("A")
        #expect(!model.searchFailed)
    }

    private static func quote(_ symbol: String, _ price: Decimal, _ currency: String) throws -> ResearchQuote {
        try .init(
            raw: .object([
                "symbol": .string(symbol), "name": .string(symbol), "type": .string("EQUITY"),
                "currency": .string(currency), "price": .number(price),
            ]))
    }

    private static func holding(currency: String) throws -> PortfolioHolding {
        var raw: TaxValue = .object([
            "id": .number(2), "name": .string("Share"), "symbol": .string("AAPL"), "assetClass": .string("stock"),
            "is_active": .bool(true), "currency": .string(currency), "originalCurrency": .string("USD"),
            "created_at": .string("2026-01-01"), "updated_at": .string("2026-01-01"),
            "fullyAssigned": .bool(true), "oversold": .bool(false), "byAccount": .array([]),
        ])
        for key in [
            "totalUnits", "currentPrice", "interestRate", "totalInvested", "totalBuyCost", "totalSellProceeds",
            "currentValue", "totalFees", "totalTaxes", "totalDividends", "totalIncome", "avgCostBasis", "realizedGain",
            "unrealizedGain", "totalGain", "gainLoss", "gainLossPercent", "accruedInterest", "projectedAnnualInterest",
            "totalAppreciation",
        ] { raw[key] = .number(0) }
        return try raw.decode(PortfolioHolding.self)
    }

    private func eventually(_ predicate: () -> Bool) async {
        for _ in 0..<10_000 {
            if predicate() { return }
            await Task.yield()
        }
        #expect(predicate())
    }
}

/// One watchlist item, its quote and a chart of one close at the quoted price.
private actor ResearchAPI: APITransport {
    private let target: Decimal
    private let currency: CurrencyCode
    private let quoted: Decimal
    private let unit: String

    init(target: Decimal, currency: CurrencyCode, quoted: Decimal, unit: String) {
        self.target = target
        self.currency = currency
        self.quoted = quoted
        self.unit = unit
    }

    nonisolated var service: PresentationStubService {
        PresentationStubService(
            base: APIClient(baseURL: { URL(string: "https://fixture.invalid") }, transport: self),
            presentation: { try ResearchPresentation.compute($0) })
    }

    func send(_ request: APIRequest) async throws -> APIResponse {
        let day = "2026-01-02T12:30:00.000Z"
        let data: TaxValue
        switch request.url.path {
        case "/api/watchlist":
            data = .object([
                "items": .array([
                    .object([
                        "id": .number(1), "name": .string("Share"), "symbol": .string("AAPL"),
                        "asset_class": .string("stock"), "target_price": .number(target), "added_price": .null,
                        "currency": .string(currency.rawValue), "notes": .null, "price_provider_id": .string("AAPL"),
                        "created_at": .string(day), "updated_at": .string(day),
                    ])
                ]), "total": .number(1), "limit": .number(50), "offset": .number(0),
            ])
        case "/api/market/quote":
            data = .object([
                "items": .array([
                    .object(["symbol": .string("AAPL"), "currency": .string(unit), "price": .number(quoted)])
                ]), "total": .number(1),
            ])
        case "/api/market/chart":
            data = .object([
                "symbol": .string("AAPL"), "currency": .string(unit),
                "items": .array([.object(["time": .number(1_767_312_000_000), "close": .number(quoted)])]),
                "total": .number(1),
            ])
        case "/api/info/exchange-rates":
            func rate(_ code: String, _ value: Decimal) -> TaxValue {
                .object([
                    "currency": .string(code), "rate_to_eur": .number(value), "rate_date": .string("2026-01-02"),
                    "fetched_at": .string(day),
                ])
            }
            data = .object([
                "total_rates": .number(2),
                "rates": .array([rate("USD", Decimal(string: "0.85")!), rate("GBP", Decimal(string: "1.2")!)]),
                "source": .string("database"), "is_stale": .bool(false),
            ])
        default:
            throw APIError.invalidRequest("unexpected fixture path " + request.url.path)
        }
        return .init(
            status: 200,
            body: try APIBody.encode(
                TaxValue.object([
                    "ok": .bool(true), "data": data, "meta": .object(["requestId": .string("fixture")]),
                ])))
    }
}

import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Live prices and the price history of the holdings (bug sweep, area A09): what a provider quotes
/// against what the holding is worth. The day is Saturday 2026-01-10, 12:00 UTC, as in
/// `BugSweepSnapshotsTests`, whose seed helpers these tests use.
@Suite struct BugSweepPricesTests {
    typealias Seed = BugSweepSnapshotsTests

    // MARK: - The providers

    /// Answers a request by a part of its address; any other address is not reachable.
    final class Network: ProviderFetching {
        private let state: Mutex<(answers: [String: String], log: [String])>
        private let onRequest: @Sendable () async throws -> Void

        init(_ answers: [String: String], onRequest: @escaping @Sendable () async throws -> Void = {}) {
            state = Mutex((answers, []))
            self.onRequest = onRequest
        }

        func answer(_ part: String, _ body: String?) { state.withLock { $0.answers[part] = body } }

        func requests(_ part: String) -> [String] { state.withLock { $0.log.filter { $0.contains(part) } } }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            let address = url.absoluteString
            state.withLock { $0.log.append(address) }
            try await onRequest()
            guard let body = state.withLock({ $0.answers.first { address.contains($0.key) }?.value }) else {
                throw URLError(.cannotFindHost)
            }
            return ProviderResponse(status: 200, body: Data(body.utf8), headers: ["set-cookie": "A1=x"])
        }

        func resolve(_ host: String) throws -> [String] { ["93.184.216.34"] }
    }

    /// The answers that lead to Yahoo's live quotes, each `(symbol, currency, price)`.
    static func yahoo(_ quotes: [(String, String, Double)]) -> [String: String] {
        let rows = quotes.map { #"{"symbol":"\#($0.0)","currency":"\#($0.1)","regularMarketPrice":\#($0.2)}"# }
        return [
            "finance.yahoo.com/quote/": "", "getcrumb": "crumb",
            "/v7/finance/quote": #"{"quoteResponse":{"result":[\#(rows.joined(separator: ","))]}}"#,
        ]
    }

    /// A v8 chart answer: closes by the UTC moment the bar starts, and splits as `new:old`.
    static func chart(
        _ currency: String, _ bars: [(day: String, close: Double)], splits: [(day: String, new: Int, old: Int)] = [],
        hour: Double = 8, zone: String = "UTC", offset: Int = 0
    ) -> String {
        func seconds(_ day: String) -> Int { Int((PriceHistory.noon(day) / 1000) + (hour - 12) * 3600) }
        let events = splits.map { split in
            #""\#(seconds(split.day))":{"date":\#(seconds(split.day)),"numerator":\#(split.new),"denominator":\#(split.old)}"#
        }
        return #"{"chart":{"result":[{"meta":{"currency":"\#(currency)","gmtoffset":\#(offset),"#
            + #""exchangeTimezoneName":"\#(zone)"},"timestamp":[\#(bars.map { "\(seconds($0.day))" }.joined(separator: ","))],"#
            + #""events":{"splits":{\#(events.joined(separator: ","))}},"#
            + #""indicators":{"quote":[{"close":[\#(bars.map { "\($0.close)" }.joined(separator: ","))]}]}}]}}"#
    }

    // MARK: - The database

    static func provider(_ name: String, _ symbol: String, _ id: Int = 1) -> String {
        "UPDATE investments SET price_provider = '\(name)', price_provider_id = '\(symbol)' WHERE id = \(id)"
    }

    static func close(_ day: String, _ price: String, source: String = "yahoo") -> String {
        "INSERT INTO asset_price_history (investment_id, price_date, close_price, source) VALUES"
            + " (1, '\(day)', vision_numeric('\(price)', 18, 6), '\(source)')"
    }

    static func price(_ database: BackendDatabase) async throws -> String? {
        try await database.run { session in
            try session.row("SELECT current_price FROM investments WHERE id = 1")?.optionalText("current_price")
        }
    }

    /// The live price of holding 1 after "Refresh prices".
    static func refreshed(_ seed: [String], _ network: Network) async throws -> String? {
        let database = try Seed.database(seed)
        _ = try await PricesArea.refresh(database: database, service: PricesService(fetcher: .open(network)))
        return try await price(database)
    }

    static func closes(_ database: BackendDatabase) async throws -> [String: Double] {
        try await QuoteBackfillTests.stored(database)
    }

    /// The start-up job over the holdings.
    static func backfill(_ database: BackendDatabase, _ service: PricesService) async throws {
        let result = try await QuoteBackfill.backfillHistoricalAssetQuotes(
            database: database, service: service, now: PriceHistory.noon("2026-01-10"))
        #expect(result.failed == 0)
    }

    /// The closes holding 1 has after the start-up job.
    static func history(
        _ seed: [String], _ network: Network, rates: Network? = nil
    ) async throws -> [String: Double] {
        let database = try Seed.database(seed)
        try await backfill(
            database, PricesService(fetcher: .open(network), rates: rates.map { NetworkPolicyFetcher.open($0) }))
        return try await closes(database)
    }

    // MARK: - Pence (A09-1)

    static let vodafone = [
        Seed.investment(1, currency: "GBP", price: "2.40"), provider("yahoo", "VOD.L"),
        Seed.trade(1, "buy", "2026-01-05", "2400", units: "1000", currency: "GBP"),
    ]

    /// 250 pence is 2.50 pounds, live and in the chart's fallback.
    @Test func aLondonShareIsPricedInPounds() async throws {
        #expect(try await Self.refreshed(Self.vodafone, Network(Self.yahoo([("VOD.L", "GBp", 250)]))) == "2.500000")
        let chart = Network(["/chart/VOD.L": Self.chart("GBp", [("2026-01-08", 248), ("2026-01-09", 251)])])
        #expect(try await Self.refreshed(Self.vodafone, chart) == "2.510000")
        #expect(
            try await Self.refreshed(
                [Seed.investment(1, currency: "ZAR"), Self.provider("yahoo", "NPN.JO")],
                Network(Self.yahoo([("NPN.JO", "ZAc", 412_500)]))) == "4125.000000")
    }

    /// The closes that were stored in pence are replaced at the first start, once. Without an answer
    /// they wait for the next start.
    @Test func theClosesStoredInPenceAreReplacedOnce() async throws {
        let database = try Seed.database(
            Self.vodafone + [Self.close("2026-01-05", "240"), Self.close("2026-01-06", "244"), Self.close("2026-01-09", "250")])
        let network = Network([:])
        try await Self.backfill(database, PricesService(fetcher: .open(network)))
        #expect(try await Self.closes(database)["2026-01-09"] == 250)
        network.answer("/chart/VOD.L", Self.chart("GBp", [("2026-01-05", 240), ("2026-01-09", 250)]))
        try await Self.backfill(database, PricesService(fetcher: .open(network)))
        #expect(try await Self.closes(database) == ["2026-01-05": 2.4, "2026-01-09": 2.5])
        let asked = network.requests("/chart/").count
        try await Self.backfill(database, PricesService(fetcher: .open(network)))
        #expect(network.requests("/chart/").count == asked)
    }

    // MARK: - Another currency than the holding's (A09-2)

    static let apple = [
        Seed.investment(1, price: "200"), provider("yahoo", "AAPL"),
        Seed.trade(1, "buy", "2026-01-05", "2000", units: "10"),
    ]

    /// 250 dollars is 212.50 euros at 0.85. Without a rate the price stays what it was.
    @Test func aDollarQuoteOfAEuroHoldingIsConverted() async throws {
        let quote = Self.yahoo([("AAPL", "USD", 250)])
        let rate = Seed.rate("USD", "2026-01-09", "0.85", latest: true)
        #expect(try await Self.refreshed(Self.apple + [rate], Network(quote)) == "212.500000")
        #expect(try await Self.refreshed(Self.apple, Network(quote)) == "200.000000")
        let coin = [Seed.investment(1, "crypto", price: "1"), Self.provider("binance", "BTCUSDT"), rate]
        let tickers = Network(["/ticker/price": #"[{"symbol":"BTCUSDT","price":"100000"}]"#])
        #expect(try await Self.refreshed(coin, tickers) == "85000.000000")
        let gold = [Seed.investment(1, "metals", price: "1"), Self.provider("kinesis", "KAU_USD"), rate]
        let trend = Network(["KAU_USD": #"{"KAU_USD":[{"createdAt":"2026-01-09T10:00:00.000Z","price":100}]}"#])
        #expect(try await Self.refreshed(gold, trend) == "85.000000")
    }

    /// Each close converts at the rate of its own day; a day before the first rate has no close.
    @Test func theHistoryConvertsAtTheRatesOfItsDays() async throws {
        let bars = Self.chart("USD", [("2026-01-05", 100), ("2026-01-06", 100), ("2026-01-09", 200)])
        let rates = [Seed.rate("USD", "2026-01-06", "0.8"), Seed.rate("USD", "2026-01-08", "0.9", latest: true)]
        #expect(
            try await Self.history(Self.apple + rates, Network(["/chart/AAPL": bars]))
                == ["2026-01-06": 80, "2026-01-09": 180])
        // Without any rate nothing is stored, rather than dollars as euros.
        #expect(try await Self.history(Self.apple, Network(["/chart/AAPL": bars])).isEmpty)
    }

    /// The rates of a currency no booking is in are fetched with the closes that need them.
    @Test func theRatesOfTheQuotedCurrencyAreFetched() async throws {
        let bars = Self.chart("USD", [("2026-01-05", 100), ("2026-01-09", 200)])
        let feed = Network([
            "eurofxref-hist-90d": "<Cube time='2026-01-02'><Cube currency='USD' rate='1.25'/></Cube>"
                + "<Cube time='2026-01-08'><Cube currency='USD' rate='1.6'/></Cube>",
            "eurofxref-hist.xml": "<Cube time='2025-12-29'><Cube currency='USD' rate='1'/></Cube>",
        ])
        #expect(
            try await Self.history(Self.apple, Network(["/chart/AAPL": bars]), rates: feed)
                == ["2026-01-05": 80, "2026-01-09": 125])
    }

    // MARK: - Splits (A09-13)

    static let nvidia = [
        Seed.investment(1, price: "120"), provider("yahoo", "NVDA"),
        Seed.trade(1, "buy", "2026-01-02", "12000", units: "10"),
    ]
    /// Yahoo's closes around a 10 for 1 split: all in today's units.
    static let restated = Network([
        "/chart/NVDA": chart(
            "EUR", [("2026-01-02", 120), ("2026-01-05", 121), ("2026-01-07", 122), ("2026-01-09", 123)],
            splits: [("2026-01-07", 10, 1)])
    ])

    /// The shares held before a booked split are valued at the price of that day.
    @Test func theValueIsContinuousAcrossASplit() async throws {
        let database = try Seed.database(Self.nvidia + [Seed.trade(2, "split", "2026-01-07", "0", units: "100")])
        try await Self.backfill(database, PricesService(fetcher: .open(Self.restated)))
        #expect(
            try await Self.closes(database)
                == ["2026-01-02": 1200, "2026-01-05": 1210, "2026-01-07": 122, "2026-01-09": 123])
        let rows = try await database.run { session in try SnapshotBuilder.computeDailySnapshots("EUR", session) }
        let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.snapshotDate, $0.value) })
        #expect(values["2026-01-05"] == 12_100)
        #expect(values["2026-01-06"] == 12_100)
        #expect(values["2026-01-07"] == 12_200)
        #expect(values["2026-01-09"] == 12_300)
    }

    /// Closes the provider has not restated yet are the ones of the day already.
    @Test func closesThatWereNotRestatedStay() async throws {
        let traded = Network([
            "/chart/NVDA": Self.chart(
                "EUR", [("2026-01-02", 1200), ("2026-01-05", 1210), ("2026-01-07", 122), ("2026-01-09", 123)],
                splits: [("2026-01-07", 10, 1)])
        ])
        #expect(
            try await Self.history(Self.nvidia + [Seed.trade(2, "split", "2026-01-07", "0", units: "100")], traded)
                == ["2026-01-02": 1200, "2026-01-05": 1210, "2026-01-07": 122, "2026-01-09": 123])
    }

    /// Units a broker restated, held through a split that is not booked, keep the restated closes.
    /// Units that were sold before the split are the old ones.
    @Test func onlyOldUnitsGetTheOldPrices() async throws {
        let restated = [
            Seed.investment(1, price: "120"), Self.provider("yahoo", "NVDA"),
            Seed.trade(1, "buy", "2026-01-02", "12000", units: "100"),
        ]
        #expect(try await Self.history(restated, Self.restated)["2026-01-05"] == 121)
        let sold = Self.nvidia + [Seed.trade(2, "sell", "2026-01-05", "12100", units: "10")]
        #expect(try await Self.history(sold, Self.restated) == ["2026-01-02": 1200, "2026-01-05": 1210])
    }

    /// A split that is booked later changes the closes that are stored.
    @Test func aSplitThatIsBookedLaterCorrectsTheHistory() async throws {
        let database = try Seed.database(Self.nvidia)
        let service = PricesService(fetcher: .open(Self.restated))
        try await Self.backfill(database, service)
        #expect(try await Self.closes(database)["2026-01-05"] == 121)
        try await database.run { session in
            _ = try session.write(Seed.trade(2, "split", "2026-01-08", "0", units: "100"))
        }
        try await Self.backfill(database, service)
        let closes = try await Self.closes(database)
        #expect(closes["2026-01-05"] == 1210 && closes["2026-01-07"] == 1220 && closes["2026-01-09"] == 123)
    }

    // MARK: - Another ticker (A09-3)

    /// After a wrong ticker is corrected, nothing of the wrong company is left in the history.
    @Test func aCorrectedTickerReplacesTheHistory() async throws {
        let database = try Seed.database([
            Seed.investment(1, price: "60"), Self.provider("yahoo", "MC"),
            Seed.trade(1, "buy", "2026-01-05", "6000", units: "10"),
            Self.close("2026-01-05", "60"), Self.close("2026-01-09", "61"),
        ])
        let network = Network(["/chart/MC.PA": Self.chart("EUR", [("2026-01-05", 600), ("2026-01-09", 610)])])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(database: database, fetcher: network))
        // Another name keeps the closes.
        _ = try await service.portfolioUpdateInvestment(
            id: InvestmentID(1), payload: PortfolioEditingPayload(["name": .string("LVMH")]))
        #expect(try await Self.closes(database) == ["2026-01-05": 60, "2026-01-09": 61])
        _ = try await service.portfolioUpdateInvestment(
            id: InvestmentID(1), payload: PortfolioEditingPayload(["price_provider_id": .string("MC.PA")]))
        let closes = try await QuoteBackfillTests.eventually(database) { $0.count == 2 && $0["2026-01-05"] == 600 }
        #expect(closes == ["2026-01-05": 600, "2026-01-09": 610])
    }

    /// "Refresh prices" right after the address is changed reads the new one.
    @Test func aCorrectedAddressIsReadAtOnce() async throws {
        let address = "UPDATE investments SET price_provider = 'custom', price_provider_latest_url = 'https://example.com/"
        let database = try Seed.database([Seed.investment(1), address + "a'"])
        let network = Network(["example.com/a": #"{"price":60}"#, "example.com/b": #"{"price":600}"#])
        let service = PricesService(fetcher: .open(network))
        _ = try await PricesArea.refresh(database: database, service: service)
        #expect(try await Self.price(database) == "60.000000")
        try await database.run { session in _ = try session.write(address + "b'") }
        _ = try await PricesArea.refresh(database: database, service: service)
        #expect(try await Self.price(database) == "600.000000")
    }

    // MARK: - An edit during a refresh (A09-15)

    /// What the user saves while a provider is answering stays.
    @Test func aRefreshDoesNotOverwriteWhatWasSavedMeanwhile() async throws {
        let database = try Seed.database(Self.apple)
        let edit: @Sendable () async throws -> Void = {
            try await database.run { session in
                _ = try session.write("UPDATE investments SET price_provider = 'manual', current_price = '9850.000000'")
            }
        }
        var answers = Self.yahoo([("AAPL", "EUR", 250)])
        answers["/chart/AAPL"] = Self.chart("EUR", [("2026-01-05", 240), ("2026-01-09", 250)])
        let service = PricesService(fetcher: .open(Network(answers, onRequest: edit)))
        _ = try await PricesArea.refresh(database: database, service: service)
        #expect(try await Self.price(database) == "9850.000000")
        try await database.run { session in _ = try session.write(Self.provider("yahoo", "AAPL")) }
        try await Self.backfill(database, service)
        #expect(try await Self.closes(database).isEmpty)
    }

    // MARK: - Binance symbols (A09-14)

    /// The live price and the history read a symbol the same way.
    @Test func aBinanceSymbolNamesOnePair() async throws {
        let pairs = ["BTCEUR", "BTCFDUSD", "btctry", "SOL", "WBTC", "ETHBTC", "BNBETH", ""]
        #expect(
            pairs.map { PriceProviders.binancePair($0) }
                == ["BTCEUR", "BTCFDUSD", "BTCTRY", "SOLUSDT", "WBTCUSDT", "", "", ""])
        let rate = Seed.rate("USD", "2026-01-02", "0.5", latest: true)
        func coin(_ symbol: String) -> [String] {
            [
                rate, Seed.investment(1, "crypto", price: "2500"), Self.provider("binance", symbol),
                Seed.trade(1, "buy", "2026-01-05", "2500", units: "1"),
            ]
        }
        let day = Int(PriceHistory.noon("2026-01-09"))
        let network = Network([
            "/ticker/price": #"[{"symbol":"SOLUSDT","price":"200"},{"symbol":"ETHBTC","price":"0.035"}]"#,
            "symbol=SOLUSDT": #"[[\#(day),"0","0","0","180"]]"#, "symbol=ETHBTC": #"[[\#(day),"0","0","0","0.035"]]"#,
        ])
        #expect(try await Self.refreshed(coin("SOL"), network) == "100.000000")
        #expect(try await Self.history(coin("SOL"), network) == ["2026-01-09": 90])
        #expect(try await Self.refreshed(coin("ETHBTC"), network) == "2500.000000")
        // The closes that were stored in bitcoin go.
        let stored = coin("ETHBTC") + [Self.close("2026-01-09", "0.035", source: "binance")]
        #expect(try await Self.history(stored, network).isEmpty)
    }

    // MARK: - The day of a close (A09-16)

    /// Monday's session in Sydney starts on Sunday evening in UTC and is Monday's close.
    @Test func aCloseIsDatedOnTheDayOfItsExchange() async throws {
        let seed = [
            Seed.investment(1, currency: "AUD"), Self.provider("yahoo", "BHP.AX"),
            Seed.trade(1, "buy", "2026-01-02", "100", units: "1", currency: "AUD"),
            // Friday's close, as it was stored before: on Thursday.
            Self.close("2026-01-08", "47"),
        ]
        let bars = Self.chart(
            "AUD", [("2026-01-04", 44), ("2026-01-07", 46), ("2026-01-08", 47)], hour: 23, zone: "Australia/Sydney",
            offset: 39_600)
        #expect(
            try await Self.history(seed, Network(["/chart/BHP.AX": bars]))
                == ["2026-01-05": 44, "2026-01-08": 46, "2026-01-09": 47])
    }

    // MARK: - Provider health (A09-18)

    /// A refresh in which every request failed is a failure of the provider.
    @Test func aFailedRefreshIsNotASuccess() async throws {
        let database = try Seed.database(Self.apple)
        let network = Network([:])
        func health() async throws -> (failures: Int64?, lastSuccess: String?) {
            try await database.run { session in
                let row = try session.row("SELECT * FROM provider_health WHERE provider = 'yahoo'")
                return (try row?.int64("consecutive_failures"), try row?.optionalText("last_success_at"))
            }
        }
        for failures in 1...2 {
            _ = try await PricesArea.refresh(database: database, service: PricesService(fetcher: .open(network)))
            let state = try await health()
            #expect(state.failures == Int64(failures) && state.lastSuccess == nil)
        }
        for (part, body) in Self.yahoo([("AAPL", "EUR", 250)]) { network.answer(part, body) }
        _ = try await PricesArea.refresh(database: database, service: PricesService(fetcher: .open(network)))
        let state = try await health()
        #expect(state.failures == 0 && state.lastSuccess != nil)
    }

    // MARK: - A weight that is too long (A09-12)

    /// A weight of 28 digits is refused like any other above 100.
    @Test func anAbsurdFundWeightIsRefused() throws {
        for (text, field) in [("80", "weightPercent"), ("95", "reportedWeightPercent")] {
            for digits in [15, 28, 60] {
                let document = AstraReport3BackendTests.validDocument.replacingOccurrences(
                    of: #""\#(field)":"\#(text)""#, with: #""\#(field)":"1\#(String(repeating: "0", count: digits))""#)
                let issues = FundHoldingsContract.validate(try AstraReport3BackendTests.json(document), at: [])
                #expect(issues.map(\.message).contains("Weight must not exceed 100"), "\(digits)")
            }
        }
    }
}

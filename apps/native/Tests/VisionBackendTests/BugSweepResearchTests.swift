import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Research, watchlist, fundamentals and macro data (bug sweep, area A09).
@Suite struct BugSweepResearchTests {
    /// Answers through `answer`, which sees every request; records every URL it was asked for.
    final class Provider: ProviderFetching {
        private let answer: @Sendable (URL) async throws -> String?
        private let asked = Mutex<[URL]>([])
        init(_ answer: @escaping @Sendable (URL) async throws -> String?) { self.answer = answer }
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            asked.withLock { $0.append(url) }
            let body = try await answer(url)
            // Yahoo's consent cookie, which its client asks for first.
            return ProviderResponse(
                status: body == nil ? 404 : 200, body: Data((body ?? "{}").utf8), headers: ["set-cookie": "A=1"])
        }
        var urls: [URL] { asked.withLock { $0 } }
        /// The value of one query parameter in every request that has it.
        func values(_ name: String) -> [String] {
            urls.compactMap { url in
                URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
            }
        }
    }

    /// 2026-01-10 12:00 UTC, and later when a test moves it.
    final class Clock: Sendable {
        private let now = Mutex<Int64>(1_768_046_400_000)
        func advance(minutes: Int64) { now.withLock { $0 += minutes * 60_000 } }
        var instant: SQLTimestamps.Instant { SQLTimestamps.Instant(ms: now.withLock { $0 }) }
    }

    /// The app's own services over a scratch database, with `provider` as the network.
    static func dependencies(
        _ provider: any ProviderFetching, _ seed: [String] = [], keys providers: [String] = [], clock: Clock = Clock()
    ) throws -> InProcessBackend.AppDependencies {
        let file = try ParityTests.migratedDatabase(
            seed: providers.map(key) + seed, foreignKeysWhileSeeding: false)
        return InProcessBackend.AppDependencies(
            database: BackendDatabase(path: file.path, time: ParityTests.recorderTime, wall: { clock.instant }),
            fetcher: provider)
    }

    static func key(_ provider: String) -> String {
        "INSERT INTO provider_api_keys (provider, api_key) VALUES ('\(provider)', 'k-\(provider)')"
    }

    static let rates = [
        BugSweepSnapshotsTests.rate("USD", "2026-01-02", "0.8", latest: true),
        BugSweepSnapshotsTests.rate("TWD", "2026-01-02", "0.024", latest: true),
    ]

    /// Yahoo's `quoteSummary` of a company that reports in another currency than it trades in.
    static func summary(trading: String, accounts: String, debtToEquity: Double = 210) -> String {
        """
        {"quoteSummary":{"result":[{"summaryDetail":{"marketCap":1000000000000,"trailingPE":11.4},
         "price":{"currency":"\(trading)","longName":"Company","epsTrailingTwelveMonths":0.92},
         "defaultKeyStatistics":{},"assetProfile":{},
         "financialData":{"financialCurrency":"\(accounts)","freeCashflow":1000000000000,
          "debtToEquity":\(debtToEquity)}}],"error":null}}
        """
    }

    static func yahoo(_ body: String) -> Provider {
        Provider { url in
            url.path.contains("getcrumb") ? "crumb" : url.path.contains("quoteSummary") ? body : nil
        }
    }

    // MARK: A09-9 and A09-17: two currencies in one company

    /// 1,000 billion Taiwanese dollars are 30 billion US dollars, so the yield is 3 %, not 100 %.
    @Test func theCashFlowYieldComparesOneCurrency() async throws {
        let provider = Self.yahoo(Self.summary(trading: "USD", accounts: "TWD"))
        let service = BackendResearchService(dependencies: try Self.dependencies(provider, Self.rates))
        let data = try #require(try await service.researchScorecard(symbol: "TSM", assetClass: nil).data)
        let yield = try #require(data.fundamentals["fcfYield"]?.decimalValue)
        #expect(abs(yield - Decimal(string: "0.03")!) < Decimal(string: "0.0000001")!)
        #expect(data.currency(of: "freeCashFlow") == "TWD" && data.currency(of: "eps") == "USD")
    }

    @Test func theCashFlowYieldStaysOutWithoutARate() async throws {
        let provider = Self.yahoo(Self.summary(trading: "USD", accounts: "TWD"))
        let service = BackendResearchService(dependencies: try Self.dependencies(provider))
        let data = try #require(try await service.researchScorecard(symbol: "TSM", assetClass: nil).data)
        #expect(data.fundamentals["fcfYield"] == nil && data.fundamentals["freeCashFlow"] != nil)
    }

    /// A share quoted in pence: earnings are 0.92 pounds, the cash flow is in the accounts' dollars.
    @Test func aPenceShareShowsItsEarningsInPounds() async throws {
        let provider = Self.yahoo(Self.summary(trading: "GBp", accounts: "GBP"))
        let service = BackendResearchService(dependencies: try Self.dependencies(provider))
        let data = try #require(try await service.researchScorecard(symbol: "HSBA.L", assetClass: nil).data)
        // Both are pounds, so the yield needs no rate.
        #expect(data.fundamentals["fcfYield"]?.decimalValue == 1)
        let locale = Locale(identifier: "en_GB")
        let earnings = ResearchMoney.text(
            Decimal(string: "0.92")!, currency: try #require(data.currency(of: "eps")), locale: locale,
            fractionDigits: 2)
        #expect(earnings.contains("0.92"))
    }

    // MARK: A09-4: the chart builder's provider

    /// One close of 100 at Yahoo, 101 at Finnhub and 102 at FMP.
    static func charts(_ url: URL) -> String? {
        switch url.path {
        case let path where path.contains("/v8/finance/chart/"):
            return """
                {"chart":{"result":[{"meta":{"currency":"USD","symbol":"AAPL"},"timestamp":[1767312000],
                 "indicators":{"quote":[{"close":[100],"open":[100],"high":[100],"low":[100],"volume":[1]}]}}],"error":null}}
                """
        case let path where path.hasSuffix("/stock/candle"):
            return #"{"s":"ok","t":[1767312000],"c":[101],"h":[101],"l":[101],"v":[1]}"#
        case let path where path.hasSuffix("/historical-price-eod/full"):
            return #"[{"symbol":"AAPL","date":"2026-01-05","close":103},{"symbol":"AAPL","date":"2026-01-02","close":102}]"#
        default: return nil
        }
    }

    @Test func aPickedProviderDrawsItsOwnChart() async throws {
        let provider = Provider { Self.charts($0) }
        let service = BackendResearchService(
            dependencies: try Self.dependencies(provider, keys: ["finnhub", "fmp"]))
        for (picked, closes) in [(nil, [100]), ("finnhub", [101]), ("fmp", [102, 103])] as [(String?, [Decimal])] {
            let chart = try await service.researchChart(
                symbol: "AAPL", range: "1mo", assetClass: nil, provider: picked)
            #expect(chart.data.points.map(\.close) == closes)
            #expect(chart.meta.provider == picked ?? "yahoo")
        }
    }

    /// ADR-081: without a key the choice falls back, and the answer says who gave it.
    @Test func aPickedProviderWithoutAKeyFallsBack() async throws {
        let provider = Provider { Self.charts($0) }
        let service = BackendResearchService(dependencies: try Self.dependencies(provider))
        let chart = try await service.researchChart(
            symbol: "AAPL", range: "1mo", assetClass: nil, provider: "finnhub")
        #expect(chart.data.points.map(\.close) == [100] && chart.meta.provider == "yahoo")
    }

    // MARK: A09-5: the confirmed symbol of each provider

    @Test func aConfirmedMappingDecidesTheSymbolThatIsAsked() async throws {
        let provider = Provider { url in
            url.path == "/time_series"
                ? #"{"meta":{"symbol":"SAP","currency":"EUR"},"values":[{"datetime":"2026-01-02","close":"200"}]}"# : nil
        }
        let service = BackendResearchService(dependencies: try Self.dependencies(provider, keys: ["twelve_data"]))
        let saved = try await service.researchSaveMappings(
            .object([
                "instrument_key": .string("SAP.DE"), "key_type": .string("internal"),
                "mappings": .array([
                    .object(["provider": .string("twelve_data"), "providerSymbol": .string("SAP")])
                ]),
            ]))
        let chart = try await service.researchChart(symbol: "SAP.DE", range: "1y", assetClass: nil, provider: nil)
        #expect(provider.values("symbol") == ["SAP"])
        #expect(chart.data.points.map(\.close) == [200] && chart.data.symbol == "SAP.DE")

        // Without the mapping the answer of the mapped symbol is not used again.
        try await service.researchDeleteMapping(id: try #require(saved.data.items.first?.id))
        _ = try await service.researchChart(symbol: "SAP.DE", range: "1y", assetClass: nil, provider: nil)
        #expect(provider.values("symbol") == ["SAP", "SAP.DE"])
    }

    // MARK: A09-7: the forecast's view of a holding

    /// `MC` is LVMH at the broker, `MC.PA` at Yahoo, and Moelis & Co is `MC` there.
    @Test func theForecastAsksForThePriceSourcesTicker() async throws {
        typealias Seed = BugSweepSnapshotsTests
        let provider = Self.yahoo(Self.summary(trading: "EUR", accounts: "EUR"))
        let dependencies = try Self.dependencies(
            provider,
            [
                Seed.investment(1), Seed.trade(1, "buy", "2025-12-01", "100", units: "10"),
                "UPDATE investments SET symbol = 'MC', price_provider = 'yahoo', price_provider_id = 'MC.PA'",
            ])
        _ = try await SnapshotBuilder.computeAndStoreSnapshots(database: dependencies.database)
        _ = try await BackendResearchService(dependencies: dependencies).researchPortfolioForecast(
            .object(["horizonMonths": .number(12), "forwardBlend": .number(Decimal(string: "0.5")!)]))
        let asked = provider.urls.filter { $0.path.contains("/quoteSummary/") }.map(\.lastPathComponent)
        #expect(Set(asked) == ["MC.PA"])
    }

    // MARK: A09-8 and A09-20: fundamentals of two providers

    static func fmp(_ url: URL) -> String? {
        switch url.path {
        case "/stable/profile": return #"[{"companyName":"Company","currency":"USD","marketCap":1000}]"#
        case "/stable/ratios-ttm": return #"[{"debtToEquityRatioTTM":1.9}]"#
        case "/stable/key-metrics-ttm", "/stable/financial-growth": return "[]"
        default: return nil
        }
    }

    /// FMP is preferred also when it answers last.
    @Test func theSlowerProviderKeepsItsPrecedence() async throws {
        let slot = Mutex<BackendDatabase?>(nil)
        let summary = Self.summary(trading: "USD", accounts: "USD")
        let provider = Provider { url in
            if url.path.contains("getcrumb") { return "crumb" }
            if url.path.contains("quoteSummary") { return summary }
            guard url.path.hasPrefix("/stable/"), let database = slot.withLock({ $0 }) else { return Self.fmp(url) }
            // FMP answers once Yahoo's answer has been recorded.
            while try await database.run({ session in
                try session.row("SELECT 1 AS one FROM provider_health WHERE provider = 'yahoo'") == nil
            }) { await Task.yield() }
            return Self.fmp(url)
        }
        let dependencies = try Self.dependencies(provider, keys: ["fmp"])
        slot.withLock { $0 = dependencies.database }
        let answer = try await BackendResearchService(dependencies: dependencies)
            .researchScorecard(symbol: "AAPL", assetClass: nil)
        #expect(answer.data?.fundamentals["debtToEquity"]?.decimalValue == Decimal(string: "1.9"))
        #expect(answer.meta.provider == "fmp+yahoo")
    }

    /// One provider that fails once is asked again soon; a complete answer is kept for the day.
    @Test func halfAnAnswerIsNotKeptForTheDay() async throws {
        let isDown = Mutex(true)
        let summary = Self.summary(trading: "USD", accounts: "USD")
        let provider = Provider { url in
            if url.path.contains("getcrumb") { return "crumb" }
            if url.path.contains("quoteSummary") { return summary }
            return isDown.withLock { $0 } ? nil : Self.fmp(url)
        }
        let clock = Clock()
        let service = BackendResearchService(
            dependencies: try Self.dependencies(provider, keys: ["fmp"], clock: clock))
        #expect(try await service.researchScorecard(symbol: "AAPL", assetClass: nil).meta.provider == "yahoo")
        isDown.withLock { $0 = false }
        clock.advance(minutes: 2)
        #expect(try await service.researchScorecard(symbol: "AAPL", assetClass: nil).meta.provider == "fmp+yahoo")
        clock.advance(minutes: 60)
        #expect(try await service.researchScorecard(symbol: "AAPL", assetClass: nil).meta.source == "cache")
    }

    /// A key that is added later counts at once, not from the next day.
    @Test func aNewKeyIsUsedForAShareThatWasAlreadyOpened() async throws {
        let summary = Self.summary(trading: "USD", accounts: "USD")
        let provider = Provider { url in
            url.path.contains("getcrumb") ? "crumb" : url.path.contains("quoteSummary") ? summary : Self.fmp(url)
        }
        let dependencies = try Self.dependencies(provider)
        let service = BackendResearchService(dependencies: dependencies)
        #expect(try await service.researchScorecard(symbol: "AAPL", assetClass: nil).meta.provider == "yahoo")
        try await dependencies.keys.setKey("fmp", apiKey: "key")
        #expect(try await service.researchScorecard(symbol: "AAPL", assetClass: nil).meta.provider == "fmp+yahoo")
    }

    /// The macro search asks again for the provider that failed.
    @Test func aMacroSearchWithAFailedProviderIsAskedAgain() async throws {
        let isDown = Mutex(true)
        let provider = Provider { url in
            guard url.path == "/fred/series/search", !isDown.withLock({ $0 }) else { return nil }
            return #"{"seriess":[{"id":"PAYEMS","title":"Payrolls","units_short":"K","frequency":"Monthly"}]}"#
        }
        let service = BackendResearchService(dependencies: try Self.dependencies(provider, keys: ["fred"]))
        #expect(try await service.researchMacroSearch(query: "payrolls").data.items.isEmpty)
        isDown.withLock { $0 = false }
        #expect(try await service.researchMacroSearch(query: "payrolls").data.items.count == 1)
    }

    @Test func aNewKeyIsUsedForAMacroSearchThatWasAlreadyMade() async throws {
        let provider = Provider { url in
            url.path == "/fred/series/search"
                ? #"{"seriess":[{"id":"PAYEMS","title":"Payrolls","units_short":"K","frequency":"Monthly"}]}"# : nil
        }
        let dependencies = try Self.dependencies(provider)
        let service = BackendResearchService(dependencies: dependencies)
        #expect(try await service.researchMacroSearch(query: "payrolls").data.items.isEmpty)
        try await dependencies.keys.setKey("fred", apiKey: "key")
        #expect(try await service.researchMacroSearch(query: "payrolls").data.items.count == 1)
    }

    // MARK: A09-21: more news

    @Test func askingForMoreNewsGivesMore() async throws {
        let provider = Provider { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let count = query.first { $0.name == "newsCount" }?.value.flatMap { Int($0) } ?? 0
            return "{\"news\":[" + (0..<count).map { "{\"title\":\"News \($0)\"}" }.joined(separator: ",") + "]}"
        }
        let stack = try Self.dependencies(provider).research
        for count in [1, 10, 1] {
            let news = try await stack.fetch(.news, symbol: "ASML.AS", count: count)
            #expect(news.data?.objectValue?["articles"]?.arrayValue?.count == count)
        }
        #expect(provider.urls.count == 2)
    }

    // MARK: A09-10: a citation of a deleted document

    @Test func aDossierStaysEditableAfterItsDocumentIsDeleted() async throws {
        let digest = String(repeating: "a", count: 64)
        let dependencies = try Self.dependencies(
            Provider { _ in nil },
            [
                """
                INSERT INTO ai_research_documents (id, title, source_name, media_type, content_sha256, version,
                  extraction_status) VALUES
                ('11111111-1111-4111-8111-111111111111', '10-K 2025', '10k.pdf', 'application/pdf', '\(digest)', 2, 'ready')
                """
            ])
        let service = BackendResearchService(dependencies: dependencies)
        var content = ResearchDossierContent()
        content.title = "ASML"
        content.question = "Keep it?"
        var citation = ResearchDossierEvidence(id: .init("22222222-2222-4222-8222-222222222222"))
        citation.claim = "Revenue grew"
        citation.source = .init(title: "10-K 2025", reference: "page 12")
        citation.source.documentId = .init("11111111-1111-4111-8111-111111111111")
        content.evidence = [citation]
        let saved = try await service.createDossier(content)
        try await dependencies.database.run { session in
            _ = try session.write("DELETE FROM ai_research_documents")
        }
        var edited = saved.content
        edited.conclusion = "Hold"
        let updated = try await service.updateDossier(id: saved.id, content: edited, expectedVersion: 1)
        #expect(updated.version == 2 && updated.content.conclusion == "Hold")
        #expect(updated.content.evidence.first?.source.contentSha256 == digest)

        // A changed citation still needs its document.
        var moved = updated.content
        moved.evidence[0].source.reference = "page 13"
        let changed = moved
        await #expect(throws: (any Error).self) {
            _ = try await service.updateDossier(id: saved.id, content: changed, expectedVersion: 2)
        }
    }

    // MARK: A09-6: an audit without a comparison

    static func mapping(_ provider: String, _ symbol: String) -> String {
        "INSERT INTO instrument_provider_map (instrument_key, key_type, provider, provider_symbol, status)"
            + " VALUES ('AAPL', 'internal', '\(provider)', '\(symbol)', 'confirmed')"
    }

    /// One price, or none, agrees with nothing: not ok and not verified.
    @Test(arguments: [(["yahoo"], true), (["yahoo", "finnhub"], false), (["yahoo", "finnhub"], true)])
    func anAuditNeedsTwoPrices(_ providers: [String], _ online: Bool) async throws {
        let provider = Provider { url in
            if url.path.contains("getcrumb") { return "crumb" }
            guard online else { return nil }
            if url.path == "/v7/finance/quote" {
                return #"{"quoteResponse":{"result":[{"symbol":"AAPL","currency":"USD","regularMarketPrice":100}],"error":null}}"#
            }
            return url.path.hasSuffix("/quote") ? #"{"c":101,"d":1,"dp":1,"h":102,"l":99,"o":100,"pc":100}"# : nil
        }
        let service = BackendResearchService(
            dependencies: try Self.dependencies(
                provider, providers.map { Self.mapping($0, "AAPL") }, keys: ["finnhub"]))
        let audit = try await service.researchAuditMappings(
            .object(["instrument_key": .string("AAPL"), "key_type": .string("internal")])).data
        let isCompared = providers.count == 2 && online
        #expect(audit.ok == isCompared && audit.discrepancies.isEmpty)
        #expect(audit.unanswered.count == (online ? 0 : 2))
        let rows = try await service.researchMappings(instrumentKey: "AAPL", keyType: "internal").data.items
        #expect(rows.count == providers.count && rows.allSatisfy { ($0.verifiedAt != nil) == isCompared })
    }

    // MARK: A09-19: the chart when the exchange is closed

    /// Bars of 5 minutes at Brussels opening (09:00) and at 17:00, Monday 5 to Friday 9 January 2026.
    static func sessions(_ url: URL) -> String? {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func bound(_ name: String) -> Int { query.first { $0.name == name }?.value.flatMap { Int($0) } ?? 0 }
        let (from, to) = (bound("period1"), bound("period2"))
        var times: [Int] = []
        for day in 0..<5 {
            let midnight = 1_767_571_200 + day * 86_400
            times += [midnight + 28_800, midnight + 57_600]
        }
        times = times.filter { $0 >= from && $0 <= to }
        let ones = times.map { _ in "1" }.joined(separator: ",")
        return """
            {"chart":{"result":[{"meta":{"currency":"EUR","symbol":"ASML.AS","gmtoffset":3600},
             "timestamp":[\(times.map(String.init).joined(separator: ","))],
             "indicators":{"quote":[{"close":[\(ones)],"open":[\(ones)],"high":[\(ones)],"low":[\(ones)],"volume":[\(ones)]}]}}],
             "error":null}}
            """
    }

    /// Sunday 11 January: "1D" is Friday, "5D" the whole week.
    @Test func aChartOfOneDayShowsTheLastTradingDay() async throws {
        let clock = Clock()
        clock.advance(minutes: 24 * 60)
        let service = BackendResearchService(
            dependencies: try Self.dependencies(Provider { Self.sessions($0) }, clock: clock))
        let friday: Decimal = 1_767_916_800_000
        let day = try await service.marketChart(symbol: "ASML.AS", range: "1d", interval: "5m")
        #expect(day.points.map(\.time) == [friday + 28_800_000, friday + 57_600_000])
        let week = try await service.marketChart(symbol: "ASML.AS", range: "5d", interval: "15m")
        #expect(week.points.count == 10)
    }

    /// A market that never closes keeps its last 24 hours just after midnight.
    @Test func aChartOfOneDayKeepsTwentyFourHours() {
        let midnight = 1_768_003_200_000.0
        let bars = (-30...1).map { WireObject([("date", .number(midnight + Double($0) * 3_600_000))]) }
        #expect(MarketLookupService.lastSessions(1, of: bars, utcOffset: 0).count == 24)
    }

    /// A24-11: Friday 10:00 in New York shows Friday, not also Thursday from 10:00.
    @Test func aChartOfOneDayLeavesOutYesterdayWhileTheMarketIsOpen() {
        let friday = 1_767_916_800_000.0
        let thursday = friday - 86_400_000
        let times = (0...13).map { thursday + (14.5 + Double($0) / 2) * 3_600_000 }
            + [friday + 14.5 * 3_600_000, friday + 15 * 3_600_000]
        let bars = times.map { WireObject([("date", .number($0))]) }
        let shown = MarketLookupService.lastSessions(1, of: bars, utcOffset: -5 * 3600)
        #expect(shown.compactMap { $0["date"]?.wireNumber } == Array(times.suffix(2)))
    }

    /// A24-15: a month back is counted from the day on the user's own clock.
    @Test func aChartRangeStartsAtTheLocalDay() async throws {
        let provider = Provider { Self.sessions($0) }
        // 1 April 2026, 01:00 in Brussels: still 31 March in New York.
        let now = SQLTimestamps.Instant(ms: 1_774_998_000_000)
        for (zone, start) in [("Europe/Brussels", "1772323200"), ("America/Los_Angeles", "1772496000")] {
            let file = try ParityTests.migratedDatabase(seed: [])
            let time = SQLTimestamps(timeZone: try #require(TimeZone(identifier: zone)))
            let market = MarketLookupService(
                fetcher: .open(provider), database: BackendDatabase(path: file.path, time: time, wall: { now }))
            _ = try await market.getChart("ASML.AS", range: "1mo", interval: "1d")
            #expect(provider.values("period1").last == start)
        }
    }

    // MARK: A09-22: a series that stopped

    @Test func anEconomicSeriesSaysWhereItEnds() async throws {
        let provider = Provider { _ in
            #"{"dimension":{"time":{"category":{"index":{"2025-05":0,"2025-06":1}}}},"value":{"0":130.1,"1":130.4}}"#
        }
        let service = BackendResearchService(dependencies: try Self.dependencies(provider))
        let series = try await service.researchMacroSeries(
            provider: "eurostat", seriesId: "prc_hicp_midx?geo=BE&coicop=CP00&unit=I15", range: "1y")
        #expect(try series.data.chart.lastMonth(format: .dayMonthYearSlash) == "06/2025")
    }
}

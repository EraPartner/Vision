import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Audit-102 #51, #55 and #70 (Astra, 2026-12-03): the three findings that needed a port
/// rather than a fix. Each failed on main before this change: benchmark history refused,
/// scenario joins refused, and the keyed research adapters threw even with a key.
@Suite struct AstraAudit102PortTests {
    static func object(_ json: String) throws -> WireObject {
        try #require(WireValue.parse(Data(json.utf8))?.objectValue)
    }

    // MARK: - #55 scenario joins

    static let scenario = #"""
        {"attachments":[{"id":"targets","fileName":"targets.csv","importedAt":"2026-01-02T10:00:00Z",
          "sha256":"\#(String(repeating: "a", count: 64))",
          "columns":[{"id":"account","label":"Account","type":"integer"},
                     {"id":"target","label":"Target","type":"decimal"}],
          "rows":[{"account":1,"target":"100.50"},{"account":2,"target":null}]}],
         "joins":[{"inputId":"targets","resultColumn":"account_id","inputColumn":"account"}]}
        """#

    static let result = #"""
        {"rows":[{"account_id":"1","total":"5"},{"account_id":2,"total":"7"},{"account_id":3,"total":"9"}],
         "columns":[{"id":"account_id","label":"Account","type":"decimal"},{"id":"total","label":"Total","type":"decimal"}],
         "declaredColumns":[{"id":"account_id","label":"Account","type":"decimal"},{"id":"total","label":"Total","type":"decimal"}]}
        """#

    /// A decimal result column joins an integer input column; unmatched rows get null, the
    /// input's other columns are appended, and the lineage names the input.
    @Test func aScenarioJoinAddsTheInputColumns() throws {
        let joined = try ScenarioModel.apply(try Self.object(Self.result), try Self.object(Self.scenario))
        let rows = joined["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        #expect(rows.map { $0["targets.target"] } == [.string("100.50"), .null, .null])
        #expect(rows.first?.keys == ["account_id", "total", "targets.target"])
        let columns = joined["declaredColumns"]?.arrayValue?.compactMap { $0.objectValue?["id"]?.stringValue }
        #expect(columns == ["account_id", "total", "targets.target"])
        #expect(joined["columns"] == joined["declaredColumns"])
        let added = joined["columns"]?.arrayValue?.last?.objectValue
        #expect(added?["nullable"] == .bool(true))
        let lineage = joined["inputLineage"]?.arrayValue?.first?.objectValue
        #expect(lineage?["inputId"] == .string("targets"))
        #expect(lineage?["cardinality"] == .string("many-to-one"))
    }

    /// A model without joins leaves the result unchanged.
    @Test func aModelWithoutJoinsIsANoOp() throws {
        let result = try Self.object(Self.result)
        let model = try Self.object(#"{"attachments":[],"joins":[]}"#)
        #expect(try ScenarioModel.apply(result, model) == result)
        #expect(try ScenarioModel.apply(result, nil) == result)
    }

    /// The schema's refinements and the binding rules refuse a bad model.
    @Test func aBadScenarioModelIsRefused() throws {
        let result = try Self.object(Self.result)
        func message(_ json: String) -> String? {
            do {
                _ = try ScenarioModel.apply(result, try Self.object(json))
                return nil
            } catch let failure as VisualCompiler.Failure {
                return failure.message
            } catch {
                return "\(error)"
            }
        }
        let duplicateKeys = Self.scenario.replacingOccurrences(of: #""account":2"#, with: #""account":1"#)
        #expect(message(duplicateKeys) == "joins.0.inputColumn: Scenario join keys must be unique")
        let missingColumn = Self.scenario.replacingOccurrences(of: #""resultColumn":"account_id""#, with: #""resultColumn":"nope""#)
        #expect(message(missingColumn) == "Scenario join result column does not exist: nope")
        let wrongType = Self.scenario.replacingOccurrences(of: #""target":"100.50""#, with: #""target":"abc""#)
        #expect(message(wrongType) == "attachments.0.rows.0.target: Scenario value must match decimal")
        let extraKey = Self.scenario.replacingOccurrences(of: #""fileName""#, with: #""extra":1,"fileName""#)
        #expect(message(extraKey) == "attachments.0: Unrecognized key: \"extra\"")
    }

    /// The saved-run pipeline joins the inputs before the workbench.
    @Test func aSavedRunAppliesTheScenarioJoin() throws {
        let parameters = WireObject([("scenarioModel", .object(try Self.object(Self.scenario)))])
        var result = try Self.object(Self.result)
        result["window"] = .object(WireObject([("kind", .string("page"))]))
        let (finalized, _) = try SavedAnalysisRuns.finalize(result, parameters)
        let first = finalized["rows"]?.arrayValue?.first?.objectValue
        #expect(first?["targets.target"] == .string("100.50"))
        #expect(finalized["inputLineage"]?.arrayValue?.count == 1)
    }

    // MARK: - #51 benchmark history

    static let benchmarkPlan = #"""
        {"datasetId":"benchmark-history","fields":["date","symbol","currency","close","return_pct"],
         "symbol":"SPY","range":"1y","from":"2025-01-02"}
        """#

    static func chart(_ points: [(Double, Double?)]) -> WireValue {
        .object(
            WireObject([
                ("points", .array(points.map { time, close in
                    .object(WireObject([("time", .number(time)), ("close", close.map(WireValue.number) ?? .null)]))
                })),
                ("currency", .string("USD")),
            ]))
    }

    /// The executor reads the chart fetched before its session: the points in time order,
    /// cut to the plan's dates, with the return from the first positive close.
    @Test func benchmarkHistoryReadsTheFetchedChart() async throws {
        let database = try AstraReport3BackendTests.database([])
        let plan = try Self.object(Self.benchmarkPlan)
        let key = try #require(AnalysisFinancialDatasets.benchmarkRequest(plan)).key
        // 2025-01-01, 2025-01-03 and 2025-01-02 (out of order), UTC midnight.
        let chart = Self.chart([(1_735_689_600_000, 90), (1_735_862_400_000, 110), (1_735_776_000_000, 100)])
        let result = try await AnalysisFinancialDatasets.$benchmarkCharts.withValue(
            [key: .init(provider: "twelve_data", data: chart)]
        ) {
            try await database.run { session in
                try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
            }
        }
        let rows = result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        #expect(rows.map { $0["date"] } == [.string("2025-01-02"), .string("2025-01-03")])
        #expect(rows.map { $0["return_pct"] } == [.string("0"), .string("10")])
        #expect(rows.first?["currency"] == .string("USD"))
        #expect(result["provenance"]?.objectValue?["provider"] == .string("twelve_data"))
        #expect(result["coverage"]?.objectValue?["status"] == .string("complete"))
    }

    /// The execute, drill and pivot bodies name the plan whose chart is fetched; SQL mode
    /// fetches nothing.
    @Test func theRoutesFindTheBenchmarkPlan() throws {
        let plan = try Self.object(Self.benchmarkPlan)
        let visual = WireValue.object(WireObject([("mode", .string("visual")), ("plan", .object(plan))]))
        let sql = WireValue.object(WireObject([("mode", .string("sql")), ("plan", .object(plan))]))
        #expect(AnalysisFinancialDatasets.benchmarkRequest(AnalysisExecutionArea.benchmarkPlan(visual))?.symbol == "SPY")
        #expect(AnalysisExecutionArea.benchmarkPlan(sql) == nil)
        var badRange = plan
        badRange["range"] = .string("7y")
        #expect(AnalysisFinancialDatasets.benchmarkRequest(badRange) == nil)
    }

    // MARK: - #70 keyed research adapters

    /// Answers by URL path; records every URL it was asked for.
    final class PathFetcher: ProviderFetching {
        let answers: [String: (Int, String)]
        let asked = Mutex<[URL]>([])
        init(_ answers: [String: (Int, String)]) { self.answers = answers }
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            asked.withLock { $0.append(url) }
            let answer = answers[url.path] ?? (404, "{}")
            return ProviderResponse(status: answer.0, body: Data(answer.1.utf8))
        }
    }

    static func context(_ fetcher: PathFetcher, keys providers: [String]) async throws -> KeyedResearchContext {
        let database = try AstraReport3BackendTests.database(
            providers.map { "INSERT INTO provider_api_keys (provider, api_key) VALUES ('\($0)', 'k-\($0)')" })
        let keys = ResearchProviderKeyService(database: database)
        await keys.hydrateIfNeeded()
        return KeyedResearchContext(fetcher: fetcher, keys: keys, clock: { 1_767_225_600_000 })
    }

    /// Without a key an adapter throws `requireProviderKey`'s message and makes no request.
    @Test func aMissingKeyThrowsBeforeAnyRequest() async throws {
        let fetcher = PathFetcher([:])
        let context = try await Self.context(fetcher, keys: [])
        await #expect(throws: YahooError.self) { _ = try await FinnhubAdapter.quote(context, "AAPL") }
        do {
            _ = try await TwelveDataAdapter.quote(context, "AAPL")
        } catch let error as YahooError {
            #expect(error.message == "TWELVE_DATA_API_KEY not configured")
        }
        #expect(fetcher.asked.withLock { $0.isEmpty })
    }

    /// Twelve Data: the time series reads oldest first, string numbers parse, bad rows drop.
    @Test func twelveDataChartReadsTheSeries() async throws {
        let fetcher = PathFetcher([
            "/time_series": (200, #"""
                {"meta":{"symbol":"SPY","currency":"USD"},"values":[
                 {"datetime":"2025-01-03","close":"110.5"},{"datetime":"bad","close":"1"},
                 {"datetime":"2025-01-02","close":"."},{"datetime":"2025-01-01","close":"100"}]}
                """#),
        ])
        let context = try await Self.context(fetcher, keys: ["twelve_data"])
        let chart = try await TwelveDataAdapter.chart(context, "SPY", range: "1y")
        let points = chart["points"]?.arrayValue?.compactMap(\.objectValue) ?? []
        #expect(points.map { $0["close"] } == [.number(100), .number(110.5)])
        #expect(points.first?["time"] == .number(1_735_689_600_000))
        #expect(chart["currency"] == .string("USD"))
        let url = try #require(fetcher.asked.withLock { $0.first })
        #expect(url.query?.contains("outputsize=260") == true)
        #expect(url.query?.contains("apikey=k-twelve_data") == true)
    }

    /// Twelve Data's `{status: "error"}` envelope is the provider's failure.
    @Test func twelveDataErrorEnvelopeThrows() async throws {
        let fetcher = PathFetcher(["/quote": (200, #"{"status":"error","message":"bad key"}"#)])
        let context = try await Self.context(fetcher, keys: ["twelve_data"])
        do {
            _ = try await TwelveDataAdapter.quote(context, "AAPL")
            Issue.record("an error envelope answered a quote")
        } catch let error as YahooError {
            #expect(error.message == "bad key")
        }
    }

    /// Finnhub: the quote's short keys, and percent ratios read as fractions.
    @Test func finnhubQuoteAndFundamentals() async throws {
        let fetcher = PathFetcher([
            "/api/v1/quote": (200, #"{"c":190.5,"d":1.5,"dp":0.8,"o":189,"h":191,"l":188,"pc":189}"#),
            "/api/v1/stock/metric": (200, #"{"metric":{"peTTM":null,"peBasicExclExtraTTM":28,"netProfitMarginTTM":25}}"#),
        ])
        let context = try await Self.context(fetcher, keys: ["finnhub"])
        let quote = try await FinnhubAdapter.quote(context, "AAPL")
        #expect(quote["price"] == .number(190.5))
        #expect(quote["prevClose"] == .number(189))
        let fundamentals = try await FinnhubAdapter.fundamentals(context, "AAPL")
        #expect(fundamentals["pe"] == .number(28))
        #expect(fundamentals["profitMargin"] == .number(0.25))
        #expect(fundamentals["forwardPE"] == nil)
    }

    /// FMP: fundamentals fail with the core endpoints' HTTP status when both are missing.
    @Test func fmpFundamentalsCarryTheCoreError() async throws {
        let fetcher = PathFetcher(["/stable/profile": (403, "{}"), "/stable/ratios-ttm": (403, "{}")])
        let context = try await Self.context(fetcher, keys: ["fmp"])
        do {
            _ = try await FMPAdapter.fundamentals(context, "AAPL")
            Issue.record("missing fundamentals answered")
        } catch let error as YahooError {
            #expect(error.message == "fmp: no fundamentals (HTTP 403)")
        }
    }

    /// Alpha Vantage: a rate-limit note is a failure, not an empty quote.
    @Test func alphaVantageNoteThrows() async throws {
        let fetcher = PathFetcher(["/query": (200, #"{"Note":"rate limited"}"#)])
        let context = try await Self.context(fetcher, keys: ["alpha_vantage"])
        do {
            _ = try await AlphaVantageAdapter.quote(context, "AAPL")
            Issue.record("a rate-limit note answered a quote")
        } catch let error as YahooError {
            #expect(error.message == "rate limited")
        }
    }

    /// FRED: missing observations (".") drop, the metadata names the series.
    @Test func fredSeriesReadsObservationsAndMetadata() async throws {
        let fetcher = PathFetcher([
            "/fred/series/observations": (200, #"""
                {"observations":[{"date":"2024-01-01","value":"3.1"},{"date":"2024-02-01","value":"."},
                 {"date":"2024-03-01","value":"3.3"}]}
                """#),
            "/fred/series": (200, #"{"seriess":[{"title":"CPI","units_short":"%","frequency":"Monthly"}]}"#),
        ])
        let context = try await Self.context(fetcher, keys: ["fred"])
        let series = try await FREDAdapter.macroSeries(context, "CPIAUCSL", range: "max")
        #expect(series["title"] == .string("CPI"))
        #expect(series["units"] == .string("%"))
        #expect(series["points"]?.arrayValue?.count == 2)
    }

    /// End to end: a benchmark analysis whose chart Yahoo cannot serve falls through to a
    /// keyed provider through the research stack, fetched before the session.
    @Test func benchmarkHistoryFetchesThroughTheResearchStack() async throws {
        let fetcher = PathFetcher([
            "/time_series": (200, #"""
                {"meta":{"symbol":"SPY","currency":"USD"},"values":[
                 {"datetime":"2025-01-03","close":"110"},{"datetime":"2025-01-02","close":"100"}]}
                """#),
        ])
        let database = try AstraReport3BackendTests.database([
            "INSERT INTO provider_api_keys (provider, api_key) VALUES ('twelve_data', 'k')",
        ])
        let keys = ResearchProviderKeyService(database: database)
        let research = ResearchStack(database: database, fetcher: .open(fetcher), keys: keys)
        let plan = try Self.object(Self.benchmarkPlan)
        let result = try await AnalysisFinancialDatasets.withBenchmarks([plan], research: research) {
            try await database.run { session in
                try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
            }
        }
        let rows = result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        #expect(rows.map { $0["close"] } == [.string("100"), .string("110")])
        #expect(result["provenance"]?.objectValue?["provider"] == .string("twelve_data"))
    }
}

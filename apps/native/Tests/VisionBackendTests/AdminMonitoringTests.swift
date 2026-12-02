import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The admin observability routes a corpus cannot pin, and the provider-health routes'
/// Swift-side helpers. `GET /api/admin/endpoints` reports the HTTP app the backend runs
/// in — the TypeScript manifest is its own Express app (the recorder mounts one area's
/// router only, so a recorded corpus would pin the recorder's shape, not the real one) —
/// and `GET /api/admin/metrics/requests` carries the middleware's wall-clock latencies,
/// so both are corpus-exempt and pinned here: the manifest over the live backend, the
/// metrics' aggregation math, and the probe's answer and upsert behavior over stubs.
@Suite struct AdminMonitoringTests {
    private static func database() throws -> (BackendDatabase, URL) {
        let file = try ParityTests.migratedDatabase(seed: [])
        return (BackendDatabase(path: file.path, time: ParityTests.recorderTime), file)
    }

    /// `buildRouteManifest`: the manifest lists every ported route of the live backend,
    /// in registration order and in the Express spelling (`:param`) the TypeScript
    /// scanner produces.
    @Test func manifestListsThePortedRoutesInExpressSpelling() async throws {
        let (database, file) = try Self.database()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let backend = InProcessBackend.live(database: database)
        let transport = RoutingAPITransport(
            backend: backend, fallback: ParityTests.NoFallback(),
            streamFallback: ParityTests.NoFallback())
        let url = try #require(URL(string: "http://127.0.0.1:3001/api/admin/endpoints"))
        let response = try await transport.send(
            APIRequest(method: .get, url: url, headers: [:], body: nil, timeout: 30))
        #expect(response.status == 200)
        let body = try JSONDecoder().decode(JSONValue.self, from: response.body)
        guard case .object(let data)? = body.objectValue?["data"],
            case .array(let items)? = data["items"],
            case .int(let total)? = data["total"]
        else {
            Issue.record("the endpoints answer has no items")
            return
        }
        #expect(total == items.count)
        #expect(total == backend.routes.count)
        let manifest = items.compactMap { item -> (String, String)? in
            guard let method = item.objectValue?["method"]?.stringValue,
                let path = item.objectValue?["path"]?.stringValue
            else { return nil }
            return (method, path)
        }
        #expect(
            manifest.contains { $0.0 == "GET" && $0.1 == "/api/admin/database/tables/:table/rows" })
        #expect(manifest.contains { $0.0 == "POST" && $0.1 == "/api/admin/providers/:provider/probe" })
        #expect(manifest.contains { $0.0 == "GET" && $0.1 == "/api/transactions" })
        let wanted = Set(backend.routes.map { "\($0.method.rawValue) \(InProcessBackend.expressPath($0.segments))" })
        #expect(Set(manifest.map { "\($0.0) \($0.1)" }) == wanted)
    }

    /// `getMetrics`: counts, errors, the rounded error rate, the ceil-index percentiles
    /// and the count-descending sort of the rolling window.
    @Test func metricsAggregateCountsErrorsAndPercentiles() {
        let metrics = AdminRequestMetrics()
        for _ in 0..<3 { metrics.record(routeKey: "GET /api/tags", status: 200, startedMs: 0, finishedMs: 10) }
        metrics.record(routeKey: "GET /api/tags", status: 404, startedMs: 0, finishedMs: 20)
        metrics.record(routeKey: "GET /api/transactions", status: 500, startedMs: 0, finishedMs: 100)
        let rows = metrics.metrics()
        #expect(rows.count == 2)
        #expect(rows[0]["route"] == .string("GET /api/tags"))
        #expect(rows[0]["count"] == .int(4))
        #expect(rows[0]["errors"] == .int(1))
        #expect(rows[0]["error_rate"] == .double(25.0))
        #expect(rows[0]["p50_ms"] == .int(10))
        #expect(rows[0]["p95_ms"] == .int(20))
        #expect(rows[0]["window_minutes"] == .int(15))
        #expect(rows[1]["route"] == .string("GET /api/transactions"))
        #expect(rows[1]["count"] == .int(1))
        #expect(rows[1]["errors"] == .int(1))
        #expect(rows[1]["error_rate"] == .double(100.0))
        #expect(rows[1]["p50_ms"] == .int(100))
        #expect(rows[1]["method"] == .string("GET"))
        #expect(rows[1]["path"] == .string("/api/transactions"))
    }

    /// `percentile` of `requestMetrics.ts`: the ceil index, clamped at the first sample.
    @Test func percentileIsTheCeilIndex() {
        let sorted: [Int64] = [10, 20, 30, 40]
        #expect(AdminRequestMetrics.percentile(sorted, 50) == 20)
        #expect(AdminRequestMetrics.percentile(sorted, 95) == 40)
        #expect(AdminRequestMetrics.percentile([7], 50) == 7)
        #expect(AdminRequestMetrics.percentile([], 50) == nil)
        #expect(AdminRequestMetrics.percentile([5, 5], 50) == 5)
    }

    /// `PROVIDER_DEFINITIONS`' order, kinds and labels, which the health list's order is.
    @Test func definitionsKeepTheTypeScriptOrder() {
        #expect(
            AdminMonitoringArea.definitions.map(\.provider)
                == [
                    "binance", "yahoo", "kinesis", "ecb", "open.er-api", "statbel", "eurostat",
                    "twelve_data", "finnhub", "fmp", "alpha_vantage",
                ])
        #expect(
            AdminMonitoringArea.definitions.map(\.kind)
                == [
                    "price", "price", "price", "fx", "fx", "inflation", "inflation",
                    "research", "research", "research", "research",
                ])
        #expect(AdminMonitoringArea.definitions.first?.label == "Binance")
        #expect(
            AdminMonitoringArea.definitions.first { $0.provider == "open.er-api" }?.label
                == "open.er-api.com")
    }

    /// `probeProvider`: the success answer, the HTTP-error and unreachable messages, the
    /// keyed providers' missing-key message, the unknown provider's forwarded 404, and
    /// the upserts the probe's bookkeeping writes.
    @Test func probeAnswersAndUpserts() async throws {
        let (database, file) = try Self.database()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let keys = ResearchProviderKeyService(database: database)
        let fetcher = ParityTests.StubFetcher(
            stubs: ["https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT": .init(status: 200, body: Data("{}".utf8))]
        )

        func answer(_ provider: String) async throws -> JSONValue {
            let result = try await AdminMonitoringArea.probe(
                provider, database: database, fetcher: fetcher, keys: keys)
            return result.data
        }

        // A successful probe stamps the success and resets the counter.
        let success = try await answer("binance")
        #expect(success.objectValue?["ok"] == .bool(true))
        #expect(success.objectValue?["provider"]?.objectValue?["consecutive_failures"] == .int(0))

        // An HTTP error status is the probe's own message, and the failure counter climbs.
        fetcher.replace([
            "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT":
                .init(status: 500, body: Data("{}".utf8))
        ])
        let httpError = try await answer("binance")
        #expect(httpError.objectValue?["ok"] == .bool(false))
        #expect(httpError.objectValue?["error"] == .string("HTTP 500"))
        #expect(httpError.objectValue?["provider"]?.objectValue?["consecutive_failures"] == .int(1))

        // An unreachable host surfaces as the fetch's own failure text.
        fetcher.replace([:])
        let unreachable = try await answer("statbel")
        #expect(unreachable.objectValue?["ok"] == .bool(false))
        #expect(
            (unreachable.objectValue?["error"]?.stringValue ?? "").hasPrefix(
                "fetch failed: https://bestat.statbel.fgov.be"))

        // A keyed research provider without a key self-throws its env var's message.
        let keyed = try await answer("twelve_data")
        #expect(keyed.objectValue?["error"] == .string("TWELVE_DATA_API_KEY not configured"))
        let fmp = try await answer("fmp")
        #expect(fmp.objectValue?["error"] == .string("FMP_API_KEY not configured"))

        // An unknown provider answers the forwarded generic 404.
        do {
            _ = try await answer("constructor")
            Issue.record("an unknown provider must not probe")
        } catch let error as BackendHTTPError {
            #expect(error.status == 404)
            #expect(error.code == "NOT_FOUND")
            #expect(error.message == "Not Found")
        }

        // The health list merges the stored rows into the definition order.
        let health = try await database.run { session in
            try AdminMonitoringArea.listHealth(session)
        }
        guard case .object(let data)? = health.data.objectValue,
            case .array(let items)? = data["items"]
        else {
            Issue.record("the health answer has no items")
            return
        }
        #expect(items.count == 11)
        #expect(items[0].objectValue?["provider"] == .string("binance"))
        #expect(items[0].objectValue?["consecutive_failures"] == .int(1))
        #expect(items[0].objectValue?["last_error"] == .string("HTTP 500"))
        #expect(items[2].objectValue?["provider"] == .string("kinesis"))
        #expect(items[2].objectValue?["last_success_at"] == .null)
    }
}

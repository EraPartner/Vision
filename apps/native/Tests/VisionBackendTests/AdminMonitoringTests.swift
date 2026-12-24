import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The provider-health routes' Swift-side helpers, and the probe's answer and upsert behavior over
/// stubs.
@Suite struct AdminMonitoringTests {
    private static func database() throws -> (BackendDatabase, URL) {
        let file = try ParityTests.migratedDatabase(seed: [])
        return (BackendDatabase(path: file.path, time: ParityTests.recorderTime), file)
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
            stubs: ["https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT": .init(status: 200, body: "{}")]
        )

        func answer(_ provider: String) async throws -> JSONValue {
            let result = try await AdminMonitoringArea.probe(
                provider, database: database, network: ProviderNetwork(fetcher, database: database), keys: keys)
            return result.data
        }

        // A successful probe stamps the success and resets the counter.
        let success = try await answer("binance")
        #expect(success.objectValue?["ok"] == .bool(true))
        #expect(success.objectValue?["provider"]?.objectValue?["consecutive_failures"] == .int(0))

        // An HTTP error status is the probe's own message, and the failure counter climbs.
        fetcher.replace([
            "https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT":
                ParityTests.Stub(status: 500, body: "{}")
        ])
        let httpError = try await answer("binance")
        #expect(httpError.objectValue?["ok"] == .bool(false))
        #expect(httpError.objectValue?["error"] == .string("HTTP 500"))
        #expect(httpError.objectValue?["provider"]?.objectValue?["consecutive_failures"] == .int(1))

        // An unreachable host surfaces as the fetch's own failure text.
        fetcher.replace([:])
        let unreachable = try await answer("statbel")
        #expect(unreachable.objectValue?["ok"] == .bool(false))
        let unreachableError = unreachable.objectValue?["error"]?.stringValue ?? ""
        #expect(unreachableError.hasPrefix("fetch failed: https://bestat.statbel.fgov.be"))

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
        guard let data = health.data.objectValue,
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

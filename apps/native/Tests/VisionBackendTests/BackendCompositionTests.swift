import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// What every part of the in-process backend gets from its composition (ADR-286): the privacy
/// gate, the shared services, the failure text, and the end of its access at a restore.
@Suite struct BackendCompositionTests {
    typealias Seed = AstraReport3BackendTests

    /// Counts every request that reaches the network and answers it with `body`.
    final class CountingFetcher: ProviderFetching {
        let requests = Mutex<[URL]>([])
        let body: String

        init(body: String = "{}") { self.body = body }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            requests.withLock { $0.append(url) }
            return ProviderResponse(status: 200, body: Data(body.utf8), headers: ["set-cookie": "A1=1"])
        }
        var count: Int { requests.withLock { $0.count } }
    }

    static func settings(_ json: String) -> String {
        "INSERT INTO user_settings (key, value, updated_at) VALUES ('app_settings', vision_jsonb('\(json)'), \(Seed.stamp))"
    }

    // MARK: - The privacy gate

    /// Offline mode and the market-data switch stop every provider the Research screens ask,
    /// whichever service asks, and the screen is told which switch it was.
    @Test(arguments: [
        (#"{"offlineMode":true}"#, "Offline mode is on"),
        (#"{"networkMarketData":false}"#, "The data source is switched off"),
    ])
    func thePrivacySettingsHoldForEveryProvider(settings: String, reason: String) async throws {
        let fetcher = CountingFetcher()
        let database = try Seed.database([
            Self.settings(settings),
            "INSERT INTO provider_api_keys (provider, api_key) VALUES ('twelve_data', 'key-1')",
        ])
        let service = BackendResearchService(dependencies: .init(database: database, fetcher: fetcher))
        func refusal(_ work: () async throws -> some Sendable) async -> String {
            do {
                _ = try await work()
                return "no error"
            } catch DomainError.unavailable(let text) {
                return text
            } catch {
                return "\(error)"
            }
        }
        #expect(await refusal { try await service.marketSearch(query: "Apple") }.hasPrefix(reason))
        #expect(await refusal { try await service.marketQuotes(symbols: ["AAPL"], detail: "") }.hasPrefix(reason))
        #expect(
            await refusal { try await service.marketChart(symbol: "AAPL", range: "1mo", interval: "1d") }
                .hasPrefix(reason))
        #expect(await refusal { try await service.marketNews(symbols: ["AAPL"], count: 5) }.hasPrefix(reason))
        #expect(await refusal { try await service.researchSearch(query: "Apple") }.hasPrefix(reason))
        #expect(
            await refusal { try await service.researchScorecard(symbol: "AAPL", assetClass: nil) }.hasPrefix(reason))
        #expect(
            await refusal { try await service.researchMacroSeries(provider: "eurostat", seriesId: "prc_hicp_midx?geo=BE&coicop=CP00&unit=I15", range: "5y") }
                .hasPrefix(reason))
        #expect(fetcher.count == 0)

        // A request that never left cost no quota and says nothing about a provider's health.
        let (spent, health) = try await database.run { session in
            (
                try session.rows("SELECT count FROM provider_quota", []).count,
                try session.rows("SELECT last_error FROM provider_health WHERE last_error IS NOT NULL", []).count
            )
        }
        #expect(spent == 0 && health == 0)
    }

    /// The macro catalogue is on the Mac, so offline mode leaves its search working.
    @Test func theMacroCatalogueWorksOffline() async throws {
        let fetcher = CountingFetcher()
        let database = try Seed.database([Self.settings(#"{"offlineMode":true}"#)])
        let service = BackendResearchService(dependencies: .init(database: database, fetcher: fetcher))
        let found = try await service.researchMacroSearch(query: "inflation")
        #expect(!found.data.items.isEmpty)
        #expect(fetcher.count == 0)
    }

    // MARK: - Shared services

    /// A key saved in Settings reaches the research services that were built before it, and a
    /// removed one leaves them.
    @Test func aSavedProviderKeyReachesTheOtherServices() async throws {
        let dependencies = InProcessBackend.AppDependencies(
            database: try Seed.database([]), fetcher: CountingFetcher())
        let transport = RoutingAPITransport(backend: .live(dependencies))
        func send(_ method: HTTPMethod, _ body: String?) async throws -> Int {
            let url = try #require(URL(string: "http://127.0.0.1:3001/api/research/provider-keys/twelve_data"))
            return try await transport.send(
                APIRequest(
                    method: method, url: url, headers: body == nil ? [:] : ["Content-Type": "application/json"],
                    body: body.map { Data($0.utf8) })
            ).status
        }
        let before = dependencies.research.isKeyed("twelve_data")
        #expect(try await send(.put, #"{"api_key":"key-1"}"#) == 200)
        #expect(dependencies.research.isKeyed("twelve_data"))
        #expect(try await send(.delete, nil) == 204)
        #expect(dependencies.research.isKeyed("twelve_data") == before)
    }

    // MARK: - Failures

    /// Collects what the backend reports.
    final class RecordingLog: RuntimeLogging {
        let lines = Mutex<[String]>([])
        func log(_ level: String, _ message: String) { lines.withLock { $0.append(message) } }
    }

    /// A failure with no text for the user becomes the generic one, a full disk says so, and an
    /// error that explains itself stays.
    @Test func everyFailureReachesTheScreenWithText() throws {
        func shown(_ error: any Error) -> any Error { ServiceFailure.visible(error, origin: "Test.operation") }

        let unique = DatabaseError(sqliteCode: 2067, message: "UNIQUE constraint failed: accounts.name")
        guard case DomainError.internal? = shown(unique) as? DomainError else {
            Issue.record("a raw database error reached the screen: \(shown(unique))")
            return
        }
        #expect(shown(unique).localizedDescription == DomainError.internalText)
        #expect(shown(DatabaseError(sqliteCode: 13, message: "full")).localizedDescription.contains("disk is full"))
        #expect(shown(DatabaseError(sqliteCode: 5, message: "locked")).localizedDescription.contains("busy"))
        #expect(shown(BackendHTTPError.validation("Name is required")) as? DomainError == .validation("Name is required"))
        #expect(shown(NetworkBlockedError(.offline)).localizedDescription.contains("Offline mode is on"))
        #expect(shown(CancellationError()) is CancellationError)
        #expect(shown(URLError(.timedOut)) is URLError)
    }

    /// The log keeps the reason, without the query of an address: that is where API keys travel.
    @Test func theLogKeepsTheReasonWithoutTheAddressQuery() throws {
        let (log, lines) = (DiagnosticLog(), RecordingLog())
        log.connect(to: lines)
        log.failure("quotes", YahooError("fetch failed: https://api.example.com/v1/quote?symbol=AAPL&apikey=secret"))
        let line = try #require(lines.lines.withLock { $0.first })
        #expect(line.contains("quotes") && line.contains("fetch failed: https://api.example.com/v1/quote?"))
        #expect(!line.contains("secret") && !line.contains("AAPL"))
    }

    // MARK: - The restore

    /// Two database files that take each other's place, as a restore's rename does.
    struct Swap {
        let live: URL
        let restored: URL
        let database: BackendDatabase

        init() throws {
            live = try ParityTests.migratedDatabase(seed: [Self.category("Before")])
            restored = try ParityTests.migratedDatabase(seed: [Self.category("After")])
            database = BackendDatabase(path: live.path)
        }

        private static func category(_ name: String) -> String {
            "INSERT INTO categories (id, general, detail, name) VALUES (900, 'Tests', '\(name)', '\(name)')"
        }

        /// Puts the other file in place and reopens it.
        func swap() async throws {
            await database.suspend()
            let aside = live.deletingLastPathComponent().appendingPathComponent("aside.sqlite3")
            try FileManager.default.moveItem(at: live, to: aside)
            try FileManager.default.moveItem(at: restored, to: live)
            try FileManager.default.moveItem(at: aside, to: restored)
            await database.resume(databasePath: live.path)
        }

        func remove() {
            for file in [live, restored] {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
        }
    }

    /// A service of the screens from before a restore cannot write into the restored file; the
    /// services built for it can, and a rolled-back restore gives the first ones their file back.
    @Test func aServiceStopsAtTheRestoreOfAnotherFile() async throws {
        let files = try Swap()
        defer { files.remove() }
        let before = BackendCategoriesService(dependencies: .init(database: files.database))
        _ = try await before.categoryTree()

        try await files.swap()
        await #expect(throws: CancellationError.self) { try await before.deleteCategoryNode(id: CategoryID(900)) }
        let after = BackendCategoriesService(dependencies: .init(database: files.database))
        #expect(try await after.categoryTree().contains { $0.name == "After" })

        try await files.swap()
        #expect(try await before.categoryTree().contains { $0.name == "Before" })
        await #expect(throws: CancellationError.self) { _ = try await after.categoryTree() }
    }

    /// Work that waits for the network over a restore finds its database gone, also in the tasks
    /// it started; a backup's quiet window on the same file does not end it.
    @Test func pinnedWorkEndsWithItsFile() async throws {
        let files = try Swap()
        defer { files.remove() }
        let database = files.database
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let work = await database.epoch.pin {
            Task {
                for await _ in gate { break }
                return try await database.run { try $0.row("SELECT name FROM categories WHERE id = 900")?.text("name") }
            }
        }
        await database.suspend()
        await database.resume(databasePath: files.live.path)
        #expect(try await database.epoch.pin { try await database.run { _ in true } })

        try await files.swap()
        open.yield()
        await #expect(throws: CancellationError.self) { _ = try await work.value }
    }

    /// The background work starts over on a restored file.
    @Test func backgroundWorkStartsOverOnTheRestoredFile() async throws {
        let files = try Swap()
        defer { files.remove() }
        // Offline, so nothing here waits for the network.
        for file in [files.live, files.restored] {
            let database = BackendDatabase(path: file.path)
            try await database.run { session in
                _ = try session.write(Self.settings(#"{"offlineMode":true,"priceRefresh":"manual"}"#))
                for sql in [
                    AstraReport4BackendTests.recipients,
                    BugSweepAccountsTests.account(1), BugSweepAccountsTests.account(2),
                    BugSweepAccountsTests.transaction(1, "2026-06-01", "-500"),
                    BugSweepAccountsTests.transaction(2, "2026-06-01", "500", account: 2),
                ] { _ = try session.write(sql) }
            }
        }
        let services = InProcessBackend.AppDependencies(database: files.database, fetcher: CountingFetcher())
        let work = BackgroundWork(services: services)
        await work.start()
        func transfersMatched() async throws -> Bool {
            try await files.database.run { session in
                try session.row("SELECT 1 AS done FROM transactions WHERE is_transfer = 1") != nil
            }
        }
        func settles() async throws -> Bool {
            for _ in 0..<200 {
                if try await transfersMatched() { return true }
                try await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        #expect(try await settles())

        try await files.swap()
        #expect(try await settles())
        await work.stop()
    }

    // MARK: - Prices

    /// The launch refresh and the hourly one store the price the provider answered.
    @Test func theBackgroundRefreshStoresTheHoldingsPrices() async throws {
        let database = try Seed.database([
            Seed.investment(id: 1, assetClass: "crypto", price: "1", provider: "binance", providerID: "BTCEUR"),
        ])
        let fetcher = ParityTests.StubFetcher(stubs: [
            "https://data-api.binance.vision/api/v3/ticker/price":
                .init(status: 200, body: #"[{"symbol":"BTCEUR","price":"51234.5"}]"#)
        ])
        let services = InProcessBackend.AppDependencies(database: database, fetcher: fetcher)
        func price() async throws -> Double? {
            try await database.run { session in
                try session.row("SELECT current_price FROM investments WHERE id = 1")?
                    .text("current_price")
            }.map(NumberText.fromString)
        }
        try await WarmupAdapters.effects(services: services).refreshInvestmentPricesOnStartup()
        #expect(try await price() == 51234.5)
        _ = try await database.run { try $0.write("UPDATE investments SET current_price = vision_numeric('1', 18, 6)") }
        try await WarmupAdapters.effects(services: services).refreshActiveHoldingQuotes()
        #expect(try await price() == 51234.5)
    }

    /// Administration shows what the price providers did: a failed request is a failure, and a
    /// refresh the Privacy settings stopped is nothing at all.
    @Test func thePriceProvidersHealthIsWhatHappened() async throws {
        let holding = Seed.investment(id: 1, assetClass: "crypto", price: "1", provider: "binance", providerID: "BTCEUR")
        func health(_ seed: [String], _ stub: ParityTests.Stub) async throws -> (failures: Int64?, error: String?) {
            let database = try Seed.database([holding] + seed)
            let services = InProcessBackend.AppDependencies(
                database: database,
                fetcher: ParityTests.StubFetcher(stubs: ["https://data-api.binance.vision/api/v3/ticker/price": stub]))
            _ = try await PricesArea.refresh(database: database, service: services.prices)
            return try await database.run { session in
                let row = try session.row("SELECT consecutive_failures, last_error FROM provider_health WHERE provider = 'binance'")
                return (try row?.optionalInt64("consecutive_failures"), try row?.optionalText("last_error"))
            }
        }
        let answered = try await health([], .init(status: 200, body: #"[{"symbol":"BTCEUR","price":"5"}]"#))
        #expect(answered.failures == 0 && answered.error == nil)
        let failed = try await health([], .init(status: 503, body: ""))
        #expect(failed.failures == 1 && failed.error == "HTTP 503")
        let offline = try await health([Self.settings(#"{"offlineMode":true}"#)], .init(status: 200, body: "[]"))
        #expect(offline.failures == nil)
    }
}

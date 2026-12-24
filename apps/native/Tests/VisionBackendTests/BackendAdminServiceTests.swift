import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The admin pages over the backend service they use, without the request layer between them.
@Suite struct BackendAdminServiceTests {
    private static func service(_ seed: [String] = []) throws -> BackendAdminService {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        return BackendAdminService(dependencies: .init(database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
    }

    private static let tags = (1...5).map { "INSERT INTO tags (id, slug) VALUES (\($0), 'tag \($0)')" }

    @Test func theTableEditorPagesFiltersAndSorts() async throws {
        let service = try Self.service(Self.tags)
        #expect(try await service.tableSchema("tags").primaryKey == ["id"])
        let sort = TableSort(column: "slug", direction: .desc)
        let first = try await service.tableRows("tags", TableRowsQuery(limit: 3, sort: sort))
        #expect(first.rows.map { $0["slug"]?.stringValue } == ["tag 5", "tag 4", "tag 3"])
        #expect(first.hasMore)
        let second = try await service.tableRows("tags", TableRowsQuery(limit: 3, cursor: first.nextCursor, sort: sort))
        #expect(second.rows.map { $0["slug"]?.stringValue } == ["tag 2", "tag 1"])
        #expect(!second.hasMore)
        let filtered = try await service.tableRows(
            "tags", TableRowsQuery(filters: [TableFilter(column: "slug", value: "G 2")]))
        #expect(filtered.rows.map { $0["slug"]?.stringValue } == ["tag 2"])
        await #expect(throws: DomainError.self) { try await service.tableRows("tags; DROP TABLE tags", TableRowsQuery()) }
    }

    @Test func aBatchOfChangesIsPreviewedThenSavedAsOne() async throws {
        let service = try Self.service(Self.tags)
        let rows = try await service.tableRows("tags", TableRowsQuery()).rows
        let changes: [TableChange] = [
            .insert(values: ["slug": .string("new")]),
            .update(pk: ["id": .int(1)], xmin: rows[0]["__xmin"], set: ["slug": .string("renamed")]),
            .delete(pk: ["id": .int(2)], xmin: rows[1]["__xmin"]),
        ]
        let preview = try await service.mutateTable("tags", changes: changes, dryRun: true)
        #expect(preview.statements?.map(\.op) == ["insert", "update", "delete"])
        #expect(try await service.tableRows("tags", TableRowsQuery()).rows.count == 5)
        #expect(try await service.mutateTable("tags", changes: changes, dryRun: false).applied == 3)
        let names = try await service.tableRows("tags", TableRowsQuery()).rows.compactMap { $0["slug"]?.stringValue }
        #expect(Set(names) == ["renamed", "tag 3", "tag 4", "tag 5", "new"])
        // The versions the changes were made against are gone, so nothing of the batch is saved.
        await #expect(throws: DomainError.self) {
            try await service.mutateTable(
                "tags",
                changes: [
                    .insert(values: ["slug": .string("lost")]),
                    .update(pk: ["id": .int(1)], xmin: rows[0]["__xmin"], set: ["slug": .string("again")]),
                ], dryRun: false)
        }
        #expect(try await service.tableRows("tags", TableRowsQuery()).rows.count == 5)
    }

    /// The statistics and the vacuum share what the app remembers of its maintenance.
    @Test func aVacuumShowsInTheStatistics() async throws {
        let service = try Self.service(Self.tags)
        #expect(try await service.databaseStats().tables.allSatisfy { $0.lastVacuum == nil })
        #expect(try await service.vacuum(table: "tags").vacuumed == "tags")
        let stats = try await service.databaseStats()
        #expect(stats.tables.first { $0.tableName == "tags" }?.lastVacuum != nil)
        let summary = try await service.databaseSummary()
        #expect(summary.tableCount == stats.tables.count && summary.tableCount > 10)
        #expect(summary.size == stats.dbSize)
    }

    @Test func aProbeOfASourceIsStoredWithItsHealth() async throws {
        let service = try Self.service()
        #expect(try await service.providerHealth().allSatisfy { $0.updatedAt == nil })
        let probe = try await service.probeProvider("ecb")
        #expect(!probe.ok)
        let stored = try await service.providerHealth().first { $0.provider == "ecb" }
        #expect(stored?.consecutiveFailures == 1)
        #expect(stored?.lastError == probe.error)
    }

    // MARK: - The operations

    /// Every call of a screen's service counts, under its area and method name.
    @Test func theCallsOfAServiceAreCounted() async throws {
        let service = try Self.service(Self.tags)
        func calls(_ operation: String) async throws -> (calls: Int, errors: Int) {
            let metric = try await service.operationMetrics().first { $0.id == "Admin.\(operation)" }
            return (metric?.calls ?? 0, metric?.errors ?? 0)
        }
        let before = try await calls("vacuum")
        _ = try await service.vacuum(table: "tags")
        _ = try? await service.vacuum(table: "nope")
        let after = try await calls("vacuum")
        #expect(after.calls - before.calls >= 2)
        #expect(after.errors - before.errors >= 1)
    }

    @Test func theWindowIsFifteenMinutes() throws {
        let clock = TestClockDate()
        let metrics = OperationMetrics(now: { clock.now })
        for milliseconds in [90.0, 10, 50, 30, 70] {
            metrics.record(area: "Tags", operation: "tags", failed: milliseconds == 90, milliseconds: milliseconds)
        }
        clock.advance(minutes: 1)
        metrics.record(area: "Accounts", operation: "accounts", failed: false, milliseconds: 5)
        let listed = metrics.operations()
        #expect(listed.map(\.id) == ["Tags.tags", "Accounts.accounts"])
        let tags = try #require(listed.first)
        #expect(tags.calls == 5 && tags.errors == 1)
        #expect(tags.p50Ms == 50 && tags.p95Ms == 90)
        #expect(tags.errorPercent == 20)
        clock.advance(minutes: 14)
        let later = metrics.operations()
        #expect(later.map(\.id) == ["Accounts.accounts", "Tags.tags"])
        #expect(later.map(\.calls) == [1, 0])
        #expect(later[1].p50Ms == nil && later[1].errorPercent == nil)
    }

    @Test func aCancelledCallIsNotCounted() async throws {
        let metrics = OperationMetrics()
        await #expect(throws: CancellationError.self) {
            try await metrics.measure(service: "BackendTagsService", operation: "tags()") { throw CancellationError() }
        }
        #expect(metrics.operations().isEmpty)
        await #expect(throws: DomainError.self) {
            try await metrics.measure(service: "NativeTagsService", operation: "createTag(_:)") {
                throw DomainError.conflict("exists")
            }
        }
        #expect(metrics.operations().map(\.id) == ["Tags.createTag"])
        #expect(metrics.operations().first?.errors == 1)
    }
}

/// A clock a test moves by hand.
private final class TestClockDate: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { date.withLock { $0 } }
    func advance(minutes: Double) { date.withLock { $0 += minutes * 60 } }
}

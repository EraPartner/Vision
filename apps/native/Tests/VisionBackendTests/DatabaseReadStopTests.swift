import Dispatch
import Foundation
import Synchronization
import Testing
import VisionNativeCore
import VisionNativeTestSupport

@testable import VisionBackend

/// List-74 #45 and #61: the database works on its own thread, and a read nobody waits for stops.
@Suite struct DatabaseReadStopTests {
    /// Minutes of work for SQLite, in one statement.
    private static let endless =
        "WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 2000000000) SELECT count(*) AS c FROM n"
    private static let short =
        "WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 200000) SELECT count(*) AS c FROM n"

    private static func database() throws -> BackendDatabase {
        BackendDatabase(path: try ParityTests.migratedDatabase(seed: []).path, time: ParityTests.recorderTime)
    }

    private static func cancelCurrentTask() { withUnsafeCurrentTask { $0?.cancel() } }

    private static func tagNames(_ database: BackendDatabase) async throws -> Int {
        try await database.run { try $0.rows("SELECT slug FROM tags").count }
    }

    /// More databases block at once than the shared pool has threads; other work still runs. The
    /// wait has a bound only so that a held pool ends in a failure: under the ThreadSanitizer the
    /// releasing task stands in line behind the other tests for minutes.
    @Test func aBlockedDatabaseLeavesTheSharedPoolFree() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount + 2
        let gate = DispatchSemaphore(value: 0)
        let entered = Counter()
        let databases = try (0..<count).map { _ in try Self.database() }
        let freed = try await withThrowingTaskGroup(of: Bool.self) { group in
            for database in databases {
                group.addTask {
                    try await database.run { _ in
                        entered.add()
                        return gate.wait(timeout: .now() + .seconds(600)) == .success
                    }
                }
            }
            group.addTask {
                // Runs on the shared pool while every database holds its own thread.
                _ = await becomesTrue(within: .seconds(600)) { entered.value >= count }
                for _ in 0..<count { gate.signal() }
                return true
            }
            return try await group.reduce(true) { $0 && $1 }
        }
        #expect(freed)
    }

    @Test func aCancelledReadStopsInsideALongStatement() async throws {
        let database = try Self.database()
        let started = AsyncStream<Void>.makeStream()
        let read = Task {
            try await database.read { session in
                started.continuation.yield()
                return try session.rows(Self.endless).count
            }
        }
        for await _ in started.stream { break }
        read.cancel()
        await #expect(throws: CancellationError.self) { try await read.value }
        // The connection serves the next request, long or short, as before.
        #expect(try await database.read { try $0.rows(Self.short).count } == 1)
        #expect(try await database.run { try $0.rows(Self.short).count } == 1)
    }

    @Test func aReadCancelledInTheQueueNeverStarts() async throws {
        let database = try Self.database()
        let ran = Counter()
        let read = Task {
            Self.cancelCurrentTask()
            try await database.read { _ in ran.add() }
        }
        await #expect(throws: CancellationError.self) { try await read.value }
        #expect(ran.value == 0)
    }

    /// A stopped statement whose error the body swallows gives no answer and starts no write.
    @Test func aSwallowedStopGivesNoAnswerAndNoWrite() async throws {
        let database = try Self.database()
        let read = Task {
            try await database.read { session in
                Self.cancelCurrentTask()
                let rows = (try? session.rows(Self.short)) ?? []
                _ = try? session.rows("INSERT INTO tags (slug) VALUES ('swallowed')")
                return rows.count
            }
        }
        await #expect(throws: CancellationError.self) { try await read.value }
        #expect(try await Self.tagNames(database) == 0)
    }

    /// From its first write on, a body runs to its end.
    @Test func aBodyThatHasWrittenIsNotStopped() async throws {
        let database = try Self.database()
        let written = Task {
            try await database.read { session in
                try session.rows("INSERT INTO tags (slug) VALUES ('first')")
                Self.cancelCurrentTask()
                let rows = try session.rows(Self.short).count
                try session.rows("INSERT INTO tags (slug) VALUES ('second')")
                return rows
            }
        }
        #expect(try await written.value == 1)
        let transaction = Task {
            try await database.read { session in
                try session.transaction {
                    Self.cancelCurrentTask()
                    try session.rows("INSERT INTO tags (slug) VALUES ('third')")
                }
            }
        }
        _ = try await transaction.value
        #expect(try await Self.tagNames(database) == 3)
    }

    /// `run` ignores cancellation, as before: a save survives leaving its screen.
    @Test func aCancelledRunStillWrites() async throws {
        let database = try Self.database()
        let save = Task {
            Self.cancelCurrentTask()
            try await database.run { _ = try $0.rows("INSERT INTO tags (slug) VALUES ('kept')") }
        }
        try await save.value
        #expect(try await Self.tagNames(database) == 1)
    }

    /// The answer of a stopped read is not kept for the next one.
    @Test func aStoppedReadLeavesNoCachedAnswer() async throws {
        let database = try Self.database()
        let memo = ResponseMemo<Int>()
        let read = Task {
            try await database.read { session in
                let now = session.currentInstant().ms
                return memo.resolve(key: "k", ttlMs: nil, nowMs: now, stamp: nil) {
                    Self.cancelCurrentTask()
                    return (try? session.rows(Self.short).count) ?? -1
                }
            }
        }
        await #expect(throws: CancellationError.self) { try await read.value }
        #expect(memo.resolve(key: "k", ttlMs: nil, nowMs: 0, stamp: nil) { 1 } == 1)
    }

    /// The service reads the screens drop when cancelled answer with a `CancellationError`.
    @Test func aCancelledScreenReadIsACancellation() async throws {
        let service = BackendHomeService(database: try Self.database(), caches: BackendResponseCaches())
        let eur = try #require(CurrencyCode(rawValue: "EUR"))
        let read = Task {
            Self.cancelCurrentTask()
            return try await service.homeNetWorth(currency: eur)
        }
        await #expect(throws: CancellationError.self) { try await read.value }
    }
}

private final class Counter: Sendable {
    private let count = Atomic<Int>(0)
    var value: Int { count.load(ordering: .sequentiallyConsistent) }
    func add() { count.add(1, ordering: .sequentiallyConsistent) }
}

import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The response caches of ADR-273 and ADR-302: the stamp, the TTL and the entry limit.
@Suite struct ResponseMemoTests {
    /// A stamp a test controls, like the session's (connection identity, changed rows).
    private final class StampBox: Sendable {
        let changes = Mutex<Int64>(0)
        /// A connection serial of its own, as each opened connection gets.
        let serial = UInt64.random(in: 1...UInt64.max)

        func bump() { changes.withLock { $0 += 1 } }

        var stamp: BackendChangeStamp {
            BackendChangeStamp(connection: serial, changes: changes.withLock { $0 })
        }
    }

    /// A wall clock that a test moves.
    private final class Clock: Sendable {
        let ms: Mutex<Int64>
        init(noonOf day: String) { ms = Mutex(Int64(PriceHistory.noon(day))) }
        func advance(hours: Int64) { ms.withLock { $0 += hours * 3_600_000 } }
    }

    /// ADR-302: results that the forecast and the digest keep for themselves drop no cached
    /// answer, and neither does time within a day. Data, a rollback and a new day do.
    @Test func theStampMovesWithTheDataAndTheDay() async throws {
        typealias R4 = AstraReport4BackendTests
        let clock = Clock(noonOf: "2026-01-15")
        let file = try ParityTests.migratedDatabase(
            seed: [R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2025-12-01", amount: "-10")])
        let database = BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: clock.ms.withLock { $0 }) })
        func stamp() async throws -> BackendChangeStamp { try await database.run { $0.changeStamp() } }

        let first = try await stamp()
        let written = try await database.run { session in
            let before = session.connection.totalChanges
            _ = try CashflowForecast.computeMonth(session, options: .init())
            _ = try session.write("UPDATE insight_digest_state SET undismissed_count = 0")
            return session.connection.totalChanges - before
        }
        #expect(written > 1)
        clock.advance(hours: 6)
        #expect(try await stamp() == first)

        try await database.run { _ = try $0.write("UPDATE transactions SET comment = 'x' WHERE id = 1") }
        let second = try await stamp()
        #expect(second != first)
        struct Undo: Error {}
        let inside = Mutex<BackendChangeStamp?>(nil)
        await #expect(throws: Undo.self) {
            try await database.run { session in
                try session.transaction {
                    _ = try session.write("UPDATE transactions SET comment = 'y' WHERE id = 1")
                    inside.withLock { $0 = session.changeStamp() }
                    throw Undo()
                }
            }
        }
        let third = try await stamp()
        #expect(third != second && third != inside.withLock { $0 })
        clock.advance(hours: 12)
        #expect(try await stamp() != third)
    }

    @Test func aFreshEntryAnswersWithinItsTtl() throws {
        let memo = ResponseMemo<Int>()
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 41
        }
        let resolved1 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1_000, stamp: nil, load)
        #expect(resolved1 == 41)
        let resolved2 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 60_999, stamp: nil, load)
        #expect(resolved2 == 41)
        #expect(loads.withLock { $0 } == 1)
        let resolved3 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 61_001, stamp: nil, load)
        #expect(resolved3 == 41)
        #expect(loads.withLock { $0 } == 2)
    }

    @Test func aNilTtlNeverExpires() throws {
        let memo = ResponseMemo<Int>()
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 7
        }
        let resolved4 = try memo.resolve(key: "a", ttlMs: nil, nowMs: 0, stamp: nil, load)
        #expect(resolved4 == 7)
        let resolved5 = try memo.resolve(key: "a", ttlMs: nil, nowMs: 1_000_000_000, stamp: nil, load)
        #expect(resolved5 == 7)
        #expect(loads.withLock { $0 } == 1)
    }

    @Test func aWriteBumpsTheStampAndRecomputes() throws {
        let memo = ResponseMemo<Int>()
        let stamps = StampBox()
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 5
        }
        let resolved6 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: stamps.stamp, load)
        #expect(resolved6 == 5)
        let resolved7 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: stamps.stamp, load)
        #expect(resolved7 == 5)
        #expect(loads.withLock { $0 } == 1)
        stamps.bump()
        let resolved8 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 2, stamp: stamps.stamp, load)
        #expect(resolved8 == 5)
        #expect(loads.withLock { $0 } == 2)
    }

    @Test func aReopenedConnectionInvalidatesEveryEntry() throws {
        let memo = ResponseMemo<Int>()
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 3
        }
        let first = StampBox()
        let second = StampBox()
        let resolved9 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: first.stamp, load)
        #expect(resolved9 == 3)
        let resolved10 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: second.stamp, load)
        #expect(resolved10 == 3)
        #expect(loads.withLock { $0 } == 2)
    }

    @Test func aFailedLoadIsNotCached() throws {
        let memo = ResponseMemo<Int>()
        struct Boom: Error {}
        #expect(throws: Boom.self) {
            _ = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: nil) { throw Boom() }
        }
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 9
        }
        let resolved11 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: nil, load)
        #expect(resolved11 == 9)
        #expect(loads.withLock { $0 } == 1)
    }

    @Test func theOldestSettledEntryIsEvictedPastTheLimit() throws {
        let memo = ResponseMemo<Int>(maxEntries: 2)
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 3
        }
        let closure101 = memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: nil) { 1 }
        #expect(closure101 == 1)
        let closure102 = memo.resolve(key: "b", ttlMs: 60_000, nowMs: 0, stamp: nil) { 2 }
        #expect(closure102 == 2)
        let resolved12 = try memo.resolve(key: "c", ttlMs: 60_000, nowMs: 0, stamp: nil, load)
        #expect(resolved12 == 3)
        let resolved13 = try memo.resolve(key: "b", ttlMs: 60_000, nowMs: 1, stamp: nil, load)
        #expect(resolved13 == 2)
        let resolved14 = try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: nil, load)
        #expect(resolved14 == 3)
        #expect(loads.withLock { $0 } == 2)
    }

    @Test func distinctKeysLoadSeparately() throws {
        let memo = ResponseMemo<Int>()
        let closure103 = memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: nil) { 1 }
        #expect(closure103 == 1)
        let closure104 = memo.resolve(key: "b", ttlMs: 60_000, nowMs: 0, stamp: nil) { 2 }
        #expect(closure104 == 2)
    }
}

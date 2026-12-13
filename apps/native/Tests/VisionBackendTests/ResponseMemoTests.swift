import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The response caches of ADR-273: the TTL, the write stamp and the entry limit.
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

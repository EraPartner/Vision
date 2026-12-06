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

        func bump() { changes.withLock { $0 += 1 } }

        var stamp: BackendChangeStamp {
            BackendChangeStamp(connection: ObjectIdentifier(self), changes: changes.withLock { $0 })
        }
    }

    @Test func aFreshEntryAnswersWithinItsTtl() throws {
        let memo = ResponseMemo<Int>()
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 41
        }
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1_000, stamp: nil, load) == 41)
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 60_999, stamp: nil, load) == 41)
        #expect(loads.withLock { $0 } == 1)
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 61_001, stamp: nil, load) == 41)
        #expect(loads.withLock { $0 } == 2)
    }

    @Test func aNilTtlNeverExpires() throws {
        let memo = ResponseMemo<Int>()
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 7
        }
        #expect(try memo.resolve(key: "a", ttlMs: nil, nowMs: 0, stamp: nil, load) == 7)
        #expect(try memo.resolve(key: "a", ttlMs: nil, nowMs: 1_000_000_000, stamp: nil, load) == 7)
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
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: stamps.stamp, load) == 5)
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: stamps.stamp, load) == 5)
        #expect(loads.withLock { $0 } == 1)
        stamps.bump()
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 2, stamp: stamps.stamp, load) == 5)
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
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: first.stamp, load) == 3)
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: second.stamp, load) == 3)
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
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: nil, load) == 9)
        #expect(loads.withLock { $0 } == 1)
    }

    @Test func theOldestSettledEntryIsEvictedPastTheLimit() throws {
        let memo = ResponseMemo<Int>(maxEntries: 2)
        let loads = Mutex(0)
        func load() throws -> Int {
            loads.withLock { $0 += 1 }
            return 3
        }
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: nil) { 1 } == 1)
        #expect(try memo.resolve(key: "b", ttlMs: 60_000, nowMs: 0, stamp: nil) { 2 } == 2)
        #expect(try memo.resolve(key: "c", ttlMs: 60_000, nowMs: 0, stamp: nil, load) == 3)
        #expect(try memo.resolve(key: "b", ttlMs: 60_000, nowMs: 1, stamp: nil, load) == 2)
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 1, stamp: nil, load) == 3)
        #expect(loads.withLock { $0 } == 2)
    }

    @Test func distinctKeysLoadSeparately() throws {
        let memo = ResponseMemo<Int>()
        #expect(try memo.resolve(key: "a", ttlMs: 60_000, nowMs: 0, stamp: nil) { 1 } == 1)
        #expect(try memo.resolve(key: "b", ttlMs: 60_000, nowMs: 0, stamp: nil) { 2 } == 2)
    }
}

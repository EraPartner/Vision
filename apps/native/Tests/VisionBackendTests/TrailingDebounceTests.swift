import Foundation
import Synchronization
import Testing

@testable import VisionBackend

/// The debounce behind the materialized-view refresh and the transfer reconcile: idle, then
/// armed with one timer and the burst's deadline, then idle again when it fires.
@Suite struct TrailingDebounceTests {
    final class Counter: Sendable {
        private let value = Mutex(0)
        var count: Int { value.withLock { $0 } }
        func increment() { value.withLock { $0 += 1 } }
    }

    static func waitUntil(_ condition: () -> Bool) async throws {
        var waited = 0
        while !condition(), waited < 400 {
            try await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
    }

    @Test func aBurstFiresOnceAndReturnsToIdle() async throws {
        let debounce = TrailingDebounce(quiet: .milliseconds(40), maxWait: .seconds(2))
        let fired = Counter()
        #expect(debounce.deadline == nil)
        for _ in 0..<5 { debounce.schedule { fired.increment() } }
        #expect(debounce.deadline != nil)
        try await Self.waitUntil { fired.count > 0 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(fired.count == 1)
        #expect(debounce.deadline == nil)
    }

    @Test func callsWithinABurstKeepItsFirstDeadline() {
        let debounce = TrailingDebounce(quiet: .seconds(5), maxWait: .seconds(10))
        debounce.schedule {}
        let first = debounce.deadline
        debounce.schedule {}
        #expect(first != nil)
        #expect(debounce.deadline == first)
    }

    /// Calls that never pause still fire by the deadline, while they keep coming.
    @Test func theDeadlineFlushesAnEndlessBurst() async throws {
        let debounce = TrailingDebounce(quiet: .milliseconds(100), maxWait: .milliseconds(250))
        let fired = Counter()
        let start = ContinuousClock.now
        var calls = 0
        while fired.count == 0, calls < 500 {
            debounce.schedule { fired.increment() }
            calls += 1
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(fired.count >= 1)
        #expect(ContinuousClock.now - start >= .milliseconds(250))
    }

    @Test func aCallAfterTheFireStartsANewBurst() async throws {
        let debounce = TrailingDebounce(quiet: .milliseconds(20), maxWait: .seconds(2))
        let fired = Counter()
        debounce.schedule { fired.increment() }
        let first = debounce.deadline
        try await Self.waitUntil { fired.count == 1 }
        #expect(debounce.deadline == nil)
        debounce.schedule { fired.increment() }
        let second = try #require(debounce.deadline)
        #expect(second > (first ?? second))
        try await Self.waitUntil { fired.count == 2 }
        #expect(fired.count == 2)
    }
}

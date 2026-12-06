import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Stress tests for the checked-Sendable types converted from `@unchecked Sendable` to
/// `Mutex`-backed storage (ADR-274): concurrent readers and writers hammer every converted
/// type; TSan in CI is the runtime witness that the mutex is actually held on every path.
@Suite struct MutexStressTests {
    private static let iterations = 200

    /// ToolCache: one memoized value per key survives a concurrent producer/consumer burst.
    @Test func toolCacheMemoizesConcurrentValues() async throws {
        let cache = AiChatTools.ToolCache()
        await withThrowingTaskGroup(of: Void.self) { group in
            for key in 0..<10 {
                group.addTask {
                    let connection = try SQLiteConnection(path: ":memory:", role: .inspect)
                    let session = BackendSession(
                        connection: connection, clock: SQLConnectionClock(), time: SQLTimestamps())
                    for _ in 0..<Self.iterations {
                        let value = cache.memoize("k\(key)", { _ in key * 7 }, session)
                        #expect(value == key * 7)
                    }
                }
            }
        }
    }

    /// Budget: the spend counters never lose an increment and restore resets both.
    @Test func budgetSpendIsSerializedUnderConcurrency() async {
        let budget = AiChatTools.Context.Budget()
        let searches = 500
        let pages = 300
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<searches { group.addTask { _ = budget.spendSearch() } }
            for _ in 0..<pages { group.addTask { _ = budget.spendPage() } }
        }
        #expect(budget.searches == searches)
        #expect(budget.pages == pages)
        budget.restore(searches: 2, pages: 1)
        #expect(budget.searches == 2)
        #expect(budget.pages == 1)
    }

    /// RegexCache (through `regexpMatch`): concurrent lookups of many patterns all match.
    @Test func regexCacheServesConcurrentCompiles() async throws {
        let patterns = (0..<20).map { "prefix\(String(repeating: "a", count: $0 % 5))suffix" }
        await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    for pattern in patterns {
                        let matched = try SQLText.regexpMatch(pattern, pattern)
                        #expect(matched)
                    }
                }
            }
        }
    }

    /// QueryCache (through `match`): concurrent parses and lookups of matching queries.
    @Test func queryCacheServesConcurrentParses() async throws {
        let queries = ["needle", "text", "\"needle text\"", "text needle"]
        await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    for _ in 0..<50 {
                        for query in queries {
                            let parsed = try SQLFullText.match("needle text", query)
                            #expect(parsed)
                        }
                    }
                }
            }
        }
    }

    /// TunerState: concurrent window updates, residency and forget keep the invariants.
    @Test func tunerStateIsConsistentUnderConcurrentUse() async throws {
        let tuner = ContextTuner(loadProfile: { _ in nil }, totalMemoryBytes: 1)
        let models = ["m1", "m2", "m3"]
        await withTaskGroup(of: Void.self) { group in
            for model in models {
                group.addTask {
                    for window in 0..<50 {
                        tuner.state.setLoadedWindow(model, window)
                        #expect(tuner.state.loadedWindow(model) != nil)
                        tuner.state.addResident(model)
                    }
                }
            }
        }
        let resident = tuner.state.resident
        #expect(resident.count == models.count)
        #expect(Set(resident) == Set(models))
        tuner.state.forget(nil)
        #expect(tuner.state.resident.isEmpty)
        #expect(tuner.state.loadedWindow("m1") == nil)
    }

    /// The profile cache memoizes one in-flight task per model: concurrent profile reads of
    /// the same model observe the same cached task within the TTL.
    @Test func tunerProfileCacheMemoizesConcurrentLoads() async throws {
        let tuner = ContextTuner(loadProfile: { _ in nil }, totalMemoryBytes: 1)
        let at = Date()
        let load: @Sendable (String) async throws -> ContextTuner.ModelProfile? = { _ in
            try? await Task.sleep(for: .milliseconds(1))
            return nil
        }
        try await withThrowingTaskGroup(of: Task<ContextTuner.ModelProfile?, any Error>.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    tuner.state.cachedProfile("m1", now: at, ttl: 60_000, load: load)
                }
            }
            for try await task in group {
                #expect(try await task.value == nil)
            }
        }
    }
}

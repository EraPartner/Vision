import Foundation
import Synchronization
import VisionNativeCore

/// The calls of every service operation since the launch, kept in one-minute buckets, for the
/// Endpoints page and the error rate of the admin overview. `BackendDatabaseService.perform`
/// records each call the app makes.
final class OperationMetrics: Sendable {
    static let shared = OperationMetrics()

    static let windowMinutes = 15
    /// The latencies kept per operation and minute; the calls after them still count.
    static let samplesPerMinute = 1000

    private struct Key: Hashable {
        let area: String
        let operation: String
    }

    private struct Minute {
        var calls = 0
        var errors = 0
        var latencies: [Double] = []
    }

    private let minutes: Mutex<[Key: [Int: Minute]]> = Mutex([:])
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    /// Runs `body` as one call of the service's method `operation`, named as `#function` names it.
    /// A cancelled call has no outcome to count.
    func measure<Value: Sendable>(
        service: String, operation: String, _ body: @Sendable () async throws -> Value
    ) async throws -> Value {
        let clock = ContinuousClock()
        let start = clock.now
        func record(failed: Bool) {
            self.record(
                area: ServiceCallEvent.area(of: service), operation: String(operation.prefix { $0 != "(" }),
                failed: failed, milliseconds: (clock.now - start) / .milliseconds(1))
        }
        do {
            let value = try await body()
            record(failed: false)
            return value
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            record(failed: true)
            throw error
        }
    }

    func record(area: String, operation: String, failed: Bool, milliseconds: Double) {
        let current = minute(of: now())
        minutes.withLock { minutes in
            let key = Key(area: area, operation: operation)
            var stored = (minutes[key] ?? [:]).filter { Self.isInWindow($0.key, at: current) }
            stored[current, default: Minute()].calls += 1
            if failed { stored[current, default: Minute()].errors += 1 }
            if stored[current, default: Minute()].latencies.count < Self.samplesPerMinute {
                stored[current, default: Minute()].latencies.append(milliseconds)
            }
            minutes[key] = stored
        }
    }

    /// Every operation called since the launch with its calls of the last 15 minutes, the most
    /// called first.
    func operations() -> [OperationMetric] {
        let current = minute(of: now())
        let stored = minutes.withLock { $0 }
        return stored.map { key, minutes in
            let window = minutes.filter { Self.isInWindow($0.key, at: current) }.values
            let latencies = window.flatMap(\.latencies).sorted()
            return OperationMetric(
                area: key.area, operation: key.operation, calls: window.reduce(0) { $0 + $1.calls },
                errors: window.reduce(0) { $0 + $1.errors }, p50Ms: Self.percentile(latencies, 0.5),
                p95Ms: Self.percentile(latencies, 0.95))
        }
        .sorted { ($1.calls, $0.area, $0.operation) < ($0.calls, $1.area, $1.operation) }
    }

    /// The smallest sample that `share` of all samples do not exceed.
    static func percentile(_ sorted: [Double], _ share: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        return sorted[max(0, Int((share * Double(sorted.count)).rounded(.up)) - 1)]
    }

    private func minute(of date: Date) -> Int { Int((date.timeIntervalSince1970 / 60).rounded(.down)) }

    private static func isInWindow(_ minute: Int, at current: Int) -> Bool { minute > current - windowMinutes }
}

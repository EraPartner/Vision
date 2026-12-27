import Foundation
public import Observation

/// The admin-mode service-call log (ADR-278): the calls in flight, the newest finished calls and
/// their metrics, in memory only. Fed by `ServiceCallLog`; nothing is persisted.
@MainActor @Observable public final class ServiceCallLogModel: Sendable {
    public enum Tab: String, CaseIterable, Sendable { case calls, metrics }

    public struct OperationStats: Equatable, Sendable, Identifiable {
        public let key: String
        public let count: Int
        public let errorCount: Int
        public let p50: Double
        public let p95: Double
        public var id: String { key }
    }

    public static let ringCapacity = 200
    public static let slowThresholdMs = 1000.0

    public var isOpen = false
    public var tab: Tab = .calls
    public var filter = ""
    public var selectedID: UInt64?
    /// Finished calls, newest first, at most `ringCapacity`.
    public private(set) var log: [ServiceCallEvent] = []
    /// Calls still running, newest first.
    public private(set) var inFlight: [ServiceCallEvent] = []
    /// The operations that have succeeded at least once. Operation keys are a closed set (one per
    /// service method or client operation), so this stays small without a cap.
    public private(set) var answered: Set<String> = []

    public init() {}

    public func toggle() { isOpen.toggle() }

    public func record(_ event: ServiceCallEvent) {
        inFlight.removeAll { $0.id == event.id }
        if event.outcome == .inFlight {
            inFlight.insert(event, at: 0)
        } else {
            log.insert(event, at: 0)
            if log.count > Self.ringCapacity { log.removeLast(log.count - Self.ringCapacity) }
            if event.outcome == .success { answered.insert(event.key) }
        }
        if let selectedID, !log.contains(where: { $0.id == selectedID }),
            !inFlight.contains(where: { $0.id == selectedID })
        {
            self.selectedID = nil
        }
    }

    /// Records every event of `log` until the calling task is cancelled.
    public func follow(_ log: ServiceCallLog) async {
        for await event in log.events { record(event) }
    }

    /// `BackgroundQueryIndicator`'s predicate: a call is running for an operation that has
    /// answered before, so its data is already on screen. A cold first load is left to the screen.
    public var isRefreshingShownData: Bool {
        inFlight.contains { answered.contains($0.key) }
    }

    public func reset() {
        log = []
        inFlight = []
        answered = []
        selectedID = nil
    }

    /// The call list: in-flight first, then finished calls, filtered by a case-insensitive
    /// substring of the service or operation.
    public var visibleEvents: [ServiceCallEvent] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return inFlight + log }
        return (inFlight + log).filter { $0.key.lowercased().contains(needle) }
    }

    public var selectedEvent: ServiceCallEvent? {
        guard let selectedID else { return nil }
        return inFlight.first { $0.id == selectedID } ?? log.first { $0.id == selectedID }
    }

    public var totalCalls: Int { log.count }
    public var errorCount: Int { log.filter(\.isFailure).count }
    public var errorRate: Double { totalCalls == 0 ? 0 : Double(errorCount) / Double(totalCalls) }

    public var slowCalls: [ServiceCallEvent] {
        log.filter { $0.outcome == .success && ($0.durationMs ?? 0) >= Self.slowThresholdMs }
    }

    /// Count descending, nearest-rank p50/p95 without interpolation, top 20.
    public var topOperations: [OperationStats] {
        var durations: [String: [Double]] = [:]
        var errors: [String: Int] = [:]
        var order: [String] = []
        for event in log {
            if event.isFailure { errors[event.key, default: 0] += 1 }
            guard let duration = event.durationMs else { continue }
            if durations[event.key] == nil { order.append(event.key) }
            durations[event.key, default: []].append(duration)
        }
        let stats = order.map { key -> OperationStats in
            let sorted = (durations[key] ?? []).sorted()
            func rank(_ fraction: Double) -> Double {
                sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))]
            }
            return OperationStats(
                key: key, count: sorted.count, errorCount: errors[key] ?? 0, p50: rank(0.5), p95: rank(0.95))
        }
        return Array(
            stats.enumerated().sorted { lhs, rhs in
                lhs.element.count != rhs.element.count ? lhs.element.count > rhs.element.count : lhs.offset < rhs.offset
            }.map(\.element).prefix(20))
    }
}

public import Foundation
import Observation

/// One operation of the app with its calls of the last 15 minutes: a row of the Endpoints page.
public struct OperationMetric: Equatable, Sendable, Identifiable {
    /// The tone of the error rate: destructive from 10 %, a warning above 2 %.
    public enum RateTone: Equatable, Sendable {
        case secondary
        case warning
        case destructive

        public init(percent: Decimal) {
            self = percent >= 10 ? .destructive : percent > 2 ? .warning : .secondary
        }
    }

    /// The service it belongs to, such as `Transactions`.
    public let area: String
    public let operation: String
    public let calls: Int
    public let errors: Int
    public let p50Ms: Double?
    public let p95Ms: Double?

    public init(area: String, operation: String, calls: Int, errors: Int, p50Ms: Double?, p95Ms: Double?) {
        self.area = area
        self.operation = operation
        self.calls = calls
        self.errors = errors
        self.p50Ms = p50Ms
        self.p95Ms = p95Ms
    }

    public var id: String { "\(area).\(operation)" }

    /// The share of the calls that failed, from 0 to 100; nil without calls.
    public var errorPercent: Decimal? { calls > 0 ? Decimal(errors) / Decimal(calls) * 100 : nil }
    public var rateTone: RateTone { errorPercent.map(RateTone.init) ?? .secondary }

    public func errorRate(locale: Locale) -> String {
        errorPercent.map { VisionFormat.percent($0, digits: 1, locale: locale) } ?? "—"
    }

    public func p50(locale: Locale) -> String { Self.milliseconds(p50Ms, locale: locale) }
    public func p95(locale: Locale) -> String { Self.milliseconds(p95Ms, locale: locale) }

    /// Most operations take less than a millisecond, so a short time keeps one decimal.
    private static func milliseconds(_ value: Double?, locale: Locale) -> String {
        guard let value else { return "—" }
        return "\(VisionFormat.decimal(Decimal(value), fractionDigits: value < 10 ? 1 : 0, locale: locale)) ms"
    }
}

/// The state of `/admin/endpoints`: the calls of the app's operations and the filter.
@MainActor
@Observable
public final class EndpointLivenessModel: Sendable {
    /// Read again after 15 s.
    public let operations: ScreenQuery<[OperationMetric]>
    /// The filter field.
    public var filter = ""

    public init(service: any AdminService, now: @escaping @Sendable () -> Date = { Date() }) {
        operations = ScreenQuery(staleAfter: 15, now: now) { try await service.operationMetrics() }
    }

    public func appear() async { await operations.appear() }

    /// The skeleton rows show while the operations load.
    public var isLoading: Bool { operations.isLoading }

    /// The operations whose area or name contains the filter, ignoring case.
    public var filteredRows: [OperationMetric] {
        let rows = operations.data ?? []
        guard !filter.isEmpty else { return rows }
        let query = filter.lowercased()
        return rows.filter { $0.area.lowercased().contains(query) || $0.operation.lowercased().contains(query) }
    }
}

public import Foundation
import Observation

/// The admin API calls of `/admin`, `/admin/providers` and `/admin/endpoints`
/// (apps/frontend/src/lib/api/admin.ts), so tests can use a fake.
public protocol AdminService: Sendable {
    /// `getDbStats()`.
    func databaseStats() async throws -> OpenAPI.DbStats
    /// The two database figures of the overview.
    func databaseSummary() async throws -> AdminDatabaseSummary
    /// `getProviderHealth()`: the rows of the `{items, total}` body.
    func providerHealth() async throws -> [OpenAPI.ProviderHealth]
    /// `probeProvider(provider)`.
    func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult
    /// `getRequestMetrics()`: the rows of the `{items, total}` body.
    func requestMetrics() async throws -> [OpenAPI.RouteMetric]
    /// `getEndpointManifest()`: the rows of the `{items, total}` body.
    func endpointManifest() async throws -> [OpenAPI.EndpointEntry]
}

/// What the overview shows of the database: its size on disk and its number of tables.
public struct AdminDatabaseSummary: Equatable, Sendable {
    public let size: String?
    public let tableCount: Int

    public init(size: String?, tableCount: Int) {
        self.size = size
        self.tableCount = tableCount
    }
}

extension AdminService {
    public func databaseSummary() async throws -> AdminDatabaseSummary {
        let stats = try await databaseStats()
        return AdminDatabaseSummary(size: stats.dbSize, tableCount: stats.tables.count)
    }
}

extension APIClient: AdminService {
    public func databaseStats() async throws -> OpenAPI.DbStats {
        try await send(OpenAPIOperations.AdminDatabaseStats())
    }

    public func providerHealth() async throws -> [OpenAPI.ProviderHealth] {
        try await send(OpenAPIOperations.AdminProvidersHealth()).items
    }

    public func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult {
        try await send(OpenAPIOperations.AdminProviderProbe(provider: provider))
    }

    public func requestMetrics() async throws -> [OpenAPI.RouteMetric] {
        try await send(OpenAPIOperations.AdminMetricsRequests()).items
    }

    public func endpointManifest() async throws -> [OpenAPI.EndpointEntry] {
        try await send(OpenAPIOperations.AdminListEndpoints()).items
    }
}

/// One cached load of an admin screen: the last data and the last error kept side by side (a
/// failed reload keeps the data), a freshness interval, and one request at a time.
@MainActor
@Observable
public final class ScreenQuery<Value: Sendable & Equatable> {
    public private(set) var data: Value?
    public private(set) var error: APIError?
    /// A request is in flight (`isFetching`).
    public private(set) var isFetching = false

    public let staleAfter: TimeInterval
    @ObservationIgnored private let load: @Sendable () async throws -> Value
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private var inFlight: Task<Void, Never>?

    public init(
        staleAfter: TimeInterval, now: @escaping @Sendable () -> Date = { Date() },
        load: @escaping @Sendable () async throws -> Value
    ) {
        self.staleAfter = staleAfter
        self.now = now
        self.load = load
    }

    /// `isLoading`: no result yet, neither data nor an error.
    public var isLoading: Bool { data == nil && error == nil }

    /// The screen mounted: fetch unless a successful result younger than `staleAfter` exists.
    public func appear() async {
        if let fetchedAt, error == nil, now().timeIntervalSince(fetchedAt) < staleAfter { return }
        await refetch()
    }

    /// `invalidateQueries`: the next `appear()` fetches again.
    public func invalidate() {
        fetchedAt = nil
    }

    /// `refetch()`: a second caller awaits the request in flight.
    public func refetch() async {
        if let inFlight {
            await inFlight.value
            return
        }
        await start()
    }

    /// `invalidateQueries` on a mounted query: cancel the request in flight, whose answer may
    /// predate a change, and fetch again.
    public func invalidateAndRefetch() async {
        fetchedAt = nil
        inFlight?.cancel()
        await start()
    }

    private func start() async {
        let request = Task { await run() }
        inFlight = request
        await request.value
        if inFlight == request { inFlight = nil }
    }

    /// A cancelled request leaves the state to the request that replaced it.
    private func run() async {
        isFetching = true
        let result: Result<Value, any Error>
        do {
            result = .success(try await load())
        } catch {
            result = .failure(error)
        }
        guard !Task.isCancelled else { return }
        isFetching = false
        switch result {
        case .success(let value):
            data = value
            error = nil
            fetchedAt = now()
        case .failure(is CancellationError):
            return
        case .failure(let failure):
            error = .wrapping(failure)
            fetchedAt = nil
        }
    }
}

/// `apiErrorToMessage` (apps/frontend/src/lib/api/errorMessage.ts) for `APIError`.
public enum APIErrorMessage {
    /// `MACHINE_MESSAGE_PATTERNS`: transport sentences that are never shown verbatim.
    static let machinePatterns = [
        "^Validation error:", "\\(status \\d{3}\\)$", "^Server returned \\d{3}$", "^Request failed$",
        "^Request timed out$", "^Failed to fetch$", "^Load failed$", "^NetworkError", "^Network request failed$",
        "^The user aborted a request", "^signal is aborted", "^Too many requests\\.",
    ]

    /// `isAuthoredMessage`.
    public static func isAuthored(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !machinePatterns.contains { pattern in
            trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    static func key(for code: APIErrorCode) -> String? {
        switch code {
        case .rateLimited: return "apiError.rateLimited"
        case .internalServerError, .badGateway, .serviceUnavailable: return "apiError.server"
        case .validationError: return "apiError.validation"
        case .notFound: return "apiError.notFound"
        case .conflict: return "apiError.conflict"
        case .unauthorized: return "apiError.unauthorized"
        case .forbidden: return "apiError.forbidden"
        case .appError: return "apiError.unknown"
        case .gatewayTimeout: return nil
        }
    }

    /// The text to show for an error.
    public static func text(_ error: APIError, strings: any Localizing) -> String {
        switch error {
        case .client(let failure):
            if failure.code == .rateLimited, let seconds = retryAfter(failure.details) {
                return strings.t(.apiErrorRateLimitedIn, ["seconds": String(seconds)])
            }
            let neverPassThrough: Set<APIErrorCode> = [
                .rateLimited, .internalServerError, .badGateway, .serviceUnavailable,
            ]
            let passThrough = !neverPassThrough.contains(failure.code) && (400..<500).contains(failure.status)
            if passThrough && isAuthored(failure.message) {
                return failure.message.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return strings.t(key(for: failure.code) ?? (failure.status >= 500 ? "apiError.server" : "apiError.unknown"))
        case .contract:
            return strings.t(.apiErrorServer)
        case .network:
            return strings.t(.apiErrorNetwork)
        case .backendUnavailable:
            return strings.t(.apiErrorNetwork)
        case .invalidRequest:
            return strings.t(.apiErrorUnknown)
        }
    }

    /// `readRetryAfter`: a positive `retry_after` in seconds, rounded up.
    static func retryAfter(_ details: JSONValue?) -> Int? {
        guard let raw = details?["retry_after"] else { return nil }
        let seconds: Double?
        switch raw {
        case .int(let value): seconds = Double(value)
        case .double(let value): seconds = value
        case .string(let text): seconds = Double(text.trimmingCharacters(in: .whitespaces))
        default: seconds = nil
        }
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return Int(seconds.rounded(.up))
    }
}

/// `AdminErrorState` (apps/frontend/src/components/shared/AdminErrorState.tsx): the screen's title
/// over the humanized error. The admin token alert (`admin.authError.*`) is gone with ADR-233.
public struct AdminErrorState: Equatable, Sendable {
    public let title: String
    public let body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    public init(error: APIError, fallbackTitle: String, strings: any Localizing) {
        title = fallbackTitle
        body = APIErrorMessage.text(error, strings: strings)
    }
}

/// Posts notices with increasing ids.
@MainActor struct NoticeCounter {
    private var count = 0
    private let source = UUID()
    private weak var center: NativeNoticeCenter?
    private var clear: @MainActor (Int) -> Void = { _ in }

    mutating func attach(_ center: NativeNoticeCenter, clear: @escaping @MainActor (Int) -> Void) {
        self.center = center
        self.clear = clear
    }

    mutating func make(
        _ kind: ScreenNotice.Kind, _ key: String, _ variables: [String: String] = [:], detail: String? = nil
    ) -> ScreenNotice {
        count += 1
        let notice = ScreenNotice(id: count, kind: kind, key: key, variables: variables, detail: detail)
        let clear = clear
        center?.publish(notice, source: source, clear: { clear(notice.id) })
        return notice
    }

    func offerAction(
        for notice: ScreenNotice, titleKey: String, lifetime: TimeInterval, isUndo: Bool,
        undoName: NativeTextKey? = nil, redo: (@MainActor () async -> Bool)? = nil,
        action: @escaping @MainActor () async -> Void
    ) {
        let clear = clear
        center?.publish(
            notice, source: source, lifetime: lifetime, actionTitleKey: LocalizedKey(titleKey),
            isUndo: isUndo, undoName: undoName, redo: redo, action: action, clear: { clear(notice.id) })
    }

    /// Puts a change in Edit › Undo without a notice of its own.
    func recordUndo(_ step: NativeUndoStep) {
        center?.undoRecorder?.record(step)
    }

    /// Puts a saved form in Edit › Undo: the same write with the values from before it, and again
    /// with the new ones for Redo. A save that changed nothing is not a step.
    func recordEdit<Values: Equatable & Sendable>(
        _ name: NativeTextKey, from old: Values?, to new: Values,
        write: @escaping @MainActor (Values) async -> Bool
    ) {
        guard let old, old != new else { return }
        recordUndo(NativeUndoStep(name: name) { await write(old) } redo: { await write(new) })
    }
}

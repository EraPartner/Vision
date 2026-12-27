public import Foundation
import Observation

/// What `/admin`, `/admin/providers` and `/admin/endpoints` ask of the backend, so tests can use
/// a fake.
public protocol AdminService: Sendable {
    /// The two database figures of the overview.
    func databaseSummary() async throws -> AdminDatabaseSummary
    func providerHealth() async throws -> [OpenAPI.ProviderHealth]
    func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult
    /// The operations called since the launch, with their calls of the last 15 minutes.
    func operationMetrics() async throws -> [OperationMetric]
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

/// One cached load of an admin screen: the last data and the last error kept side by side (a
/// failed reload keeps the data), a freshness interval, and one request at a time.
@MainActor
@Observable
public final class ScreenQuery<Value: Sendable & Equatable> {
    public private(set) var data: Value?
    public private(set) var error: DomainError?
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

/// `AdminErrorState` (apps/frontend/src/components/shared/AdminErrorState.tsx): the screen's title
/// over the text of the error. The admin token alert (`admin.authError.*`) is gone with ADR-233.
public struct AdminErrorState: Equatable, Sendable {
    public let title: String
    public let body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    public init(error: DomainError, title: String) {
        self.title = title
        body = error.localizedDescription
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

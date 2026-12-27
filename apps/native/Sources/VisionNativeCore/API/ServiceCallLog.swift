public import Foundation
import Synchronization

/// One call into the app's data layer, as the admin service-call log shows it (ADR-278): the
/// service, the operation, when it started, how long it took and how it ended. Arguments,
/// results, error messages and financial values are never recorded.
public struct ServiceCallEvent: Equatable, Sendable, Identifiable {
    public enum Source: String, Sendable {
        /// A typed in-process service (`Backend*Service`).
        case service
        /// A generated-client operation, named by its operation id.
        case clientOperation
    }

    public enum Outcome: Equatable, Sendable {
        case inFlight
        case success
        /// The failure's kind (a `DomainError` case or an `APIError` code), never its message.
        case failure(String)
        case cancelled
    }

    /// One id per call; the in-flight event and the finished event of a call share it.
    public let id: UInt64
    public let source: Source
    public let service: String
    public let operation: String
    public let startedAt: Date
    public let durationMs: Double?
    public let outcome: Outcome

    public init(
        id: UInt64, source: Source, service: String, operation: String, startedAt: Date,
        durationMs: Double? = nil, outcome: Outcome
    ) {
        self.id = id
        self.source = source
        self.service = service
        self.operation = operation
        self.startedAt = startedAt
        self.durationMs = durationMs
        self.outcome = outcome
    }

    /// `Service.operation`: the key the metrics and the refresh cue group calls by.
    public var key: String { "\(service).\(operation)" }

    /// The part of the app a service serves: `BackendAccountsService` serves `Accounts`.
    public static func area(of service: String) -> String {
        var name = Substring(service)
        for prefix in ["Backend", "Native"] where name.hasPrefix(prefix) { name = name.dropFirst(prefix.count) }
        if name.hasSuffix("Service") { name = name.dropLast("Service".count) }
        return name.isEmpty ? service : String(name)
    }

    public var isFailure: Bool {
        if case .failure = outcome { return true }
        return false
    }
}

/// The recorder every service call and client operation reports to. It only yields events: the
/// admin overlay's model (`ServiceCallLogModel`) is its single consumer, and without one the
/// stream keeps the newest events only.
public final class ServiceCallLog: Sendable {
    public static let shared = ServiceCallLog()

    /// The recorded events, in order. Iterate it from one task only.
    public let events: AsyncStream<ServiceCallEvent>
    private let continuation: AsyncStream<ServiceCallEvent>.Continuation
    private let nextID = Atomic<UInt64>(1)
    private let now: @Sendable () -> Date

    public init(buffer: Int = 400, now: @escaping @Sendable () -> Date = { Date() }) {
        (events, continuation) = AsyncStream.makeStream(
            of: ServiceCallEvent.self, bufferingPolicy: .bufferingNewest(buffer))
        self.now = now
    }

    /// Runs `body`, recording an in-flight event before it and the outcome after it.
    public func measure<Value: Sendable>(
        _ source: ServiceCallEvent.Source, service: String, operation: String,
        _ body: @Sendable () async throws -> Value
    ) async throws -> Value {
        let id = nextID.add(1, ordering: .relaxed).oldValue
        let startedAt = now()
        continuation.yield(
            .init(id: id, source: source, service: service, operation: operation, startedAt: startedAt, outcome: .inFlight)
        )
        func finish(_ outcome: ServiceCallEvent.Outcome) {
            let duration = max(0, now().timeIntervalSince(startedAt) * 1000)
            continuation.yield(
                .init(
                    id: id, source: source, service: service, operation: operation, startedAt: startedAt,
                    durationMs: duration, outcome: outcome))
        }
        do {
            let value = try await body()
            finish(.success)
            return value
        } catch is CancellationError {
            finish(.cancelled)
            throw CancellationError()
        } catch {
            finish(.failure(Self.kind(of: error)))
            throw error
        }
    }

    /// A failure's kind without its message: messages can quote the user's input.
    static func kind(of error: any Error) -> String {
        switch error {
        case let error as DomainError:
            switch error {
            case .validation: return "validation"
            case .notFound: return "notFound"
            case .conflict: return "conflict"
            case .unavailable: return "unavailable"
            case .internal: return "internal"
            }
        case let error as APIError:
            switch error {
            case .client(let failure): return failure.code.rawValue
            case .contract: return "contract"
            case .network: return "network"
            case .backendUnavailable: return "backendUnavailable"
            case .invalidRequest: return "invalidRequest"
            }
        default:  // lint:allow switch-default a type-cast switch over any Error has no exhaustive form
            return String(describing: type(of: error))
        }
    }
}

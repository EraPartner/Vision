import Foundation
import Synchronization

/// Where the in-process backend reports the failures its callers do not show (ADR-286): the
/// error behind a generic message, a background job that failed. The app connects it to
/// `main.log`, the file "Open logs" shows; before that, and in tests, lines are dropped.
public final class DiagnosticLog: Sendable {
    public static let shared = DiagnosticLog()

    private let sink = Mutex<any RuntimeLogging>(NullRuntimeLog())

    public init() {}

    public func connect(to log: any RuntimeLogging) {
        sink.withLock { $0 = log }
    }

    /// - Parameters:
    ///   - origin: the service operation or job that failed.
    ///   - error: described by its type and text. Errors carry table and field names and
    ///     provider addresses; an operation's arguments and results do not belong here, nor the
    ///     query of an address, which can hold an API key.
    public func failure(_ origin: String, _ error: any Error) {
        failure(origin, diagnostic: "\(type(of: error)): \(error)")
    }

    /// Runs work whose failure must not stop the caller: the failure goes to the log under
    /// `origin` and the answer is nil. A cancelled task is not a failure. Use it instead of a
    /// bare `try?`, which leaves no trace (the lint rule `discarded-error`).
    @discardableResult
    public func attempt<Value>(_ origin: String, _ work: () throws -> Value) -> Value? {
        do {
            return try work()
        } catch {
            if !(error is CancellationError) { failure(origin, error) }
            return nil
        }
    }

    @discardableResult
    public func attempt<Value>(
        _ origin: String, isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> Value
    ) async -> Value? {
        do {
            return try await work()
        } catch {
            if !(error is CancellationError) { failure(origin, error) }
            return nil
        }
    }

    public func failure(_ origin: String, diagnostic: String) {
        let text = diagnostic.replacingOccurrences(
            of: #"(https?://[^\s?"']*)\?[^\s"'>]*"#, with: "$1?…", options: .regularExpression)
        sink.withLock { $0 }.log("error", "[backend] \(origin): \(text.prefix(500))")
    }
}

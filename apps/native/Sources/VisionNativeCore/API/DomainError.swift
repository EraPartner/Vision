public import Foundation
import Synchronization

/// The typed failure cases with in-process meaning (ADR-275): a screen service reports one of
/// these instead of an HTTP status or a web error code, and the screens hold it (ADR-298). The
/// messages are authored behaviour (the validation rule that rejected the input, the record that
/// was not found), shown to the user as is; `internal` alone carries a diagnostic, which stays
/// out of the interface. Messages are written in English; `errorDescription` gives them in the
/// language of the interface (`AuthoredTexts`).
///
/// What the interface says about any failure is its `localizedDescription`.
public enum DomainError: Error, Equatable, Sendable {
    /// A request the typed initializer rejected (`VALIDATION_ERROR`).
    case validation(String)
    /// A requested record that does not exist (`NOT_FOUND`).
    case notFound(String)
    /// A write the current state refuses (`CONFLICT`).
    case conflict(String)
    /// An operation that cannot run now, for a reason the user can act on or wait out: a
    /// Settings › Privacy switch, a provider that does not answer, a full disk.
    case unavailable(String)
    /// A failure with no more specific in-process meaning; the message is a diagnostic for the
    /// log, not user-facing copy. Whoever makes one writes it to the log: `defect` does.
    case `internal`(String)

    public var message: String {
        switch self {
        case .validation(let message), .notFound(let message), .conflict(let message),
            .unavailable(let message), .internal(let message):
            return message
        }
    }
}

extension DomainError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .validation, .notFound, .conflict, .unavailable: return AuthoredTexts.shown(message)
        case .internal: return Self.internalText
        }
    }
}

extension DomainError {
    /// The two texts Vision writes itself. One set for the process, like `BalancePrivacy`: an
    /// error's text is read where no `Localizing` is at hand.
    private struct Texts: Sendable {
        var `internal` = "Something went wrong. Check the app logs for details."
        var notReady = "Vision isn't ready yet. Try again in a moment."
    }

    private static let texts = Mutex(Texts())

    /// What the interface says about an `internal` failure.
    public static var internalText: String { texts.withLock { $0.internal } }

    /// The database is not open: during the start, a restore or a restart.
    public static var notReady: DomainError { .unavailable(texts.withLock { $0.notReady }) }

    /// The language of the interface changed.
    public static func useTexts(of strings: any Localizing) {
        let next = Texts(internal: strings.t(.electronErrorUnknown), notReady: strings.t(.electronErrorNotReady))
        texts.withLock { $0 = next }
        AuthoredTexts.use(strings)
    }
}

extension DomainError {
    /// A state Vision's own code should have made impossible, such as an answer for another year
    /// than the one asked for. The log keeps `diagnostic` under the file that found it; it names
    /// fields and rules, never the user's values.
    public static func defect(_ diagnostic: String, origin: String = #fileID) -> DomainError {
        DiagnosticLog.shared.failure(origin, diagnostic: diagnostic)
        return .internal(diagnostic)
    }

    /// Any thrown error as a screen holds it. An error with a text of its own keeps that text;
    /// one without is a defect.
    public static func wrapping(_ error: any Error, origin: String = #fileID) -> DomainError {
        if let error = error as? DomainError { return error }
        if hasOwnText(error) { return .unavailable(error.localizedDescription) }
        return .defect("\(type(of: error)): \(error)", origin: origin)
    }

    /// Whether `localizedDescription` says something: a Swift error without it reads
    /// "The operation couldn't be completed. (Module.Type error 1.)".
    public static func hasOwnText(_ error: any Error) -> Bool {
        error is CancellationError || error is any LocalizedError || error is any CustomNSError
            || type(of: error) is NSError.Type
    }
}

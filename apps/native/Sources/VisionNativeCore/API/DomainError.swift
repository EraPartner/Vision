public import Foundation

/// The typed failure cases with in-process meaning (ADR-275): a screen service reports one of
/// these instead of an HTTP status or a web error code. The messages are authored behaviour
/// (the validation rule that rejected the input, the record that was not found), shown to the
/// user as is; `internal` alone carries a diagnostic, which stays out of the interface.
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
    /// log, not user-facing copy.
    case `internal`(String)

    public var message: String {
        switch self {
        case .validation(let message), .notFound(let message), .conflict(let message),
            .unavailable(let message), .internal(let message):
            return message
        }
    }

    /// What the interface says about an `internal` failure.
    public static let internalText = "Something went wrong in Vision. The details are in its log."
}

extension DomainError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .validation, .notFound, .conflict, .unavailable: return message
        case .internal: return Self.internalText
        }
    }
}

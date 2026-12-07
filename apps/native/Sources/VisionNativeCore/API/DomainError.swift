public import Foundation

/// The typed failure cases with in-process meaning (ADR-275): a screen service reports one of
/// these instead of an HTTP status or a web error code. The message is authored behaviour
/// (the validation rule that rejected the input, the record that was not found), shown to the
/// user as is for the 4xx cases.
public enum DomainError: Error, Equatable, Sendable {
    /// A request the typed initializer rejected (`VALIDATION_ERROR`).
    case validation(String)
    /// A requested record that does not exist (`NOT_FOUND`).
    case notFound(String)
    /// A write the current state refuses (`CONFLICT`).
    case conflict(String)
    /// A failure with no more specific in-process meaning; the message is a diagnostic, not
    /// user-facing copy.
    case `internal`(String)

    public var message: String {
        switch self {
        case .validation(let message), .notFound(let message), .conflict(let message),
            .internal(let message):
            return message
        }
    }
}

extension DomainError: LocalizedError {
    public var errorDescription: String? { message }
}

import Foundation
import VisionNativeCore

/// `providerHealthService.ts` over `providerHealthRepository.ts`: when each data provider last
/// answered and last failed, as Administration shows it.
enum ProviderHealth {
    /// Records one turn of `provider`: it answered, or it failed with `failure`. A provider outside
    /// the roster (the user's own price address) has no record, and neither has a request the
    /// Privacy settings refused, which never reached the provider, or one whose reader left. A record that cannot be written
    /// is not worth failing the work it describes.
    static func record(_ provider: String, failure: (any Error)? = nil, in database: BackendDatabase) async {
        if failure is NetworkBlockedError || failure is CancellationError { return }
        // A cancelled request can also end in the error of the client it was made with.
        if failure != nil, Task.isCancelled { return }
        await DiagnosticLog.shared.attempt("provider health") {
            try await database.run { session in
                try record(session, provider, failure: failure.map(failureText))
            }
        }
    }

    /// `recordSuccess` and `recordError` of the repository, stamped with the database's now.
    static func record(_ session: BackendSession, _ provider: String, failure: String?) throws {
        guard let definition = AdminMonitoringArea.definitions.first(where: { $0.provider == provider })
        else { return }
        if let failure {
            _ = try session.write(
                """
                INSERT INTO provider_health (provider, kind, last_error_at, last_error,
                  consecutive_failures, updated_at)
                VALUES (?, ?, now(), ?, 1, now())
                ON CONFLICT (provider) DO UPDATE SET
                  last_error_at = now(), last_error = excluded.last_error,
                  consecutive_failures = provider_health.consecutive_failures + 1, updated_at = now()
                """,
                [.text(provider), .text(definition.kind), .text(String(failure.prefix(1000)))])
        } else {
            _ = try session.write(
                """
                INSERT INTO provider_health (provider, kind, last_success_at, consecutive_failures, updated_at)
                VALUES (?, ?, now(), 0, now())
                ON CONFLICT (provider) DO UPDATE SET
                  last_success_at = now(), consecutive_failures = 0, updated_at = now()
                """,
                [.text(provider), .text(definition.kind)])
        }
    }
}

/// `errorMessage` of `lib/errors.ts`: a failure's own text, else what the error says of itself. The
/// system's network errors are read by their description, because their dump carries the whole
/// address, query and all.
func failureText(_ error: any Error) -> String {
    if let failure = error as? any ProviderFailure { return failure.failureMessage }
    return error is URLError ? error.localizedDescription : String(describing: error)
}

import Foundation
import SQLite3
import VisionNativeCore

/// The database a native service was built for: its connection and the file behind it then.
struct ServiceScope: Sendable {
    let database: BackendDatabase
    /// After a restore the screens are rebuilt with new services; the old ones are refused.
    let epoch: DatabaseEpoch

    init(_ database: BackendDatabase) {
        self.database = database
        epoch = database.epoch
    }
}

/// A native service whose operations run on the in-process database (ADR-275). Every public
/// operation goes through `call`, `read` or `perform` (ADR-286), which
/// - refuse it once the service's database file was replaced by a restore,
/// - turn every failure into one the screens can show, and log what they cannot,
/// - record it in the service-call log by service and operation name (ADR-278), and in the call
///   counts of the Endpoints page (ADR-289).
protocol BackendDatabaseService: Sendable {
    var scope: ServiceScope { get }

    /// Runs one body on the database. A service with its own admission (reports) supplies it.
    func run<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value
}

extension BackendDatabaseService {
    var database: BackendDatabase { scope.database }

    func run<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        try await database.run(body)
    }

    /// - Parameter operation: the calling service method, as the log names it.
    func call<Value: Sendable>(
        operation: String = #function, _ body: @Sendable (BackendSession) throws -> Value
    ) async throws -> Value {
        try await perform(operation: operation) { try await run(body) }
    }

    /// `call` for a long read whose screen drops the answer of a cancelled load: the read stops
    /// with a `CancellationError` instead of running to its end (`BackendDatabase.read`).
    func read<Value: Sendable>(
        operation: String = #function, _ body: @Sendable (BackendSession) throws -> Value
    ) async throws -> Value {
        try await perform(operation: operation) { try await database.read(body) }
    }

    /// `call` for an operation that is more than one database body: a provider request between
    /// two reads, a file, a computation.
    func perform<Value: Sendable>(
        operation: String = #function, _ work: @Sendable () async throws -> Value
    ) async throws -> Value {
        let service = String(describing: Self.self)
        return try await ServiceCallLog.shared.measure(.service, service: service, operation: operation) {
            try await OperationMetrics.shared.measure(service: service, operation: operation) {
                () async throws -> Value in
                do {
                    return try await scope.epoch.pin { try await work() }
                } catch {
                    throw ServiceFailure.visible(error, origin: "\(service).\(operation)")
                }
            }
        }
    }
}

/// The failures that may leave the backend for a screen (ADR-286).
enum ServiceFailure {
    /// `error` as the screens can show it. An error with no text of its own becomes
    /// `DomainError.internal`, and the log keeps the original under `origin`.
    static func visible(_ error: any Error, origin: String) -> any Error {
        if case DomainError.internal(let diagnostic)? = error as? DomainError {
            DiagnosticLog.shared.failure(origin, diagnostic: diagnostic)
            return error
        }
        if let error = error as? BackendHTTPError { return DomainError(error) }
        if let error = error as? NetworkBlockedError { return DomainError.unavailable(error.failureMessage) }
        if let error = error as? OllamaError {
            DiagnosticLog.shared.failure(origin, error)
            return DomainError.unavailable(error.message)
        }
        if let error = error as? DatabaseError, let text = storageText(error) {
            DiagnosticLog.shared.failure(origin, error)
            return DomainError.unavailable(text)
        }
        if hasOwnText(error) { return error }
        DiagnosticLog.shared.failure(origin, error)
        return DomainError.internal("\(type(of: error))")
    }

    /// Whether `localizedDescription` says something: a Swift error without it reads
    /// "The operation couldn't be completed. (Module.Type error 1.)".
    private static func hasOwnText(_ error: any Error) -> Bool {
        error is CancellationError || error is any LocalizedError || error is any CustomNSError
            || type(of: error) is NSError.Type
    }

    /// The database failures the user can do something about, by SQLite's primary result code.
    private static func storageText(_ error: DatabaseError) -> String? {
        switch error.sqliteCode.map({ $0 & 0xFF }) {
        case SQLITE_BUSY, SQLITE_LOCKED: return "The database is busy. Try again in a moment."
        case SQLITE_FULL: return "The disk is full, so Vision could not save. Free some space and try again."
        case SQLITE_CORRUPT, SQLITE_NOTADB: return "The database file is damaged. Restore a backup in Settings."
        case nil, .some: return nil
        }
    }
}

extension BackendAccountsService: BackendDatabaseService {}
extension BackendAdminService: BackendDatabaseService {}
extension BackendAnalysisService: BackendDatabaseService {}
extension BackendCategoriesService: BackendDatabaseService {}
extension BackendHomeService: BackendDatabaseService {}
extension BackendImportsService: BackendDatabaseService {}
extension BackendOnboardingService: BackendDatabaseService {}
extension BackendPlannedService: BackendDatabaseService {}
extension BackendPortfolioService: BackendDatabaseService {}
extension BackendRecipientsService: BackendDatabaseService {}
extension BackendReportsService: BackendDatabaseService {}
extension BackendResearchService: BackendDatabaseService {}
extension BackendShellService: BackendDatabaseService {}
extension BackendSplitsService: BackendDatabaseService {}
extension BackendTransactionsService: BackendDatabaseService {}
extension BackendExchangeRatesService: BackendDatabaseService {}
extension BackendSettingsService: BackendDatabaseService {}
extension BackendPortfolioImportService: BackendDatabaseService {}
extension BackendAIChatService: BackendDatabaseService {}
extension BackendAIInvestigationService: BackendDatabaseService {}
extension NativeTagsService: BackendDatabaseService {}

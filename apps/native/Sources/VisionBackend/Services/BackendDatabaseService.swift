import VisionNativeCore

/// A native service whose operations run on the in-process database (ADR-275). Every operation
/// goes through `call`, which maps the area's failures to `DomainError` and records the call in
/// the service-call log by service and operation name (ADR-278).
protocol BackendDatabaseService: Sendable {
    var database: BackendDatabase { get }

    /// Runs one body on the database. A service with its own admission (reports) supplies it.
    func run<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value
}

extension BackendDatabaseService {
    func run<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        try await database.run(body)
    }

    /// - Parameter operation: the calling service method, as the log names it.
    func call<Value: Sendable>(
        operation: String = #function, _ body: @Sendable (BackendSession) throws -> Value
    ) async throws -> Value {
        try await logged(operation) { try await run(body) }
    }

    /// `call` for a long read whose screen drops the answer of a cancelled load: the read stops
    /// with a `CancellationError` instead of running to its end (`BackendDatabase.read`).
    func read<Value: Sendable>(
        operation: String = #function, _ body: @Sendable (BackendSession) throws -> Value
    ) async throws -> Value {
        try await logged(operation) { try await database.read(body) }
    }

    private func logged<Value: Sendable>(
        _ operation: String, _ work: @Sendable () async throws -> Value
    ) async throws -> Value {
        try await ServiceCallLog.shared.measure(.service, service: String(describing: Self.self), operation: operation) {
            () async throws -> Value in
            do {
                return try await work()
            } catch let error as BackendHTTPError {
                throw DomainError(error)
            }
        }
    }
}

extension BackendAccountsService: BackendDatabaseService {}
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

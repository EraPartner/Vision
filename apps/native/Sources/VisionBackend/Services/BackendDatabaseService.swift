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
        try await ServiceCallLog.shared.measure(.service, service: String(describing: Self.self), operation: operation) {
            () async throws -> Value in
            do {
                return try await run(body)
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

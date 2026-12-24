public import VisionNativeCore

/// The admin pages' native service (ADR-275): the database figures, the table editor, the data
/// sources and the calls of the app's own operations.
public struct BackendAdminService: AdminService, DatabaseAdminService {
    let scope: ServiceScope
    private let maintenance: AdminDatabaseArea.State
    private let network: ProviderNetwork
    private let keys: ResearchProviderKeyService

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        maintenance = dependencies.maintenance
        network = dependencies.network
        keys = dependencies.keys
    }

    // MARK: - The database

    public func databaseStats() async throws -> OpenAPI.DbStats {
        let path = await database.filePath
        return try await call { session in
            try AdminDatabaseArea.stats(session, path: path, state: maintenance).data.decode(OpenAPI.DbStats.self)
        }
    }

    /// The overview's two figures, without the rows and pages of every table that the
    /// maintenance screen shows (consolidated-95 #95).
    public func databaseSummary() async throws -> AdminDatabaseSummary {
        let path = await database.filePath
        return try await call { session in
            AdminDatabaseSummary(
                size: AdminDatabaseArea.prettySize(try AdminDatabaseArea.readDatabaseBytes(session, path: path)),
                tableCount: try AdminDatabaseArea.listUserTables(session).count)
        }
    }

    public func vacuum(table: String?) async throws -> OpenAPI.DbVacuumResult {
        try await call { session in
            try AdminDatabaseArea.vacuum(session, table: table, state: maintenance).data
                .decode(OpenAPI.DbVacuumResult.self)
        }
    }

    // MARK: - The table editor

    public func tableSchema(_ table: String) async throws -> OpenAPI.DbEditorTableSchema {
        try await call { try AdminDatabaseArea.tableInfo($0, table).json.decode(OpenAPI.DbEditorTableSchema.self) }
    }

    public func tableRows(_ table: String, _ query: TableRowsQuery) async throws -> OpenAPI.DbEditorRows {
        let rows = AdminDatabaseArea.RowsQuery(
            limit: query.limit, cursor: query.cursor, orderBy: query.sort?.column,
            descending: query.sort?.direction == .desc,
            filters: query.filters.map { .init(column: $0.column, op: $0.op, value: .string($0.value)) })
        return try await call {
            try AdminDatabaseArea.readRows($0, table: table, rows).data.decode(OpenAPI.DbEditorRows.self)
        }
    }

    public func mutateTable(_ table: String, changes: [TableChange], dryRun: Bool) async throws
        -> OpenAPI.DbEditorMutationResult
    {
        let changes = changes.map(AdminChange.init)
        return try await call {
            try AdminDatabaseArea.applyMutations($0, table: table, changes: changes, dryRun: dryRun).data
                .decode(OpenAPI.DbEditorMutationResult.self)
        }
    }

    // MARK: - The data sources

    public func providerHealth() async throws -> [OpenAPI.ProviderHealth] {
        try await call { try AdminMonitoringArea.listHealth($0).data.decode(OpenAPI.ProviderHealthList.self).items }
    }

    public func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult {
        try await perform {
            try await AdminMonitoringArea.probe(provider, database: database, network: network, keys: keys).data
                .decode(OpenAPI.ProbeResult.self)
        }
    }

    // MARK: - The operations

    public func operationMetrics() async throws -> [OperationMetric] { OperationMetrics.shared.operations() }
}

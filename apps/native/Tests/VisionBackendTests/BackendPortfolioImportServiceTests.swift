import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// A statement's way through the portfolio import as its screen drives it.
@Suite struct BackendPortfolioImportServiceTests {
    private static let statement = PortfolioImportFile(
        filename: "trades.csv",
        data: Data(
            """
            Date,Symbol,Name,Units,Price,Amount,Fees,Currency
            2024-01-02,TSTK,Test Stock,10,100,1000,1.50,EUR
            2024-02-02,OTHR,Other Stock,4,50,200,1,EUR

            """.utf8), contentType: "text/csv")

    private static var config: PortfolioImportConfig {
        var config = PortfolioImportConfig()
        config.dateColumn = "Date"
        config.symbolColumn = "Symbol"
        config.nameColumn = "Name"
        config.unitsColumn = "Units"
        config.priceColumn = "Price"
        config.amountColumn = "Amount"
        config.feesColumn = "Fees"
        config.currencyColumn = "Currency"
        return config
    }

    private static func service() throws -> BackendPortfolioImportService {
        let file = try ParityTests.migratedDatabase(seed: [
            "INSERT INTO accounts (id, name, type) VALUES (1, 'Broker', 'brokerage')",
            "INSERT INTO investments (id, name, symbol, asset_class, currency) VALUES"
                + " (1, 'Test Stock', 'TSTK', 'stock', 'EUR')",
        ])
        return BackendPortfolioImportService(
            dependencies: .init(
                database: BackendDatabase(path: file.path, time: ParityTests.recorderTime),
                fetcher: ParityTests.StubFetcher(stubs: [:])))
    }

    @Test func aStatementIsStagedReviewedCommittedAndRolledBack() async throws {
        let service = try Self.service()
        #expect(try await service.importAccounts().map(\.name) == ["Broker"])
        #expect(try await service.importInvestments().map(\.symbol) == ["TSTK"])

        let phases = Mutex<[ImportPhase]>([])
        let staged = try await service.importStream(
            file: Self.statement, config: Self.config, adapterName: "Test"
        ) { progress in phases.withLock { $0.append(progress.phase) } }
        #expect(staged.requiresReview)
        #expect(phases.withLock { $0.last } == .reviewRequired)

        let preview = try await service.importPreview(batchId: staged.batchId)
        let unknown = preview.groups.filter { $0.investmentId == nil }
        #expect(unknown.map(\.rawSymbol) == ["OTHR"])
        try await service.importOverride(
            batchId: staged.batchId, rowIds: unknown.flatMap(\.resolvableRowIds), investmentId: nil, createNew: true)

        let committed = try await service.importCommit(batchId: staged.batchId, accountId: AccountID(1))
        #expect(committed.imported == 2)
        #expect(Set(try await service.importInvestments().compactMap(\.symbol)) == ["TSTK", "OTHR"])
        #expect(try await service.importBatches(limit: 10, offset: 0).items.map(\.id.rawValue) == [staged.batchId.rawValue])
        #expect(try await service.importRollback(batchId: staged.batchId) == 2)
    }

    @Test func aSavedParserIsOfferedChangedAndDeleted() async throws {
        let service = try Self.service()
        let saved = try await service.importSaveParser(id: nil, name: "My broker", config: Self.config)
        #expect(try await service.importParsers().map(\.name) == ["My broker"])
        var changed = Self.config
        changed.separator = ";"
        _ = try await service.importSaveParser(id: saved.id, name: "My broker", config: changed)
        #expect(try await service.importParsers().map(\.config.separator) == [";"])
        try await service.importDeleteParser(id: saved.id)
        #expect(try await service.importParsers().isEmpty)
    }

    @Test func aStatementWithoutADateColumnIsRefused() async throws {
        var config = Self.config
        config.dateColumn = ""
        let service = try Self.service()
        await #expect(throws: DomainError.self) {
            try await service.importStream(file: Self.statement, config: config, adapterName: "Test") { _ in }
        }
    }
}

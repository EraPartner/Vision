import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Writes that fail halfway leave nothing behind, and a failure that is not shown is logged.
@Suite struct WriteFailureTests {
    typealias R4 = AstraReport4BackendTests

    static let otherAccount = R4.account(2)

    static func leg(account: Int, recipient: Int, amount: Decimal) throws -> OpenAPI.TransactionCreate {
        OpenAPI.TransactionCreate(
            transactionDate: try #require(CalendarDay("2026-01-05")), accountId: AccountID(rawValue: account),
            recipientId: RecipientID(rawValue: recipient), memo: "Savings", amount: amount, currency: .eur)
    }

    @Test func aTransferIsTwoLinkedLegs() async throws {
        let live = try R4.Live([R4.recipients, R4.account(1), Self.otherAccount])
        let service = AstraReport12Tests.transactionsService(live)
        let ids = try await service.createTransfer(
            outflow: try Self.leg(account: 1, recipient: 1, amount: -25),
            inflow: try Self.leg(account: 2, recipient: 2, amount: 25))
        #expect(try await live.count("SELECT count(*) AS n FROM transactions WHERE is_transfer = 1") == 2)
        let amount = "SELECT amount AS v FROM transactions WHERE id = \(ids.outflow.rawValue) AND transfer_peer_id IS NOT NULL"
        #expect(try await live.text(amount) == "-25.0000")
    }

    /// Astra report 1, finding 2: a transfer that fails at its second leg or at its link leaves no leg.
    @Test(arguments: [9, 1]) func aFailedTransferLeavesNoLeg(inflowAccount: Int) async throws {
        let live = try R4.Live([R4.recipients, R4.account(1), Self.otherAccount])
        let service = AstraReport12Tests.transactionsService(live)
        await #expect(throws: (any Error).self) {
            _ = try await service.createTransfer(
                outflow: try Self.leg(account: 1, recipient: 1, amount: -25),
                inflow: try Self.leg(account: inflowAccount, recipient: 2, amount: 25))
        }
        #expect(try await live.count("SELECT count(*) AS n FROM transactions") == 0)
        #expect(try await live.count("SELECT count(*) AS n FROM manual_transaction_dedup_claims") == 0)
    }

    /// SQLite can end a whole transaction by itself (a full disk, an I/O error). A body that handles
    /// that error must not go on writing outside the transaction. `OR ROLLBACK` ends it here.
    @Test func aBodyCannotWriteAfterItsTransactionEnded() async throws {
        let live = try R4.Live([R4.recipients])
        @Sendable func rename(_ name: String) -> String { "UPDATE recipients SET name = '\(name)' WHERE id = 1" }
        let lost = "INSERT OR ROLLBACK INTO recipients SELECT * FROM recipients WHERE id = 2"
        for continues in [true, false] {
            await #expect(throws: DatabaseError.self) {
                try await live.database.run { session in
                    try session.transaction {
                        try session.write(rename("BEFORE"))
                        try? session.transaction { _ = try session.write(lost) }
                        if continues { try session.write(rename("AFTER")) }
                    }
                }
            }
            #expect(try await live.text("SELECT name AS v FROM recipients WHERE id = 1") == "Seeded")
        }
        try await live.database.run { session in
            try session.transaction { _ = try session.write(rename("LATER")) }
        }
        #expect(try await live.text("SELECT name AS v FROM recipients WHERE id = 1") == "LATER")
    }

    @Test func anAttemptLogsAFailureButNotACancellation() async {
        let (log, lines) = (DiagnosticLog(), BackendCompositionTests.RecordingLog())
        log.connect(to: lines)
        #expect(log.attempt("sync") { 1 } == 1)
        log.attempt("sync") { throw DatabaseError(code: "", message: "disk") }
        await log.attempt("async") { () async throws in throw DatabaseError(code: "", message: "network") }
        await log.attempt("async") { () async throws in throw CancellationError() }
        let logged = lines.lines.withLock { $0 }
        #expect(logged.count == 2)
        #expect(logged.first?.contains("sync: DatabaseError: disk") == true)
        #expect(logged.last?.contains("async: DatabaseError: network") == true)
    }
}

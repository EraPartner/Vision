import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the inspection of the ported backend (2026-12-22): differences from the
/// TypeScript backend found by sending the same random requests to both.
@Suite struct BackendPortInspectionTests {
    typealias R2 = AstraReport2BackendTests

    // MARK: - Bank import fingerprints

    /// The fingerprints of two identical rows (`importIdentity.ts`, run with `bun`) as the
    /// TypeScript import wrote them, and with the counterparty account as Vision once did.
    static let written = [
        "9daf267221771f4a9fe35d3ee5379ea1527b44d8b3195b85752ad16cd3ef5890",
        "2b43b355d961027ad8572d0234eeebf61913ef5e216320f1140de06ff81379d0",
    ]
    static let withCounterparty = [
        "26e4c98f934a7eb645fc058e0d62405aef9506feadd2acab683aa9e39761a902",
        "a64225b8f14903a33647e923b954633c79743cdd346145528695fe5554c0f577",
    ]

    /// A batch of two identical payments to one counterparty account.
    static func batch(status: String, fingerprints: [String]? = nil) -> [String] {
        let rows = (0..<2).map { index in
            "(\(index + 1), 30, \(index), '\(fingerprints == nil ? "pending" : "matched")', '2026-01-05', 'Main', 'Shop',"
                + " 'BE71 0961 2345 6769', 'Groceries', vision_numeric('-12.5', 20, 4), 'EUR', 1, 'exact',"
                + " \(fingerprints.map { "'\($0[index])', 1, \(index + 1)" } ?? "NULL, NULL, NULL"), \(R2.stamp), \(R2.stamp))"
        }
        return [
            "INSERT INTO import_batches (id, adapter_name, source_filename, status, rows_total, rows_imported,"
                + " started_at) VALUES (30, 'generic', 'g.csv', '\(status)', 2, 0, \(R2.stamp))",
            "INSERT INTO import_staging_rows (id, batch_id, row_index, status, tx_date, bank_account, recipient_raw,"
                + " recipient_account, memo, amount, currency, resolved_recipient_id, match_source, dedup_fingerprint,"
                + " dedup_fingerprint_version, dedup_occurrence, created_at, updated_at) VALUES "
                + rows.joined(separator: ", "),
        ]
    }

    /// Ledger rows that an earlier import of the same payments left. Their memo was edited since,
    /// so only the fingerprint can recognise them.
    static func ledger(_ fingerprints: [String]) -> [String] {
        fingerprints.enumerated().map { index, fingerprint in
            "INSERT INTO transactions (id, date, amount, currency, account_id, recipient_id, memo, is_active,"
                + " dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES (\(index + 1),"
                + " '2026-01-05', vision_numeric('-12.5', 18, 4), 'EUR', 1, 1, 'edited', 1, '\(fingerprint)', 1,"
                + " \(R2.stamp), \(R2.stamp))"
        }
    }

    static func fingerprints(_ session: BackendSession, in table: String) throws -> [String?] {
        try session.rows("SELECT dedup_fingerprint AS v FROM \(table) ORDER BY id").map { try $0.optionalText("v") }
    }

    /// Validation writes the fingerprints the TypeScript import wrote for the same rows.
    @Test func stagedFingerprintsAreTheOnesInTheLedger() async throws {
        let database = try R2.database(Self.batch(status: "staging"))
        try await database.run { session throws in
            _ = try ImportUploadsArea.validateBatch(session, batchId: 30, onProgress: nil)
            #expect(try Self.fingerprints(session, in: "import_staging_rows") == Self.written)
        }
    }

    /// A statement whose payments are in the ledger adds nothing, whichever form the earlier
    /// import wrote and whichever form this batch was staged with; the preview says so first.
    @Test(arguments: [written, withCounterparty], [written, withCounterparty])
    func anOverlappingStatementAddsNothing(ledger: [String], staged: [String]) async throws {
        let database = try R2.database(
            Self.batch(status: "awaiting_review", fingerprints: staged) + Self.ledger(ledger))
        try await database.run { session throws in
            let preview = try ImportReviewArea.preview(session, batch: 30)
            #expect(preview.data.objectValue?["already_imported"] == .int(2))
            let result = try ImportCommitArea.commit(session, batch: 30).data.objectValue
            #expect(result?["imported"] == .int(0))
            #expect(result?["duplicates"] == .int(2))
            #expect(try Self.fingerprints(session, in: "transactions") == ledger)
        }
    }

    /// Only the second of two identical payments is new when the ledger holds one.
    @Test(arguments: [written, withCounterparty])
    func aRepeatedPaymentIsStillImported(ledger: [String]) async throws {
        let database = try R2.database(
            Self.batch(status: "awaiting_review", fingerprints: Self.written) + Self.ledger([ledger[0]]))
        try await database.run { session throws in
            let result = try ImportCommitArea.commit(session, batch: 30).data.objectValue
            #expect(result?["imported"] == .int(1))
            #expect(result?["duplicates"] == .int(1))
            #expect(try Self.fingerprints(session, in: "transactions") == [ledger[0], Self.written[1]])
        }
    }

    /// A batch staged with the old form commits under the form every import writes now.
    @Test func anUnfinishedBatchCommitsUnderTheCurrentForm() async throws {
        let database = try R2.database(Self.batch(status: "awaiting_review", fingerprints: Self.withCounterparty))
        try await database.run { session throws in
            let result = try ImportCommitArea.commit(session, batch: 30).data.objectValue
            #expect(result?["imported"] == .int(2))
            #expect(try Self.fingerprints(session, in: "transactions") == Self.written)
        }
    }

    // MARK: - Service guards

    /// An account cannot be merged into itself: the merge would delete it. The screens call the
    /// service, which does not pass the route's own check.
    @Test func anAccountIsNotMergedIntoItself() async throws {
        let database = try R2.database([])
        let views = MaterializedViewRefresher(database: database)
        let service = BackendAccountsService(
            database: database, followUps: LedgerFollowUps(database: database, views: views),
            caches: BackendResponseCaches())
        await #expect(throws: DomainError.self) {
            _ = try await service.merge(targetId: AccountID(rawValue: 1), sourceIds: [AccountID(rawValue: 1)])
        }
        let kept = try await database.run { session in try session.row("SELECT id FROM accounts WHERE id = 1") != nil }
        #expect(kept)
    }

    /// A page past the last AI conversation still reports how many there are.
    @Test func aPagePastTheEndKeepsTheConversationTotal() async throws {
        let live = try AstraReport4BackendTests.Live([
            "INSERT INTO ai_conversations (title, model) VALUES ('One', 'm'), ('Two', 'm')"
        ])
        let (status, data) = try await live.send(.get, "/api/ai/conversations?limit=1&offset=5")
        #expect(status == 200)
        #expect(data?.objectValue?["items"]?.arrayValue?.isEmpty == true)
        #expect(data?.objectValue?["total"] == .number(2))
    }
}

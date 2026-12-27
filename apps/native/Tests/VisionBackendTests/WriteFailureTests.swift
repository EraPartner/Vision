import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Writes that fail halfway leave nothing behind, and a failure that is not shown is logged.
@Suite struct WriteFailureTests {
    typealias R4 = AstraReport4BackendTests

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

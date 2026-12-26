import Foundation
import VisionNativeCore

/// Batches a crash or a force quit cut off, settled once per start. An import runs as one unit
/// of work on the database actor, so an unfinished status that another unit of work can read
/// belongs to a run that never came back. Swift only: such a batch could not be resumed, rolled
/// back or pruned.
enum InterruptedImports {
    static let message = "Vision closed while this import was running. Import the file again."

    /// A batch cut off while it was booking goes back to review with the rows still open (the
    /// booked ones are marked in their own transaction), or is complete when none are left. One
    /// cut off earlier has booked nothing and is marked failed.
    static func settle(_ session: BackendSession) {
        func holds(_ status: String, _ batches: String) -> String {
            let rows = batches == "import_batches" ? "import_staging_rows" : "portfolio_import_staging_rows"  // lint:allow string-literal-compare the table name
            return "EXISTS (SELECT 1 FROM \(rows) s WHERE s.batch_id = \(batches).id AND s.status = '\(status)')"
        }
        // The portfolio import has its own status for an ended batch with failed rows.
        for (batches, withErrors) in [
            ("import_batches", "complete"), ("portfolio_import_batches", "complete_with_errors"),
        ] {
            DiagnosticLog.shared.attempt("interrupted bookings") {
                try session.rows(
                    """
                    UPDATE \(batches)
                       SET status = CASE WHEN \(holds("matched", batches)) THEN 'awaiting_review'
                                         WHEN \(holds("error", batches)) THEN '\(withErrors)' ELSE 'complete' END,
                           completed_at = CASE WHEN \(holds("matched", batches)) THEN completed_at ELSE now() END
                     WHERE status = 'committing'
                    """)
            }
            DiagnosticLog.shared.attempt("interrupted imports") {
                try session.rows(
                    """
                    UPDATE \(batches) SET status = 'failed', completed_at = now(), error_summary = ?
                     WHERE status IN ('pending', 'staging', 'validating', 'matching')
                    """,
                    [.text(message)])
            }
        }
    }
}

/// The one-time stored-pattern review of the regex engine port (ADR-277 phase 6,
/// migration 0004).
///
/// Recipient match patterns were matched by JavaScriptCore's `RegExp` until the native app
/// moved to Swift `Regex` (`RecipientPatternRegex`). At database start every pattern without
/// a `recipient_pattern_reviews` row is checked once: compiled under the Swift engine with
/// its kind and case flag, then matched against the probe set of the raw names it assigned
/// in past imports (`import_staging_rows.recipient_raw` where `matched_pattern_id` is the
/// pattern), each as the import matches it. A pattern that does not compile, that could cause
/// catastrophic backtracking or that misses one of those names is recorded with
/// `needs_review = 1` and the rule builder shows it for review; any other is recorded with 0.
/// The pattern's own row and text are never written.
///
/// Creating a pattern, or editing its text, kind or case flag, validates it under the Swift
/// engine and records 0 (`markChecked`).
enum RecipientPatternReview {
    /// Checks the patterns that have no review row yet, in one transaction.
    static func run(_ session: BackendSession) throws {
        let unchecked = try session.rows(
            """
            SELECT p.id, p.recipient_id, p.pattern, p.pattern_kind, p.case_sensitive
              FROM recipient_match_patterns p
             WHERE NOT EXISTS (SELECT 1 FROM recipient_pattern_reviews r WHERE r.pattern_id = p.id)
             ORDER BY p.id
            """)
        guard !unchecked.isEmpty else { return }
        try session.transaction {
            for row in unchecked {
                let pattern = ImportUploadsArea.ActivePattern(
                    id: try row.int64("id"), recipientId: try row.int64("recipient_id"),
                    pattern: try row.text("pattern"), patternKind: try row.text("pattern_kind"),
                    caseSensitive: try row.bool("case_sensitive"))
                try record(session, patternId: pattern.id, needsReview: try needsReview(session, pattern))
            }
        }
    }

    /// Whether `pattern` could backtrack without end, fails to compile or misses one of its probe
    /// names.
    static func needsReview(_ session: BackendSession, _ pattern: ImportUploadsArea.ActivePattern) throws -> Bool {
        if pattern.patternKind == RecipientPatternKind.regex, RecipientPatternRegex.hasRedosRisk(pattern.pattern) {
            return true
        }
        guard case .success(let regex) = ImportUploadsArea.compiledPattern(pattern) else { return true }
        let probes = try session.rows(
            """
            SELECT DISTINCT recipient_raw FROM import_staging_rows
             WHERE matched_pattern_id = ? AND recipient_raw IS NOT NULL
            """, [.integer(pattern.id)])
        for probe in probes {
            let raw = try probe.text("recipient_raw")
            guard !raw.isEmpty else { continue }
            if !ImportUploadsArea.matches(pattern, regex, raw: raw) { return true }
        }
        return false
    }

    /// Records that the Swift engine accepted the pattern as it now stands.
    static func markChecked(_ session: BackendSession, patternId: Int64) throws {
        try record(session, patternId: patternId, needsReview: false)
    }

    private static func record(_ session: BackendSession, patternId: Int64, needsReview: Bool) throws {
        try session.write(
            """
            INSERT INTO recipient_pattern_reviews (pattern_id, needs_review) VALUES (?, ?)
              ON CONFLICT (pattern_id) DO UPDATE SET needs_review = excluded.needs_review, checked_at = now()
            """, [.integer(patternId), .integer(needsReview ? 1 : 0)])
    }
}

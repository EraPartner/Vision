import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The Swift regex engine for recipient match patterns (ADR-277 phase 6): JavaScript's
/// syntax errors with Bun's messages, JavaScript's matching meanings, the backtracking guard,
/// and the one-time stored-pattern review over a real migrated database.
@Suite struct RecipientPatternRegexTests {
    private static func message(_ source: String, ignoresCase: Bool = false) -> String? {
        RecipientPatternRegex.compileError(source, ignoresCase: ignoresCase)
    }

    private static func matches(_ source: String, _ input: String, ignoresCase: Bool = false) -> Bool {
        RecipientPatternRegex.test(source, ignoresCase: ignoresCase, [input], upperCased: false).first ?? false
    }

    /// The `SyntaxError` messages Bun gave for these sources (the recipients corpora record
    /// them as the pattern routes' 400 text).
    @Test func malformedSourcesFailWithTheEngineMessages() {
        let cases: [(String, String)] = [
            ("(", "missing )"),
            ("SH*P(", "missing )"),
            (")", "unmatched parentheses"),
            ("*", "nothing to repeat"),
            ("+x", "nothing to repeat"),
            ("^*", "nothing to repeat"),
            ("a**", "nothing to repeat"),
            ("{2}", "nothing to repeat"),
            ("[z-a]", "range out of order in character class"),
            ("0[1E3?0 ", "missing terminating ] for character class"),
            ("a{2,1}", "numbers out of order in {} quantifier"),
            (#"(?<n>a)\k<m>"#, #"invalid \k<> named backreference"#),
            (#"\"#, #"\ at end of pattern"#),
            ("(?<1>a)", "invalid group specifier name"),
            ("(?<n>a)(?<n>b)", "duplicate group specifier name"),
            ("(?x)", "unrecognized character after (?"),
        ]
        for (source, reason) in cases {
            #expect(Self.message(source) == "Invalid regular expression: \(reason)", "\(source)")
        }
    }

    /// Annex B sources JavaScript accepts: a brace that is not a quantifier, lone `]` and
    /// `}`, `\k` without named groups, a quantified lookahead and a class-escape range.
    @Test func annexBSourcesCompile() {
        for source in [
            "(?=.*HEIJN)A{1.5", "A]B}", #"\k<x>"#, "(?=A)*B", #"[\d-z]"#, "[(a+)+]", #"^SH(OP|IP)\b"#, "",
            #"\8"#, #"\c1"#, "[]", "[^]", #"[\u2000-\u200A]"#, #"[\uF900-\uFA0D]"#,
        ] {
            #expect(Self.message(source) == nil, "\(source)")
        }
    }

    /// JavaScript's meanings, not Swift's defaults.
    @Test func matchingFollowsJavaScript() {
        // `$` is the end of input, not before a trailing newline.
        #expect(!Self.matches("SHOP$", "SHOP\n"))
        #expect(Self.matches("SHOP$", "MY SHOP"))
        // `.` does not match a line terminator; `[^]` matches anything.
        #expect(!Self.matches("A.B", "A\nB"))
        #expect(Self.matches("A[^]B", "A\nB"))
        // `\d` and `\w` are ASCII; `\s` is JavaScript's set (U+FEFF in, U+0085 out).
        #expect(!Self.matches(#"^\d$"#, "٣"))
        #expect(!Self.matches(#"^\w$"#, "É"))
        #expect(Self.matches(#"^\s$"#, "\u{FEFF}"))
        #expect(!Self.matches(#"^\s$"#, "\u{85}"))
        // A range whose bound is not in NFC (U+2000 normalizes to U+2002).
        #expect(Self.matches(#"^[\u2000-\u200A]$"#, "\u{2001}"))
        #expect(Self.matches(#"^\s$"#, "\u{2000}"))
        // Word boundaries use ASCII word characters.
        #expect(Self.matches(#"\bSHOP\b"#, "THE SHOP."))
        #expect(!Self.matches(#"\bSHOP\b"#, "WORKSHOP"))
        // Literal braces, escapes and backreferences.
        #expect(Self.matches("A{1.5", "A{1.5"))
        #expect(Self.matches(#"\x41B\103"#, "ABC"))
        #expect(Self.matches(#"(A)\1"#, "AA"))
        #expect(Self.matches(#"(?<n>A)\k<n>"#, "AA"))
        // A surrogate-pair escape is the astral character.
        #expect(Self.matches(#"🚀"#, "GO 🚀"))
        // The `i` flag.
        #expect(Self.matches("^shop", "SHOP", ignoresCase: true))
        #expect(!Self.matches("^shop", "SHOP"))
        // A combining mark is its own code point, as in JavaScript.
        #expect(Self.matches("^E.$", "E\u{301}"))
    }

    /// Lookbehind is valid JavaScript that Swift's engine does not run: it fails with the
    /// engine message, and the review flags any stored pattern using it.
    @Test func lookbehindIsUnsupported() {
        #expect(Self.message("(?<=A)B") == RecipientPatternRegex.unsupportedMessage)
    }

    /// The `previewPatternMatches` path: inputs upper-cased first.
    @Test func testUpperCasesInputs() {
        #expect(RecipientPatternRegex.test("^SHOP", ignoresCase: false, ["shop ltd", "other"], upperCased: true)
            == [true, false])
        #expect(RecipientPatternRegex.test("(", ignoresCase: false, ["x"], upperCased: true) == [false])
    }

    /// `hasRedosRisk`, over the recorded cases.
    @Test func backtrackingGuard() {
        for risky in ["(a+)+$", "(x|y)*", "(X|Y)*", "(b+)*", "(a*){2}", "(a+)?"] {
            #expect(RecipientPatternRegex.hasRedosRisk(risky), "\(risky)")
        }
        for safe in ["[(a+)+]", "SH*P", "^SH(OP|IP)\\b", "(x|y)?", #"[\]](a+)"#, "a+b*"] {
            #expect(!RecipientPatternRegex.hasRedosRisk(safe), "\(safe)")
        }
    }

    /// `JSON.parse`'s messages for the admin `filters` parameter (recorded in the admin corpora).
    @Test func jsonParseMessages() {
        let cases: [(String, String)] = [
            ("", "Unexpected EOF"),
            ("true\u{0}", "Unrecognized token '\u{0}'"),
            (",'\u{1F}", "Unexpected token ','"),
            ("-01e3-01e3", "Unable to parse JSON string"),
            ("0x1F  ", "Unable to parse JSON string"),
            (".", "Unexpected token '.'"),
            ("0true", "Unable to parse JSON string"),
            ("__proto__+", "Unexpected identifier \"__proto__\""),
            ("true#", "Unrecognized token '#'"),
            ("\u{A0}", "Unrecognized token '\u{A0}'"),
            (";", "Unexpected token ';'"),
            ("{bad", "Expected '}'"),
            ("not-array", "Unexpected identifier \"not\""),
            ("[1", "Expected ']'"),
            ("[1#", "Unrecognized token '#'"),
            ("{\"a\" 1}", "Expected ':' before value in object property definition"),
            ("{\"a\":1,}", "Property name must be a string literal"),
            ("\"abc", "Unterminated string"),
        ]
        for (text, reason) in cases {
            guard case .failure(let failure) = WireJSON.parse(text) else {
                Issue.record("\(text) parsed")
                continue
            }
            #expect(failure.message == "JSON Parse error: \(reason)", "\(text)")
        }
        guard case .success(let value) = WireJSON.parse(#"[{"column":"name"}]"#) else {
            Issue.record("a valid filter list failed")
            return
        }
        #expect(value?.arrayValue?.count == 1)
    }

    /// `new Date(value)` validity for the saved-chart bounds.
    @Test func dateValidity() {
        for valid: WireValue in [
            .string("2025-01-15T10:00:00Z"), .string("2025-01-15T10:00:00.123+01:00"), .string("2025"),
            .string("March 3 2025"), .string("Mon, 3 Mar 2025 10:00 GMT+0100"), .string("01/15/2025"),
            .number(1_736_899_200_000), .bool(true), .null,
        ] {
            #expect(WireDate.isValid(valid), "\(valid)")
        }
        for invalid: WireValue in [
            .string("not-a-date"), .string("bad date"), .string("2025-13-01T00:00:00Z"), .string(""),
            .array([]), .object(WireObject()), .number(.infinity), .number(9e15),
        ] {
            #expect(!WireDate.isValid(invalid), "\(invalid)")
        }
        #expect(!WireDate.isValid(nil))
    }

    // MARK: - Stored-pattern review

    private static let reviewSeed = [
        """
        INSERT INTO recipients (id, name, normalized_name, is_active, created_at, updated_at) VALUES
          (1, 'SHOP', 'SHOP', 1, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')
        """,
        """
        INSERT INTO recipient_match_patterns (id, recipient_id, pattern, pattern_kind, case_sensitive, created_at,
          updated_at) VALUES
          (1, 1, '^SHOP', 'regex', 0, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
          (2, 1, '(?<=A)B', 'regex', 0, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
          (3, 1, '^\\uD83D', 'regex', 1, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
          (4, 1, 'SHOP', 'literal_prefix', 0, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')
        """,
        """
        INSERT INTO import_batches (id, adapter_name, source_filename, status, rows_total, rows_imported, started_at)
          VALUES (1, 'KBC', 'kbc.csv', 'complete', 3, 3, '2025-03-01T09:00:00.000000Z')
        """,
        """
        INSERT INTO import_staging_rows (id, batch_id, row_index, status, recipient_raw, match_source,
          matched_pattern_id) VALUES
          (1, 1, 0, 'committed', ' shop ltd ', 'pattern', 1),
          (2, 1, 1, 'committed', '🚀 SHOP', 'pattern', 3),
          (3, 1, 2, 'committed', 'Shop Antwerp', 'pattern', 4)
        """,
    ]

    private static func flags(_ session: BackendSession) throws -> [Int64: Bool] {
        var out: [Int64: Bool] = [:]
        for row in try session.rows("SELECT pattern_id, needs_review FROM recipient_pattern_reviews") {
            out[try row.int64("pattern_id")] = try row.bool("needs_review")
        }
        return out
    }

    /// The first open checks every stored pattern once: one that no longer compiles or misses
    /// a name it assigned is flagged, the others are not; pattern rows are not written; the
    /// list shows `needs_review` only on flagged rows; editing the definition clears it.
    @Test func reviewFlagsChangedPatternsOnce() async throws {
        let file = try ParityTests.migratedDatabase(seed: Self.reviewSeed, foreignKeysWhileSeeding: false)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let flags = try await database.run { session in try Self.flags(session) }
        #expect(flags == [1: false, 2: true, 3: true, 4: false])

        let stamps = try await database.run { session in
            try session.rows("SELECT DISTINCT updated_at FROM recipient_match_patterns").map { try $0.text("updated_at") }
        }
        #expect(stamps.count == 1)

        let list = try await database.run { session in try RecipientPatterns.list(session, RecipientID(rawValue: 1)) }
        let items = try list.data.objectValue?["items"]?.arrayValue ?? []
        let flagged = items.compactMap { item -> Int? in
            guard let object = item.objectValue, case .bool(true)? = object["needs_review"] else { return nil }
            return object["id"]?.intValue
        }
        #expect(flagged.sorted() == [2, 3])
        #expect(items.count == 4)

        try await database.run { session in
            try RecipientPatterns.update(
                session, RecipientPatternID(rawValue: 3),
                RecipientPatterns.UpdateInput(pattern: "^🚀"))
        }
        let after = try await database.run { session in try Self.flags(session) }
        #expect(after[3] == false)
        #expect(after[2] == true)
    }
}

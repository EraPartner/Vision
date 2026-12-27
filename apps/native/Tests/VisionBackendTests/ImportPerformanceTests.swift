import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The shortcuts of a bank import give the answers of the general code beside them.
@Suite struct ImportPerformanceTests {
    /// A repeatable source of numbers (xorshift).
    private struct Sequence64 {
        private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

        mutating func next(below bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(bound))
        }

        mutating func text(of characters: [Character], upTo length: Int) -> String {
            String((0..<next(below: length + 1)).map { _ in characters[next(below: characters.count)] })
        }
    }

    // MARK: Identity

    @Test func identityTextOfAsciiFollowsTheGeneralRules() {
        var numbers = Sequence64()
        let characters = Array("aZ9 -.\t\n\u{0B}\u{1F}/~@[`{")
        for _ in 0..<2_000 {
            let text = numbers.text(of: characters, upTo: 14)
            // One accented letter in front sends the same text down the general path.
            let plain = ImportIdentity.normalizeIdentityText(text)
            let general = ImportIdentity.normalizeIdentityText("\u{E9} " + text)
            #expect(general == (plain.isEmpty ? "\u{C9}" : "\u{C9} " + plain), "\(text.debugDescription)")
        }
        #expect(ImportIdentity.normalizeIdentityText("  caf\u{E9}\u{A0}\u{A0}de  \u{FB01}n ") == "CAF\u{C9} DE FIN")
        #expect(ImportIdentity.normalizeIdentityText("") == "")
    }

    @Test func aDigestIsStoredAsLowerCaseHexadecimal() {
        #expect(
            ImportIdentity.sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func aRecordLosesOneLineEndOnly() {
        for (raw, kept) in [
            ("a,b\r\n", "a,b"), ("a,b\n", "a,b"), ("a,b\r", "a,b"), ("a,b", "a,b"), ("a,b\n\n", "a,b\n"),
            ("a,b\n\r", "a,b\n"), ("\r\n", ""), ("", ""), ("\u{E9}\r\n", "\u{E9}"),
        ] {
            #expect(BankImportText.rawData(CSVParse.Record(cells: [], fields: [:], raw: raw)) == kept)
        }
    }

    // MARK: CHECK functions

    @Test func onlyTheStoredTimestampFormIsCanonical() throws {
        let time = SQLTimestamps(timeZone: try #require(TimeZone(identifier: "Europe/Brussels")))
        for (text, canonical) in [
            ("2026-01-15T10:20:30.123456Z", true), ("2024-02-29T23:59:59.000000Z", true),
            ("2026-02-29T10:20:30.123456Z", false), ("0000-01-15T10:20:30.123456Z", false),
            ("2026-01-15T24:00:00.000000Z", false), ("2026-01-15T10:20:60.000000Z", false),
            ("2026-01-15T10:60:30.000000Z", false), ("2026-01-15 10:20:30.123456Z", false),
            ("2026-01-15T10:20:30.123Z", false), ("2026-01-15", false), ("", false), ("now", false),
        ] {
            #expect(time.isCanonicalTimestamp(text) == canonical, "\(text)")
            #expect(
                time.isCanonicalTimestamp(text)
                    == (SQLTimestamps.isTimestampText(text) && (try? time.canonicalTimestamp(text)) == text))
        }
    }

    @Test func aFixedClassPatternAnswersAsTheExpressionDoes() throws {
        let digest = String(repeating: "0a9f", count: 16)
        for (pattern, value, matches) in [
            ("^[0-9a-f]{64}$", digest, true), ("^[0-9a-f]{64}$", digest + "0", false),
            ("^[0-9a-f]{64}$", String(digest.dropLast()) + "g", false), ("^[0-9a-f]{64}$", digest.uppercased(), false),
            ("^[0-9a-f]{64}$", String(digest.dropLast()) + "\u{E9}", false), ("^[A-Z]{3}$", "EUR", true),
            ("^[A-Z]{3}$", "EUr", false), ("^[A-Z]{3}$", "", false), ("^[abc]{2}$", "ca", true), ("^[abc]{2}$", "cd", false),
            ("^[a-c-]{2}$", "a-", true), ("^[^a]{1}$", "b", true), ("^[a]{0}$", "", true), ("^a[A-Z]{3}$", "aEUR", true),
        ] {
            #expect(try SQLText.regexpMatch(pattern, value) == matches, "\(pattern) \(value)")
        }
    }

    // MARK: JSON text

    @Test func quotedTextReadsBack() throws {
        var numbers = Sequence64()
        let characters: [Character] = ["a", "\"", "\\", "\n", "\r\n", "\t", "\u{08}", "\u{0C}", "\u{01}", "\u{1F}", "\u{E9}", "\u{301}", "\u{1F600}"]
        for _ in 0..<500 {
            let text = numbers.text(of: characters, upTo: 9)
            let quoted = WireValue.string(text).jsonText
            let read = try JSONDecoder().decode([String].self, from: Data("[\(quoted)]".utf8))
            #expect(read.first.map { Array($0.unicodeScalars) } == Array(text.unicodeScalars))
        }
        #expect(WireValue.string("\u{01}\u{1F}\"\\\n\u{08}").jsonText == #""\u0001\u001f\"\\\n\b""#)
    }

    @Test func aRepeatedKeyKeepsItsPlaceAndTheLastValue() {
        var pairs = (0..<20).map { ("key\($0)", WireValue.int($0)) }
        #expect(WireObject(pairs).keys == pairs.map(\.0))
        #expect(WireObject(pairs)["key19"] == .int(19))
        pairs.append(("key3", .int(99)))
        let object = WireObject(pairs)
        #expect(object.count == 20)
        #expect(object.keys == (0..<20).map { "key\($0)" })
        #expect(object["key3"] == .int(99))
    }

    // MARK: Payee matching

    @Test func preparedTrigramsShareWhatTheSetsShare() {
        var numbers = Sequence64()
        let characters = Array("ABab1 -\u{E9}")
        for _ in 0..<1_000 {
            let (left, right) = (numbers.text(of: characters, upTo: 12), numbers.text(of: characters, upTo: 12))
            let shared = SQLText.trigrams(left).intersection(SQLText.trigrams(right)).count
            #expect(SQLText.sharedTrigrams(SQLText.TrigramSet(left), SQLText.TrigramSet(right)) == shared)
        }
    }
}

import Foundation
import Testing

@testable import VisionNativeCore

/// The messages the code writes in English, and `authored.nl.json`, which gives them in Dutch.
@Suite struct AuthoredTextsTests {
    private static let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    private static func dutchTable() throws -> [String: String] {
        let file = package.appending(path: "Sources/VisionNativeUI/Resources/Strings/authored.nl.json")
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
    }

    private let texts = AuthoredTexts(table: [
        "The file is empty": "Het bestand is leeg",
        "Account {id} not found": "Rekening {id} niet gevonden",
        "{field} is required": "{field} is verplicht",
        "Payee name is required": "Vul een naam in",
        "Row {row} not found in batch {batch}": "Rij {row} niet gevonden in import {batch}",
        "Row {row} not found in batch {batch} or closed": "Rij {row} niet gevonden in import {batch} of gesloten",
        "Invalid pattern: {reason}": "Ongeldig patroon: {reason}",
        "number too large in {} quantifier": "het getal tussen {} is te groot",
    ])

    @Test(arguments: [
        ("The file is empty", "Het bestand is leeg"),
        ("Account 12 not found", "Rekening 12 niet gevonden"),
        // The key with the most fixed text wins, and `field` is one word.
        ("Payee name is required", "Vul een naam in"),
        ("amount is required", "amount is verplicht"),
        ("Row 3 not found in batch 4 or closed", "Rij 3 niet gevonden in import 4 of gesloten"),
        ("Row 3 not found in batch 4", "Rij 3 niet gevonden in import 4"),
        // A reason is a message of its own.
        ("Invalid pattern: number too large in {} quantifier", "Ongeldig patroon: het getal tussen {} is te groot"),
        ("Invalid pattern: other", "Ongeldig patroon: other"),
        // The validation's list of `path: message`.
        ("body.date: date is required; Account 1 not found", "body.date: date is verplicht; Rekening 1 niet gevonden"),
        ("amount is required; something new", "amount is verplicht; something new"),
    ])
    func translates(_ message: String, _ dutch: String) {
        #expect(texts.text(message) == dutch)
    }

    @Test(arguments: ["", "Account 12", "The account name is required", "Note: something new", "Account not found"])
    func keepsAMessageItDoesNotKnow(_ message: String) {
        #expect(texts.translation(message) == nil)
        #expect(texts.text(message) == message)
    }

    @Test func aMessageSaysTheSameInBothLanguages() throws {
        let names = /\{(\w+)\}/
        for (message, dutch) in try Self.dutchTable() {
            let given = Set(message.matches(of: names).map(\.1))
            #expect(Set(dutch.matches(of: names).map(\.1)).isSubset(of: given), "\(message)")
            #expect(!dutch.contains("—") || message.contains("$1"), "\(message)")
        }
    }

    /// Texts of the calls below that nobody reads.
    private static let withoutDutch: Set<String> = [
        // A guard on a caller inside Vision; the interface has no way to cause it.
        "createBundle requires the database schema version", "encryptBundle requires a passphrase",
        "Vision backup and restore require the native runtime",
        "Attachment rollback directories must share a parent", "AES-256 requires a 32-byte key",
        "AES-CTR requires a 16-byte counter", "AES-GCM requires a 12-byte nonce", "deriveKeyV2 requires a 16-byte salt",
    ]

    /// Every message a call below writes as a literal has its Dutch text. An interpolated value
    /// reads as one word here.
    @Test func everyMessageHasADutchText() throws {
        let dutch = AuthoredTexts(table: try Self.dutchTable())
        let interpolation = #"\\\((?:[^()"]|"[^"\n]*"|\((?:[^()]|\([^()]*\))*\))*\)"#
        let literal = #""(?:[^"\\\n]|\\[^(\n]|"# + interpolation + #")*""#
        let calls =
            #"(?:(?:\.(?:validation|notFound|conflict|unavailable|shown)|\b(?:issues|messages|errors)\.append"#
            + #"|\bAnalysisFormulaError|\bAnalysisInterchangeError|\bBackupFailure)\(\s*(?:\.\w+,\s*)?|\bNativeRuntimeError\(\s*"\w+",\s*"#
            + #"|\bValidationIssue\((?:[^"]|"\w*")*?message:\s*)"#
        let written = try Regex(
            calls + "(" + literal + #"(?:\s*\+\s*"# + literal + ")*)", as: (Substring, Substring).self)
        let joint = try Regex(#""\s*\+\s*""#)
        let value = try Regex(interpolation)
        var count = 0
        for directory in ["Sources/VisionBackend", "Sources/VisionNativeCore", "VisionNative"] {
            let files = FileManager.default.enumerator(
                at: Self.package.appending(path: directory), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                // The model reads what an AI tool answers, and a developer what the Demo seed gets wrong.
                let name = file.lastPathComponent
                guard file.pathExtension == "swift", !name.hasPrefix("AiTools"), !name.contains("Demo") else { continue }
                for match in try String(contentsOf: file, encoding: .utf8).matches(of: written) {
                    let message = match.output.1.replacing(joint, with: "").dropFirst().dropLast()
                        .replacing(value, with: "x1").replacing(#"\""#, with: "\"").replacing(#"\\"#, with: #"\"#)
                    // `path: value` and a text key hold no words of their own.
                    guard message.replacing("x1", with: "").contains(/\p{L} \p{L}/) else { continue }
                    count += 1
                    if Self.withoutDutch.contains(String(message)) { continue }
                    #expect(
                        dutch.translation(String(message)) != nil,
                        "\(file.lastPathComponent): add \"\(message)\" to authored.nl.json")
                }
            }
        }
        #expect(count > 700)
    }
}

import Foundation

public enum RuleKind: String, Sendable {
    /// No baseline: every hit needs `// lint:allow <rule> <reason>`.
    case strict
    /// Counted per file in apps/native/lint-baseline.txt; the total per rule may only go down.
    case ratchet
}

/// One ban-list rule. `needles` are literal byte strings of which a masked code line must hold
/// at least one before the pattern runs (a necessary condition, for speed only).
public struct LintRule: Sendable {
    public let id: String
    public let kind: RuleKind
    public let description: String
    let needles: [[UInt8]]
    /// True when the masked code line (of the file at the repository-relative path) has a hit.
    let matches: @Sendable (_ code: String, _ file: String) -> Bool

    func mayMatch(_ line: [UInt8]) -> Bool {
        needles.contains { contains(line, $0) }
    }
}

/// `haystack` holds `needle` as a contiguous byte run.
func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
    guard !needle.isEmpty else { return true }
    guard haystack.count >= needle.count else { return false }
    return haystack.withUnsafeBufferPointer { h in
        needle.withUnsafeBufferPointer { n in
            memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil
        }
    }
}

/// A compiled pattern with the JavaScript `RegExp` operations the rules use.
struct Pattern: Sendable {
    let regex: NSRegularExpression

    init(_ pattern: String) {
        do {
            regex = try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("invalid lint pattern \(pattern): \(error)")
        }
    }

    private static func range(_ text: String) -> NSRange { NSRange(location: 0, length: text.utf16.count) }

    func test(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: Pattern.range(text)) != nil
    }

    /// UTF-16 offsets of every match (`String.matchAll`).
    func offsets(_ text: String) -> [Int] {
        regex.matches(in: text, range: Pattern.range(text)).map(\.range.location)
    }

    /// Every match replaced by as many spaces (`replace(re, m => " ".repeat(m.length))`).
    func blank(_ text: String) -> String {
        let matches = regex.matches(in: text, range: Pattern.range(text))
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            result.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
        }
        return result as String
    }

    /// Every match replaced by `template` (`$1` is the first group).
    func replace(_ text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: Pattern.range(text), withTemplate: template)
    }
}

private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

private func rule(
    _ id: String, _ kind: RuleKind, _ description: String, needles: [String],
    _ matches: @escaping @Sendable (_ code: String, _ file: String) -> Bool
) -> LintRule {
    LintRule(id: id, kind: kind, description: description, needles: needles.map(bytes), matches: matches)
}

private func simple(
    _ id: String, _ kind: RuleKind, _ description: String, needles: [String], _ pattern: String
) -> LintRule {
    let compiled = Pattern(pattern)
    return rule(id, kind, description, needles: needles) { code, _ in compiled.test(code) }
}

private func basename(_ file: String) -> String {
    file.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? file
}

private let moneyFile = Pattern("(Money|Price|Amount|Balance|Currency|Tax)")
private let apiLayer = "/VisionNativeCore/API/"
/// The backend's Belgian tax engine is a port of packages/shared-utils/src/belgianTax, which
/// computes in JavaScript numbers; it has to use Double to give the same answers bit for bit
/// (apps/native/parity/plans/belgian-tax.jsonl replays them). The price layer cores are a port of
/// services/prices, which reads and repairs provider prices as JavaScript numbers
/// (apps/native/parity/plans/prices.jsonl replays them); the same holds for the area file that
/// routes those cores (Areas/Prices.swift, the corpus prices-mutations.json). The report renderers
/// are a port of services/reports, which formats the fetched JavaScript numbers into the printed
/// text (apps/native/parity/plans/reports.jsonl replays them).
private let jsNumberParity = [
    "/VisionBackend/Tax/",
    "/VisionBackend/Prices/",
    "/VisionBackend/Areas/Prices.swift",
    "/VisionBackend/Reports/",
]

/// The files that hold a `URLSession`, each behind the Settings › Privacy gate (ADR-271, ADR-286):
/// the providers' fetcher, which only `ProviderNetwork` hands out; the shell's own requests, which
/// `NetworkAccess` refuses in offline mode; and the client of the Mac's own loopback services.
private let networkFiles = [
    "/VisionBackend/HTTP/ProviderFetcher.swift",
    "/VisionNativeCore/Settings/NetworkPolicy.swift",
    "/VisionNativeCore/Runtime/LocalSystem.swift",
]

private let stringAnyDict = #"\[\s*String\s*:\s*Any\s*\]"#
/// An implicitly unwrapped optional declaration: `: Type!`, `: Type<T>!`, `: [T]!`.
private let iuoDeclaration = #":\s*[A-Z][\w.]*(?:<[^>]*>)?(?:\[[^\]]*\])?!(?![=.\w])"#

/// The rules, in the order the TypeScript lint listed them (the baseline's order).
public let lintRules: [LintRule] = {
    let stringAnyDictPattern = Pattern(stringAnyDict)
    let anyWord = Pattern(#"\bAny\b"#)
    let forceKeyword = Pattern(#"\b(?:try|as)!"#)
    let iuoGroup = Pattern(#"(:\s*[A-Z][\w.]*(?:<[^>]*>)?(?:\[[^\]]*\])?)!(?![=.\w])"#)
    let postfixBang = Pattern(#"[\w)\]?]!(?!=)"#)
    let double = Pattern(#"\bDouble\b"#)
    let rawId = Pattern(#"\b[a-z]\w*(?:Id|ID)\??\s*:\s*(?:Int|String)\b"#)
    let rawCurrency = Pattern(#"\b[a-z]\w*[cC]urrency\w*\??\s*:\s*(?:Int|String)\b"#)
    let equalsLiteral = Pattern(#"==\s*""#)
    let caseLiteral = Pattern(#"\bcase\s+""#)
    let assumeIsolated = Pattern(#"\bassumeIsolated\b"#)
    let unknownDefault = Pattern(#"@unknown\s+default\s*:"#)
    let labelDefault = Pattern(#"[,()]\s*default\s*:"#)
    let defaultClause = Pattern(#"\bdefault\s*:"#)
    let publicType = Pattern(#"\bpublic\s+(?:(?:final|open)\s+)?(?:class|struct|enum|actor)\b"#)
    let sendable = Pattern(#"\bSendable\b"#)
    let urlSession = Pattern(#"\bURLSession\b"#)

    return [
        simple("force-cast", .strict, "as!", needles: ["as!"], #"\bas!"#),
        simple("force-try", .strict, "try!", needles: ["try!"], #"\btry!"#),
        simple(
            "fatal-error", .strict, "fatalError / preconditionFailure",
            needles: ["fatalError", "preconditionFailure"], #"\b(?:fatalError|preconditionFailure)\s*\("#),
        simple(
            "unchecked-sendable", .strict, "@unchecked Sendable", needles: ["@unchecked"],
            #"@unchecked\s+Sendable\b"#),
        simple(
            "nonisolated-unsafe", .strict, "nonisolated(unsafe)", needles: ["nonisolated(unsafe)"],
            #"\bnonisolated\(unsafe\)"#),
        simple("any-hashable", .strict, "AnyHashable", needles: ["AnyHashable"], #"\bAnyHashable\b"#),
        simple("string-any-dict", .strict, "[String: Any]", needles: ["Any"], stringAnyDict),
        rule("explicit-any", .strict, "explicit Any", needles: ["Any"]) { code, _ in
            anyWord.test(stringAnyDictPattern.blank(code))
        },
        simple("implicit-unwrap", .strict, "implicitly unwrapped optional", needles: ["!"], iuoDeclaration),
        rule("force-unwrap", .strict, "postfix force unwrap", needles: ["!"]) { code, _ in
            // Mask try! / as! (own rules) and IUO declarations (own rule).
            let masked = iuoGroup.replace(forceKeyword.blank(code), with: "$1 ")
            // `x!` where the bang is not part of `!=`; prefix `!x` follows a space or bracket.
            return postfixBang.test(masked)
        },
        rule("double-money", .strict, "Double in money-named files", needles: ["Double"]) { code, file in
            moneyFile.test(basename(file)) && !jsNumberParity.contains { file.contains($0) } && double.test(code)
        },
        rule(
            "raw-id", .strict, "raw Int/String for *Id/*ID outside the API layer", needles: ["Id", "ID"]
        ) { code, file in
            !file.contains(apiLayer) && rawId.test(code)
        },
        rule(
            "raw-currency", .strict, "raw Int/String for *currency names outside the API layer",
            needles: ["urrency"]
        ) { code, file in
            !file.contains(apiLayer) && rawCurrency.test(code)
        },
        rule(
            "string-literal-compare", .ratchet, #"== "literal" and case "literal""#, needles: ["==", "case"]
        ) { code, _ in
            equalsLiteral.test(code) || caseLiteral.test(code)
        },
        simple("any-view", .ratchet, "AnyView type erasure", needles: ["AnyView"], #"\bAnyView\s*\("#),
        // Memory-safety containment (ADR-274): the raw SQLite FFI is the only unsafe surface.
        // Strict everywhere, including Persistence: every hit needs a line-level reason.
        simple("unsafe-bitcast", .strict, "unsafeBitCast", needles: ["unsafeBitCast"], #"\bunsafeBitCast\b"#),
        simple("unsafe-downcast", .strict, "unsafeDowncast", needles: ["unsafeDowncast"], #"\bunsafeDowncast\b"#),
        simple(
            "unsafe-pointer", .strict, "Unsafe*Pointer (the FFI's surface; prefer typed wrappers)",
            needles: ["Unsafe"], #"\bUnsafe[A-Za-z]*Pointer\b"#),
        simple(
            "assuming-memory-bound", .strict, "assumingMemoryBound", needles: ["assumingMemoryBound"],
            #"\bassumingMemoryBound\b"#),
        simple("bind-memory", .strict, "bindMemory", needles: ["bindMemory"], #"\bbindMemory\b"#),
        simple(
            "with-unsafe-bytes", .strict, "withUnsafeBytes / withUnsafeMutableBytes", needles: ["withUnsafe"],
            #"\bwithUnsafe(?:Mutable)?Bytes\b"#),
        simple("preconcurrency", .strict, "@preconcurrency", needles: ["@preconcurrency"], #"@preconcurrency\b"#),
        // No JavaScript engine in the native app (ADR-277 phase 6).
        simple(
            "javascript-engine", .strict, "import JavaScriptCore / JSContext",
            needles: ["JavaScriptCore", "JSContext"], #"\bimport\s+JavaScriptCore\b|\bJSContext\b"#),
        // Thread-safety discipline (ADR-274).
        rule(
            "assume-isolated", .strict, "assumeIsolated outside test targets", needles: ["assumeIsolated"]
        ) { code, file in
            !file.contains("/Tests/") && assumeIsolated.test(code)
        },
        simple(
            "fire-and-forget-task", .ratchet,
            "Task {} sites (explicit @Sendable captures and a cancellation path required)", needles: ["Task"],
            #"\bTask\s*\{"#),
        // Exhaustiveness: the compiler should force it over the project's own enums.
        rule(
            "switch-default", .ratchet,
            "default: in a switch (own enums must be exhaustive; @unknown default excepted)", needles: ["default"]
        ) { code, _ in
            // `default:` at statement position only: an argument label (`binding(id, path, default: x)`)
            // follows `,` or `(` and is not a switch clause.
            defaultClause.test(labelDefault.blank(unknownDefault.blank(code)))
        },
        // Public-API Sendable audit: conform on the declaration line (struct/enum/class/actor).
        rule(
            "public-sendable", .ratchet, "public type without explicit Sendable on its declaration line",
            needles: ["public"]
        ) { code, _ in
            let utf16 = code.utf16
            return publicType.offsets(code).contains { offset in
                let start = utf16.index(utf16.startIndex, offsetBy: offset)
                return !sendable.test(String(code[start...]))
            }
        },
        // One way out to the network (ADR-286): a request made elsewhere ignores the privacy switches.
        rule(
            "raw-url-session", .strict,
            "URLSession outside the gated network files (use ProviderNetwork or NetworkAccess.data)",
            needles: ["URLSession"]
        ) { code, file in
            !file.contains("/Tests/") && !networkFiles.contains { file.hasSuffix($0) } && urlSession.test(code)
        },
        // A Mac app has no terminal: output goes to main.log through DiagnosticLog or RuntimeLogging.
        simple(
            "console-output", .strict, "print / debugPrint / fputs / NSLog (use DiagnosticLog)",
            needles: ["rint(", "fputs(", "NSLog("], #"(?<![.\w])(?:print|debugPrint|fputs|NSLog)\s*\("#),
        // Localization keys (ADR-274): catalog lookups go through the generated key type.
        simple(
            "raw-string-key", .ratchet, #"t("raw key") instead of the generated NativeTextKey"#, needles: ["t("],
            #"\bt\(\s*""#),
    ]
}()

public let lintRuleIds: [String] = lintRules.map(\.id)

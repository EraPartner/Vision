import Foundation

public enum RuleKind: String, Sendable {
    /// No baseline: every hit needs `// lint:allow <rule> <reason>`.
    case strict
    /// Counted per file in apps/native/lint-baseline.txt; the total per rule may only go down. For a
    /// new rule whose hits cannot all be fixed at once (ADR-307).
    case ratchet
}

/// The Swift files a rule reads.
public enum RuleScope: String, Sendable {
    /// Shipped code and the developer tools.
    case app
    /// The test targets.
    case tests

    static func of(_ file: String) -> RuleScope { file.contains("/Tests/") ? .tests : .app }
}

/// One ban-list rule. `needles` are literal byte strings of which a masked code line must hold
/// at least one before the pattern runs (a necessary condition, for speed only).
public struct LintRule: Sendable {
    public let id: String
    public let kind: RuleKind
    public let description: String
    public let scope: RuleScope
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
            // lint:allow fatal-error a rule with a bad pattern would pass everything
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

    /// The first group of every match.
    func captures(_ text: String) -> [String] {
        let whole = text as NSString
        return regex.matches(in: text, range: Pattern.range(text)).map { whole.substring(with: $0.range(at: 1)) }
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
    _ id: String, _ kind: RuleKind, _ description: String, scope: RuleScope = .app, needles: [String],
    _ matches: @escaping @Sendable (_ code: String, _ file: String) -> Bool
) -> LintRule {
    LintRule(id: id, kind: kind, description: description, scope: scope, needles: needles.map(bytes), matches: matches)
}

private func simple(
    _ id: String, _ kind: RuleKind, _ description: String, scope: RuleScope = .app, needles: [String],
    _ pattern: String
) -> LintRule {
    let compiled = Pattern(pattern)
    return rule(id, kind, description, scope: scope, needles: needles) { code, _ in compiled.test(code) }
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

let deadDeclarationRule = "dead-declaration"
let testOnlyRule = "test-only-declaration"
let unusedAllowRule = "unused-allow"
let switchDefaultRule = "switch-default"
let stringCompareRule = "string-literal-compare"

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
    let taskStart = #"\bTask(?:\.detached)?\s*(?:<[^{]*>\s*)?(?:\([^{]*\)\s*)?\{"#
    let droppedTask = Pattern(#"(?<!-> )(?<!: )(?<!= )(?<!return )(?<!await )(?<!\?\? )(?<!\()"# + taskStart)
    let discardedTask = Pattern(#"\b_\s*=\s*"# + taskStart)
    let isolationClaim = Pattern(#"\bassumeIsolated\b"#)
    let unknownDefault = Pattern(#"@unknown\s+default\s*:"#)
    let labelDefault = Pattern(#"[,()]\s*default\s*:"#)
    let defaultClause = Pattern(#"(?<!\.)\bdefault\s*:"#)
    let publicType = Pattern(#"\bpublic\s+(?:(?:final|open)\s+)?(?:class|struct|enum|actor)\b"#)
    let emptyCatch = Pattern(#"\bcatch\s*\{\s*\}"#)
    let discardedTry = Pattern(
        #"(?:^\s*|;\s*|\b_\s*=\s*|\b(?:(?:Event)?Task|defer|else|do|if|for)\b[^{]*(?<!\()\{\s*)try\?"#)
    let cleanup = Pattern(#"\btry\?.*(?:\.close\(|\.remove(?:Item)?\(|\bTask\.sleep\b)"#)
    let rawKey = Pattern(#"\bt\(\s*""#)
    let consoleOutput = Pattern(#"(?<![.\w])(?:print|debugPrint|fputs|NSLog)\s*\("#)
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
        // A misspelled word compiles and never matches; an enum case does not compile. One character
        // (`"/"`, `"\n"`) is what a scanner looks for, which has no name: `WordLiterals` leaves it out.
        rule(
            stringCompareRule, .strict, #"== "literal" and case "literal""#, needles: ["==", "case"]
        ) { code, _ in
            equalsLiteral.test(code) || caseLiteral.test(code)
        },
        simple("any-view", .strict, "AnyView type erasure", needles: ["AnyView"], #"\bAnyView\s*\("#),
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
        ) { code, _ in isolationClaim.test(code) },
        // Nobody can cancel or await a task whose handle is dropped, and an error it throws is lost.
        // `Task {`, `Task(priority: x) {`, `Task<A, B> {` and `Task.detached(…) {`, but not one that
        // is stored, returned, passed on or awaited, and not a declaration that ends in a task type
        // (`-> Task<A, B> {`). `_ = Task {` drops it too.
        rule(
            "fire-and-forget-task", .strict,
            "a Task whose handle is dropped (keep the handle, use .task, or EventTask.start for an event)",
            needles: ["Task"]
        ) { code, _ in droppedTask.test(code) || discardedTask.test(code) },
        simple(
            "raw-lock", .strict, "NSLock / DispatchSemaphore (use Mutex, which the compiler checks)",
            needles: ["Lock", "lock", "Semaphore", "mutex"],
            #"\b(?:NSLock|NSRecursiveLock|NSCondition|DispatchSemaphore|os_unfair_lock|pthread_mutex_t)\s*\("#),
        // A failure that nobody sees (ADR-290): the launch price refresh failed on every start for
        // weeks behind `_ = try?`. Closing or deleting what is being thrown away is excepted.
        rule(
            "discarded-error", .strict,
            "a discarded failure: `_ = try?`, a bare `try?` or `catch {}` (use DiagnosticLog.shared.attempt)",
            needles: ["try?", "catch"]
        ) { code, _ in
            emptyCatch.test(code) || (discardedTry.test(code) && !cleanup.test(code))
        },
        // A failed read that turns into a value (ADR-290): the portfolio summary ignored the chosen
        // cost basis, because a failed read counted as "no setting". Missing data and a failed read
        // are different answers.
        simple(
            "hidden-read-failure", .strict,
            "a database read behind `try?`, or a failed service read shown as an empty list"
                + " (throw, show it, or DiagnosticLog.shared.attempt)",
            needles: ["try?"],
            #"\btry\?\s+(?:await\s+)?(?:\w+\.)*(?:session|database)\.(?:run|rows?|write)\b|\(try\?\s+await\s.*\)\s*\?\?\s*\["#),
        // Calendar days are Gregorian (ADR-264, ADR-290). The system calendar can be Buddhist or
        // Japanese, and then `.year` is 2569 or 8.
        simple(
            "system-calendar", .strict, "Calendar.current for calendar days (use PlannedDates.local)",
            needles: ["urrent"],
            #"\bCalendar\.(?:current|autoupdatingCurrent)\b|\b(?:calendar:|Calendar\s*=)\s*\.(?:current|autoupdatingCurrent)\b"#),
        // A declaration nothing names. Found over the whole tree by `DeadDeclarations`, not per line.
        rule(
            deadDeclarationRule, .strict, "a declaration whose name occurs nowhere else (remove it)", needles: []
        ) { _, _ in false },
        // Code that only a test uses ships for nothing, and ties the test to the inside of its type
        // (ADR-307). Found like the rule above.
        rule(
            testOnlyRule, .ratchet,
            "app code that only tests use (test through what the app calls, and remove it)", needles: []
        ) { _, _ in false },
        // SQLite's own operators on exact decimals. Found in the SQL strings by `SQLDecimalRule`.
        rule(sqlDecimalRule, .strict, "SQLite arithmetic, comparison or order on an exact decimal", needles: []) { _, _ in
            false
        },
        // An exception that excuses nothing: the code was fixed, or the rule's name is misspelled.
        // Reported by `NativeLint.scan`, which knows which comments suppressed a hit.
        rule(
            unusedAllowRule, .strict, "a lint:allow that suppresses nothing (remove the comment)", needles: []
        ) { _, _ in false },
        // Tests: a switched-off test and a fixed wait both hide a failure.
        simple(
            "disabled-test", .strict, "a disabled, conditional or known-failing test", scope: .tests,
            needles: ["abled(", "withKnownIssue", "XCTSkip"],
            #"@(?:Test|Suite)\b.*\.(?:disabled\(|enabled\(\s*if\b)|\bwithKnownIssue\b|\bXCTSkip"#),
        simple(
            "test-sleep", .strict, "a fixed wait in a test (await the condition or inject the clock)", scope: .tests,
            needles: ["sleep"], #"\b(?:Task|Thread)\.sleep\b|\busleep\s*\("#),
        // Tests that prove little (ADR-307). The app has no request client since ADR-289, so a test
        // through one checks JSON that nothing sends; a view with a size has only not crashed.
        simple(
            "request-client-test", .ratchet, "a test through the request client (use a typed fake of the service)",
            scope: .tests, needles: ["APIClient("], #"\bAPIClient\("#),
        simple(
            "empty-layout-check", .ratchet, "a check that a view has some size (check what it shows)", scope: .tests,
            needles: ["fittingSize"], #"\bfittingSize\.(?:width|height)\s*>\s*0\b"#),
        // Exhaustiveness: the compiler should force it over the project's own enums.
        rule(
            switchDefaultRule, .strict,
            "default: in a switch over an enum (name every case; @unknown default excepted)", needles: ["default"]
        ) { code, _ in
            // `default:` at statement position only: an argument label (`binding(id, path, default: x)`)
            // follows `,` or `(`, and an enum's own `.default` case a dot. `SwitchDefaults` then takes
            // away the clauses the compiler asks for (a switch over text, numbers or types).
            defaultClause.test(labelDefault.blank(unknownDefault.blank(code)))
        },
        // Public-API Sendable audit: conform on the declaration line (struct/enum/class/actor).
        rule(
            "public-sendable", .strict, "public type without explicit Sendable on its declaration line",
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
            !networkFiles.contains { file.hasSuffix($0) } && urlSession.test(code)
        },
        // A Mac app has no terminal: output goes to main.log through DiagnosticLog or RuntimeLogging.
        // The developer tools do write to one.
        rule(
            "console-output", .strict, "print / debugPrint / fputs / NSLog (use DiagnosticLog)",
            needles: ["rint(", "fputs(", "NSLog("]
        ) { code, file in
            !file.hasPrefix("apps/native/Tools/") && consoleOutput.test(code)
        },
        // Localization keys (ADR-274): catalog lookups go through the generated key type. The app
        // target (VisionNative/) is not checked.
        rule(
            "raw-string-key", .strict, #"t("raw key") instead of the generated NativeTextKey"#, needles: ["t("]
        ) { code, file in
            !file.hasPrefix("apps/native/VisionNative/") && rawKey.test(code)
        },
    ]
}()

public let lintRuleIds: [String] = lintRules.map(\.id)
/// The rules that need the whole tree; `NativeLint.scanSource` never reports them.
public let treeRuleIds: Set<String> = [deadDeclarationRule, testOnlyRule, unusedAllowRule, sqlDecimalRule]

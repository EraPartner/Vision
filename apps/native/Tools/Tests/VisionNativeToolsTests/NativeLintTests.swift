import Foundation
import Testing

@testable import VisionNativeTools

let ui = "apps/native/Sources/VisionNativeUI/Sample.swift"
let tests = "apps/native/Tests/VisionBackendTests/A.swift"

/// The rules with these two as ratchets, for the tests of the baseline.
private let ratchets: [LintRule] = lintRules.map { rule in
    guard ["string-literal-compare", "switch-default"].contains(rule.id) else { return rule }
    return LintRule(
        id: rule.id, kind: .ratchet, description: rule.description, scope: rule.scope, needles: rule.needles,
        matches: rule.matches)
}

private func rulesFor(_ source: String, _ file: String = ui) -> [String] {
    NativeLint.scanSource(source, file: file).map(\.rule)
}

struct Positive: Sendable, CustomTestStringConvertible {
    let rule: String
    let source: String
    var file = ui
    var testDescription: String { rule }
}

let positives: [Positive] = [
    Positive(rule: "force-cast", source: "let a = b as! Foo"),
    Positive(rule: "force-try", source: "let a = try! load()"),
    Positive(rule: "fatal-error", source: #"fatalError("no")"#),
    Positive(rule: "unchecked-sendable", source: "final class A: @unchecked Sendable {}"),
    Positive(rule: "nonisolated-unsafe", source: "nonisolated(unsafe) static var x = 1"),
    Positive(rule: "any-hashable", source: "let k: Set<AnyHashable> = []"),
    Positive(rule: "string-any-dict", source: "let d: [String: Any] = [:]"),
    Positive(rule: "explicit-any", source: "var token: Any?"),
    Positive(rule: "implicit-unwrap", source: "var view: NSView!"),
    Positive(rule: "force-unwrap", source: "let a = values[key]!"),
    Positive(
        rule: "double-money", source: "let total: Double = 1",
        file: "apps/native/Sources/VisionNativeCore/Screens/MoneyThing.swift"),
    Positive(rule: "raw-id", source: "let accountId: Int"),
    Positive(rule: "raw-currency", source: "func f(defaultCurrency: String) {}"),
    Positive(rule: "string-literal-compare", source: #"if kind == "income" {}"#),
    Positive(rule: "any-view", source: #"let v = AnyView(Text("x"))"#),
    Positive(rule: "unsafe-bitcast", source: "let x = unsafeBitCast(y, to: Z.self)"),
    Positive(rule: "unsafe-downcast", source: "let x = unsafeDowncast(y)"),
    Positive(rule: "unsafe-pointer", source: "let p: UnsafeMutablePointer<CChar>"),
    Positive(rule: "assuming-memory-bound", source: "raw.assumingMemoryBound(to: UInt8.self)"),
    Positive(rule: "bind-memory", source: "raw.bindMemory(to: UInt8.self)"),
    Positive(rule: "with-unsafe-bytes", source: "data.withUnsafeBytes { $0 }"),
    Positive(rule: "preconcurrency", source: "@preconcurrency import Foundation"),
    Positive(rule: "javascript-engine", source: "import JavaScriptCore"),
    Positive(rule: "assume-isolated", source: "MainActor.assumeIsolated { body() }"),
    Positive(rule: "fire-and-forget-task", source: "Task { await run() }"),
    Positive(rule: "switch-default", source: "switch value { default: break }"),
    Positive(rule: "public-sendable", source: "public struct Model {"),
    Positive(rule: "raw-lock", source: "private let lock = NSLock()"),
    Positive(rule: "discarded-error", source: "_ = try? await database.run(prune)"),
    Positive(rule: "hidden-read-failure", source: "let row = try? session.row(sql)"),
    Positive(rule: "system-calendar", source: "let year = Calendar.current.component(.year, from: now)"),
    Positive(rule: "disabled-test", source: #"@Test(.disabled("flaky")) func a() {}"#, file: tests),
    Positive(rule: "test-sleep", source: "try await Task.sleep(for: .seconds(1))", file: tests),
    Positive(rule: "request-client-test", source: "let client = APIClient(transport: fake)", file: tests),
    Positive(rule: "empty-layout-check", source: "#expect(host.fittingSize.height > 0)", file: tests),
    Positive(rule: "raw-url-session", source: "let answer = try await URLSession.shared.data(from: url)"),
    Positive(rule: "console-output", source: #"print("done")"#),
    Positive(rule: "raw-string-key", source: #"Text(strings.t("common.close"))"#),
]

@Test func everyRuleHasAPositiveCase() {
    // The rules over the whole tree have their own tests below.
    #expect(positives.map(\.rule).sorted() == lintRuleIds.filter { !treeRuleIds.contains($0) }.sorted())
}

@Test(arguments: positives)
func ruleFiresAndLintAllowSuppressesIt(_ positive: Positive) {
    let rule = positive.rule
    let source = positive.source
    let file = positive.file
    #expect(rulesFor(source, file).contains(rule), "\(rule) should fire")
    #expect(!rulesFor("\(source) // lint:allow \(rule) because tested", file).contains(rule), "trailing allow")
    #expect(!rulesFor("// lint:allow \(rule) because tested\n\(source)", file).contains(rule), "allow on previous line")
    #expect(
        rulesFor("\(source) // lint:allow other-rule because tested", file).contains(rule),
        "other rule does not suppress")
    #expect(rulesFor("\(source) // lint:allow \(rule)", file).contains(rule), "reason is required")
    #expect(!rulesFor("\(source) /* lint:allow \(rule) because tested */", file).contains(rule), "block comment allow")
    #expect(rulesFor("\(source) /* lint:allow \(rule) */", file).contains(rule), "a closing */ is not a reason")
}

@Test func aComparedWordIsCountedAndACharacterIsNot() {
    for source in [
        #"switch k { case "ab": break; default: break }"#, #"switch k { case "a", "bc": break; default: break }"#,
        #"if a == "x" || b == "yes" {}"#, #"if kind == "" {}"#, #"if text == "\u{20}a" {}"#,
    ] {
        #expect(rulesFor(source) == ["string-literal-compare"], "\(source)")
    }
    for source in [
        #"switch k { case "a": break; default: break }"#, #"if character == "/" {}"#, #"if character == "\n" {}"#,
        #"if character == "\r\n" {}"#, #"if character == "\u{FEFF}" {}"#, #"if a == "x" { log("done") }"#,
        #"case income = "INCOME""#,
    ] {
        #expect(rulesFor(source) == [], "\(source)")
    }
}

@Test func onlyADefaultOverAnEnumIsCounted() {
    for source in [
        "switch kind {\ncase .income: a()\ndefault: b()\n}", "switch (a, b) {\ncase (.x, .y): a()\ndefault: b()\n}",
        "switch value {\ncase let .text(value): a(value)\ndefault: b()\n}",
        "switch code {\ncase 1:\n    switch kind {\n    case .income: a()\n    default: b()\n    }\ndefault: c()\n}",
    ] {
        #expect(rulesFor(source) == ["switch-default"], "\(source)")
    }
    for source in [
        "switch count {\ncase 0: a()\ndefault: b()\n}", "switch word {\ncase \"a\": a()\ndefault: b()\n}",
        "switch value {\ncase let value as Int: a(value)\ndefault: b()\n}",
        "switch code {\ncase 200..<300: a()\ncase .max: b()\ndefault: c()\n}",
        "switch code {\ncase notFound,\n    gone: a()\ndefault: b()\n}",
    ] {
        #expect(rulesFor(source) == [], "\(source)")
    }
}

@Test func noFalsePositivesForCommentsStringsOperatorsAndTheAPILayer() {
    let clean = [
        "// as! try! fatalError( @unchecked Sendable AnyHashable",
        "/* nested /* x! */ y as! Z */",
        #"let s = "as! try! x! [String: Any] == \"a\"""#,
        "let t = \"\"\"\n  value! as! Any\n  == \"x\"\n  \"\"\"",
        ##"let u = #"raw x! Any"#"##,
        #"let v = "a \(count!) b""#,
        "if a != b, !c, x != nil {}",
        "let f = !flag",
        "if !(a && b) {}",
        "let opt: Foo? = nil",
        "let ok = a == b",
        "func any(_ x: any Sendable) {}",
        "let flag = lhs != rhs && !other",
        "let fatalErrors = 1",
        "let accountIds: [Int] = []",
        "let accountId: AccountID",
        "let n: Double = 1",
        "binding(id, path, default: x)",
        "switch e { @unknown default: break }",
        "public struct Model: Sendable {",
        "let fetcher: URLSessionProviderFetcher",
        "let mark = fingerprint(root) + document.print(to: page)",
    ].joined(separator: "\n")
    #expect(NativeLint.scanSource(clean, file: ui) == [])
    let api = "apps/native/Sources/VisionNativeCore/API/Model.swift"
    #expect(NativeLint.scanSource("let accountId: Int\nlet currency: String", file: api) == [])
    let parity = "apps/native/Sources/VisionBackend/Tax/TaxAmounts.swift"
    #expect(NativeLint.scanSource("let n: Double = 1", file: parity) == [])
    #expect(NativeLint.scanSource("MainActor.assumeIsolated { }\nURLSession.shared.reset { }", file: tests) == [])
    let gated = "apps/native/Sources/VisionBackend/HTTP/ProviderFetcher.swift"
    #expect(NativeLint.scanSource("let session = URLSession(configuration: .ephemeral)", file: gated) == [])
}

@Test func aTaskThatNobodyKeepsIsCounted() {
    for source in [
        "Task { await a() }", "Task(priority: .utility) { await a() }", "Task<Void, Never> { await a() }",
        "Task.detached { await a() }", "_ = Task { await a() }", "Button(title) { Task { await a() } }",
    ] {
        #expect(rulesFor(source) == ["fire-and-forget-task"], "\(source)")
    }
    for source in [
        "func a() -> Task<Void, Never> {", "var a: Task<Void, Never> {", "Task.isCancelled", "taskGroup { }",
        "load = Task { await a() }", "return Task.detached(priority: .low) { a() }", "await Task { a() }.value",
        "tasks.append(Task { await a() })", "EventTask.start { await a() }",
    ] {
        #expect(rulesFor(source) == [], "\(source)")
    }
}

@Test func onlyAFailureThatNobodySeesIsDiscarded() {
    for source in [
        "try? save()", "_ = try? await run()", "if fire { try? clear() }", "Task { try? await load() }",
        "EventTask.start { try? await load() }",
        "do { try a() } catch {}", "defer { try? stop() }",
    ] {
        #expect(rulesFor(source).contains("discarded-error"), "\(source)")
    }
    for source in [
        "let a = try? parse()", "guard let a = try? parse() else { return }", "rows.compactMap { try? parse($0) }",
        "if let a = rows.first.flatMap({ try? $0.text() }) {",
        "try? handle.close()", "try? FileManager.default.removeItem(at: url)", "try? await Task.sleep(for: pause)",
        "} catch { log(error) }",
    ] {
        #expect(!rulesFor(source).contains("discarded-error"), "\(source)")
    }
}

@Test func onlyAReadHidesAReadFailure() {
    for source in [
        "let rows = (try? await deps.database.run(read)) ?? 0", "accounts = (try? await service.accounts()) ?? []",
    ] {
        #expect(rulesFor(source).contains("hidden-read-failure"), "\(source)")
    }
    for source in [
        "let day = try? session.time.parseInstant(text)", "let row = try session.row(sql)",
        "let answer = try? await fetcher.get(url)", "let rows = try await database.run(read) ?? []",
    ] {
        #expect(!rulesFor(source).contains("hidden-read-failure"), "\(source)")
    }
}

@Test func calendarDaysNeverUseTheSystemCalendar() {
    for source in ["PlannedDay(ymd: day, calendar: .current)", "init(calendar: Calendar = .current)"] {
        #expect(rulesFor(source) == ["system-calendar"], "\(source)")
    }
    #expect(rulesFor("let zone: TimeZone = .current; let calendar = PlannedDates.local") == [])
}

@Test func appRulesSkipTestsAndTestRulesSkipTheApp() {
    #expect(rulesFor("let a = values[key]!", tests) == [])
    #expect(rulesFor("Button(title) { }.disabled(isBusy)", tests) == [], "a SwiftUI modifier")
    #expect(rulesFor("try await Task.sleep(for: .seconds(1))") == [])
}

@Test func forceUnwrapRuleSeesPostfixBangsOnly() {
    let hits = NativeLint.scanSource("a!.b\nc[0]!\nf()!\nx! == y\nx != y\nlet z: Foo! = nil", file: ui)
    #expect(
        hits.map { "\($0.line):\($0.rule)" }
            == ["1:force-unwrap", "2:force-unwrap", "3:force-unwrap", "4:force-unwrap", "6:implicit-unwrap"])
}

@Test func lineNumbersSurviveMultiLineStringsAndBlockComments() {
    let hits = NativeLint.scanSource("let a = \"\"\"\nx\ny\n\"\"\"\n/* c\n c */\nlet b = try! f()", file: ui)
    #expect(hits.map { "\($0.line):\($0.rule)" } == ["7:force-try"])
    #expect(hits.first?.text == "let b = try! f()")
}

/// `os.tmpdir()`: TMPDIR when set (sandboxed runners point it at a writable directory).
private func temporaryRoot() -> URL {
    let path = ProcessInfo.processInfo.environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? NSTemporaryDirectory()
    return URL(fileURLWithPath: path, isDirectory: true)
}

private func temporaryDirectory(_ prefix: String) throws -> String {
    let url = temporaryRoot().appendingPathComponent("\(prefix)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

private func write(_ text: String, to path: String) throws {
    try FileManager.default.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
}

@Test func aSeededTempFileFailsTheTreeCheckAndGeneratedFilesAreLinted() throws {
    let root = try temporaryDirectory("native-lint")
    defer { try? FileManager.default.removeItem(atPath: root) }
    let sources = (root as NSString).appendingPathComponent("Sources")
    try write("let a = try! f()\n", to: "\(sources)/Generated/G.swift")
    try write("let a = try! f()\nlet b = x as! Y\n", to: "\(sources)/Bad.swift")
    try write("let a = try! f() // lint:allow force-try ok\n", to: "\(sources)/Ok.swift")
    try write("let a = try! f()\n", to: "\(sources)/NotSwift.txt")
    let hits = try NativeLint.scanTree(root: sources, relativeTo: root)
    #expect(
        hits.map { "\($0.file):\($0.line):\($0.rule)" } == [
            "Sources/Bad.swift:1:force-try", "Sources/Bad.swift:2:force-cast", "Sources/Generated/G.swift:1:force-try",
        ])
    let failures = NativeLint.evaluate(hits, baseline: [:])
    #expect(failures.count == 3)
    #expect(failures.first?.hasPrefix("Sources/Bad.swift:1: [force-try]") == true)
    #expect(failures.first?.hasSuffix(#"fix it or add "// lint:allow force-try <reason>""#) == true)
}

@Test func ratchetFailsOnIncreasesPrintsFileLineAndOnlyEverLowers() throws {
    let rule = "string-literal-compare"
    let file = "apps/native/Sources/VisionNativeUI/A.swift"
    let other = "apps/native/Sources/VisionNativeUI/B.swift"
    let baseline = try NativeLint.parseBaseline("\(rule)\t\(file)\t1\n\(rule)\t\(other)\t2\n")
    func hit(_ file: String, _ line: Int) -> NativeLint.Hit {
        NativeLint.Hit(rule: rule, file: file, line: line, text: #"x == "a""#)
    }
    // Same total, moved between files: allowed.
    #expect(NativeLint.evaluate([hit(file, 1), hit(file, 2), hit(other, 1)], baseline: baseline, rules: ratchets) == [])
    // Total rises: fails and names the file that grew.
    let failures = NativeLint.evaluate([hit(file, 1), hit(file, 2), hit(other, 1), hit(other, 2)], baseline: baseline, rules: ratchets)
    #expect(failures.first == #"[string-literal-compare] == "literal" and case "literal": 4 hits, baseline 3 (+1)"#)
    #expect(failures.contains { $0.hasPrefix("\(file):2:") })
    // Within the total, update takes the current per-file counts, so a hit that moved to a
    // renamed file keeps its budget and the lowered baseline still passes.
    let renamed = "apps/native/Sources/VisionNativeUI/Renamed.swift"
    let moved = [hit(file, 1), hit(renamed, 1)]
    let lowered = NativeLint.lowerBaseline(baseline, current: NativeLint.countHits(moved))
    #expect(lowered[rule]?[file] == 1)
    #expect(lowered[rule]?[renamed] == 1)
    #expect(lowered[rule]?[other] == nil)
    #expect(NativeLint.ruleTotal(lowered, rule) == 2)
    #expect(NativeLint.evaluate(moved, baseline: lowered, rules: ratchets) == [])
    #expect(NativeLint.formatBaseline(lowered, rules: ratchets).contains("\(rule)\t\(renamed)\t1"))
    // Over the total, update only lowers per-file counts and never adds entries.
    let over = NativeLint.lowerBaseline(
        baseline, current: NativeLint.countHits([hit(file, 1), hit(renamed, 1), hit(renamed, 2), hit(renamed, 3)]))
    #expect(over[rule]?[file] == 1)
    #expect(over[rule]?.count == 1)
}

@Test func baselineParsesFormatsAndRejectsMalformedLines() throws {
    let text = """
        # comment

        switch-default\tapps/native/Sources/b.swift\t2
        switch-default\tapps/native/Sources/A.swift\t1
        string-literal-compare\tapps/native/Sources/z.swift\t3
        """
    let counts = try NativeLint.parseBaseline(text)
    let formatted = NativeLint.formatBaseline(counts, rules: ratchets).split(separator: "\n").filter { !$0.hasPrefix("#") }
    // Rules in rule order; files in localeCompare order (case-insensitive first).
    #expect(
        formatted == [
            "string-literal-compare\tapps/native/Sources/z.swift\t3",
            "switch-default\tapps/native/Sources/A.swift\t1",
            "switch-default\tapps/native/Sources/b.swift\t2",
        ])
    #expect(throws: ToolError.self) { try NativeLint.parseBaseline("switch-default apps/native/x.swift 1") }
    #expect(throws: ToolError.self) { try NativeLint.parseBaseline("switch-default\tx.swift\tmany") }
}

@Test func duplicateBasenamesFailOnlyWithinOneTarget() throws {
    let root = try temporaryDirectory("native-lint-dup")
    defer { try? FileManager.default.removeItem(atPath: root) }
    for file in [
        "Sources/VisionBackend/Areas/CashflowForecastRoutes.swift",
        "Sources/VisionBackend/Forecast/CashflowForecastRoutes.swift",
        "Sources/VisionBackend/Areas/Accounts.swift",
        "Sources/VisionNativeCore/Accounts.swift",
    ] {
        try write("", to: (root as NSString).appendingPathComponent(file))
    }
    let failures = NativeLint.duplicateBasenames(
        roots: [(root as NSString).appendingPathComponent("Sources")], relativeTo: root)
    #expect(
        failures == [
            "[duplicate-basename] CashflowForecastRoutes.swift is used 2 times in target VisionBackend: "
                + "Sources/VisionBackend/Areas/CashflowForecastRoutes.swift, "
                + "Sources/VisionBackend/Forecast/CashflowForecastRoutes.swift"
        ])
}

@Test func updateBaselineLowersTheFileAndInitBaselineWritesCurrentCounts() throws {
    let repo = try temporaryDirectory("native-lint-repo")
    defer { try? FileManager.default.removeItem(atPath: repo) }
    try write("CREATE TABLE t (amount DECIMAL_TEXT);", to: "\(repo)/db/migrations/0001_t.sql")
    try write("if a == \"xs\" {}\n", to: "\(repo)/apps/native/Sources/VisionNativeUI/A.swift")
    let baselinePath = "\(repo)/apps/native/lint-baseline.txt"
    let file = "apps/native/Sources/VisionNativeUI/A.swift"
    try write("string-literal-compare\t\(file)\t3\n", to: baselinePath)

    let checked = try NativeLint.run(repo: repo, arguments: [], rules: ratchets)
    #expect(checked.failures == [])
    #expect(checked.summary.first == "string-literal-compare: 1 (baseline 3)")

    _ = try NativeLint.run(repo: repo, arguments: ["--update-baseline"], rules: ratchets)
    #expect(try String(contentsOfFile: baselinePath, encoding: .utf8).hasSuffix("string-literal-compare\t\(file)\t1\n"))

    try write("if a == \"xs\" {}\nif b == \"ys\" {}\n", to: "\(repo)/apps/native/Sources/VisionNativeUI/A.swift")
    #expect(try NativeLint.run(repo: repo, arguments: [], rules: ratchets).failures.count == 3)
    _ = try NativeLint.run(repo: repo, arguments: ["--init-baseline"], rules: ratchets)
    #expect(try NativeLint.run(repo: repo, arguments: [], rules: ratchets).failures == [])
}

@Test func deadDeclarationsAndUnusedAllowsAreFoundOverTheWholeTree() throws {
    let repo = try temporaryDirectory("native-lint-dead")
    defer { try? FileManager.default.removeItem(atPath: repo) }
    try write("CREATE TABLE t (amount DECIMAL_TEXT);", to: "\(repo)/db/migrations/0001_t.sql")
    try write("", to: "\(repo)/apps/native/lint-baseline.txt")
    try write(
        """
        struct Used {
            let shown = 1
            let interpolated = 2
            let testedOnly = 3
            // mentioned: a comment is not a use
            func mentioned() {}
            // lint:allow dead-declaration a hook for the debugger
            func excused() {}
            override func inherited() {}
            func windowDidMove() {}
        }
        // lint:allow force-try fixed long ago
        let copy = Used().shown
        """, to: "\(repo)/apps/native/Sources/VisionNativeUI/A.swift")
    try write(
        #"let text = "\(copy) \(a.interpolated)""#, to: "\(repo)/apps/native/VisionNative/B.swift")
    try write("#expect(a.testedOnly == 3); func unusedHelper() {}", to: "\(repo)/apps/native/Tests/CoreTests/C.swift")
    let hits = try NativeLint.run(repo: repo, arguments: []).hits
    #expect(
        hits.map { "\($0.rule) \($0.line) \($0.text)" } == [
            "test-only-declaration 4 testedOnly", "dead-declaration 6 mentioned", "dead-declaration 1 text", "unused-allow 12 lint:allow force-try",
        ])
}

@Test func aSwitchedOffSafetySettingFails() {
    let settings = """
        let safetySettings: [SwiftSetting] = [
            .unsafeFlags(["-warnings-as-errors"]), .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("ExistentialAny"), .enableUpcomingFeature("InferIsolatedConformances"),
            .enableUpcomingFeature("InternalImportsByDefault"),
        ]

        """
    let covered = "    .target(name: \"A\", swiftSettings: [other] + safetySettings),\n"
    #expect(RepositoryChecks.manifestFailures(settings + covered, path: "P") == [])
    #expect(
        RepositoryChecks.manifestFailures(settings + covered + "    .testTarget(name: \"B\"),\n", path: "P")
            == ["[safety-settings] P: 1 of 2 targets lack safetySettings"])
    #expect(
        RepositoryChecks.manifestFailures(
            settings.replacingOccurrences(of: "-warnings-as-errors", with: "") + covered, path: "P")
            == ["[safety-settings] P no longer has -warnings-as-errors"])
    #expect(RepositoryChecks.projectFailures("").count == 6)
}

@Test func anADRNumberIsUsedOnce() {
    #expect(RepositoryChecks.duplicateDecisions(["286-a.md", "287-b.md", "index.md", "template.md"]) == [])
    #expect(
        RepositoryChecks.duplicateDecisions(["286-b.md", "286-a.md"])
            == ["[duplicate-adr] docs/adr has number 286 twice: 286-a.md, 286-b.md"])
}

@Test func theTestsMayNotOutgrowTheApp() {
    func failures(tests: Int) -> [String] {
        RepositoryChecks.testShareFailures([
            ("apps/native/Sources/VisionBackend/A.swift", 1_000),
            ("apps/native/Sources/VisionBackend/A.generated.swift", 9_000),
            ("apps/native/Tests/VisionBackendTests/A.swift", tests),
        ])
    }
    let limit = RepositoryChecks.testLinesPer100AppLines * 10
    #expect(failures(tests: limit) == [])
    #expect(failures(tests: limit + 1).count == 1)
}

/// The repository this test file lives in.
private func repositoryRoot() throws -> String {
    try RepoRoot.resolve(arguments: [], currentDirectory: (#filePath as NSString).deletingLastPathComponent)
}

@Test func swiftSourcesHaveNoUnannotatedViolationsAndStayWithinTheBaseline() throws {
    let started = Date()
    let report = try NativeLint.run(repo: try repositoryRoot(), arguments: [])
    let elapsed = Date().timeIntervalSince(started)
    #expect(report.failures == [])
    // The budget guards against quadratic regressions, not runner variance.
    #expect(elapsed < 10, "lint took \(Int(elapsed * 1000)) ms")
}

import Dispatch
import Foundation
import Synchronization

/// Ban-list lint for the Swift in apps/native/Sources, generated files included (Swift owns
/// them now). It runs in the pre-commit hook when Swift sources are staged:
///
///     swift run --package-path apps/native/Tools vision-native-lint
///         check against the baseline
///     swift run --package-path apps/native/Tools vision-native-lint --update-baseline
///         lower the baseline to current counts; no rule total rises (renamed files keep their hits)
///
/// Strict rules have no baseline: every hit needs `// lint:allow <rule> <reason>` on the same
/// line or on the comment line directly above. Ratchet rules count hits per file in
/// apps/native/lint-baseline.txt; the total per rule may only go down. Annotated hits are not
/// counted for either kind.
///
/// It also fails when two .swift files in one Sources or Tests target share a basename, which
/// Xcode rejects with an error the CI build log does not show next to the module errors.
public enum NativeLint {
    public static let sourcesDirectory = "apps/native/Sources"
    public static let baselineFile = "apps/native/lint-baseline.txt"
    static let targetRoots = ["apps/native/Sources", "apps/native/Tests"]

    public struct Hit: Equatable, Sendable {
        public let rule: String
        public let file: String
        public let line: Int
        public let text: String
        public init(rule: String, file: String, line: Int, text: String) {
            self.rule = rule
            self.file = file
            self.line = line
            self.text = text
        }
    }

    /// rule -> file -> count
    public typealias Counts = [String: [String: Int]]

    // MARK: Scanning

    private static let allow = Pattern(#"lint:allow\s+([a-z-]+)\s+(\S.*)$"#)
    private static let closingComment = Pattern(#"\*/\s*$"#)

    /// True when the comment text carries a `lint:allow` for `rule` with a reason.
    private static func allows(_ comment: [UInt8], _ rule: String) -> Bool {
        guard !comment.isEmpty else { return false }
        let text = String(decoding: comment, as: UTF8.self)
        let ns = text as NSString
        guard let match = allow.regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
            ns.substring(with: match.range(at: 1)) == rule
        else { return false }
        let reason = closingComment.replace(ns.substring(with: match.range(at: 2)), with: "")
        return !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True when the line or a comment-only line directly above carries a valid lint:allow.
    private static func allowed(_ lexed: LexedSource, _ index: Int, _ rule: String) -> Bool {
        if allows(lexed.comments[index], rule) { return true }
        let previous = index - 1
        return previous >= 0 && isBlank(lexed.code[previous]) && allows(lexed.comments[previous], rule)
    }

    private static func isBlank(_ line: [UInt8]) -> Bool {
        line.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D || $0 == 0x0B || $0 == 0x0C }
    }

    public static func scanSource(_ source: String, file: String) -> [Hit] {
        scanSource(Array(source.utf8), file: file)
    }

    public static func scanSource(_ source: [UInt8], file: String) -> [Hit] {
        let lexed = SwiftLexer.lex(source)
        var rawLines: [Substring]?
        var hits: [Hit] = []
        for (index, line) in lexed.code.enumerated() where !isBlank(line) {
            var code: String?
            for rule in lintRules where rule.mayMatch(line) {
                let text = code ?? String(decoding: line, as: UTF8.self)
                code = text
                guard rule.matches(text, file), !allowed(lexed, index, rule.id) else { continue }
                if rawLines == nil {
                    rawLines = String(decoding: source, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
                }
                let raw = rawLines.flatMap { index < $0.count ? String($0[index]) : nil } ?? ""
                hits.append(Hit(
                    rule: rule.id, file: file, line: index + 1,
                    text: raw.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return hits
    }

    /// Every .swift file below `directory` (symbolic links are not followed into), sorted.
    static func swiftFiles(below directory: String) -> [String] {
        var out: [String] = []
        func walk(_ directory: String) {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
            for name in entries {
                let full = (directory as NSString).appendingPathComponent(name)
                if isDirectory(full) {
                    walk(full)
                } else if name.hasSuffix(".swift") {
                    out.append(full)
                }
            }
        }
        walk(directory)
        return out.sorted()
    }

    private static func isDirectory(_ path: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return false }
        return (attributes[.type] as? FileAttributeType) == .typeDirectory
    }

    static func relative(_ path: String, to root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// Hits of every .swift file below `root`, with paths relative to `relativeTo`.
    public static func scanTree(root: String, relativeTo: String) throws -> [Hit] {
        let files = swiftFiles(below: root)
        // One result slot per file, filled in parallel and joined in file order.
        let results = Mutex<[Result<[Hit], ToolError>?]>(Array(repeating: nil, count: files.count))
        DispatchQueue.concurrentPerform(iterations: files.count) { index in
            let full = files[index]
            let result: Result<[Hit], ToolError>
            if let data = FileManager.default.contents(atPath: full) {
                result = .success(scanSource([UInt8](data), file: relative(full, to: relativeTo)))
            } else {
                result = .failure(ToolError("cannot read \(full)"))
            }
            results.withLock { $0[index] = result }
        }
        return try results.withLock { slots in try slots.flatMap { try $0?.get() ?? [] } }
    }

    // MARK: Baseline

    public static func countHits(_ hits: [Hit]) -> Counts {
        var counts: Counts = [:]
        for hit in hits { counts[hit.rule, default: [:]][hit.file, default: 0] += 1 }
        return counts
    }

    public static func ruleTotal(_ counts: Counts, _ rule: String) -> Int {
        counts[rule]?.values.reduce(0, +) ?? 0
    }

    public static func parseBaseline(_ text: String) throws -> Counts {
        var counts: Counts = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3, let count = Int(fields[2]), fields[2].allSatisfy(\.isASCII),
                fields[2].allSatisfy(\.isNumber),
                !fields[0].isEmpty, !fields[1].isEmpty,
                !fields[0].contains(where: \.isWhitespace), !fields[1].contains(where: \.isWhitespace)
            else { throw ToolError("Malformed baseline line: \(raw)") }
            counts[String(fields[0]), default: [:]][String(fields[1])] = count
        }
        return counts
    }

    /// The order JavaScript's `localeCompare` gives the baseline's file paths.
    static func localeOrder(_ a: String, _ b: String) -> Bool {
        a.compare(b, locale: Locale(identifier: "en")) == .orderedAscending
    }

    public static func formatBaseline(_ counts: Counts) -> String {
        var lines = [
            "# Ratchet baseline for vision-native-lint (apps/native/Tools): rule<TAB>file<TAB>count.",
            "# Counts may only go down. Lower them with: swift run --package-path apps/native/Tools vision-native-lint --update-baseline",
        ]
        for rule in lintRules where rule.kind == .ratchet {
            let files = (counts[rule.id] ?? [:]).sorted { localeOrder($0.key, $1.key) }
            for (file, n) in files where n > 0 { lines.append("\(rule.id)\t\(file)\t\(n)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Human readable failures: strict hits, and ratchet rules whose total rose.
    public static func evaluate(_ hits: [Hit], baseline: Counts) -> [String] {
        var failures: [String] = []
        let kinds = Dictionary(uniqueKeysWithValues: lintRules.map { ($0.id, $0.kind) })
        for hit in hits where kinds[hit.rule] == .strict {
            failures.append(
                "\(hit.file):\(hit.line): [\(hit.rule)] \(hit.text)\n    fix it or add \"// lint:allow \(hit.rule) <reason>\"")
        }
        let current = countHits(hits)
        for rule in lintRules where rule.kind == .ratchet {
            let now = ruleTotal(current, rule.id)
            let was = ruleTotal(baseline, rule.id)
            if now <= was { continue }
            failures.append("[\(rule.id)] \(rule.description): \(now) hits, baseline \(was) (+\(now - was))")
            let grown = Set((current[rule.id] ?? [:]).filter { $0.value > (baseline[rule.id]?[$0.key] ?? 0) }.keys)
            for hit in hits where hit.rule == rule.id && grown.contains(hit.file) {
                failures.append("\(hit.file):\(hit.line): [\(rule.id)] \(hit.text)")
            }
        }
        return failures
    }

    /// Lowers the baseline to the current counts; a rule total never rises. A rule within its total
    /// takes the exact current per-file counts, so hits that moved to a renamed or split file keep
    /// their budget. A rule over its total only has its per-file counts lowered, never raised.
    public static func lowerBaseline(_ baseline: Counts, current: Counts) -> Counts {
        var next: Counts = [:]
        for (rule, files) in baseline {
            let now = current[rule] ?? [:]
            if ruleTotal(current, rule) <= ruleTotal(baseline, rule) {
                next[rule] = now.filter { $0.value > 0 }
                continue
            }
            var out: [String: Int] = [:]
            for (file, n) in files {
                let kept = min(n, now[file] ?? 0)
                if kept > 0 { out[file] = kept }
            }
            next[rule] = out
        }
        return next
    }

    // MARK: Targets

    /// Xcode refuses a target with two sources of the same basename ("filename used twice"), and
    /// the build log then shows only follow-on module errors. Each directory below a root is one
    /// target; generated files are included because they compile too.
    public static func duplicateBasenames(roots: [String], relativeTo: String) -> [String] {
        var failures: [String] = []
        for root in roots {
            guard let targets = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
            for target in targets.sorted() {
                let directory = (root as NSString).appendingPathComponent(target)
                guard isDirectory(directory) else { continue }
                var byName: [String: [String]] = [:]
                for file in swiftFiles(below: directory) {
                    byName[(file as NSString).lastPathComponent, default: []].append(file)
                }
                for (name, files) in byName.sorted(by: { localeOrder($0.key, $1.key) }) where files.count >= 2 {
                    let listed = files.map { relative($0, to: relativeTo) }.sorted().joined(separator: ", ")
                    failures.append(
                        "[duplicate-basename] \(name) is used \(files.count) times in target \(target): \(listed)")
                }
            }
        }
        return failures
    }

    // MARK: Command line

    public struct Report: Sendable {
        public let failures: [String]
        public let hits: [Hit]
        /// One line per ratchet rule: `rule: current (baseline n)`.
        public let summary: [String]
    }

    /// Writes through a sibling temporary file and a rename, so a failed write keeps the old file.
    private static func writeFile(_ path: String, _ text: String) throws {
        let temporary = "\(path).tmp-\(ProcessInfo.processInfo.processIdentifier)"
        try Data(text.utf8).write(to: URL(fileURLWithPath: temporary))
        guard rename(temporary, path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(atPath: temporary)
            throw ToolError("cannot replace \(path): \(reason)")
        }
    }

    private static func path(_ repo: String, _ relative: String) -> String {
        (repo as NSString).appendingPathComponent(relative)
    }

    /// Lints the repository at `repo`. `--update-baseline` lowers the baseline first;
    /// `--init-baseline` writes the current counts as the baseline (for a deliberate re-scope).
    public static func run(repo: String, arguments: [String]) throws -> Report {
        let hits = try scanTree(root: path(repo, sourcesDirectory), relativeTo: repo)
        let baselinePath = path(repo, baselineFile)
        let current = countHits(hits)
        if arguments.contains("--init-baseline") {
            try writeFile(baselinePath, formatBaseline(current))
        }
        guard let data = FileManager.default.contents(atPath: baselinePath) else {
            throw ToolError("cannot read \(baselinePath)")
        }
        var baseline = try parseBaseline(String(decoding: data, as: UTF8.self))
        if arguments.contains("--update-baseline") {
            let text = formatBaseline(lowerBaseline(baseline, current: current))
            try writeFile(baselinePath, text)
            baseline = try parseBaseline(text)
        }
        let failures =
            duplicateBasenames(roots: targetRoots.map { path(repo, $0) }, relativeTo: repo)
            + evaluate(hits, baseline: baseline)
        let summary = lintRules.filter { $0.kind == .ratchet }.map {
            "\($0.id): \(ruleTotal(current, $0.id)) (baseline \(ruleTotal(baseline, $0.id)))"
        }
        return Report(failures: failures, hits: hits, summary: summary)
    }
}

import Foundation

/// The checks that guard the other guards: a switch that is turned off, or an ADR number that two
/// branches took, breaks no build and no line rule.
public enum RepositoryChecks: Sendable {
    static let packageManifests = ["apps/native/Package.swift", "apps/native/Tools/Package.swift"]
    static let projectFile = "apps/native/project.yml"
    static let decisions = "docs/adr"

    private static let features = [
        "MemberImportVisibility", "ExistentialAny", "InferIsolatedConformances", "InternalImportsByDefault",
    ]
    private static let target = Pattern(#"(?m)^\s*\.(?:target|testTarget|executableTarget)\("#)
    private static let targetSettings = Pattern(#"swiftSettings:[^\n]*\bsafetySettings\b"#)

    static func failures(repo: String) -> [String] {
        func text(_ path: String) -> String? {
            FileManager.default.contents(atPath: "\(repo)/\(path)").map { String(decoding: $0, as: UTF8.self) }
        }
        var failures: [String] = []
        for path in packageManifests {
            if let manifest = text(path) { failures += manifestFailures(manifest, path: path) }
        }
        if let project = text(projectFile) { failures += projectFailures(project) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "\(repo)/\(decisions)")) ?? []
        return failures + duplicateDecisions(names)
    }

    /// ADR-274: every target treats warnings as errors and has the upcoming language features on.
    public static func manifestFailures(_ manifest: String, path: String) -> [String] {
        let required = ["-warnings-as-errors"] + features.map { "enableUpcomingFeature(\"\($0)\")" }
        var failures = required.filter { !manifest.contains($0) }
            .map { "[safety-settings] \(path) no longer has \($0)" }
        let targets = target.offsets(manifest).count
        let covered = targetSettings.offsets(manifest).count
        if covered < targets {
            failures.append("[safety-settings] \(path): \(targets - covered) of \(targets) targets lack safetySettings")
        }
        return failures
    }

    /// The same settings for the app target, which Xcode builds without the manifest.
    public static func projectFailures(_ project: String) -> [String] {
        let required = ["SWIFT_STRICT_CONCURRENCY: complete", "SWIFT_TREAT_WARNINGS_AS_ERRORS: \"YES\""] + features
        return required.filter { !project.contains($0) }.map { "[safety-settings] \(projectFile) no longer has \($0)" }
    }

    /// Two branches that each add "the next" ADR merge without a conflict.
    public static func duplicateDecisions(_ files: [String]) -> [String] {
        let numbered = files.filter { $0.hasSuffix(".md") && $0.prefix(3).allSatisfy(\.isNumber) }
        return Dictionary(grouping: numbered) { String($0.prefix(3)) }
            .filter { $0.value.count > 1 }.sorted { $0.key < $1.key }
            .map { "[duplicate-adr] \(decisions) has number \($0.key) twice: \($0.value.sorted().joined(separator: ", "))" }
    }
}

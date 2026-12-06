public import Foundation

/// Child-process environments (`safeChildEnv` in `packaging/electron/runtime/native.ts`). A
/// child gets only the allowlisted host variables plus explicit overrides, never the app's
/// full environment. The backend is no child process since ADR-272: it runs in-process and
/// reads only the `applicationEnvironmentKeys` the runtime exports (`RuntimeEnvFile`).
public enum ChildEnvironment {
    /// `safeChildEnv`: allowlisted inherited keys, then overrides (a `nil` override is
    /// skipped like `undefined`), then the inherited `PATH` followed by the Homebrew and
    /// system directories.
    public static func safe(
        inherited: [String: String],
        overrides: [(String, String?)] = []
    ) -> [String: String] {
        var environment: [String: String] = [:]
        for key in RuntimeConstants.childEnvironmentAllowlist {
            if let value = inherited[key] { environment[key] = value }
        }
        for (key, value) in overrides {
            if let value { environment[key] = value }
        }
        environment["PATH"] = [inherited["PATH"] ?? "", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
            .filter { !$0.isEmpty }
            .joined(separator: ":")
        return environment
    }

    /// `withoutRetiredEnv`: the runtime environment minus the settings of removed features.
    public static func withoutRetired(_ environment: [String: String]) -> [String: String] {
        environment.filter { !RuntimeConstants.retiredEnvironmentKeys.contains($0.key) }
    }

    /// `systemTimeZone`: the Mac's IANA zone for the backend's time zone (ADR-264), so
    /// the backend's "today" is the same calendar day as the app's. `nil` when the host
    /// reports no usable zone, so the backend keeps its own default.
    public static func systemTimeZone(_ zone: TimeZone = .current) -> String? {
        let identifier = zone.identifier
        guard !identifier.isEmpty, TimeZone(identifier: identifier) != nil else { return nil }
        return identifier
    }

    /// The backend's time zone: an explicit runtime.env `APP_TIMEZONE` wins over the Mac's zone.
    public static func appTimeZone(
        runtimeEnvironment: [String: String], timeZone: String? = systemTimeZone()
    ) -> String? {
        runtimeEnvironment["APP_TIMEZONE"].flatMap { $0.isEmpty ? nil : $0 } ?? timeZone
    }
}

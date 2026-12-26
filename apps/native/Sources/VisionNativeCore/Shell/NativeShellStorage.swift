public import Foundation

/// The shell's storage operations over `NativeShellStateStore`: the typed settings, the backup
/// snapshot and its restore, the legacy theme, chart layouts and the per-device dismissals and
/// import checkpoints that components address by name. The shell keeps its admission,
/// generation and restore fences around these calls.
public struct NativeShellStorage: Sendable {
    public let store: NativeShellStateStore

    public init(store: NativeShellStateStore) {
        self.store = store
    }

    // MARK: Settings

    public func text(_ field: NativeShellState.TextField) async -> String? {
        await store.text(field)
    }

    /// `nil` removes the setting.
    public func setText(_ value: String?, for field: NativeShellState.TextField) async throws {
        try await store.setText(value, for: field)
    }

    public func backupReminderDismissed() async -> Bool {
        await store.backupReminderDismissed
    }

    public func setBackupReminderDismissed(_ dismissed: Bool) async throws {
        try await store.setBackupReminderDismissed(dismissed)
    }

    // MARK: Backup

    /// The JSON text of `{ keys }` over `LegacyLocalStateCodec.backupKeys`, as the backup bundle
    /// carries it.
    public func backupStateJSON() async throws -> String {
        let snapshot = await store.backupSnapshot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(snapshot), as: UTF8.self)
    }

    /// A restored backup's `Object.entries(state.keys)` stored as `String(value)`; omitted keys
    /// stay; `false` when the write fails. Only an object state has a `keys` property; an
    /// array's entries are its indices and a string's its characters, as in JavaScript.
    public func restore(_ state: JSONValue) async -> Bool {
        guard case .object(let fields) = state, let keys = fields["keys"] else { return true }
        var entries: [String: String] = [:]
        switch keys {
        case .object(let values): entries = values.mapValues(Self.coercedText)
        case .array(let values):
            for (index, value) in values.enumerated() { entries[String(index)] = Self.coercedText(value) }
        case .string(let text):
            for (index, unit) in text.utf16.enumerated() {
                entries[String(index)] = String(utf16CodeUnits: [unit], count: 1)
            }
        case .null, .bool, .int, .double: break
        }
        guard !entries.isEmpty else { return true }
        do {
            try await store.applyRestoredLocalValues(entries)
            return true
        } catch {
            return false
        }
    }

    /// The theme a backup from before the typed theme settings carried; the settings model
    /// migrates it when the theme settings hold none.
    public func legacyTheme() async -> (mode: String?, variant: String?) {
        (await store.text(.themeMode), await store.text(.themeVariant))
    }

    // MARK: Chart layouts

    public static let maximumChartLayoutBytes = 250_000

    /// The chart layout library's text, which must be UTF-8 and at most `maximumChartLayoutBytes`.
    public static func chartLayoutValue(_ data: Data) throws -> String {
        guard data.count <= maximumChartLayoutBytes, let text = String(data: data, encoding: .utf8) else {
            throw DomainError.validation("The chart layouts take more space than Vision keeps")
        }
        return text
    }

    /// Writes when `value` is non-nil, then reads; a store failure throws rather than
    /// returning an empty library.
    public func chartLayouts(writing value: String?) async throws -> String? {
        do {
            if let value { try await store.setText(value, for: .chartLayouts) }
            return await store.text(.chartLayouts)
        } catch {
            throw DomainError.notReady
        }
    }

    // MARK: Per-device dismissals and import checkpoints

    /// The JSON documents Home, Tax and Analysis read and write through `document(_:writing:)`.
    public static let componentDocuments: Set<NativeShellState.TextField> = [
        .accountInactivity, .upcomingDismissals, .deductionDismissals, .analysisHistory,
    ]

    static func sessionKey(_ key: String) -> NativeShellStateStore.SessionKey? {
        switch key {
        case "vision.portfolio-import.latest-session.v1": return .portfolioSession
        case "vision.portfolio-import.latest-review-settings.v1": return .portfolioReview
        default: return nil
        }
    }

    /// A component document parsed as JSON after an optional write of the value's serialized
    /// text. `nil` for a setting outside `componentDocuments` or an unparsable value; an absent
    /// or empty document, or a failed write, reads as `null`.
    public func document(_ field: NativeShellState.TextField, writing value: JSONValue?) async -> JSONValue? {
        guard Self.componentDocuments.contains(field) else { return nil }
        do {
            if let value { try await store.setText(Self.serializedText(value), for: field) }
            return Self.parsedDocument(await store.text(field))
        } catch {
            return .null
        }
    }

    /// An in-session document (the portfolio import's checkpoints) parsed as JSON after an
    /// optional write; writing `null` removes it. `nil` for a name that is not a session value
    /// or an unparsable value.
    public func sessionDocument(key: String, writing value: JSONValue?) async -> JSONValue? {
        guard let sessionKey = Self.sessionKey(key) else { return nil }
        if let value { await store.setSessionValue(value == .null ? nil : Self.serializedText(value), for: sessionKey) }
        return Self.parsedDocument(await store.sessionValue(for: sessionKey))
    }

    private static func serializedText(_ value: JSONValue) -> String {
        (try? String(data: value.serialized(), encoding: .utf8)) ?? "null"
    }

    private static func parsedDocument(_ text: String?) -> JSONValue? {
        guard let text, !text.isEmpty else { return .null }
        return try? JSONValue.parse(Data(text.utf8))
    }

    /// The dashboard's arrival flag, cleared on onboarding completion.
    public func clearDashboardArrival() async {
        await store.setSessionValue(nil, for: .dashboardArrival)
    }

    // MARK: JavaScript `String(value)`

    /// `String(value)` for a JSON value: strings verbatim, `null` as "null", numbers as
    /// JavaScript prints them, objects as "[object Object]", arrays joined with "," where
    /// `null` elements are empty.
    public static func coercedText(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let flag): return flag ? "true" : "false"
        case .int(let number): return String(number)
        case .double(let number): return shortestText(number)
        case .string(let text): return text
        case .object: return "[object Object]"
        case .array(let items): return items.map { $0 == .null ? "" : coercedText($0) }.joined(separator: ",")
        }
    }

    /// `Number.prototype.toString()` (ECMA-262 Number::toString, radix 10) over Swift's
    /// shortest round-trip digits.
    public static func shortestText(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == 0 { return "0" }
        let sign = value < 0 ? "-" : ""
        // Swift's description gives the shortest digits; take them apart into digits/exponent.
        let text = "\(abs(value))"
        let parts = text.lowercased().split(separator: "e", maxSplits: 1)
        let mantissa = String(parts[0])
        var exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let pieces = mantissa.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integer = String(pieces[0])
        let fraction = pieces.count > 1 ? String(pieces[1]) : ""
        var digits = integer + fraction
        exponent += integer.count
        while digits.hasPrefix("0"), digits.count > 1 {
            digits.removeFirst()
            exponent -= 1
        }
        while digits.hasSuffix("0"), digits.count > 1 { digits.removeLast() }
        let k = digits.count
        let n = exponent
        if k <= n && n <= 21 { return sign + digits + String(repeating: "0", count: n - k) }
        if 0 < n && n <= 21 {
            let index = digits.index(digits.startIndex, offsetBy: n)
            return sign + digits[..<index] + "." + digits[index...]
        }
        if -6 < n && n <= 0 { return sign + "0." + String(repeating: "0", count: -n) + digits }
        let power = n - 1
        let exponentText = (power >= 0 ? "+" : "-") + String(abs(power))
        if k == 1 { return sign + digits + "e" + exponentText }
        return sign + digits.prefix(1) + "." + digits.dropFirst() + "e" + exponentText
    }
}

import Foundation

/// The texts of the menu bar, the launch screen and notifications, over the app's one string
/// table (`CatalogStrings.shell`).
public struct ShellStrings: Sendable, Equatable {
    public let language: NativeLanguage
    private let table: [String: String]

    public init(language: NativeLanguage, table: [String: String]) {
        self.language = language
        self.table = table
    }

    /// `resolveNativeLanguage`: the persisted `nativeLanguage`, else Dutch when the preferred
    /// system language is Dutch, else English.
    public static func resolveLanguage(requested: JSONValue?, preferredLanguages: [String]) -> NativeLanguage {
        if let language = requested?.stringValue.flatMap(NativeLanguage.init(rawValue:)) { return language }
        return preferredLanguages.first?.lowercased().hasPrefix("nl") == true ? .nl : .en
    }

    /// The app's own `AppleLanguages` after the in-app choice: the user's list with `language`
    /// moved to the front, keeping the region of an entry that already has it ("nl-BE").
    public static func preferredLanguages(_ current: [String], first language: NativeLanguage) -> [String] {
        let isChosen = { (tag: String) in tag.lowercased().split(separator: "-").first.map(String.init) == language.rawValue }
        let chosen = current.first(where: isChosen) ?? language.rawValue
        return [chosen] + current.filter { $0 != chosen }
    }

    /// `t(key, vars, fallback)`: the translation, else the fallback, else the key; `{name}`
    /// placeholders are replaced once each.
    public func t(_ key: String, _ variables: [String: String] = [:], fallback: String? = nil) -> String {
        var text = table[key].flatMap { $0.isEmpty ? nil : $0 } ?? fallback ?? key
        for (name, value) in variables {
            if let range = text.range(of: "{\(name)}") { text.replaceSubrange(range, with: value) }
        }
        return text
    }

    /// The typed lookup (ADR-274): the case's raw value is a key the shell table carries.
    public func t(_ key: NativeTextKey, _ variables: [String: String] = [:], fallback: String? = nil) -> String {
        t(key.rawValue, variables, fallback: fallback)
    }
}

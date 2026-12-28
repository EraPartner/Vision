import Foundation
public import VisionNativeCore

/// The app's texts, from the string tables (`Resources/Strings/<language>.json`). A key the table
/// lacks renders as the key itself.
///
/// Each language is its own flat `{ key: text }` file, read on first use of that language
/// only: the app never parses or keeps the other language.
public nonisolated struct CatalogStrings: Localizing {
    public let language: NativeLanguage
    private let table: [String: String]

    public init(language: NativeLanguage) {
        self.language = language
        table = Catalog.table(language)
    }

    /// The same table for the menu bar, the launch screen and notifications.
    public var shell: ShellStrings { ShellStrings(language: language, table: table) }

    /// `true` when the table has text for `key` in this language.
    public func contains(_ key: String) -> Bool {
        table[key] != nil
    }

    public func t(_ key: String, _ variables: [String: String]) -> String {
        Placeholders.fill(table[key] ?? key, variables)
    }

    public func authored(_ message: String) -> String {
        switch language {
        case .en: message
        case .nl: Catalog.dutchAuthored.text(message)
        }
    }
}

/// The generated tables, each loaded once on first use.
nonisolated enum Catalog {
    private static let english = load(NativeLanguage.en.rawValue)
    private static let dutch = load(NativeLanguage.nl.rawValue)
    /// `authored.nl.json`: the messages the code writes in English, in Dutch (ADR-305).
    static let dutchAuthored = AuthoredTexts(table: load("authored.nl"))

    static func table(_ language: NativeLanguage) -> [String: String] {
        switch language {
        case .en: english
        case .nl: dutch
        }
    }

    private static func load(_ name: String) -> [String: String] {
        guard
            let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Strings"),
            let data = try? Data(contentsOf: url),
            let table = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return table
    }
}

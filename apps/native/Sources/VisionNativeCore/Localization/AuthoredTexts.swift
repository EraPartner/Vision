import Foundation
import Synchronization

/// The messages Vision writes in English where no `Localizing` is at hand (the backend's refusals,
/// the backup and restore failures, the problems of an imported row) in another language (ADR-305).
///
/// The code writes, stores and compares them in English; they are translated when they are shown.
/// The keys of the table are the messages with a `{name}` for each part that varies. A key without
/// placeholders is looked up as it stands; of the others, the one with the most fixed text wins.
///
/// - `{field}` stands for one word, such as the name of a column or a parameter.
/// - `{reason}` stands for a message of its own, which is translated too.
/// - Any other name stands for any text and is kept.
public struct AuthoredTexts: Sendable {
    private struct Template: Sendable {
        /// The fixed parts, one more than there are names.
        let parts: [String]
        let names: [String]
        let translation: String
        var fixedLength: Int { parts.reduce(0) { $0 + $1.count } }
    }

    private static let field = "field"
    private static let reason = "reason"
    /// The separators of a list of refusals, as the validation joins them.
    private static let listSeparator = "; "
    private static let pathSeparator = ": "

    private let exact: [String: String]
    private let templates: [Template]

    public init(table: [String: String]) {
        var exact: [String: String] = [:]
        var templates: [Template] = []
        for (message, translation) in table {
            let (parts, names) = Self.split(message)
            if names.isEmpty {
                exact[message] = translation
            } else {
                templates.append(Template(parts: parts, names: names, translation: translation))
            }
        }
        self.exact = exact
        // The parts break a tie, so that the answer does not depend on the order of the table.
        self.templates = templates.sorted {
            ($0.fixedLength, $1.parts.joined()) > ($1.fixedLength, $0.parts.joined())
        }
    }

    /// `message` in the language of the table; the message itself where the table has none.
    public func text(_ message: String) -> String { translation(message) ?? message }

    /// Nil when the table has no text for any part of `message`.
    public func translation(_ message: String) -> String? {
        if let found = whole(message) { return found }
        let items = message.components(separatedBy: Self.listSeparator)
        if items.count > 1 {
            let translated = items.map { translation($0) }
            guard translated.contains(where: { $0 != nil }) else { return nil }
            return zip(translated, items).map { $0 ?? $1 }.joined(separator: Self.listSeparator)
        }
        // `path.to.field: message`, as the validation names the part of the input it refuses.
        guard let separator = message.range(of: Self.pathSeparator),
            Self.isWord(message[..<separator.lowerBound]),
            let rest = translation(String(message[separator.upperBound...]))
        else { return nil }
        return message[..<separator.upperBound] + rest
    }

    private func whole(_ message: String) -> String? {
        if let found = exact[message] { return found }
        for template in templates {
            guard var values = Self.values(of: template, in: message) else { continue }
            if let reason = values[Self.reason] { values[Self.reason] = text(reason) }
            return Placeholders.fill(template.translation, values)
        }
        return nil
    }

    /// What stands for each name of `template` in `message`; nil when the fixed parts are not all
    /// there, in order.
    private static func values(of template: Template, in message: String) -> [String: String]? {
        guard let first = template.parts.first, let last = template.parts.last, message.hasPrefix(first) else {
            return nil
        }
        var values: [String: String] = [:]
        var rest = message.dropFirst(first.count)
        for (index, name) in template.names.enumerated() {
            let part = template.parts[index + 1]
            let isLast = index == template.names.count - 1
            let end: Range<Substring.Index>?
            if isLast {
                end = rest.hasSuffix(last) ? rest.index(rest.endIndex, offsetBy: -last.count)..<rest.endIndex : nil
            } else {
                end = rest.range(of: part)
            }
            guard let end else { return nil }
            let value = rest[..<end.lowerBound]
            guard name != field || isWord(value) else { return nil }
            values[name] = String(value)
            rest = rest[end.upperBound...]
        }
        return values
    }

    /// `"Account {id} not found"` as its fixed parts and the names between them. `{}` is text.
    private static func split(_ message: String) -> (parts: [String], names: [String]) {
        var parts = [""]
        var names: [String] = []
        var rest = Substring(message)
        while let open = rest.firstIndex(of: "{") {
            let inside = rest[rest.index(after: open)...]
            let name = inside.prefix { $0.isLetter }
            let close = name.endIndex
            guard !name.isEmpty, close < rest.endIndex, rest[close] == "}" else {
                parts[parts.count - 1] += rest[...open]
                rest = inside
                continue
            }
            parts[parts.count - 1] += rest[..<open]
            names.append(String(name))
            parts.append("")
            rest = rest[rest.index(after: close)...]
        }
        parts[parts.count - 1] += rest
        return (parts, names)
    }

    /// Nil until the app has chosen its language: messages then read as they were written.
    private static let current = Mutex<(any Localizing)?>(nil)

    static func use(_ strings: any Localizing) { current.withLock { $0 = strings } }

    /// `message` in the language of the interface. An error with a text of its own gives its
    /// `errorDescription` through this; a view that shows a stored message uses `strings.authored`.
    public static func shown(_ message: String) -> String {
        current.withLock { $0 }?.authored(message) ?? message
    }

    private static func isWord(_ text: Substring) -> Bool {
        !text.isEmpty && !text.contains(where: \.isWhitespace)
    }
}

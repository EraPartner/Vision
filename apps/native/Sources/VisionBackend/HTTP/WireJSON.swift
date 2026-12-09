/// JavaScript's `JSON.parse`, for the admin data editor's `filters` parameter
/// (`services/dbEditor.ts`). A valid text parses to the same value through
/// `WireValue.parse`; a malformed one fails with the `SyntaxError` message Bun's engine
/// gave (`JSON Parse error: Unexpected EOF`, …), the recorded 400 text of the route.
///
/// The message comes from a reading of the text with the engine's JSON lexer and parser
/// states (WebKit's `LiteralParser`): a lexer error wins over a parser error, and a value
/// followed by another token is `Unable to parse JSON string`.
enum WireJSON {
    /// The `SyntaxError` message.
    struct ParseFailure: Error, Equatable {
        let message: String
    }

    /// `JSON.parse(text)`: the parsed value, or the error message.
    static func parse(_ text: String) -> Result<WireValue?, ParseFailure> {
        if let value = WireValue.parse(text) { return .success(value) }
        var reader = JSONErrorReader(Array(text.unicodeScalars))
        return .failure(ParseFailure(message: "JSON Parse error: " + reader.reason()))
    }
}

/// The code points the JSON reader dispatches on.
private enum JSONCode {
    static let quote: UInt32 = 0x22
    static let dollar: UInt32 = 0x24
    static let leftParen: UInt32 = 0x28
    static let rightParen: UInt32 = 0x29
    static let plus: UInt32 = 0x2B
    static let comma: UInt32 = 0x2C
    static let minus: UInt32 = 0x2D
    static let dot: UInt32 = 0x2E
    static let slash: UInt32 = 0x2F
    static let zero: UInt32 = 0x30
    static let one: UInt32 = 0x31
    static let nine: UInt32 = 0x39
    static let colon: UInt32 = 0x3A
    static let semicolon: UInt32 = 0x3B
    static let equals: UInt32 = 0x3D
    static let leftBracket: UInt32 = 0x5B
    static let backslash: UInt32 = 0x5C
    static let rightBracket: UInt32 = 0x5D
    static let underscore: UInt32 = 0x5F
    static let leftBrace: UInt32 = 0x7B
    static let rightBrace: UInt32 = 0x7D
    static let upperE: UInt32 = 0x45
    static let lowerE: UInt32 = 0x65
    static let lowerU: UInt32 = 0x75
    /// The characters a backslash may escape besides `u`: `"`, `\`, `/`, `b`, `f`, `n`, `r`, `t`.
    static let simpleEscapes: Set<UInt32> = [0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74]
    static let whitespace: Set<UInt32> = [0x20, 0x09, 0x0A, 0x0D]
    static let words: [(text: [UInt32], token: JSONErrorReader.Token)] = [
        ([0x74, 0x72, 0x75, 0x65], .literal), ([0x66, 0x61, 0x6C, 0x73, 0x65], .literal),
        ([0x6E, 0x75, 0x6C, 0x6C], .literal),
    ]
    static let punctuators: [UInt32: JSONErrorReader.Token] = [
        leftBracket: .leftBracket, rightBracket: .rightBracket, leftBrace: .leftBrace, rightBrace: .rightBrace,
        leftParen: .punctuator("("), rightParen: .punctuator(")"), comma: .comma, colon: .colon,
        equals: .punctuator("="), semicolon: .punctuator(";"), dot: .punctuator("."),
    ]

    static func isDigit(_ value: UInt32) -> Bool { (zero...nine).contains(value) }
    static func isHex(_ value: UInt32) -> Bool {
        isDigit(value) || (0x41...0x46).contains(value) || (0x61...0x66).contains(value)
    }
    static func isIdentifierStart(_ value: UInt32) -> Bool {
        (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) || value == underscore || value == dollar
    }
    static func isIdentifierPart(_ value: UInt32) -> Bool { isIdentifierStart(value) || isDigit(value) }
}

/// A reading of malformed JSON text that names the first error as the engine does.
private struct JSONErrorReader {
    enum Token: Equatable {
        case end, leftBracket, rightBracket, leftBrace, rightBrace, comma, colon, string, number, literal
        /// A token the grammar never accepts: `(`, `)`, `=`, `;` or `.`.
        case punctuator(String)
        case identifier(String)
        /// A lexer error, with its message.
        case error(String)
    }

    let scalars: [Unicode.Scalar]
    var index = 0
    var token = Token.end

    init(_ scalars: [Unicode.Scalar]) { self.scalars = scalars }

    /// The first error's message.
    mutating func reason() -> String {
        next()
        if let failure = value() { return failure }
        if case .error(let message) = token { return message }
        return "Unable to parse JSON string"
    }

    /// The lexer's message when the current token is a lexer error, else the parser's.
    private func failing(_ parserMessage: String) -> String {
        if case .error(let message) = token { return message }
        return parserMessage
    }

    /// One value; nil when it is well formed (the token then follows it).
    private mutating func value() -> String? {
        switch token {
        case .string, .number, .literal:
            next()
            return nil
        case .leftBracket:
            next()
            if token == .rightBracket {
                next()
                return nil
            }
            while true {
                if let failure = value() { return failure }
                if token == .comma {
                    next()
                    continue
                }
                guard token == .rightBracket else { return failing("Expected ']'") }
                next()
                return nil
            }
        case .leftBrace:
            next()
            if token == .rightBrace {
                next()
                return nil
            }
            guard token == .string else { return failing("Expected '}'") }
            while true {
                next()
                guard token == .colon else { return failing("Expected ':' before value in object property definition") }
                next()
                if let failure = value() { return failure }
                if token == .comma {
                    next()
                    guard token == .string else { return failing("Property name must be a string literal") }
                    continue
                }
                guard token == .rightBrace else { return failing("Expected '}'") }
                next()
                return nil
            }
        case .rightBracket: return "Unexpected token ']'"
        case .rightBrace: return "Unexpected token '}'"
        case .comma: return "Unexpected token ','"
        case .colon: return "Unexpected token ':'"
        case .punctuator(let text): return "Unexpected token '\(text)'"
        case .identifier(let name): return "Unexpected identifier \"\(name)\""
        case .end: return "Unexpected EOF"
        case .error(let message): return message
        }
    }

    private func at(_ offset: Int) -> UInt32? {
        index + offset < scalars.count ? scalars[index + offset].value : nil
    }

    /// Reads the next token into `token`.
    private mutating func next() {
        while let value = at(0), JSONCode.whitespace.contains(value) { index += 1 }
        guard let value = at(0) else {
            token = .end
            return
        }
        if let punctuator = JSONCode.punctuators[value] {
            index += 1
            token = punctuator
            return
        }
        if value == JSONCode.quote {
            token = string()
            return
        }
        if value == JSONCode.minus || JSONCode.isDigit(value) {
            token = number()
            return
        }
        for word in JSONCode.words where (0..<word.text.count).allSatisfy({ at($0) == word.text[$0] }) {
            index += word.text.count
            token = word.token
            return
        }
        if JSONCode.isIdentifierStart(value) {
            let start = index
            while let part = at(0), JSONCode.isIdentifierPart(part) { index += 1 }
            token = .identifier(String(String.UnicodeScalarView(scalars[start..<index])))
            return
        }
        token = .error("Unrecognized token '\(Character(scalars[index]))'")
    }

    private mutating func string() -> Token {
        index += 1
        while let value = at(0) {
            if value == JSONCode.quote {
                index += 1
                return .string
            }
            if value < 0x20 { return .error("Unterminated string") }
            index += 1
            guard value == JSONCode.backslash else { continue }
            guard let escaped = at(0) else { return .error("Unterminated string") }
            if JSONCode.simpleEscapes.contains(escaped) {
                index += 1
            } else if escaped == JSONCode.lowerU {
                guard (1...4).allSatisfy({ at($0).map(JSONCode.isHex) ?? false }) else {
                    return .error("\\u must be followed by 4 hex digits")
                }
                index += 5
            } else {
                return .error("Invalid escape character \(Character(scalars[index]))")
            }
        }
        return .error("Unterminated string")
    }

    /// `-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`, the longest prefix of it.
    private mutating func number() -> Token {
        if at(0) == JSONCode.minus { index += 1 }
        if at(0) == JSONCode.zero {
            index += 1
        } else if let digit = at(0), (JSONCode.one...JSONCode.nine).contains(digit) {
            while let next = at(0), JSONCode.isDigit(next) { index += 1 }
        } else {
            return .error("Invalid number")
        }
        if at(0) == JSONCode.dot {
            index += 1
            guard let digit = at(0), JSONCode.isDigit(digit) else { return .error("Invalid digits after decimal point") }
            while let next = at(0), JSONCode.isDigit(next) { index += 1 }
        }
        if at(0) == JSONCode.lowerE || at(0) == JSONCode.upperE {
            index += 1
            if at(0) == JSONCode.plus || at(0) == JSONCode.minus { index += 1 }
            guard let digit = at(0), JSONCode.isDigit(digit) else {
                return .error(
                    "Exponent symbols should be followed by an optional '+' or '-' and then by at least one number")
            }
            while let next = at(0), JSONCode.isDigit(next) { index += 1 }
        }
        return .number
    }
}

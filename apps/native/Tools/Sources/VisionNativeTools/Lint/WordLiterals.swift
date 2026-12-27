/// Which compared string literals are words. `string-literal-compare` asks for an enum in place of a
/// word; one character, as a parser or a scanner compares it, stays a literal.
enum WordLiterals {
    private static let quote = UInt8(ascii: "\"")
    private static let equals = Array("==".utf8)
    private static let caseWord = Array("case".utf8)

    /// Whether the line compares with a literal of more than one character. `code` is the masked
    /// line, `raw` the same line of the source; masking keeps the byte positions.
    static func compared(in code: [UInt8], raw: ArraySlice<UInt8>) -> Bool {
        guard code.count == raw.count else { return true }
        var position = 0
        /// Whether the next literal is compared: after `==`, or in the list of a `case`.
        var afterEquals = false
        var inCase = false
        while position < code.count {
            let byte = code[position]
            if byte == quote {
                guard let end = code[(position + 1)...].firstIndex(of: quote) else { return true }
                let first = raw.startIndex + position + 1
                if afterEquals || inCase, !isCharacter(raw[first..<(raw.startIndex + end)]) { return true }
                afterEquals = false
                position = end + 1
                continue
            }
            if code[position...].starts(with: equals) {
                afterEquals = true
                position += equals.count
                continue
            }
            if code[position...].starts(with: caseWord) {
                inCase = true
                position += caseWord.count
                continue
            }
            if byte == UInt8(ascii: ":") { inCase = false }
            if byte != UInt8(ascii: " ") { afterEquals = false }
            position += 1
        }
        return false
    }

    private static let lineEnd = Array(#"\r\n"#.utf8)

    /// One character, plain or escaped (`\n`, `\r\n`, `\u{FEFF}`).
    private static func isCharacter(_ literal: ArraySlice<UInt8>) -> Bool {
        guard literal.first == UInt8(ascii: "\\") else { return String(decoding: literal, as: UTF8.self).count == 1 }
        if literal.count == 2 || Array(literal) == lineEnd { return true }
        return literal.dropFirst().starts(with: "u{".utf8) && literal.firstIndex(of: UInt8(ascii: "}")) == literal.endIndex - 1
    }
}

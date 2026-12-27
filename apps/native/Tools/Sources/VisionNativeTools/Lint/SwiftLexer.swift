/// Swift source split into masked code lines and comment text, line numbers kept. A port of
/// `lex` in the former scripts/native-lint.ts, over UTF-8 bytes: every token the lexer looks
/// for is ASCII, so a masked multi-byte character only becomes more than one space.
public struct LexedSource: Sendable {
    /// Code per line with comments blanked and string contents blanked (quotes kept). String
    /// interpolations are blanked too.
    public let code: [[UInt8]]
    /// Comment text per line.
    public let comments: [[UInt8]]
    public let strings: [StringText]
}

/// The contents of one string literal, on as many lines as in the source. An interpolation is
/// ` ? ` and an escape is a space, except `\"`.
public struct StringText: Sendable {
    /// The index in `LexedSource.code` of the line the literal opens on.
    public let line: Int
    public var text: [UInt8] = []
}

private enum Byte {
    static let newline = UInt8(ascii: "\n")
    static let space = UInt8(ascii: " ")
    static let slash = UInt8(ascii: "/")
    static let star = UInt8(ascii: "*")
    static let quote = UInt8(ascii: "\"")
    static let hash = UInt8(ascii: "#")
    static let question = UInt8(ascii: "?")
    static let backslash = UInt8(ascii: "\\")
    static let openParen = UInt8(ascii: "(")
    static let closeParen = UInt8(ascii: ")")
}

public enum SwiftLexer: Sendable {
    public static func lex(_ source: [UInt8]) -> LexedSource {
        var code: [[UInt8]] = [[]]
        var comments: [[UInt8]] = [[]]
        var strings: [StringText] = []
        func put(_ byte: UInt8, _ isCode: Bool) {
            if byte == Byte.newline {
                code.append([])
                comments.append([])
                return
            }
            code[code.count - 1].append(isCode ? byte : Byte.space)
        }
        /// A blanked code byte whose source text is comment text.
        func putComment(_ first: UInt8, _ second: UInt8? = nil) {
            code[code.count - 1].append(Byte.space)
            comments[comments.count - 1].append(first)
            if let second { comments[comments.count - 1].append(second) }
        }
        let n = source.count
        func at(_ index: Int) -> UInt8? { index < n ? source[index] : nil }
        func startsWith(_ token: [UInt8], _ index: Int) -> Bool {
            guard index + token.count <= n else { return false }
            for k in 0..<token.count where source[index + k] != token[k] { return false }
            return true
        }

        /// The delimiters of the string literal that opens at `index`, nil when none does.
        func delimiters(at index: Int) -> (open: Int, hashes: Int, isMultiline: Bool, close: [UInt8])? {
            var quote = index
            while at(quote) == Byte.hash { quote += 1 }
            guard at(quote) == Byte.quote else { return nil }
            let hashes = quote - index
            let isMultiline = startsWith([Byte.quote, Byte.quote, Byte.quote], quote)
            let quotes = [UInt8](repeating: Byte.quote, count: isMultiline ? 3 : 1)
            return (hashes + quotes.count, hashes, isMultiline, quotes + [UInt8](repeating: Byte.hash, count: hashes))
        }
        func opensInterpolation(_ index: Int, hashes: Int) -> Bool {
            startsWith([Byte.backslash] + [UInt8](repeating: Byte.hash, count: hashes) + [Byte.openParen], index)
        }
        /// The index after the string literal that opens at `index`.
        func literalEnd(_ index: Int) -> Int {
            guard let literal = delimiters(at: index) else { return index + 1 }
            var k = index + literal.open
            while k < n && !startsWith(literal.close, k) {
                if opensInterpolation(k, hashes: literal.hashes) {
                    k = interpolationEnd(k + literal.hashes + 1)
                } else if source[k] == Byte.newline && !literal.isMultiline {
                    return k
                } else {
                    k += source[k] == Byte.backslash && literal.hashes == 0 ? 2 : 1
                }
            }
            return min(k + literal.close.count, n)
        }
        /// The index after the `)` that closes the `(` at `index`; a string inside may hold parentheses.
        func interpolationEnd(_ index: Int) -> Int {
            var depth = 0
            var k = index
            while k < n {
                if delimiters(at: k) != nil {
                    k = literalEnd(k)
                    continue
                }
                if source[k] == Byte.openParen { depth += 1 }
                if source[k] == Byte.closeParen { depth -= 1 }
                k += 1
                if depth == 0 { break }
            }
            return k
        }

        var i = 0
        while i < n {
            let ch = source[i]
            let next = at(i + 1)
            if ch == Byte.slash && next == Byte.slash {
                while i < n && source[i] != Byte.newline {
                    putComment(source[i])
                    i += 1
                }
                continue
            }
            if ch == Byte.slash && next == Byte.star {
                var depth = 0
                while i < n {
                    if source[i] == Byte.slash && at(i + 1) == Byte.star {
                        depth += 1
                        putComment(Byte.slash, Byte.star)
                        put(Byte.space, false)
                        i += 2
                    } else if source[i] == Byte.star && at(i + 1) == Byte.slash {
                        depth -= 1
                        putComment(Byte.star, Byte.slash)
                        put(Byte.space, false)
                        i += 2
                        if depth == 0 { break }
                    } else {
                        if source[i] == Byte.newline {
                            put(Byte.newline, false)
                        } else {
                            putComment(source[i])
                        }
                        i += 1
                    }
                }
                continue
            }
            if ch == Byte.quote || ch == Byte.hash {
                if let (open, hashes, multi, close) = delimiters(at: i) {
                    for k in i..<(i + open) { put(source[k], true) }
                    i += open
                    var literal = StringText(line: code.count - 1)
                    while i < n && !startsWith(close, i) {
                        if opensInterpolation(i, hashes: hashes) {
                            let start = i
                            let line = code.count - 1
                            i = interpolationEnd(i + hashes + 1)
                            for k in start..<i {
                                put(source[k] == Byte.newline ? Byte.newline : Byte.space, false)
                                if source[k] == Byte.newline { literal.text.append(Byte.newline) }
                            }
                            strings += lex(Array(source[start + hashes + 1..<i])).strings.map {
                                StringText(line: line + $0.line, text: $0.text)
                            }
                            literal.text.append(contentsOf: [Byte.space, Byte.question, Byte.space])
                            continue
                        }
                        if source[i] == Byte.backslash && hashes == 0 && i + 1 < n {
                            put(Byte.space, false)
                            put(source[i + 1] == Byte.newline ? Byte.newline : Byte.space, false)
                            let escaped = source[i + 1]
                            literal.text.append(escaped == Byte.quote || escaped == Byte.newline ? escaped : Byte.space)
                            i += 2
                            continue
                        }
                        if !multi && source[i] == Byte.newline { break }  // unterminated, bail out
                        put(source[i] == Byte.newline ? Byte.newline : Byte.space, false)
                        literal.text.append(source[i])
                        i += 1
                    }
                    strings.append(literal)
                    if startsWith(close, i) {
                        for k in 0..<close.count { put(source[i + k], true) }
                        i += close.count
                    }
                    continue
                }
            }
            put(ch, true)
            i += 1
        }
        return LexedSource(code: code, comments: comments, strings: strings)
    }
}

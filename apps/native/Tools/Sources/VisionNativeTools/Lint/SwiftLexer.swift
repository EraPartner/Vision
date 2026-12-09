/// Swift source split into masked code lines and comment text, line numbers kept. A port of
/// `lex` in the former scripts/native-lint.ts, over UTF-8 bytes: every token the lexer looks
/// for is ASCII, so a masked multi-byte character only becomes more than one space.
public struct LexedSource: Sendable {
    /// Code per line with comments blanked and string contents blanked (quotes kept). String
    /// interpolations are blanked too.
    public let code: [[UInt8]]
    /// Comment text per line.
    public let comments: [[UInt8]]
}

private enum Byte {
    static let newline = UInt8(ascii: "\n")
    static let space = UInt8(ascii: " ")
    static let slash = UInt8(ascii: "/")
    static let star = UInt8(ascii: "*")
    static let quote = UInt8(ascii: "\"")
    static let hash = UInt8(ascii: "#")
    static let backslash = UInt8(ascii: "\\")
    static let openParen = UInt8(ascii: "(")
    static let closeParen = UInt8(ascii: ")")
}

public enum SwiftLexer {
    public static func lex(_ source: [UInt8]) -> LexedSource {
        var code: [[UInt8]] = [[]]
        var comments: [[UInt8]] = [[]]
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
                var hashes = 0
                var j = i
                while j < n && source[j] == Byte.hash {
                    hashes += 1
                    j += 1
                }
                if at(j) == Byte.quote {
                    let multi = startsWith([Byte.quote, Byte.quote, Byte.quote], j)
                    let openCount = multi ? 3 : 1
                    let close = [UInt8](repeating: Byte.quote, count: openCount) + [UInt8](repeating: Byte.hash, count: hashes)
                    let interpolation = [Byte.backslash] + [UInt8](repeating: Byte.hash, count: hashes) + [Byte.openParen]
                    for k in i..<(j + openCount) { put(source[k], true) }
                    i = j + openCount
                    while i < n && !startsWith(close, i) {
                        if startsWith(interpolation, i) {
                            var depth = 0
                            repeat {
                                let c = source[i]
                                if c == Byte.openParen {
                                    depth += 1
                                } else if c == Byte.closeParen {
                                    depth -= 1
                                }
                                put(c == Byte.newline ? Byte.newline : Byte.space, false)
                                i += 1
                            } while i < n && depth > 0
                            continue
                        }
                        if source[i] == Byte.backslash && hashes == 0 && i + 1 < n {
                            put(Byte.space, false)
                            put(source[i + 1] == Byte.newline ? Byte.newline : Byte.space, false)
                            i += 2
                            continue
                        }
                        if !multi && source[i] == Byte.newline { break }  // unterminated, bail out
                        put(source[i] == Byte.newline ? Byte.newline : Byte.space, false)
                        i += 1
                    }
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
        return LexedSource(code: code, comments: comments)
    }
}

import Foundation

/// A recipient match pattern's source read as an ECMAScript regular expression and matched
/// with Swift `Regex` (ADR-277 phase 6).
///
/// The patterns were authored in JavaScript's dialect (ADR-270): non-Unicode mode with the
/// Annex B web-compatibility grammar, flags `""` or `"i"`. The reader parses that grammar
/// itself, so a malformed source fails with the message Bun's engine gave
/// (`Invalid regular expression: missing )`, …), the recorded 400 text of the pattern
/// routes. A well-formed source is rewritten into Swift regex syntax with JavaScript's
/// meanings spelled out: `.` excludes the four line terminators, `\d`, `\w` and `\s` are
/// JavaScript's sets, `^` and `$` anchor the whole input, and every literal is a code point.
/// The result matches by Unicode scalar with simple ASCII word boundaries.
///
/// Where matching can still differ (UTF-16 code-unit semantics on astral characters, lone
/// surrogates, a backreference to a group that did not participate, lookbehind support),
/// the one-time stored-pattern review flags the pattern instead (`needs_review`,
/// `RecipientPatternReview`).
struct RecipientPatternRegex {
    /// Why a source does not compile: the 400 message, `Invalid regular expression: …`.
    struct CompileFailure: Error, Equatable {
        let message: String
    }

    private let regex: Regex<AnyRegexOutput>

    /// The message of a source that is valid JavaScript but that Swift's engine rejects.
    static let unsupportedMessage = "Invalid regular expression: not supported by the regex engine"

    /// Compiles `source` (case-insensitive for the `i` flag).
    static func compile(_ source: String, ignoresCase: Bool) -> Result<RecipientPatternRegex, CompileFailure> {
        let translated: String
        do {
            translated = try Translator.translate(source)
        } catch {
            return .failure(error)
        }
        let compiled: Regex<AnyRegexOutput>? = try? Regex(translated)
        guard let compiled else { return .failure(CompileFailure(message: unsupportedMessage)) }
        let configured = compiled.ignoresCase(ignoresCase).matchingSemantics(.unicodeScalar)
            .wordBoundaryKind(.simple).asciiOnlyWordCharacters()
        return .success(RecipientPatternRegex(regex: configured))
    }

    /// `new RegExp(source, flags)`'s validation: nil when it compiles, else the message.
    static func compileError(_ source: String, ignoresCase: Bool) -> String? {
        switch compile(source, ignoresCase: ignoresCase) {
        case .success: return nil
        case .failure(let failure): return failure.message
        }
    }

    /// `re.test(input)`: a match anywhere in `input`.
    func matches(_ input: String) -> Bool {
        input.contains(regex)
    }

    /// `re.test(input)` for each input, upper-cased first (`toUpperCase()`) when asked. A
    /// source that does not compile matches nothing.
    static func test(_ source: String, ignoresCase: Bool, _ inputs: [String], upperCased: Bool) -> [Bool] {
        guard case .success(let regex) = compile(source, ignoresCase: ignoresCase) else {
            return inputs.map { _ in false }
        }
        return inputs.map { regex.matches(upperCased ? UnicodeCase.uppercased($0) : $0) }
    }

    // MARK: - Backtracking guard

    /// `hasRedosRisk` of `recipientPatternService.ts`: character classes collapsed to `[]`,
    /// then an innermost group holding `+` or `*` and followed by `+`, `*`, `{` or `?`, or an
    /// innermost group holding `|` and followed by `+`, `*` or `{`. Swift adds the groups that
    /// hold other groups (`repeatsRepetition`).
    static func hasRedosRisk(_ pattern: String) -> Bool {
        let scalars = Array(pattern.unicodeScalars)
        if repeatsRepetition(scalars) { return true }
        let stripped = collapsingClasses(scalars)
        return hasInnermostGroup(
            stripped, holding: [Code.plus, Code.star], followedBy: [Code.plus, Code.star, Code.leftBrace, Code.question])
            || hasInnermostGroup(stripped, holding: [Code.bar], followedBy: [Code.plus, Code.star, Code.leftBrace])
    }

    /// Whether a group followed by `+`, `*` or `{` holds a `+`, `*`, `{n,}`, `{n,m}` or `|` at any
    /// depth: `(([A-Z]+) ?)+` tries every split of a long name before it gives up. Swift only.
    private static func repeatsRepetition(_ scalars: [Unicode.Scalar]) -> Bool {
        // Per open group: whether it holds one so far. The first entry is the whole pattern.
        var holds = [false]
        var index = 0
        while index < scalars.count {
            let value = scalars[index].value
            index += 1
            switch value {
            case Code.backslash: index += 1
            case Code.leftBracket: index = classEnd(scalars, from: index).map { $0 + 1 } ?? index
            case Code.leftParen: holds.append(false)
            case Code.rightParen where holds.count > 1:
                let repeats = holds.removeLast()
                if repeats, index < scalars.count,
                    [Code.plus, Code.star, Code.leftBrace].contains(scalars[index].value)
                {
                    return true
                }
                if repeats { holds[holds.count - 1] = true }
            case Code.plus, Code.star, Code.bar: holds[holds.count - 1] = true
            case Code.leftBrace:
                let bounds = scalars[index...].prefix { $0.value != Code.rightBrace }
                if bounds.contains(where: { $0.value == Code.comma }) { holds[holds.count - 1] = true }
            default: break  // lint:allow switch-default code points, not an enum
            }
        }
        return false
    }

    /// `pattern.replace(/\[(?:[^\]\\]|\\.)*\]/g, '[]')`.
    private static func collapsingClasses(_ scalars: [Unicode.Scalar]) -> [UInt32] {
        var out: [UInt32] = []
        var index = 0
        while index < scalars.count {
            let value = scalars[index].value
            if value == Code.leftBracket, let end = classEnd(scalars, from: index + 1) {
                out.append(Code.leftBracket)
                out.append(Code.rightBracket)
                index = end + 1
            } else {
                out.append(value)
                index += 1
            }
        }
        return out
    }

    /// The index of the `]` closing a class body that starts at `start`, or nil when the
    /// body runs out first or a backslash precedes a line terminator (`.` does not match one).
    private static func classEnd(_ scalars: [Unicode.Scalar], from start: Int) -> Int? {
        var index = start
        while index < scalars.count {
            let value = scalars[index].value
            if value == Code.rightBracket { return index }
            if value == Code.backslash {
                guard index + 1 < scalars.count, !Code.lineTerminators.contains(scalars[index + 1].value) else {
                    return nil
                }
                index += 2
            } else {
                index += 1
            }
        }
        return nil
    }

    /// `/\((?:[^()]*H[^()]*)\)F/.test(text)` for `H` in `holding` and `F` in `followedBy`.
    private static func hasInnermostGroup(_ text: [UInt32], holding: Set<UInt32>, followedBy: Set<UInt32>) -> Bool {
        for (open, value) in text.enumerated() where value == Code.leftParen {
            var index = open + 1
            var holds = false
            while index < text.count, text[index] != Code.leftParen, text[index] != Code.rightParen {
                if holding.contains(text[index]) { holds = true }
                index += 1
            }
            if holds, index + 1 < text.count, text[index] == Code.rightParen, followedBy.contains(text[index + 1]) {
                return true
            }
        }
        return false
    }
}

// MARK: - Code points

/// The code points the reader dispatches on.
private enum Code {
    static let tab: UInt32 = 0x09
    static let lineFeed: UInt32 = 0x0A
    static let verticalTab: UInt32 = 0x0B
    static let formFeed: UInt32 = 0x0C
    static let carriageReturn: UInt32 = 0x0D
    static let dollar: UInt32 = 0x24
    static let leftParen: UInt32 = 0x28
    static let rightParen: UInt32 = 0x29
    static let star: UInt32 = 0x2A
    static let plus: UInt32 = 0x2B
    static let comma: UInt32 = 0x2C
    static let hyphen: UInt32 = 0x2D
    static let dot: UInt32 = 0x2E
    static let zero: UInt32 = 0x30
    static let three: UInt32 = 0x33
    static let seven: UInt32 = 0x37
    static let nine: UInt32 = 0x39
    static let colon: UInt32 = 0x3A
    static let less: UInt32 = 0x3C
    static let equals: UInt32 = 0x3D
    static let greater: UInt32 = 0x3E
    static let question: UInt32 = 0x3F
    static let leftBracket: UInt32 = 0x5B
    static let backslash: UInt32 = 0x5C
    static let rightBracket: UInt32 = 0x5D
    static let caret: UInt32 = 0x5E
    static let underscore: UInt32 = 0x5F
    static let leftBrace: UInt32 = 0x7B
    static let bar: UInt32 = 0x7C
    static let rightBrace: UInt32 = 0x7D
    static let exclamation: UInt32 = 0x21
    static let backspace: UInt32 = 0x08

    static let lineTerminators: Set<UInt32> = [0x0A, 0x0D, 0x2028, 0x2029]

    static func letter(_ character: Character) -> UInt32 {
        character.unicodeScalars.first?.value ?? 0
    }

    static let lowerB = letter("b"), upperB = letter("B"), lowerC = letter("c"), lowerD = letter("d")
    static let upperD = letter("D"), lowerF = letter("f"), lowerK = letter("k"), lowerN = letter("n")
    static let lowerR = letter("r"), lowerS = letter("s"), upperS = letter("S"), lowerT = letter("t")
    static let lowerU = letter("u"), lowerV = letter("v"), lowerW = letter("w"), upperW = letter("W")
    static let lowerX = letter("x")

    static func isDigit(_ value: UInt32) -> Bool { (zero...nine).contains(value) }
    static func isOctal(_ value: UInt32) -> Bool { (zero...seven).contains(value) }
    static func isASCIILetter(_ value: UInt32) -> Bool { (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) }
    static func isHighSurrogate(_ value: UInt32) -> Bool { (0xD800...0xDBFF).contains(value) }
    static func isLowSurrogate(_ value: UInt32) -> Bool { (0xDC00...0xDFFF).contains(value) }
    static func isSurrogate(_ value: UInt32) -> Bool { (0xD800...0xDFFF).contains(value) }

    static func hexValue(_ value: UInt32) -> UInt32? {
        switch value {
        case 0x30...0x39: return value - 0x30
        case 0x41...0x46: return value - 0x41 + 10
        case 0x61...0x66: return value - 0x61 + 10
        default: return nil  // lint:allow switch-default code points, not an enum
        }
    }
}

// MARK: - Reader and translator

/// One pass over a source's UTF-16 code units: validates the Annex B grammar with Bun's
/// error messages and writes the Swift regex source.
private struct Translator {
    typealias Failure = RecipientPatternRegex.CompileFailure

    /// JavaScript's `\s`: WhiteSpace and LineTerminator. U+2000 and U+2001 are listed apart:
    /// they are not in NFC, and Swift accepts only NFC range bounds.
    static let whitespaceItems =
        #"\x{9}-\x{D}\x{20}\x{A0}\x{1680}\x{2000}\x{2001}\x{2002}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}"#
    static let digitItems = "0-9"
    static let wordItems = "A-Za-z0-9_"
    /// `.` without the `s` flag.
    static let dot = #"[^\x{A}\x{D}\x{2028}\x{2029}]"#
    /// A set nothing matches: `[]`, or a lone surrogate, which a Swift string cannot hold.
    static let nothing = #"[^\x{0}-\x{10FFFF}]"#
    /// `[^]`: any code point.
    static let anything = #"[\x{0}-\x{10FFFF}]"#

    let units: [UInt32]
    /// Capturing groups in the whole source (Annex B reads `\N` as a backreference only up
    /// to that count).
    let totalCaptures: Int
    /// Group names to their numbers; when any exist, `\k` must be a valid named reference.
    let groupNumbers: [String: Int]
    var index = 0
    var depth = 0
    var captures = 0
    var names: [String: Int] = [:]
    var output = ""

    private init(units: [UInt32], totalCaptures: Int, groupNumbers: [String: Int]) {
        self.units = units
        self.totalCaptures = totalCaptures
        self.groupNumbers = groupNumbers
    }

    /// Two passes, as the engine's parser: the first counts groups and collects names, the
    /// second reads backreferences against them and writes the output.
    static func translate(_ source: String) throws(Failure) -> String {
        let units = source.utf16.map { UInt32($0) }
        var counting = Translator(units: units, totalCaptures: Int.max, groupNumbers: [:])
        try counting.run()
        var writing = Translator(units: units, totalCaptures: counting.captures, groupNumbers: counting.names)
        try writing.run()
        return writing.output
    }

    private static func fail(_ reason: String) -> Failure {
        Failure(message: "Invalid regular expression: \(reason)")
    }

    private var atEnd: Bool { index >= units.count }

    private func peek(_ offset: Int = 0) -> UInt32? {
        index + offset < units.count ? units[index + offset] : nil
    }

    mutating func run() throws(Failure) {
        try disjunction()
    }

    private mutating func disjunction() throws(Failure) {
        while true {
            while let unit = peek(), unit != Code.bar, unit != Code.rightParen {
                try term()
            }
            guard let unit = peek() else {
                if depth > 0 { throw Self.fail("missing )") }
                return
            }
            if unit == Code.bar {
                output += "|"
                index += 1
                continue
            }
            if depth == 0 { throw Self.fail("unmatched parentheses") }
            return
        }
    }

    private mutating func term() throws(Failure) {
        guard let unit = peek() else { return }
        var quantifiable = true
        switch unit {
        case Code.caret:
            index += 1
            output += #"\A"#
            quantifiable = false
        case Code.dollar:
            index += 1
            output += #"\z"#
            quantifiable = false
        case Code.backslash:
            quantifiable = try atomEscape()
        case Code.leftParen:
            quantifiable = try group()
        case Code.leftBracket:
            output += try characterClass()
        case Code.dot:
            index += 1
            output += Self.dot
        case Code.star, Code.plus, Code.question:
            throw Self.fail("nothing to repeat")
        case Code.leftBrace:
            if braces(at: index) != nil { throw Self.fail("nothing to repeat") }
            index += 1
            output += Self.literal(unit)
        default:  // lint:allow switch-default code points, not an enum
            output += Self.literal(readUnit())
        }
        if quantifiable { try quantifier() }
    }

    /// One code unit, joined with a following low surrogate into one code point.
    private mutating func readUnit() -> UInt32 {
        let unit = units[index]
        index += 1
        if Code.isHighSurrogate(unit), let low = peek(), Code.isLowSurrogate(low) {
            index += 1
            return Self.joined(unit, low)
        }
        return unit
    }

    private static func joined(_ high: UInt32, _ low: UInt32) -> UInt32 {
        0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
    }

    /// A literal code point in Swift syntax: ASCII letters and digits as they are, any other
    /// code point as `\x{…}`, and a lone surrogate as a set nothing matches.
    static func literal(_ value: UInt32) -> String {
        if Code.isSurrogate(value) { return nothing }
        if Code.isASCIILetter(value) || Code.isDigit(value), let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        return #"\x{"# + String(value, radix: 16, uppercase: true) + "}"
    }

    // MARK: Quantifiers

    /// `{n}`, `{n,}` or `{n,m}` at `start`: its bounds (`max` nil when open) and the index
    /// past `}`, or nil when the text is not a quantifier (Annex B then reads `{` as a literal).
    private func braces(at start: Int) -> (min: UInt64, max: UInt64?, end: Int)? {
        var cursor = start + 1
        func number() -> UInt64? {
            var value: UInt64?
            while cursor < units.count, Code.isDigit(units[cursor]) {
                value = Swift.min((value ?? 0) * 10 + UInt64(units[cursor] - Code.zero), UInt64(UInt32.max) + 1)
                cursor += 1
            }
            return value
        }
        guard let min = number() else { return nil }
        var max: UInt64? = min
        if cursor < units.count, units[cursor] == Code.comma {
            cursor += 1
            max = number()
        }
        guard cursor < units.count, units[cursor] == Code.rightBrace else { return nil }
        return (min, max, cursor + 1)
    }

    private mutating func quantifier() throws(Failure) {
        guard let unit = peek() else { return }
        var text: String
        switch unit {
        case Code.star:
            text = "*"
            index += 1
        case Code.plus:
            text = "+"
            index += 1
        case Code.question:
            text = "?"
            index += 1
        case Code.leftBrace:
            guard let found = braces(at: index) else { return }
            let limit = UInt64(UInt32.max)
            if found.min > limit || (found.max ?? 0) > limit {
                throw Self.fail("number too large in {} quantifier")
            }
            if let max = found.max, found.min > max { throw Self.fail("numbers out of order in {} quantifier") }
            text = found.max.map { "{\(found.min),\($0)}" } ?? "{\(found.min),}"
            index = found.end
        default:  // lint:allow switch-default code points, not an enum
            return
        }
        if peek() == Code.question {
            text += "?"
            index += 1
        }
        output += text
    }

    // MARK: Groups

    /// A group; whether a quantifier may follow it (not after a lookbehind).
    private mutating func group() throws(Failure) -> Bool {
        index += 1
        var quantifiable = true
        var closing = ")"
        if peek() == Code.question {
            index += 1
            guard let kind = peek() else { throw Self.fail("unrecognized character after (?") }
            switch kind {
            case Code.colon:
                index += 1
                output += "(?:"
            case Code.equals, Code.exclamation:
                // Annex B quantifies a lookahead; Swift quantifies the group around it.
                output += kind == Code.equals ? "(?:(?=" : "(?:(?!"
                closing = "))"
                index += 1
            case Code.less:
                if peek(1) == Code.equals || peek(1) == Code.exclamation {
                    output += peek(1) == Code.equals ? "(?<=" : "(?<!"
                    index += 2
                    quantifiable = false
                } else {
                    index += 1
                    let name = try groupName()
                    captures += 1
                    if names[name] != nil { throw Self.fail("duplicate group specifier name") }
                    names[name] = captures
                    output += "("
                }
            default:  // lint:allow switch-default code points, not an enum
                throw Self.fail("unrecognized character after (?")
            }
        } else {
            captures += 1
            output += "("
        }
        depth += 1
        try disjunction()
        depth -= 1
        index += 1
        output += closing
        return quantifiable
    }

    /// `GroupName` after `(?<` or `\k<`: an identifier closed by `>`.
    private mutating func groupName() throws(Failure) -> String {
        guard let name = identifier() else { throw Self.fail("invalid group specifier name") }
        return name
    }

    /// An identifier up to `>`, the index moved past it; nil when there is none.
    private mutating func identifier() -> String? {
        var cursor = index
        var nameUnits: [UInt16] = []
        while cursor < units.count, units[cursor] != Code.greater {
            nameUnits.append(UInt16(units[cursor]))
            cursor += 1
        }
        guard cursor < units.count, !nameUnits.isEmpty else { return nil }
        let name = String(decoding: nameUnits, as: UTF16.self)
        for (offset, scalar) in name.unicodeScalars.enumerated() {
            let value = scalar.value
            if value == Code.dollar || value == Code.underscore { continue }
            if offset == 0 ? scalar.properties.isIDStart : scalar.properties.isIDContinue { continue }
            if offset > 0, value == 0x200C || value == 0x200D { continue }
            return nil
        }
        index = cursor + 1
        return name
    }

    // MARK: Escapes

    /// An escape outside a class; whether a quantifier may follow it (not after `\b`, `\B`).
    private mutating func atomEscape() throws(Failure) -> Bool {
        index += 1
        guard let unit = peek() else { throw Self.fail(#"\ at end of pattern"#) }
        switch unit {
        case Code.lowerB:
            index += 1
            output += #"\b"#
            return false
        case Code.upperB:
            index += 1
            output += #"\B"#
            return false
        case Code.lowerD, Code.upperD, Code.lowerW, Code.upperW, Code.lowerS, Code.upperS:
            index += 1
            output += Self.classEscape(unit, inClass: false)
        case Code.zero + 1...Code.nine:
            let start = index
            let number = decimal()
            if number <= totalCaptures {
                output += #"\g{"# + "\(number)}"
            } else {
                index = start
                output += Self.literal(legacyDigitEscape())
            }
        case Code.lowerK where !groupNumbers.isEmpty:
            index += 1
            guard peek() == Code.less else { throw Self.fail(#"invalid \k<> named backreference"#) }
            index += 1
            guard let name = identifier(), let number = groupNumbers[name] else {
                throw Self.fail(#"invalid \k<> named backreference"#)
            }
            output += #"\g{"# + "\(number)}"
        default:  // lint:allow switch-default code points, not an enum
            output += Self.literal(characterEscape(inClass: false))
        }
        return true
    }

    /// A decimal number of up to ten digits, the index moved past all its digits.
    private mutating func decimal() -> Int {
        var value = 0
        while let unit = peek(), Code.isDigit(unit) {
            if value < 1_000_000_000 { value = value * 10 + Int(unit - Code.zero) }
            index += 1
        }
        return value
    }

    /// Annex B's reading of `\` and a digit that is not a backreference: `\8` and `\9` are
    /// the digit, otherwise a legacy octal escape of up to three digits (at most `\377`).
    private mutating func legacyDigitEscape() -> UInt32 {
        guard let first = peek() else { return 0 }
        index += 1
        guard Code.isOctal(first) else { return first }
        var value = first - Code.zero
        if let second = peek(), Code.isOctal(second) {
            value = value * 8 + (second - Code.zero)
            index += 1
            if first <= Code.three, let third = peek(), Code.isOctal(third) {
                value = value * 8 + (third - Code.zero)
                index += 1
            }
        }
        return value
    }

    /// A character escape (the index on the letter after `\`): the code point it stands for.
    private mutating func characterEscape(inClass: Bool) -> UInt32 {
        let unit = units[index]
        switch unit {
        case Code.lowerF: index += 1; return Code.formFeed
        case Code.lowerN: index += 1; return Code.lineFeed
        case Code.lowerR: index += 1; return Code.carriageReturn
        case Code.lowerT: index += 1; return Code.tab
        case Code.lowerV: index += 1; return Code.verticalTab
        case Code.zero:
            if let next = peek(1), Code.isDigit(next) { return legacyDigitEscape() }
            index += 1
            return 0
        case Code.zero + 1...Code.nine:
            return legacyDigitEscape()
        case Code.lowerC:
            if let next = peek(1),
                Code.isASCIILetter(next) || (inClass && (Code.isDigit(next) || next == Code.underscore))
            {
                index += 2
                return next % 32
            }
            // Annex B: `\c` without a control letter is a backslash; the `c` reads next.
            return Code.backslash
        case Code.lowerX:
            if let high = peek(1).flatMap(Code.hexValue), let low = peek(2).flatMap(Code.hexValue) {
                index += 3
                return high * 16 + low
            }
            index += 1
            return unit
        case Code.lowerU:
            guard let value = hex4(at: index + 1) else {
                index += 1
                return unit
            }
            index += 5
            if Code.isHighSurrogate(value), peek() == Code.backslash, peek(1) == Code.lowerU,
                let low = hex4(at: index + 2), Code.isLowSurrogate(low)
            {
                index += 6
                return Self.joined(value, low)
            }
            return value
        default:  // lint:allow switch-default code points, not an enum
            return readUnit()
        }
    }

    private func hex4(at start: Int) -> UInt32? {
        guard start + 4 <= units.count else { return nil }
        var value: UInt32 = 0
        for offset in 0..<4 {
            guard let digit = Code.hexValue(units[start + offset]) else { return nil }
            value = value * 16 + digit
        }
        return value
    }

    /// `\d`, `\D`, `\w`, `\W`, `\s` or `\S` with JavaScript's sets: bare items inside a class
    /// for the positive forms, a bracketed set otherwise.
    static func classEscape(_ letter: UInt32, inClass: Bool) -> String {
        let items: String
        let negated: Bool
        switch letter {
        case Code.lowerD: (items, negated) = (digitItems, false)
        case Code.upperD: (items, negated) = (digitItems, true)
        case Code.lowerW: (items, negated) = (wordItems, false)
        case Code.upperW: (items, negated) = (wordItems, true)
        case Code.lowerS: (items, negated) = (whitespaceItems, false)
        default: (items, negated) = (whitespaceItems, true)  // lint:allow switch-default the last of six letters
        }
        if negated { return "[^\(items)]" }
        return inClass ? items : "[\(items)]"
    }

    // MARK: Classes

    private enum ClassAtom {
        case point(UInt32)
        case set(String)
    }

    /// A `[…]` class, as Swift source.
    private mutating func characterClass() throws(Failure) -> String {
        index += 1
        var negated = false
        if peek() == Code.caret {
            negated = true
            index += 1
        }
        var items = ""
        while true {
            guard let unit = peek() else { throw Self.fail("missing terminating ] for character class") }
            if unit == Code.rightBracket {
                index += 1
                break
            }
            let first = try classAtom()
            guard peek() == Code.hyphen, let after = peek(1), after != Code.rightBracket else {
                items += Self.item(first)
                continue
            }
            index += 1
            let second = try classAtom()
            if case .point(let low) = first, case .point(let high) = second {
                if low > high { throw Self.fail("range out of order in character class") }
                items += Self.range(low, high)
            } else {
                // Annex B: a class escape on either side makes the `-` a literal.
                items += Self.item(first) + Self.literal(Code.hyphen) + Self.item(second)
            }
        }
        if items.isEmpty { return negated ? Self.anything : Self.nothing }
        return "[" + (negated ? "^" : "") + items + "]"
    }

    private mutating func classAtom() throws(Failure) -> ClassAtom {
        guard units[index] == Code.backslash else { return .point(readUnit()) }
        index += 1
        guard let unit = peek() else { throw Self.fail(#"\ at end of pattern"#) }
        switch unit {
        case Code.lowerB:
            index += 1
            return .point(Code.backspace)
        case Code.hyphen:
            index += 1
            return .point(Code.hyphen)
        case Code.lowerD, Code.upperD, Code.lowerW, Code.upperW, Code.lowerS, Code.upperS:
            index += 1
            return .set(Self.classEscape(unit, inClass: true))
        default:  // lint:allow switch-default code points, not an enum
            return .point(characterEscape(inClass: true))
        }
    }

    private static func item(_ atom: ClassAtom) -> String {
        switch atom {
        case .point(let value): return Code.isSurrogate(value) ? "" : literal(value)
        case .set(let text): return text
        }
    }

    /// A range without its surrogate code points, which a Swift string cannot hold. Swift
    /// accepts only NFC range bounds, so a bound that is not in NFC is listed on its own and the
    /// range starts or ends at the next code point that is.
    private static func range(_ low: UInt32, _ high: UInt32) -> String {
        func span(_ start: UInt32, _ end: UInt32) -> String {
            var from = start
            var to = end
            var head = ""
            var tail = ""
            while from <= to, !isRangeBound(from) {
                head += literal(from)
                from += 1
            }
            while to > from, !isRangeBound(to) {
                tail = literal(to) + tail
                to -= 1
            }
            guard from <= to else { return head + tail }
            return head + (from == to ? literal(from) : literal(from) + "-" + literal(to)) + tail
        }
        guard low <= 0xDFFF, high >= 0xD800 else { return span(low, high) }
        return span(low, Swift.min(high, 0xD7FF)) + span(Swift.max(low, 0xE000), high)
    }

    /// Whether the code point is in NFC on its own, as a Swift range bound must be.
    private static func isRangeBound(_ value: UInt32) -> Bool {
        guard let scalar = Unicode.Scalar(value) else { return false }
        let text = String(Character(scalar))
        return text.precomposedStringWithCanonicalMapping.unicodeScalars.elementsEqual(text.unicodeScalars)
    }
}

import Foundation

/// The `default:` clauses the compiler itself asks for, which `switch-default` does not count.
///
/// A switch over an enum can name every case, so there `default:` hides the ones added later. A
/// switch over text, a number, a constant or a type can never name every value: its `default:` is
/// the only way to write it. The patterns beside it tell the two apart, because an enum case is
/// always written `.name` (or `Type.name`).
enum SwitchDefaults {
    private struct Block {
        var defaults: [Int] = []
        var isOpen = false
    }

    /// The masked code lines whose `default:` closes a switch over an open set of values.
    static func required(in code: [[UInt8]]) -> Set<Int> {
        var required: Set<Int> = []
        var blocks = [Block()]
        /// The text of the `case` pattern being read, and how deep its brackets are.
        var pattern: [UInt8]?
        var depth = 0
        for (index, line) in code.enumerated() {
            var position = 0
            var startsStatement = true
            while position < line.count {
                let byte = line[position]
                if pattern != nil {
                    switch byte {
                    case UInt8(ascii: "("), UInt8(ascii: "["): depth += 1
                    case UInt8(ascii: ")"), UInt8(ascii: "]"): depth -= 1
                    case UInt8(ascii: ":") where depth == 0:
                        if isOpen(pattern) { blocks[blocks.count - 1].isOpen = true }
                        pattern = nil
                        startsStatement = true
                    case UInt8(ascii: "="), UInt8(ascii: "{"), UInt8(ascii: "}"):
                        // `if case … = …` or an enum's own case with a raw value. A `where` clause
                        // that compares is told apart by its keyword.
                        if byte != UInt8(ascii: "=") || !hasCondition(pattern) { pattern = nil }
                    default: break
                    }
                    if pattern != nil {
                        pattern?.append(byte)
                        position += 1
                        continue
                    }
                    if byte == UInt8(ascii: ":") || byte == UInt8(ascii: "=") {
                        position += 1
                        continue
                    }
                }
                switch byte {
                case UInt8(ascii: "{"):
                    blocks.append(Block())
                    startsStatement = true
                case UInt8(ascii: "}"):
                    if blocks.count > 1, let block = blocks.popLast(), block.isOpen {
                        required.formUnion(block.defaults)
                    }
                    startsStatement = true
                case UInt8(ascii: ";"): startsStatement = true
                case UInt8(ascii: " "), UInt8(ascii: "\t"): break
                default:
                    if startsStatement, starts(line, position, "case ") {
                        pattern = []
                        depth = 0
                        position += 4
                        continue
                    }
                    if startsStatement, starts(line, position, "default") {
                        blocks[blocks.count - 1].defaults.append(index)
                    }
                    startsStatement = false
                }
                position += 1
            }
            pattern?.append(UInt8(ascii: " "))
        }
        return required
    }

    private static func starts(_ line: [UInt8], _ position: Int, _ word: String) -> Bool {
        line[position...].starts(with: word.utf8)
    }

    private static let condition = Pattern(#"\bwhere\b"#)
    /// Text, a number or a range; a constant or a call; a type; a raw value.
    private static let openPattern = Pattern(
        #"(?:^|,)[\s(]*(?:"|-?[0-9]|\.\.|-?(?!(?:let|var|nil|true|false|is|_)\b)[A-Za-z_]\w*\s*(?:[(,?]|\.\.|$)|is\s)|\bas\s|\.rawValue\b"#)

    private static func hasCondition(_ pattern: [UInt8]?) -> Bool {
        pattern.map { condition.test(String(decoding: $0, as: UTF8.self)) } ?? false
    }

    private static func isOpen(_ pattern: [UInt8]?) -> Bool {
        guard let pattern else { return false }
        let text = String(decoding: pattern, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        let end = text.range(of: #"\bwhere\b"#, options: .regularExpression)?.lowerBound ?? text.endIndex
        return openPattern.test(text[..<end].trimmingCharacters(in: .whitespaces))
    }
}

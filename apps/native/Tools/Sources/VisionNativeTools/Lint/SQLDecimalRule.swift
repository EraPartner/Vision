import Foundation

let sqlDecimalRule = "sql-decimal"

/// The `sql-decimal` rule: exact decimals are stored as text, and SQLite's own arithmetic,
/// aggregates, comparisons and ordering would read them as floats or compare them as text
/// (docs/reference/sqlite-sql-dialect.md, "Decimal arithmetic"). A test catches that only on the
/// path it runs; this reads every SQL string.
///
/// A decimal is a column the migrations declare as DECIMAL_TEXT in every table that has it, a
/// `dec_*` result, a COALESCE, IFNULL or NULLIF of one, or an alias of these in the same string.
/// A string built from parts is checked part by part. A part counts as SQL when it holds an SQL
/// keyword, a qualified column (`t.amount`), a `dec_*` call or an aggregate of one name
/// (`sum(amount)`). What an interpolated value holds is unknown, so the rule reports too little
/// rather than too much.
struct SQLDecimalRule: Sendable {
    let columns: Set<String>

    init(columns: Set<String>) { self.columns = columns }

    /// The decimal columns of the migrations in `directory`. An older table definition counts too.
    init(migrations directory: String) throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: directory).filter { $0.hasSuffix(".sql") }
        var types: [String: Set<Bool>] = [:]
        for file in files {
            let text = try String(contentsOfFile: (directory as NSString).appendingPathComponent(file), encoding: .utf8)
            for column in SQLDecimalRule.columnTypes(text) { types[column.name, default: []].insert(column.isDecimal) }
        }
        columns = Set(types.filter { $0.value == [true] }.keys)
        guard !columns.isEmpty else { throw ToolError("no DECIMAL_TEXT column in \(directory)") }
    }

    static func columnTypes(_ sql: String) -> [(name: String, isDecimal: Bool)] {
        let tokens = SQLTokens(sql).all
        return zip(tokens, tokens.dropFirst()).compactMap { name, type in
            guard name.kind == .name, type.kind == .name, storageTypes.contains(type.text) else { return nil }
            return (name.text, type.isWord("decimal_text"))
        }
    }

    private static let storageTypes: Set<String> = [
        "text", "integer", "int", "bigint", "real", "boolean", "decimal_text", "timestamptz_text",
        "date_text", "uuid_text", "jsonb_text", "json_text", "text_array",
    ]

    // MARK: Checking

    struct Finding: Equatable {
        /// Lines below the start of the text.
        let line: Int
        let message: String
    }

    private static let looksLikeSQL = Pattern(
        #"\b(?:SELECT|INSERT INTO|UPDATE|DELETE FROM|FROM|WHERE|JOIN|VALUES|RETURNING|COALESCE|GROUP BY|ORDER BY|CASE WHEN|ON CONFLICT|CREATE|IS NULL|IS NOT NULL)\b"#
            + #"|\b[a-z]\w*\.[a-z]\w*\b|\bdec_[a-z]+\(|\b(?:sum|total|avg|min|max|abs|round)\([a-z_]+\)"#)

    /// The findings in a file's string literals, by line index.
    /// `opening` is the line the literal opens on.
    func findings(in lexed: LexedSource) -> [(line: Int, opening: Int, message: String)] {
        lexed.strings.flatMap { literal -> [(line: Int, opening: Int, message: String)] in
            let text = String(decoding: literal.text, as: UTF8.self)
            guard SQLDecimalRule.looksLikeSQL.test(text) else { return [] }
            return check(text).map { (literal.line + $0.line, literal.line, $0.message) }
        }
    }

    func check(_ sql: String) -> [Finding] {
        let statement = Statement(SQLTokens(sql).all, columns: columns)
        return statement.tokens.indices.compactMap { index in
            statement.problem(at: index).map { Finding(line: statement.tokens[index].line, message: $0) }
        }
    }
}

// MARK: - Tokens

private struct Token {
    enum Kind { case name, number, string, parameter, symbol }
    let kind: Kind
    /// Lower case. A qualified name (`t.amount`) is its last part.
    var text: String
    let line: Int
    var isQuoted = false

    func isWord(_ words: String...) -> Bool { !isQuoted && words.contains(text) }
}

private struct SQLTokens {
    private(set) var all: [Token] = []

    private static let pattern = Pattern(
        #"(?<skip>\s+|--[^\n]*|/\*[\s\S]*?\*/)|(?<string>'(?:[^']|'')*')|(?<quoted>"(?:[^"]|"")*")"#
            + #"|(?<parameter>[$?:@]\w+|\?)|(?<number>(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)|(?<name>[A-Za-z_]\w*)"#
            + #"|(?<symbol>->>|->|\|\||<=|>=|<>|!=|==|<<|>>|[\s\S])"#)
    private static let aliasHint = Pattern(#"::\w+$"#)

    init(_ sql: String) {
        let source = sql as NSString
        var line = 0
        var afterDot = false
        for match in SQLTokens.pattern.regex.matches(in: sql, range: NSRange(location: 0, length: source.length)) {
            let text = source.substring(with: match.range)
            defer { line += text.count(where: \.isNewline) }
            func isGroup(_ name: String) -> Bool { match.range(withName: name).location != NSNotFound }
            if isGroup("skip") { continue }
            var token = Token(kind: .symbol, text: text.lowercased(), line: line)
            if token.isWord(".") {
                afterDot = true
                continue
            }
            if isGroup("string") {
                token = Token(kind: .string, text: "", line: line)
            } else if isGroup("quoted") {
                // `AS "total::bigint"` names the column `total` and tells the driver its type.
                let name = SQLTokens.aliasHint.replace(String(text.dropFirst().dropLast()), with: "")
                token = Token(kind: .name, text: name.lowercased(), line: line, isQuoted: true)
            } else if isGroup("parameter") {
                token = Token(kind: .parameter, text: "?", line: line)
            } else if isGroup("number") {
                token = Token(kind: .number, text: text, line: line)
            } else if isGroup("name") {
                token = Token(kind: .name, text: text.lowercased(), line: line)
            }
            // `t.amount`, `t.*` and an interpolated `? .amount` are one operand: the last part.
            if afterDot, let last = all.last, last.kind == .name || last.kind == .parameter {
                all.removeLast()
                if token.isWord("*") { token = Token(kind: .parameter, text: "?", line: line) }
            }
            afterDot = false
            all.append(token)
        }
    }
}

// MARK: - Statement

private struct Statement {
    let tokens: [Token]
    private var decimals: Set<String>
    private var partner: [Int: Int] = [:]

    private static let arithmetic: Set<String> = ["+", "-", "*", "/", "%"]
    private static let ordering: Set<String> = ["<", ">", "<=", ">="]
    private static let equality: Set<String> = ["=", "==", "!=", "<>"]
    private static let decimalResults: Set<String> = [
        "dec", "dec_add", "dec_sub", "dec_mul", "dec_div", "dec_mod", "dec_neg", "dec_abs", "dec_round",
        "dec_trunc", "dec_floor", "dec_ceil", "dec_greatest", "dec_least", "dec_max", "dec_min", "dec_sum",
        "dec_avg", "vision_numeric",
    ]
    /// Calls that answer one of their arguments.
    private static let transparent: Set<String> = ["coalesce", "ifnull", "nullif"]
    /// Calls that take a decimal correctly and give something else.
    private static let shields: Set<String> = [
        "dec_cmp", "dec_sign", "dec_key", "dec_int", "dec_real", "dec_eq", "dec_ne", "dec_lt", "dec_le",
        "dec_gt", "dec_ge", "vision_numeric_ok", "typeof", "length", "count", "cast", "quote", "hex",
        "json_quote", "json_object", "json_array", "json_group_array", "json_group_object", "group_concat",
    ]
    private static let nativeFunctions: Set<String> = [
        "sum", "total", "avg", "min", "max", "abs", "round", "sign", "printf", "format",
    ]
    private static let castTypes: Set<String> = ["text", "real", "integer", "int", "numeric", "blob"]
    private static let jsonTableColumns: Set<String> = ["key", "value", "type", "atom", "id", "parent", "path"]
    private static let orderEnds: Set<String> = [
        "limit", "offset", "rows", "range", "groups", "union", "intersect", "except", "window", ")", ";",
    ]
    private static let orderModifiers: Set<String> = ["asc", "desc", "nulls", "first", "last", "collate", "nocase", "binary"]

    init(_ tokens: [Token], columns: Set<String>) {
        self.tokens = tokens
        decimals = columns
        var open: [Int] = []
        for (index, token) in tokens.enumerated() where token.kind == .symbol {
            if token.isWord("(") {
                open.append(index)
            } else if token.isWord(")"), let start = open.popLast() {
                partner[start] = index
                partner[index] = start
            }
        }
        if tokens.contains(where: { $0.isWord("json_each", "json_tree") }) {
            decimals.subtract(Statement.jsonTableColumns)
        }
        for index in tokens.indices where isWord(index, "as") && index + 1 < tokens.count {
            let alias = tokens[index + 1]
            if alias.kind == .name, !Statement.castTypes.contains(alias.text), endsDecimal(index - 1) {
                decimals.insert(alias.text)
            }
        }
    }

    /// The token's text, nil for a quoted name and outside the statement.
    private func word(_ index: Int) -> String? {
        guard tokens.indices.contains(index), !tokens[index].isQuoted else { return nil }
        return tokens[index].text
    }

    private func isWord(_ index: Int, _ text: String) -> Bool { word(index) == text }

    private func isCall(_ index: Int) -> Bool {
        word(index) != nil && tokens[index].kind == .name && isWord(index + 1, "(")
    }

    private func isDecimalName(_ index: Int) -> Bool {
        tokens.indices.contains(index) && tokens[index].kind == .name && !isCall(index)
            && decimals.contains(tokens[index].text)
    }

    /// A decimal operand ends at `index`.
    private func endsDecimal(_ index: Int) -> Bool {
        if isDecimalName(index) { return true }
        guard isWord(index, ")"), let start = partner[index] else { return false }
        return isCall(start - 1) ? answersDecimal(start - 1) : isDecimalGroup(start)
    }

    /// The call at `index` answers a decimal.
    private func answersDecimal(_ index: Int) -> Bool {
        if Statement.decimalResults.contains(tokens[index].text) { return true }
        return Statement.transparent.contains(tokens[index].text) && holdsDecimal(index + 1)
    }

    /// `(amount)` or `(dec_sub(a, b))`: parentheses around one decimal operand.
    private func isDecimalGroup(_ open: Int) -> Bool {
        guard let close = partner[open], word(open - 1) != "in" else { return false }
        if isCall(open + 1) { return partner[open + 2] == close - 1 && answersDecimal(open + 1) }
        return close == open + 2 && isDecimalName(open + 1)
    }

    /// A decimal operand starts at `index`.
    private func startsDecimal(_ index: Int) -> Bool {
        if isWord(index, "-") || isWord(index, "+") { return startsDecimal(index + 1) }
        if isCall(index) { return answersDecimal(index) }
        if isWord(index, "(") { return isDecimalGroup(index) }
        return isDecimalName(index)
    }

    private func isNumber(_ index: Int) -> Bool {
        guard tokens.indices.contains(index) else { return false }
        return tokens[index].kind == .number || (isWord(index, "-") && isNumber(index + 1))
    }

    /// What is wrong with the operator, function or clause at `index`.
    func problem(at index: Int) -> String? {
        guard let word = word(index) else { return nil }
        let endsBefore = endsDecimal(index - 1)
        let startsAfter = startsDecimal(index + 1)
        if Statement.arithmetic.contains(word), endsBefore || startsAfter {
            return "`\(word)` on an exact decimal: use dec_add, dec_sub, dec_mul, dec_div or dec_neg"
        }
        if Statement.ordering.contains(word), endsBefore || startsAfter {
            return "`\(word)` compares an exact decimal as text: use dec_lt, dec_le, dec_gt or dec_ge"
        }
        if isWord(index, "between"), endsBefore {
            return "BETWEEN compares an exact decimal as text: use dec_ge and dec_le"
        }
        if Statement.equality.contains(word) {
            let numberBefore = tokens.indices.contains(index - 1) && tokens[index - 1].kind == .number
            if (endsBefore && isNumber(index + 1)) || (numberBefore && startsAfter) {
                return "an exact decimal never equals a number ('0.00' is not 0): use dec_eq or dec_sign"
            }
        }
        if isWord(index - 1, "order"), isWord(index, "by"), ordersDecimal(from: index + 1) {
            return "ORDER BY sorts an exact decimal as text: use dec_key"
        }
        if isCall(index), Statement.nativeFunctions.contains(word), holdsDecimal(index + 1) {
            return "\(word)() on an exact decimal: use its dec_ function"
        }
        return nil
    }

    /// An argument of the call that opens at `open` is a decimal, outside calls that take one correctly.
    private func holdsDecimal(_ open: Int) -> Bool {
        guard let close = partner[open] else { return false }
        var index = open + 1
        while index < close {
            if isCall(index), Statement.shields.contains(tokens[index].text), let end = partner[index + 1] {
                index = end
            } else if startsDecimal(index) {
                return true
            }
            index += 1
        }
        return false
    }

    /// One term of the ORDER BY list that starts at `start` is a bare decimal or a `dec_*` result.
    private func ordersDecimal(from start: Int) -> Bool {
        var index = start
        var term = start
        func isDecimalTerm(end: Int) -> Bool {
            var last = end - 1
            while last > term, let word = word(last), Statement.orderModifiers.contains(word) { last -= 1 }
            guard startsDecimal(term) else { return false }
            return last == term || (isCall(term) && partner[term + 1] == last)
        }
        while index < tokens.count, !(word(index).map(Statement.orderEnds.contains) ?? false) {
            if isWord(index, "("), let close = partner[index] {
                index = close
            } else if isWord(index, ",") {
                if isDecimalTerm(end: index) { return true }
                term = index + 1
            }
            index += 1
        }
        return isDecimalTerm(end: index)
    }
}

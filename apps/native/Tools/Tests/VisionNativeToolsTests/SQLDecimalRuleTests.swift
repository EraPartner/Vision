import Foundation
import Testing

@testable import VisionNativeTools

private let rule = SQLDecimalRule(columns: ["amount", "balance", "value"])

@Test(arguments: [
    "SELECT SUM(amount) FROM t",
    "SELECT sum(CASE WHEN kind = 'x' THEN t.amount ELSE 0 END) FROM t",
    "SELECT max(balance) FROM t",
    "SELECT abs(dec_sub(a, b)) FROM t",
    "SELECT t.amount + 1 FROM t",
    "SELECT ? .amount * 2 FROM t",
    "SELECT -amount FROM t",
    "SELECT 1 - dec_sum(amount) FROM t",
    "SELECT * FROM t WHERE amount > ?",
    "SELECT a FROM t GROUP BY a HAVING dec_sum(amount) > 0",
    "SELECT * FROM t WHERE amount BETWEEN ? AND ?",
    "SELECT * FROM t WHERE amount = 0",
    "SELECT * FROM t WHERE -1 <> amount",
    "SELECT * FROM t ORDER BY id, amount DESC",
    "SELECT a FROM t GROUP BY a ORDER BY dec_sum(amount) DESC NULLS LAST LIMIT 1",
    "SELECT a, dec_sum(amount) AS \"total::text\" FROM t GROUP BY a ORDER BY total",
    "SELECT row_number() OVER (ORDER BY t.balance) FROM t",
    "SELECT * FROM t ORDER BY amount COLLATE NOCASE DESC",
    "t.amount * r.rate",
    "AND dec_abs(amount) > ?",
    "sum(amount)",
    "SELECT COALESCE(t.amount, '0') + ? FROM t",
    "SELECT ? * (dec_sub(a, b)) FROM t",
    "SELECT * FROM t WHERE ifnull(balance, '0') > 0",
    "SELECT * FROM t ORDER BY coalesce(amount, '0')",
])
func refusesNativeOperationsOnDecimals(_ sql: String) {
    #expect(rule.check(sql).count == 1)
}

@Test(arguments: [
    "SELECT dec_sum(amount) AS total FROM t",
    "SELECT sum(CASE WHEN dec_sign(amount) > 0 THEN 1 ELSE 0 END) FROM t",
    "SELECT sum(dec_real(amount)), CAST(balance AS REAL) * 2 FROM t",
    "SELECT * FROM t WHERE dec_gt(amount, ?) AND amount = ?",
    "SELECT * FROM t ORDER BY dec_key(amount) DESC, id",
    "SELECT amount || ' EUR', count(*) * 2, t.* FROM t",
    "SELECT value FROM json_each(?) ORDER BY value",
    "SELECT 'amount + 1' AS note FROM t -- sum(amount)\n/* -amount */",
    "INSERT INTO t (id, amount) VALUES (?, vision_numeric(?, 19, 4))",
    "SELECT coalesce(dec_sign(amount), 0) > 0, dec_add(COALESCE(amount, '0'), ?) FROM t",
])
func acceptsDecimalFunctionsAndPlainText(_ sql: String) {
    #expect(rule.check(sql) == [])
}

@Test func aColumnIsDecimalOnlyWhenEveryTableSaysSo() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data("CREATE TABLE a (amount DECIMAL_TEXT(18,4) NOT NULL, value DECIMAL_TEXT, note TEXT);".utf8)
        .write(to: directory.appendingPathComponent("0001_a.sql"))
    try Data("ALTER TABLE b ADD COLUMN value TEXT;\nALTER TABLE b ADD COLUMN \"rate\" DECIMAL_TEXT;".utf8)
        .write(to: directory.appendingPathComponent("0002_b.sql"))
    #expect(try SQLDecimalRule(migrations: directory.path).columns == ["amount", "rate"])
}

@Test func reportsTheLineInsideALiteralAndReadsTheAllowanceAtItsStart() {
    let query = [
        #"let sql = """"#,
        #"    SELECT \(columns(of: "t"))"#,
        "    FROM t",
        "    WHERE t.amount > 0",
        #"    """"#,
        #"let text = "amount > 0 is not SQL""#,
    ]
    func hits(_ lines: [String]) -> [NativeLint.Hit] {
        NativeLint.scan(Array(lines.joined(separator: "\n").utf8), file: "A.swift", sql: rule).hits
    }
    #expect(hits(query).map(\.line) == [4])
    #expect(hits([#"let message = "The amount - or the balance - is missing""#]) == [])
    // SQL inside an interpolation is checked, the Swift code around it is not.
    #expect(hits([#"let a = "SELECT 1 FROM t \(large ? "WHERE t.amount > 0" : text(")"))""#]).count == 1)
    #expect(hits([#"let b = "SELECT 1 WHERE id = \(balance - row.amount)""#]) == [])
    #expect(hits([#"let c = "\(old.balance + 1)""#, #"let d = "FROM t WHERE amount > 0""#]).map(\.line) == [2])
    #expect(hits(["// lint:allow sql-decimal compared as text on purpose"] + query) == [])
}

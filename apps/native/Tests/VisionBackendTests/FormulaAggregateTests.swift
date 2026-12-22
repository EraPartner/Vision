import Foundation
import Testing

@testable import VisionBackend

/// Consolidated-95 #24: an aggregate inside a row formula answers on every row what it answers
/// when each row computes it alone.
@Suite struct FormulaAggregateTests {
    private static func request(_ expression: String, scope: String = "row", id: String = "out") -> AnalysisFormulaRequest {
        let rows: [WireObject] = [("4", "a", "EUR"), ("7", "b", "EUR"), ("9", "a", "EUR")].map { x, tag, currency in
            WireObject([("x", .string(x)), ("tag", .string(tag)), ("currency", .string(currency))])
        }
        var request = AnalysisFormulaRequest(rows: rows)
        func formula(_ id: String, _ scope: String, _ expression: String) -> WireObject {
            WireObject([("id", .string(id)), ("scope", .string(scope)), ("expression", .string(expression))])
        }
        request.formulas = [
            formula("half", "row", "x / 2"), formula("total", "summary", "SUM(x)"), formula(id, scope, expression),
        ]
        request.columns = ["x", "tag", "currency"].map { WireObject([("id", .string($0))]) }
        request.assumptions = WireObject([("limit", .int(5))])
        return request
    }

    @Test(arguments: [
        ("x / SUM(x) * 100", ["20", "35", "45"]),
        ("SUM(x) - SUM(x)", ["0", "0", "0"]),
        // The compared value belongs to the computing row, so each row has its own count.
        ("COUNTIF(tag, \"==\", tag)", ["2", "1", "2"]),
        ("SUMIF(x, \">\", assumption.limit, x)", ["16", "16", "16"]),
        ("SUM(formula.half)", ["10", "10", "10"]),
        ("AVERAGE(x) - x", ["2.666666666667", "-0.333333333333", "-2.333333333333"]),
        ("IF(x > 5, MAX(x), MIN(x))", ["4", "9", "9"]),
    ])
    func rowsShareTheirAggregates(expression: String, expected: [String]) throws {
        let evaluation = try AnalysisFormulaEngine.evaluate(Self.request(expression))
        #expect(evaluation.errors.isEmpty, "\(evaluation.errors)")
        #expect(evaluation.rows.map { $0["out"]?.wireString } == expected)
    }

    /// A formula that writes over a column it sums reads the rows it already changed.
    @Test func aFormulaOverItsOwnColumnReadsTheChangedRows() throws {
        let evaluation = try AnalysisFormulaEngine.evaluate(Self.request("SUM(x)", id: "x"))
        // 4+7+9, then 20+7+9, then 20+36+9.
        #expect(evaluation.rows.map { $0["x"]?.wireString } == ["20", "36", "65"])
    }

    /// Every row reports the aggregate's failure.
    @Test func everyRowKeepsTheAggregatesError() throws {
        let evaluation = try AnalysisFormulaEngine.evaluate(Self.request("x + SUM(missing)"))
        #expect(evaluation.errors.map(\.rowIndex) == [0, 1, 2])
        #expect(Set(evaluation.errors.map(\.message)).count == 1)
    }
}

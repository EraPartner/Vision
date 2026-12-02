import Foundation
import Testing

@testable import VisionBackend

/// Replays the sandbox corpus `bun run native:parity-plans` records: each line
/// holds one request the TypeScript sandbox (the child process of
/// `services/analysisExecutor.ts`) was given, and the messages it answered —
/// the ready, then the result with its column kinds, or the error with its
/// SQLSTATE. The port runs the same request over a fresh in-memory SQLite
/// connection with the copied views.
@Suite struct AnalysisSandboxParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("analysis-sandbox.jsonl")

    /// One wire value as the copy or the parameter binding holds it.
    static func sqlValue(_ value: JSValue) -> SQLValue {
        switch value {
        case .null: return .null
        case .string(let text): return .text(text)
        case .number(let number): return .real(number)
        case .bool(let flag): return .integer(flag ? 1 : 0)
        default: return .null
        }
    }

    static func table(_ wire: JSObject) -> AnalysisSandboxTable {
        var columns: [AnalysisSandboxTable.Column] = []
        for column in wire["columns"]?.arrayValue ?? [] {
            guard let column = column.objectValue else { continue }
            columns.append(
                AnalysisSandboxTable.Column(
                    name: column["name"]?.stringValue ?? "",
                    declaredType: column["declaredType"]?.stringValue ?? "",
                    kind: column["kind"]?.stringValue))
        }
        let rows = (wire["rows"]?.arrayValue ?? []).map { row in
            (row.arrayValue ?? []).map(sqlValue)
        }
        return AnalysisSandboxTable(
            view: wire["view"]?.stringValue ?? "", columns: columns, rows: rows)
    }

    /// A recorded request body as the sandbox's request.
    static func request(_ wire: JSObject) -> AnalysisSandboxRequest {
        AnalysisSandboxRequest(
            sql: wire["sql"]?.stringValue ?? "",
            params: (wire["params"]?.arrayValue ?? []).map(sqlValue),
            limit: Int(wire["limit"]?.javaScriptNumber ?? 500),
            offset: Int(wire["offset"]?.javaScriptNumber ?? 0),
            statementTimeoutMs: wire["statementTimeoutMs"]?.javaScriptNumber ?? 5000,
            startedAt: wire["startedAt"]?.stringValue ?? "",
            tables: (wire["tables"]?.arrayValue ?? []).compactMap { $0.objectValue.map(table) })
    }

    @Test func everyRecordedRequestIsReproduced() throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8)
            .split(separator: "\n").filter { !$0.isEmpty }
        var failures: [String] = []
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            let expected = PlanFixture.canonical(.array(recorded["messages"]?.arrayValue ?? []))
            let messages = AnalysisSandbox.run(Self.request(recorded["input"]?.objectValue ?? JSObject()))
            let actual = PlanFixture.canonical(.array(messages.map(\.jsonValue)))
            if expected != actual {
                failures.append(
                    "case \(index + 1)\n  sql      \(recorded["input"]?.objectValue?["sql"]?.jsonText ?? "")"
                    + "\n  expected \(expected)\n  actual   \(actual)")
            }
        }
        if !failures.isEmpty {
            Issue.record("\(failures.count) cases differ:\n\(failures.joined(separator: "\n"))")
        }
    }
}

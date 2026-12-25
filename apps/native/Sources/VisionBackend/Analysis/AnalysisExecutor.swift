import Foundation
import Synchronization

/// `services/analysisExecutor.ts`: `executeAnalysisSql` over the approved analysis
/// views — the request checks (`checkParameters`, `checkAnalysisSql` of
/// `AnalysisSQLRules`), `referencedViews` of the declared datasets, `copyView` of each
/// named view over the read snapshot, the in-process sandbox run of `AnalysisSandbox`,
/// the byte-limit truncation, and the job registry `cancelAnalysisQuery` refuses or
/// aborts.
///
/// The TypeScript executor runs one child-process sandbox at a time behind a slot and
/// queue; the Swift sandbox is in-process, so a request runs within its own database
/// session and the queue behaviour (and its 30 s wait) does not arise. A cancel marks
/// the job and fails it before the sandbox starts; a statement that already runs stops at
/// the sandbox's next look at the mark or at its own deadline (`AnalysisSandbox`).
enum AnalysisExecutor {
    /// A service Error with the optional SQLSTATE and SQL character position it carries.
    struct Failure: Error {
        let message: String
        let code: String?
        var position: String?
    }

    /// `AnalysisSqlRequest`.
    struct Request {
        var requestId: String?  // lint:allow raw-id the analysis request id the registry keys by
        var sql: String
        var values: [WireValue] = []
        var datasetIds: [String] = []
        var limit: Double?
        var offset: Double?
    }

    private static let maxRows = 1000
    private static let defaultRows = 500
    private static let maxResultBytes = 2 * 1024 * 1024
    private static let statementTimeoutMs = 5_000.0
    private static let executorName = "sqlite-sandbox-v1"

    // MARK: - The job registry

    /// One job, as `cancelAnalysisQuery` marks it; reference identity tells a newer job
    /// with the same id apart.
    private final class Job: @unchecked Sendable {  // lint:allow unchecked-sendable the job flag is guarded by the registry lock
        var cancelled: Failure?
    }

    private static let jobs = Mutex<[String: Job]>([:])

    /// `cancelAnalysisQuery`: mark the request's job cancelled, if one is running.
    static func cancel(_ requestId: String) -> (cancelled: Bool, reason: String?) {  // lint:allow raw-id the analysis request id the registry keys by
        jobs.withLock { jobs in
            guard let job = jobs[requestId] else { return (false, "not-running") }
            job.cancelled = Failure(
                message: "canceling statement due to user request", code: "57014")
            return (true, nil)
        }
    }

    private static func jobCancelled(_ requestId: String) -> Failure? {  // lint:allow raw-id the analysis request id the registry keys by
        jobs.withLock { $0[requestId]?.cancelled }
    }

    private static func register(_ requestId: String, _ job: Job) {  // lint:allow raw-id the analysis request id the registry keys by
        jobs.withLock { $0[requestId] = job }
    }

    private static func unregister(_ requestId: String, _ job: Job) {  // lint:allow raw-id the analysis request id the registry keys by
        jobs.withLock { jobs in
            if jobs[requestId] === job { jobs[requestId] = nil }
        }
    }

    // MARK: - The view copies

    /// `columnKind`: the sandbox kind a view column's declared type gives, nothing when
    /// the type says nothing.
    static func columnKind(_ column: String, _ declaredType: String) -> String? {
        let type = declaredType.trimmingCharacters(in: .whitespaces).uppercased()
        if type.isEmpty { return nil }
        if type == "BOOLEAN" { return "boolean" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type == "BIGINT" { return "bigint" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type.hasPrefix("DECIMAL_TEXT") { return "decimal" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type == "DATE_TEXT" { return "date" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type == "TIMESTAMPTZ_TEXT" { return "datetime" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type == "JSON_TEXT" || type == "JSONB_TEXT" { return "json" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type == "TEXT_ARRAY" {  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
            return AnalysisSQLRules.integerArrayColumns.contains(column) ? "integer[]" : "string[]"
        }
        if type.contains("INT") { return "integer" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if type == "REAL" { return "decimal" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        return "string"
    }

    /// `storedValueHint`: the alias suffix that reads a column's stored value unchanged.
    static func storedValueHint(_ declaredType: String) -> String {
        let type = declaredType.trimmingCharacters(in: .whitespaces).uppercased()
        if type == "BOOLEAN" || type.contains("INT") { return "::bigint" }  // lint:allow string-literal-compare the PostgreSQL declared-type spellings of the analysis views
        if ["DATE_TEXT", "TIMESTAMPTZ_TEXT", "JSON_TEXT", "JSONB_TEXT", "TEXT_ARRAY"].contains(type) {
            return "::text"
        }
        return ""
    }

    /// `referencedViews`: the views of the declared datasets the masked text names.
    static func referencedViews(_ masked: String, _ datasetIds: [String]) -> [String] {
        var views: [String] = []
        for relation in AnalysisSQLRules.declaredRelations(datasetIds) {
            let view = String(relation.dropFirst("vision_analysis.".count))
            let pattern = "(?<![A-Za-z0-9_$])" + NSRegularExpression.escapedPattern(for: view)
                + "(?![A-Za-z0-9_$])"
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                regex.firstMatch(in: masked, range: NSRange(masked.startIndex..., in: masked)) != nil,
                !views.contains(view)
            {
                views.append(view)
            }
        }
        return views
    }

    /// `copyView`: the view's columns with their kinds, and its rows, from the read
    /// snapshot. Missing view: SQLSTATE XX000, the server fault it is.
    static func copyView(_ session: BackendSession, _ view: String) throws -> AnalysisSandboxTable {
        let source = "vision_analysis_\(view)"
        let info = try session.rows(
            "SELECT name, type FROM pragma_table_info(?) ORDER BY cid", [.text(source)])
        if info.isEmpty {
            throw Failure(message: "Analysis view \(source) is missing", code: "XX000")
        }
        let computed = AnalysisSQLRules.computedColumnTypes[view] ?? [:]
        var columns: [AnalysisSandboxTable.Column] = []
        for row in info {
            let name = try row.text("name")
            let declaredType = (try? row.text("type")) ?? ""
            let type = declaredType.isEmpty ? (computed[name] ?? "") : declaredType
            columns.append(
                AnalysisSandboxTable.Column(
                    name: name, declaredType: type, kind: columnKind(name, type)))
        }
        let list = columns
            .map { column in
                "\"\(column.name)\" AS \"\(column.name)\(storedValueHint(column.declaredType))\""
            }
            .joined(separator: ", ")
        let rows = try session.rows("SELECT \(list) FROM \"\(source)\"")
        return AnalysisSandboxTable(
            view: view,
            columns: columns,
            rows: rows.map { row in
                columns.map { column in
                    (try? row.value("\(column.name)\(storedValueHint(column.declaredType))")) ?? .null
                }
            })
    }

    /// `checkParameters`: scalar values only, bound the way SQLite stores them
    /// (booleans as 1/0).
    static func checkParameters(_ values: [WireValue]) throws -> [SQLValue] {
        try values.map { value in
            switch value {
            case .null: return SQLValue.null
            case .bool(let flag): return .integer(flag ? 1 : 0)
            case .number(let number):
                if number.isFinite, number == number.rounded(.towardZero), abs(number) <= 9_007_199_254_740_991 {
                    return .integer(Int64(number))
                }
                return .real(number)
            case .string(let text): return .text(text)
            case .array, .object:
                throw Failure(message: "SQL parameters must be scalar values", code: nil)
            }
        }
    }

    // MARK: - executeAnalysisSql

    /// `executeAnalysisSql`: one bounded read statement over the copied views.
    static func execute(_ session: BackendSession, _ request: Request) throws -> WireObject {
        guard let requestId = request.requestId,
            AnalysisFinancialDatasets.matchesRequestId(requestId)
        else {
            throw Failure(message: "A valid request ID is required", code: nil)
        }
        let params = try checkParameters(request.values)
        let checked = try AnalysisSQLRules.check(request.sql, datasetIds: request.datasetIds)
        let views = referencedViews(checked.masked, request.datasetIds)
        let pageLimit = min(max(nonZeroOr(request.limit, Double(defaultRows)), 1), Double(maxRows))
        let pageOffset = max(nanToZero(request.offset), 0)
        let job = Job()
        register(requestId, job)
        defer { unregister(requestId, job) }
        let startedAt = AnalysisFinancialDatasets.nowISO(session)
        var tables: [AnalysisSandboxTable] = []
        for view in views { tables.append(try copyView(session, view)) }
        if let cancelled = jobCancelled(requestId) { throw cancelled }
        let sandbox = AnalysisSandbox.run(
            AnalysisSandboxRequest(
                sql: checked.sql, params: params, limit: Int(pageLimit), offset: Int(pageOffset),
                statementTimeoutMs: statementTimeoutMs, startedAt: startedAt, tables: tables,
                cancelled: { Self.jobs.withLock { _ in job.cancelled != nil } }))
        // A cancellation that lands after the last tick still wins over the result (Astra
        // audit-102 #56).
        if let cancelled = jobCancelled(requestId) { throw cancelled }
        var columns: [WireObject] = []
        var rows: [WireObject] = []
        var hasMore = false
        for message in sandbox {
            switch message.body {
            case .ready:
                continue
            case .failure(let message, let code):
                throw Failure(message: message, code: code)
            case .result(let resultColumns, let resultRows, let more, let special):
                columns = resultColumns
                rows = resultRows
                hasMore = more
                for (index, key, value) in special {
                    if index < rows.count {
                        rows[index][key] = .number(NumberText.fromString(value))
                    }
                }
            }
        }
        let (byteLength, byteTruncated) = dropRows(&rows, over: maxResultBytes)
        var window = WireObject()
        if byteTruncated {
            window["kind"] = .string("truncated")
            window["returnedRows"] = .int(rows.count)
            window["enforcedLimit"] = .int(Int(pageLimit))
            window["reason"] = .string("byte-limit")
        } else {
            window["kind"] = .string("page")
            window["offset"] = .int(Int(pageOffset))
            window["limit"] = .int(Int(pageLimit))
            window["hasMore"] = .bool(hasMore)
            window["returnedRows"] = .int(rows.count)
        }
        var result = WireObject()
        result["requestId"] = .string(requestId)
        result["startedAt"] = .string(startedAt)
        result["completedAt"] = .string(AnalysisFinancialDatasets.nowISO(session))
        result["executor"] = .string(executorName)
        result["rows"] = .array(rows.map(WireValue.object))
        result["columns"] = .array(columns.map(WireValue.object))
        result["window"] = .object(window)
        result["byteLength"] = .int(byteLength)
        return result
    }

    /// Drops rows from the end until their JSON text fits `limit` bytes. Dropping a row takes its
    /// bytes and its comma off the total; measuring the rest again for each dropped row would
    /// make a page over the limit quadratic.
    static func dropRows(_ rows: inout [WireObject], over limit: Int) -> (byteLength: Int, truncated: Bool) {
        let count = rows.count
        var byteLength = WireValue.jsonByteCount(of: rows)
        while byteLength > limit, let dropped = rows.popLast() {
            byteLength -= dropped.jsonByteCount + (rows.isEmpty ? 0 : 1)
        }
        return (byteLength, rows.count < count)
    }

    private static func nonZeroOr(_ value: Double?, _ fallback: Double) -> Double {
        guard let value, value.isFinite, value != 0 else { return fallback }
        return value
    }

    /// `nanToZero(Number(value))`: absent reads as NaN, which is 0 here.
    private static func nanToZero(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 0 }
        return value
    }
}

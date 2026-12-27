import Foundation
import VisionNativeCore

/// `services/analysisPivotService.ts`: `executeAnalysisPivot` — every subtotal level
/// re-aggregates the complete filtered source, in SQL for the sandbox datasets and in
/// the canonical service for the financial ones, with the partition keys
/// (`currency`, `investment_id`) the percentages need and the coverage of the
/// levels the run read.
enum AnalysisPivot {
    /// A plain service Error: the pivot route maps it to `INVALID_ANALYSIS_REQUEST`.
    struct Failure: Error {
        let message: String
    }

    /// `executeAnalysisPivot(plan, config, requestId)` over the session.
    static func execute(
        _ session: BackendSession, plan: WireObject, config: WireObject?, requestId: String?  // lint:allow raw-id the analysis request and dataset ids the pivot reads
    ) throws -> WireObject {
        try prepare(session, plan: plan, config: config, requestId: requestId)()
    }

    /// `execute` up to where the database is no longer needed.
    static func prepare(
        _ session: BackendSession, plan: WireObject, config: WireObject?, requestId: String?  // lint:allow raw-id the analysis request and dataset ids the pivot reads
    ) throws -> AnalysisExecutor.Prepared {
        let datasetId = plan["datasetId"]?.stringValue ?? ""
        func list(_ value: WireValue?) -> [String] {
            value?.arrayValue?.compactMap(\.stringValue) ?? []
        }
        func dedupe(_ values: [String]) -> [String] {
            var out: [String] = []
            for value in values where !out.contains(value) { out.append(value) }
            return out
        }
        let rows = dedupe(list(config?["rows"]))
        let columns = dedupe(list(config?["columns"]))
        let configuredValues = config?["values"]?.arrayValue
        let measures = dedupe(configuredValues != nil ? list(config?["values"]) : list(plan["measures"]))
        if rows.count > 3 || columns.count > 3 || measures.isEmpty || measures.count > 8 {
            throw Failure(message: "Pivot permits up to three row/column levels and eight measures")
        }
        if rows.contains(where: columns.contains) {
            throw Failure(message: "Pivot axes must be distinct")
        }
        var filters: [WireValue] = plan["filters"]?.arrayValue ?? []
        filters += config?["filters"]?.arrayValue ?? []
        var partitions: [String] = []
        let currencyFixed = filters.contains { filter in
            filter.objectValue?["fieldId"]?.stringValue == "currency"  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
                && filter.objectValue?["operator"]?.stringValue == "eq"  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
        }
        if !currencyFixed && (datasetId != "accounts" || rows.contains("currency") || columns.contains("currency")) {
            partitions.append("currency")
        }
        let instrumentFixed = filters.contains { filter in
            filter.objectValue?["fieldId"]?.stringValue == "investment_id"  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
                && filter.objectValue?["operator"]?.stringValue == "eq"  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
        }
        let unitsPartition =
            (datasetId == "holdings" && measures.contains("sum_units"))  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
            || (["positions", "cost-basis"].contains(datasetId) && measures.contains { $0.hasSuffix("_total_units") })
        if unitsPartition && !instrumentFixed {
            partitions.append("investment_id")
        }
        let catalogHasCurrency = hasCurrencyField(datasetId)
        if !catalogHasCurrency, let index = partitions.firstIndex(of: "currency") {
            partitions.remove(at: index)
        }
        guard let requestId, matchesPivotRequestId(requestId) else {
            throw Failure(message: "Invalid pivot request ID")
        }
        let financial = AnalysisFinancialDatasets.isFinancialDataset(datasetId)
        var levels: [Level] = []
        var totalRows = 0
        var unavailableRows = 0
        var financialComplete = true
        var compiledLevels: [CompiledLevel] = []
        let source = AnalysisFinancialDatasets.SharedSource()
        for r in 0...rows.count {
            for c in 0...columns.count {
                var groups: [String] = []
                for id in rows.prefix(r) + columns.prefix(c) + partitions where !groups.contains(id) {
                    groups.append(id)
                }
                var levelPlan = plan
                levelPlan["filters"] = .array(filters)
                levelPlan["groups"] = .array(groups.map(WireValue.string))
                levelPlan["fields"] = .array(groups.map(WireValue.string))
                levelPlan["measures"] = .array(measures.map(WireValue.string))
                levelPlan["orderBy"] = .array([])
                levelPlan["limit"] = .int(1000)
                if !financial {
                    compiledLevels.append((r, c, groups, try VisualCompiler.compile(.object(levelPlan))))
                    continue
                }
                let result = try AnalysisFinancialDatasets.execute(
                    session, plan: levelPlan, requestId: "\(requestId)-\(r)-\(c)", offset: 0, limit: 1000,
                    shared: source)
                let window = result["window"]?.objectValue
                if window?["kind"]?.stringValue != "page" || window?["hasMore"] == .bool(true)
                    || (window?["offset"]?.wireNumber ?? 0) != 0
                {
                    throw Failure(message: "Pivot exceeds the complete-output limit; narrow its filters")
                }
                let coverage = result["coverage"]?.objectValue
                financialComplete =
                    financialComplete && coverage?["status"]?.stringValue != "partial"
                unavailableRows = max(
                    unavailableRows, Int(coverage?["unavailableRows"]?.wireNumber ?? 0))
                totalRows += result["rows"]?.arrayValue?.count ?? 0
                if totalRows > 4000 {
                    throw Failure(message: "Pivot exceeds 4,000 rows across its hierarchy; narrow its filters")
                }
                levels.append((r, c, groups, result["declaredColumns"] ?? .array([]), result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []))
            }
        }
        var statement: AnalysisExecutor.Prepared?
        if !financial {
            let fields = dedupe(rows + columns + partitions)
            func quote(_ id: String) -> String { "\"\(id.replacingOccurrences(of: "\"", with: "\"\""))\"" }
            let sql = compiledLevels
                .map { level in
                    let selected =
                        fields.map { id in
                            level.groups.contains(id) ? quote(id) : "NULL AS \(quote(id))"
                        } + measures.map(quote) + [
                            "\(level.rowDepth) AS \"__row_depth\"", "\(level.columnDepth) AS \"__column_depth\"",
                        ]
                    return "SELECT \(selected.joined(separator: ", ")) FROM (\(level.compiled.sql)) AS pivot_level"
                }
                .joined(separator: " UNION ALL ")
            guard let baseLevel = compiledLevels.first else {
                throw Failure(message: "Pivot compiled no levels")
            }
            var request = AnalysisExecutor.Request(
                requestId: requestId, sql: sql, values: baseLevel.compiled.values,
                datasetIds: baseLevel.compiled.datasetIds)
            request.limit = 1000
            request.offset = 0
            statement = try AnalysisExecutor.prepare(session, request)
        }
        let coverage = Coverage(
            financial: financial, complete: financialComplete, unavailableRows: unavailableRows, rows: totalRows)
        return { [statement, levels, compiledLevels, partitions] in
            var (levels, coverage) = (levels, coverage)
            if let statement {
                let result = try statement()
                coverage.rows = result["rows"]?.arrayValue?.count ?? 0
                levels = try splitLevels(result, compiledLevels, measures: measures)
            }
            return try answer(
                levels, coverage, partitions: partitions, rows: rows, columns: columns, measures: measures,
                filters: config?["filters"]?.arrayValue ?? [])
        }
    }

    /// One subtotal level: its depth on each axis, its groups and its rows.
    private typealias Level = (rowDepth: Int, columnDepth: Int, groups: [String], columns: WireValue, rows: [WireObject])
    private typealias CompiledLevel = (rowDepth: Int, columnDepth: Int, groups: [String], compiled: VisualCompiler.Compiled)

    /// How much of the filtered source the levels cover.
    private struct Coverage {
        let financial: Bool
        let complete: Bool
        let unavailableRows: Int
        var rows: Int
    }

    /// The rows of the one statement that reads every level, by level.
    private static func splitLevels(
        _ result: WireObject, _ compiledLevels: [CompiledLevel], measures: [String]
    ) throws -> [Level] {
        let window = result["window"]?.objectValue
        if window?["kind"]?.stringValue != "page" || window?["hasMore"] == .bool(true)
            || (window?["offset"]?.wireNumber ?? 0) != 0
        {
            throw Failure(message: "Pivot exceeds the complete-output limit; narrow its filters")
        }
        let resultRows = result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        return compiledLevels.map { level in
            var levelRows: [WireObject] = []
            for row in resultRows
            where row["__row_depth"]?.wireNumber == Double(level.rowDepth)
                && row["__column_depth"]?.wireNumber == Double(level.columnDepth) {
                var projected = WireObject()
                for id in level.groups + measures {
                    if let value = row[id] { projected[id] = value }
                }
                levelRows.append(projected)
            }
            return (level.rowDepth, level.columnDepth, level.groups, WireValue(.array(level.compiled.columns)), levelRows)
        }
    }

    /// The pivot's answer: every level with its share of the totals, and the coverage.
    private static func answer(
        _ levels: [Level], _ coverage: Coverage, partitions: [String], rows: [String], columns: [String],
        measures: [String], filters: [WireValue]
    ) throws -> WireObject {
        guard let totalsLevel = levels.first else {
            throw Failure(message: "Pivot produced no levels")
        }
        let totals = totalsLevel.rows
        var levelValues: [WireValue] = []
        for level in levels {
            var rowsOut: [WireValue] = []
            for row in level.rows {
                let total = totals.first { candidate in
                    partitions.allSatisfy { candidate[$0] == row[$0] }
                }
                var percentages = WireObject()
                for id in measures {
                    let cell = row[id] ?? .null
                    let denominator = total?[id] ?? .null
                    if cell == .null || denominator == .null || cellDecimal(denominator).eq(.zero) {
                        percentages[id] = .null
                    } else {
                        percentages[id] = .string(((try? cellDecimal(cell).dividedBy(cellDecimal(denominator))) ?? .zero).description)
                    }
                }
                var withPercentages = row
                withPercentages["__percentages"] = .object(percentages)
                rowsOut.append(.object(withPercentages))
            }
            levelValues.append(
                .object(
                    WireObject([
                        ("rowDepth", .int(level.rowDepth)),
                        ("columnDepth", .int(level.columnDepth)),
                        ("groups", .array(level.groups.map(WireValue.string))),
                        ("columns", level.columns),
                        ("rows", .array(rowsOut)),
                    ])))
        }
        var data = WireObject()
        data["levels"] = .array(levelValues)
        data["partitions"] = .array(partitions.map(WireValue.string))
        data["config"] = .object(
            WireObject([
                ("rows", .array(rows.map(WireValue.string))),
                ("columns", .array(columns.map(WireValue.string))),
                ("values", .array(measures.map(WireValue.string))),
                ("filters", .array(filters)),
            ]))
        data["coverage"] = .object(
            WireObject([
                ("complete", .bool(coverage.complete)),
                ("financialComplete", .bool(coverage.complete)),
                ("unavailableRows", .int(coverage.unavailableRows)),
                ("rows", .int(coverage.rows)),
                ("population", .string("complete filtered source")),
                ("maxRows", .int(coverage.financial ? 4000 : 1000)),
                ("snapshot", .string(coverage.financial ? "one canonical source snapshot" : "one SQLite statement")),
            ]))
        return data
    }

    /// `new Decimal(value)`: a result cell, numeric string or number.
    private static func cellDecimal(_ value: WireValue) -> PrecisionDecimal {
        switch value {
        case .number(let number): return (try? PrecisionDecimal(number)) ?? .zero
        case .string(let text): return (try? PrecisionDecimal.from(text)) ?? .zero
        case .null, .bool, .array, .object: return .zero
        }
    }

    /// `/^[A-Za-z0-9_-]{8,110}$/`.
    private static func matchesPivotRequestId(_ value: String) -> Bool {
        value.count >= 8 && value.count <= 110
            && value.allSatisfy {
                ($0.isLetter && $0.isASCII) || ($0.isNumber && $0.isASCII) || $0 == "_" || $0 == "-"  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
            }
    }

    /// The catalog dataset's field ids: whether the `currency` partition key exists.
    private static func hasCurrencyField(_ datasetId: String) -> Bool {  // lint:allow raw-id the analysis request and dataset ids the pivot reads
        if let financial = AnalysisCatalogArea.financialDatasetColumns[datasetId] {
            return financial.fields.contains { $0.id == "currency" }  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
        }
        if let dataset = AnalysisCatalogArea.datasets.first(where: { $0.id == datasetId })?.dataset {
            return dataset.fields.contains { $0.0 == "currency" }  // lint:allow string-literal-compare the TypeScript pivot service's own dataset, filter and measure spellings
        }
        return false
    }
}

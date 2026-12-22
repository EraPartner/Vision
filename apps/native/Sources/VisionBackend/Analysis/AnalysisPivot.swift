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
        var levels: [(rowDepth: Int, columnDepth: Int, groups: [String], columns: WireValue, rows: [WireObject])] = []
        var totalRows = 0
        var unavailableRows = 0
        var financialComplete = true
        var compiledLevels: [(rowDepth: Int, columnDepth: Int, groups: [String], compiled: VisualCompiler.Compiled)] = []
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
            let result = try AnalysisExecutor.execute(session, request)
            let window = result["window"]?.objectValue
            if window?["kind"]?.stringValue != "page" || window?["hasMore"] == .bool(true)
                || (window?["offset"]?.wireNumber ?? 0) != 0
            {
                throw Failure(message: "Pivot exceeds the complete-output limit; narrow its filters")
            }
            totalRows = result["rows"]?.arrayValue?.count ?? 0
            let resultRows = result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
            for level in compiledLevels {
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
                levels.append((level.rowDepth, level.columnDepth, level.groups, toWireValue(.array(level.compiled.columns)), levelRows))
            }
        }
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
                ("filters", .array(config?["filters"]?.arrayValue ?? [])),
            ]))
        data["coverage"] = .object(
            WireObject([
                ("complete", .bool(financialComplete)),
                ("financialComplete", .bool(financialComplete)),
                ("unavailableRows", .int(unavailableRows)),
                ("rows", .int(totalRows)),
                ("population", .string("complete filtered source")),
                ("maxRows", .int(financial ? 4000 : 1000)),
                ("snapshot", .string(financial ? "one canonical source snapshot" : "one SQLite statement")),
            ]))
        return data
    }

    /// A compiled spec's JSONValue as the result the route answers carries.
    private static func toWireValue(_ value: JSONValue) -> WireValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .bool(flag)
        case .int(let number): return .number(Double(number))
        case .double(let number): return .number(number)
        case .string(let text): return .string(text)
        case .array(let items): return .array(items.map(toWireValue))
        case .object(let object):
            var out = WireObject()
            for (key, item) in object { out[key] = toWireValue(item) }
            return .object(out)
        }
    }

    /// `new Decimal(value)`: a result cell, numeric string or number.
    private static func cellDecimal(_ value: WireValue) -> PrecisionDecimal {
        switch value {
        case .number(let number): return (try? PrecisionDecimal(number)) ?? .zero
        case .string(let text): return (try? PrecisionDecimal.from(text)) ?? .zero
        default: return .zero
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

import Foundation
import CryptoKit
import VisionNativeCore

/// The extension engine's own rejection (`fail()`): the decorated error `inputError`
/// answers as `INVALID_ANALYSIS_EXTENSION`, a plain one (`code == nil`) as
/// `INVALID_ANALYSIS_REQUEST`.
struct AnalysisExtensionFailure: Error, Sendable {
    let code: String?
    let message: String

    static let invalid = "INVALID_ANALYSIS_EXTENSION"

    static func fail(_ message: String) -> AnalysisExtensionFailure {
        AnalysisExtensionFailure(code: invalid, message: message)
    }
}

/// The bounded deterministic analysis operations of `services/analysisExtensions.ts`
/// (ADR-270): `prepareAnalysisData` (the convert, lookup/merge, append, calculate,
/// unpivot and pivot steps), `compareAnalysisTime`, `runAnalysisScenarios`,
/// `buildAnalysisSensitivity` and `seekAnalysisGoal`. Rows, columns, steps and units
/// stay the JSON the request held, because the TypeScript operations read them
/// untyped; the formula model itself is the ported `AnalysisFormulaEngine`.
enum AnalysisExtensions {
    static let maximumRows = 1000
    static let maximumColumns = 128
    static let maximumBytes = 2 * 1024 * 1024
    static let numericTypes: Set<String> = ["decimal", "integer"]

    // MARK: - Shared helpers

    /// `fail()`.
    private static func fail(_ message: String) throws -> Never {
        throw AnalysisExtensionFailure.fail(message)
    }

    /// `present()`: an invariant only a Vision bug breaks, answered as a plain error.
    private static func present<T>(_ value: T?, _ what: String) throws -> T {
        guard let value else {
            throw AnalysisExtensionFailure(code: nil, message: "Analysis invariant broken: \(what) is missing")
        }
        return value
    }

    /// `valueText` of `services/valueText.ts`: the string form a message names a value in.
    static func valueText(_ value: WireValue) -> String {
        switch value {
        case .null: return "null"
        case .string(let text): return text
        case .bool, .number: return value.wireString
        case .array, .object: return value.jsonText
        }
    }

    /// `String(value)` for a value JSON holds.
    private static func coercedText(_ value: WireValue) -> String { value.wireString }

    /// `Buffer.byteLength(JSON.stringify(rows))`.
    private static func byteLength(_ rows: [WireObject]) -> Int {
        WireValue.array(rows.map(WireValue.object)).jsonText.utf8.count
    }

    /// `bounded`: the row, column and output limits every operation enforces.
    static func bounded(rows: [WireObject]?, columns: [WireObject]) throws {
        guard let rows, rows.count <= maximumRows, columns.count <= maximumColumns else {
            try fail("Analysis extensions allow at most 1000 rows and 128 columns")
        }
        if byteLength(rows) > maximumBytes { try fail("Analysis extension output exceeds 2 MiB") }
    }

    /// `boundedInput`: a step's input table, which must be present.
    private static func boundedInput(_ input: WireObject?) throws -> WireObject {
        try bounded(
            rows: input?["rows"]?.arrayValue?.compactMap(\.objectValue),
            columns: input?["columns"]?.arrayValue?.compactMap(\.objectValue) ?? [])
        if let input { return input }
        return try present(nil, "preparation input")
    }

    /// `population(complete)`.
    private static func population(_ complete: Bool) throws {
        if !complete { try fail("This operation requires the complete analysis result") }
    }

    /// `field`: the column `id` names, or the analysis error.
    static func field(_ columns: [WireObject], _ id: WireValue?) throws -> WireObject {
        let found = columns.first { $0["id"] == id }
        guard let found else {
            try fail("Unknown analysis column: \(id.map(coercedText) ?? "undefined")")
        }
        return found
    }

    /// The column `id` names, `id` being the string it always is in a valid request.
    static func field(_ columns: [WireObject], _ id: String) throws -> WireObject {
        try field(columns, .string(id))
    }

    /// `newField`: an output column's identifier must be valid and fresh.
    private static func newField(_ columns: [WireObject], _ id: WireValue?) throws {
        let text = id?.stringValue
        let valid = text.map { $0.wholeMatch(of: /[A-Za-z][A-Za-z0-9._:-]{0,127}/) != nil } ?? false
        if !valid || columns.contains(where: { $0["id"] == id }) {
            try fail("New column identifier is invalid or already exists: \(id.map(coercedText) ?? "undefined")")
        }
    }

    /// `cellDecimal`: untyped cells go straight to `new Decimal`.
    static func cellDecimal(_ value: WireValue?) throws -> PrecisionDecimal? {
        guard let value, value != .null else { return nil }
        switch value {
        case .string(let text):
            if text.isEmpty { return nil }
            if case .finite(let decimal) = PrecisionDecimal.parse(text) { return decimal }
        case .number(let number):
            if let decimal = try? PrecisionDecimal(number) { return decimal }
        case .null, .bool, .array, .object: break
        }
        throw AnalysisExtensionFailure(code: nil, message: "[DecimalError] Invalid argument: \(valueText(value))")
    }

    /// `scalar`: the conversion a `convert` step, an append or a key build applies.
    static func scalar(_ value: WireValue?, _ type: String) throws -> WireValue {
        if value == nil || value == .null || value == .string("") { return .null }
        let value = value ?? .null
        if type == "string" || type == "currency" { return .string(valueText(value)) }  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        if type == "boolean" {  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            switch value {
            case .bool(let flag): return .bool(flag)
            case .string("true"): return .bool(true)
            case .string("false"): return .bool(false)
            case .number(let number):
                if number == 1 { return .bool(true) }
                if number == 0 { return .bool(false) }
            default: break
            }
            try fail("Cannot convert \(valueText(value)) to boolean")
        }
        if type == "date" {  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            let raw = valueText(value)
            if let date = CalendarDate(raw), date.text == raw { return .string(raw) }
            try fail("Cannot convert \(raw) to date")
        }
        if numericTypes.contains(type) {
            guard let result = try cellDecimal(value) else { return .null }
            if type == "integer" && !result.isInteger {  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
                try fail("Cannot convert \(valueText(value)) to integer")
            }
            if type == "integer" && result.abs.gt(PrecisionDecimal(9_007_199_254_740_991)) {  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
                try fail("Integer exceeds the safe integer range")
            }
            if type == "integer" { return .number(result.toNumber) }  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            return .string(result.toFixed)
        }
        try fail("Unsupported conversion type: \(type)")
    }

    /// A row or label key compared scalar by scalar, as JavaScript compares strings: Swift's
    /// `String` equality would join two Unicode spellings of one label, such as `Café` written
    /// precomposed and with a combining accent (Astra audit-102 #24).
    struct ExactKey: Hashable, Sendable {
        let scalars: [Unicode.Scalar]
        init(_ text: String) { scalars = Array(text.unicodeScalars) }
    }

    /// `key`: the JSON string that identifies a row across a join or a grouping.
    private static func key(_ row: WireObject, _ ids: [String], _ columns: [WireObject]) throws -> ExactKey {
        let items = try ids.map { id -> WireValue in
            let type = try field(columns, id)["type"]?.stringValue ?? "undefined"
            let value = try scalar(row[id], type)
            if value == .null { return .null }
            if numericTypes.contains(type), let decimal = try cellDecimal(value) {
                return .string(decimal.wireString)
            }
            return value
        }
        return ExactKey(WireValue.array(items).jsonText)
    }

    /// A unit field read the untyped way the TypeScript operations read it.
    private static func unit(_ column: WireObject) -> WireObject? { column["unit"]?.objectValue }

    private static func unitField(_ unit: WireObject?, _ field: String) -> WireValue? { unit?[field] }

    /// The distinct non-empty currencies of `row.currency`, the `filter(Boolean)` set.
    private static func distinctCurrencies(_ rows: [WireObject]) -> Set<String> {
        Set(rows.compactMap { row -> String? in
            guard case .string(let text)? = row["currency"] else { return nil }
            return text.isEmpty ? nil : text
        })
    }

    /// `requireUnits`: aggregations keep money and quantity provenance separable.
    static func requireUnits(
        _ rows: [WireObject], _ columns: [WireObject], _ groups: [String], _ measureIds: [String]
    ) throws {
        if columns.contains(where: { $0["id"] == .string("currency") }), !groups.contains("currency"),
            distinctCurrencies(rows).count > 1 {
            try fail("Aggregation requires currency separation")
        }
        if columns.contains(where: { $0["id"] == .string("investment_id") }),
            !groups.contains("investment_id"),
            measureIds.contains(where: { id in
                id.contains("units")
                    || (try? unitField(unit(field(columns, id)), "kind")) == .string("quantity")
            }),
            Set(
                rows.compactMap { $0["investment_id"] }.filter { $0 != .null }.map(\.wireString)
            ).count > 1 {
            try fail("Unit quantities require investment separation")
        }
        for id in measureIds {
            let column = try field(columns, id)
            let unit = self.unit(column)
            if unitField(unit, "kind") == .string("money"),
                unitField(unit, "currency") == nil || unitField(unit, "currency") == .null {
                let scope = unitField(unit, "currencyColumn")?.stringValue ?? "currency"
                let values = rows.map { $0[scope] }
                let everyKnown = values.allSatisfy { value in
                    guard case .string(let text)? = value else { return false }
                    return text.wholeMatch(of: /[A-Z]{3}/) != nil
                }
                if !everyKnown
                    || (!groups.contains(scope) && Set(values.map { $0?.stringValue ?? "" }).count != 1) {
                    try fail("Money aggregation requires resolved currency provenance")
                }
            }
            if unitField(unit, "kind") == .string("quantity"),
                unitField(unit, "instrumentId") == nil || unitField(unit, "instrumentId") == .null {
                let scope = unitField(unit, "instrumentColumn")?.stringValue ?? "investment_id"
                let values = rows.map { $0[scope] }
                if values.contains(where: { $0 == nil || $0 == .null })
                    || (!groups.contains(scope) && Set(values.map { ($0 ?? .null).wireString }).count != 1) {
                    try fail("Quantity aggregation requires one instrument or instrument grouping")
                }
            }
        }
    }

    /// `scopedColumn`: an output measure resolves the scope its unit omits.
    static func scopedColumn(
        _ column: WireObject, _ sourceRows: [WireObject], _ retainedColumns: [String]
    ) throws -> WireObject {
        guard let unit = unit(column) else { return column }
        if unitField(unit, "kind") == .string("money"),
            unitField(unit, "currency") == nil || unitField(unit, "currency") == .null {
            let scope = unitField(unit, "currencyColumn")?.stringValue ?? "currency"
            if retainedColumns.contains(scope) { return column }
            let values = sourceRows.map { $0[scope] }
            let everyKnown = values.allSatisfy { value in
                guard case .string(let text)? = value else { return false }
                return text.wholeMatch(of: /[A-Z]{3}/) != nil
            }
            if values.isEmpty || !everyKnown || Set(values.map { $0?.stringValue ?? "" }).count != 1 {
                try fail("Output money unit cannot resolve its omitted currency scope")
            }
            var resolved = unit
            resolved["currencyColumn"] = nil
            resolved["currencyParameterId"] = nil
            resolved["currency"] = values[0] ?? .null
            var column = column
            column["unit"] = .object(resolved)
            return column
        }
        if unitField(unit, "kind") == .string("quantity"),
            unitField(unit, "instrumentId") == nil || unitField(unit, "instrumentId") == .null {
            let scope = unitField(unit, "instrumentColumn")?.stringValue ?? "investment_id"
            if retainedColumns.contains(scope) {
                var scoped = unit
                scoped["instrumentColumn"] = .string(scope)
                var column = column
                column["unit"] = .object(scoped)
                return column
            }
            let values = sourceRows.map { $0[scope] }
            if values.isEmpty || values.contains(where: { $0 == nil || $0 == .null })
                || Set(values.map { ($0 ?? .null).wireString }).count != 1 {
                try fail("Output quantity unit cannot resolve its omitted instrument scope")
            }
            var resolved = unit
            resolved["instrumentColumn"] = nil
            resolved["instrumentId"] = .string((values[0] ?? .null).wireString)
            var column = column
            column["unit"] = .object(resolved)
            return column
        }
        return column
    }

    /// `result`: the shape every prepare, time and sensitivity answer shares.
    private static func result(
        rows: [WireObject], columns: [WireObject], lineage: [WireValue],
        coverage: [(String, WireValue)] = [], errors: [WireObject] = []
    ) throws -> WireObject {
        try bounded(rows: rows, columns: columns)
        var coverageObject = WireObject([("complete", .bool(true)), ("returnedRows", .int(rows.count))])
        for (key, value) in coverage { coverageObject[key] = value }
        return WireObject([
            ("rows", .array(rows.map(WireValue.object))),
            ("columns", .array(columns.map(WireValue.object))),
            ("lineage", .array(lineage)),
            ("coverage", .object(coverageObject)),
            ("errors", .array(errors.map(WireValue.object))),
        ])
    }

    private static func errorObject(_ pairs: [(String, WireValue)]) -> WireObject { WireObject(pairs) }

    // MARK: - Prepare

    private static let stepTypes: Set<String> = [
        "convert", "lookup", "merge", "append", "calculate", "unpivot", "pivot",
    ]

    /// The request's `steps`: absent is none; anything but an array of step objects is
    /// refused, as the TypeScript `Array.isArray` check and step-type check do, rather than run
    /// as no steps (Astra audit-102 #27).
    static func preparationSteps(_ value: WireValue?) throws -> [WireObject] {
        guard let value else { return [] }
        guard let items = value.arrayValue else { try fail("At most 32 preparation steps are allowed") }
        return try items.map { item in
            guard let step = item.objectValue else { try fail("Unsupported preparation step: undefined") }
            return step
        }
    }

    /// `prepareAnalysisData`.
    static func prepare(
        rows: [WireObject], columns: [WireObject], complete: Bool, steps: [WireObject]
    ) throws -> WireObject {
        try bounded(rows: rows, columns: columns)
        if steps.count > 32 { try fail("At most 32 preparation steps are allowed") }
        var data = rows
        var schema = columns
        var lineage: [WireValue] = []
        var errors: [WireObject] = []
        for (index, step) in steps.enumerated() {
            let before = data.count
            let typeName = step["type"].map(coercedText) ?? "undefined"
            guard stepTypes.contains(typeName) else {
                try fail("Unsupported preparation step: \(typeName)")
            }
            var unmatchedRows = 0
            switch typeName {
            case "convert": try convert(step, into: &data, &schema, index, &errors)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            case "lookup", "merge":  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
                unmatchedRows = try lookup(step, data: &data, schema: &schema)
            case "append": try append(step, complete: complete, data: &data, schema: schema)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            case "calculate":  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
                try calculate(step, data: &data, schema: &schema, complete: complete, index: index, &errors)
            case "unpivot": try unpivot(step, complete: complete, data: &data, schema: &schema)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            default: try pivot(step, complete: complete, data: &data, schema: &schema, index: index, &errors)
            }
            try bounded(rows: data, columns: schema)
            var entry = WireObject()
            if let input = step["input"] {
                entry["sourceHash"] = .string(
                    SHA256.hash(data: Data(input.jsonText.utf8))
                        .map { String(format: "%02x", $0) }.joined())
            }
            entry["stepIndex"] = .int(index)
            entry["type"] = .string(typeName)
            entry["inputRows"] = .int(before)
            entry["outputRows"] = .int(data.count)
            entry["unmatchedRows"] = .int(unmatchedRows)
            if typeName == "merge" || typeName == "lookup" { entry["cardinality"] = .string("many-to-one") }  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            lineage.append(.object(entry))
        }
        return try result(
            rows: data, columns: schema, lineage: lineage,
            coverage: [("complete", .bool(complete && errors.isEmpty))], errors: errors)
    }

    /// A `convert` step: `scalar` per row, or a recorded error with `onError: "null"`.
    private static func convert(
        _ step: WireObject, into data: inout [WireObject], _ schema: inout [WireObject],
        _ index: Int, _ errors: inout [WireObject]
    ) throws {
        let columnId = step["columnId"]
        let columnKey = columnId?.stringValue ?? "undefined"
        _ = try field(schema, columnId)
        let targetType = step["targetType"]?.stringValue ?? "undefined"
        guard ["string", "currency", "decimal", "integer", "date", "boolean"].contains(targetType) else {
            try fail("Unsupported conversion type")
        }
        let soft = step["onError"]?.stringValue == "null"  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        var converted: [WireObject] = []
        for (rowIndex, row) in data.enumerated() {
            do {
                var row = row
                row[columnKey] = try scalar(row[columnKey], targetType)
                converted.append(row)
            } catch let failure as AnalysisExtensionFailure {
                if !soft { throw failure }
                errors.append(errorObject([
                    ("stepIndex", .int(index)), ("rowIndex", .int(rowIndex)),
                    ("columnId", columnId ?? .null), ("message", .string(failure.message)),
                ]))
                var row = row
                row[columnKey] = .null
                converted.append(row)
            }
        }
        data = converted
        let unit = schema.first { $0["id"] == columnId }?["unit"]
        schema = schema.map { column in
            guard column["id"] == columnId else { return column }
            var rest = column
            rest["unit"] = nil
            rest["type"] = .string(targetType)
            rest["nullable"] = .bool(true)
            if targetType == "decimal", unit != nil, unit != .null { rest["unit"] = unit }  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            return rest
        }
    }

    /// A `lookup` or `merge` step: the joined columns, and the unmatched rows counted.
    private static func lookup(
        _ step: WireObject, data: inout [WireObject], schema: inout [WireObject]
    ) throws -> Int {
        let input = try boundedInput(step["input"]?.objectValue)
        let inputRows = input["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let inputColumns = input["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
        // Every key must be a column id: a dropped key would join on part of a compound key
        // and give one account's value to another (Astra audit-102 #23).
        func keyList(_ list: [WireValue]?) throws -> [String]? {
            guard let list else { return nil }
            let ids = list.compactMap(\.stringValue)
            if ids.count != list.count { try fail("Lookup keys must be column ids") }
            return ids
        }
        let left = try keyList(step["keys"]?.arrayValue)
            ?? [step["resultColumn"]?.stringValue ?? "undefined"]
        let right = try keyList(step["inputKeys"]?.arrayValue)
            ?? [step["inputColumn"]?.stringValue ?? "undefined"]
        if left.isEmpty || left.count != right.count || left.count > 8 {
            try fail("Lookup requires one to eight corresponding keys")
        }
        for (i, id) in left.enumerated() {
            let a = try field(schema, id)
            let b = try field(inputColumns, right[i])
            let aType = a["type"]?.stringValue ?? "undefined"
            let bType = b["type"]?.stringValue ?? "undefined"
            if aType != bType, !(numericTypes.contains(aType) && numericTypes.contains(bType)) {
                try fail("Lookup key types do not match")
            }
        }
        var lookup: [ExactKey: WireObject] = [:]
        for row in inputRows {
            if right.contains(where: { row[$0] == nil || row[$0] == .null }) { continue }
            let match = try key(row, right, inputColumns)
            if lookup[match] != nil { try fail("Lookup would multiply rows: duplicate input key") }
            lookup[match] = row
        }
        let bindings: [(inputId: String, outputId: String)]  // lint:allow raw-id the TypeScript lookup bindings' own column identifiers
        if let columns = step["columns"]?.arrayValue?.compactMap(\.objectValue) {
            // A binding without both ids is refused, not dropped (Astra audit-102 #25).
            bindings = try columns.map { binding in
                guard let inputId = binding["inputId"]?.stringValue,
                    let outputId = binding["outputId"]?.stringValue
                else { try fail("Lookup columns require inputId and outputId") }
                return (inputId, outputId)
            }
        } else {
            // `step.prefix || "input"`.
            let prefix = step["prefix"].isTruthy ? (step["prefix"] ?? .null).wireString : "input"
            bindings = inputColumns
                .filter { column in !right.contains(column["id"]?.stringValue ?? "") }
                .map { $0["id"]?.stringValue ?? "undefined" }
                .map { inputId in (inputId: inputId, outputId: "\(prefix).\(inputId)") }
        }
        // `new Map(...)`: a repeated input id keeps its last output id.
        let outputBindings = [String: String](
            bindings.map { ($0.inputId, $0.outputId) }, uniquingKeysWith: { _, last in last })
        for binding in bindings {
            let sourceColumn = try field(inputColumns, binding.inputId)
            var unit = self.unit(sourceColumn)
            for scope in ["currencyColumn", "instrumentColumn"] {
                guard let scoped = unit?[scope] else { continue }
                guard let mapped = outputBindings[scoped.wireString] else {
                    try fail("Lookup unit binding requires importing \(scoped.wireString)")
                }
                unit?[scope] = .string(mapped)
            }
            try newField(schema, .string(binding.outputId))
            var column = sourceColumn
            column["id"] = .string(binding.outputId)
            if let unit { column["unit"] = .object(unit) }
            column["nullable"] = .bool(true)
            schema.append(column)
        }
        var unmatchedRows = 0
        var joined: [WireObject] = []
        for row in data {
            let match: WireObject?
            if left.contains(where: { row[$0] == nil || row[$0] == .null }) {
                match = nil
            } else {
                match = lookup[try key(row, left, schema)]
            }
            if match == nil { unmatchedRows += 1 }
            var row = row
            for binding in bindings {
                row[binding.outputId] = match?[binding.inputId] ?? .null
            }
            joined.append(row)
        }
        data = joined
        if step["requireMatch"]?.boolValue == true, unmatchedRows > 0 {
            try fail("Lookup has \(unmatchedRows) unmatched rows")
        }
        return unmatchedRows
    }

    /// An `append` step: rows coerced into the existing schema.
    private static func append(
        _ step: WireObject, complete: Bool, data: inout [WireObject], schema: [WireObject]
    ) throws {
        try population(complete)
        let input = try boundedInput(step["input"]?.objectValue)
        // A row that is not an object fails the step instead of being skipped (Astra
        // audit-102 #26).
        let rawRows = input["rows"]?.arrayValue ?? []
        let inputRows = rawRows.compactMap(\.objectValue)
        if inputRows.count != rawRows.count { try fail("Append input rows must be objects") }
        let inputColumns = input["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let matches = schema.count == inputColumns.count && schema.allSatisfy { column in
            guard let source = try? field(inputColumns, column["id"]) else { return false }
            return source["type"] == column["type"]
                && (source["unit"] ?? .null).jsonText == (column["unit"] ?? .null).jsonText
        }
        if !matches { try fail("Append requires matching column identifiers and types") }
        for row in inputRows {
            var appended = WireObject()
            for column in schema {
                appended[column["id"]?.stringValue ?? "undefined"] =
                    try scalar(row[column["id"]?.stringValue ?? "undefined"], column["type"]?.stringValue ?? "")
            }
            data.append(appended)
        }
    }

    /// A `calculate` step: one row-scope formula over the data so far.
    private static func calculate(
        _ step: WireObject, data: inout [WireObject], schema: inout [WireObject], complete: Bool,
        index: Int, _ errors: inout [WireObject]
    ) throws {
        let formula = step["formula"]?.objectValue
        try newField(schema, formula?["id"])
        guard formula?["scope"]?.stringValue == "row" else {  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            try fail("Preparation calculations must have row scope")
        }
        var request = AnalysisFormulaRequest(rows: data)
        request.formulas = [formula!]  // lint:allow force-unwrap the guard above established the formula
        request.columns = schema
        request.assumptions = step["assumptions"]?.objectValue ?? WireObject()
        request.inputComplete = complete
        let calculated = try AnalysisFormulaEngine.evaluate(request)
        data = calculated.rows
        for issue in calculated.errors {
            errors.append(errorObject([("stepIndex", .int(index))] + issue.jsonValue.objectValue!.entries))  // lint:allow force-unwrap the engine's jsonValue builds an object
        }
        var column = WireObject()
        column["id"] = formula?["id"] ?? .null
        column["label"] = formula?["label"].flatMap { $0 == .null ? nil : $0 } ?? formula?["id"] ?? .null
        column["type"] = formula?["resultType"].flatMap { $0 == .null ? nil : $0 } ?? .string("decimal")
        column["nullable"] = .bool(true)
        if let unit = calculated.formulaUnits.first(where: { $0.name == formula?["id"]?.stringValue })?.unit {
            column["unit"] = .object(unit.fields)
        }
        schema.append(column)
    }

    /// An `unpivot` step: the value columns become name/value rows.
    private static func unpivot(
        _ step: WireObject, complete: Bool, data: inout [WireObject], schema: inout [WireObject]
    ) throws {
        try population(complete)
        let ids = step["columnIds"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let nameColumn = step["nameColumn"]?.stringValue ?? "variable"
        let valueColumn = step["valueColumn"]?.stringValue ?? "value"
        if ids.isEmpty || Set(ids).count != ids.count {
            try fail("Unpivot requires distinct value columns")
        }
        if nameColumn == valueColumn { try fail("Unpivot name and value columns must differ") }
        let valueSchema = try field(schema, ids[0])
        for id in ids {
            let column = try field(schema, id)
            if column["type"] != valueSchema["type"]
                || (column["unit"] ?? .null).jsonText != (valueSchema["unit"] ?? .null).jsonText {
                try fail("Unpivot value columns must have matching types and units")
            }
        }
        try newField(schema, .string(nameColumn))
        try newField(schema, .string(valueColumn))
        var unpivoted: [WireObject] = []
        for row in data {
            for id in ids {
                var spread = WireObject()
                for (name, value) in row.entries where !ids.contains(name) { spread[name] = value }
                spread[nameColumn] = .string(id)
                spread[valueColumn] = row[id] ?? .null
                unpivoted.append(spread)
            }
        }
        data = unpivoted
        schema =
            schema.filter { column in !ids.contains(column["id"]?.stringValue ?? "") }
            + [
                WireObject([
                    ("id", .string(nameColumn)), ("label", .string("Variable")), ("type", .string("string")),
                ]),
                labelled(valueSchema, id: valueColumn, label: "Value"),
            ]
    }

    /// `{ ...column, id: id, label: label }` keeping the column's own key order.
    private static func labelled(_ column: WireObject, id: String, label: String) -> WireObject {
        var column = column
        column["id"] = .string(id)
        column["label"] = .string(label)
        return column
    }

    /// A `pivot` step: the categories of the name column become measures.
    private static func pivot(
        _ step: WireObject, complete: Bool, data: inout [WireObject], schema: inout [WireObject],
        index: Int, _ errors: inout [WireObject]
    ) throws {
        try population(complete)
        let groups = step["groupColumns"]?.arrayValue?.compactMap(\.stringValue) ?? []
        for id in groups { _ = try field(schema, id) }
        _ = try field(schema, step["nameColumn"])
        let measure = try field(schema, step["valueColumn"])
        // `step.aggregate || "sum"`: a falsy value is the default, any other non-string fails
        // the check below instead of becoming `sum` (Astra audit-102 #28).
        let aggregate = step["aggregate"].isTruthy ? (step["aggregate"]?.stringValue ?? "") : "sum"
        let isCount = aggregate == "count"  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        let valueColumn = step["valueColumn"]?.stringValue ?? "undefined"
        let nameColumn = step["nameColumn"]?.stringValue ?? "undefined"
        if !isCount { try requireUnits(data, schema, groups, [valueColumn]) }
        let scopedMeasure: WireObject
        if isCount {
            var column = measure
            column["type"] = .string("integer")
            column["unit"] = .object(WireObject([("kind", .string("count"))]))
            scopedMeasure = column
        } else {
            scopedMeasure = try scopedColumn(measure, data, groups)
        }
        if !numericTypes.contains(measure["type"]?.stringValue ?? "undefined")
            || !["sum", "count", "average", "min", "max"].contains(aggregate) {
            try fail("Pivot requires a numeric value and supported aggregation")
        }
        var categoryOrder: [ExactKey] = []
        var categoryLabels: [ExactKey: WireValue] = [:]
        for row in data {
            let value = row[nameColumn] ?? .null
            let categoryKey = ExactKey(value.jsonText)
            if categoryLabels[categoryKey] == nil {
                categoryOrder.append(categoryKey)
                categoryLabels[categoryKey] = value == .null ? .string("(missing)") : .string(valueText(value))
            }
        }
        if categoryOrder.count > 64 { try fail("Pivot supports at most 64 output categories") }
        if (0..<categoryOrder.count).contains(where: { groups.contains("pivot_\($0)") }) {
            try fail("Pivot output column conflicts with a retained group column")
        }
        var slotOrder: [ExactKey] = []
        var slots: [ExactKey: (row: WireObject, values: [ExactKey: [PrecisionDecimal?]])] = [:]
        for row in data {
            let groupKey = try key(row, groups, schema)
            if slots[groupKey] == nil {
                var group = WireObject()
                for id in groups { group[id] = row[id] ?? .null }
                slots[groupKey] = (group, [:])
                slotOrder.append(groupKey)
            }
            let category = ExactKey((row[nameColumn] ?? .null).jsonText)
            slots[groupKey]?.values[category, default: []].append(try cellDecimal(row[valueColumn]))
        }
        var pivoted: [WireObject] = []
        for groupKey in slotOrder {
            let slot = slots[groupKey]!  // lint:allow force-unwrap slotOrder holds inserted keys
            var row = slot.row
            for (i, categoryKey) in categoryOrder.enumerated() {
                let values = slot.values[categoryKey] ?? []
                if values.contains(where: { $0 == nil }) {
                    errors.append(errorObject([
                        ("stepIndex", .int(index)), ("columnId", .string(valueColumn)),
                        ("code", .string("MISSING_CONTRIBUTOR")),
                        (
                            "message",
                            .string("Pivot total withheld because a contributing value is missing")
                        ),
                    ]))
                }
                row["pivot_\(i)"] = try pivotValue(values, aggregate)
            }
            pivoted.append(row)
        }
        data = pivoted
        schema =
            schema.filter { groups.contains($0["id"]?.stringValue ?? "") }
            + categoryOrder.enumerated().map { i, categoryKey in
                var column = scopedMeasure
                column["id"] = .string("pivot_\(i)")
                column["label"] = categoryLabels[categoryKey] ?? .null
                column["nullable"] = .bool(true)
                return column
            }
    }

    /// The aggregate of one pivot slot's contributor values.
    private static func pivotValue(_ values: [PrecisionDecimal?], _ aggregate: String) throws -> WireValue {
        if values.isEmpty || values.contains(where: { $0 == nil }) { return .null }
        let present = values.compactMap { $0 }
        switch aggregate {
        case "count": return .string(String(values.count))  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        case "min": return .string(present.dropFirst().reduce(present[0], PrecisionDecimal.min).toFixed)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        case "max": return .string(present.dropFirst().reduce(present[0], PrecisionDecimal.max).toFixed)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        case "average": return .string(try PrecisionDecimal.sum(present).dividedBy(PrecisionDecimal(values.count)).toFixed)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        default: return .string(PrecisionDecimal.sum(present).toFixed)
        }
    }

    // MARK: - Time

    private static let buckets: Set<String> = ["day", "week", "month", "quarter", "year"]

    /// `compareAnalysisTime`.
    static func compareTime(
        _ body: WireObject, rows: [WireObject], columns: [WireObject], complete: Bool
    ) throws -> WireObject {
        try bounded(rows: rows, columns: columns)
        try population(complete)
        let dateColumn = body["dateColumn"]?.stringValue ?? "undefined"
        _ = try field(columns, dateColumn)
        let groupColumns = body["groupColumns"]?.arrayValue?.compactMap(\.stringValue) ?? []
        for id in groupColumns { _ = try field(columns, id) }
        let bucket = body["bucket"]?.stringValue ?? "month"
        let missing = body["missing"]?.stringValue ?? "null"
        // The destructuring default covers only an absent value (Astra audit-102 #28).
        let aggregation = body["aggregation"].map { $0.stringValue ?? "" } ?? "sum"
        let from = body["from"]?.stringValue
        let to = body["to"]?.stringValue
        let rolling = try jsonNumber(
            body["rollingWindow"], default: 3,
            orFail: "Invalid calendar comparison configuration")
        if !buckets.contains(bucket) || !["sum", "last", "average"].contains(aggregation)
            || !["null", "zero"].contains(missing) || !isInteger(rolling)
            || rolling < 1 || rolling > 366 {
            try fail("Invalid calendar comparison configuration")
        }
        let window = Int(rolling)
        guard let valueColumns = body["valueColumns"]?.arrayValue?.compactMap(\.stringValue),
            !valueColumns.isEmpty, valueColumns.count <= 16 else {
            try fail("Select one to sixteen time measures")
        }
        let generated = ["period_missing"]
            + valueColumns.flatMap { id in
                [
                    "previous", "yoy", "change", "change_percent", "yoy_change", "yoy_percent", "rolling_average",
                    "cumulative",
                ].map { "\(id)_\($0)" }
            }
        let selected = [dateColumn] + groupColumns + valueColumns
        if Set(selected).count != 1 + groupColumns.count + valueColumns.count {
            try fail("Calendar date, group and measure columns must be distinct")
        }
        if Set(generated).count != generated.count || generated.contains(where: selected.contains) {
            try fail("Calendar comparison output columns collide with selected columns")
        }
        for id in valueColumns {
            if !numericTypes.contains(try field(columns, id)["type"]?.stringValue ?? "undefined") {
                try fail("Time comparisons require numeric measures")
            }
        }
        for id in valueColumns {
            let column = try field(columns, id)
            if (column["aggregation"] == .string("last") || column["temporalKind"] == .string("stock")),
                aggregation != "last" {
                try fail("Stock/balance measures require last aggregation")
            }
        }
        for id in valueColumns {
            let required = try field(columns, id)["requiredTimeGroups"]?.arrayValue?.compactMap(\.stringValue) ?? []
            for group in required where !groupColumns.contains(group) {
                try fail("Time comparisons require grouping by \(group)")
            }
        }
        try requireUnits(rows, columns, groupColumns, valueColumns)

        var partitionOrder: [ExactKey] = []
        var partitions: [ExactKey: (group: WireObject, periods: [String: [String: [PrecisionDecimal?]]])] = [:]
        for row in sortedByDate(rows, dateColumn) {
            let partitionKey = try key(row, groupColumns, columns)
            if partitions[partitionKey] == nil {
                var group = WireObject()
                for id in groupColumns { group[id] = row[id] ?? .null }
                partitions[partitionKey] = (group, [:])
                partitionOrder.append(partitionKey)
            }
            let period = try bucketDate(row[dateColumn] ?? .null, bucket).text
            if partitions[partitionKey]?.periods[period] == nil {
                partitions[partitionKey]?.periods[period] = [String: [PrecisionDecimal?]](
                    valueColumns.map { ($0, []) }, uniquingKeysWith: { first, _ in first })
            }
            for id in valueColumns {
                partitions[partitionKey]?.periods[period]?[id]?.append(try cellDecimal(row[id]))
            }
        }
        if partitions.isEmpty && groupColumns.isEmpty && from != nil && to != nil {
            partitions[ExactKey("[]")] = (WireObject(), [:])
            partitionOrder.append(ExactKey("[]"))
        }
        var output: [WireObject] = []
        var errors: [WireObject] = []
        var missingPeriods = 0
        for partitionKey in partitionOrder {
            let partition = partitions[partitionKey]!  // lint:allow force-unwrap partitionOrder holds inserted keys
            let dates = partition.periods.keys.sorted()
            let first = try from.map { try bucketDate(.string($0), bucket).text }
                ?? present(dates.first, "first period")
            let last = try to.map { try bucketDate(.string($0), bucket).text }
                ?? present(dates.last, "last period")
            if first > last { try fail("Comparison start date must not exceed end date") }
            var series: [WireObject] = []
            var current = first
            while current <= last {
                if series.count >= maximumRows { try fail("Time comparison exceeds 1000 periods") }
                let source = partition.periods[current]
                if source == nil { missingPeriods += 1 }
                for id in valueColumns {
                    if source?[id]?.contains(where: { $0 == nil }) == true {
                        errors.append(errorObject([
                            ("columnId", .string(id)), ("period", .string(current)),
                            ("code", .string("MISSING_CONTRIBUTOR")),
                            (
                                "message",
                                .string("Calendar total withheld because a contributing value is missing")
                            ),
                        ]))
                    }
                }
                var row = partition.group
                row[dateColumn] = .string(current)
                row["period_missing"] = .bool(source == nil)
                for id in valueColumns {
                    row[id] = try periodValue(source?[id], aggregation, missing)
                }
                series.append(row)
                current = try shift(current, bucket, 1).text
            }
            var byDate: [String: WireObject] = [:]
            for row in series { byDate[row[dateColumn]?.stringValue ?? ""] = row }
            var totals = [String: PrecisionDecimal](valueColumns.map { ($0, .zero) }, uniquingKeysWith: { first, _ in first })
            var incomplete: Set<String> = []
            for (i, var row) in series.enumerated() {
                for id in valueColumns {
                    let current = try cellDecimal(row[id])
                    let currentDate = row[dateColumn]?.stringValue ?? ""
                    let prior = byDate[try shift(currentDate, bucket, -1).text]?[id]
                    let yoy = byDate[
                        try bucketDate(.string(previousYear(currentDate)), bucket).text
                    ]?[id]
                    row["\(id)_previous"] = prior ?? .null
                    row["\(id)_yoy"] = yoy ?? .null
                    if let current, let prior, prior != .null, let priorDecimal = try cellDecimal(prior) {
                        row["\(id)_change"] = .string(current.minus(priorDecimal).toFixed)
                    } else { row["\(id)_change"] = .null }
                    if let current, let prior, prior != .null, let priorDecimal = try cellDecimal(prior),
                        !priorDecimal.isZero {
                        row["\(id)_change_percent"] = .string(
                            try current.minus(priorDecimal).dividedBy(priorDecimal.abs).times(PrecisionDecimal(100)).toFixed)
                    } else { row["\(id)_change_percent"] = .null }
                    if let current, let yoy, yoy != .null, let yoyDecimal = try cellDecimal(yoy) {
                        row["\(id)_yoy_change"] = .string(current.minus(yoyDecimal).toFixed)
                    } else { row["\(id)_yoy_change"] = .null }
                    if let current, let yoy, yoy != .null, let yoyDecimal = try cellDecimal(yoy),
                        !yoyDecimal.isZero {
                        row["\(id)_yoy_percent"] = .string(
                            try current.minus(yoyDecimal).dividedBy(yoyDecimal.abs).times(PrecisionDecimal(100)).toFixed)
                    } else { row["\(id)_yoy_percent"] = .null }
                    let windowValues = series[max(0, i - window + 1)...i].map { $0[id] ?? .null }
                    if windowValues.contains(where: { $0 == .null }) {
                        row["\(id)_rolling_average"] = .null
                    } else {
                        let decimals = try windowValues.compactMap { try cellDecimal($0) }
                        row["\(id)_rolling_average"] = .string(
                            try PrecisionDecimal.sum(decimals).dividedBy(PrecisionDecimal(windowValues.count)).toFixed)
                    }
                    if let current {
                        totals[id] = try present(totals[id], "running total").plus(current)
                    } else { incomplete.insert(id) }
                    row["\(id)_cumulative"] = incomplete.contains(id)
                        ? .null : .string(try present(totals[id], "running total").toFixed)
                }
                series[i] = row
            }
            output.append(contentsOf: series)
            try bounded(rows: output, columns: [])
        }
        let resolvedColumns = columns.map { column in
            valueColumns.contains(column["id"]?.stringValue ?? "")
                ? (try? scopedColumn(column, rows, groupColumns)) ?? column : column
        }
        var schema = resolvedColumns.filter { column in
            groupColumns.contains(column["id"]?.stringValue ?? "")
                || column["id"]?.stringValue == dateColumn
                || valueColumns.contains(column["id"]?.stringValue ?? "")
        }
        schema.append(WireObject([
            ("id", .string("period_missing")), ("label", .string("Missing period")), ("type", .string("boolean")),
        ]))
        for id in valueColumns {
            let source = try field(columns, id)
            let label = source["label"].flatMap { $0 == .null ? nil : $0 }?.stringValue ?? id
            for suffix in [
                "previous", "yoy", "change", "change_percent", "yoy_change", "yoy_percent", "rolling_average",
                "cumulative",
            ] {
                var column = try field(resolvedColumns, id)
                column["id"] = .string("\(id)_\(suffix)")
                column["label"] = .string("\(label) \(suffix.replacingOccurrences(of: "_", with: " "))")
                column["type"] = .string("decimal")
                column["nullable"] = .bool(true)
                if suffix.hasSuffix("percent") {
                    column["unit"] = .object(
                        WireObject([("kind", .string("percentage")), ("percentageBasis", .string("percent"))]))
                }
                schema.append(column)
            }
        }
        return try result(
            rows: output, columns: schema,
            lineage: [
                .object(WireObject([
                    ("type", .string("calendar-comparison")), ("bucket", .string(bucket)),
                    ("missing", .string(missing)), ("rollingWindow", .int(window)),
                    ("aggregation", .string(aggregation)),
                ])),
            ],
            coverage: [("missingPeriods", .int(missingPeriods)), ("complete", .bool(errors.isEmpty))],
            errors: errors)
    }

    /// The cell of one period: its aggregate, or the fill for a missing one.
    private static func periodValue(
        _ values: [PrecisionDecimal?]?, _ aggregation: String, _ missing: String
    ) throws -> WireValue {
        guard let values, !values.isEmpty else {
            return missing == "zero" && values == nil ? .string("0") : .null  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        }
        if values.contains(where: { $0 == nil }) { return .null }
        let present = values.compactMap { $0 }
        switch aggregation {
        case "last": return .string(present[present.count - 1].toFixed)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        case "average": return .string(try PrecisionDecimal.sum(present).dividedBy(PrecisionDecimal(values.count)).toFixed)  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
        default: return .string(PrecisionDecimal.sum(present).toFixed)
        }
    }

    /// `[...rows].sort((a, b) => String(a[dateColumn]).localeCompare(...))`, stable.
    private static func sortedByDate(_ rows: [WireObject], _ dateColumn: String) -> [WireObject] {
        rows.enumerated().sorted { a, b in
            let left = a.element[dateColumn]?.wireString ?? "undefined"
            let right = b.element[dateColumn]?.wireString ?? "undefined"
            return left == right ? a.offset < b.offset : left < right
        }.map(\.element)
    }

    private static func isInteger(_ value: Double) -> Bool {
        value.isFinite && value == value.rounded(.towardZero) && abs(value) <= 9_007_199_254_740_991
    }

    /// An untyped number the TypeScript operations read through `Number.isInteger`:
    /// the JSON number it is, the default when absent, and otherwise the configuration
    /// rejection its own check raises.
    private static func jsonNumber(
        _ value: WireValue?, default fallback: Double, orFail message: String
    ) throws -> Double {
        switch value {
        case .number(let number)?: return number
        case nil: return fallback
        default: try fail(message)
        }
    }

    // MARK: - Scenarios

    /// `runAnalysisScenarios`.
    static func scenarios(_ body: WireObject, rows: [WireObject], columns: [WireObject], complete: Bool) throws -> WireObject {
        try bounded(rows: rows, columns: columns)
        try population(complete)
        let scenarios = body["scenarios"]?.arrayValue?.compactMap(\.objectValue) ?? []
        if scenarios.count > 64 { try fail("At most 64 named scenarios are allowed") }
        let assumptions = body["assumptions"]?.objectValue ?? WireObject()
        let assumptionUnits = body["assumptionUnits"]?.objectValue ?? WireObject()
        var ids: Set<String> = []
        var outputs: [WireValue] = []
        for scenario in scenarios {
            let id = scenario["id"]?.stringValue ?? ""
            if id.wholeMatch(of: /[A-Za-z][A-Za-z0-9._:-]{0,127}/) == nil || ids.contains(id) {
                try fail("Scenario identifiers must be valid and unique")
            }
            ids.insert(id)
            var values = assumptions
            for (key, value) in (scenario["assumptions"]?.objectValue ?? WireObject()).entries {
                values[key] = value
            }
            let computed = try evaluation(
                body: body, rows: rows, columns: columns, complete: complete, assumptions: values,
                assumptionUnits: assumptionUnits)
            var output = WireObject([
                ("id", .string(id)),
                ("name", scenario["name"].flatMap { $0 == .null ? nil : $0 } ?? .string(id)),
                ("assumptions", .object(values)),
                ("assumptionUnits", .object(assumptionUnits)),
            ])
            for (key, value) in computed.entries { output[key] = value }
            outputs.append(.object(output))
        }
        if WireValue.array(outputs).jsonText.utf8.count > maximumBytes {
            try fail("Scenario output exceeds 2 MiB")
        }
        var coverage = WireObject()
        coverage["complete"] = .bool(outputs.allSatisfy { output in
            output.objectValue?["complete"] == .bool(true)
        })
        coverage["scenarios"] = .int(outputs.count)
        return WireObject([("scenarios", .array(outputs)), ("coverage", .object(coverage))])
    }

    /// `evaluation`: the formula model over one assumption set.
    static func evaluation(
        body: WireObject, rows: [WireObject], columns: [WireObject], complete: Bool,
        assumptions: WireObject, assumptionUnits: WireObject? = nil
    ) throws -> WireObject {
        var request = AnalysisFormulaRequest(rows: rows)
        request.formulas = body["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
        request.columns = columns
        request.assumptions = assumptions
        request.assumptionUnits = assumptionUnits ?? body["assumptionUnits"]?.objectValue ?? WireObject()
        request.inputComplete = complete
        return try AnalysisFormulaEngine.evaluate(request).jsonValue.objectValue!  // lint:allow force-unwrap the engine's jsonValue builds an object
    }

    // MARK: - Sensitivity

    /// `buildAnalysisSensitivity`.
    static func sensitivity(_ body: WireObject, rows: [WireObject], columns: [WireObject], complete: Bool) throws -> WireObject {
        try bounded(rows: rows, columns: columns)
        try population(complete)
        let outcomeId = body["outcomeId"]?.stringValue ?? "undefined"
        let variables = body["variables"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let ids = variables.compactMap { $0["id"]?.stringValue ?? "" }
        if variables.count < 1 || variables.count > 2 || Set(ids).count != variables.count
            || variables.contains(where: { variable in
                let id = variable["id"]?.stringValue ?? ""
                if id.wholeMatch(of: /[A-Za-z][A-Za-z0-9._:-]{0,127}/) == nil { return true }
                guard let values = variable["values"]?.arrayValue else { return true }
                return values.isEmpty || values.count > 100
            }) {
            try fail("Sensitivity requires one or two unique variables with one to 100 values")
        }
        let formulas = body["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
        if !formulas.contains(where: { $0["id"]?.stringValue == outcomeId && $0["scope"]?.stringValue == "summary" }) {  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            try fail("Sensitivity outcome must be a summary formula")
        }
        let firstValues = variables[0]["values"]?.arrayValue ?? []
        let combinations: [[WireValue]]
        if variables.count == 1 {
            combinations = firstValues.map { [$0] }
        } else {
            let secondValues = variables[1]["values"]?.arrayValue ?? []
            combinations = firstValues.flatMap { a in secondValues.map { b in [a, b] } }
        }
        if combinations.count > 400 { try fail("Sensitivity supports at most 400 combinations") }
        let assumptions = body["assumptions"]?.objectValue ?? WireObject()
        var errors: [WireObject] = []
        var output: [WireObject] = []
        for (index, values) in combinations.enumerated() {
            var inputs = assumptions
            for (i, variable) in variables.enumerated() {
                inputs[variable["id"]?.stringValue ?? "undefined"] = values[i]
            }
            let computed = try evaluation(
                body: body, rows: rows, columns: columns, complete: complete, assumptions: inputs)
            for issue in (computed["errors"]?.arrayValue ?? []).compactMap(\.objectValue) {
                var error = WireObject([("combinationIndex", .int(index))])
                for (key, value) in issue.entries { error[key] = value }
                errors.append(error)
            }
            var row = WireObject()
            for (i, variable) in variables.enumerated() {
                row[variable["id"]?.stringValue ?? "undefined"] = values[i]
            }
            row["outcome"] = computed["summaries"]?.objectValue?[outcomeId] ?? .null
            output.append(row)
        }
        var schema = variables.map { variable in
            WireObject([
                ("id", variable["id"] ?? .null), ("label", variable["id"] ?? .null),
                ("type", .string("decimal")),
            ])
        }
        schema.append(WireObject([
            ("id", .string("outcome")), ("label", .string(outcomeId)), ("type", .string("decimal")),
            ("nullable", .bool(true)),
        ]))
        return try result(
            rows: output, columns: schema,
            lineage: [.object(WireObject([("type", .string("sensitivity")), ("outcomeId", .string(outcomeId))]))],
            coverage: [("complete", .bool(errors.isEmpty)), ("combinations", .int(output.count))],
            errors: errors)
    }

    // MARK: - Goal seek

    /// `seekAnalysisGoal`.
    static func goal(_ body: WireObject, rows: [WireObject], columns: [WireObject], complete: Bool) throws -> WireObject {
        try bounded(rows: rows, columns: columns)
        try population(complete)
        let outcomeId = body["outcomeId"]?.stringValue ?? "undefined"
        let variableId = body["variableId"]?.stringValue ?? ""
        let formulas = body["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let maxIterations = try jsonNumber(body["maxIterations"], default: 64, orFail: "Invalid Goal Seek configuration")
        if variableId.wholeMatch(of: /[A-Za-z][A-Za-z0-9._:-]{0,127}/) == nil
            || !formulas.contains(where: { $0["id"]?.stringValue == outcomeId && $0["scope"]?.stringValue == "summary" })  // lint:allow string-literal-compare the TypeScript extension engine's own step, operation and type spellings
            || !isInteger(maxIterations) || maxIterations < 1 || maxIterations > 128 {
            try fail("Invalid Goal Seek configuration")
        }
        let iterationLimit = Int(maxIterations)
        func attempt(_ value: PrecisionDecimal) throws -> PrecisionDecimal {
            var assumptions = body["assumptions"]?.objectValue ?? WireObject()
            assumptions[variableId] = .string(value.toFixed)
            let computed = try evaluation(
                body: body, rows: rows, columns: columns, complete: complete, assumptions: assumptions)
            let issues = (computed["errors"]?.arrayValue ?? []).compactMap(\.objectValue)
            let outcome = computed["summaries"]?.objectValue?[outcomeId]
            if !issues.isEmpty || outcome == nil || outcome == .null {
                try fail(issues.first?["message"]?.stringValue ?? "Goal Seek outcome is unavailable")
            }
            guard let result = try cellDecimal(outcome) else {
                try fail("Goal Seek outcome is unavailable")
            }
            return result
        }
        func answer(
            converged: Bool, reason: String, iterations: Int, value: WireValue, outcome: WireValue,
            error: String? = nil
        ) -> WireObject {
            var object = WireObject([
                ("converged", .bool(converged)), ("reason", .string(reason)),
                ("iterations", .int(iterations)), ("value", value), ("outcome", outcome),
            ])
            if let error { object["error"] = .string(error) }
            return object
        }
        var iterationsRun = 0
        do {
            var lo = try decimalInput(body, "lower")
            var hi = try decimalInput(body, "upper")
            let desired = try decimalInput(body, "target")
            let epsilon: PrecisionDecimal
            if body["tolerance"] != nil {
                epsilon = try decimalInput(body, "tolerance")
            } else {
                epsilon = try decimalText("0.000001")
            }
            guard lo.lt(hi), epsilon.gt(.zero) else {
                try fail("Goal Seek requires finite ordered bounds and positive tolerance")
            }
            let lowOutcome = try attempt(lo)
            let highOutcome = try attempt(hi)
            var lowError = lowOutcome.minus(desired)
            let highError = highOutcome.minus(desired)
            if lowError.abs.lte(epsilon) {
                return answer(
                    converged: true, reason: "converged", iterations: iterationsRun,
                    value: .string(lo.toFixed), outcome: .string(lowOutcome.toFixed))
            }
            if highError.abs.lte(epsilon) {
                return answer(
                    converged: true, reason: "converged", iterations: iterationsRun,
                    value: .string(hi.toFixed), outcome: .string(highOutcome.toFixed))
            }
            if lowError.times(highError).gt(.zero) {
                return answer(
                    converged: false, reason: "target-not-bracketed", iterations: iterationsRun,
                    value: .null, outcome: .null)
            }
            var value = lo
            var outcome = lowOutcome
            iterationsRun = 1
            while iterationsRun <= iterationLimit {
                value = try lo.plus(hi).dividedBy(PrecisionDecimal(2))
                outcome = try attempt(value)
                let delta = outcome.minus(desired)
                if delta.abs.lte(epsilon) {
                    return answer(
                        converged: true, reason: "converged", iterations: iterationsRun,
                        value: .string(value.toFixed), outcome: .string(outcome.toFixed))
                }
                if delta.times(lowError).gt(.zero) {
                    lo = value
                    lowError = delta
                } else {
                    hi = value
                }
                iterationsRun += 1
            }
            return answer(
                converged: false, reason: "iteration-limit", iterations: iterationLimit,
                value: .string(value.toFixed), outcome: .string(outcome.toFixed))
        } catch {
            // `fail()`, the formula engine and `Decimal` all throw Errors, and every
            // one is the evaluation error the answer reports.
            let message: String
            if let failure = error as? AnalysisExtensionFailure {
                message = failure.message
            } else if let formula = error as? AnalysisFormulaError {
                message = formula.message
            } else {
                message = String(describing: error)
            }
            return answer(
                converged: false, reason: "evaluation-error", iterations: iterationsRun, value: .null,
                outcome: .null, error: message)
        }
    }

    /// A bound of the goal seek, the string or number the request held.
    private static func decimalInput(_ body: WireObject, _ key: String) throws -> PrecisionDecimal {
        switch body[key] {
        case .string(let text)?: return try decimalText(text)
        case .number(let number)?: return try decimalText(SQLArguments.wireText(number))
        default: try fail("Goal Seek requires finite ordered bounds and positive tolerance")
        }
    }

    private static func decimalText(_ text: String) throws -> PrecisionDecimal {
        guard case .finite(let decimal) = PrecisionDecimal.parse(text) else {
            try fail("Goal Seek requires finite ordered bounds and positive tolerance")
        }
        return decimal
    }

    /// `bucketDate(raw, bucket)`: the scalar date, then the bucket start.
    static func bucketDate(_ raw: WireValue, _ bucket: String) throws -> CalendarDate {
        let raw = valueText(raw)
        guard let date = CalendarDate(raw) else {
            throw AnalysisExtensionFailure.fail("Cannot convert \(raw) to date")
        }
        return CalendarDate.bucket(date, bucket)
    }

    /// `shift(raw, bucket, count)` for a date the comparison already bucketed.
    static func shift(_ raw: String, _ bucket: String, _ count: Int) throws -> CalendarDate {
        CalendarDate.shift(try bucketDate(.string(raw), bucket), bucket, count)
    }

    /// `previousYear(raw)`.
    static func previousYear(_ raw: String) throws -> String {
        guard let date = CalendarDate(raw) else {
            throw AnalysisExtensionFailure(code: nil, message: "Cannot convert \(raw) to date")
        }
        return CalendarDate.previousYear(date).text
    }
}

/// A calendar date the comparison buckets and shifts, with JavaScript `Date`'s
/// component arithmetic: the components roll over instead of clamping.
struct CalendarDate: Equatable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init?(_ text: String) {
        guard text.count == 10, text.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return nil }
        guard let y = Int(text.prefix(4)), let m = Int(text.dropFirst(5).prefix(2)),
            let d = Int(text.dropFirst(8).prefix(2)), (1...12).contains(m) else { return nil }
        year = y
        month = m
        day = d
        guard day >= 1, day <= CalendarDate.days(in: m, of: y) else { return nil }
    }

    init(dayNumber: Int) {
        var z = dayNumber + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        z = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100
        let dayOfYear = dayOfEra - z
        let mp = (5 * dayOfYear + 2) / 153
        day = dayOfYear - (153 * mp + 2) / 5 + 1
        month = mp < 10 ? mp + 3 : mp - 9
        year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    }

    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

    var dayNumber: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let monthIndex = month > 2 ? month - 3 : month + 9
        let dayOfYear = (153 * monthIndex + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    static func days(in month: Int, of year: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        default: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        }
    }

    /// `getUTCDay()`: 0 is Sunday.
    private var weekday: Int { ((dayNumber + 4) % 7 + 7) % 7 }

    /// `bucketDate`: the period a date falls into.
    static func bucket(_ date: CalendarDate, _ bucket: String) -> CalendarDate {
        var date = date
        if bucket == "week" { date = CalendarDate(dayNumber: date.dayNumber - ((date.weekday + 6) % 7)) }  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        if ["month", "quarter", "year"].contains(bucket) { date.day = 1 }
        if bucket == "quarter" { date.month = (date.month - 1) / 3 * 3 + 1 }  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        if bucket == "year" { date.month = 1 }  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        return date
    }

    /// `shift`: the period `count` steps away, with `Date`'s component rollover.
    static func shift(_ date: CalendarDate, _ bucket: String, _ count: Int) -> CalendarDate {
        switch bucket {
        case "day": return CalendarDate(dayNumber: date.dayNumber + count)  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        case "week": return CalendarDate(dayNumber: date.dayNumber + count * 7)  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        case "year": return fromComponents(date.year + count, date.month, date.day)  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        case "quarter": return fromComponents(date.year, date.month + count * 3, date.day)  // lint:allow string-literal-compare the TypeScript calendar buckets' own spellings
        default: return fromComponents(date.year, date.month + count, date.day)
        }
    }

    /// `new Date(Date.UTC(year, month, day))`: months roll, and so do the days past a
    /// month's end.
    private static func fromComponents(_ year: Int, _ month: Int, _ day: Int) -> CalendarDate {
        let totalMonths = year * 12 + month - 1
        let targetYear = totalMonths / 12
        let targetMonth = totalMonths % 12 + 1
        let monthStart = CalendarDate(year: targetYear, month: targetMonth, day: 1)
        return CalendarDate(dayNumber: monthStart.dayNumber + day - 1)
    }

    /// `previousYear`: one year back, landing on the month's last day from a leap day.
    static func previousYear(_ date: CalendarDate) -> CalendarDate {
        let candidate = fromComponents(date.year - 1, date.month, date.day)
        if candidate.month == date.month { return candidate }
        return CalendarDate(dayNumber: fromComponents(date.year - 1, date.month + 1, 1).dayNumber - 1)
    }
}

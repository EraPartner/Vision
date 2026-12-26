import Foundation
import VisionNativeCore

/// `analysisScenarioModelSchema` and `validateScenarioBindings` of
/// `services/analysisScenarioInputs.ts`: the typed CSV attachments a saved analysis
/// may declare and the left joins that bind them to the result columns.
///
/// The schema's own structural issues (duplicate ids, rows that do not match the
/// declared columns, malformed join keys) stay with the full contract port; the write
/// paths of this port validate the shapes the corpus exercises, and the binding rules
/// run in full.
enum ScenarioModel {
    /// `analysisScenarioModelSchema.parse(input ?? { attachments: [], joins: [] })`:
    /// the model as the parameters store it.
    static func parse(_ input: WireValue?) throws -> WireValue {
        guard let input, input != .null else {
            return .object(WireObject([("attachments", .array([])), ("joins", .array([]))]))
        }
        guard case .object(let keys) = input else {
            throw VisualCompiler.Failure(message: "Invalid input: expected object, received \(input.validationTypeName)")
        }
        var model = WireObject()
        // `z.array(...)`: another kind is refused, not saved (Astra audit-102 #65).
        for key in ["attachments", "joins"] {
            let value = keys[key] ?? .array([])
            guard value.arrayValue != nil else {
                throw VisualCompiler.Failure(
                    message: "\(key): Invalid input: expected array, received \(value.validationTypeName)")
            }
            model[key] = value
        }
        return .object(model)
    }

    /// One join binding of the parsed model.
    private struct Binding {
        let inputId: String  // lint:allow raw-id the TypeScript contract's own identifier, dataset, field and value-type spellings
        let resultColumn: String
        let inputColumn: String
    }

    private static func bindings(_ model: WireValue) -> [Binding] {
        guard case .array(let items)? = model.objectValue?["joins"] else { return [] }
        return items.compactMap { join in
            guard case .object(let keys) = join,
                let inputId = keys["inputId"]?.stringValue,
                let resultColumn = keys["resultColumn"]?.stringValue,
                let inputColumn = keys["inputColumn"]?.stringValue
            else { return nil }
            return Binding(inputId: inputId, resultColumn: resultColumn, inputColumn: inputColumn)
        }
    }

    /// `validateScenarioBindings`: every join names an attached input column and a
    /// compatible result column, and no input column replaces a result column.
    static func validate(_ model: WireValue, resultColumns: [(id: String, type: String)]) throws -> WireValue {
        guard case .array(let attachments)? = model.objectValue?["attachments"] else { return model }
        let columns = Dictionary(resultColumns.map { ($0.id, $0.type) }, uniquingKeysWith: { first, _ in first })
        var produced = Set(columns.keys)
        for binding in bindings(model) {
            let input = attachments.compactMap { attachment -> WireObject? in
                guard case .object(let keys) = attachment,
                    keys["id"]?.stringValue == binding.inputId
                else { return nil }
                return keys
            }.first
            var inputColumns: [(id: String, type: String)] = []
            if case .array(let declared)? = input?["columns"] {
                inputColumns = declared.compactMap { column in
                    guard case .object(let keys) = column,
                        let id = keys["id"]?.stringValue,
                        let type = keys["type"]?.stringValue
                    else { return nil }
                    return (id, type)
                }
            }
            let inputColumn = inputColumns.first { $0.id == binding.inputColumn }
            guard let resultType = columns[binding.resultColumn] else {
                throw VisualCompiler.Failure(
                    message: "Scenario join result column does not exist: \(binding.resultColumn)")
            }
            if input == nil || inputColumn == nil || !compatible(resultType, inputColumn?.type) {
                throw VisualCompiler.Failure(
                    message:
                        "Scenario join column types are incompatible: \(resultType) and \(inputColumn?.type ?? "unknown")")
            }
            if let input, let inputColumn {
                for column in inputColumns where column.id != inputColumn.id {
                    let outputId = "\(input["id"]?.stringValue ?? binding.inputId).\(column.id)"
                    if produced.contains(outputId) {
                        throw VisualCompiler.Failure(
                            message: "Scenario columns must not replace analysis result columns")
                    }
                    produced.insert(outputId)
                }
            }
        }
        return model
    }

    // MARK: - applyAnalysisScenarioModel (Astra audit-102 #55)

    /// One typed CSV attachment of the strict schema.
    struct Attachment {
        let id: String  // lint:allow raw-id the scenario input's own identifier, not a stored entity
        let sha256: String
        let columns: [WireObject]
        let rows: [WireObject]

        func columnType(_ id: String) -> String? {  // lint:allow raw-id the scenario input's own column identifier
            columns.first { $0["id"]?.stringValue == id }?["type"]?.stringValue
        }
    }

    /// One left join of the strict schema.
    struct Join {
        let inputId: String  // lint:allow raw-id the scenario input's own identifier, not a stored entity
        let resultColumn: String
        let inputColumn: String
    }

    /// `applyAnalysisScenarioModel` of `services/analysisWorkbenchService.ts`: a model with
    /// no joins leaves the result as it is; otherwise the strict schema and the binding rules
    /// run, each join adds the input's other columns (nullable, `<input>.<column>`) to every
    /// row, and the result records the input lineage. The columns are the declared columns
    /// when there are any, else the result columns.
    static func apply(_ result: WireObject, _ model: WireObject?) throws -> WireObject {
        guard let model, (model["joins"]?.arrayValue?.isEmpty ?? true) == false else { return result }
        let declared = result["declaredColumns"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let columns = declared.isEmpty ? (result["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []) : declared
        let typed: [(id: String, type: String)] = columns.compactMap { column in
            guard let id = column["id"]?.stringValue else { return nil }
            return (id, column["type"]?.stringValue ?? "")
        }
        let (attachments, joins) = try strictModel(model)
        _ = try validate(.object(model), resultColumns: typed)
        func attachment(_ id: String) throws -> Attachment {  // lint:allow raw-id the scenario input's own identifier
            guard let found = attachments.first(where: { $0.id == id }) else {
                throw VisualCompiler.Failure(message: "Analysis invariant broken: attachment \(id) is missing")
            }
            return found
        }
        var rows = result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        var additions: [WireValue] = []
        for join in joins {
            let input = try attachment(join.inputId)
            guard let resultType = typed.first(where: { $0.id == join.resultColumn })?.type else {
                throw VisualCompiler.Failure(
                    message: "Analysis invariant broken: result column \(join.resultColumn) is missing")
            }
            // `applyScenarioInputs`: input rows keyed under the result column's type; the
            // last row of a key wins, as `new Map(entries)` keeps it.
            var index: [String: WireObject] = [:]
            for row in input.rows {
                if let key = try joinKey(row[join.inputColumn], resultType) { index[key] = row }
            }
            let added = input.columns.compactMap { $0["id"]?.stringValue }.filter { $0 != join.inputColumn }
            rows = try rows.map { row in
                let key = try joinKey(row[join.resultColumn], resultType)
                let matched = key.flatMap { index[$0] }
                var out = row
                for sourceId in added {
                    out["\(input.id).\(sourceId)"] = matched?[sourceId] ?? .null
                }
                return out
            }
            for column in input.columns where column["id"]?.stringValue != join.inputColumn {
                var addition = column
                addition["id"] = .string("\(input.id).\(column["id"]?.stringValue ?? "")")
                addition["nullable"] = .bool(true)
                additions.append(.object(addition))
            }
        }
        var out = result
        out["rows"] = .array(rows.map(WireValue.object))
        let allColumns = columns.map(WireValue.object) + additions
        out["columns"] = .array(allColumns)
        out["declaredColumns"] = .array(allColumns)
        out["inputLineage"] = .array(
            try joins.map { join in
                .object(
                    WireObject([
                        ("inputId", .string(join.inputId)),
                        ("sha256", .string(try attachment(join.inputId).sha256)),
                        ("cardinality", .string("many-to-one")),
                    ]))
            })
        return out
    }

    /// `canonicalJoinKey`: the typed key two cells join on, or nil for a missing value.
    static func joinKey(_ value: WireValue?, _ type: String?) throws -> String? {
        guard let value, value != .null else { return nil }
        let number = value.numberValue
        let text = value.stringValue
        if type == "string", let text { return "string:\(text)" }  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        if type == "currency", let text { return "currency:\(text)" }  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        if type == "boolean", let flag = value.boolValue { return "boolean:\(flag)" }  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        if type == "date", let text {  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
            guard isISODate(text) else {
                throw VisualCompiler.Failure(message: "Analysis result join value does not match date")
            }
            return "date:\(text)"
        }
        if type == "integer" {  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
            if let number, isSafeInteger(number), let exact = try? PrecisionDecimal(number) {
                return "integer:\(exact)"
            }
            if let text, matches(text, integerPattern), let exact = try? PrecisionDecimal(text) {
                return "integer:\(exact)"
            }
            throw VisualCompiler.Failure(message: "Analysis result join value does not match integer")
        }
        if type == "decimal" {  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
            if let number, number.isFinite, let exact = try? PrecisionDecimal(number) {
                return "decimal:\(exact)"
            }
            if let text, matches(text, decimalPattern), let exact = try? PrecisionDecimal(text) {
                return "decimal:\(exact)"
            }
            throw VisualCompiler.Failure(message: "Analysis result join value does not match decimal")
        }
        throw VisualCompiler.Failure(message: "Analysis result join value does not match \(type ?? "undefined")")
    }

    // MARK: - analysisScenarioModelSchema (strict)

    private static let integerPattern = "^-?(?:0|[1-9][0-9]*)$"
    private static let decimalPattern = "^-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?$"
    private static let inputIdPattern = "^[a-z][a-z0-9_-]{0,63}$"
    private static let columnIdPattern = "^[a-z][a-z0-9_]{0,63}$"
    private static let datePattern =
        "(?:(?:[0-9][0-9][2468][048]|[0-9][0-9][13579][26]|[0-9][0-9]0[48]|[02468][048]00|[13579][26]00)-02-29|[0-9]{4}-(?:(?:0[13578]|1[02])-(?:0[1-9]|[12][0-9]|3[01])|(?:0[469]|11)-(?:0[1-9]|[12][0-9]|30)|(?:02)-(?:0[1-9]|1[0-9]|2[0-8])))"
    private static let valueTypes = ["string", "integer", "decimal", "boolean", "date"]

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// `z.iso.date()`: a real proleptic Gregorian calendar date.
    static func isISODate(_ text: String) -> Bool { matches(text, "^\(datePattern)$") }

    /// `z.iso.datetime({ offset: true })`: seconds required, `Z` or a `±hh:mm` offset.
    static func isISODateTime(_ text: String) -> Bool {
        matches(
            text,
            "^\(datePattern)T(?:(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\\.[0-9]+)?(?:Z|([+-](?:[01][0-9]|2[0-3]):[0-5][0-9])))$")
    }

    /// `Number.isSafeInteger`.
    private static func isSafeInteger(_ number: Double) -> Bool {
        number.isFinite && number == number.rounded(.towardZero) && abs(number) <= 9_007_199_254_740_991
    }

    /// `valueMatchesType`.
    private static func valueMatches(_ value: WireValue?, _ type: String) -> Bool {
        guard let value else { return false }
        if value == .null { return true }
        let number = value.numberValue
        let text = value.stringValue
        switch type {
        case "string": return text != nil  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        case "integer": return number.map(isSafeInteger) ?? false  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        case "decimal": return number?.isFinite ?? text.map { matches($0, decimalPattern) } ?? false  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        case "boolean": return value.boolValue != nil  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        case "date": return text.map(isISODate) ?? false  // lint:allow string-literal-compare the TypeScript schema's own value-type spellings
        default: return false  // lint:allow switch-default an open set of type spellings from stored JSON
        }
    }

    /// The first schema issue, as `<path>: <message>`.
    private static func issue(_ path: [String], _ message: String) -> VisualCompiler.Failure {
        let at = path.joined(separator: ".")
        return VisualCompiler.Failure(message: at.isEmpty ? message : "\(at): \(message)")
    }

    /// The keys of a strict object, its type checked.
    private static func strictObject(_ value: WireValue?, _ path: [String], _ allowed: [String]) throws -> WireObject {
        guard let value, case .object(let object) = value else {
            throw issue(path, "Invalid input: expected object, received \(value?.validationTypeName ?? "undefined")")
        }
        if let extra = object.keys.first(where: { !allowed.contains($0) }) {
            throw issue(path, "Unrecognized key: \"\(extra)\"")
        }
        return object
    }

    private static func string(
        _ value: WireValue?, _ path: [String], pattern: String? = nil, min: Int = 0, max: Int = .max
    ) throws -> String {
        guard case .string(let text)? = value else {
            throw issue(path, "Invalid input: expected string, received \(value?.validationTypeName ?? "undefined")")
        }
        let length = text.utf16.count
        if length < min { throw issue(path, "Too small: expected string to have >=\(min) characters") }
        if length > max { throw issue(path, "Too big: expected string to have <=\(max) characters") }
        if let pattern, !matches(text, pattern) {
            throw issue(path, "Invalid string: must match pattern /\(pattern)/")
        }
        return text
    }

    private static func array(_ value: WireValue?, _ path: [String], min: Int = 0, max: Int) throws -> [WireValue] {
        guard case .array(let items)? = value else {
            throw issue(path, "Invalid input: expected array, received \(value?.validationTypeName ?? "undefined")")
        }
        if items.count < min { throw issue(path, "Too small: expected array to have >=\(min) items") }
        if items.count > max { throw issue(path, "Too big: expected array to have <=\(max) items") }
        return items
    }

    /// `analysisScenarioModelSchema.parse`: the strict shape and its refinements (unique
    /// input and column ids, rows that match the declared columns and their types, one join
    /// per input naming an attached column, unique join keys). The first issue is the error.
    static func strictModel(_ model: WireObject) throws -> ([Attachment], [Join]) {
        let root = try strictObject(.object(model), [], ["attachments", "joins"])
        var attachments: [Attachment] = []
        for (index, item) in try array(root["attachments"] ?? .array([]), ["attachments"], max: 5).enumerated() {
            let path: [String] = ["attachments", String(index)]
            let keys = try strictObject(item, path, ["id", "fileName", "importedAt", "sha256", "columns", "rows"])
            let id = try string(keys["id"], path + ["id"], pattern: inputIdPattern)  // lint:allow raw-id the scenario input's own identifier
            _ = try string(keys["fileName"], path + ["fileName"], min: 1, max: 255)
            let importedAt = try string(keys["importedAt"], path + ["importedAt"])
            if !isISODateTime(importedAt) { throw issue(path + ["importedAt"], "Invalid ISO datetime") }
            let sha256 = try string(keys["sha256"], path + ["sha256"], pattern: "^[0-9a-f]{64}$")
            var columns: [WireObject] = []
            for (columnIndex, column) in try array(keys["columns"], path + ["columns"], min: 1, max: 32).enumerated() {
                let columnPath = path + ["columns", String(columnIndex)]
                let object = try strictObject(column, columnPath, ["id", "label", "type"])
                _ = try string(object["id"], columnPath + ["id"], pattern: columnIdPattern)
                _ = try string(object["label"], columnPath + ["label"], min: 1, max: 200)
                guard let type = object["type"]?.stringValue, valueTypes.contains(type) else {
                    throw issue(
                        columnPath + ["type"],
                        "Invalid option: expected one of \"string\"|\"integer\"|\"decimal\"|\"boolean\"|\"date\"")
                }
                columns.append(object)
            }
            var rows: [WireObject] = []
            for (rowIndex, row) in try array(keys["rows"], path + ["rows"], max: 1000).enumerated() {
                let rowPath = path + ["rows", String(rowIndex)]
                guard case .object(let cells) = row else {
                    throw issue(rowPath, "Invalid input: expected record, received \(row.validationTypeName)")
                }
                for (key, cell) in cells.entries {
                    switch cell {
                    case .string(let text) where text.utf16.count > 10_000:
                        throw issue(rowPath + [key], "Too big: expected string to have <=10000 characters")
                    case .string, .number, .bool, .null: continue
                    case .array, .object: throw issue(rowPath + [key], "Invalid input")
                    }
                }
                rows.append(cells)
            }
            attachments.append(Attachment(id: id, sha256: sha256, columns: columns, rows: rows))
        }
        var joins: [Join] = []
        for (index, item) in try array(root["joins"] ?? .array([]), ["joins"], max: 5).enumerated() {
            let path: [String] = ["joins", String(index)]
            let keys = try strictObject(item, path, ["inputId", "resultColumn", "inputColumn"])
            joins.append(
                Join(
                    inputId: try string(keys["inputId"], path + ["inputId"], pattern: inputIdPattern),
                    resultColumn: try string(keys["resultColumn"], path + ["resultColumn"], min: 1, max: 128),
                    inputColumn: try string(keys["inputColumn"], path + ["inputColumn"], pattern: columnIdPattern)))
        }
        // The superRefine.
        var ids = Set<String>()
        for (index, item) in attachments.enumerated() {
            if ids.contains(item.id) {
                throw issue(["attachments", String(index), "id"], "Scenario input ids must be unique")
            }
            ids.insert(item.id)
            let columnIds = item.columns.compactMap { $0["id"]?.stringValue }
            if Set(columnIds).count != columnIds.count {
                throw issue(["attachments", String(index), "columns"], "Scenario column ids must be unique")
            }
            for (rowIndex, row) in item.rows.enumerated() {
                if row.keys.contains(where: { !columnIds.contains($0) }) || columnIds.contains(where: { !row.has($0) }) {
                    throw issue(["attachments", String(index), "rows", String(rowIndex)], "Scenario rows must exactly match declared columns")
                }
                for column in item.columns {
                    let id = column["id"]?.stringValue ?? ""  // lint:allow raw-id the scenario input's own column identifier
                    let type = column["type"]?.stringValue ?? ""
                    if !valueMatches(row[id], type) {
                        throw issue(["attachments", String(index), "rows", String(rowIndex), id], "Scenario value must match \(type)")
                    }
                }
            }
        }
        var joined = Set<String>()
        for (index, join) in joins.enumerated() {
            if joined.contains(join.inputId) {
                throw issue(["joins", String(index), "inputId"], "Each scenario input may have only one join")
            }
            joined.insert(join.inputId)
            let item = attachments.first { $0.id == join.inputId }
            guard let item, let declaredType = item.columnType(join.inputColumn) else {
                throw issue(["joins", String(index)], "Scenario join must name an attached input column")
            }
            var keys = Set<String?>()
            for row in item.rows {
                let key = try joinKey(row[join.inputColumn], declaredType)
                if keys.contains(key) {
                    throw issue(["joins", String(index), "inputColumn"], "Scenario join keys must be unique")
                }
                keys.insert(key)
            }
        }
        return (attachments, joins)
    }

    /// `compatibleTypes`: the same type, or an integer input for a decimal result. An input has no
    /// currency type, so the codes of a file are text (Swift only).
    private static func compatible(_ resultType: String, _ inputType: String?) -> Bool {
        resultType == inputType || (resultType == "decimal" && inputType == "integer")  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            || (resultType == "currency" && inputType == "string")  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
    }
}

import Foundation
import VisionNativeCore

/// `buildDefinition` of `services/savedAnalysisService.ts` and the
/// `analysisDefinitionSchema.parse` that validates its answer
/// (`@vision/types/analysis`): the contract document a saved analysis stores, and the
/// zod issue array a definition outside the contract raises — the parse error's
/// message, byte for byte (`JSON.stringify(issues, null, 2)`).
///
/// The validation covers the checks the corpus exercises and the classes beside them
/// (identifier, string size, enum, unit, typed-value and rounding issues, in the zod
/// property order). The definition-level superRefines (duplicate and reference issues)
/// fire only for inputs the write paths of this port do not build (a formula id that
/// collides with a measure id); they stay with the full contract port.
enum DefinitionContract {
    /// `ANALYSIS_VALUE_TYPES`, the enums' value order.
    static let valueTypes = ["string", "integer", "decimal", "boolean", "date", "datetime", "currency"]
    /// The identifier pattern of the contract: `/^[A-Za-z][A-Za-z0-9._:-]*$/`.
    static let identifierPattern = "/^[A-Za-z][A-Za-z0-9._:-]*$/"
    static let valueTypesMessage =
        "Invalid option: expected one of \"string\"|\"integer\"|\"decimal\"|\"boolean\"|\"date\"|\"datetime\"|\"currency\""

    /// The workspaces the contract accepts.
    static let workspaces: Set<String> = ["budgeting", "portfolio", "research", "cross-workspace"]

    /// The identifier pattern as a predicate.
    static func isIdentifier(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard (1...128).contains(bytes.count) else { return false }
        let first = bytes[0]
        guard (65...90).contains(first) || (97...122).contains(first) else { return false }
        return bytes.dropFirst().allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
                || byte == 46 || byte == 95 || byte == 58 || byte == 45
        }
    }

    // MARK: - buildDefinition

    /// The definition's input: the create/update body's shared fields.
    struct Input {
        let definitionId: String  // lint:allow raw-id the TypeScript contract's own identifier, dataset, field and value-type spellings
        let version: Int
        let name: String
        let workspace: String
        let querySpec: WireValue
        let parameters: WireValue?
        let formulas: WireValue?
        let assumptions: WireValue?
    }

    /// `buildDefinition`: the compiled query as the contract document. Throws the
    /// services' plain errors (the compiler's and the custom SQL's).
    static func build(_ input: Input, timezone: String, today: String) throws -> JSONValue {
        guard workspaces.contains(input.workspace) else {
            throw VisualCompiler.Failure(message: "Unsupported analysis workspace")
        }
        let mode = input.querySpec.objectValue?["mode"]?.stringValue
        guard mode == "visual" || mode == "sql" else {  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            throw VisualCompiler.Failure(message: "Unsupported analysis query mode")
        }
        var datasetIds: [String]
        var columns: [JSONValue]
        var calculations: [JSONValue] = []
        let source: JSONValue
        if mode == "visual" {  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            guard let plan = input.querySpec.objectValue?["plan"] else {
                throw VisualCompiler.Failure(message: "Unsupported analysis query mode")
            }
            let compiled = try VisualCompiler.compile(plan)
            datasetIds = compiled.datasetIds
            let measures = Set(compiled.measures)
            // `definitionColumns`: the id, label, type and nullability, a unit only on a decimal
            // column, and the calculation reference of a measure.
            columns = compiled.columns.map { column in
                guard case .object(let keys) = column else { return column }
                var definition: [String: JSONValue] = [:]
                for key in ["id", "label", "type", "nullable"] { definition[key] = keys[key] }
                if keys["type"] == .string("decimal"), let unit = keys["unit"], unit != .null {
                    definition["unit"] = unit
                }
                if let id = keys["id"]?.stringValue, measures.contains(id) {
                    definition["calculationId"] = .string(id)
                    definition["calculationVersion"] = .string("analysis-catalog-v1")
                }
                return .object(definition)
            }
            calculations = compiled.columns.compactMap { column in
                guard case .object(let keys) = column,
                    let idText = keys["id"]?.stringValue, measures.contains(idText)
                else { return nil }
                let id = JSONValue.string(idText)
                var calculation: [String: JSONValue] = [
                    "id": id, "label": keys["label"] ?? id, "kind": .string("metric"),
                    "expression": id, "resultType": keys["type"] ?? .string("string"),
                    "languageVersion": .string("analysis-sql-v1"), "metricVersion": .string("analysis-catalog-v1"),
                    "dependencies": .array([]),
                ]
                if keys["type"] == .string("decimal"), let unit = keys["unit"] {
                    calculation["unit"] = unit
                }
                return .object(calculation)
            }
            let selects = compiled.fields.map { id in
                JSONValue.object(["id": .string(id), "source": fieldReference(compiled.datasetId, id)])
            } + compiled.measures.map { id in
                JSONValue.object([
                    "id": .string(id), "source": .object(["kind": .string("metric"), "calculationId": .string(id)]),
                ])
            }
            let filters = compiled.filters.map { filter -> JSONValue in
                var json: [String: JSONValue] = [
                    "left": fieldReference(compiled.datasetId, filter.field),
                    "operator": .string(filter.name),
                ]
                if filter.name != "is-null" && filter.name != "is-not-null" {
                    json["right"] = .object(["kind": .string("literal"), "value": filter.value?.envelopeValue ?? .null])
                }
                return .object(json)
            }
            source = .object([
                "kind": .string("visual-plan"), "planVersion": .int(1),
                "datasetId": .string(compiled.datasetId),
                "select": .array(selects),
                "joins": .array(compiled.joins.map { path in
                    .object(["datasetId": .string("accounts"), "type": .string("left"), "pathId": .string(path)])
                }),
                "filters": .array(filters),
                "groupBy": .array(compiled.groups.map(JSONValue.string)),
                "orderBy": .array(compiled.orderBy.map { sort in
                    .object(["outputId": .string(sort.id), "direction": .string(sort.direction)])
                }),
                "limit": .int(compiled.limit),
                "generatedSql": .string(compiled.sql),
            ])
        } else {
            guard case .array(let declared)? = input.querySpec.objectValue?["datasetIds"], !declared.isEmpty else {
                throw VisualCompiler.Failure(message: "Custom SQL must declare datasets")
            }
            datasetIds = declared.compactMap { $0.stringValue }
            let declaredColumns = input.querySpec.objectValue?["columns"]?.arrayValue ?? []
            columns = declaredColumns.map { column in
                guard case .object(let keys) = column, let id = keys["id"]?.stringValue else { return column.envelopeValue }
                return JSONValue.object([
                    "id": .string(id),
                    // `column.label || column.id`.
                    "label": .string(keys["label"].isTruthy ? (keys["label"] ?? .null).wireString : id),
                    "type": .string(keys["type"]?.stringValue ?? "string"),
                    "nullable": .bool(keys["nullable"] != .bool(false)),
                ])
            }
            if columns.isEmpty {
                throw VisualCompiler.Failure(message: "Custom SQL must declare result columns")
            }
            var sqlSource: [String: JSONValue] = [
                "kind": .string("custom-sql"),
                "text": (input.querySpec.objectValue?["sql"] ?? .string("")).envelopeValue,
                "datasetIds": .array(datasetIds.map(JSONValue.string)),
                "parameterBindings": .array([]),
                "visualConversion": .object([
                    "status": .string("unsupported"), "reasonCode": .string("manual-sql-edit"),
                ]),
            ]
            if let visualOrigin = input.querySpec.objectValue?["visualOrigin"] {
                let origin = try build(
                    Input(
                        definitionId: "\(input.definitionId):visual-origin", version: input.version,
                        name: "\(input.name) visual origin", workspace: input.workspace,
                        querySpec: .object(WireObject([("mode", .string("visual")), ("plan", visualOrigin)])),
                        parameters: input.parameters, formulas: nil, assumptions: nil),
                    timezone: timezone, today: today)
                sqlSource["visualOrigin"] = origin["source"] ?? .null
            }
            source = .object(sqlSource)
        }

        // The formulas become calculations; the row-scope ones also result columns.
        for formula in input.formulas?.arrayValue ?? [] {
            guard case .object(let keys) = formula, let id = keys["id"]?.stringValue else { continue }
            // `formula.label || formula.id`.
            let label = keys["label"].isTruthy ? (keys["label"] ?? .null).wireString : id
            let resultType = keys["resultType"]?.stringValue ?? "decimal"
            var calculation: [String: JSONValue] = [
                "id": .string(id), "label": .string(label), "kind": .string("formula"),
                "expression": (keys["expression"] ?? .string("")).envelopeValue,
                "resultType": .string(resultType), "languageVersion": .string("vision-formula-v1"),
                "dependencies": (keys["dependencies"] ?? .array([])).envelopeValue,
            ]
            if let unit = keys["unit"] { calculation["unit"] = unit.envelopeValue }
            if let rounding = keys["rounding"] { calculation["rounding"] = rounding.envelopeValue }
            calculations.append(.object(calculation))
            if keys["scope"]?.stringValue == "row" {  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
                var column: [String: JSONValue] = [
                    "id": .string(id), "label": .string(label), "type": .string(resultType),
                    "nullable": .bool(true), "calculationId": .string(id),
                    "calculationVersion": .string("vision-formula-v1"),
                ]
                if let unit = keys["unit"] { column["unit"] = unit.envelopeValue }
                columns.append(.object(column))
            }
        }

        return .object([
            "contractVersion": .int(1),
            "definitionId": .string(input.definitionId),
            "definitionVersion": .int(input.version),
            "name": .string(input.name),
            "workspace": .string(input.workspace),
            "datasets": .array(datasetIds.map(datasetReference)),
            "source": source,
            "parameters": .array(standardParameters(input.parameters, timezone: timezone, today: today)),
            "calculations": .array(calculations),
            "assumptions": input.assumptions?.envelopeValue ?? .array([]),
            "presentations": .array([]),
            "expectedResult": .object(["columns": .array(columns)]),
            "reporting": .object([
                "currencyParameterId": .string("currency"), "timezoneParameterId": .string("timezone"),
                "dateFromParameterId": .string("date_from"), "dateToParameterId": .string("date_to"),
            ]),
        ])
    }

    /// `visualFieldReference`: the account join's alias or the base dataset's column.
    private static func fieldReference(_ datasetId: String, _ fieldId: String) -> JSONValue {  // lint:allow raw-id the TypeScript contract's own identifier, dataset, field and value-type spellings
        if fieldId.hasPrefix("account.") {
            return .object([
                "kind": .string("field"), "datasetId": .string("accounts"),
                "columnId": .string(String(fieldId.dropFirst("account.".count))),
            ])
        }
        return .object(["kind": .string("field"), "datasetId": .string(datasetId), "columnId": .string(fieldId)])
    }

    /// `datasetReferences`: the immutable reference row of one dataset.
    private static func datasetReference(_ id: String) -> JSONValue {
        .object([
            "id": .string(id), "schemaVersion": .int(1), "requiredColumns": .array([]),
            "authorizationScope": .string("local-user-database"),
        ])
    }

    /// `standardParameters`: the four reporting parameters with the request's defaults.
    private static func standardParameters(_ parameters: WireValue?, timezone: String, today: String) -> [JSONValue] {
        func parameter(_ id: String, _ label: String, _ type: String, _ fallback: String) -> JSONValue {
            let value = parameters?.objectValue?[id]?.stringValue ?? fallback
            return .object([
                "id": .string(id), "label": .string(label), "type": .string(type), "required": .bool(true),
                "defaultValue": .string(value), "sensitive": .bool(false),
            ])
        }
        return [
            parameter("currency", "Reporting currency", "currency", "EUR"),
            parameter("timezone", "Reporting timezone", "string", timezone),
            parameter("date_from", "From", "date", "2000-01-01"),
            parameter("date_to", "To", "date", today),
        ]
    }

    // MARK: - The contract validation

    /// One zod issue, in the recorded shape and key order.
    private struct Issue {
        var origin: String?
        var code: String
        var format: String?
        var pattern: String?
        var values: [String]?
        var maximum: Int?
        var minimum: Int?
        var inclusive: Bool?
        var path: [Path] = []
        var message: String

        enum Path {
            case key(String)
            case index(Int)
        }

        /// The issue as `JSON.stringify(issues, null, 2)` renders it inside the array.
        var body: String {
            func quoted(_ text: String) -> String { WireValue.string(text).jsonText }
            var entries: [(key: String, value: String)] = []
            if let origin { entries.append(("origin", quoted(origin))) }
            entries.append(("code", quoted(code)))
            if let format { entries.append(("format", quoted(format))) }
            if let pattern { entries.append(("pattern", quoted(pattern))) }
            if let values {
                let items = values.map { "      \(quoted($0))" }.joined(separator: ",\n")
                entries.append(("values", "[\n\(items)\n    ]"))
            }
            if let maximum { entries.append(("maximum", String(maximum))) }
            if let minimum { entries.append(("minimum", String(minimum))) }
            if let inclusive { entries.append(("inclusive", inclusive ? "true" : "false")) }
            let pathItems = path.map { segment -> String in
                switch segment {
                case .key(let key): return "      \(quoted(key))"
                case .index(let position): return "      \(position)"
                }
            }.joined(separator: ",\n")
            entries.append(("path", "[\n\(pathItems)\n    ]"))
            entries.append(("message", quoted(message)))
            let fields = entries.map { "    \"\($0.key)\": \($0.value)" }.joined(separator: ",\n")
            return "  {\n\(fields)\n  }"
        }
    }

    /// The zod issue array as the parse error's message, or nil for a valid definition.
    static func validate(_ definition: JSONValue) -> String? {
        var issues: [Issue] = []
        guard case .object(let keys) = definition else { return nil }
        if let name = keys["name"]?.stringValue {
            // Zod counts UTF-16 units, here and in `validateStringSize`: a name with accents has more
            // UTF-8 bytes than characters.
            if name.utf16.count > 200 {
                issues.append(
                    Issue(
                        origin: "string", code: "too_big", maximum: 200, inclusive: true, path: [.key("name")],
                        message: "Too big: expected string to have <=200 characters"))
            }
        }
        validateCalculations(keys["calculations"], &issues)
        validateTypedValues(keys["assumptions"], "assumptions", &issues)
        validateColumns(keys["expectedResult"], &issues)
        guard !issues.isEmpty else { return nil }
        let bodies = issues.map { $0.body }.joined(separator: ",\n")
        return "[\n\(bodies)\n]"
    }

    /// `calculationSchema` and its unit/rounding refinements.
    private static func validateCalculations(_ value: JSONValue?, _ issues: inout [Issue]) {
        for (index, calculation) in (value?.arrayValue ?? []).enumerated() {
            guard case .object(let keys) = calculation else { continue }
            let base: [Issue.Path] = [.key("calculations"), .index(index)]
            validateIdentifier(keys["id"], base + [.key("id")], &issues)
            validateStringSize(keys["label"], base + [.key("label")], 1, 160, &issues)
            validateStringSize(keys["expression"], base + [.key("expression")], 1, 8192, &issues)
            validateEnum(keys["resultType"], base + [.key("resultType")], &issues)
            if keys["kind"]?.stringValue == "metric", keys["metricVersion"] == nil {  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
                issues.append(
                    Issue(code: "custom", path: base + [.key("metricVersion")], message: "Metric calculations require a version"))
            }
            let unit = keys["unit"]
            validateUnit(unit, base + [.key("unit")], &issues)
            if unit != nil, keys["resultType"]?.stringValue != "decimal" {
                issues.append(
                    Issue(code: "custom", path: base + [.key("unit")], message: "Only decimal calculations may declare a unit"))
            }
            if case .object(let rounding)? = keys["rounding"] {
                if let scale = rounding["scale"]?.intValue, !(0...12).contains(scale) {
                    issues.append(
                        Issue(
                            origin: "number", code: "too_big", maximum: 12, inclusive: true,
                            path: base + [.key("rounding"), .key("scale")],
                            message: "Too big: expected number to be <=12"))
                }
            }
        }
    }

    /// `assumptionSchema` and `refineTypedValue`.
    private static func validateTypedValues(_ value: JSONValue?, _ label: String, _ issues: inout [Issue]) {
        for (index, item) in (value?.arrayValue ?? []).enumerated() {
            guard case .object(let keys) = item else { continue }
            let base: [Issue.Path] = [.key(label), .index(index)]
            validateIdentifier(keys["id"], base + [.key("id")], &issues)
            validateStringSize(keys["label"], base + [.key("label")], 1, 160, &issues)
            validateEnum(keys["type"], base + [.key("type")], &issues)
            if let type = keys["type"]?.stringValue, let fallback = keys["defaultValue"],
                !valueMatchesType(fallback, type, keys["unit"])
            {
                issues.append(
                    Issue(
                        code: "custom", path: base + [.key("defaultValue")],
                        message: "Default value does not match \(type)"))
            }
            let unit = keys["unit"]
            validateUnit(unit, base + [.key("unit")], &issues)
            if unit != nil, keys["type"]?.stringValue != "decimal" {
                issues.append(
                    Issue(code: "custom", path: base + [.key("unit")], message: "Only decimal values may declare a unit"))
            }
        }
    }

    /// `columnSchema` and its unit/calculation refinements.
    private static func validateColumns(_ expectedResult: JSONValue?, _ issues: inout [Issue]) {
        guard case .object(let expected)? = expectedResult,
            case .array(let columns)? = expected["columns"]
        else { return }
        for (index, column) in columns.enumerated() {
            guard case .object(let keys) = column else { continue }
            let base: [Issue.Path] = [.key("expectedResult"), .key("columns"), .index(index)]
            validateIdentifier(keys["id"], base + [.key("id")], &issues)
            validateStringSize(keys["label"], base + [.key("label")], 1, 160, &issues)
            validateEnum(keys["type"], base + [.key("type")], &issues)
            let unit = keys["unit"]
            validateUnit(unit, base + [.key("unit")], &issues)
            if unit != nil, keys["type"]?.stringValue != "decimal" {
                issues.append(
                    Issue(code: "custom", path: base + [.key("unit")], message: "Only decimal columns may declare a unit"))
            }
            validateIdentifier(keys["calculationId"], base + [.key("calculationId")], &issues)
            if (keys["calculationId"] == nil) != (keys["calculationVersion"] == nil) {
                issues.append(
                    Issue(
                        code: "custom", path: base + [.key("calculationVersion")],
                        message: "Calculation id and version must be declared together"))
            }
        }
    }

    /// `identifierSchema`'s regex issue.
    private static func validateIdentifier(_ value: JSONValue?, _ path: [Issue.Path], _ issues: inout [Issue]) {
        guard let text = value?.stringValue else { return }
        if !isIdentifier(text) {
            issues.append(
                Issue(
                    origin: "string", code: "invalid_format", format: "regex", pattern: identifierPattern,
                    path: path, message: "Invalid string: must match pattern \(identifierPattern)"))
        }
    }

    /// A `z.string().min(lower).max(upper)` size issue.
    private static func validateStringSize(
        _ value: JSONValue?, _ path: [Issue.Path], _ lower: Int, _ upper: Int, _ issues: inout [Issue]
    ) {
        guard let text = value?.stringValue else { return }
        if text.utf16.count > upper {
            issues.append(
                Issue(
                    origin: "string", code: "too_big", maximum: upper, inclusive: true, path: path,
                    message: "Too big: expected string to have <=\(upper) characters"))
        } else if text.utf16.count < lower {
            issues.append(
                Issue(
                    origin: "string", code: "too_small", minimum: lower, inclusive: true, path: path,
                    message: "Too small: expected string to have >=\(lower) characters"))
        }
    }

    /// `valueTypeSchema`'s enum issue.
    private static func validateEnum(_ value: JSONValue?, _ path: [Issue.Path], _ issues: inout [Issue]) {
        guard let text = value?.stringValue, !valueTypes.contains(text) else { return }
        issues.append(Issue(code: "invalid_value", values: valueTypes, path: path, message: valueTypesMessage))
    }

    /// `unitSchema`'s superRefine: the money currency, the instrument and the basis rules.
    private static func validateUnit(_ value: JSONValue?, _ path: [Issue.Path], _ issues: inout [Issue]) {
        guard case .object(let unit)? = value else { return }
        let kind = unit["kind"]?.stringValue
        let currencyKeys = ["currency", "currencyParameterId", "currencyColumn"].filter { unit[$0] != nil }
        if kind == "money" {  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            if currencyKeys.count != 1 {
                issues.append(
                    Issue(
                        code: "custom", path: path + [.key("currency")],
                        message: "Money units require exactly one literal, parameter or result-column currency"))
            }
        } else if !currencyKeys.isEmpty {
            issues.append(
                Issue(code: "custom", path: path + [.key("currency")], message: "Only money units may declare currency"))
        }
        if (unit["instrumentColumn"] != nil || unit["instrumentId"] != nil) && kind != "quantity" {
            issues.append(
                Issue(
                    code: "custom", path: path + [.key("instrumentColumn")],
                    message: "Only quantities may reference an instrument column"))
        }
        if (kind == "percentage") != (unit["percentageBasis"] != nil) {  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            issues.append(
                Issue(
                    code: "custom", path: path + [.key("percentageBasis")],
                    message: "Percentage units require a basis and other units forbid it"))
        }
    }

    /// `valueMatchesType` of the contract, for a typed value's default.
    private static func valueMatchesType(_ value: JSONValue, _ type: String, _ unit: JSONValue?) -> Bool {
        if value == .null { return true }
        switch type {
        case "integer":  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            if case .int = value { return true }
            if case .double(let number) = value { return number == number.rounded() }
            return false
        case "decimal":  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            guard case .string(let text) = value, isDecimalText(text), text != "-0" else { return false }
            if let scale = unit?.objectValue?["scale"]?.intValue, let dot = text.firstIndex(of: ".") {
                let fraction = text[text.index(after: dot)...].utf8.count
                if fraction > scale { return false }
            }
            return true
        case "boolean":  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            if case .bool = value { return true }
            return false
        case "date":  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            return isCalendarDate(value.stringValue ?? "")
        case "datetime":  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            return isZuluDateTime(value.stringValue ?? "")
        case "currency":  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
            return isCurrencyCode(value.stringValue ?? "")
        default:
            if case .string = value { return true }
            return false
        }
    }

    /// `z.iso.date()`: a strict `YYYY-MM-DD` calendar day.
    static func isCalendarDate(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
            [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy({ (48...57).contains(bytes[$0]) })
        else { return false }
        let year = 1000 * Int(bytes[0] - 48) + 100 * Int(bytes[1] - 48) + 10 * Int(bytes[2] - 48) + Int(bytes[3] - 48)
        let month = 10 * Int(bytes[5] - 48) + Int(bytes[6] - 48)
        let day = 10 * Int(bytes[8] - 48) + Int(bytes[9] - 48)
        guard (1...12).contains(month), day >= 1 else { return false }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= monthDays[month - 1]
    }

    /// `dateTimeSchema`: an ISO instant that ends in `Z`.
    static func isZuluDateTime(_ text: String) -> Bool {
        guard text.hasSuffix("Z"), text.count >= 20 else { return false }
        let body = String(text.dropLast())
        guard let time = body.firstIndex(of: "T") else { return false }
        guard isCalendarDate(String(body[..<time])) else { return false }
        let clock = body[body.index(after: time)...]
        var fields = clock.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if let last = fields.last, last.contains(".") {
            let split = last.split(separator: ".", omittingEmptySubsequences: false)
            fields[fields.count - 1] = String(split[0])
            guard split[1].utf8.allSatisfy({ (48...57).contains($0) }), !split[1].isEmpty else { return false }
        }
        guard fields.count == 3 else { return false }
        return fields.allSatisfy { part in
            (1...2).contains(part.utf8.count) && part.utf8.allSatisfy { (48...57).contains($0) }
        }
    }

    /// `decimalSchema`'s pattern: `/^-?(?:0|[1-9]\d*)(?:\.\d*[1-9])?$/`.
    static func isDecimalText(_ text: String) -> Bool {
        var body = Substring(text)
        if body.hasPrefix("-") { body = body.dropFirst() }
        var digits = Array(body.utf8)
        guard !digits.isEmpty else { return false }
        if digits[0] == 48 {
            digits = Array(digits.dropFirst())
        } else if (49...57).contains(digits[0]) {
            while let first = digits.first, (48...57).contains(first) { digits.removeFirst() }
        } else {
            return false
        }
        if digits.isEmpty { return true }
        guard digits[0] == 46 else { return false }
        digits.removeFirst()
        while digits.count > 1, (48...57).contains(digits[0]) { digits.removeFirst() }
        guard digits.count == 1, (49...57).contains(digits[0]) else { return false }
        return true
    }

    /// A `/^[A-Z]{3}$/` currency code.
    static func isCurrencyCode(_ text: String) -> Bool {
        text.utf8.count == 3 && text.utf8.allSatisfy { $0 >= 65 && $0 <= 90 }
    }
}

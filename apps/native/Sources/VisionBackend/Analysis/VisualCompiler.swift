import Foundation
import VisionNativeCore

/// `compileVisualAnalysis` of `services/analysisCatalog.ts`: a visual plan over the four
/// approved datasets compiled to one SELECT (the sandbox dialect: `dec_sum`, `dec_key`,
/// the `dec_*` comparisons, `ilike`), or the financial service datasets' descriptor
/// answer. The services throw plain errors with the TypeScript messages; the routes map
/// them (`inputError`/the execute catch).
///
/// The plan is the route's parsed `visualPlanSchema` value: a loose object, so unknown
/// keys survive into the compiled `visualPlan` echo exactly as the spread carried them.
enum VisualCompiler {
    /// A plain error with the TypeScript service's message (`new Error(...)`).
    struct Failure: Error, Sendable, Equatable {
        let message: String
    }

    /// `OPERATORS`.
    private static let operators: [String: String] = [
        "eq": "=", "neq": "<>", "lt": "<", "lte": "<=", "gt": ">", "gte": ">=",
        "contains": "ILIKE", "starts-with": "ILIKE", "is-null": "IS NULL", "is-not-null": "IS NOT NULL",
    ]

    /// `DECIMAL_COMPARISONS`.
    private static let decimalComparisons: [String: String] = [
        "eq": "dec_eq", "neq": "dec_ne", "lt": "dec_lt", "lte": "dec_le", "gt": "dec_gt", "gte": "dec_ge",
    ]

    /// `BOOLEAN_TEXT`: PostgreSQL's boolean input spellings.
    private static let booleanText: [String: Bool] = [
        "true": true, "t": true, "yes": true, "y": true, "on": true, "1": true,
        "false": false, "f": false, "no": false, "n": false, "off": false, "0": false,
    ]

    /// The plan's own key: a `nullAsAbsent` key reads as absent.
    static func optional(_ plan: WireValue, _ key: String) -> WireValue? {
        guard let value = plan.objectValue?[key], value != .null else { return nil }
        return value
    }

    /// JavaScript truthiness of a filter value.
    private static func truthy(_ value: WireValue?) -> Bool {
        switch value {
        case .bool(let flag)?: return flag
        case .number(let double)?: return double != 0 && !double.isNaN
        case .string(let text)?: return !text.isEmpty
        default: return value != nil && value != .null
        }
    }

    // MARK: - The compiled answer

    struct Compiled: Sendable {
        let sql: String
        let values: [WireValue]
        let datasetIds: [String]
        let columns: [JSONValue]
        let primaryKey: String?
        let visualPlan: JSONValue
        /// The compiled plan's own lists, as the definition contract builds from them.
        let datasetId: String  // lint:allow raw-id the TypeScript catalog dataset id, echoed into the compiled plan
        let fields: [String]
        let groups: [String]
        let measures: [String]
        let joins: [String]
        let filters: [(field: String, name: String, value: WireValue?)]
        let orderBy: [(id: String, direction: String)]
        let limit: Int
    }

    /// `compileVisualAnalysis(plan)`: the plan as the route's zod parsed it.
    static func compile(_ plan: WireValue) throws -> Compiled {
        if isFinancialDataset(plan.objectValue?["datasetId"]) {
            return try compileFinancial(plan)
        }
        let id: String
        let dataset: AnalysisCatalogArea.CatalogDataset
        (id, dataset) = try baseDataset(plan.objectValue?["datasetId"])
        let fields = names(plan, "fields")
        let groups = names(plan, "groups")
        let measures = names(plan, "measures")
        let joins = names(plan, "joins")
        for join in joins where !dataset.joins.contains(join) {
            throw Failure(message: "Unsupported or duplication-unsafe join: \(join)")
        }
        let joined = !joins.isEmpty
        if fields.isEmpty && measures.isEmpty {
            throw Failure(message: "Select at least one field or measure")
        }

        let filters = try planFilters(plan)
        let fixedCurrency = firstFilterValue(filters, "currency")
        let investment = firstFilterValue(filters, "investment_id")

        var selected: [String] = []
        var columns: [JSONValue] = []
        var orderKeys: [String: String] = [:]
        for id in fields {
            let field = try field(dataset, id)
            let expression = try fieldExpression(dataset, id, joined: joined)
            selected.append("\(expression) AS \(quoteIdent(id))")
            orderKeys[id] = field.entry.type == "decimal" ? "dec_key(\(expression))" : quoteIdent(id)  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            var column: [String: JSONValue] = [
                "id": .string(id), "label": .string(field.entry.label), "type": .string(field.entry.type),
                "nullable": .bool(true),
            ]
            if let unit = fieldUnit(id, fixedCurrency: fixedCurrency, investment: investment) {
                column["unit"] = unit
            }
            columns.append(.object(column))
        }
        for id in measures {
            guard let measure = dataset.measures.first(where: { $0.id == id }) else {
                throw Failure(message: "Unsupported analysis measure: \(id)")
            }
            // count(*) was a PostgreSQL bigint the API returned as decimal text.
            selected.append(
                measure.entry.type == "integer"  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                    ? "CAST(\(measure.entry.sql) AS TEXT) AS \(quoteIdent(id))"
                    : "\(measure.entry.sql) AS \(quoteIdent(id))")
            orderKeys[id] =
                measure.entry.type == "decimal"  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                ? "dec_key(\(measure.entry.sql))"
                : measure.entry.type == "integer" ? measure.entry.sql : quoteIdent(id)  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            var column: [String: JSONValue] = [
                "id": .string(id), "label": .string(measure.entry.label), "type": .string(measure.entry.type),
                "nullable": .bool(false),
            ]
            if let unit = measureUnit(
                id, currency: measure.entry.currency, currencyFilter: fixedCurrency, measureInstrument: investment)
            {
                column["unit"] = unit
            }
            columns.append(.object(column))
        }
        if !measures.isEmpty && groups.contains(where: { !fields.contains($0) }) {
            throw Failure(message: "Every group must also be a selected field")
        }
        if !measures.isEmpty && fields.contains(where: { !groups.contains($0) }) {
            throw Failure(message: "Selected fields must be grouped when measures are present")
        }

        var values: [WireValue] = []
        var whereClauses: [String] = []
        for filter in filters {
            let filterType = try field(dataset, filter.field).entry.type
            guard let sqlOperator = operators[filter.operatorName] else {
                throw Failure(message: "Unsupported analysis filter: \(filter.operatorName)")
            }
            let left = try fieldExpression(dataset, filter.field, joined: joined)
            if filter.operatorName == "is-null" || filter.operatorName == "is-not-null" {  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                whereClauses.append("\(left) \(sqlOperator)")
                continue
            }
            guard let value = filter.value, value != .null, value != .string("") else {
                throw Failure(message: "Filter \(filter.field) requires a value")
            }
            values.append(
                // The text as typed: `%`, `_` and a backslash stand for themselves, as they do in the
                // filters of the financial datasets.
                filter.operatorName == "contains"  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                    ? .string(SQLText.contains(valueText(value)))
                    : filter.operatorName == "starts-with"  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                        ? .string("\(SQLText.likeLiteral(valueText(value)))%")
                        : filterValue(type: filterType, value: value))
            let parameter = values.count
            if sqlOperator == "ILIKE" {  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                whereClauses.append("ilike(\(left), $\(parameter))")
            } else if filterType == "decimal", let comparison = decimalComparisons[filter.operatorName] {  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
                whereClauses.append("\(comparison)(\(left), $\(parameter))")
            } else {
                whereClauses.append("\(left) \(sqlOperator) $\(parameter)")
            }
        }

        // Native amounts have no common unit until currency is fixed or grouped.
        let hasMoneyMeasure = measures.contains { measure in
            dataset.measures.first(where: { $0.id == measure })?.entry.currency == true
        }
        let hasSingleCurrencyFilter = filters.contains {
            $0.field == "currency" && $0.operatorName == "eq" && isCurrencyCode($0.value)  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
        }
        if hasMoneyMeasure && !groups.contains("currency") && !hasSingleCurrencyFilter {
            throw Failure(
                message:
                    "Money measures require grouping by currency or an equality filter for one currency")
        }
        let hasSingleInvestmentFilter = filters.contains {
            $0.field == "investment_id" && $0.operatorName == "eq" && isPositiveId($0.value)  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
        }
        if id == "holdings" && measures.contains("sum_units") && !groups.contains("investment_id")  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            && !hasSingleInvestmentFilter
        {
            throw Failure(
                message:
                    "Event units totals require grouping by investment_id or an equality filter for one investment")
        }

        var sql = "SELECT \(selected.joined(separator: ", "))"
        let relation = joined
            ? "\(dataset.relation) AS analysis_base LEFT JOIN vision_analysis.accounts_v1 AS analysis_account"
                + " ON analysis_account.account_id = analysis_base.account_id"
            : dataset.relation
        sql += "\nFROM \(relation)"
        if !whereClauses.isEmpty { sql += "\nWHERE \(whereClauses.joined(separator: " AND "))" }
        if !measures.isEmpty && !groups.isEmpty {
            sql += "\nGROUP BY \(try groups.map { try fieldExpression(dataset, $0, joined: joined) }.joined(separator: ", "))"
        }
        let allowedOutputs = Set(fields + measures)
        var order: [String] = []
        for sort in try orderBy(plan) {
            guard allowedOutputs.contains(sort.id) else {
                throw Failure(message: "Unsupported sort output: \(sort.id)")
            }
            order.append(orderSqlFor(orderKeys[sort.id] ?? quoteIdent(sort.id), sort.direction))
        }
        if !order.isEmpty { sql += "\nORDER BY \(order.joined(separator: ", "))" }

        // `visualPlanSchema` makes the limit a positive integer, so the bound value is whole.
        let limit = Int(min(max(nonZeroOr(number(optional(plan, "limit")), 500), 1), 1000))
        return Compiled(
            sql: sql,
            values: values,
            datasetIds: [id] + (joined ? ["accounts"] : []),
            columns: columns,
            primaryKey: dataset.primaryKey,
            visualPlan: echo(
                plan, fields: fields, groups: groups, measures: measures, joins: joins, limit: limit, sql: sql),
            datasetId: id, fields: fields, groups: groups, measures: measures, joins: joins,
            filters: filters.map { ($0.field, $0.operatorName, $0.value) },
            orderBy: try orderBy(plan), limit: limit)
    }

    // MARK: - The financial branch

    /// The financial service datasets' branch: the descriptor columns with the plan's
    /// reporting currency, and the canonical-service SQL the executor replaces.
    private static func compileFinancial(_ plan: WireValue) throws -> Compiled {
        guard case .string(let datasetId)? = plan.objectValue?["datasetId"],
            let descriptor = AnalysisCatalogArea.financialDatasetColumns[datasetId]
        else {
            throw Failure(
                message: "Unsupported analysis dataset: \((plan.objectValue?["datasetId"] ?? .null).wireString)")
        }
        let fields = names(plan, "fields")
        let measures = names(plan, "measures")
        let available = descriptor.fields + descriptor.measures
        var columns: [JSONValue] = []
        for id in fields + measures {
            guard let column = available.first(where: { $0.id == id }) else {
                throw Failure(message: "Unsupported analysis output: \(id)")
            }
            var json: [String: JSONValue] = [
                "id": .string(column.id), "label": .string(column.label), "type": .string(column.type),
                "nullable": .bool(true),
            ]
            if let unit = financialUnit(column, dataset: datasetId, plan: plan) ?? column.unit {
                json["unit"] = unit
            }
            for (key, value) in column.metadata { json[key] = value }
            columns.append(.object(json))
        }
        if columns.isEmpty { throw Failure(message: "Select at least one field or measure") }
        let limit = Int(min(nonZeroOr(number(optional(plan, "limit")), 500), 1000))
        return Compiled(
            sql: "/* Canonical financial service; SQL execution is unavailable */",
            values: [],
            datasetIds: [datasetId],
            columns: columns,
            primaryKey: nil,
            visualPlan: echo(
                plan, fields: fields, groups: names(plan, "groups"), measures: measures, joins: [],
                limit: limit, sql: nil),
            datasetId: datasetId, fields: fields, groups: names(plan, "groups"), measures: measures,
            // The saved definition is built from these: without them a refresh of a saved report ran
            // without its filters and its order.
            joins: [], filters: try planFilters(plan).map { ($0.field, $0.operatorName, $0.value) },
            orderBy: try orderBy(plan), limit: limit)
    }

    /// The money unit override: the plan's reporting currency (EUR by default), except
    /// the two datasets whose money is already in the row's own currency.
    private static func financialUnit(
        _ column: AnalysisCatalogArea.FinancialColumn, dataset: String, plan: WireValue  // lint:allow raw-id/string-literal-compare/force-unwrap the TypeScript catalog's own dataset, field, operator and value-type spellings, and its truthy filter values
    ) -> JSONValue? {
        guard case .object(let unit)? = column.unit, case .string(let kind)? = unit["kind"], kind == "money",  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            !["benchmark-history", "fx-history"].contains(dataset)
        else { return nil }
        let reported = optional(plan, "reportingCurrency")?.stringValue
        let currency = reported.map { $0.isEmpty ? "EUR" : $0 } ?? "EUR"  // lint:allow raw-id/string-literal-compare/force-unwrap the TypeScript catalog's own dataset, field, operator and value-type spellings, and its truthy filter values
        return .object(["kind": .string("money"), "currency": .string(currency)])
    }

    // MARK: - The datasets and fields

    /// `isFinancialAnalysisDataset`.
    private static func isFinancialDataset(_ id: WireValue?) -> Bool {
        guard case .string(let name)? = id else { return false }
        return AnalysisCatalogArea.financialDatasetIds.contains(name)
    }

    private static func baseDataset(_ id: WireValue?) throws -> (String, AnalysisCatalogArea.CatalogDataset) {
        guard case .string(let name)? = id,
            let entry = AnalysisCatalogArea.datasets.first(where: { $0.id == name })
        else {
            throw Failure(message: "Unsupported analysis dataset: \((id ?? .null).wireString)")
        }
        return (entry.id, entry.dataset)
    }

    /// One dataset's own field entry.
    private static func field(
        _ dataset: AnalysisCatalogArea.CatalogDataset, _ id: String
    ) throws -> (id: String, entry: AnalysisCatalogArea.Entry) {
        guard let entry = dataset.fields.first(where: { $0.id == id }) else {
            throw Failure(message: "Unsupported analysis field: \(id)")
        }
        return (id, entry.entry)
    }

    /// `fieldExpression`: the joined alias, the analysis_account columns and the plain
    /// identifier rewrite (the only other expressions are date_trunc calls the base
    /// relation owns).
    static func fieldExpression(
        _ dataset: AnalysisCatalogArea.CatalogDataset, _ id: String, joined: Bool
    ) throws -> String {
        let expression = try field(dataset, id).entry.sql
        if expression.hasPrefix("analysis_account.") {
            if !joined { throw Failure(message: "Field \(id) requires the validated account join") }
            return expression
        }
        if !joined { return expression }
        if isPlainIdentifier(expression) { return "analysis_base.\(expression)" }
        // `expression.replace(/date_trunc\('(day|...|year)',\s*([a-z_][a-z0-9_]*)\)/i, ...)`:
        // the first bucket call's column gains the base alias.
        let bucketCall = /date_trunc\('(day|week|month|quarter|year)',\s*([a-z_][a-z0-9_]*)\)/.ignoresCase()
        guard let match = expression.firstMatch(of: bucketCall) else { return expression }
        var rewritten = expression
        rewritten.replaceSubrange(match.range, with: "date_trunc('\(match.1)', analysis_base.\(match.2))")
        return rewritten
    }

    /// `/^[a-z_][a-z0-9_]*$/i`.
    private static func isPlainIdentifier(_ text: String) -> Bool {
        var bytes = text.utf8.makeIterator()
        guard let first = bytes.next(), isIdentifierStart(first) else { return false }
        while let byte = bytes.next() {
            if !isIdentifierByte(byte) { return false }
        }
        return true
    }

    private static func isIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 97 && byte <= 122) || (byte >= 65 && byte <= 90) || (byte >= 48 && byte <= 57) || byte == 95
    }

    private static func isIdentifierStart(_ byte: UInt8) -> Bool {
        (byte >= 97 && byte <= 122) || (byte >= 65 && byte <= 90) || byte == 95
    }

    /// `quoteIdent`.
    static func quoteIdent(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    /// `valueText` of `services/valueText.ts` for a filter value the zod shape allows
    /// (a scalar): null and the primitives in their JavaScript string form.
    static func valueText(_ value: WireValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let bool): return bool ? "true" : "false"
        case .string(let text): return text
        default: return value.wireString
        }
    }

    /// `filterValue`: decimals bind as exact text, boolean text as its boolean.
    private static func filterValue(type: String, value: WireValue) -> WireValue {
        if type == "decimal" { return .string(valueText(value)) }  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
        if type == "boolean", case .string(let text) = value,  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            let bool = booleanText[text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
        {
            return .bool(bool)
        }
        return value
    }

    // MARK: - The plan's pieces

    private struct PlanFilter {
        let field: String
        let operatorName: String
        let value: WireValue?
    }

    /// A plan's list key (`[...new Set(plan[key] ?? [])]`, deduplicated in order).
    private static func names(_ plan: WireValue, _ key: String) -> [String] {
        guard case .array(let items)? = plan.objectValue?[key] else { return [] }
        var seen: Set<String> = []
        var names: [String] = []
        for item in items {
            if case .string(let name) = item, !seen.contains(name) {
                seen.insert(name)
                names.append(name)
            }
        }
        return names
    }

    private static func planFilters(_ plan: WireValue) throws -> [PlanFilter] {
        guard case .array(let items)? = plan.objectValue?["filters"] else { return [] }
        return try items.map { item in
            guard case .object(let object) = item,
                case .string(let field)? = object["fieldId"],
                case .string(let filterOperator)? = object["operator"]
            else {
                throw Failure(message: "Unsupported analysis filter: \(item.wireString)")
            }
            return PlanFilter(field: field, operatorName: filterOperator, value: object["value"])
        }
    }

    private static func firstFilterValue(_ filters: [PlanFilter], _ field: String) -> WireValue? {
        filters.first { $0.field == field && $0.operatorName == "eq" }?.value  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
    }

    private static func orderBy(_ plan: WireValue) throws -> [(id: String, direction: String)] {
        guard case .array(let items)? = plan.objectValue?["orderBy"] else { return [] }
        return try items.map { item in
            guard case .object(let object) = item,
                case .string(let id)? = object["id"],
                case .string(let direction)? = object["direction"]
            else { throw Failure(message: "Unsupported sort output: \(item.wireString)") }
            return (id, direction)
        }
    }

    /// `orderSqlFor`: PostgreSQL's NULLS ordering.
    private static func orderSqlFor(_ key: String, _ direction: String) -> String {
        direction == "desc" ? "\(key) DESC NULLS FIRST" : "\(key) ASC NULLS LAST"  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
    }

    /// The unit of one selected field: the money amounts in the fixed currency or the
    /// row's currency, the units of the fixed investment or the row's.
    private static func fieldUnit(_ id: String, fixedCurrency: WireValue?, investment: WireValue?) -> JSONValue? {
        if ["amount", "signed_amount", "spending_amount", "positive_flow_amount"].contains(id) {
            if let fixed = fixedCurrency, truthy(fixedCurrency) {
                return .object(["kind": .string("money"), "currency": fixed.envelopeValue])
            }
            return .object(["kind": .string("money"), "currencyColumn": .string("currency")])
        }
        if id == "units" {  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            if let one = investment, truthy(investment) {
                return .object(["kind": .string("quantity"), "instrumentId": .string(valueText(one))])
            }
            return .object(["kind": .string("quantity"), "instrumentColumn": .string("investment_id")])
        }
        return nil
    }

    /// The unit of one selected measure.
    private static func measureUnit(
        _ id: String, currency: Bool, currencyFilter: WireValue?, measureInstrument: WireValue?
    ) -> JSONValue? {
        if currency {
            if let fixed = currencyFilter, truthy(currencyFilter) {
                return .object(["kind": .string("money"), "currency": fixed.envelopeValue])
            }
            return .object(["kind": .string("money"), "currencyColumn": .string("currency")])
        }
        if id == "count" { return .object(["kind": .string("count")]) }  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
        if id == "sum_units" {  // lint:allow string-literal-compare the TypeScript catalog's own dataset, field, operator and value-type spellings
            if let one = measureInstrument, truthy(measureInstrument) {
                return .object(["kind": .string("quantity"), "instrumentId": .string(valueText(one))])
            }
            return .object(["kind": .string("quantity"), "instrumentColumn": .string("investment_id")])
        }
        return nil
    }

    /// `Number(plan.limit)`: the number the zod shape guarantees, else NaN.
    private static func number(_ value: WireValue?) -> Double {
        guard case .number(let double)? = value else { return Double.nan }
        return double
    }

    /// `nonZeroOr(value, fallback)`: the fallback for 0 and NaN.
    private static func nonZeroOr(_ value: Double, _ fallback: Double) -> Double {
        value == 0 || value.isNaN ? fallback : value
    }

    /// A `/^[A-Z]{3}$/` currency code.
    private static func isCurrencyCode(_ value: WireValue?) -> Bool {
        guard case .string(let text)? = value, text.utf8.count == 3 else { return false }
        return text.utf8.allSatisfy { $0 >= 65 && $0 <= 90 }
    }

    /// A positive safe integer: a number or the decimal text of one.
    private static func isPositiveId(_ value: WireValue?) -> Bool {
        if case .number(let number)? = value {
            return number == number.rounded() && number > 0 && number < 9_007_199_254_740_992
        }
        if case .string(let text)? = value, !text.isEmpty {
            return text.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } && text.utf8.first != UInt8(ascii: "0")
        }
        return false
    }

    /// The compiled `visualPlan`: the plan with the compiler's own lists, limit and SQL.
    private static func echo(
        _ plan: WireValue, fields: [String], groups: [String], measures: [String], joins: [String],
        limit: Int, sql: String?
    ) -> JSONValue {
        guard case .object(let object) = plan else { return plan.envelopeValue }
        var echoed = WireObject()
        for (key, value) in object.entries { echoed[key] = value }
        echoed["fields"] = .array(fields.map(WireValue.string))
        echoed["groups"] = .array(groups.map(WireValue.string))
        echoed["measures"] = .array(measures.map(WireValue.string))
        echoed["joins"] = .array(joins.map(WireValue.string))
        echoed["limit"] = .int(limit)
        if let sql { echoed["generatedSql"] = .string(sql) }
        return WireValue.object(echoed).envelopeValue
    }
}

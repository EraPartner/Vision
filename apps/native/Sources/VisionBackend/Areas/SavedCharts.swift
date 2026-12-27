import Foundation
import VisionNativeCore

/// A `saved_charts` row (`savedChartRowSchema` of `database/rows/catalog.ts`), with the
/// ordered membership id lists of `memberIds`.
struct SavedChartRow: Equatable, Sendable {
    let id: Int
    let name: String
    let chartType: String
    let categoryIds: [Int]
    let recipientIds: [Int]
    let tagIds: [Int]
    let allCategories: Bool
    let allRecipients: Bool
    let allTags: Bool
    let chartVariant: String
    let timeBucket: String
    /// 'YYYY-MM-DD', or nil when the date bound is unset.
    let dateRangeStart: String?
    let dateRangeEnd: String?
    let createdAt: Instant
    let updatedAt: Instant

    init(_ row: SQLRow) throws {
        id = try row.integerId("id")
        name = try row.text("name")
        chartType = try row.text("chart_type")
        categoryIds = Self.memberIds(try row.text("category_ids::json"))
        recipientIds = Self.memberIds(try row.text("recipient_ids::json"))
        tagIds = Self.memberIds(try row.text("tag_ids::json"))
        allCategories = try row.bool("all_categories")
        allRecipients = try row.bool("all_recipients")
        allTags = try row.bool("all_tags")
        chartVariant = try row.text("chart_variant")
        timeBucket = try row.text("time_bucket")
        dateRangeStart = try row.optionalText("date_range_start")
        dateRangeEnd = try row.optionalText("date_range_end")
        createdAt = try row.instant("created_at")
        updatedAt = try row.instant("updated_at")
    }

    /// `memberIds`' `json_group_array` answer, as the driver parses it into numbers.
    static func memberIds(_ json: String) -> [Int] {
        guard case .array(let items)? = WireValue.parse(json) else { return [] }
        return items.compactMap { item -> Int? in
            if case .number(let number) = item, number == number.rounded() {
                return Int(exactly: number)
            }
            return nil
        }
    }

    /// The chart as the screens hold it.
    func screenValue() throws -> OpenAPI.SavedChart {
        OpenAPI.SavedChart(
            id: SavedChartID(rawValue: id), name: name, chartType: .init(rawValue: chartType),
            chartVariant: .init(rawValue: chartVariant), timeBucket: .init(rawValue: timeBucket),
            categoryIds: categoryIds, recipientIds: recipientIds.map(RecipientID.init(rawValue:)),
            tagIds: tagIds.map(TagID.init(rawValue:)), allCategories: allCategories, allRecipients: allRecipients,
            allTags: allTags, dateRangeStart: try ScreenValue.day(ifPresent: dateRangeStart),
            dateRangeEnd: try ScreenValue.day(ifPresent: dateRangeEnd), createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// `routes/savedCharts.ts`, `services/savedChartsService.ts` and
/// `repositories/savedChartsRepository.ts`: the CRUD over `saved_charts` and its three
/// membership tables.
///
/// Bun keeps no in-memory cache over these tables (ADR-270 decision 4).
///
/// A dangling membership id answers the service's 400: the driver maps SQLite's
/// foreign-key failure (787) to PostgreSQL's `23503` (`DatabaseError`), which
/// `translateMembershipError` matches.
enum SavedChartsArea {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetSavedCharts.self) { request in
            let page = PageParams.optional(
                limit: request.query("limit"), offset: request.query("offset"), maxLimit: 1000)
            return try await database.run { session in
                try SavedChartsArea.list(session, page: page)
            }
        }
        backend.serve(OpenAPIOperations.CreateSavedChart.self) { request in
            let input = try SavedChartsArea.createInput(try RequestBody.parseWire(request.body))
            return try await database.run { session in
                do {
                    return try SavedChartsArea.create(session, input)
                } catch {
                    throw SavedChartsArea.membershipError(error)
                }
            }
        }
        backend.serve(OpenAPIOperations.UpdateSavedChart.self) { request in
            let id = try SplitsArea.pathId(request)
            let input = try SavedChartsArea.updateInput(try RequestBody.parseWire(request.body))
            return try await database.run { session in
                do {
                    return try SavedChartsArea.update(session, id: id, input: input)
                } catch {
                    throw SavedChartsArea.membershipError(error)
                }
            }
        }
        backend.serve(OpenAPIOperations.DeleteSavedChart.self) { request in
            let id = try SplitsArea.pathId(request)
            return try await database.run { session in
                try SavedChartsArea.delete(session, id: id)
            }
        }
    }

    // MARK: - GET /api/saved-charts

    /// `getAll`: created_at ascending, pagination opt-in (`parseOptionalPagination`
    /// with `maxLimit: 1000`), and `total` from `getCount` only when it paginated.
    static func list(_ session: BackendSession, page: PageParams?) throws -> Answer<OpenAPIOperations.GetSavedCharts.ResponseData> {
        var clause = ""
        var arguments: [SQLValue] = []
        if let page {
            clause = " LIMIT ? OFFSET ?"
            arguments = [page.limit.sqlValue, page.offset.sqlValue]
        }
        let items = try session.rows(
            """
            SELECT sc.id, sc.name, sc.chart_type,
              (SELECT json_group_array(member.id) FROM (SELECT category_id AS id FROM saved_chart_categories
                 WHERE saved_chart_id = sc.id ORDER BY category_id) AS member) AS "category_ids::json",
              (SELECT json_group_array(member.id) FROM (SELECT recipient_id AS id FROM saved_chart_recipients
                 WHERE saved_chart_id = sc.id ORDER BY recipient_id) AS member) AS "recipient_ids::json",
              (SELECT json_group_array(member.id) FROM (SELECT tag_id AS id FROM saved_chart_tags
                 WHERE saved_chart_id = sc.id ORDER BY tag_id) AS member) AS "tag_ids::json",
              sc.all_categories, sc.all_recipients, sc.all_tags, sc.chart_variant, sc.time_bucket,
              to_char(sc.date_range_start, 'YYYY-MM-DD') AS date_range_start,
              to_char(sc.date_range_end, 'YYYY-MM-DD') AS date_range_end,
              sc.created_at, sc.updated_at
            FROM saved_charts AS sc ORDER BY sc.created_at ASC\(clause)
            """,
            arguments).map(SavedChartRow.init)
        let total: Int
        if page == nil {
            total = items.count
        } else {
            let count = try session.row("SELECT CAST(count(*) AS TEXT) AS count FROM saved_charts")
            total = try TagsArea.countValue(count, "saved chart count")
        }
        return Answer(
            .init(
                total: total, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(),
                items: try items.map { try $0.screenValue() }),
            omitting: ["limit", "offset"])
    }

    // MARK: - POST /api/saved-charts

    /// The fields of `SavedChartInput`, as `createChartSchema` parsed them: the create
    /// defaults filled in, membership ids always present (create passes `[]` for absent
    /// optional ones), and the date bounds nil for "clear".
    struct ChartInput: Sendable {
        var name: String?
        var chartType: String?
        var categoryIds: [Int]?
        var recipientIds: [Int]?
        var tagIds: [Int]?
        var allCategories: Bool?
        var allRecipients: Bool?
        var allTags: Bool?
        var chartVariant: String?
        var timeBucket: String?
        var dateRangeStart: WireValue?
        var dateRangeEnd: WireValue?
    }

    /// `intArrayField`: `validateIntArray`, scalar input wrapped to an array.
    static func intArrayField(_ field: String) -> ValidationSchema {
        ValidationSchema.transform(.unknown) { value, issues in
            let items: [WireValue?]
            if case .array(let list)? = value {
                items = list
            } else {
                items = [value]
            }
            var ids: [WireValue] = []
            for item in items {
                guard let item else {
                    issues.append(ValidationIssue(message: "\(field) contains invalid value: undefined"))
                    return nil
                }
                guard let id = RequestID.valid(item) else {
                    issues.append(
                        ValidationIssue(message: "\(field) contains invalid value: \(item.wireString)"))
                    return nil
                }
                ids.append(.number(id))
            }
            return .array(ids)
        }
    }

    /// `dateField`: null and "" clear the bound, a value `new Date` cannot parse is an
    /// issue, and any other value passes through untouched (the repository has always
    /// received the raw shape).
    static func dateField(_ field: String) -> ValidationSchema {
        ValidationSchema.transform(.unknown) { value, issues in
            if case .null? = value { return .null }
            if case .string("")? = value { return .null }
            // Only text or a number is a date the column can store: another kind that `new Date`
            // reads (a boolean, an array) was written as NULL and cleared the bound (Astra
            // audit-102 #68). Swift only.
            let storable: Bool
            switch value {
            case .string?, .number?, nil: storable = true
            default: storable = false  // lint:allow switch-default every other wire kind is not a storable date
            }
            guard storable, dateIsValid(value) else {
                issues.append(ValidationIssue(message: "Invalid date for \"\(field)\""))
                return nil
            }
            return value
        }.optional
    }

    /// Bun's `new Date(value)` validity. A date-only text is read as Bun reads it: surrounding
    /// whitespace trimmed and any day 1-31 of a real month accepted, rolling the overflow
    /// (`"2025-02-30"` is 2 March). Every other value is `WireDate.isValid`.
    static func dateIsValid(_ value: WireValue?) -> Bool {
        if case .string(let text)? = value {
            let bytes = Array(TextWhitespace.trim(text).utf8)
            if bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
                [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy({ (48...57).contains(bytes[$0]) })
            {
                func number(_ range: Range<Int>) -> Int { range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) } }
                return (1...12).contains(number(5..<7)) && (1...31).contains(number(8..<10))
            }
        }
        return WireDate.isValid(value)
    }

    /// `nameField`: the custom message for a missing value, a non-string or blank text,
    /// then the trimmed value.
    static func nameField(_ message: String) -> ValidationSchema {
        ValidationSchema.transform(.errored(ValidationSchema.string, message)) { value, issues in
            guard case .string(let text)? = value else { return value }
            let trimmed = TextWhitespace.trim(text)
            if trimmed.isEmpty {
                issues.append(ValidationIssue(message: message))
                return nil
            }
            return .string(trimmed)
        }
    }

    /// `enumField`: the custom message for every issue of the enum.
    static func enumField(_ field: String, _ values: [String]) -> ValidationSchema {
        .errored(.enumeration(values), "\"\(field)\" must be one of: \(values.joined(separator: ", "))")
    }

    /// `boolField`: the custom message for a non-boolean.
    static func boolField(_ field: String) -> ValidationSchema {
        .errored(.boolean, "\"\(field)\" must be a boolean")
    }

    /// `assertValidCombination`, the cross-field rule of `createChartSchema` and
    /// `updateChartSchema`.
    static func assertValidCombination(_ value: WireValue?, _ issues: inout [ValidationIssue]) {
        guard case .object(let object)? = value else { return }
        guard let chartType = object["chartType"]?.stringValue, let chartVariant = object["chartVariant"]?.stringValue
        else { return }
        if ["line:stacked", "line:grouped", "area:grouped", "line:ranked", "area:ranked"]
            .contains("\(chartType):\(chartVariant)")
        {
            issues.append(
                ValidationIssue(message: "Invalid combination: chartType=\"\(chartType)\" with chartVariant=\"\(chartVariant)\""))
        }
    }

    /// `createChartSchema` (`.default`s resolved by the engine), as one `ValidationSchema`.
    static let createSchema = ValidationSchema
        .object(
            [
                ("name", nameField("Missing or invalid \"name\"")),
                ("chartType", enumField("chartType", ["line", "bar", "area"]).defaulted(.string("line"))),
                ("chartVariant", enumField("chartVariant", ["default", "stacked", "grouped", "ranked"])
                    .defaulted(.string("default"))),
                ("timeBucket", enumField("timeBucket", ["monthly", "yearly"]).defaulted(.string("monthly"))),
                ("categoryIds", intArrayField("categoryIds")),
                ("recipientIds", intArrayField("recipientIds").optional),
                ("tagIds", intArrayField("tagIds").optional),
                ("allCategories", boolField("allCategories").defaulted(.bool(false))),
                ("allRecipients", boolField("allRecipients").defaulted(.bool(false))),
                ("allTags", boolField("allTags").defaulted(.bool(false))),
                ("dateRangeStart", dateField("dateRangeStart")),
                ("dateRangeEnd", dateField("dateRangeEnd")),
            ], .strip)
        .check(.superRefine { value in
            var issues: [ValidationIssue] = []
            assertValidCombination(value, &issues)
            return issues
        })

    /// `updateChartSchema`.
    static let updateSchema = ValidationSchema
        .object(
            [
                ("name", nameField("Invalid \"name\"").optional),
                ("chartType", enumField("chartType", ["line", "bar", "area"]).optional),
                ("chartVariant", enumField("chartVariant", ["default", "stacked", "grouped", "ranked"]).optional),
                ("timeBucket", enumField("timeBucket", ["monthly", "yearly"]).optional),
                ("categoryIds", intArrayField("categoryIds").optional),
                ("recipientIds", intArrayField("recipientIds").optional),
                ("tagIds", intArrayField("tagIds").optional),
                ("allCategories", boolField("allCategories").optional),
                ("allRecipients", boolField("allRecipients").optional),
                ("allTags", boolField("allTags").optional),
                ("dateRangeStart", dateField("dateRangeStart")),
                ("dateRangeEnd", dateField("dateRangeEnd")),
            ], .strip)
        .check(.superRefine { value in
            var issues: [ValidationIssue] = []
            assertValidCombination(value, &issues)
            return issues
        })

    /// `parseInput(createChartSchema, req.body)`: the parsed object, with the 400 message
    /// of `formatZodIssues` (`path: message`, joined by `"; "`).
    static func createInput(_ value: WireValue?) throws -> ChartInput {
        input(try parse(createSchema, value))
    }

    static func updateInput(_ value: WireValue?) throws -> ChartInput {
        input(try parse(updateSchema, value))
    }

    /// `parseInput`: the parsed value, or the 400 of `formatZodIssues`.
    static func parse(_ schema: ValidationSchema, _ value: WireValue?) throws -> WireValue? {
        let payload = schema.run(ValidationPayload(value: value))
        guard payload.issues.isEmpty else {
            throw BackendHTTPError.validation(payload.issues.map(\.formatted).joined(separator: "; "))
        }
        return payload.value
    }

    /// The parsed object as the `SavedChartInput` the repository takes: only keys the
    /// schema emitted, undefined ones absent.
    static func input(_ value: WireValue?) -> ChartInput {
        guard case .object(let object)? = value else { return ChartInput() }
        var input = ChartInput()
        input.name = object["name"]?.stringValue
        input.chartType = object["chartType"]?.stringValue
        input.chartVariant = object["chartVariant"]?.stringValue
        input.timeBucket = object["timeBucket"]?.stringValue
        input.categoryIds = object["categoryIds"].map(Self.idList)
        input.recipientIds = object["recipientIds"].map(Self.idList)
        input.tagIds = object["tagIds"].map(Self.idList)
        if case .bool(let flag)? = object["allCategories"] { input.allCategories = flag }
        if case .bool(let flag)? = object["allRecipients"] { input.allRecipients = flag }
        if case .bool(let flag)? = object["allTags"] { input.allTags = flag }
        input.dateRangeStart = object["dateRangeStart"]
        input.dateRangeEnd = object["dateRangeEnd"]
        return input
    }

    static func idList(_ value: WireValue?) -> [Int] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap { item in
            if case .number(let number) = item, number == number.rounded() { return Int(exactly: number) }
            return nil
        }
    }

    /// A date bound as `writePlugin`'s `dateValue` converts it for the DATE column: text
    /// through PostgreSQL's date input (`ts_date`, so a timestamp keeps its written date
    /// and an out-of-range day is the 22008 500), a number bound raw (the column's type
    /// check answers the 500), null as null.
    static func dateValue(_ value: WireValue?) -> (placeholder: String, value: SQLValue) {
        switch value {
        case .string(let text)?: return ("ts_date(?)", .text(text))
        case .number(let number)?: return ("?", .real(number))
        case nil, .null?, .bool?, .array?, .object?: return ("?", .null)
        }
    }

    /// `create`: one transaction around the insert and the membership writes, answering
    /// the chart `readById` returns.
    static func create(_ session: BackendSession, _ input: ChartInput) throws -> Answer<OpenAPI.SavedChart> {
        guard let name = input.name else {
            throw BackendHTTPError.validation("saved chart insert needs a name")
        }
        let start = Self.dateValue(input.dateRangeStart)
        let end = Self.dateValue(input.dateRangeEnd)
        let row = try session.transaction { () throws -> SavedChartRow? in
            let inserted = try session.row(
                """
                INSERT INTO saved_charts (name, chart_type, all_categories, all_recipients, all_tags,
                  chart_variant, time_bucket, date_range_start, date_range_end)
                VALUES (?, ?, ?, ?, ?, ?, ?, \(start.placeholder), \(end.placeholder)) RETURNING id
                """,
                [
                    .text(name),
                    input.chartType.map(SQLValue.text) ?? .null,
                    .integer(input.allCategories == true ? 1 : 0),
                    .integer(input.allRecipients == true ? 1 : 0),
                    .integer(input.allTags == true ? 1 : 0),
                    input.chartVariant.map(SQLValue.text) ?? .null,
                    input.timeBucket.map(SQLValue.text) ?? .null,
                    start.value,
                    end.value,
                ])
            guard let id = try inserted?.integerId("id") else {
                throw SQLRowDecodingError(column: "id", problem: "the saved chart insert returned no row")
            }
            try replaceMemberships(session, chart: id, input: input)
            return try readById(session, id: id)
        }
        guard let chart = row else {
            throw BackendHTTPError.validation("saved chart insert needs a name")
        }
        return Answer(status: 201, try chart.screenValue())
    }

    /// `translateMembershipError`: a dangling membership id is the service's 400, whatever
    /// else the constraint error would have answered.
    /// PostgreSQL's foreign-key SQLSTATE, which `translateMembershipError` matches.
    static let foreignKey = "23503"

    static func membershipError(_ error: any Error) -> any Error {
        if let error = error as? DatabaseError, error.code == Self.foreignKey {
            return BackendHTTPError.validation("One or more selected saved-chart filters no longer exist.")
        }
        return error
    }

    // MARK: - PATCH /api/saved-charts/:id

    /// `update`: undefined fields left unchanged, null clearing a date bound, membership
    /// sets replaced only when present.
    static func update(_ session: BackendSession, id: Int, input: ChartInput) throws -> Answer<OpenAPI.SavedChart> {
        let row = try session.transaction { () throws -> SavedChartRow? in
            let locked = try session.row("SELECT id FROM saved_charts WHERE id = ?", [.integer(Int64(id))])
            guard locked != nil else { return nil }
            var sets: [String] = []
            var arguments: [SQLValue] = []
            if let name = input.name {
                sets.append("name = ?")
                arguments.append(.text(name))
            }
            if let chartType = input.chartType {
                sets.append("chart_type = ?")
                arguments.append(.text(chartType))
            }
            if let allCategories = input.allCategories {
                sets.append("all_categories = ?")
                arguments.append(.integer(allCategories ? 1 : 0))
            }
            if let allRecipients = input.allRecipients {
                sets.append("all_recipients = ?")
                arguments.append(.integer(allRecipients ? 1 : 0))
            }
            if let allTags = input.allTags {
                sets.append("all_tags = ?")
                arguments.append(.integer(allTags ? 1 : 0))
            }
            if let chartVariant = input.chartVariant {
                sets.append("chart_variant = ?")
                arguments.append(.text(chartVariant))
            }
            if let timeBucket = input.timeBucket {
                sets.append("time_bucket = ?")
                arguments.append(.text(timeBucket))
            }
            if let dateRangeStart = input.dateRangeStart {
                let date = dateValue(dateRangeStart)
                sets.append("date_range_start = \(date.placeholder)")
                arguments.append(date.value)
            }
            if let dateRangeEnd = input.dateRangeEnd {
                let date = dateValue(dateRangeEnd)
                sets.append("date_range_end = \(date.placeholder)")
                arguments.append(date.value)
            }
            if !sets.isEmpty {
                arguments.append(.integer(Int64(id)))
                try session.write("UPDATE saved_charts SET \(sets.joined(separator: ", ")) WHERE id = ?", arguments)
            }
            try replaceMemberships(session, chart: id, input: input)
            return try readById(session, id: id)
        }
        guard let chart = row else { throw BackendHTTPError.notFound("Saved chart not found") }
        return Answer(try chart.screenValue())
    }

    // MARK: - DELETE /api/saved-charts/:id

    /// `delete`: 204 when a row went, else the route's 404.
    static func delete(_ session: BackendSession, id: Int) throws -> HandlerResult {
        let deleted = try session.row(
            "DELETE FROM saved_charts WHERE id = ? RETURNING id", [.integer(Int64(id))])
        guard deleted != nil else { throw BackendHTTPError.notFound("Saved chart not found") }
        return HandlerResult(status: 204, data: .null)
    }

    // MARK: - Shared SQL

    /// `selectCharts` with `WHERE sc.id = ?`.
    static func readById(_ session: BackendSession, id: Int) throws -> SavedChartRow? {
        try session.row(
            """
            SELECT sc.id, sc.name, sc.chart_type,
              (SELECT json_group_array(member.id) FROM (SELECT category_id AS id FROM saved_chart_categories
                 WHERE saved_chart_id = sc.id ORDER BY category_id) AS member) AS "category_ids::json",
              (SELECT json_group_array(member.id) FROM (SELECT recipient_id AS id FROM saved_chart_recipients
                 WHERE saved_chart_id = sc.id ORDER BY recipient_id) AS member) AS "recipient_ids::json",
              (SELECT json_group_array(member.id) FROM (SELECT tag_id AS id FROM saved_chart_tags
                 WHERE saved_chart_id = sc.id ORDER BY tag_id) AS member) AS "tag_ids::json",
              sc.all_categories, sc.all_recipients, sc.all_tags, sc.chart_variant, sc.time_bucket,
              to_char(sc.date_range_start, 'YYYY-MM-DD') AS date_range_start,
              to_char(sc.date_range_end, 'YYYY-MM-DD') AS date_range_end,
              sc.created_at, sc.updated_at
            FROM saved_charts AS sc WHERE sc.id = ?
            """,
            [.integer(Int64(id))]).map(SavedChartRow.init)
    }

    /// `replaceMemberships`: delete-plus-insert of only the sets present in the input,
    /// unique ids ascending, folded through `json_each`.
    static func replaceMemberships(_ session: BackendSession, chart: Int, input: ChartInput) throws {
        let memberships: [(table: String, column: String, ids: [Int]?)] = [
            ("saved_chart_categories", "category_id", input.categoryIds),
            ("saved_chart_recipients", "recipient_id", input.recipientIds),
            ("saved_chart_tags", "tag_id", input.tagIds),
        ]
        for membership in memberships {
            guard let ids = membership.ids else { continue }
            let unique = Array(Set(ids)).sorted()
            try session.write(
                "DELETE FROM \(membership.table) WHERE saved_chart_id = ?", [.integer(Int64(chart))])
            if unique.isEmpty { continue }
            let json = "[" + unique.map(String.init).joined(separator: ",") + "]"
            try session.write(
                """
                INSERT INTO \(membership.table) (saved_chart_id, \(membership.column))
                SELECT ?, value FROM json_each(?)
                """,
                [.integer(Int64(chart)), .text(json)])
        }
    }
}

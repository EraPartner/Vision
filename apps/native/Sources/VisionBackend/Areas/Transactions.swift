import Foundation
import VisionNativeCore

/// An enriched `transactions` row (`enrichedTransactionDbRowSchema`) with its tags, as
/// `formatTransaction` of `routes/transactions.ts` answers it.
struct TransactionRow: Sendable {
    struct Tag: Sendable {
        let id: Int
        let slug: String
        let color: String?
        let isActive: Bool

        var json: JSONValue {
            .object([
                "id": .int(id), "slug": .string(slug), "color": color.map(JSONValue.string) ?? .null,
                "is_active": .bool(isActive),
            ])
        }

        var screenValue: OpenAPI.TransactionTagRef {
            OpenAPI.TransactionTagRef(id: TagID(rawValue: id), slug: slug, color: color, isActive: isActive)
        }
    }

    let id: TransactionID
    let date: String
    let amount: String
    let currency: String?
    let balance: String?
    let memo: String?
    let comment: String?
    let bankAccount: String?
    let accountId: AccountID?
    let recipientId: RecipientID?
    let categoryId: CategoryID?
    let effectiveCategoryId: CategoryID?
    let isActive: Bool
    let isTransfer: Bool
    let transferPeerId: TransactionID?
    let transferSource: String?
    let createdAt: Instant?
    let updatedAt: Instant?
    let recipientName: String?
    let categoryName: String?
    /// The balance after this row over the listed rows; nil when the list did not ask for it.
    var runningBalance: String?
    var tags: [Tag] = []
    /// `amount_eur` after `convertRowsToEur`; nil when the list did not normalize.
    var amountEur: Double?
    var amountEurUnconverted = false

    init(_ row: SQLRow) throws {
        func optionalInt(_ column: String) throws -> Int? {
            guard try row.optionalInt64(column) != nil else { return nil }
            return try row.integerId(column)
        }
        func optionalInstant(_ column: String) throws -> Instant? {
            guard try row.optionalText(column) != nil else { return nil }
            return try row.instant(column)
        }
        func has(_ column: String) -> Bool { row.columns.indexes[column] != nil }
        id = TransactionID(rawValue: try row.integerId("id"))
        date = try row.text("date")
        amount = try row.text("amount")
        currency = try row.optionalText("currency")
        balance = try row.optionalText("balance")
        memo = try row.optionalText("memo")
        comment = try row.optionalText("comment")
        bankAccount = try row.optionalText("bank_account")
        accountId = try optionalInt("account_id").map { AccountID(rawValue: $0) }
        recipientId = try optionalInt("recipient_id").map { RecipientID(rawValue: $0) }
        categoryId = try optionalInt("category_id").map { CategoryID(rawValue: $0) }
        if has("effective_category_id") {
            effectiveCategoryId = try optionalInt("effective_category_id").map { CategoryID(rawValue: $0) }
        } else {
            effectiveCategoryId = nil
        }
        isActive = try row.bool("is_active")
        isTransfer = try row.bool("is_transfer")
        transferPeerId = try optionalInt("transfer_peer_id").map { TransactionID(rawValue: $0) }
        transferSource = try row.optionalText("transfer_source")
        createdAt = try optionalInstant("created_at")
        updatedAt = try optionalInstant("updated_at")
        recipientName = try row.optionalText("recipient_name")
        categoryName = try row.optionalText("category_name")
    }

    /// `toNumber(toDecimal(text))`.
    static func number(_ text: String) -> Double { NumberText.fromString(text) }

    static func json(_ value: Double) -> JSONValue { WireValue.number(value).envelopeValue }

    /// `formatTransaction`.
    var json: JSONValue {
        func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        func optionalId<Tag>(_ value: IntIdentifier<Tag>?) -> JSONValue { value.map { JSONValue.int($0.rawValue) } ?? .null }
        func nonEmpty(_ value: String?) -> JSONValue { value.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null }
        let amountNumber = Self.number(amount)
        var fields: [String: JSONValue] = [
            "id": .int(id.rawValue), "transaction_date": .string(date), "bank_account": text(bankAccount),
            "account_id": optionalId(accountId), "is_transfer": .bool(isTransfer), "transfer_peer_id": optionalId(transferPeerId),
            "transfer_source": text(transferSource), "recipient_id": optionalId(recipientId),
            "recipient_name": nonEmpty(recipientName), "memo": text(memo), "amount": Self.json(amountNumber),
            "amount_eur": Self.json(amountEur ?? amountNumber), "currency": text(currency),
            "balance": balance.map { Self.json(Self.number($0)) } ?? .null,
            "category_id": optionalId(effectiveCategoryId ?? categoryId), "category_name": nonEmpty(categoryName),
            "comment": text(comment), "tags": .array(tags.map(\.json)), "is_active": .bool(isActive),
            "created_at": createdAt.map { JSONValue.string($0.text) } ?? .null,
            "updated_at": updatedAt.map { JSONValue.string($0.text) } ?? .null, "links": .array([]),
        ]
        if amountEurUnconverted { fields["amount_eur_unconverted"] = .bool(true) }
        if let runningBalance { fields["running_balance"] = Self.json(Self.number(runningBalance)) }
        return .object(fields)
    }

    /// The row as the screens hold it.
    func screenValue() throws -> OpenAPI.Transaction {
        func nonEmpty(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
        let amountNumber = Self.number(amount)
        let screenAmount = try ScreenValue.decimal(amountNumber)
        return OpenAPI.Transaction(
            id: id, transactionDate: try ScreenValue.day(date), accountId: accountId, isTransfer: isTransfer,
            transferPeerId: transferPeerId, transferSource: transferSource, bankAccount: bankAccount,
            recipientId: recipientId, recipientName: nonEmpty(recipientName), memo: memo, amount: screenAmount,
            amountEur: try amountEur.map { try ScreenValue.decimal($0) } ?? screenAmount,
            amountEurUnconverted: amountEurUnconverted ? true : nil, currency: try ScreenValue.currency(ifPresent: currency),
            balance: try ScreenValue.decimal(ifPresent: balance.map(Self.number)),
            runningBalance: try ScreenValue.decimal(ifPresent: runningBalance.map(Self.number)),
            categoryId: effectiveCategoryId ?? categoryId, categoryName: nonEmpty(categoryName), comment: comment,
            isActive: isActive, tags: tags.map(\.screenValue), createdAt: createdAt, updatedAt: updatedAt, links: [])
    }
}

/// `routes/transactions.ts` over `transactionService` and `transactionRepository.ts` for the
/// reads: the list (with the uncategorised queue, running balances and EUR normalization) and
/// one transaction. Writes, bulk actions, exports and transfers stay on Bun for now.
enum TransactionsArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, followUps: LedgerFollowUps
    ) {
        backend.serve(OpenAPIOperations.GetTransactions.self) { request in
            let query = try TransactionsArea.listQuery(request)
            return try await database.run { session in try TransactionsArea.list(session, query) }
        }
        backend.serve(OpenAPIOperations.GetTransaction.self) { request in
            let id = try TransactionsArea.pathId(request)
            return try await database.run { session in
                guard let row = try TransactionsArea.getById(session, id) else {
                    throw BackendHTTPError.notFound("Transaction with ID \(id.rawValue) not found")
                }
                return Answer(value: try row.screenValue(), data: row.json)
            }
        }
        backend.serve(OpenAPIOperations.CreateTransaction.self) { request in
            let fields = try TransactionsArea.createFields(request)
            let result = try await database.run { session in try TransactionsArea.create(session, fields: fields) }
            // transactionService.ts: every successful create, update and delete schedules the
            // transfer reconcile (and through it the aggregation refresh).
            followUps.scheduleReconcile()
            return result
        }
        backend.serve(OpenAPIOperations.UpdateTransaction.self) { request in
            let id = try TransactionsArea.pathId(request)
            let result = try await database.run { session in
                try TransactionsArea.update(session, id: id, request: request)
            }
            followUps.scheduleReconcile()
            return result
        }
        backend.serve(OpenAPIOperations.DeleteTransaction.self) { request in
            let id = try TransactionsArea.pathId(request)
            let root = await database.attachmentsDirectory
            let result = try await database.run { session in
                try TransactionsArea.delete(session, id: id, root: root)
            }
            followUps.scheduleReconcile()
            return result
        }
    }

    // MARK: - Request input

    /// `entityIdParamsSchema(TransactionIdSchema)`: "id must be a positive integer".
    static func pathId(_ request: InProcessRequest) throws -> TransactionID {
        guard let raw = request.pathParameters["id"], let id = RequestID.valid(.string(raw)) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        return TransactionID(rawValue: Int(id))
    }

    /// A query parameter as Express's parser holds it: absent, one string, or the array of a
    /// repeated key.
    static func raw(_ request: InProcessRequest, _ key: String) -> WireValue? {
        let values = request.queryItems.filter { $0.name == key }.map { WireValue.string($0.value ?? "") }
        if values.isEmpty { return nil }
        return values.count == 1 ? values[0] : .array(values)
    }

    /// `assertOptionalId`: absent or empty is no filter; anything else must be a valid id.
    static func optionalId(_ value: WireValue?, _ field: String, _ issues: inout [String]) -> Int? {
        guard let value, value != .null, value != .string("") else { return nil }
        guard let id = RequestID.valid(value) else {
            issues.append("\(field) must be a positive integer")
            return nil
        }
        return Int(id)
    }

    /// `assertYmd` (`validateDateString`): `YYYY-MM-DD` that JavaScriptCore's `Date` reads,
    /// which takes any month 1–12 and day 1–31.
    /// The typed form of the same rule (ADR-276): a `YYYY-MM-DD` shape with a real month and
    /// day-of-month range, as the typed services validate a date filter without the wire value.
    static func ymd(_ text: String, _ field: String, _ issues: inout [String]) -> String? {
        guard isYmdShape(text) else {
            issues.append("\(field) must be in YYYY-MM-DD format")
            return nil
        }
        let bytes = Array(text.utf8)
        func number(_ range: Range<Int>) -> Int { range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) } }
        guard (1...12).contains(number(5..<7)), (1...31).contains(number(8..<10)) else {
            issues.append("\(field) is not a valid date")
            return nil
        }
        return text
    }

    static func ymd(_ value: WireValue?, _ field: String, _ issues: inout [String]) -> String? {
        guard let value, value != .null, value != .string(""), value != .bool(false) else { return nil }
        guard case .string(let text) = value, isYmdShape(text) else {
            issues.append("\(field) must be in YYYY-MM-DD format")
            return nil
        }
        let bytes = Array(text.utf8)
        func number(_ range: Range<Int>) -> Int { range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) } }
        let month = number(5..<7)
        let day = number(8..<10)
        guard (1...12).contains(month), (1...31).contains(day) else {
            issues.append("\(field) is not a valid date")
            return nil
        }
        return text
    }

    static func isYmdShape(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return false }
        return [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy { (48...57).contains(bytes[$0]) }
    }

    /// `singleQueryValue`: a repeated key is "<name> must be a single value".
    static func single(_ value: WireValue?, _ field: String, _ issues: inout [String]) -> String? {
        switch value {
        case .string(let text)?: return text
        case nil: return nil
        case .null?, .bool?, .number?, .array?, .object?:
            issues.append("\(field) must be a single value")
            return nil
        }
    }

    /// `parseIdListQueryParam`: comma-separated ids; absent or empty is no filter.
    static func idList(_ value: WireValue?, _ field: String, _ issues: inout [String]) -> [Int]? {
        guard let value else { return nil }
        let joined = value.wireString
        if joined.isEmpty { return nil }
        var ids: [Int] = []
        for element in joined.split(separator: ",", omittingEmptySubsequences: false) {
            guard let id = RequestID.valid(.string(String(element))) else {
                issues.append("\(field) contains invalid value: \(element)")
                return nil
            }
            ids.append(Int(id))
        }
        return ids
    }

    /// `parseBooleanQueryParam` over the raw value.
    static func flag(_ value: WireValue?, default defaultValue: Bool) -> Bool {
        guard let value else { return defaultValue }
        return QueryInput.boolean(value.wireString, default: defaultValue)
    }

    /// `value === a || value === b ? value : undefined`.
    static func oneOf(_ value: WireValue?, _ allowed: Set<String>) -> String? {
        guard case .string(let text)? = value, allowed.contains(text) else { return nil }
        return text
    }

    struct ListQuery: Sendable {
        var filters = TransactionWhere()
        var limit = IntegralDouble(value: 50)
        var offset = IntegralDouble(value: 0)
        var sortBy: String?
        var sortDir: String?
        var includeBalance = false
        var uncategorised = false
        var normalizeToEur = false
        // lint:allow raw-currency free text from the query, upper-cased and looked up as given
        var targetCurrency: String?
    }

    /// `transactionFilterQueryShape` read in the schema's order, every issue collected.
    static func filterFields(_ request: InProcessRequest, _ issues: inout [String]) -> (TransactionWhere, ListQuery) {
        func value(_ key: String) -> WireValue? { raw(request, key) }
        var filters = TransactionWhere()
        var query = ListQuery()
        filters.transactionId = optionalId(value("transaction_id"), "transaction_id", &issues).map { TransactionID(rawValue: $0) }
        filters.startDate = ymd(value("start_date"), "start_date", &issues)
        filters.endDate = ymd(value("end_date"), "end_date", &issues)
        filters.accountId = optionalId(value("account_id"), "account_id", &issues).map { AccountID(rawValue: $0) }
        filters.bankAccount = single(value("bank_account"), "bank_account", &issues).flatMap { $0.isEmpty ? nil : $0 }
        filters.categoryId = optionalId(value("category_id"), "category_id", &issues).map { CategoryID(rawValue: $0) }
        filters.categoryIds = idList(value("category_ids"), "category_ids", &issues)
        filters.recipientId = optionalId(value("recipient_id"), "recipient_id", &issues).map { RecipientID(rawValue: $0) }
        filters.recipientGroupId = optionalId(value("recipient_group_id"), "recipient_group_id", &issues)
            .map { RecipientID(rawValue: $0) }
        filters.recipientName = single(value("recipient_name"), "recipient_name", &issues)
            .flatMap { $0.isEmpty ? nil : $0 }
        filters.search = single(value("search"), "search", &issues).flatMap { search in
            search.isEmpty ? nil : String(decoding: Array(search.utf16.prefix(200)), as: UTF16.self)
        }
        filters.active = flag(value("active"), default: true)
        query.sortBy = single(value("sort_by"), "sort_by", &issues).flatMap { $0.isEmpty ? nil : $0 }
        query.sortDir = oneOf(value("sort_dir"), ["asc", "desc"])
        query.includeBalance = flag(value("include_balance"), default: false)
        filters.transactionType = oneOf(value("transaction_type"), ["income", "expense"])
            .flatMap(TransactionWhere.Direction.init)
        let signed = flag(value("amount_signed"), default: false)
        filters.amountSigned = signed
        let exact = parseAmountFilter(value("amount_exact"), signed: signed)
        filters.amountMin = exact ?? parseAmountFilter(value("amount_min"), signed: signed)
        filters.amountMax = exact ?? parseAmountFilter(value("amount_max"), signed: signed)
        if let tags = value("tags"), tags != .string("") {
            let slugs = tags.wireString.split(separator: ",", omittingEmptySubsequences: false)
                .map { TextWhitespace.trim(String($0)).lowercased() }.filter { !$0.isEmpty }
            filters.tagSlugs = slugs.isEmpty ? nil : slugs
        }
        return (filters, query)
    }

    /// `transactionListQuerySchema`: the filters, then the queue, normalization and target
    /// currency, then `parsePagination` capped at 5000.
    static func listQuery(_ request: InProcessRequest) throws -> ListQuery {
        var issues: [String] = []
        var (filters, query) = filterFields(request, &issues)
        query.uncategorised = flag(raw(request, "uncategorised"), default: false)
        query.normalizeToEur = flag(raw(request, "normalize_to_eur"), default: false)
        query.targetCurrency = single(raw(request, "target_currency"), "target_currency", &issues)
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        if query.uncategorised {
            filters.categoryId = nil
            filters.categoryIds = nil
            filters.active = true
        }
        query.filters = filters
        query.limit = .clamped(request.query("limit"), min: 1, max: 5000, fallback: 50)
        query.offset = .clamped(request.query("offset"), min: 0, fallback: 0)
        return query
    }

    // MARK: - SQL

    static let joins = """
          LEFT JOIN recipients r ON t.recipient_id = r.id
          LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
          LEFT JOIN categories c ON t.category_id = c.id
          LEFT JOIN categories rc ON r.default_category_id = rc.id AND t.category_is_none = 0
          LEFT JOIN categories pc ON pr.default_category_id = pc.id AND t.category_is_none = 0
          LEFT JOIN accounts acct ON t.account_id = acct.id
        """

    static let countJoins = "LEFT JOIN recipients r ON t.recipient_id = r.id"

    static let effectiveCategoryId = """
        COALESCE(t.category_id, \
        CASE WHEN t.category_is_none = 0 THEN COALESCE(r.default_category_id, pr.default_category_id) END)
        """

    static let categoryName = """
        CASE
                       WHEN c.id IS NOT NULL THEN c.path_name
                       WHEN rc.id IS NOT NULL THEN rc.path_name
                       WHEN pc.id IS NOT NULL THEN pc.path_name
                       ELSE NULL
                     END
        """

    static let recipientName = "COALESCE(pr.name, r.name)"

    static let projection = """
        SELECT t.*,
                     acct.name AS bank_account,
                     \(recipientName) AS recipient_name,
                     \(effectiveCategoryId) AS effective_category_id,
                     \(categoryName) AS category_name
        """

    private static let dateColumn = "t.date"

    /// `TRANSACTION_SORT_COLUMNS`.
    static let sortColumns: [String: String] = [
        "date": dateColumn, "amount": "dec_key(t.amount)", "memo": "t.memo", "recipient": recipientName,
        "category": categoryName, "bank": "acct.name", "currency": "t.currency",
    ]

    /// The `sort_by` key of the category column.
    static let categorySortKey = "category"

    /// `transactionOrderBy`.
    /// Ties on a day break by bank chronology before id, as the running-balance window
    /// orders them, so the balances read in display order (Astra report 1, finding 49).
    static func orderBy(_ sortBy: String?, _ sortDir: String?) -> String {
        let newestFirst = AccountBalanceSQL.newestFirst("t")
        guard let sortBy, let column = sortColumns[sortBy] else { return newestFirst }
        // lint:allow string-literal-compare the sort parameter's own word
        let direction = sortDir == "asc" ? "ASC NULLS LAST" : "DESC NULLS FIRST"
        return "\(column) \(direction), \(newestFirst)"
    }

    /// `enrichedPage`. The page is picked by id first, so only its own rows are read whole and
    /// joined to the names they show (`CROSS JOIN` keeps SQLite to that order).
    static func enrichedPage(
        _ clause: TransactionWhere.Clause, sortBy: String?, sortDir: String?, limit: SQLValue, offset: SQLValue
    ) -> (String, [SQLValue]) {
        let order = orderBy(sortBy, sortDir)
        return (
            """
            WITH page AS MATERIALIZED (
              SELECT t.id
              FROM transactions t
              \(joins)
              WHERE \(clause.sql)
              ORDER BY \(order) LIMIT ? OFFSET ?
            )
            \(projection)
            FROM page
            CROSS JOIN transactions t ON t.id = page.id
            \(joins)
            ORDER BY \(order)
            """, clause.arguments + [limit, offset]
        )
    }

    /// The rows with the running balance of their account and currency after each.
    private static func withBalances(_ session: BackendSession, _ rows: [TransactionRow]) throws -> [TransactionRow] {
        let balances = try LedgerBalances.balances(session, after: rows)
        return rows.map { row in
            var row = row
            row.runningBalance = balances[row.id]?.description
            return row
        }
    }

    /// `attachTagsToRows`.
    static func attachTags(_ session: BackendSession, _ rows: [TransactionRow]) throws -> [TransactionRow] {
        if rows.isEmpty { return [] }
        let ids = WireValue.array(rows.map { .int($0.id.rawValue) }).jsonText
        let tagRows = try session.rows(
            """
            select "tt"."transaction_id", "tg"."id", "tg"."slug", "tg"."color", "tg"."is_active" from "transaction_tags" as "tt" \
            inner join "tags" as "tg" on "tg"."id" = "tt"."tag_id" \
            where tt.transaction_id IN (SELECT value FROM json_each(?))
            """, [.text(ids)])
        var tags: [Int: [TransactionRow.Tag]] = [:]
        for row in tagRows {
            let transaction = try row.integerId("transaction_id")
            let tag = TransactionRow.Tag(
                id: try row.integerId("id"), slug: try row.text("slug"), color: try row.optionalText("color"),
                isActive: try row.bool("is_active"))
            tags[transaction, default: []].append(tag)
        }
        return rows.map { row in
            var row = row
            row.tags = tags[row.id.rawValue] ?? []
            return row
        }
    }

    static func getById(_ session: BackendSession, _ id: TransactionID) throws -> TransactionRow? {
        guard
            let row = try session.row(
                "\(projection)\n    FROM \"transactions\" t\n    \(joins)\n   WHERE t.id = ?", [id.sqlValue])
        else { return nil }
        return try attachTags(session, [TransactionRow(row)]).first
    }

    /// One page of rows, without their tags or the filtered count.
    static func page(_ session: BackendSession, _ query: ListQuery) throws -> [TransactionRow] {
        let clause = query.filters.clause
        // An index holds the rows by day; any other order looks at every row.
        let sortsByDay = query.sortBy.flatMap { sortColumns[$0] }.map { $0 == dateColumn } ?? true
        let (pageSQL, arguments) = enrichedPage(
            sortsByDay ? clause : query.filters.ledgerClause, sortBy: query.sortBy, sortDir: query.sortDir,
            limit: query.limit.sqlValue, offset: query.offset.sqlValue)
        let rows = try session.rows(pageSQL, arguments).map(TransactionRow.init)
        guard query.includeBalance else { return rows }
        return try withBalances(session, rows)
    }

    /// `getAllWithCount`: the screen and the filtered count. The pages of one list share the count
    /// through `counts` until something is written.
    static func allWithCount(
        _ session: BackendSession, _ query: ListQuery, counts: ResponseMemo<Int>? = nil
    ) throws -> ([TransactionRow], Int) {
        let clause = query.filters.filtersAmounts ? query.filters.ledgerClause : query.filters.clause
        let rows = try page(session, query)
        func count() throws -> Int {
            let row = try session.row(
                "SELECT COUNT(*) AS total FROM transactions t \(countJoins) WHERE \(clause.sql)", clause.arguments)
            return Int(try row?.int64("total") ?? 0)
        }
        let total =
            try counts?.resolve(
                key: "\(clause.sql)|\(clause.arguments)", stamp: session.changeStamp(), count) ?? count()
        return (try attachTags(session, rows), total)
    }

    /// The total of `uncategorisedWithCount` alone, for the badges and prompts that show only the
    /// number (consolidated-95 #13).
    static func uncategorisedCount(_ session: BackendSession, _ query: ListQuery) throws -> Int {
        let clause = query.filters.clause
        let row = try session.row(
            """
            SELECT count(*) AS total
            FROM transactions t
            \(countJoins)
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            WHERE \(clause.sql)
              AND \(effectiveCategoryId) IS NULL
            """, clause.arguments)
        return Int(try row?.int64("total") ?? 0)
    }

    /// `getUncategorisedWithCount`: the active rows whose effective category is NULL.
    static func uncategorisedWithCount(_ session: BackendSession, _ query: ListQuery) throws -> ([TransactionRow], Int) {
        let clause = query.filters.clause
        // Every row here is uncategorised, and the category joins are absent: the category
        // sort would name tables this query lacks (Astra report 1, finding 12).
        let order = orderBy(query.sortBy == categorySortKey ? nil : query.sortBy, query.sortDir)
        let uncategorisedWhere = "\(clause.sql)\n      AND \(effectiveCategoryId) IS NULL"
        let uncategorisedJoins = """
              LEFT JOIN recipients r ON t.recipient_id = r.id
              LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
              LEFT JOIN accounts acct ON t.account_id = acct.id
            """
        let sql = """
            WITH total_cte AS (
                SELECT count(*) AS total
                FROM transactions t
                \(countJoins)
                LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
                WHERE \(uncategorisedWhere)
              ),
              uncategorised_rows AS (
                SELECT t.*,
                       acct.name AS bank_account,
                       r.name AS recipient_name,
                       NULL AS category_name,
                       CAST(ROW_NUMBER() OVER (ORDER BY \(order)) AS TEXT) AS _row_order
                FROM transactions t
                \(uncategorisedJoins)
                WHERE \(uncategorisedWhere)
                ORDER BY \(order)
                LIMIT ? OFFSET ?
              )
              SELECT u.*,
                     tc.total AS total_count
              FROM total_cte tc
              LEFT JOIN uncategorised_rows u ON true
              ORDER BY CAST(u._row_order AS INTEGER) NULLS LAST
            """
        let arguments = clause.arguments + clause.arguments + [query.limit.sqlValue, query.offset.sqlValue]
        let rows = try session.rows(sql, arguments)
        let total = Int(try rows.first?.optionalInt64("total_count") ?? 0)
        var page = try rows.filter { try $0.optionalInt64("id") != nil }.map(TransactionRow.init)
        if query.includeBalance { page = try withBalances(session, page) }
        return (try attachTags(session, page), total)
    }

    // MARK: - EUR normalization

    /// `getRates` (`loadFromDatabase`): EUR at 1 and every latest stored rate as a number.
    static func latestRates(_ session: BackendSession) throws -> [String: Double] {
        var rates = ["EUR": 1.0]
        for row in try session.rows("SELECT currency_code, rate_to_eur FROM exchange_rates WHERE is_latest = 1") {
            rates[try row.text("currency_code")] = TransactionRow.number(try row.text("rate_to_eur"))
        }
        return rates
    }

    /// `(value || "EUR").toUpperCase().trim()`.
    static func currencyKey(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "EUR" }
        return TextWhitespace.trim(value.uppercased())
    }

    /// `convertRowsToEur` at the latest rates, marking each row it cannot convert; returns what it
    /// left out.
    static func normalize(
        _ rows: inout [TransactionRow], to target: String?, rates: [String: Double]
    ) -> Unconverted {
        let targetKey = currencyKey(target)
        // lint:allow string-literal-compare the euro is the base of the rates
        func rate(_ code: String) -> Double? { code == "EUR" ? 1 : rates[code] }
        var count = 0
        var currencies = Set<String>()
        for index in rows.indices {
            let currency = currencyKey(rows[index].currency)
            let amount = TransactionRow.number(rows[index].amount)
            if currency == targetKey {
                rows[index].amountEur = amount
                continue
            }
            guard let from = rate(currency), from != 0, let to = rate(targetKey), to != 0 else {
                rows[index].amountEurUnconverted = true
                count += 1
                currencies.insert(currency)
                continue
            }
            rows[index].amountEur = (amount * from) / to
        }
        return Unconverted(count: count, currencies: RecipientText.sortedUTF16(Array(currencies)))
    }

    /// The rows a normalized read could not convert, and their currencies.
    struct Unconverted: Sendable {
        let count: Int
        let currencies: [String]

        var json: [String: JSONValue] {
            ["unconverted_count": .int(count), "unconverted_currencies": .array(currencies.map(JSONValue.string))]
        }
    }

    // MARK: - GET /api/transactions

    static func list(
        _ session: BackendSession, _ query: ListQuery, counts: ResponseMemo<Int>? = nil
    ) throws -> Answer<OpenAPI.TransactionList> {
        let page = try
            (query.uncategorised
            ? uncategorisedWithCount(session, query) : allWithCount(session, query, counts: counts))
        var rows = page.0
        let total = page.1
        let unconverted: Unconverted?
        if query.normalizeToEur {
            let target = query.targetCurrency.flatMap { $0.isEmpty ? nil : $0 } ?? "EUR"
            let rates = try latestRates(session)
            unconverted = normalize(&rows, to: target, rates: rates)
        } else {
            unconverted = nil
        }
        let shown = rows
        return Answer(
            value: OpenAPI.TransactionList(
                total: total, limit: try query.limit.screenValue(),
                offset: try query.offset.screenValue(), items: try shown.map { try $0.screenValue() },
                links: [], unconvertedCount: unconverted?.count,
                unconvertedCurrencies: try unconverted?.currencies.map { try ScreenValue.currency($0) }),
            data: .object([
                "total": .int(total), "limit": query.limit.json, "offset": query.offset.json, "links": .array([]),
                "items": .array(shown.map(\.json)),
            ].merging(unconverted?.json ?? [:]) { $1 }))
    }

    // MARK: - POST / (create, port 11)

    /// `assertCurrency`: null and "" clear; anything else must read as ISO (upper-cased).
    static func currencyCode(_ value: WireValue?, issues: inout [String]) -> String? {
        guard let value, value != .null, value != .string("") else { return nil }
        let code = TextWhitespace.trim(value.wireString.uppercased())
        guard AccountsArea.isCurrencyCode(code) else {
            issues.append("currency: currency must be a 3-letter ISO code")
            return nil
        }
        return code
    }

    /// `validateId`: a positive integer up to int32, as number or digits string.
    static func validId(_ value: WireValue?) -> Int? {
        if let text = value?.stringValue, !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) {
            return Int(text).flatMap { $0 >= 1 && $0 <= 2_147_483_647 ? $0 : nil }
        }
        guard case .number(let number)? = value, number.isFinite else { return nil }
        guard number == number.rounded(), number >= 1, number <= 2_147_483_647 else { return nil }
        return Int(number)
    }

    /// `createTransactionSchema`: the leaf checks in shape order, then the superRefine
    /// checks (zod collects both, reading a failed leaf as undefined).
    static func createFields(_ request: InProcessRequest) throws -> WireObject {
        try createFields(try RequestBody.parseWire(request.body))
    }

    /// The create body's typed crossing (ADR-276): the native service hands the encoded
    /// body's value to the same parse — no JSON text; the parity envelope keeps the byte
    /// parse above.
    static func createFields(_ body: WireValue?) throws -> WireObject {
        guard case .object(var object)? = body ?? .object(WireObject()) else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \((body ?? .null).validationTypeName)")
        }
        var issues: [String] = []
        var account: Int?

        // tags: only "is an array" is checked; the items pass through unchecked.
        if let tags = object["tags"] {
            if case .array = tags {} else {
                issues.append("tags: tags must be an array of strings")
            }
        }
        // account_id/category_id: null clears; a present value must be a positive int.
        for field in ["account_id", "category_id"] {
            if let value = object[field] {
                if value == .null { continue }
                if let id = validId(value) {
                    object[field] = .number(Double(id))
                    if field == "account_id" { account = id }  // lint:allow string-literal-compare a field of the request body
                } else {
                    issues.append("\(field): \(field) must be a positive integer")
                }
            }
        }
        // allow_duplicate: a boolean when present.
        if let flag = object["allow_duplicate"] {
            if case .bool = flag {} else {
                issues.append("allow_duplicate: Invalid input: expected boolean, received \(flag.validationTypeName)")
            }
        }
        // currency: absent, null and "" all clear.
        TransactionsArea.currencyCode(object["currency"], issues: &issues)
            .map { object["currency"] = .string($0) }
        // bank_account: retired — anything but absence fails.
        if let bankAccount = object["bank_account"] {
            issues.append("bank_account: Invalid input: expected never, received \(bankAccount.validationTypeName)")
        }

        // superRefine, always after the leaves; a failed account_id reads as undefined.
        let txDate = orNull(object["transaction_date"]) ?? orNull(object["date"])
        let recipient = object["recipient_id"]
        let amount = object["amount"]
        if txDate == nil || account == nil || recipient == nil || !recipient.isTruthy
            || amount == nil || amount == .null
        {
            issues.append("Missing required fields: date, account_id, recipient_id, amount")
            guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
            return object
        }
        let amountNum = amount?.wireNumber ?? .nan
        if !amountNum.isFinite || amountNum == 0 || abs(amountNum) > 1_000_000_000_000 {
            issues.append("amount must be a non-zero finite number within range")
        }
        if validId(recipient) == nil {
            issues.append("recipient_id must be a positive integer")
        }
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return object
    }

    /// `x || undefined`: falsy reads as nil.
    static func orNull(_ value: WireValue?) -> WireValue? {
        value.isTruthy ? value : nil
    }

    /// `manualAmountIdentity`: the NUMERIC(18,4) value as decimal.js prints it, ties
    /// away from zero. A value decimal.js cannot parse raises.
    static func manualAmountIdentity(_ amount: WireValue?) throws -> String {
        let text: String
        if case .number(let number)? = amount { text = SQLArguments.wireText(number) } else {
            text = amount?.wireString ?? ""
        }
        guard let decimal = try? PrecisionDecimal.from(text) else {
            throw UnhandledJSError("[decimaljs] Invalid argument: not a valid number")
        }
        return decimal.toDecimalPlaces(4, .halfUp).description
    }

    /// `(memo || "").trim().toUpperCase()`: an absent, null or empty memo is "".
    static func manualMemoIdentity(_ data: WireObject) -> String {
        let memo = orNull(data["memo"]).map(\.wireString) ?? ""
        return TextWhitespace.trim(memo).uppercased()
    }

    /// `(currency || "EUR").trim().toUpperCase()`: an absent, null or empty currency is EUR,
    /// the currency the insert stores.
    static func manualCurrencyIdentity(_ data: WireObject) -> String {
        let currency = orNull(data["currency"]).map(\.wireString) ?? "EUR"
        return TextWhitespace.trim(currency).uppercased()
    }

    /// `createManualTransactionHash`: the versioned identity of a manual create.
    // lint:allow raw-id the TypeScript helper hashes the account row id as a plain number
    static func manualHash(_ data: WireObject, date: String, accountId: Int) throws -> String {
        let recipientHash: WireValue
        if let recipient = data["recipient_id"], recipient != .null {
            recipientHash = .string(recipient.wireString)
        } else {
            recipientHash = .null
        }
        let hashInput = WireValue.array([
            .string("manual-v3"),
            .string(String(date.prefix(10))),
            .string(try manualAmountIdentity(data["amount"])),
            recipientHash,
            .string(manualMemoIdentity(data)),
            .string("id:\(accountId)"),
            .string(manualCurrencyIdentity(data)),
        ])
        return SHA256Digest.hex(Array(hashInput.jsonText.utf8))
    }

    /// The manual dedup predicate of `isManualDuplicate`, bound as its raw sql held it.
    static func duplicatePredicate(
        _ date: String, _ identity: String, _ data: WireObject,
        // lint:allow raw-id the predicate binds the account row id as a plain integer
        accountId: Int
    ) throws -> [SQLValue] {
        let memo = manualMemoIdentity(data)
        let currency = manualCurrencyIdentity(data)
        let recipientParam: SQLValue
        if let recipient = data["recipient_id"], recipient != .null {
            recipientParam = try SQLArguments.loose(recipient)
        } else {
            recipientParam = .null
        }
        return [
            .text(String(date.prefix(10))),
            .text(identity),
            recipientParam,
            .text(memo),
            .integer(Int64(accountId)),
            .integer(Int64(accountId)),
            .integer(Int64(accountId)),
            .text(""),
            .text(currency),
        ]
    }

    /// The predicate's SQL text: the claim join and the field fallback both hold it.
    static let duplicateWhere = """
    t.date = ? AND dec_eq(t.amount, ?) AND t.recipient_id IS ? \
    AND UPPER(COALESCE(btrim(t.memo, char(9, 10, 11, 12, 13, 32, 160, 5760, 8192, 8193, 8194, \
    8195, 8196, 8197, 8198, 8199, 8200, 8201, 8202, 8232, 8233, 8239, 8287, 12288, 65279)), '')) = ? \
    AND ((? IS NOT NULL AND t.account_id = ?) OR (? IS NULL AND COALESCE(UPPER(acct.name), '') = ?)) \
    AND UPPER(t.currency) = ? AND t.is_active = 1
    """

    /// POST "/": the manual dedup claim chain, the insert and the auto-link of
    /// `createManualTransaction`.
    static func create(_ session: BackendSession, fields data: WireObject) throws -> Answer<OpenAPI.Transaction> {
        guard let txValue = orNull(data["transaction_date"]) ?? orNull(data["date"]) else {
            throw UnhandledJSError("createManualTransaction: transaction_date missing")
        }
        let txDate = txValue.wireString
        guard let account = validId(data["account_id"]) else {
            throw UnhandledJSError("createManualTransaction: account_id missing")
        }
        let identity = try manualAmountIdentity(data["amount"])
        let hash = try manualHash(data, date: txDate, accountId: account)

        let created = try session.transaction { () throws -> TransactionID in
            // The account must be active; a manual create always carries one.
            let active = try session.row(
                "SELECT id FROM accounts WHERE id = ? AND is_active = 1", [.integer(Int64(account))])
            if active == nil {
                throw BackendHTTPError.validation("account_id must reference an active account")
            }
            // The claim hint first, then the live field predicate.
            let predicate = try duplicatePredicate(txDate, identity, data, accountId: account)
            let claim = try session.row(
                """
                SELECT m.transaction_id FROM manual_transaction_dedup_claims AS m \
                INNER JOIN transactions AS t ON t.id = m.transaction_id AND t.is_active = 1 \
                LEFT JOIN accounts AS acct ON acct.id = t.account_id \
                WHERE m.deduplication_hash = ? AND \(duplicateWhere) LIMIT 1
                """, [.text(hash)] + predicate)
            let existing: Int?
            if let claim {
                existing = try claim.integerId("transaction_id")
            } else {
                let fieldMatch = try session.row(
                    """
                    SELECT t.id FROM transactions AS t \
                    LEFT JOIN accounts AS acct ON acct.id = t.account_id \
                    WHERE \(duplicateWhere) LIMIT 1
                    """, predicate)
                existing = try fieldMatch.map { try $0.integerId("id") }
            }
            if let existing, data["allow_duplicate"] != .bool(true) {
                throw BackendHTTPError(
                    status: 409, code: "CONFLICT", message: "Duplicate transaction detected",
                    details: .object(["existing_transaction_id": .int(existing)]))
            }
            let tagSlugs: [WireValue]?
            if case .array(let slugs)? = data["tags"] { tagSlugs = slugs } else { tagSlugs = nil }
            let inserted = try session.row(
                """
                INSERT INTO transactions (date, account_id, recipient_id, amount, memo, currency, category_id, comment, is_active) \
                VALUES (?, ?, ?, vision_numeric(?, 18, 4), ?, ?, ?, ?, 1) RETURNING id
                """,
                try [
                    SQLArguments.loose(.string(txDate)),
                    .integer(Int64(account)),
                    SQLArguments.loose(data["recipient_id"]),
                    SQLArguments.looseDecimal(data["amount"]),
                    textSQL(try uppercasedText(data["memo"]) ?? .null),
                    SQLArguments.loose(orNull(data["currency"]).map { .string($0.wireString.uppercased()) }
                        ?? .string("EUR")),
                    SQLArguments.loose(data["category_id"]),
                    textSQL(data["comment"]),
                ])
            guard let inserted else { throw UnhandledJSError("Transaction insert did not return a row") }
            let id = TransactionID(rawValue: try inserted.integerId("id"))
            if let tagSlugs {
                try setTransactionTags(session, id, tagSlugs)
            }
            try session.rows(
                """
                INSERT INTO manual_transaction_dedup_claims (deduplication_hash, transaction_id, updated_at) \
                VALUES (?, ?, now()) \
                ON CONFLICT (deduplication_hash) DO UPDATE SET transaction_id = excluded.transaction_id, updated_at = now()
                """, [.text(hash), .integer(Int64(id.rawValue))])
            return id
        }

        // The auto-clear of a matching planned payment; a failure never fails the create.
        let autoLinked: Int? = DiagnosticLog.shared.attempt("planned auto-link") {
            try PlannedArea.autoLink(
                session, transaction: created, fields: data, txDate: txDate, accountId: account)
        } ?? nil
        let row = try TransactionsArea.getById(session, created)
        return Answer(
            status: 201, value: try written(row),
            data: {
                guard case .object(var object)? = row?.json else { return .null }
                object["auto_linked"] = autoLinked.map(JSONValue.int) ?? .null
                return .object(object)
            }())
    }

    /// The row a write reads back; one that vanished meanwhile is refused.
    static func written(_ row: TransactionRow?) throws -> OpenAPI.Transaction {
        guard let row else { throw DomainError.internal("the written transaction is gone") }
        return try row.screenValue()
    }

    /// A truthy string body value, upper-cased; `toUpperCase` raised a TypeError on
    /// anything else, which surfaced as the sanitized 500.
    static func uppercasedText(_ value: WireValue?) throws -> WireValue? {
        guard let value, value.isTruthy else { return value }
        guard case .string(let text) = value else {
            throw UnhandledJSError("value.toUpperCase is not a function")
        }
        return .string(text.uppercased())
    }

    /// `setTransactionTags`: replace the attached tags with the slugs given. A new tag must be
    /// active; an archived one the transaction already carries stays when it is sent (A17-7).
    static func setTransactionTags(_ session: BackendSession, _ id: TransactionID, _ slugs: [WireValue]) throws {
        let resolved = try session.rows(
            """
            SELECT id FROM tags WHERE slug IN (SELECT value FROM json_each(?)) \
            AND (is_active = 1 OR id IN (SELECT tag_id FROM transaction_tags WHERE transaction_id = ?))
            """, [.text(WireValue.array(slugs).jsonText), id.sqlValue])
        try session.rows("DELETE FROM transaction_tags WHERE transaction_id = ?", [id.sqlValue])
        guard !resolved.isEmpty else { return }
        let ids = try WireValue.array(resolved.map { try .int($0.integerId("id")) })
        try session.rows(
            """
            INSERT INTO transaction_tags (transaction_id, tag_id) \
            SELECT ?, value FROM json_each(?) WHERE true \
            ON CONFLICT DO NOTHING
            """, [id.sqlValue, .text(ids.jsonText)])
    }

    // MARK: - PATCH /:id (update, port 11)

    /// The updatable columns of TEXT affinity that bind the raw value.
    static let textColumns: Set<String> = ["memo", "currency", "comment"]

    /// `SQLArguments.loose` for a column of TEXT affinity: a double binds the text SQLite 3.53 stores for
    /// it, so the stored text does not depend on the system SQLite version.
    static func textSQL(_ value: WireValue?) throws -> SQLValue {
        SQLiteRealText.textAffinity(try SQLArguments.loose(value))
    }

    /// The columns `sanitizeUpdateFields("transactions", …)` allows.
    static let updatableColumns: Set<String> = [
        "date", "transaction_date", "account_id", "recipient_id", "amount", "memo", "currency",
        "category_id", "comment", "is_active",
    ]

    /// `normalizeTransactionPatchFields` + `patchTransactionSchema`: the read-only keys
    /// strip, the `date` remap, then the leaf checks in shape order.
    static func patchFields(_ request: InProcessRequest) throws -> WireObject {
        try patchFields(try RequestBody.parseWire(request.body))
    }

    /// The patch body's typed crossing (ADR-276): the native service hands the encoded
    /// patch's value to the same parse — no JSON text; the parity envelope keeps the byte
    /// parse above.
    static func patchFields(_ body: WireValue?) throws -> WireObject {
        guard case .object(var object)? = body ?? .object(WireObject()) else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \((body ?? .null).validationTypeName)")
        }
        var issues: [String] = []
        for key in ["links", "id", "created_at"] { object[key] = nil }
        if let date = object["date"] {
            object["date"] = nil
            object["transaction_date"] = date
        }
        if let tags = object["tags"] {
            if case .array = tags {} else {
                issues.append("tags: tags must be an array of strings")
            }
        }
        // transaction_date: guardField — falsy clears, then `assertYmd`'s own message.
        if let value = object["transaction_date"] {
            if !value.isTruthy {
                issues.append("transaction_date: transaction_date cannot be cleared")
            } else {
                var dateIssues: [String] = []
                if value.isTruthy { _ = ymd(value, "transaction_date", &dateIssues) }
                if dateIssues.isEmpty, !isJSString(value) {
                    dateIssues.append("transaction_date: transaction_date must be in YYYY-MM-DD format")
                }
                issues.append(contentsOf: dateIssues.map { "transaction_date: \($0)" })
            }
        }
        // amount: null and "" refuse, and the number replaces the raw input.
        if let amount = object["amount"] {
            if amount == .null || amount == .string("") {
                issues.append("amount: amount must be a number within range")
            } else {
                let number = amount.wireNumber
                if !number.isFinite || abs(number) > 1_000_000_000_000 {
                    issues.append("amount: amount must be a number within range")
                } else {
                    object["amount"] = .number(number)
                }
            }
        }
        // currency: a clear refuses; anything else must read as ISO.
        if let currency = object["currency"] {
            if currency == .null || currency == .string("") {
                issues.append("currency: currency cannot be cleared")
            } else if currency != .null {
                _ = TransactionsArea.currencyCode(currency, issues: &issues)
                    .map { object["currency"] = .string($0) }
            }
        }
        if let bankAccount = object["bank_account"] {
            issues.append("bank_account: Invalid input: expected never, received \(bankAccount.validationTypeName)")
        }
        for field in ["account_id", "recipient_id", "category_id"] {
            guard let value = object[field], value != .null else { continue }
            if let id = validId(value) {
                object[field] = .number(Double(id))
            } else {
                issues.append("\(field): \(field) must be a positive integer")
            }
        }
        // Every transaction has a payee. Swift only: Bun answers a database error.
        if object["recipient_id"] == .null, orNull(object["recipient_name"]) == nil {
            issues.append("recipient_id: recipient_id cannot be cleared")
        }
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return object
    }

    /// A string body value, as `z.string()` accepts.
    static func isJSString(_ value: WireValue?) -> Bool {
        if case .string? = value { return true }
        return false
    }

    /// PATCH `/:id`: `transactionService.update` over `transactionRepository.update` —
    /// the name resolution, the closed-account guard, the allow-listed SET and the tags, in
    /// one write transaction.
    static func update(
        _ session: BackendSession, id: TransactionID, request: InProcessRequest
    ) throws -> Answer<OpenAPI.Transaction> {
        try update(session, id: id, fields: try patchFields(request))
    }

    /// The update over its typed patch fields (ADR-276): the native service hands the
    /// parsed fields directly; the parity envelope keeps the body parse above.
    static func update(
        _ session: BackendSession, id: TransactionID, fields: WireObject
    ) throws -> Answer<OpenAPI.Transaction> {
        var fields = fields
        // `resolveRecipientIdByName` / `resolveCategoryIdByName` — only when the id is
        // nullish (not merely falsy), as the service reads it.
        if let name = orNull(fields["recipient_name"]), fields["recipient_id"] == nil
            || fields["recipient_id"] == .null
        {
            guard case .string(let text) = name else { throw UnhandledJSError("recipient_name is not a string") }
            let normalized = RecipientText.normalizeForMatching(text)
            guard let row = try session.row(
                "SELECT id FROM recipients WHERE normalized_name = ? LIMIT 1", [.text(normalized)])
            else { throw BackendHTTPError.validation("Recipient with name '\(text)' does not exist") }
            fields["recipient_id"] = .number(Double(try row.integerId("id")))
        }
        fields["recipient_name"] = nil
        if let name = orNull(fields["category_name"]), fields["category_id"] == nil
            || fields["category_id"] == .null
        {
            let normalized = TextWhitespace.trim(AccountsArea.looseText(name).uppercased())
            let byPath = try session.rows(
                "SELECT id FROM categories WHERE path_name = ? AND is_active = 1 ORDER BY id LIMIT 2",
                [.text(normalized)])
            if byPath.count > 1 {
                throw BackendHTTPError.validation(
                    "Category path '\(normalized)' is ambiguous. Select the category by id.")
            }
            if let match = byPath.first {
                fields["category_id"] = .number(Double(try match.integerId("id")))
            } else {
                guard let delimiter = normalized.firstIndex(of: ":"), delimiter != normalized.startIndex else {
                    throw BackendHTTPError.validation(
                        "Invalid category name format '\(normalized)'. Select a category id or use 'General:Detail'.")
                }
                let general = TextWhitespace.trim(String(normalized[normalized.startIndex..<delimiter]))
                let detail = TextWhitespace.trim(String(normalized[normalized.index(after: delimiter)...]))
                let legacy = try session.rows(
                    """
                    SELECT id FROM categories WHERE general = ? AND detail = ? AND is_active = 1
                    UNION
                    SELECT c.id FROM category_merge_aliases AS a
                     INNER JOIN categories AS c ON c.id = a.target_category_id
                     WHERE a.general = ? AND a.detail = ? AND c.is_active = 1
                    ORDER BY id LIMIT 2
                    """, [.text(general), .text(detail), .text(general), .text(detail)])
                guard legacy.count == 1, let match = legacy.first else {
                    throw BackendHTTPError.validation(
                        "Category '\(normalized)' does not exist. Please create it first or use an existing category.")
                }
                fields["category_id"] = .number(Double(try match.integerId("id")))
            }
        }
        fields["category_name"] = nil

        var sanitized: [(String, WireValue)] = []
        var tags: [WireValue]?
        for (key, value) in fields.entries {
            if key == "tags" {  // lint:allow string-literal-compare the allow-list keys are the TypeScript literals
                if case .array(let slugs) = value { tags = slugs }
                continue
            }
            let normalized = TextWhitespace.trim(key.lowercased())
            if TransactionsArea.updatableColumns.contains(normalized) { sanitized.append((normalized, value)) }
        }
        // A PATCH that moves a ledger balance must find both accounts open.
        let ledgerTouching: Set<String> = [
            "amount", "date", "transaction_date", "currency", "account_id", "is_active",
        ]
        var targetAccount: Int?
        if let index = sanitized.firstIndex(where: { $0.0 == "account_id" }) {  // lint:allow string-literal-compare the column key is a TypeScript literal
            if case .number(let number) = sanitized[index].1, number != 0 {
                targetAccount = IntegralDouble.saturating(number)
            }
        }

        let found = try session.transaction { () throws -> Bool in
            if sanitized.contains(where: { ledgerTouching.contains($0.0) }) {
                let ownership = try session.rows(
                    """
                    SELECT id, account_id FROM transactions WHERE id IN \
                    (SELECT value FROM json_each(?)) ORDER BY id
                    """, [.text(WireValue.array([.int(id.rawValue)]).jsonText)])
                // `lockAccountsForLedgerMutation`: a missing row is the UPDATE's 404 below, and
                // a legacy row with no account (the schema allows NULL) has no account to
                // check, so neither ends the PATCH here (Astra consolidated C2).
                var accountIds = Set(ownership.compactMap { try? $0.optionalInt64("account_id") })
                if let targetAccount { accountIds.insert(Int64(targetAccount)) }
                if !accountIds.isEmpty {
                    let accounts = try session.rows(
                        """
                        SELECT id, is_active FROM accounts WHERE id IN \
                        (SELECT value FROM json_each(?)) ORDER BY id
                        """, [.text(WireValue.array(accountIds.sorted().map { .int(Int($0)) }).jsonText)])
                    if accounts.count != accountIds.count
                        || accounts.contains(where: { (try? $0.bool("is_active")) != true })
                    {
                        throw BackendHTTPError.validation(
                            "Reopen the account before changing its ledger balance")
                    }
                }
            }
            // The canonical account identity, checked on every PATCH that carries it.
            if let index = sanitized.firstIndex(where: { $0.0 == "account_id" }) {  // lint:allow string-literal-compare the column key is a TypeScript literal
                if case .number(let number) = sanitized[index].1, number != 0, number.isFinite {
                    let active = try session.row(
                        "SELECT id FROM accounts WHERE id = ? AND is_active = 1",
                        [.real(number)])
                    if active == nil {
                        throw BackendHTTPError.validation(
                            "account_id must reference an active account")
                    }
                }
            }
            // A debt is recorded in its transaction's currency: relabelling it would turn an
            // €50 balance into $50 with no conversion (Astra audit-102 #4). Swift only.
            if let index = sanitized.firstIndex(where: { $0.0 == "currency" }),  // lint:allow string-literal-compare the column key is a TypeScript literal
                let next = sanitized[index].1.stringValue
            {
                let split = try session.row(
                    """
                    SELECT 1 AS n FROM transactions t \
                     WHERE t.id = ? AND upper(trim(COALESCE(t.currency, 'EUR'))) <> upper(trim(?)) \
                       AND EXISTS (SELECT 1 FROM transaction_splits s WHERE s.transaction_id = t.id)
                    """, [id.sqlValue, .text(next)])
                if split != nil {
                    throw BackendHTTPError.validation(
                        "Remove this transaction's splits before changing its currency")
                }
            }
            var changes: [(String, SQLValue)] = []
            for (key, value) in sanitized {
                let column = key == "transaction_date" ? "date" : key  // lint:allow string-literal-compare the column key is a TypeScript literal
                if key == "amount" {  // lint:allow string-literal-compare the column key is a TypeScript literal
                    changes.append((column, try SQLArguments.looseDecimal(value)))
                } else if key == "is_active" {  // lint:allow string-literal-compare the column key is a TypeScript literal
                    if let flag = try SQLBooleanInput.read(value) {
                        changes.append((column, .integer(flag ? 1 : 0)))
                    } else {
                        changes.append((column, .null))
                    }
                } else if key == "transaction_date" || key == "date" {  // lint:allow string-literal-compare the column keys are the TypeScript literals
                    if let text = value.stringValue {
                        changes.append((column, .text(try session.time.dateInputText(text))))
                    } else {
                        changes.append((column, try textSQL(value)))
                    }
                } else {
                    changes.append((column, try textColumns.contains(column) ? textSQL(value) : SQLArguments.loose(value)))
                }
            }
            if !changes.isEmpty {
                try assertNoOpeningChange(session, id, changes)
                let reading = try bankReading(session, id)
                // The amount goes through vision_numeric(…, 18, 4), as the TypeScript update
                // assigns it, so a longer fraction rounds to the ledger's four places.
                var assignments = changes.map {
                    $0.0 == "amount" ? "amount = vision_numeric(?, 18, 4)" : "\($0.0) = ?"  // lint:allow string-literal-compare the column key is a TypeScript literal
                }.joined(separator: ", ")
                var values = changes.map(\.1)
                if let category = changes.first(where: { $0.0 == "category_id" }) {  // lint:allow string-literal-compare the column key is a TypeScript literal
                    let recipient = changes.first { $0.0 == "recipient_id" }?.1  // lint:allow string-literal-compare the column key is a TypeScript literal
                    assignments += ", " + noCategoryAssignment(chosen: category.1 == .null, newRecipient: recipient != nil)
                    if category.1 == .null, let recipient { values.append(recipient) }
                }
                let updated: [SQLRow]
                do {
                    updated = try session.rows(
                        """
                        UPDATE transactions SET \(assignments), updated_at = now() \
                        WHERE id = ? RETURNING id
                        """, values + [id.sqlValue])
                } catch let error as DatabaseError where error.code == "23514" {  // lint:allow string-literal-compare SQLSTATE of trg_enforce_split_within_amount
                    // An amount below the split total is the caller's input, not a server
                    // fault (Astra audit-102 #9). Swift only.
                    throw BackendHTTPError.validation(
                        "Amount cannot be lower than the total already split from this transaction")
                }
                guard !updated.isEmpty else { return false }
                if let reading { try moveBankReading(session, id, from: reading) }
            } else {
                let exists = try session.row("SELECT id FROM transactions WHERE id = ?", [id.sqlValue])
                guard exists != nil else { return false }
            }
            if let tags {
                try setTransactionTags(session, id, tags)
            }
            return true
        }
        guard found else { throw BackendHTTPError.notFound("Transaction with ID \(id.rawValue) not found") }
        let row = try getById(session, id)
        return Answer(value: try written(row), data: row?.json ?? .null)
    }

    /// What an edit of the category writes to `category_is_none`. "No category" is a choice of its
    /// own only for a payee with a default category; without one the row follows a default the payee
    /// gets later, as before (ADR-301). `newRecipient` reads the payee from one more argument.
    static func noCategoryAssignment(chosen: Bool, newRecipient: Bool) -> String {
        guard chosen else { return "category_is_none = 0" }
        return """
            category_is_none = EXISTS (SELECT 1 FROM recipients r \
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id \
            WHERE r.id = \(newRecipient ? "?" : "transactions.recipient_id") \
            AND COALESCE(r.default_category_id, pr.default_category_id) IS NOT NULL)
            """
    }

    /// An opening balance keeps its figure in `balance`, so nothing would read a new amount, and
    /// an account has one per currency: Set opening balance in Accounts changes it (A01-10).
    /// Swift only: Bun stores the amount and answers a second one with a database error.
    static func assertNoOpeningChange(
        _ session: BackendSession, _ id: TransactionID, _ changes: [(String, SQLValue)]
    ) throws {
        let same = [
            "amount": "dec_eq(amount, vision_numeric(?, 18, 4))", "currency": "currency IS ?",
            "account_id": "account_id IS ?",
        ]
        let tested = changes.compactMap { change in same[change.0].map { (sql: $0, value: change.1) } }
        guard !tested.isEmpty else { return }
        let moved = try session.row(
            """
            SELECT 1 AS n FROM transactions WHERE id = ? AND transfer_source = 'opening'
               AND NOT (\(tested.map(\.sql).joined(separator: " AND ")))
            """, [id.sqlValue] + tested.map(\.value))
        if moved != nil {
            throw BackendHTTPError.validation(
                "This is the account's opening balance. Change it in Accounts, with Set opening balance.")
        }
    }

    // MARK: - The bank balance of an edited row

    /// A row with the bank's balance after it, and the place that balance was read at.
    struct BankReading {
        let account: Int64?
        let currency: String
        let date: String
        let chronology: SQLValue
        let isActive: Bool
        let amount: Decimal
        let balance: Decimal
    }

    static func exact(_ row: SQLRow, _ column: String) throws -> Decimal {
        guard let value = Decimal(string: try row.text(column), locale: Locale(identifier: "en_US_POSIX")) else {
            throw SQLRowDecodingError(column: column, problem: "not a decimal amount")
        }
        return value
    }

    /// The row's bank balance; nil without one, and for an opening balance, which the user states
    /// for the day it has.
    static func bankReading(_ session: BackendSession, _ id: TransactionID) throws -> BankReading? {
        let row = try session.row(
            """
            SELECT t.account_id, t.currency, t.date, t.is_active, t.amount, t.balance,
                   \(AccountBalanceSQL.chronology("t")) AS chronology
              FROM transactions t
             WHERE t.id = ? AND t.balance IS NOT NULL AND t.transfer_source IS NOT 'opening'
            """, [id.sqlValue])
        return try row.map {
            BankReading(
                account: try $0.optionalInt64("account_id"), currency: try $0.text("currency"),
                date: try $0.text("date"), chronology: try $0.value("chronology"), isActive: try $0.bool("is_active"),
                amount: try exact($0, "amount"), balance: try exact($0, "balance"))
        }
    }

    /// Keeps the account balances right after an edit of a row with a bank balance. A balance is
    /// the newest bank balance plus the rows after it, so the row must not take its own to
    /// another account or currency. On another day of the same account it hands its amount to the
    /// bank balances it crosses, and gets the balance of its new place: the account's balance
    /// stays the same, and moving the row back restores every number. Swift only.
    static func moveBankReading(_ session: BackendSession, _ id: TransactionID, from old: BankReading) throws {
        guard let account = old.account, let new = try bankReading(session, id) else { return }
        let sameLedger = new.account == account && new.currency == old.currency
        if sameLedger, new.date == old.date { return }
        // The bank's sequence orders the rows of one day of one file, so it goes in any case.
        try session.write("UPDATE transactions SET balance = NULL, bank_sequence = NULL WHERE id = ?", [id.sqlValue])
        guard sameLedger, old.isActive, new.isActive else { return }

        let place = "(t.date, \(AccountBalanceSQL.chronology("t")), t.id)"
        let crossed = try session.rows(
            """
            SELECT t.id, t.amount, t.balance
              FROM transactions r
              JOIN transactions t ON t.account_id = r.account_id AND t.currency = r.currency
             WHERE r.id = ?1 AND t.id <> r.id AND t.is_active = 1
               AND t.date BETWEEN min(?2, r.date) AND max(?2, r.date)
               AND (\(place) > (?2, ?3, r.id)) <> (\(place) > (r.date, \(AccountBalanceSQL.chronology("r")), r.id))
             ORDER BY t.date, \(AccountBalanceSQL.chronology("t")), t.id
            """, [id.sqlValue, .text(old.date), old.chronology])
        let later = new.date > old.date
        // The balance after the rows seen so far: from the row's own old place when it moves
        // later, from the balance before its new place (once a bank balance tells it) otherwise.
        var running = later ? old.balance : 0
        var before: Decimal?
        for row in crossed {
            running += try exact(row, "amount")
            guard try row.optionalText("balance") != nil else { continue }
            let balance = try exact(row, "balance")
            if later { running = balance } else if before == nil { before = balance - running }
            try session.write(
                "UPDATE transactions SET balance = vision_numeric(?, 18, 4) WHERE id = ?",
                [
                    .text("\(later ? balance - old.amount : balance + old.amount)"),
                    .integer(try row.int64("id")),
                ])
        }
        let reading = later ? running : (before ?? old.balance - old.amount - running) + old.amount
        try session.write(
            "UPDATE transactions SET balance = vision_numeric(?, 18, 4) WHERE id = ?",
            [.text("\(reading)"), id.sqlValue])
    }

    // MARK: - DELETE /:id (port 11)

    /// DELETE `/:id`: `hardDeleteWithCleanup` — the planned-execution guard refuses a
    /// linked row, then the attachments' paths are collected before the CASCADE, the row
    /// goes, and the stored files are unlinked best-effort.
    static func delete(_ session: BackendSession, id: TransactionID, root: String?) throws -> HandlerResult {
        let paths = try session.rows(
            "SELECT stored_path FROM attachments WHERE transaction_id = ?", [id.sqlValue])
        let deleted = try session.transaction { () throws -> Int? in
            // `lockAccountsForLedgerMutation`: a closed account's ledger stays as it is.
            try TransactionBulkArea.lockAccounts(session, [id.rawValue])
            let linked = try session.row(
                """
                SELECT 1 FROM planned_transaction_executions \
                WHERE executed_transaction_id IN (SELECT value FROM json_each(?)) LIMIT 1
                """, [.text(WireValue.array([.int(id.rawValue)]).jsonText)])
            if linked != nil {
                throw BackendHTTPError.conflict(
                    "A selected transaction is linked to a planned payment. Remove that planned payment explicitly before deleting the transaction")
            }
            let removed = try session.rows(
                "DELETE FROM transactions WHERE id = ? RETURNING id", [id.sqlValue])
            return removed.isEmpty ? nil : try removed[0].integerId("id")
        }
        guard deleted != nil else { throw BackendHTTPError.notFound("Transaction with ID \(id.rawValue) not found") }
        AttachmentsArea.removeStoredFiles(
            try paths.compactMap { try $0.optionalText("stored_path") }, root: root)
        return HandlerResult.noContent
    }

    // MARK: - Undo of a delete

    /// A deleted row as it was stored, with its tags and the rows of other tables that go with it.
    struct DeletedRow: Sendable {
        let row: SQLRow
        let tags: [SQLRow]
        let carried: [CarriedRow]
    }

    struct CarriedRow: Sendable {
        let table: Carried
        let row: SQLRow
    }

    /// What a delete takes along or unlinks besides the tags, in the order an undo needs: the parts
    /// friends owe before their repayments. The attachments stay gone, for their files are.
    enum Carried: String, CaseIterable {
        case splits = "transaction_splits"
        case repayments = "split_payments"
        case dismissedTransfers = "transfer_dismissals"
        case manualEntries = "manual_transaction_dedup_claims"
        case sourceLinks = "transaction_source_links"

        var ofTransaction: String {
            switch self {
            case .splits, .manualEntries, .sourceLinks: "transaction_id = ?1"
            case .repayments: "split_id IN (SELECT id FROM transaction_splits WHERE transaction_id = ?1)"
            case .dismissedTransfers: "?1 IN (txn_a_id, txn_b_id)"
            }
        }

        /// The key of a row that only lost its link to the transaction; nil for a deleted one.
        var unlinkedKey: String? {
            switch self {
            case .manualEntries: "deduplication_hash"
            case .sourceLinks: "id"
            case .splits, .repayments, .dismissedTransfers: nil
            }
        }
    }

    static func deletedRow(_ session: BackendSession, id: TransactionID) throws -> DeletedRow? {
        guard let row = try session.row("SELECT * FROM transactions WHERE id = ?", [id.sqlValue]) else { return nil }
        let tags = try session.rows(
            "SELECT tag_id, created_at FROM transaction_tags WHERE transaction_id = ?", [id.sqlValue])
        let carried = try Carried.allCases.flatMap { table in
            try session.rows("SELECT * FROM \(table.rawValue) WHERE \(table.ofTransaction)", [id.sqlValue])
                .map { CarriedRow(table: table, row: $0) }
        }
        return DeletedRow(row: row, tags: tags, carried: carried)
    }

    /// Puts a deleted row back under its own id with every column, so the bank's balance and
    /// sequence, the import it came from and its exclusion return with it. A new row without them
    /// counts on top of the bank balances of its day (A01-12). The other leg of a transfer is
    /// linked again while it is still free; the reconcile releases a leg left alone. Swift only.
    static func restore(_ session: BackendSession, _ deleted: DeletedRow) throws {
        let id = try deleted.row.value("id")
        let source = try deleted.row.value("transfer_source")
        try session.transaction {
            let peer = try session.row(
                """
                SELECT id FROM transactions
                 WHERE id = ? AND transfer_peer_id IS NULL AND (transfer_source IS NULL OR transfer_source = ?)
                """, [deleted.row.value("transfer_peer_id"), source])
            let names = deleted.row.columns.names
            var values = deleted.row.values
            if peer == nil, let index = names.firstIndex(of: "transfer_peer_id") { values[index] = .null }
            try session.write(
                """
                INSERT INTO transactions (\(names.joined(separator: ", "))) \
                VALUES (\(names.map { _ in "?" }.joined(separator: ", ")))
                """, values)
            if let peer {
                try session.write(
                    "UPDATE transactions SET is_transfer = 1, transfer_peer_id = ?, transfer_source = ? WHERE id = ?",
                    [id, source, peer.value("id")])
            }
            for tag in deleted.tags {
                try session.write(
                    """
                    INSERT INTO transaction_tags (transaction_id, tag_id, created_at) \
                    SELECT ?, id, ? FROM tags WHERE id = ?
                    """, [id, tag.value("created_at"), tag.value("tag_id")])
            }
            for carried in deleted.carried { try restore(session, carried, id: id) }
            // A closed account's ledger stays as it is.
            try TransactionBulkArea.lockAccounts(session, [deleted.row.integerId("id")])
        }
    }

    /// A row whose payee or other transaction is gone since the delete stays away.
    private static func restore(_ session: BackendSession, _ carried: CarriedRow, id: SQLValue) throws {
        let table = carried.table.rawValue
        if let key = carried.table.unlinkedKey {
            try session.write(
                "UPDATE \(table) SET transaction_id = ? WHERE \(key) = ? AND transaction_id IS NULL",
                [id, carried.row.value(key)])
            return
        }
        let present =
            switch carried.table {
            case .splits: try session.row("SELECT 1 FROM recipients WHERE id = ?", [carried.row.value("recipient_id")])
            case .repayments: try session.row("SELECT 1 FROM transaction_splits WHERE id = ?", [carried.row.value("split_id")])
            case .dismissedTransfers:
                try session.row(
                    "SELECT 1 FROM transactions a JOIN transactions b WHERE a.id = ? AND b.id = ?",
                    [carried.row.value("txn_a_id"), carried.row.value("txn_b_id")])
            case .manualEntries, .sourceLinks: nil as SQLRow?
            }
        guard present != nil else { return }
        let names = carried.row.columns.names
        try session.write(
            """
            INSERT INTO \(table) (\(names.joined(separator: ", "))) \
            VALUES (\(names.map { _ in "?" }.joined(separator: ", ")))
            """, carried.row.values)
    }
}

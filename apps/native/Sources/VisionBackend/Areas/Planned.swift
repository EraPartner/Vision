import Foundation
import VisionNativeCore

/// A `planned_transactions` row with `selectPlannedFields`'s join columns, plus the
/// sub-collections `hydratePlannedRow` / `getAll` attach (`HydratedPlannedTransactionRow`).
struct PlannedRow: Sendable {
    /// `plannedExecutionRowSchema`: a row of `planned_transaction_executions`.
    struct Execution: Sendable {
        let id: Int
        let executedTransactionId: TransactionID
        let executionDate: String
        let createdAt: Instant?

        init(_ row: SQLRow) throws {
            id = try row.integerId("id")
            executedTransactionId = TransactionID(rawValue: try row.integerId("executed_transaction_id"))
            executionDate = try row.text("execution_date")
            if try row.optionalText("created_at") != nil { createdAt = try row.instant("created_at") } else {
                createdAt = nil
            }
        }
    }

    /// `loanScheduleRowSchema`: one installment of `planned_transaction_loan_schedule`.
    struct Installment: Sendable {
        let installmentNumber: Int
        let dueDate: String
        let paymentAmount: String
        let principalAmount: String
        let interestAmount: String
        let remainingPrincipal: String

        /// A plan's stored installments, numbered from 1: a plan that became a loan after some
        /// payments stores its table behind them (`insertLoanSchedule`).
        static func table(_ rows: [SQLRow]) throws -> [Installment] {
            guard let first = try rows.first?.integerId("installment_number") else { return [] }
            return try rows.map { try Installment($0, paidBefore: first - 1) }
        }

        private init(_ row: SQLRow, paidBefore: Int) throws {
            installmentNumber = try row.integerId("installment_number") - paidBefore
            dueDate = try row.text("due_date")
            paymentAmount = try row.text("payment_amount")
            principalAmount = try row.text("principal_amount")
            interestAmount = try row.text("interest_amount")
            remainingPrincipal = try row.text("remaining_principal")
        }
    }

    /// `transactionTagRefSchema`: a tag attached to the row.
    struct Tag: Sendable {
        let id: Int
        let slug: String
        let color: String?
        let isActive: Bool

        init(_ row: SQLRow) throws {
            id = try row.integerId("id")
            slug = try row.text("slug")
            color = try row.optionalText("color")
            isActive = try row.bool("is_active")
        }

        var screenValue: OpenAPI.TransactionTagRef {
            OpenAPI.TransactionTagRef(id: TagID(rawValue: id), slug: slug, color: color, isActive: isActive)
        }

        var json: JSONValue {
            .object([
                "id": .int(id), "slug": .string(slug), "color": color.map(JSONValue.string) ?? .null,
                "is_active": .bool(isActive),
            ])
        }
    }

    let id: PlannedTransactionID
    let plannedDate: String
    let accountId: AccountID?
    let bankAccount: String?
    let recipientId: RecipientID?
    let recipientName: String?
    let amount: String
    let currency: String?
    let categoryId: CategoryID?
    let categoryName: String?
    let comment: String?
    let url: String?
    let isRecurring: Bool
    let recurrencePattern: String?
    /// The day of the month the series belongs on while its date is shortened (ADR-284).
    let recurrenceDay: Int?
    let recurrenceEndDate: String?
    let maxOccurrences: Int?
    let reminderDaysBefore: Int?
    let isLoan: Bool
    let loanType: String?
    let loanPrincipal: String?
    let loanAnnualInterestRate: String?
    let loanTermMonths: Int?
    let loanStartDate: String?
    let loanPaymentDay: Int?
    let loanRegularPaymentAmount: String?
    let loanFirstPaymentDate: String?
    let isExecuted: Bool
    let lastExecutedDate: String?
    let isActive: Bool
    let createdAt: Instant?
    let updatedAt: Instant?
    let memo: String?

    var executions: [Execution] = []
    var executionCount: Int?
    var executedTransactionId: TransactionID?
    var loanSchedule: [Installment] = []
    var tags: [Tag] = []

    init(_ row: SQLRow) throws {
        func optionalId(_ column: String) throws -> Int? {
            guard let value = try row.optionalInt64(column) else { return nil }
            return Int(exactly: value)
        }
        func timestamp(_ column: String) throws -> Instant? {
            guard try row.optionalText(column) != nil else { return nil }
            return try row.instant(column)
        }
        id = PlannedTransactionID(rawValue: try row.integerId("id"))
        plannedDate = try row.text("planned_date")
        accountId = try optionalId("account_id").map { AccountID(rawValue: $0) }
        bankAccount = try row.optionalText("bank_account")
        recipientId = try optionalId("recipient_id").map { RecipientID(rawValue: $0) }
        recipientName = try row.optionalText("recipient_name")
        amount = try row.text("amount")
        currency = try row.optionalText("currency")
        categoryId = try optionalId("category_id").map { CategoryID(rawValue: $0) }
        categoryName = try row.optionalText("category_name")
        comment = try row.optionalText("comment")
        url = try row.optionalText("url")
        isRecurring = try row.bool("is_recurring")
        recurrencePattern = try row.optionalText("recurrence_pattern")
        recurrenceDay = try optionalId("recurrence_day")
        recurrenceEndDate = try row.optionalText("recurrence_end_date")
        maxOccurrences = try optionalId("max_occurrences")
        reminderDaysBefore = try optionalId("reminder_days_before")
        isLoan = try row.bool("is_loan")
        loanType = try row.optionalText("loan_type")
        loanPrincipal = try row.optionalText("loan_principal")
        loanAnnualInterestRate = try row.optionalText("loan_annual_interest_rate")
        loanTermMonths = try optionalId("loan_term_months")
        loanStartDate = try row.optionalText("loan_start_date")
        loanPaymentDay = try optionalId("loan_payment_day")
        loanRegularPaymentAmount = try row.optionalText("loan_regular_payment_amount")
        loanFirstPaymentDate = try row.optionalText("loan_first_payment_date")
        isExecuted = try row.bool("is_executed")
        lastExecutedDate = try row.optionalText("last_executed_date")
        isActive = try row.bool("is_active")
        createdAt = try timestamp("created_at")
        updatedAt = try timestamp("updated_at")
        memo = try row.optionalText("memo")
    }

    /// `toNumber(toDecimal(text))`, or nil for a NULL column.
    static func money(_ text: String?) throws -> JSONValue? {
        guard let text else { return nil }
        return WireValue.number(try PrecisionDecimal.from(text).toNumber).envelopeValue
    }

    /// `ymd`: a DATE value as the calendar-day string it stores.
    static func date(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }

    /// `parseInt(String(value), 10)` of an INTEGER column.
    static func integer(_ value: Int?) -> JSONValue { value.map(JSONValue.int) ?? .null }

    /// The row as the screens hold it.
    func screenValue() throws -> OpenAPI.PlannedTransaction {
        func nonEmpty(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
        func amount(_ text: String) throws -> Decimal { try ScreenValue.decimal(try PrecisionDecimal.from(text)) }
        return OpenAPI.PlannedTransaction(
            id: id, plannedDate: try ScreenValue.day(plannedDate), bankAccount: bankAccount, accountId: accountId,
            recipientId: recipientId, recipientName: nonEmpty(recipientName), memo: memo, amount: try amount(self.amount),
            currency: try ScreenValue.currency(ifPresent: currency), categoryId: categoryId, categoryName: nonEmpty(categoryName),
            comment: comment, url: nonEmpty(url), isRecurring: isRecurring, recurrencePattern: recurrencePattern,
            recurrenceEndDate: try ScreenValue.day(ifPresent: recurrenceEndDate), maxOccurrences: maxOccurrences, isLoan: isLoan,
            loanType: nonEmpty(loanType).map { .init(rawValue: $0) }, loanPrincipal: try loanPrincipal.map(amount),
            loanAnnualInterestRate: try loanAnnualInterestRate.map(amount), loanTermMonths: loanTermMonths,
            loanStartDate: try ScreenValue.day(ifPresent: nonEmpty(loanStartDate)), loanPaymentDay: loanPaymentDay,
            loanRegularPaymentAmount: try loanRegularPaymentAmount.map(amount),
            loanFirstPaymentDate: try ScreenValue.day(ifPresent: nonEmpty(loanFirstPaymentDate)),
            loanSchedule: try loanSchedule.map {
                .init(
                    installmentNumber: $0.installmentNumber, dueDate: try ScreenValue.day($0.dueDate),
                    paymentAmount: try amount($0.paymentAmount), principalAmount: try amount($0.principalAmount),
                    interestAmount: try amount($0.interestAmount), remainingPrincipal: try amount($0.remainingPrincipal))
            },
            isExecuted: isExecuted, lastExecutedDate: try ScreenValue.day(ifPresent: lastExecutedDate),
            executedTransactionId: executedTransactionId, executionCount: executionCount ?? 0,
            executions: try executions.map {
                .init(
                    id: PlannedTransactionExecutionID(rawValue: $0.id), executedTransactionId: $0.executedTransactionId,
                    executionDate: try ScreenValue.day($0.executionDate), createdAt: $0.createdAt)
            },
            tags: tags.map(\.screenValue), isActive: isActive, createdAt: createdAt, updatedAt: updatedAt, links: [])
    }

    /// `formatPlannedTransaction` at the end of `routes/plannedTransactions.ts`.
    var json: JSONValue {
        func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        func nonEmpty(_ value: String?) -> JSONValue {
            value.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null
        }
        func money(_ amount: String?) -> JSONValue { (try? PlannedRow.money(amount)) ?? .null }
        var fields: [String: JSONValue] = [
            "id": .int(id.rawValue),
            "planned_date": PlannedRow.date(plannedDate),
            "account_id": accountId.map { JSONValue.int($0.rawValue) } ?? .null,
            "bank_account": text(bankAccount),
            "recipient_id": recipientId.map { JSONValue.int($0.rawValue) } ?? .null,
            "recipient_name": nonEmpty(recipientName),
            "memo": text(memo),
            "amount": money(amount),
            "currency": text(currency),
            "category_id": categoryId.map { JSONValue.int($0.rawValue) } ?? .null,
            "category_name": nonEmpty(categoryName),
            "comment": text(comment),
            "url": nonEmpty(url),
            "is_recurring": .bool(isRecurring),
            "recurrence_pattern": text(recurrencePattern),
            "recurrence_end_date": PlannedRow.date(recurrenceEndDate),
            "max_occurrences": PlannedRow.integer(maxOccurrences),
            "reminder_days_before": PlannedRow.integer(reminderDaysBefore),
            "is_executed": .bool(isExecuted),
            "last_executed_date": PlannedRow.date(lastExecutedDate),
            "is_loan": .bool(isLoan || false),
            "loan_type": nonEmpty(loanType),
            "loan_principal": money(loanPrincipal),
            "loan_annual_interest_rate": money(loanAnnualInterestRate),
            "loan_term_months": PlannedRow.integer(loanTermMonths),
            "loan_start_date": nonEmpty(loanStartDate),
            "loan_payment_day": PlannedRow.integer(loanPaymentDay),
            "loan_regular_payment_amount": money(loanRegularPaymentAmount),
            "loan_first_payment_date": nonEmpty(loanFirstPaymentDate),
        ]
        fields["loan_schedule"] = .array(loanSchedule.map { entry in
            .object([
                "installment_number": PlannedRow.integer(entry.installmentNumber),
                "due_date": PlannedRow.date(entry.dueDate),
                "payment_amount": money(entry.paymentAmount),
                "principal_amount": money(entry.principalAmount),
                "interest_amount": money(entry.interestAmount),
                "remaining_principal": money(entry.remainingPrincipal),
            ])
        })
        if let recurrenceDay { fields["recurrence_day"] = .int(recurrenceDay) }
        fields["executed_transaction_id"] = executedTransactionId.map { JSONValue.int($0.rawValue) } ?? .null
        fields["execution_count"] = .int(executionCount ?? 0)
        fields["executions"] = .array(executions.map { execution in
            .object([
                "id": .int(execution.id),
                "executed_transaction_id": .int(execution.executedTransactionId.rawValue),
                "execution_date": PlannedRow.date(execution.executionDate),
                "created_at": execution.createdAt.map { JSONValue.string($0.text) } ?? .null,
            ])
        })
        fields["tags"] = .array(tags.map(\.json))
        fields["is_active"] = .bool(isActive)
        fields["created_at"] = createdAt.map { JSONValue.string($0.text) } ?? .null
        fields["updated_at"] = updatedAt.map { JSONValue.string($0.text) } ?? .null
        fields["links"] = .array([])
        return .object(fields)
    }
}

/// `routes/plannedTransactions.ts` over `plannedTransactionService`,
/// `plannedExecutionService`, `plannedMatchService` and `plannedTotalsService`: the list,
/// the totals, the match suggestions, execute, delete and the write paths with the loan
/// schedule (create, update — port 10b).
enum PlannedArea {
    // MARK: - Registration

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetPlannedTransactions.self) { request in
            let query = try PlannedArea.listQuery(request)
            let limit = IntegralDouble.clamped(request.query("limit"), min: 1, max: 5000, fallback: 50)
            let offset = IntegralDouble.clamped(request.query("offset"), min: 0, fallback: 0)
            return try await database.run { session in
                let page = try PlannedArea.getAll(
                    session, query, limit: limit.intValue, offset: offset.intValue)
                return Answer(
                    value: OpenAPI.PlannedTransactionList(
                        total: page.1, limit: try limit.screenValue(), offset: try offset.screenValue(),
                        items: try page.0.map { try $0.screenValue() }, links: []),
                    data: .object([
                        "items": .array(page.0.map(\.json)),
                        "total": .int(page.1),
                        "limit": limit.json,
                        "offset": offset.json,
                        "links": .array([]),
                    ]))
            }
        }
        backend.serve(OpenAPIOperations.GetPlannedTotals.self) { request in
            let currency = try PlannedArea.totalsCurrency(request)
            return try await database.run { session in try PlannedArea.totals(session, currency: currency) }
        }
        backend.serve(OpenAPIOperations.GetPlannedMatchSuggestions.self) { _ in
            try await database.run { session in try PlannedArea.matchSuggestions(session) }
        }
        backend.serve(OpenAPIOperations.CreatePlannedTransaction.self) { request in
            let fields = try PlannedArea.createFields(request)
            return try await database.run { session in try PlannedArea.create(session, fields: fields) }
        }
        backend.serve(OpenAPIOperations.UpdatePlannedTransaction.self) { request in
            let id = try PlannedArea.pathId(request)
            return try await database.run { session in try PlannedArea.update(session, id: id, request: request) }
        }
        backend.serve(OpenAPIOperations.ExecutePlannedTransaction.self) { request in
            let id = try PlannedArea.pathId(request)
            let body = try PlannedArea.executeBody(request)
            return try await database.run { session in try PlannedArea.execute(session, id: id, body: body) }
        }
        backend.serve(OpenAPIOperations.UnlinkPlannedExecution.self) { request in
            let id = try PlannedArea.pathId(request)
            guard let raw = request.pathParameters["transaction_id"], let transaction = RequestID.valid(.string(raw)) else {
                throw BackendHTTPError.validation("transaction_id must be a positive integer")
            }
            let transactionId = TransactionID(rawValue: Int(transaction))
            return try await database.run { session in
                try PlannedArea.unlink(session, id: id, transactionId: transactionId)
            }
        }
        backend.serve(OpenAPIOperations.DeletePlannedTransaction.self) { request in
            let id = try PlannedArea.pathId(request)
            return try await database.run { session in try PlannedArea.remove(session, id: id) }
        }
    }

    /// `validateIdParam` + `parseRouteId`: the path id as a planned transaction id.
    static func pathId(_ request: InProcessRequest) throws -> PlannedTransactionID {
        guard let raw = request.pathParameters["id"], let id = RequestID.valid(.string(raw)) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        return PlannedTransactionID(rawValue: Int(id))
    }

    static func idValue(_ id: PlannedTransactionID) -> SQLValue { .integer(Int64(id.rawValue)) }

    // MARK: - Shared SQL

    /// `plannedCategoryName`: the same three-level category resolution the transactions list
    /// uses (own → recipient default → primary-recipient default).
    static let categoryCase = """
    CASE
                       WHEN c.id IS NOT NULL THEN c.path_name
                       WHEN rc.id IS NOT NULL THEN rc.path_name
                       WHEN pc.id IS NOT NULL THEN pc.path_name
                       ELSE NULL
                     END
    """

    /// `plannedRecipientName`: the recipient cluster root, presentation-only.
    static let recipientNameSQL = "COALESCE(pr.name, r.name)"

    /// `plannedJoins`: the recipient chain, the three category levels and the account,
    /// whose name `bank_account` resolves to (ADR-088).
    static let joins = """
    LEFT JOIN recipients r ON pt.recipient_id = r.id
          LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
          LEFT JOIN categories c ON pt.category_id = c.id
          LEFT JOIN categories rc ON r.default_category_id = rc.id
          LEFT JOIN categories pc ON pr.default_category_id = pc.id
          LEFT JOIN accounts acct ON pt.account_id = acct.id
    """

    /// `selectPlannedFields`: `pt.*` plus the display columns.
    static let projection = """
    SELECT pt.*, acct.name AS bank_account, \(recipientNameSQL) AS recipient_name,
                   \(categoryCase) AS category_name
            FROM planned_transactions pt
            \(joins)
    """

    // MARK: - GET / (the list)

    /// `PlannedTransactionFilters`.
    struct Filters: Sendable {
        var startDate: String?
        var endDate: String?
        var bankAccount: String?
        var accountId: AccountID?
        var executionTransactionId: TransactionID?
        var categoryId: CategoryID?
        var recipientId: RecipientID?
        var isRecurring: Bool?
        var isExecuted: Bool?
        var search: String?
        var active = true

        /// `filterPlannedTransactions`: the WHERE clauses in the repository's order.
        var clause: (sql: String, arguments: [SQLValue]) {
            var clauses: [String] = []
            var arguments: [SQLValue] = []
            if active { clauses.append("pt.is_active = 1") }
            if let startDate {
                clauses.append("pt.planned_date >= ts_date(?)")
                arguments.append(.text(startDate))
            }
            if let endDate {
                clauses.append("pt.planned_date <= ts_date(?)")
                arguments.append(.text(endDate))
            }
            if let accountId {
                clauses.append("pt.account_id = ?")
                arguments.append(.integer(Int64(accountId.rawValue)))
            } else if let bankAccount, !bankAccount.isEmpty {
                clauses.append("pt.account_id IN (SELECT fa.id FROM accounts as fa WHERE ilike(fa.name, ?))")
                arguments.append(.text("%\(bankAccount)%"))
            }
            if let executionTransactionId {
                clauses.append(
                    "pt.id IN (SELECT planned_transaction_id FROM planned_transaction_executions WHERE executed_transaction_id = ?)")
                arguments.append(.integer(Int64(executionTransactionId.rawValue)))
            }
            if let categoryId {
                clauses.append(
                    "pt.category_id IN (SELECT category_id FROM category_ancestors WHERE ancestor_id = ?)")
                arguments.append(.integer(Int64(categoryId.rawValue)))
            }
            if let recipientId {
                clauses.append("pt.recipient_id = ?")
                arguments.append(.integer(Int64(recipientId.rawValue)))
            }
            if let isRecurring {
                clauses.append("pt.is_recurring = ?")
                arguments.append(.integer(isRecurring ? 1 : 0))
            }
            if let isExecuted {
                clauses.append("pt.is_executed = ?")
                arguments.append(.integer(isExecuted ? 1 : 0))
            }
            if let search, !search.isEmpty {
                clauses.append(
                    "(ilike(pt.memo, ?) OR ilike(pt.comment, ?) OR ilike(acct.name, ?) OR ilike(\(recipientNameSQL), ?) OR ilike(r.name, ?) OR ilike(\(categoryCase), ?))")
                let pattern = "%\(search)%"
                for _ in 0..<6 { arguments.append(.text(pattern)) }
            }
            return (clauses.joined(separator: " AND "), arguments)
        }
    }

    /// The GET query as the route builds it, in its throwing order: `bank_account`, then
    /// `search` (`optionalQueryString`), then `start_date`, `end_date` (`assertYmd`), then
    /// `account_id`, `category_id`, `recipient_id` (`assertOptionalId`).
    static func listQuery(_ request: InProcessRequest) throws -> Filters {
        func raw(_ key: String) -> WireValue? { TransactionsArea.raw(request, key) }
        func single(_ value: WireValue?, _ field: String) throws -> String? {
            guard let value else { return nil }
            guard case .string(let text) = value else {
                throw BackendHTTPError.validation("\(field) must be a single value")
            }
            return text
        }
        func optionalId(_ value: WireValue?, _ field: String) throws -> Int {
            guard let value, value != .null, value != .string("") else { throw MissingId(field: field) }
            guard let id = RequestID.valid(value) else {
                throw BackendHTTPError.validation("\(field) must be a positive integer")
            }
            return Int(id)
        }
        struct MissingId: Error { let field: String }
        var issues: [String] = []
        var filters = Filters()
        filters.bankAccount = try single(raw("bank_account"), "bank_account")
        let search = try single(raw("search"), "search")
        filters.startDate = TransactionsArea.ymd(raw("start_date"), "start_date", &issues)
        if let issue = issues.first { throw BackendHTTPError.validation(issue) }
        issues = []
        filters.endDate = TransactionsArea.ymd(raw("end_date"), "end_date", &issues)
        if let issue = issues.first { throw BackendHTTPError.validation(issue) }
        // The TypeScript route asserts account_id, then category_id, then recipient_id;
        // a dictionary here reordered the 400s.
        let assign: [(String, (Int) -> Void)] = [
            ("account_id", { filters.accountId = AccountID(rawValue: $0) }),
            ("category_id", { filters.categoryId = CategoryID(rawValue: $0) }),
            ("recipient_id", { filters.recipientId = RecipientID(rawValue: $0) }),
        ]
        for (field, set) in assign {
            guard let value = raw(field), value != .null, value != .string("") else { continue }
            guard let id = RequestID.valid(value) else {
                throw BackendHTTPError.validation("\(field) must be a positive integer")
            }
            set(Int(id))
        }
        if let recurring = raw("is_recurring") {
            filters.isRecurring = QueryInput.boolean(recurring.wireString, default: false)
        }
        if let executed = raw("is_executed") {
            filters.isExecuted = QueryInput.boolean(executed.wireString, default: false)
        }
        if let search, !search.isEmpty {
            filters.search = String(decoding: Array(search.utf16.prefix(200)), as: UTF16.self)
        }
        filters.active = QueryInput.boolean(request.query("active"), default: true)
        return filters
    }

    /// The rows of a batched sub-collection load, keyed by their planned transaction.
    static func grouped(_ rows: [SQLRow], _ key: String) throws -> [Int: [SQLRow]] {
        var grouped: [Int: [SQLRow]] = [:]
        for row in rows { grouped[try row.integerId(key), default: []].append(row) }
        return grouped
    }

    /// `plannedTransactionRepository.getAll`: the screen with `COUNT(*) OVER()`, then the
    /// executions, the loan schedules of the loan rows and the tags of the screen's rows,
    /// with the filtered count as the empty page's fallback.
    static func getAll(
        _ session: BackendSession, _ filters: Filters, limit: Int, offset: Int
    ) throws -> ([PlannedRow], Int) {
        let clause = filters.clause
        let whereSQL = clause.sql.isEmpty ? "" : " WHERE \(clause.sql)"
        var arguments = clause.arguments
        arguments += [.integer(Int64(limit)), .integer(Int64(offset))]
        let page = try session.rows(
            """
            SELECT pt.*, acct.name AS bank_account, \(recipientNameSQL) AS recipient_name,
                   \(categoryCase) AS category_name,
                   CAST(COUNT(*) OVER () AS TEXT) AS total_count
            FROM planned_transactions pt
            \(joins)\(whereSQL) ORDER BY pt.planned_date DESC LIMIT ? OFFSET ?
            """, arguments)
        var rows = try page.map(PlannedRow.init)
        var total = 0
        if let count = page.first.flatMap({ try? $0.optionalText("total_count") }) {
            total = Int(IntegralDouble.parse(count) ?? 0)
        } else if page.isEmpty {
            if let row = try session.row(
                """
                SELECT CAST(count(*) AS TEXT) AS count FROM planned_transactions pt
                \(joins)\(whereSQL)
                """, clause.arguments),
                let count = try row.optionalText("count")
            {
                total = Int(IntegralDouble.parse(count) ?? 0)
            }
        }
        if rows.isEmpty { return (rows, total) }

        let ids = WireValue.array(rows.map { .int($0.id.rawValue) }).jsonText
        // Executions, newest first within each planned transaction.
        let executions = try grouped(
            try session.rows(
                """
                SELECT id, planned_transaction_id, executed_transaction_id, execution_date, created_at \
                FROM planned_transaction_executions \
                WHERE planned_transaction_id IN (SELECT value FROM json_each(?)) \
                ORDER BY planned_transaction_id ASC, execution_date DESC
                """, [.text(ids)]),
            "planned_transaction_id")
        // Loan schedules, for the loan rows only.
        let loanIds = WireValue.array(rows.filter(\.isLoan).map { .int($0.id.rawValue) }).jsonText
        var schedules: [Int: [PlannedRow.Installment]] = [:]
        if loanIds != "[]" {
            schedules = try grouped(
                try session.rows(
                    """
                    SELECT planned_transaction_id, installment_number, due_date, payment_amount, \
                           principal_amount, interest_amount, remaining_principal \
                    FROM planned_transaction_loan_schedule \
                    WHERE planned_transaction_id IN (SELECT value FROM json_each(?)) \
                    ORDER BY planned_transaction_id ASC, installment_number ASC
                    """, [.text(loanIds)]),
                "planned_transaction_id")
                .mapValues { try PlannedRow.Installment.table($0) }
        }
        // Tags, by slug within each planned transaction.
        let tags = try grouped(
            try session.rows(
                """
                SELECT ptt.planned_transaction_id, tg.id, tg.slug, tg.color, tg.is_active \
                FROM planned_transaction_tags AS ptt \
                INNER JOIN tags AS tg ON tg.id = ptt.tag_id \
                WHERE ptt.planned_transaction_id IN (SELECT value FROM json_each(?)) \
                ORDER BY ptt.planned_transaction_id ASC, tg.slug ASC
                """, [.text(ids)]),
            "planned_transaction_id")
        for index in rows.indices {
            let id = rows[index].id.rawValue
            let rowExecutions = try (executions[id] ?? []).map(PlannedRow.Execution.init)
            rows[index].executions = rowExecutions
            rows[index].executionCount = rowExecutions.count
            rows[index].executedTransactionId = rowExecutions.first?.executedTransactionId
            rows[index].loanSchedule = rows[index].isLoan ? schedules[id] ?? [] : []
            rows[index].tags = try (tags[id] ?? []).map(PlannedRow.Tag.init)
        }
        return (rows, total)
    }

    // MARK: - GET /totals

    /// `assertCurrency(optionalQueryString(req.query, "currency")) ?? EUR`.
    static func totalsCurrency(_ request: InProcessRequest) throws -> String {
        let value = TransactionsArea.raw(request, "currency")
        guard let value else { return "EUR" }
        guard case .string(let text) = value else {
            throw BackendHTTPError.validation("currency must be a single value")
        }
        if text.isEmpty { return "EUR" }
        let currency = TextWhitespace.trim(text.uppercased())
        guard AccountsArea.isCurrencyCode(currency) else {
            throw BackendHTTPError.validation("currency must be a 3-letter ISO code")
        }
        return currency
    }

    /// One date of a plan and the amount due that day (signed, in the plan's currency).
    struct Occurrence: Equatable, Sendable {
        let date: String
        let amount: String
    }

    /// A loan's stored installment table and the plan's place in it: the one source of a loan's
    /// due dates and amounts, for executing and for every projection. Swift only.
    struct LoanTable: Sendable {
        struct Installment: Equatable, Sendable {
            let due: String
            let payment: String

            /// The whole payment as the plan stores it: money out.
            func amount() throws -> String { try PrecisionDecimal.from(payment).abs.negated.description }
        }

        let installments: [Installment]
        /// The installments with an execution: the payments made before the plan became a loan
        /// come before the table's first number and do not count.
        let linked: Int
        /// `linked`, and the installments the user moved the plan's date past (ADR-301).
        let paid: Int

        /// The column `init` reads beside `execution_count`, over the `pt` alias.
        static let column = """
            CASE WHEN pt.is_loan = 1 THEN (SELECT json_group_array(json_array(\
            ls.installment_number, ls.due_date, ls.payment_amount)) \
            FROM planned_transaction_loan_schedule AS ls WHERE ls.planned_transaction_id = pt.id) END AS "loan_table", \
            pt.loan_installments_before AS "loan_paid_before"
            """

        /// Nil for a plan that is not a loan or has no stored table.
        init?(_ row: SQLRow) throws {
            guard let text = try row.optionalText("loan_table") else { return nil }
            var numbered: [(number: Int, installment: Installment)] = []
            for entry in WireValue.parse(text)?.arrayValue ?? [] {
                guard let fields = entry.arrayValue, fields.count == 3, let due = fields[1].stringValue else { continue }
                numbered.append((Int(fields[0].wireNumber), Installment(due: due, payment: fields[2].wireString)))
            }
            numbered.sort { $0.number < $1.number }
            guard let first = numbered.first else { return nil }
            installments = numbered.map(\.installment)
            linked = max(0, Int(try row.int64("execution_count")) - (first.number - 1))
            paid = linked + Int(try row.int64("loan_paid_before"))
        }

        /// How many payments the plan still asks for; the current one always counts.
        var remaining: Int { max(1, installments.count - paid) }

        /// The installment the plan stands on: the one due on its date. A date the user moved
        /// between its neighbours keeps the next unpaid installment; any other date means the
        /// installment due nearest to it.
        func current(on plannedDate: String) throws -> Int {
            if let exact = installments.firstIndex(where: { $0.due == plannedDate }) { return exact }
            if installments.indices.contains(paid), paid == 0 || installments[paid - 1].due < plannedDate,
                paid + 1 == installments.count || plannedDate < installments[paid + 1].due
            {
                return paid
            }
            guard let later = installments.firstIndex(where: { $0.due > plannedDate }) else { return installments.count - 1 }
            if later == 0 { return 0 }
            let before = try CalendarDays.difference(from: installments[later - 1].due, to: plannedDate)
            let after = try CalendarDays.difference(from: plannedDate, to: installments[later].due)
            return before < after ? later - 1 : later
        }

        /// The installment due after the one on `plannedDate` is paid, or nil once every
        /// installment has an execution, so a planned date moved onto the last installment cannot
        /// settle the loan in one payment (Astra audit-102 #11).
        func next(after plannedDate: String) throws -> Installment? {
            if paid + 1 >= installments.count { return nil }
            let later = try current(on: plannedDate) + 1
            return installments[later < installments.count ? later : paid + 1]
        }

        /// The payments still to come: the plan's own amount on its date, then each later
        /// installment on its due date.
        func occurrences(from plannedDate: String, amount: String) throws -> [Occurrence] {
            let later = installments.dropFirst(try current(on: plannedDate) + 1).prefix(remaining - 1)
            return [Occurrence(date: plannedDate, amount: amount)]
                + (try later.map { Occurrence(date: $0.due, amount: try $0.amount()) })
        }
    }

    /// What `getForCommitmentProjection` reads off a row.
    struct Commitment: Sendable {
        var label: String?
        let id: Int
        let plannedDate: String
        let amount: String
        let currency: String?
        let isRecurring: Bool
        let recurrencePattern: String?
        let recurrenceDay: Int?
        let recurrenceEndDate: String?
        let maxOccurrences: Int?
        let executionCount: Int
        /// Nil for a plan with no stored installment table (Astra audit-102 #3).
        let loan: LoanTable?

        init(_ row: SQLRow) throws {
            id = try row.integerId("id")
            plannedDate = try row.text("planned_date")
            amount = try row.text("amount")
            currency = try row.optionalText("currency")
            isRecurring = try row.bool("is_recurring")
            recurrencePattern = try row.optionalText("recurrence_pattern")
            recurrenceDay = try row.optionalInt64("recurrence_day").map(Int.init)
            recurrenceEndDate = try row.optionalText("recurrence_end_date")
            if let value = try row.optionalInt64("max_occurrences") { maxOccurrences = Int(value) } else {
                maxOccurrences = nil
            }
            executionCount = Int(try row.int64("execution_count"))
            loan = try LoanTable(row)
        }
    }

    /// `getForCommitmentProjection`: active, unexecuted rows through a day boundary, without the
    /// plans of excluded categories and recipients (`exclusions` built over the `pt` alias).
    static func commitments(
        _ session: BackendSession, horizonEnd: String, exclusions: AggregationsArea.ExclusionClauses? = nil
    ) throws -> [Commitment] {
        try session.rows(
            """
            SELECT pt.id, pt.planned_date, pt.amount, pt.currency, pt.is_recurring, \
                   COALESCE(NULLIF(pt.memo, ''), (SELECT name FROM recipients WHERE id = pt.recipient_id)) AS display_label, \
                   pt.recurrence_pattern, pt.recurrence_day, pt.recurrence_end_date, pt.max_occurrences, \
                   (SELECT COUNT(*) FROM planned_transaction_executions AS "pte" \
                    WHERE "pte"."planned_transaction_id" = "pt"."id") AS "execution_count", \
                   \(LoanTable.column) \
            FROM planned_transactions pt \
            \(exclusions?.joins ?? "") \
            WHERE pt.is_active = 1 AND pt.is_executed = 0 AND pt.planned_date <= ts_date(?) \
            \(exclusions?.whereClause ?? "") \
            ORDER BY pt.planned_date ASC, pt.id ASC
            """, [.text(horizonEnd)]).map { row in
                var commitment = try Commitment(row)
                commitment.label = try row.optionalText("display_label")
                return commitment
            }
    }

    /// `remainingOccurrences`: the row's occurrence budget, capped at 500. A loan with a
    /// stored table has only the installments still due (Astra audit-102 #3). Swift only.
    static func remainingOccurrences(_ row: Commitment) -> Int {
        min(max(0, uncappedBudget(row) ?? 500), 500)
    }

    /// The occurrences the row has left from its planned date, nil when unlimited.
    static func uncappedBudget(_ row: Commitment) -> Int? {
        if let loan = row.loan { return loan.remaining }
        guard let budget = row.maxOccurrences else { return nil }
        return budget - row.executionCount
    }

    /// The plan still has a payment left on or after `today`: neither its occurrence limit nor
    /// its end date (Astra audit-102 #21) has passed.
    static func stillRepeats(_ row: Commitment, today: String) -> Bool {
        guard remainingOccurrences(row) > 0 else { return false }
        guard row.loan == nil, let end = row.recurrenceEndDate else { return true }
        return end >= today
    }

    /// `occurrencesBetween`: the plan's dates inside the window with the amount due on each. A
    /// loan with a stored table has its own date and amount per installment (its final one can
    /// hold the whole principal); any other plan repeats its amount. The totals, the reports, the
    /// cash estimate, the forecast and the assistant all read this.
    static func occurrencesBetween(_ row: Commitment, _ fromYmd: String, _ toYmd: String) throws -> [Occurrence] {
        if let loan = row.loan {
            return try loan.occurrences(from: row.plannedDate, amount: row.amount)
                .filter { $0.date >= fromYmd && $0.date <= toYmd }
        }
        return try repeatedDates(row, fromYmd, toYmd).map { Occurrence(date: $0, amount: row.amount) }
    }

    /// The generated dates of a plan inside the window, honouring its recurrence end date.
    private static func repeatedDates(_ row: Commitment, _ fromYmd: String, _ toYmd: String) throws -> [String] {
        let remaining = remainingOccurrences(row)
        if remaining == 0 { return [] }
        guard row.plannedDate < fromYmd, row.isRecurring,
            let pattern = row.recurrencePattern, Recurrence.parseStep(.string(pattern)) != nil
        else {
            return try Recurrence.expandOccurrences(
                row: (row.plannedDate, row.isRecurring, row.recurrencePattern),
                recurrenceDay: row.recurrenceDay, horizonYmd: toYmd, maxOccurrences: remaining
            ).filter { date in
                date >= fromYmd && (row.recurrenceEndDate == nil || date <= row.recurrenceEndDate ?? date)
            }
        }
        // An overdue plan: the 500-occurrence allowance counts from the window's start, not
        // from the stored date, so years of overdue dates do not use it up before the window
        // (Astra report 4, finding 8). A finite plan spends its own budget on the skipped
        // dates instead, so 1,000 daily dates still reach a window 600 days on (Astra
        // audit-102 #22). Swift only.
        let day = try Recurrence.anchorDay(row.plannedDate, stored: row.recurrenceDay)
        var current = row.plannedDate
        var steps = 0
        while current < fromYmd {
            guard let next = try? Recurrence.nextOccurrenceYmd(current, pattern, anchorDay: day), next > current
            else { return [] }
            current = next
            steps += 1
            // About 270 years of daily dates: a stored date older than that projects nothing.
            if steps > 100_000 { return [] }
        }
        var windowBudget = remaining
        if let budget = uncappedBudget(row) {
            let left = budget - steps
            if left <= 0 { return [] }
            windowBudget = min(left, 500)
        }
        return try Recurrence.expandOccurrences(
            row: (current, true, pattern), recurrenceDay: day, horizonYmd: toYmd, maxOccurrences: windowBudget
        ).filter { date in
            date >= fromYmd && (row.recurrenceEndDate == nil || date <= row.recurrenceEndDate ?? date)
        }
    }

    /// What the plans ask for on one day, in one currency.
    struct DueTotal: Sendable {
        let date: String
        let currency: String
        let amount: PrecisionDecimal
        let count: Int
    }

    /// Every planned date inside the window, added up per day and currency, day ascending.
    static func dueTotals(
        _ session: BackendSession, from: String, to: String, exclusions: AggregationsArea.ExclusionClauses? = nil
    ) throws -> [DueTotal] {
        struct Key: Hashable {
            let date: String
            let currency: String
        }
        var totals: [Key: (amount: PrecisionDecimal, count: Int)] = [:]
        for row in try commitments(session, horizonEnd: to, exclusions: exclusions) {
            let currency = AccountsArea.storedCurrencyCode(row.currency)
            for occurrence in try occurrencesBetween(row, from, to) {
                let key = Key(date: occurrence.date, currency: currency)
                let amount = try PrecisionDecimal.from(occurrence.amount)
                let known = totals[key]
                totals[key] = (known.map { $0.amount.plus(amount) } ?? amount, (known?.count ?? 0) + 1)
            }
        }
        return totals.map { DueTotal(date: $0.key.date, currency: $0.key.currency, amount: $0.value.amount, count: $0.value.count) }
            .sorted { ($0.date, $0.currency) < ($1.date, $1.currency) }
    }

    /// A Money figure: the amount with its stored currency (`money()` of `lib/money.ts`).
    struct Money: Sendable {
        let amount: PrecisionDecimal
        let currency: String
    }

    /// `plannedAmount`: `money(row.amount, currencyCode(row.currency))`, or another of the
    /// plan's amounts in its currency.
    static func plannedAmount(_ row: Commitment, _ amount: String? = nil) throws -> Money {
        Money(
            amount: try PrecisionDecimal.from(amount ?? row.amount),
            currency: AccountsArea.storedCurrencyCode(row.currency))
    }

    /// `times`: `money(multiply(value.amount, factor), value.currency)`.
    static func times(_ value: Money, _ factor: PrecisionDecimal) -> Money {
        Money(amount: value.amount.times(factor), currency: value.currency)
    }

    /// `sumMoney` over one currency: the exact sum.
    static func sum(_ values: [PrecisionDecimal]) -> PrecisionDecimal {
        var total = PrecisionDecimal.zero
        for value in values { total = total.plus(value) }
        return total
    }

    /// `roundMoney`: half-even to two places, as a number.
    static func roundMoney(_ value: PrecisionDecimal) -> Double { value.toDecimalPlaces(2).toNumber }

    /// `roundedSum` of `plannedTotalsService`.
    static func roundedSum(_ values: [PrecisionDecimal]) -> Double { roundMoney(sum(values)) }

    /// `convertAtLatestRates`: through EUR, nil when either side has no stored rate.
    static func convert(_ value: Money, to target: String, rates: [String: PrecisionDecimal]) throws -> Money? {
        let source = AccountsArea.storedCurrencyCode(value.currency)
        if source == target { return Money(amount: value.amount, currency: target) }
        guard let fromRate = rates[source], let toRate = rates[target] else { return nil }
        return Money(amount: try value.amount.times(fromRate).dividedBy(toRate), currency: target)
    }

    /// GET /totals: `computePlannedTotals({ currency })`: the rest of the month, the
    /// monthly equivalent, and the next-eight-days strip, every recurring occurrence
    /// counted on its own day, converted at the latest stored rates.
    struct Contributions {
        var monthly: [PlannedCalculation.Line] = []
        var window: [PlannedCalculation.Line] = []

        var restOfMonth: [PlannedCalculation.Line] = []
        var records: [PlannedCalculation.Record] = []

        static func line(_ row: Commitment, dates: [String], amount: PrecisionDecimal?) -> PlannedCalculation.Line {
            PlannedCalculation.Line(
                id: PlannedTransactionID(rawValue: row.id), label: row.label, dates: dates,
                amount: amount.flatMap { Decimal(string: $0.description, locale: Locale(identifier: "en_US_POSIX")) })

        }
    }

    static func totals(_ session: BackendSession, currency: String) throws -> Answer<OpenAPI.PlannedTotals> {
        var omitted: Contributions?
        return try totals(session, currency: currency, contributions: &omitted)
    }

    static func totals(_ session: BackendSession, currency: String, contributions: inout Contributions?) throws
        -> Answer<OpenAPI.PlannedTotals>
    {
        let rows = try commitments(session, horizonEnd: "9999-12-31")
        if contributions != nil {
            contributions?.records = rows.map {
                .init(id: PlannedTransactionID(rawValue: $0.id), label: $0.label, isActive: true, isExecuted: false)
            }
            let omitted = try session.rows(
                """
                SELECT pt.id, pt.is_active, pt.is_executed, COALESCE(NULLIF(pt.memo, ''), r.name) AS label
                FROM planned_transactions pt LEFT JOIN recipients r ON r.id = pt.recipient_id
                WHERE pt.is_active = 0 OR pt.is_executed = 1
                ORDER BY pt.planned_date DESC, pt.id DESC
                """, [])
            for row in omitted {
                contributions?.records.append(try .init(
                    id: PlannedTransactionID(rawValue: row.integerId("id")), label: row.optionalText("label"),
                    isActive: row.bool("is_active"), isExecuted: row.bool("is_executed")))
            }
        }
        let rates = try AccountsArea.latestRatesToEur(session)
        let today = session.today()

        // Both windows below start today, so each row is expanded once through the later end and
        // the nearer window is a prefix of it. An amount is converted once, on first use
        // (consolidated-95 #81).
        let monthEnd = try CalendarDays.adding(-1, to: CalendarDays.firstOfMonth(today, monthOffset: 1))
        let lastDate = try CalendarDays.adding(7, to: today)
        let upcoming = try rows.map { try occurrencesBetween($0, today, max(monthEnd, lastDate)) }
        var conversions = [[String: Money?]](repeating: [:], count: rows.count)
        func convertedAmount(_ index: Int, _ amount: String) throws -> Money? {
            if let known = conversions[index][amount] { return known }
            let converted = try convert(try plannedAmount(rows[index], amount), to: currency, rates: rates)
            conversions[index].updateValue(converted, forKey: amount)
            return converted
        }
        /// The converted amounts of some of a row's dates, or nil when no rate converts them.
        func convertedAmounts(_ index: Int, _ occurrences: some Sequence<Occurrence>) throws -> [PrecisionDecimal]? {
            var amounts: [PrecisionDecimal] = []
            for occurrence in occurrences {
                guard let converted = try convertedAmount(index, occurrence.amount) else { return nil }
                amounts.append(converted.amount)
            }
            return amounts
        }

        // restOfMonthTotals
        var restIncoming: [PrecisionDecimal] = []
        var restOutgoing: [PrecisionDecimal] = []
        var restUnconverted = 0
        for (index, row) in rows.enumerated() {
            let occurrences = upcoming[index].prefix { $0.date <= monthEnd }
            if occurrences.isEmpty { continue }
            let dates = occurrences.map(\.date)
            guard let amounts = try convertedAmounts(index, occurrences) else {
                contributions?.restOfMonth.append(Contributions.line(row, dates: dates, amount: nil))
                restUnconverted += 1
                continue
            }
            let total = sum(amounts)
            contributions?.restOfMonth.append(Contributions.line(row, dates: dates, amount: total))
            if total.lt(.zero) { restOutgoing.append(total) } else { restIncoming.append(total) }
        }

        // monthlyEquivalent
        var equivalents: [PrecisionDecimal] = []
        var equivalentsUnconverted = 0
        for (index, row) in rows.enumerated() {
            guard row.isRecurring else { continue }
            guard let factor = try Recurrence.monthlyOccurrenceFactor(row.recurrencePattern) else { continue }
            guard stillRepeats(row, today: today) else { continue }
            guard let converted = try convertedAmount(index, row.amount) else {
                contributions?.monthly.append(Contributions.line(row, dates: [], amount: nil))
                equivalentsUnconverted += 1
                continue
            }
            let equivalent = times(converted, factor).amount
            contributions?.monthly.append(Contributions.line(row, dates: [], amount: equivalent))
            equivalents.append(equivalent)
        }

        // nextDaysTotals
        var dates: [String] = []
        for offset in 0..<8 { dates.append(try CalendarDays.adding(offset, to: today)) }
        struct DayBucket {
            var incoming: [PrecisionDecimal] = []
            var outgoing: [PrecisionDecimal] = []
            var unconverted = 0
        }
        var days = Dictionary(uniqueKeysWithValues: dates.map { ($0, DayBucket()) })
        var unconvertedRows: Set<Int> = []
        for (index, row) in rows.enumerated() {
            let occurrences = upcoming[index].prefix { $0.date <= lastDate }
            if occurrences.isEmpty { continue }
            let amounts = try convertedAmounts(index, occurrences)
            contributions?.window.append(Contributions.line(row, dates: occurrences.map(\.date), amount: amounts.map(sum)))
            guard let amounts else {
                unconvertedRows.insert(row.id)
                for occurrence in occurrences { days[occurrence.date]?.unconverted += 1 }
                continue
            }
            // The bucket is changed in place: a copy would duplicate its whole list for every
            // payment of the day (consolidated-95 #80).
            for (occurrence, amount) in zip(occurrences, amounts) {
                if amount.lt(.zero) { days[occurrence.date]?.outgoing.append(amount) } else {
                    days[occurrence.date]?.incoming.append(amount)
                }
            }
        }
        let windowIncoming = sum(dates.flatMap { days[$0]?.incoming ?? [] })
        let windowOutgoing = sum(dates.flatMap { days[$0]?.outgoing ?? [] })

        func money(_ value: Double) throws -> Decimal { try ScreenValue.decimal(value) }
        return Answer(
            OpenAPI.PlannedTotals(
                currency: try ScreenValue.currency(currency), today: try ScreenValue.day(today),
                monthEnd: try ScreenValue.day(monthEnd),
                restOfMonth: .init(
                    incoming: try money(roundedSum(restIncoming)), outgoing: try money(roundedSum(restOutgoing)),
                    unconvertedCount: restUnconverted),
                monthlyEquivalent: .init(
                    total: try money(roundedSum(equivalents)), unconvertedCount: equivalentsUnconverted),
                nextDays: try dates.map { date in
                    let bucket = days[date] ?? DayBucket()
                    return .init(
                        date: try ScreenValue.day(date), incoming: try money(roundedSum(bucket.incoming)),
                        outgoing: try money(roundedSum(bucket.outgoing)), unconvertedCount: bucket.unconverted)
                },
                nextDaysTotal: .init(
                    from: try ScreenValue.day(today), to: try ScreenValue.day(lastDate),
                    incoming: try money(roundMoney(windowIncoming)), outgoing: try money(roundMoney(windowOutgoing)),
                    net: try money(roundMoney(windowIncoming.plus(windowOutgoing))),
                    unconvertedCount: unconvertedRows.count)))
    }

    // MARK: - GET /match-suggestions

    /// `plannedMatchCandidateRowSchema`: the fields the matcher reads.
    struct MatchCandidate: Sendable {
        let id: Int
        let recipientId: RecipientID?
        let recipientClusterId: RecipientID?
        let amount: String
        let plannedDate: String
        let currency: String?
        let isRecurring: Bool
        let recipientName: String?
        /// The account the plan is assigned to, if any.
        let account: AccountID?

        init(_ row: SQLRow) throws {
            id = try row.integerId("id")
            account = try row.optionalInt64("account_id").map { AccountID(rawValue: Int($0)) }
            if let value = try row.optionalInt64("recipient_id") {
                recipientId = RecipientID(rawValue: Int(value))
            } else { recipientId = nil }
            if let value = try row.optionalInt64("recipient_cluster_id") {
                recipientClusterId = RecipientID(rawValue: Int(value))
            } else { recipientClusterId = nil }
            amount = try row.text("amount")
            plannedDate = try row.text("planned_date")
            currency = try row.optionalText("currency")
            isRecurring = try row.bool("is_recurring")
            recipientName = try row.optionalText("recipient_name")
        }
    }

    /// `listActiveUnexecuted`: the auto-link candidate rows (loans excluded).
    static func activeUnexecuted(_ session: BackendSession) throws -> [MatchCandidate] {
        try session.rows(
            """
            SELECT pt.id, pt.recipient_id, \
                   COALESCE(r.primary_recipient_id, pt.recipient_id) AS recipient_cluster_id, \
                   pt.amount, pt.planned_date, pt.currency, pt.is_recurring, pt.account_id, \
                   \(recipientNameSQL) AS recipient_name \
            FROM planned_transactions pt \
            LEFT JOIN recipients r ON pt.recipient_id = r.id \
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id \
            WHERE pt.is_active = 1 AND pt.is_executed = 0 AND pt.recipient_id IS NOT NULL \
              AND (pt.is_loan = 0 OR pt.is_loan IS NULL)
            """).map(MatchCandidate.init)
    }

    /// `UnlinkedTransactionRow`: a recent transaction with no planned execution.
    struct UnlinkedTransaction: Sendable {
        let id: TransactionID
        let recipientClusterId: RecipientID?
        let amount: String
        let transactionDate: String
        let currency: String?
        let memo: String?
        let recipientName: String?

        init(_ row: SQLRow) throws {
            id = TransactionID(rawValue: try row.integerId("id"))
            if let value = try row.optionalInt64("recipient_cluster_id") {
                recipientClusterId = RecipientID(rawValue: Int(value))
            } else { recipientClusterId = nil }
            amount = try row.text("amount")
            transactionDate = try row.text("transaction_date")
            currency = try row.optionalText("currency")
            memo = try row.optionalText("memo")
            recipientName = try row.optionalText("recipient_name")
        }
    }

    /// `listRecentUnlinked` since a day.
    static func recentUnlinked(_ session: BackendSession, sinceDate: String) throws -> [UnlinkedTransaction] {
        try session.rows(
            """
            SELECT t.id, t.recipient_id, \
                   COALESCE(r.primary_recipient_id, t.recipient_id) AS recipient_cluster_id, \
                   t.amount, t.date AS transaction_date, t.currency, t.memo, r.name AS recipient_name \
            FROM transactions t \
            LEFT JOIN recipients r ON t.recipient_id = r.id \
            WHERE t.is_active = 1 AND t.recipient_id IS NOT NULL AND t.date >= ? \
              AND NOT (EXISTS (SELECT 1 FROM planned_transaction_executions AS "pte" \
                              WHERE "pte"."executed_transaction_id" = "t"."id")) \
            ORDER BY t.date DESC, t.id DESC
            """, [.text(sinceDate)]).map(UnlinkedTransaction.init)
    }

    /// GET /match-suggestions: `getMatchSuggestions`.
    static func matchSuggestions(_ session: BackendSession) throws
        -> Answer<OpenAPIOperations.GetPlannedMatchSuggestions.Response>
    {
        var suggestions: [PlannedMatchSuggestion] = []
        let active = try activeUnexecuted(session)
        if !active.isEmpty {
            let sinceDate = try CalendarDays.adding(-45, to: session.today())
            // Only the same recipient and currency can match, so the transactions are grouped by
            // both once, newest first within each group (consolidated-95 #83).
            struct MatchGroup: Hashable {
                let cluster: RecipientID
                let currency: String
            }
            func group(_ cluster: RecipientID?, _ currency: String?) -> MatchGroup? {
                guard let cluster, let currency, !currency.isEmpty else { return nil }
                return MatchGroup(cluster: cluster, currency: currency.uppercased())
            }
            var recent: [MatchGroup: [UnlinkedTransaction]] = [:]
            for transaction in try recentUnlinked(session, sinceDate: sinceDate) {
                guard let key = group(transaction.recipientClusterId, transaction.currency) else { continue }
                recent[key, default: []].append(transaction)
            }
            for planned in active {
                guard let key = group(planned.recipientClusterId, planned.currency), let sameParty = recent[key]
                else { continue }
                let like = PlannedMatchLike(
                    recipientClusterId: planned.recipientClusterId.map { WireValue.int($0.rawValue) },
                    currency: planned.currency.map { WireValue.string($0) },
                    amount: .string(planned.amount),
                    plannedDate: .string(planned.plannedDate))
                let candidates = sameParty.filter { transaction in
                    PlannedMatching.matchesTolerance(
                        like,
                        TxMatchLike(
                            recipientClusterId: transaction.recipientClusterId.map { WireValue.int($0.rawValue) },
                            currency: transaction.currency.map { WireValue.string($0) },
                            amount: .string(transaction.amount),
                            transactionDate: .string(transaction.transactionDate)))
                }
                if candidates.isEmpty { continue }
                let plannedAmount = try PrecisionDecimal.from(planned.amount).toNumber
                suggestions.append(
                    .init(
                        planned: .init(
                            id: PlannedTransactionID(rawValue: planned.id), recipientId: planned.recipientId,
                            recipientName: planned.recipientName, amount: try ScreenValue.decimal(plannedAmount),
                            plannedDate: planned.plannedDate, currency: try ScreenValue.currency(ifPresent: planned.currency),
                            isRecurring: planned.isRecurring),
                        candidates: try candidates.map { transaction in
                            .init(
                                id: transaction.id, recipientName: transaction.recipientName,
                                amount: try ScreenValue.decimal(try PrecisionDecimal.from(transaction.amount)),
                                transactionDate: transaction.transactionDate,
                                currency: try ScreenValue.currency(ifPresent: transaction.currency), memo: transaction.memo)
                        }))
            }
        }
        return Answer(.init(total: suggestions.count, items: suggestions))
    }

    // MARK: - POST /:id/execute

    // MARK: - POST / (create, port 10b)

    /// `booleanInput` bound as a parameter: the flag, or a 22P02 that surfaces as a 500.
    static func booleanSQL(_ value: WireValue?) throws -> SQLValue {
        if let flag = try SQLBooleanInput.read(value) { return .integer(flag ? 1 : 0) }
        return .null
    }

    /// `categoryField` / numbers: a bound value that must be integer.
    static func isJSInteger(_ number: Double) -> Bool {
        number.isFinite && number == number.rounded()
    }

    /// A string body value, as `z.string()` accepts.
    static func isJSString(_ value: WireValue?) -> Bool {
        if case .string? = value { return true }
        return false
    }

    /// `createPlannedSchema`: the leaf checks of the loose object in shape order, then —
    /// only when every leaf parsed — the superRefine checks (path-less messages) and the
    /// amount/max-occurrences coercions of its transform.
    static func createFields(_ request: InProcessRequest) throws -> WireObject {
        let body = try RequestBody.parseWire(request.body)
        guard case .object(var object)? = body ?? .object(WireObject()) else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \((body ?? .null).validationTypeName)")
        }
        var issues: [String] = []
        // A parse-level leaf issue (a transform that answers z.NEVER, a type
        // mismatch, `z.never()`) aborts the refinement below; only the account's
        // positive check rides beside it, as zod 4 runs that one non-fatally.
        var fatal = false

        // tags: an array of strings; each failure names the array (or its item).
        if let tags = object["tags"] {
            if case .array(let items) = tags {
                for (index, item) in items.enumerated() where !isJSString(item) {
                    issues.append("tags.\(index): tags must be an array of strings")
                    fatal = true
                }
            } else {
                issues.append("tags: tags must be an array of strings")
                fatal = true
            }
        }
        // memo: a string or null; create upper-cases it.
        if let memo = object["memo"], memo != .null, !isJSString(memo) {
            issues.append("memo: memo must be a string")
            fatal = true
        }
        // reminder_days_before: null passes; else an integer within 0...365, coerced.
        if let reminder = object["reminder_days_before"], reminder != .null {
            let number = reminder.wireNumber
            if !isJSInteger(number) || !(0...365).contains(number) {
                issues.append("reminder_days_before: reminder_days_before must be an integer between 0 and 365")
                fatal = true
            } else {
                object["reminder_days_before"] = .number(number)
            }
        }
        // currency: absent, null and "" all clear; anything else must read as ISO.
        let issuesBefore = issues.count
        TransactionsArea.currencyCode(object["currency"], issues: &issues)
            .map { object["currency"] = .string($0) }
        fatal = fatal || issues.count > issuesBefore
        // account_id: z.number().int().positive(). The type and int checks are fatal in
        // zod 4 — their issue aborts the refinement below; positive() is a plain check.
        var accountFatal = false
        if let account = object["account_id"] {
            if case .number(let number) = account {
                if number != number.rounded() {
                    accountFatal = true
                    issues.append("account_id: Invalid input: expected int, received number")
                } else if number <= 0 {
                    issues.append("account_id: Too small: expected number to be >0")
                }
            } else {
                accountFatal = true
                issues.append(
                    "account_id: Invalid input: expected number, received \(account.validationTypeName)")
            }
        } else {
            accountFatal = true
            issues.append("account_id: Invalid input: expected number, received undefined")
        }
        // bank_account: retired — anything but absence fails.
        if let bankAccount = object["bank_account"] {
            issues.append("bank_account: Invalid input: expected never, received \(bankAccount.validationTypeName)")
            fatal = true
        }

        // superRefine: zod aborts the whole refinement when a parse-level leaf is
        // fatal (`z.NEVER` of a transform, a type mismatch, `z.never()`); only the
        // account's positive check rides beside it.
        let isLoan = object["is_loan"].isTruthy
        if !(fatal || accountFatal) {
            if !isLoan {
                let hasPlannedDate = object["planned_date"].isTruthy
                let amount = object["amount"]
                if !hasPlannedDate || amount == nil || amount == .null {
                    issues.append("Missing required fields: planned_date, amount")
                } else {
                    // Number(amount), the value a non-finite or zero one refuses.
                    let value = amount?.wireNumber ?? .nan
                    if !value.isFinite || value == 0 {
                        issues.append("amount must be a non-zero finite number")
                    } else if abs(value) > 1_000_000_000_000 {
                        issues.append("amount must be between -1000000000000 and 1000000000000")
                    }
                }
            } else if let term = object["loan_term_months"], term.isTruthy {
                let value = term.wireNumber
                if value < 1 || value > 600 {
                    issues.append("loan_term_months must be between 1 and 600 months")
                }
            }
            // Only bounds that survive the loan branch's truthy deletion validate; a falsy
            // value is a valid clear, as `assertYmd`'s own `!value` branch reads it.
            if let end = object["recurrence_end_date"], end != .null, end.isTruthy,
                !(isLoan && end.isTruthy)
            {
                var dateIssues: [String] = []
                _ = TransactionsArea.ymd(end, "recurrence_end_date", &dateIssues)
                issues.append(contentsOf: dateIssues)
            }
            if let max = object["max_occurrences"], max != .null, !(isLoan && max.isTruthy),
                !isJSInteger(max.wireNumber) || max.wireNumber < 1
            {
                issues.append("max_occurrences must be a positive integer")
            }
            if !isLoan, object["is_recurring"].isTruthy,
            !Recurrence.isValidPattern(object["recurrence_pattern"])
        {
            issues.append(
                    "Invalid or missing recurrence_pattern: \(AccountsArea.looseText(object["recurrence_pattern"]))")
            }
        }
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }

        // The transform: a non-loan amount and max_occurrences coerce through Number().
        if !isLoan {
            if let amount = object["amount"], amount != .null { object["amount"] = .number(amount.wireNumber) }
            if let max = object["max_occurrences"], max != .null {
                object["max_occurrences"] = .number(max.wireNumber)
            }
        }
        return object
    }

    /// The limits of an amount and a cadence, for every writer: a zero amount can never be
    /// matched, and a date past the end of the calendar cannot be projected.
    static func checkLimits(amount: WireValue?, pattern: WireValue?) throws {
        if let amount, amount != .null {
            let value = amount.wireNumber
            if !value.isFinite || value == 0 {
                throw BackendHTTPError.validation("amount must be a non-zero finite number")
            }
            if abs(value) > 1_000_000_000_000 {
                throw BackendHTTPError.validation("amount must be between -1000000000000 and 1000000000000")
            }
        }
        if let step = Recurrence.parseStep(pattern), step.unit == .day, step.amount > Double(PlannedLimits.longestIntervalDays) {
            throw BackendHTTPError.validation(
                "recurrence_pattern: an interval can be at most \(PlannedLimits.longestIntervalDays) days")
        }
    }

    /// POST "/": the loan schedule branch of the route, then `plannedTransactionService.create`.
    static func create(_ session: BackendSession, fields input: WireObject) throws -> Answer<OpenAPI.PlannedTransaction> {
        var data = input
        var schedule: [LoanSchedule.Installment] = []
        if data["is_loan"].isTruthy {
            let generated = try LoanSchedule.generate(.init(
                loanType: data["loan_type"], loanPrincipal: data["loan_principal"],
                loanAnnualInterestRate: data["loan_annual_interest_rate"],
                loanTermMonths: data["loan_term_months"], loanStartDate: data["loan_start_date"],
                loanPaymentDay: data["loan_payment_day"]))
            data["loan_regular_payment_amount"] = .number(generated.regularPaymentAmount)
            if let firstDueDate = generated.firstDueDate {
                data["loan_first_payment_date"] = .string(firstDueDate)
            }
            // The planned amount is the first installment's whole payment (principal plus
            // interest), not the regular principal figure (Astra report 4, finding 5). Swift only.
            data["amount"] = .number(-abs(generated.schedule.first?.paymentAmount ?? generated.regularPaymentAmount))
            if let firstDueDate = generated.firstDueDate { data["planned_date"] = .string(firstDueDate) }
            data["is_recurring"] = .bool(true)
            data["recurrence_pattern"] = .string("monthly")
            for key in ["frequency", "custom_interval_days", "end_date"] where data[key].isTruthy {
                data[key] = nil
            }
            if data["recurrence_end_date"].isTruthy { data["recurrence_end_date"] = nil }
            if data["max_occurrences"].isTruthy { data["max_occurrences"] = nil }
            schedule = generated.schedule
        } else {
            try checkLimits(amount: data["amount"], pattern: data["recurrence_pattern"])
        }

        // `plannedTransactionService.create`'s normalizations, mirrored field by field.
        let memo: WireValue
        if let raw = data["memo"], raw.isTruthy, case .string(let text) = raw {
            memo = .string(text.uppercased())
        } else {
            memo = .null
        }
        let currency: WireValue
        if let code = data["currency"], code.isTruthy, case .string(let text) = code {
            currency = .string(text.uppercased())
        } else {
            currency = .string("EUR")
        }
        // The `Number(...) : null` coercions of the normalizations.
        func coerced(_ value: WireValue?) -> WireValue? {
            guard let value, value != .null else { return .null }
            return .number(value.wireNumber)
        }
        // `x || null` — a falsy value clears.
        func orNull(_ value: WireValue?) -> WireValue? {
            value.isTruthy ? value : .null
        }
        let isLoan = data["is_loan"].isTruthy
        let recurrencePattern: WireValue = isLoan
            ? .string("monthly")
            : (orNull(data["recurrence_pattern"]) ?? .null)
        // `x || false`: a truthy value stays as written for `booleanInput` to read.
        let isRecurringFlag: WireValue = data["is_recurring"].isTruthy
            ? (data["is_recurring"] ?? .bool(true)) : .bool(false)
        let isLoanFlag: WireValue = isLoan ? (data["is_loan"] ?? .bool(true)) : .bool(false)

        let plannedId = try session.transaction { () throws -> Int in
            // `stampAccountIdForUpdate` — `account_id` always survives the schema.
            let account = data["account_id"]
            if let account, account != .null {
                let active = try session.row(
                    "SELECT id FROM accounts WHERE id = ? AND is_active = 1", [try SQLArguments.loose(account)])
                if active == nil {
                    throw BackendHTTPError.validation("account_id must reference an active account")
                }
            }
            let inserted = try session.row(
                """
                INSERT INTO planned_transactions (
                   planned_date, account_id, recipient_id, amount, memo, currency, category_id, comment, url,
                   is_recurring, recurrence_pattern, recurrence_end_date, max_occurrences,
                   reminder_days_before, is_executed, is_active,
                   is_loan, loan_type, loan_principal, loan_annual_interest_rate,
                   loan_term_months, loan_start_date, loan_payment_day,
                   loan_regular_payment_amount, loan_first_payment_date
                 ) VALUES (
                   ts_date(?), ?, ?, vision_numeric(?, 18, 4), ?, ?, ?, ?, ?,
                   ?, ?, ts_date(?), ?,
                   ?, 0, 1,
                   ?, ?, vision_numeric(?, 18, 4), vision_numeric(?, 8, 4),
                   ?, ts_date(?), ?,
                   vision_numeric(?, 18, 4), ts_date(?)
                 ) RETURNING id
                """,
                try [
                    SQLArguments.loose(data["planned_date"]),
                    SQLArguments.loose(account),
                    SQLArguments.loose(data["recipient_id"]),
                    SQLArguments.looseDecimal(data["amount"]),
                    textSQL(memo),
                    textSQL(currency),
                    SQLArguments.loose(data["category_id"]),
                    textSQL(data["comment"]),
                    textSQL(data["url"].isTruthy ? data["url"] : .null),
                    booleanSQL(isRecurringFlag),
                    textSQL(recurrencePattern),
                    SQLArguments.loose(orNull(data["recurrence_end_date"])),
                    SQLArguments.loose(coerced(data["max_occurrences"])),
                    SQLArguments.loose(coerced(data["reminder_days_before"])),
                    booleanSQL(isLoanFlag),
                    textSQL(orNull(data["loan_type"])),
                    SQLArguments.looseDecimal(coerced(data["loan_principal"])),
                    SQLArguments.looseDecimal(coerced(data["loan_annual_interest_rate"])),
                    SQLArguments.loose(coerced(data["loan_term_months"])),
                    SQLArguments.loose(orNull(data["loan_start_date"])),
                    SQLArguments.loose(coerced(data["loan_payment_day"])),
                    SQLArguments.looseDecimal(coerced(data["loan_regular_payment_amount"])),
                    SQLArguments.loose(orNull(data["loan_first_payment_date"])),
                ])
            guard let row = inserted else { throw UnhandledJSError("planned transaction INSERT returned no row") }
            let id = try row.integerId("id")
            if !schedule.isEmpty { try insertLoanSchedule(session, id: PlannedTransactionID(rawValue: id), schedule) }
            if case .array(let slugs)? = data["tags"], !slugs.isEmpty {
                try setPlannedTransactionTags(session, PlannedTransactionID(rawValue: id), slugs)
            }
            return id
        }
        let created = try getById(session, id: PlannedTransactionID(rawValue: plannedId))
        return try written(created, id: PlannedTransactionID(rawValue: plannedId), status: 201)
    }

    /// `insertLoanScheduleBatch`: the installment rows of a generated schedule, numbered after
    /// the payments the plan had before it became a loan.
    static func insertLoanSchedule(
        _ session: BackendSession, id: PlannedTransactionID, _ schedule: [LoanSchedule.Installment],
        paidBefore: Int = 0
    ) throws {
        var values: [SQLValue] = []
        var placeholders: [String] = []
        for installment in schedule {
            placeholders.append(
                "(?, ?, ts_date(?), vision_numeric(?, 18, 4), vision_numeric(?, 18, 4), "
                    + "vision_numeric(?, 18, 4), vision_numeric(?, 18, 4))")
            values.append(contentsOf: [
                idValue(id), .integer(Int64(paidBefore + installment.number)), .text(installment.dueDate),
                .text(SQLArguments.wireText(installment.paymentAmount)),
                .text(SQLArguments.wireText(installment.principalAmount)),
                .text(SQLArguments.wireText(installment.interestAmount)),
                .text(SQLArguments.wireText(installment.remainingPrincipal)),
            ])
        }
        try session.rows(
            """
            INSERT INTO planned_transaction_loan_schedule (
               planned_transaction_id, installment_number, due_date,
               payment_amount, principal_amount, interest_amount, remaining_principal
             ) VALUES \(placeholders.joined(separator: ", "))
            """, values)
    }

    /// `setPlannedTransactionTags`: replace the attached tags with the active slugs given.
    static func setPlannedTransactionTags(
        _ session: BackendSession, _ id: PlannedTransactionID, _ slugs: [WireValue]
    ) throws {
        try session.rows("DELETE FROM planned_transaction_tags WHERE planned_transaction_id = ?", [idValue(id)])
        let resolved = try session.rows(
            """
            SELECT id FROM tags WHERE slug IN (SELECT value FROM json_each(?)) AND is_active = 1
            """, [.text(WireValue.array(slugs).jsonText)])
        guard !resolved.isEmpty else { return }
        let ids = try WireValue.array(resolved.map { try .int($0.integerId("id")) })
        try session.rows(
            """
            INSERT INTO planned_transaction_tags (planned_transaction_id, tag_id)
             SELECT ?, value FROM json_each(?) WHERE true
             ON CONFLICT DO NOTHING
            """, [idValue(id), .text(ids.jsonText)])
    }

    // MARK: - PATCH /:id (update, port 10b)

    /// The columns `sanitizeUpdateFields("planned_transactions", …)` allows.
    static let updatableColumns: Set<String> = [
        "planned_date", "account_id", "recipient_id", "amount", "memo", "currency", "category_id",
        "comment", "url", "is_recurring", "recurrence_pattern", "recurrence_end_date", "max_occurrences",
        "reminder_days_before", "is_executed", "is_active", "last_executed_date", "is_loan", "loan_type",
        "loan_principal", "loan_annual_interest_rate", "loan_term_months", "loan_start_date",
        "loan_payment_day", "loan_regular_payment_amount", "loan_first_payment_date",
    ]

    /// The write plugin's conversions for an `UPDATE planned_transactions SET`.
    static func updateSQL(_ column: String, _ value: WireValue, _ time: SQLTimestamps) throws -> SQLValue {
        func canonical(precision: Int, scale: Int) throws -> SQLValue {
            if value == .null { return .null }
            switch value {
            case .string(let text):
                return .text(try ExactDecimal.parse(text).coerced(precision: precision, scale: scale).description)
            case .number(let number):
                return .text(
                    try ExactDecimal.parse(SQLArguments.wireText(number))
                        .coerced(precision: precision, scale: scale).description)
            case .null, .bool, .array, .object:
                return try SQLArguments.loose(value)
            }
        }
        if ["amount", "loan_principal", "loan_regular_payment_amount"].contains(column) {
            return try canonical(precision: 18, scale: 4)
        }
        if ["loan_annual_interest_rate"].contains(column) {
            return try canonical(precision: 8, scale: 4)
        }
        if ["is_active", "is_executed", "is_loan", "is_recurring"].contains(column) {
            return try booleanSQL(value)
        }
        if ["last_executed_date", "loan_first_payment_date", "loan_start_date", "planned_date", "recurrence_end_date"]
            .contains(column)
        {
            if let text = value.stringValue { return .text(try time.dateInputText(text)) }
            return try textSQL(value)
        }
        return try textColumns.contains(column) ? textSQL(value) : SQLArguments.loose(value)
    }

    /// The updatable columns of TEXT affinity that bind the raw value.
    static let textColumns: Set<String> = ["memo", "currency", "comment", "url", "recurrence_pattern", "loan_type"]

    /// `SQLArguments.loose` for a column of TEXT affinity: a double binds the text SQLite 3.53 stores for
    /// it, so the stored text does not depend on the system SQLite version.
    static func textSQL(_ value: WireValue?) throws -> SQLValue {
        SQLiteRealText.textAffinity(try SQLArguments.loose(value))
    }

    /// The typed create body as the normalized fields the writer reads (ADR-276): the same
    /// values the wire schema's parse leaves — no JSON round-trip, no re-validation of typed
    /// values. The parity envelope keeps `createFields(_:)`.
    static func createFields(of body: OpenAPI.PlannedTransactionCreate) -> WireObject {
        var object = WireObject()
        object["planned_date"] = .string(body.plannedDate.description)
        object["account_id"] = .number(Double(body.accountId.rawValue))
        body.recipientId.map { object["recipient_id"] = .number(Double($0.rawValue)) }
        body.memo.map { object["memo"] = .string($0) }
        object["amount"] = .number(NSDecimalNumber(decimal: body.amount).doubleValue)
        body.currency.map { object["currency"] = .string($0.rawValue) }
        body.categoryId.map { object["category_id"] = .number(Double($0.rawValue)) }
        body.comment.map { object["comment"] = .string($0) }
        body.url.map { object["url"] = .string($0) }
        body.isRecurring.map { object["is_recurring"] = .bool($0) }
        body.recurrencePattern.map { object["recurrence_pattern"] = .string($0) }
        body.recurrenceEndDate.map { object["recurrence_end_date"] = .string($0.description) }
        body.maxOccurrences.map { object["max_occurrences"] = .number(Double($0)) }
        body.isLoan.map { object["is_loan"] = .bool($0) }
        body.loanType.map { object["loan_type"] = .string($0.rawValue) }
        body.loanPrincipal.map { object["loan_principal"] = .number(NSDecimalNumber(decimal: $0).doubleValue) }
        body.loanAnnualInterestRate.map {
            object["loan_annual_interest_rate"] = .number(NSDecimalNumber(decimal: $0).doubleValue)
        }
        body.loanTermMonths.map { object["loan_term_months"] = .number(Double($0)) }
        body.loanStartDate.map { object["loan_start_date"] = .string($0.description) }
        body.loanPaymentDay.map { object["loan_payment_day"] = .number(Double($0)) }
        body.tags.map { slugs in object["tags"] = .array(slugs.map(WireValue.string)) }
        return object
    }

    /// The Track dialog's typed body as the normalized fields the writer reads (ADR-276): a
    /// recurring payment with the given pattern.
    static func createFields(of body: PlannedTrackBody) -> WireObject {
        var object = WireObject()
        object["planned_date"] = .string(body.plannedDate)
        body.accountId.map { object["account_id"] = .number(Double($0.rawValue)) }
        object["recipient_id"] = .number(Double(body.recipientId.rawValue))
        object["memo"] = .string(body.memo)
        object["amount"] = .number(NSDecimalNumber(decimal: body.amount).doubleValue)
        object["currency"] = .string(body.currency.rawValue)
        body.categoryId.map { object["category_id"] = .number(Double($0.rawValue)) }
        object["is_recurring"] = .bool(body.isRecurring)
        object["recurrence_pattern"] = .string(body.recurrencePattern)
        return object
    }

    /// The screen patch as the normalized fields the writer reads (ADR-276): an absent field
    /// leaves the column alone, an explicit `null` (`.some(nil)`) clears it. The parity
    /// envelope keeps `patchFields(_:)`.
    static func patchFields(of patch: PlannedPaymentPatch) -> WireObject {
        var object = WireObject()
        patch.plannedDate.map { object["planned_date"] = .string($0) }
        patch.accountId.map { object["account_id"] = .number(Double($0.rawValue)) }
        if let recipientId = patch.recipientId {
            object["recipient_id"] = recipientId.map { .number(Double($0.rawValue)) } ?? .null
        }
        patch.memo.map { object["memo"] = .string($0) }
        patch.amount.map { object["amount"] = .number(NSDecimalNumber(decimal: $0).doubleValue) }
        patch.currency.map { object["currency"] = .string($0.rawValue) }
        if let categoryId = patch.categoryId {
            object["category_id"] = categoryId.map { .number(Double($0.rawValue)) } ?? .null
        }
        if let comment = patch.comment { object["comment"] = comment.map(WireValue.string) ?? .null }
        if let url = patch.url { object["url"] = url.map(WireValue.string) ?? .null }
        patch.isRecurring.map { object["is_recurring"] = .bool($0) }
        patch.recurrencePattern.map { object["recurrence_pattern"] = .string($0) }
        if let endDate = patch.recurrenceEndDate {
            object["recurrence_end_date"] = endDate.map(WireValue.string) ?? .null
        }
        if let maxOccurrences = patch.maxOccurrences {
            object["max_occurrences"] = maxOccurrences.map { .number(Double($0)) } ?? .null
        }
        patch.isActive.map { object["is_active"] = .bool($0) }
        patch.isLoan.map { object["is_loan"] = .bool($0) }
        patch.loanType.map { object["loan_type"] = .string($0.rawValue) }
        patch.loanPrincipal.map { object["loan_principal"] = .number(NSDecimalNumber(decimal: $0).doubleValue) }
        patch.loanAnnualInterestRate.map {
            object["loan_annual_interest_rate"] = .number(NSDecimalNumber(decimal: $0).doubleValue)
        }
        patch.loanTermMonths.map { object["loan_term_months"] = .number(Double($0)) }
        patch.loanStartDate.map { object["loan_start_date"] = .string($0) }
        patch.loanPaymentDay.map { object["loan_payment_day"] = .number(Double($0)) }
        patch.tags.map { slugs in object["tags"] = .array(slugs.map(WireValue.string)) }
        return object
    }

    /// `patchPlannedSchema`: the leaf checks in shape order, with transform coercions applied.
    static func patchFields(_ request: InProcessRequest) throws -> WireObject {
        let body = try RequestBody.parseWire(request.body)
        guard case .object(var object)? = body ?? .object(WireObject()) else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \((body ?? .null).validationTypeName)")
        }
        var issues: [String] = []

        if let tags = object["tags"] {
            if case .array(let items) = tags {
                for (index, item) in items.enumerated() where !isJSString(item) {
                    issues.append("tags.\(index): tags must be an array of strings")
                }
            } else {
                issues.append("tags: tags must be an array of strings")
            }
        }
        if let reminder = object["reminder_days_before"], reminder != .null {
            let number = reminder.wireNumber
            if !isJSInteger(number) || !(0...365).contains(number) {
                issues.append("reminder_days_before: reminder_days_before must be an integer between 0 and 365")
            } else {
                object["reminder_days_before"] = .number(number)
            }
        }
        if let end = object["recurrence_end_date"], end != .null, end.isTruthy {
            var dateIssues: [String] = []
            _ = TransactionsArea.ymd(end, "recurrence_end_date", &dateIssues)
            issues.append(contentsOf: dateIssues.map { "recurrence_end_date: \($0)" })
        }
        if let max = object["max_occurrences"], max != .null,
            !isJSInteger(max.wireNumber) || max.wireNumber < 1
        {
            issues.append("max_occurrences: max_occurrences must be a positive integer")
        }
        if let currency = object["currency"] {
            if currency == .null || currency == .string("") {
                issues.append("currency: currency cannot be cleared")
            } else {
                if let code = TransactionsArea.currencyCode(currency, issues: &issues) {
                    object["currency"] = .string(code)
                }
            }
        }
        if let account = object["account_id"] {
            if case .number(let number) = account {
                if number != number.rounded() {
                    issues.append("account_id: Invalid input: expected int, received number")
                } else if number <= 0 {
                    issues.append("account_id: Too small: expected number to be >0")
                }
            } else if account != .null {
                issues.append(
                    "account_id: Invalid input: expected number, received \(account.validationTypeName)")
            }
        }
        if let bankAccount = object["bank_account"] {
            issues.append("bank_account: Invalid input: expected never, received \(bankAccount.validationTypeName)")
        }
        if let amount = object["amount"], amount != .null, amount != .string("") {
            let number = amount.wireNumber
            if !number.isFinite || number == 0 || abs(number) > 1_000_000_000_000 {
                issues.append("amount: amount must be a non-zero finite number within range")
            } else {
                object["amount"] = .number(number)
            }
        } else if let amount = object["amount"] {
            if amount == .null || amount == .string("") {
                issues.append("amount: amount must be a non-zero finite number within range")
            }
        }
        if let pattern = object["recurrence_pattern"], pattern.isTruthy,
            !Recurrence.isValidPattern(pattern)
        {
            issues.append("recurrence_pattern: Invalid recurrence_pattern: \(AccountsArea.looseText(pattern))")
        }
        return try objectAfterIssues(object, issues)
    }

    /// `parseInput`'s throw once every leaf of the patch schema was checked.
    static func objectAfterIssues(_ object: WireObject, _ issues: [String]) throws -> WireObject {
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return object
    }

    /// PATCH `/:id`: the route's resolvers, loan patch defaults, recurrence guard and the
    /// service's update in one transaction.
    static func update(
        _ session: BackendSession, id: PlannedTransactionID, request: InProcessRequest
    ) throws -> Answer<OpenAPI.PlannedTransaction> {
        // The route's own order: the row must exist before the body is validated.
        guard try getById(session, id: id) != nil else {
            throw BackendHTTPError.notFound("Planned transaction \(id.rawValue) not found")
        }
        return try update(session, id: id, fields: try patchFields(request))
    }

    /// The typed update core (ADR-276): the normalized patch fields without the request parse;
    /// the parity envelope keeps the request version above.
    static func update(_ session: BackendSession, id: PlannedTransactionID, fields patch: WireObject) throws
        -> Answer<OpenAPI.PlannedTransaction>
    {
        guard let existing = try getById(session, id: id) else {
            throw BackendHTTPError.notFound("Planned transaction \(id.rawValue) not found")
        }
        var fields = patch
        for key in ["links", "id", "executions", "execution_count", "executed_transaction_id"] {
            fields[key] = nil
        }

        // `resolveRecipientIdFromName`: the recipient name resolves or the update fails.
        if let name = fields["recipient_name"], name.isTruthy,
            !fields["recipient_id"].isTruthy
        {
            guard case .string(let text) = name else { throw UnhandledJSError("recipient_name is not a string") }
            let normalized = RecipientText.normalizeForMatching(text)
            guard let row = try session.row(
                "SELECT id FROM recipients WHERE normalized_name = ? LIMIT 1", [.text(normalized)])
            else { throw BackendHTTPError.validation("Recipient with name '\(text)' does not exist") }
            fields["recipient_id"] = .int(try row.integerId("id"))
        }
        fields["recipient_name"] = nil

        // `resolveCategoryIdFromName` of `categoryService`.
        if let name = fields["category_name"], name.isTruthy,
            !fields["category_id"].isTruthy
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
                fields["category_id"] = .int(try match.integerId("id"))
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
                fields["category_id"] = .int(try match.integerId("id"))
            }
        }
        fields["category_name"] = nil

        // `applyLoanPatchDefaults` + `resolveLoanScheduleDirective`.
        let loanKeys = [
            "loan_type", "loan_principal", "loan_annual_interest_rate", "loan_term_months",
            "loan_start_date", "loan_payment_day",
        ]
        let loanFieldsChanged = loanKeys.contains { fields[$0] != nil }
        let resultingIsLoan: Bool
        if let flag = fields["is_loan"] { resultingIsLoan = flag.isTruthy } else { resultingIsLoan = existing.isLoan }
        var generatedSchedule: [LoanSchedule.Installment]?
        if resultingIsLoan && (loanFieldsChanged || fields["is_loan"] == .bool(true)) {
            // `??` reads null as absent here, as JavaScript's nullish coalescing does.
            func loanValue(_ key: String, _ existingValue: WireValue?) -> WireValue? {
                let patched = fields[key]
                if let patched, patched != .null { return patched }
                return existingValue
            }
            // A PATCH that omits the start date regenerates the schedule from the stored one
            // (Astra report 4, finding 7). Swift only: the TypeScript reads `dbDate`, a
            // local-midnight `Date` whose string never matches the y-m-d shape, and answers
            // the loan-configuration error.
            let generated = try LoanSchedule.generate(.init(
                loanType: loanValue("loan_type", existing.loanType.map { .string($0) }),
                loanPrincipal: loanValue(
                    "loan_principal", existing.loanPrincipal.map { .string($0) }),
                loanAnnualInterestRate: loanValue(
                    "loan_annual_interest_rate", existing.loanAnnualInterestRate.map { .string($0) }),
                loanTermMonths: loanValue(
                    "loan_term_months", existing.loanTermMonths.map { .int($0) }),
                loanStartDate: loanValue(
                    "loan_start_date", existing.loanStartDate.map { .string(String($0.prefix(10))) }),
                loanPaymentDay: loanValue(
                    "loan_payment_day", existing.loanPaymentDay.map { .int($0) })))
            fields["loan_regular_payment_amount"] = .number(generated.regularPaymentAmount)
            if let firstDueDate = generated.firstDueDate {
                fields["loan_first_payment_date"] = .string(firstDueDate)
            }
            if fields["planned_date"] == nil {
                // A loan that already stands on a later installment stays there: a rate edit
                // after January's payment keeps February due (Astra audit-102 #2). Swift only.
                let kept = existing.isLoan
                    ? generated.schedule.first(where: { $0.dueDate >= String(existing.plannedDate.prefix(10)) })?.dueDate
                    : nil
                if let date = kept ?? generated.firstDueDate { fields["planned_date"] = .string(date) }
            }
            // The whole payment of the installment the plan now stands on: the first one due on
            // or after its planned date (Astra report 4, finding 5). Swift only.
            let plannedOn = fields["planned_date"]?.stringValue ?? existing.plannedDate
            let current = generated.schedule.first { $0.dueDate >= plannedOn } ?? generated.schedule.first
            fields["amount"] = .number(-abs(current?.paymentAmount ?? generated.regularPaymentAmount))
            if fields["is_recurring"] == nil { fields["is_recurring"] = .bool(true) }
            if fields["recurrence_pattern"] == nil { fields["recurrence_pattern"] = .string("monthly") }
            generatedSchedule = generated.schedule
        } else if fields["is_loan"] == .bool(false), existing.isLoan {
            for key in [
                "loan_type", "loan_principal", "loan_annual_interest_rate", "loan_term_months",
                "loan_start_date", "loan_payment_day", "loan_regular_payment_amount",
                "loan_first_payment_date",
            ] {
                fields[key] = .null
            }
        }
        // A loan ends with its installment table: the limits of the plan it was before go, as in
        // `create`. Swift only.
        if resultingIsLoan, generatedSchedule != nil || !existing.loanSchedule.isEmpty {
            if existing.recurrenceEndDate != nil || fields["recurrence_end_date"] != nil {
                fields["recurrence_end_date"] = .null
            }
            if existing.maxOccurrences != nil || fields["max_occurrences"] != nil { fields["max_occurrences"] = .null }
        }
        // A loan is a payment: an amount edit cannot turn it into projected income (Astra
        // audit-102 #12). Swift only.
        if resultingIsLoan, let amount = fields["amount"], amount != .null,
            let value = Double(AccountsArea.looseText(amount)), value > 0
        {
            throw BackendHTTPError.validation("A loan payment amount must be negative")
        }
        // A loan's amount is its installment's payment, which a loan without interest leaves at 0.
        try checkLimits(
            amount: resultingIsLoan ? nil : fields["amount"],
            pattern: resultingIsLoan ? nil : fields["recurrence_pattern"])
        // The loan schedule directive: the generated rows, [] to clear, nil to leave as is.
        let loanScheduleDirective: [LoanSchedule.Installment]?
        if let generated = generatedSchedule {
            loanScheduleDirective = generated
        } else if fields["is_loan"] == .bool(false), existing.isLoan {
            loanScheduleDirective = []
        } else {
            loanScheduleDirective = nil
        }

        // The merged-state recurrence guard, only when the PATCH touches those fields.
        if fields["is_recurring"] != nil || fields["recurrence_pattern"] != nil {
            let resultingRecurring: Bool
            if fields["is_recurring"] != nil {
                resultingRecurring = fields["is_recurring"].isTruthy
            } else {
                resultingRecurring = existing.isRecurring
            }
            let resultingPattern: WireValue?
            if let pattern = fields["recurrence_pattern"] {
                resultingPattern = pattern
            } else {
                resultingPattern = existing.recurrencePattern.map { .string($0) }
            }
            if !resultingIsLoan, resultingRecurring, !Recurrence.isValidPattern(resultingPattern) {
                throw BackendHTTPError.validation(
                    "Invalid or missing recurrence_pattern: \(AccountsArea.looseText(resultingPattern))")
            }
        }

        // `sanitizeUpdateFields` — the allow-list, with lower-cased, trimmed keys.
        var sanitized: [(String, WireValue)] = []
        var tags: [WireValue]?
        for (key, value) in fields.entries {
            let normalized = TextWhitespace.trim(key.lowercased())
            if ["tags"].contains(key) {
                if case .array(let slugs) = value { tags = slugs }
                continue
            }
            if PlannedArea.updatableColumns.contains(normalized) { sanitized.append((normalized, value)) }
        }
        let found = try session.transaction { () throws -> Bool in
            // `stampAccountIdForUpdate` — inside the write transaction.
            let accountColumn = "account_id"
            if let index = sanitized.firstIndex(where: { $0.0 == accountColumn }) {
                let account = sanitized[index].1
                if account != .null {
                    let active = try session.row(
                        "SELECT id FROM accounts WHERE id = ? AND is_active = 1", [try SQLArguments.loose(account)])
                    if active == nil {
                        throw BackendHTTPError.validation("account_id must reference an active account")
                    }
                }
            }
            let changes = sanitized
            if changes.isEmpty {
                let exists = try session.row(
                    "SELECT id FROM planned_transactions WHERE id = ?", [idValue(id)]) != nil
                guard exists else { return false }
            } else {
                // Another date or cadence is a new series: it repeats on its own day (ADR-284).
                let changed = Dictionary(changes, uniquingKeysWith: { $1 })
                let newDate = changed["planned_date"].map { $0.stringValue.map { String($0.prefix(10)) } }
                let newPattern = changed["recurrence_pattern"].map(\.stringValue)
                let restarts =
                    (newDate ?? existing.plannedDate) != existing.plannedDate
                    || (newPattern ?? existing.recurrencePattern) != existing.recurrencePattern
                let assignments = changes.map { "\($0.0) = ?" } + (restarts ? ["recurrence_day = NULL"] : [])
                let arguments = try changes.map { try updateSQL($0.0, $0.1, session.time) }
                let updated = try session.rows(
                    """
                    UPDATE planned_transactions SET \(assignments.joined(separator: ", ")), updated_at = now() \
                    WHERE id = ? RETURNING id
                    """, arguments + [idValue(id)])
                guard !updated.isEmpty else { return false }
            }
            if let directive = loanScheduleDirective {
                let paidBefore = try existing.isLoan
                    ? session.row(
                        """
                        SELECT installment_number - 1 AS v FROM planned_transaction_loan_schedule \
                        WHERE planned_transaction_id = ? ORDER BY installment_number LIMIT 1
                        """, [idValue(id)]).map { Int(try $0.int64("v")) } ?? 0
                    : existing.executionCount ?? 0
                try session.rows(
                    "DELETE FROM planned_transaction_loan_schedule WHERE planned_transaction_id = ?",
                    [idValue(id)])
                if !directive.isEmpty {
                    try insertLoanSchedule(session, id: id, directive, paidBefore: paidBefore)
                }
            }
            if fields["is_executed"] == nil {
                try settleEdit(session, id: id, before: existing, patch: patch)
            }
            if let tags {
                try setPlannedTransactionTags(session, id, tags)
            }
            return true
        }
        guard found else { throw BackendHTTPError.notFound("Planned transaction \(id.rawValue) not found") }
        return try written(try getById(session, id: id), id: id)
    }

    /// The answer of a write: the row read back.
    private static func written(
        _ row: PlannedRow?, id: PlannedTransactionID, status: Int = 200, headers: [String: String] = [:]
    ) throws -> Answer<OpenAPI.PlannedTransaction> {
        guard let row else { throw BackendHTTPError.notFound("Planned transaction \(id.rawValue) not found") }
        return Answer(status: status, headers: headers, value: try row.screenValue(), data: row.json)
    }

    /// Whether a plan is finished follows from its limits after an edit too, not only after a
    /// payment: a finished plan that has room again stands on its next date, and one whose last
    /// date is taken away is finished. A finished plan always stands on its last paid date, so
    /// undoing the edit brings the same date back. Swift only.
    private static func settleEdit(
        _ session: BackendSession, id: PlannedTransactionID, before: PlannedRow, patch: WireObject
    ) throws {
        guard
            let state = try session.row(
                """
                SELECT pt.*, (SELECT COUNT(*) FROM planned_transaction_executions AS "e" \
                              WHERE "e"."planned_transaction_id" = "pt"."id") AS "execution_count", \
                       \(LoanTable.column) \
                FROM planned_transactions pt WHERE pt.id = ?
                """, [idValue(id)])
        else { return }
        let plan = try Commitment(state)
        let loanChanged = plan.loan?.installments != before.loanSchedule.map {
            LoanTable.Installment(due: $0.dueDate, payment: $0.paymentAmount)
        } && (plan.loan != nil || before.isLoan)
        guard loanChanged || plan.plannedDate != before.plannedDate || plan.isRecurring != before.isRecurring
            || plan.recurrencePattern != before.recurrencePattern || plan.maxOccurrences != before.maxOccurrences
            || plan.recurrenceEndDate != before.recurrenceEndDate
        else { return }

        func stand(on date: String, amount: String, finished: Bool, day: Int?) throws {
            _ = try session.write(
                """
                UPDATE planned_transactions \
                SET planned_date = ?, amount = vision_numeric(?, 18, 4), is_executed = ?, recurrence_day = ? WHERE id = ?
                """,
                [.text(date), .text(amount), .integer(finished ? 1 : 0),
                 day.map { .integer(Int64($0)) } ?? .null, idValue(id)])
        }
        // A finished plan whose date the user moved later is due on that date.
        let moved = patch["planned_date"] != nil && plan.plannedDate > before.plannedDate
        if let loan = plan.loan {
            if loan.paid >= loan.installments.count {
                guard loanChanged, !before.isExecuted, let last = loan.installments.last else { return }
                return try stand(on: last.due, amount: try last.amount(), finished: true, day: nil)
            }
            if before.isExecuted, before.isLoan, !moved {
                let next = loan.installments[loan.paid]
                return try stand(on: next.due, amount: try next.amount(), finished: false, day: nil)
            }
            // A date moved onto another installment brings that installment's payment along,
            // unless the edit also gave an amount of its own.
            var amount = plan.amount
            let index = try loan.current(on: plan.plannedDate)
            // The installments the date was moved past are not due any more: without this, the plan
            // came back to them after its last installment (A05-17).
            try setPaidBefore(session, id, max(0, index - loan.linked))
            if !loanChanged, plan.amount == before.amount, index != (try loan.current(on: before.plannedDate)) {
                amount = try loan.installments[index].amount()
            }
            if before.isExecuted || amount != plan.amount {
                try stand(on: plan.plannedDate, amount: amount, finished: false, day: nil)
            }
            return
        }
        guard plan.isRecurring, let pattern = plan.recurrencePattern else {
            if before.isExecuted, moved {
                // One payment again: the limits of a series it was before would hide it.
                _ = try session.write(
                    "UPDATE planned_transactions SET max_occurrences = NULL, recurrence_end_date = NULL WHERE id = ?",
                    [idValue(id)])
                try stand(on: plan.plannedDate, amount: plan.amount, finished: false, day: nil)
            }
            return
        }
        let day = try Recurrence.anchorDay(plan.plannedDate, stored: plan.recurrenceDay)
        func shortened(_ date: String) throws -> Int? {
            Recurrence.parseStep(.string(pattern))?.unit == .month
                ? try Recurrence.shortenedDay(date, anchorDay: day) : nil
        }
        let spent = (uncappedBudget(plan) ?? 1) <= 0
        func ended(before date: String) -> Bool { plan.recurrenceEndDate.map { date > $0 } ?? false }
        if before.isExecuted {
            guard !spent,
                let next = moved
                    ? plan.plannedDate
                    : try Recurrence.nextOccurrenceYmd(plan.plannedDate, pattern, anchorDay: day),
                !ended(before: next)
            else { return }
            try stand(on: next, amount: plan.amount, finished: false, day: try shortened(next))
        } else if plan.executionCount > 0,
            // A date the user moved past the end date stays due: only a new end date ends a plan.
            spent || (plan.recurrenceEndDate != before.recurrenceEndDate && ended(before: plan.plannedDate)),
            let last = try Recurrence.previousOccurrenceYmd(plan.plannedDate, pattern, anchorDay: day)
        {
            try stand(on: last, amount: plan.amount, finished: true, day: try shortened(last))
        }
    }

    private static func setPaidBefore(_ session: BackendSession, _ id: PlannedTransactionID, _ count: Int) throws {
        try session.write(
            "UPDATE planned_transactions SET loan_installments_before = ?1 WHERE id = ?2 AND loan_installments_before <> ?1",
            [.integer(Int64(count)), idValue(id)])
    }

    /// Takes back the link between a plan and the transaction that paid it (A05-8). The newest
    /// payment moved the plan on, so without it the plan stands on that date again, and a finished
    /// plan is open again. An older payment leaves the plan where it is. The transaction stays, with
    /// the tags it got from the plan. Swift only.
    static func unlink(
        _ session: BackendSession, id: PlannedTransactionID, transactionId: TransactionID
    ) throws -> Answer<OpenAPI.PlannedTransaction> {
        let plan = try session.transaction { () throws -> PlannedRow? in
            let removed = try session.row(
                """
                DELETE FROM planned_transaction_executions \
                WHERE planned_transaction_id = ? AND executed_transaction_id = ? RETURNING id
                """, [idValue(id), .integer(Int64(transactionId.rawValue))])
            guard let removed else { throw BackendHTTPError.notFound("This payment is not linked to the planned payment") }
            guard
                let state = try session.row(
                    """
                    SELECT pt.*, (SELECT COUNT(*) FROM planned_transaction_executions AS "e" \
                                  WHERE "e"."planned_transaction_id" = "pt"."id") AS "execution_count", \
                           (SELECT MAX("e"."id") FROM planned_transaction_executions AS "e" \
                            WHERE "e"."planned_transaction_id" = "pt"."id") AS "newest_execution", \
                           (SELECT MAX("e"."execution_date") FROM planned_transaction_executions AS "e" \
                            WHERE "e"."planned_transaction_id" = "pt"."id") AS "newest_date", \
                           \(LoanTable.column) \
                    FROM planned_transactions pt WHERE pt.id = ?
                    """, [idValue(id)])
            else { return nil }
            let plan = try Commitment(state)
            let finished = try state.bool("is_executed")
            let isNewest = try state.optionalInt64("newest_execution").map { $0 < (try removed.int64("id")) } ?? true
            var fields: [(String, SQLValue)] = [
                ("last_executed_date", try state.optionalText("newest_date").map(SQLValue.text) ?? .null)
            ]
            if !isNewest {
                // The later payments took the installments after it, so the table stays in step.
                if let loan = plan.loan { try setPaidBefore(session, id, loan.paid - loan.linked + 1) }
            } else {
                fields.append(("is_executed", .integer(0)))
                if let loan = plan.loan {
                    if loan.installments.indices.contains(loan.paid) {
                        let open = loan.installments[loan.paid]
                        fields.append(("planned_date", .text(open.due)))
                        fields.append(("amount", .text(try open.amount())))
                    }
                } else if !finished, plan.isRecurring, let pattern = plan.recurrencePattern {
                    // A finished plan already stands on the date of its last payment.
                    let day = try Recurrence.anchorDay(plan.plannedDate, stored: plan.recurrenceDay)
                    if let paid = try Recurrence.previousOccurrenceYmd(plan.plannedDate, pattern, anchorDay: day) {
                        let kept = Recurrence.parseStep(.string(pattern))?.unit == .month
                            ? try Recurrence.shortenedDay(paid, anchorDay: day) : nil
                        fields.append(("planned_date", .text(paid)))
                        fields.append(("recurrence_day", kept.map { .integer(Int64($0)) } ?? .null))
                    }
                }
            }
            let updates = fields.map { ["amount"].contains($0.0) ? "amount = vision_numeric(?, 18, 4)" : "\($0.0) = ?" }
            try session.write(
                "UPDATE planned_transactions SET \(updates.joined(separator: ", ")), updated_at = now() WHERE id = ?",
                fields.map(\.1) + [idValue(id)])
            return try getById(session, id: id)
        }
        return try written(plan, id: id)
    }

    /// `executeBodySchema`: the executed transaction id and the optional execution date.
    struct ExecuteBody: Sendable {
        let executedTransactionId: TransactionID
        let executionDate: String?
    }

    /// The execute body as `parseInput(executeBodySchema, req.body ?? {})` reads it: an
    /// object whose transform checks the id first, then the date; the first failure wins.
    static func executeBody(_ request: InProcessRequest) throws -> ExecuteBody {
        let body = try RequestBody.parseWire(request.body)
        guard case .object(let fields)? = body ?? .object(WireObject()) else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \((body ?? .null).validationTypeName)")
        }
        let id = fields["executed_transaction_id"]
        guard let id, id.isTruthy else {
            throw BackendHTTPError.validation("Missing required field: executed_transaction_id")
        }
        guard let valid = RequestID.valid(id) else {
            throw BackendHTTPError.validation("executed_transaction_id must be a positive integer")
        }
        var executionDate: String?
        if let date = fields["execution_date"], date.isTruthy {
            var issues: [String] = []
            executionDate = TransactionsArea.ymd(date, "execution_date", &issues)
            if let issue = issues.first { throw BackendHTTPError.validation(issue) }
            if case .string(let text) = date, TransactionsArea.isYmdShape(text), executionDate != nil {
                // `validateDateString`'s `new Date` check accepted the y-m-d text.
            } else {
                throw BackendHTTPError.validation("execution_date is not a valid date")
            }
        }
        return ExecuteBody(
            executedTransactionId: TransactionID(rawValue: Int(valid)), executionDate: executionDate)
    }

    /// `plannedTransactionRepository.getById` + `hydratePlannedRow`.
    static func getById(_ session: BackendSession, id: PlannedTransactionID) throws -> PlannedRow? {
        guard let row = try session.row("\(projection) WHERE pt.id = ?", [idValue(id)]) else { return nil }
        return try hydrate(session, PlannedRow(row))
    }

    /// `hydratePlannedRow`: the executions, the loan schedule (loans) and the tags.
    static func hydrate(_ session: BackendSession, _ row: PlannedRow) throws -> PlannedRow {
        var row = row
        let executions = try session.rows(
            """
            SELECT id, planned_transaction_id, executed_transaction_id, execution_date, created_at \
            FROM planned_transaction_executions WHERE planned_transaction_id = ? \
            ORDER BY execution_date DESC
            """, [idValue(row.id)]).map(PlannedRow.Execution.init)
        row.executions = executions
        row.executionCount = executions.count
        row.executedTransactionId = executions.first?.executedTransactionId
        if row.isLoan {
            row.loanSchedule = try PlannedRow.Installment.table(session.rows(
                """
                SELECT installment_number, due_date, payment_amount, principal_amount, interest_amount, \
                       remaining_principal \
                FROM planned_transaction_loan_schedule WHERE planned_transaction_id = ? \
                ORDER BY installment_number ASC
                """, [idValue(row.id)]))
        }
        row.tags = try session.rows(
            """
            SELECT tg.id, tg.slug, tg.color, tg.is_active \
            FROM planned_transaction_tags AS ptt INNER JOIN tags AS tg ON tg.id = ptt.tag_id \
            WHERE ptt.planned_transaction_id = ? ORDER BY tg.slug ASC
            """, [idValue(row.id)]).map(PlannedRow.Tag.init)
        return row
    }

    /// `executePlanned` of `plannedExecutionService.ts`: one write transaction around the
    /// state read, the replay check, the guards, the advance and the tag inheritance; a
    /// duplicate replay answers with the `Idempotent-Replay` header.
    /// `DELETE /:id`: no row deleted is a 404 (the typed core behind the route, ADR-275).
    static func remove(_ session: BackendSession, id: PlannedTransactionID) throws -> HandlerResult {
        let deleted = try session.row(
            "DELETE FROM planned_transactions WHERE id = ? RETURNING id", [PlannedArea.idValue(id)])
        guard deleted != nil else {
            throw BackendHTTPError.notFound("Planned transaction \(id.rawValue) not found")
        }
        return HandlerResult.noContent
    }

    static func execute(
        _ session: BackendSession, id: PlannedTransactionID, body: ExecuteBody
    ) throws -> Answer<OpenAPI.PlannedTransaction> {
        let replay = try executeRow(session, id: id, body: body, expectedOccurrence: nil)
        return try written(replay.1, id: id, headers: replay.0 ? ["Idempotent-Replay": "true"] : [:])
    }

    /// `executePlanned` with its write transaction; a create's auto-link passes the
    /// expected occurrence the mutual-uniqueness rule demands.
    static func executeRow(
        _ session: BackendSession, id: PlannedTransactionID, body: ExecuteBody,
        expectedOccurrence: String?
    ) throws -> (Bool, PlannedRow?) {
        let replay = try session.transaction { () throws -> (Bool, PlannedRow?) in
            // `lockForExecution`: the write transaction itself is the lock.
            try session.row("SELECT id FROM planned_transactions WHERE id = ?", [idValue(id)])
            let state = try session.row(
                """
                SELECT pt.*, acct.name AS bank_account, \
                       \(recipientNameSQL) AS recipient_name, \(categoryCase) AS category_name, \
                       COALESCE(r.primary_recipient_id, pt.recipient_id) AS "recipient_cluster_id", \
                       (SELECT COUNT(*) FROM planned_transaction_executions AS "e" \
                        WHERE "e"."planned_transaction_id" = "pt"."id") AS "execution_count", \
                       \(LoanTable.column), \
                       (SELECT 1 FROM planned_transaction_executions AS "e" \
                        WHERE "e"."planned_transaction_id" = "pt"."id" \
                          AND "e"."executed_transaction_id" = ?) AS "duplicate::bool" \
                FROM planned_transactions pt \(joins) WHERE pt.id = ?
                """, [.integer(Int64(body.executedTransactionId.rawValue)), idValue(id)])
            guard let state else {
                throw BackendHTTPError.notFound("Planned transaction \(id.rawValue) not found")
            }
            let row = try PlannedRow(state)
            let duplicate = try state.optionalBool("duplicate::bool") ?? false
            let executionCount = Int(try state.int64("execution_count"))
            let loan = try LoanTable(state)
            let tagIds = try session.rows(
                "SELECT tag_id AS id FROM planned_transaction_tags WHERE planned_transaction_id = ?",
                [idValue(id)]
            ).map { try $0.integerId("id") }

            // A completed series still accepts a replay of its final execution.
            if duplicate { return (true, try getById(session, id: id)) }
            if !row.isActive || row.isExecuted {
                throw BackendHTTPError.conflict("Planned transaction is inactive or complete")
            }
            guard
                let transaction = try session.row(
                    """
                    SELECT t.currency, t.amount, t.is_active, t.account_id, t.date AS transaction_date, \
                           COALESCE(r.primary_recipient_id, t.recipient_id) AS "recipient_cluster_id" \
                    FROM transactions t LEFT JOIN recipients r ON r.id = t.recipient_id \
                    WHERE t.id = ?
                    """, [.integer(Int64(body.executedTransactionId.rawValue))])
            else { throw BackendHTTPError.notFound("Transaction not found") }
            guard try transaction.bool("is_active") else {
                throw BackendHTTPError.conflict("Executed transaction must be active")
            }
            guard let plannedCurrency = row.currency, let transactionCurrency = try transaction.optionalText("currency"),
                plannedCurrency.uppercased() == transactionCurrency.uppercased()
            else {
                throw BackendHTTPError.conflict("Planned payment and transaction currencies must match")
            }
            if let expectedOccurrence {
                if try session.row(
                    "SELECT 1 FROM planned_transaction_executions WHERE executed_transaction_id = ? LIMIT 1",
                    [.integer(Int64(body.executedTransactionId.rawValue))]) != nil
                {
                    throw BackendHTTPError.conflict(
                        "Transaction is already linked to a planned payment")
                }
                let cluster = try state.optionalInt64("recipient_cluster_id")
                let txCluster = (try transaction.optionalInt64("recipient_cluster_id"))
                let txTolerated = PlannedMatching.matchesTolerance(
                    PlannedMatchLike(
                        recipientClusterId: cluster.map { .number(Double($0)) },
                        currency: row.currency.map { .string($0) },
                        amount: .string(row.amount),
                        plannedDate: .string(row.plannedDate)),
                    TxMatchLike(
                        recipientClusterId: txCluster.map { .number(Double($0)) },
                        currency: (try transaction.optionalText("currency")).map { .string($0) },
                        amount: (try transaction.optionalText("amount")).map { .string($0) },
                        transactionDate: (try transaction.optionalText("transaction_date")).map { .string($0) }))
                // Both automatic matchers, the manual entry's and the import's, end here.
                let sameAccount = PlannedMatching.accountAllows(
                    planned: row.accountId, transaction: try transaction.optionalInt64("account_id").map {
                        AccountID(rawValue: Int($0))
                    })
                if row.isLoan || row.plannedDate != expectedOccurrence || !txTolerated || !sameAccount {
                    throw BackendHTTPError.conflict(
                        "Planned match changed; review the current occurrence")
                }
            }
            // A loan ends with its table, not with a limit it kept from before it was a loan.
            if loan == nil, row.isRecurring, let max = row.maxOccurrences, executionCount >= max {
                throw BackendHTTPError.conflict("Recurring planned transaction is complete")
            }

            let execDate = body.executionDate ?? session.today()
            var fields: [(String, SQLValue)] = [
                ("last_executed_date", .text(execDate)),
                ("is_executed", .integer(row.isRecurring ? 0 : 1)),
            ]
            // A loan follows its stored installment table: the next due date is the next
            // installment's own date (anchored on the payment day, not on the shortened day of
            // the previous installment), and the plan completes after the last installment
            // (Astra report 4, findings 4 and 6). Swift only. A loan without a stored table
            // keeps the recurrence below.
            if let loan {
                if let next = try loan.next(after: row.plannedDate) {
                    fields[1] = ("is_executed", .integer(0))
                    fields.append(("planned_date", .text(next.due)))
                    // The next installment's whole payment (finding 5).
                    fields.append(("amount", .text(try next.amount())))
                } else {
                    fields[1] = ("is_executed", .integer(1))
                }
            } else if row.isRecurring, let pattern = row.recurrencePattern,
                let day = try? Recurrence.anchorDay(row.plannedDate, stored: row.recurrenceDay),
                let next = try Recurrence.nextOccurrenceYmd(row.plannedDate, pattern, anchorDay: day)
            {
                let reachedMax = row.maxOccurrences.map { executionCount + 1 >= $0 } ?? false
                let pastEnd = row.recurrenceEndDate.map { next > $0 } ?? false
                if reachedMax || pastEnd {
                    fields[1] = ("is_executed", .integer(1))
                } else {
                    fields[1] = ("is_executed", .integer(0))
                    fields.append(("planned_date", .text(next)))
                    // A date February shortened remembers its day, so March returns to the
                    // 31st (ADR-284). Swift only.
                    let kept = Recurrence.parseStep(.string(pattern))?.unit == .month
                        ? try Recurrence.shortenedDay(next, anchorDay: day) : nil
                    fields.append(("recurrence_day", kept.map { .integer(Int64($0)) } ?? .null))
                }
            }

            // `insertExecutionInTransaction`: ON CONFLICT DO NOTHING — a re-run is a replay.
            let inserted = try session.rows(
                """
                INSERT INTO planned_transaction_executions \
                       (planned_transaction_id, executed_transaction_id, execution_date) \
                VALUES (?, ?, ?) \
                ON CONFLICT (planned_transaction_id, executed_transaction_id) DO NOTHING \
                RETURNING id
                """, [idValue(id), .integer(Int64(body.executedTransactionId.rawValue)), .text(execDate)])
            if inserted.isEmpty { return (true, try getById(session, id: id)) }

            var updates = fields.map { $0.0 == "amount" ? "amount = vision_numeric(?, 18, 4)" : "\($0.0) = ?" }  // lint:allow string-literal-compare the column name
            updates.append("updated_at = now()")
            try session.rows(
                "UPDATE planned_transactions SET \(updates.joined(separator: ", ")) WHERE id = ? RETURNING id",
                fields.map(\.1) + [idValue(id)])
            // `inheritTransactionTagsInTransaction`.
            if !tagIds.isEmpty {
                let tagIdsText = WireValue.array(tagIds.map { .int($0) }).jsonText
                try session.rows(
                    """
                    INSERT INTO transaction_tags (transaction_id, tag_id) \
                    SELECT ?, value FROM json_each(?) WHERE true ON CONFLICT DO NOTHING
                    """, [.integer(Int64(body.executedTransactionId.rawValue)), .text(tagIdsText)])
            }
            return (false, try getById(session, id: id))
        }
        return replay
    }

    // MARK: - The create's auto-link (port 11)

    /// `calendarDayOrdinal`: the day on the UTC grid, as `Date.parse` counted it.
    static func dayOrdinal(_ ymd: String?) -> Int? {
        guard let ymd else { return nil }
        let parts = ymd.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
            let day = Int(parts[2]), (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return CalendarDays.carriedDayNumber(year: year, monthIndex: month - 1, day: day)
    }

    /// `isAutoClearEnabled`: on unless the setting turned it off. A failed read throws: the
    /// callers then link nothing, instead of paying a plan of someone who turned this off.
    static func isAutoClearEnabled(_ session: BackendSession) throws -> Bool {
        guard let stored = try session.row("SELECT value FROM user_settings WHERE key = 'app_settings'"),
            let text = try stored.optionalText("value"), case .object(let settings)? = WireValue.parse(text)
        else { return true }
        return settings["autoClearPlannedOnMatch"] != .bool(false)
    }

    /// `autoLinkTransactions` for one freshly-created transaction: the auto-clear setting,
    /// the ±5-day buckets, the mutually-unambiguous pair, `executePlanned` with the expected
    /// occurrence. A failure never fails the create. Returns the linked planned id.
    static func autoLink(
        _ session: BackendSession, transaction: TransactionID, fields: WireObject,
        // lint:allow raw-id the TypeScript helper carries the account row id as a plain number
        txDate: String, accountId: Int
    ) throws -> Int? {
        guard try isAutoClearEnabled(session) else { return nil }

        // The stored row, as `autoLinkTransactions` reads it: the currency the insert
        // defaulted and the amount the ledger rounded, not the request's raw fields.
        guard let recipientRow = try session.row(
            "SELECT recipient_id, amount, currency FROM transactions WHERE id = ?",
            [.integer(Int64(transaction.rawValue))]),
            let recipient = try recipientRow.optionalInt64("recipient_id")
        else { return nil }
        let storedAmount = try recipientRow.optionalText("amount").map(WireValue.string) ?? .null
        let storedCurrency = try recipientRow.optionalText("currency").map(WireValue.string) ?? .null
        let txAccount = AccountID(rawValue: accountId)
        let active = try activeUnexecuted(session).filter {
            PlannedMatching.accountAllows(planned: $0.account, transaction: txAccount)
        }
        guard !active.isEmpty else { return nil }
        let clusterRoot = try session.row(
            """
            SELECT COALESCE(primary_recipient_id, id) AS cluster_root FROM recipients \
            WHERE id = (SELECT value FROM json_each(?))
            """, [.text(WireValue.array([.int(Int(recipient))]).jsonText)])
        guard let cluster = try clusterRoot?.optionalInt64("cluster_root") else { return nil }

        guard let txDay = dayOrdinal(String(txDate.prefix(10))) else { return nil }
        let txCurrency = storedCurrency.wireString.uppercased()
        let txAmount = storedAmount.wireNumber
        let txSign = txAmount.isFinite && txAmount != 0 ? (txAmount < 0 ? -1 : 1) : 0

        // The ±5-day window over the same cluster/currency/sign/day buckets, each candidate
        // kept only within the amount tolerance, as the TypeScript matcher filters before it
        // counts. The batch is this one transaction, so a single match is mutually unambiguous.
        // One pass over the plans, ended by a second match: two are already ambiguous
        // (consolidated-95 #84).
        let keys = Set((-5...5).map { "\(cluster):\(txCurrency):\(txSign):\(txDay + $0)" })
        var matches: [MatchCandidate] = []
        for planned in active where keys.contains(bucketKey(planned))
            && PlannedMatching.matchesTolerance(
                PlannedMatchLike(
                    recipientClusterId: .number(Double(cluster)),
                    currency: planned.currency.map { .string($0) },
                    amount: .string(planned.amount),
                    plannedDate: .string(planned.plannedDate)),
                TxMatchLike(
                    recipientClusterId: .number(Double(cluster)),
                    currency: storedCurrency,
                    amount: storedAmount,
                    transactionDate: .string(String(txDate.prefix(10)))))
        {
            matches.append(planned)
            if matches.count > 1 { break }
        }
        guard matches.count == 1 else { return nil }
        let planned = matches[0]

        // The auto-clear runs `executePlanned` with the expected occurrence; any refusal is
        // caught by the caller and leaves the create successful with nothing linked.
        _ = try executeRow(
            session, id: PlannedTransactionID(rawValue: planned.id),
            body: ExecuteBody(
                executedTransactionId: transaction, executionDate: String(String(txDate.prefix(10)).prefix(10))),
            expectedOccurrence: planned.plannedDate)
        return planned.id
    }

    /// The bucket key of an active planned row.
    static func bucketKey(_ planned: MatchCandidate) -> String {
        let cluster = planned.recipientClusterId.map(String.init) ?? "null"
        let currency = (planned.currency ?? "").uppercased()
        let amount = Double(planned.amount) ?? 0
        let sign = amount.isFinite && amount != 0 ? (amount < 0 ? -1 : 1) : 0
        return "\(cluster):\(currency):\(sign):\(dayOrdinal(planned.plannedDate) ?? 0)"
    }
}

/// `PlannedLike` of `lib/plannedMatching.ts`.
/// A thrown `TypeError` or invariant failure the TypeScript answer masked as a 500.
struct UnhandledJSError: Error, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

struct PlannedMatchLike: Sendable {
    var recipientClusterId: WireValue?
    var currency: WireValue?
    var amount: WireValue?
    var plannedDate: WireValue?

    init(
        recipientClusterId: WireValue?, currency: WireValue?, amount: WireValue?, plannedDate: WireValue?
    ) {
        self.recipientClusterId = recipientClusterId
        self.currency = currency
        self.amount = amount
        self.plannedDate = plannedDate
    }
}

/// `TxLike` of `lib/plannedMatching.ts`.
struct TxMatchLike: Sendable {
    var recipientClusterId: WireValue?
    var currency: WireValue?
    var amount: WireValue?
    var transactionDate: WireValue?

    init(
        recipientClusterId: WireValue?, currency: WireValue?, amount: WireValue?, transactionDate: WireValue?
    ) {
        self.recipientClusterId = recipientClusterId
        self.currency = currency
        self.amount = amount
        self.transactionDate = transactionDate
    }
}

/// `lib/plannedMatching.ts`: the shared tolerance predicate of manual and automatic
/// matching — the same recipient cluster, the same currency and sign, the amount within
/// max(1, 5 %) and the dates within ±5 days.
enum PlannedMatching {
    static let dateWindowDays = 5

    /// A plan assigned to an account is cleared automatically only by that account's
    /// transactions (Astra audit-102 #13); a plan with no account matches any. Swift only.
    static func accountAllows(planned: AccountID?, transaction: AccountID?) -> Bool {
        planned == nil || planned == transaction
    }

    static func matchesTolerance(_ planned: PlannedMatchLike, _ tx: TxMatchLike) -> Bool {
        guard let plannedCluster = planned.recipientClusterId, plannedCluster != .null,
            let txCluster = tx.recipientClusterId, txCluster != .null
        else { return false }
        if plannedCluster.wireNumber != txCluster.wireNumber { return false }
        guard case .string(let plannedCurrency)? = planned.currency, !plannedCurrency.isEmpty,
            case .string(let txCurrency)? = tx.currency, !txCurrency.isEmpty,
            plannedCurrency.uppercased() == txCurrency.uppercased()
        else { return false }
        let plannedAmount = planned.amount?.wireNumber ?? .nan
        let txAmount = tx.amount?.wireNumber ?? .nan
        guard plannedAmount.isFinite, txAmount.isFinite, plannedAmount != 0, txAmount != 0,
            sign(plannedAmount) == sign(txAmount)
        else { return false }
        let tolerance = Swift.max(1, abs(plannedAmount) * 0.05)
        if abs(abs(txAmount) - abs(plannedAmount)) > tolerance { return false }
        guard let pDate = normalizeDateLikeToYmd(planned.plannedDate),
            let tDate = normalizeDateLikeToYmd(tx.transactionDate),
            let difference = try? CalendarDays.difference(from: pDate, to: tDate)
        else { return false }
        return abs(difference) <= PlannedMatching.dateWindowDays
    }

    /// `normalizeDateLikeToYmd` of `lib/dateFormat.ts` for the shapes a stored DATE column
    /// and a corpus JSON value hold: nil, a string with a real calendar-day `YYYY-MM-DD`
    /// prefix, or a string whose trimmed form names a bare number. The loose local-`Date`
    /// parse of other strings is not ported: a DATE column never holds one.
    static func normalizeDateLikeToYmd(_ value: WireValue?) -> String? {
        guard let value, value != .null else { return nil }
        guard case .string(let text) = value else { return nil }
        let trimmed = TextWhitespace.trim(text)
        if trimmed.isEmpty || isBareNumber(trimmed) { return nil }
        let prefix = String(decoding: Array(trimmed.utf16.prefix(10)), as: UTF16.self)
        if TransactionsArea.isYmdShape(prefix), (try? CalendarDays.epochDay(prefix)) != nil {
            return prefix
        }
        return nil
    }

    /// `/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/`.
    static func isBareNumber(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        func digit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
        var index = 0
        if index < bytes.count, bytes[index] == 43 || bytes[index] == 45 { index += 1 }
        var digits = 0
        while index < bytes.count, digit(bytes[index]) {
            index += 1
            digits += 1
        }
        if index < bytes.count, bytes[index] == 46 {
            index += 1
            while index < bytes.count, digit(bytes[index]) {
                index += 1
                digits += 1
            }
        }
        return digits > 0 && index == bytes.count
    }

    /// `Math.sign`: -1, 0, 1, or NaN for NaN.
    static func sign(_ value: Double) -> Double {
        guard !value.isNaN else { return .nan }
        if value > 0 { return 1 }
        if value < 0 { return -1 }
        return 0
    }
}

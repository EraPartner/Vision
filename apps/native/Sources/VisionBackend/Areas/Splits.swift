import Foundation
import VisionNativeCore

/// `routes/splits.ts` over `splitService.ts` and `splitRepository.ts`: transaction
/// splitting and debt tracking. The validation math is `lib/calculations/splits.ts`
/// (`validateSplitAllocation` at the NUMERIC(18,4) storage precision, the bulk
/// presets, the owed-summary projection), and the owed views collapse alias
/// recipients into their primary through `recipient_group`.
enum SplitsArea {
    static let maxBulkIds = 500
    static let bulkModes = ["equal", "full"]

    // MARK: - Rows

    /// The `transaction_splits` columns of the `ts` alias, in the table's order.
    static let splitColumns =
        "ts.id, ts.transaction_id, ts.recipient_id, ts.amount, ts.note, ts.is_settled, ts.created_at, ts.updated_at"

    /// A `transaction_splits` row shaped as `formatSplit` wires it.
    static func split(_ row: SQLRow) throws -> OpenAPI.Split {
        OpenAPI.Split(
            id: SplitID(rawValue: try row.integerId("id")),
            transactionId: TransactionID(rawValue: try row.integerId("transaction_id")),
            recipientId: RecipientID(rawValue: try row.integerId("recipient_id")),
            recipientName: try row.optionalText("recipient_name").flatMap { $0.isEmpty ? nil : $0 },
            amount: try amount(row, "amount"), amountPaid: try amount(row, "amount_paid"),
            note: try row.optionalText("note"), isSettled: try row.bool("is_settled"),
            createdAt: try row.instant("created_at"), updatedAt: try row.instant("updated_at"))
    }

    private static func amount(_ row: SQLRow, _ column: String) throws -> Decimal {
        try ScreenValue.decimal(try PrecisionDecimal.from(try row.text(column)))
    }

    /// A `split_payments` row shaped as `formatPayment` wires it.
    static func payment(_ row: SQLRow) throws -> OpenAPI.SplitPayment {
        OpenAPI.SplitPayment(
            id: SplitPaymentID(rawValue: try row.integerId("id")), splitId: SplitID(rawValue: try row.integerId("split_id")),
            amount: try amount(row, "amount"), note: try row.optionalText("note"),
            paidAt: try ScreenValue.day(try row.text("paid_at")), createdAt: try row.instant("created_at"))
    }

    /// The answer of a write the screens read back in full.
    struct SplitItems: Codable, Equatable {
        let items: [OpenAPI.Split]
        let total: Int
    }

    struct SettledCount: Codable, Equatable {
        let count: Int

        private enum CodingKeys: String, CodingKey { case count = "settled_count" }
    }

    // MARK: - Validation helpers

    /// zod's "expected a value of type" message for an unparseable body.
    static func expectedObject(_ body: WireValue?) -> String {
        "Invalid input: expected object, received \(body?.validationTypeName ?? "undefined")"
    }

    /// A value is falsy the way the loose schemas read it: null, absent, false, 0 or "".
    static func isFalsy(_ value: WireValue?) -> Bool {
        guard let value else { return true }
        switch value {
        case .null: return true
        case .bool(let flag): return !flag
        case .number(let number): return number == 0 || !number.isFinite
        case .string(let text): return text.isEmpty
        case .array, .object: return false
        }
    }

    /// `note || null`: an empty or absent note reads as null.
    static func rawNote(_ value: WireValue?) -> String? {
        guard let value, value != .null, let text = value.stringValue, !text.isEmpty else { return nil }
        return text
    }

    /// `entityIdParamsSchema`'s 400: the path id, a strict positive integer.
    static func pathId(_ request: InProcessRequest, _ name: String = "id") throws -> Int {
        guard let raw = request.pathParameters[name], let id = TransactionsArea.validId(.string(raw)) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        return id
    }

    static func page(_ request: InProcessRequest) -> PageParams? {
        PageParams.optional(
            limit: request.query("limit"), offset: request.query("offset"), maxLimit: 1000)
    }

    /// `?currency=` for the converted owed figures; EUR when absent.
    static func owedCurrency(_ request: InProcessRequest) throws -> String {
        guard let raw = request.query("currency"), !raw.isEmpty else { return "EUR" }
        let code = TextWhitespace.trim(raw.uppercased())
        guard AccountsArea.isCurrencyCode(code) else {
            throw BackendHTTPError.validation("currency must be a 3-letter ISO code")
        }
        return code
    }

    // MARK: - Shared SQL

    /// `recipientGroupCte`: the recipient, its aliases, its primary and the primary's
    /// aliases — one group collapsed per ADR-014.
    static func recipientGroup() -> String {
        """
        WITH recipient_group AS (
          SELECT id FROM recipients
          WHERE id = ?1
             OR primary_recipient_id = ?1
             OR id = (SELECT primary_recipient_id FROM recipients WHERE id = ?1 AND primary_recipient_id IS NOT NULL)
             OR primary_recipient_id = (SELECT primary_recipient_id FROM recipients WHERE id = ?1 AND primary_recipient_id IS NOT NULL)
        )
        """
    }

    /// `paidSql`: the split's summed payments, a decimal string scalar over the `ts` alias.
    static let paid =
        "(SELECT dec_sum(sp_paid.amount) FROM split_payments sp_paid WHERE sp_paid.split_id = ts.id)"

    /// `lockAndGetTotals`: the transaction's absolute amount and its current split sum.
    static func splitTotals(
        _ session: BackendSession, _ transaction: TransactionID
    ) throws -> (total: PrecisionDecimal, splits: PrecisionDecimal)? {
        guard
            try session.row("SELECT id FROM transactions WHERE id = ?", [.integer(Int64(transaction.rawValue))]) != nil
        else { return nil }
        guard
            let row = try session.row(
                """
                SELECT dec_abs(t.amount) AS transaction_total,
                       COALESCE(dec_sum(ts.amount), '0') AS current_split_total
                  FROM transactions t
                LEFT JOIN transaction_splits ts ON ts.transaction_id = t.id
                 WHERE t.id = ?
                 GROUP BY t.id, t.amount
                """,
                [.integer(Int64(transaction.rawValue))])
        else { throw SQLRowDecodingError(column: "transactions", problem: "split totals returned no row") }
        return (
            try PrecisionDecimal.from(try row.text("transaction_total")),
            try PrecisionDecimal.from(try row.text("current_split_total"))
        )
    }

    /// A split or payment amount in its stored form: `vision_numeric(?, 18, 4)` rounds half away
    /// from zero, so the checks compare what the INSERT will write (Astra report 4, findings 9
    /// and 10). Swift only: the TypeScript checks a half-even rounding.
    static func storedAmount(_ value: Double) throws -> PrecisionDecimal {
        try PrecisionDecimal.from(SQLArguments.wireText(value)).toDecimalPlaces(4, .halfUp)
    }

    /// `validateSplitAllocation` at the NUMERIC(18,4) storage precision.
    static func validateAllocation(new: PrecisionDecimal, transactionTotal: PrecisionDecimal, currentSplitTotal: PrecisionDecimal) throws {
        guard new.gt(.zero) else { throw BackendHTTPError.validation("Split amount must be a positive number") }
        let projected = currentSplitTotal.plus(new).toDecimalPlaces(4)
        if projected.gt(transactionTotal.toDecimalPlaces(4)) {
            throw BackendHTTPError.validation("Split amount exceeds transaction total")
        }
    }

    /// The split's writer: INSERT, then the re-read with `amount_paid` of `'0'` and the
    /// recipient's name — the same re-select idiom `insertSplitInTransaction` uses.
    static func insertSplit(
        _ session: BackendSession, transaction: TransactionID, recipient: RecipientID, amount: Double, note: String?
    ) throws -> OpenAPI.Split {
        guard
            let key = try session.row(
                """
                INSERT INTO transaction_splits (transaction_id, recipient_id, amount, note)
                VALUES (?, ?, vision_numeric(?, 18, 4), ?) RETURNING id
                """,
                [
                    .integer(Int64(transaction.rawValue)), .integer(Int64(recipient.rawValue)),
                    .text(SQLArguments.wireText(amount)), note.map { SQLValue.text($0) } ?? .null,
                ])
        else { throw SQLRowDecodingError(column: "transaction_splits", problem: "split INSERT returned no row") }
        guard
            let row = try session.row(
                """
                SELECT \(splitColumns), '0' AS amount_paid, r.name AS recipient_name
                  FROM transaction_splits ts
                LEFT JOIN recipients r ON ts.recipient_id = r.id
                 WHERE ts.id = ?
                """,
                [.integer(Int64(try key.integerId("id")))])
        else { throw SQLRowDecodingError(column: "transaction_splits", problem: "inserted split not found") }
        return try split(row)
    }

    // MARK: - The owed reads

    /// One owed-summary aggregate row, as `getOwedSummaryRows` emits it.
    struct OwedRow {
        let recipientId: RecipientID
        let name: String
        let currency: String
        let totalOwed: PrecisionDecimal
        let totalPaid: PrecisionDecimal
        let splitCount: Int
    }

    /// `getOwedSummary`: per-recipient sums in the target currency; currencies without
    /// a rate are counted per recipient, never added 1:1.
    static func owedSummary(_ session: BackendSession, target: String) throws -> (items: [OpenAPI.SplitOwed], summary: OpenAPI.OwedTotals) {
        let rows = try session.rows(
            """
            SELECT COALESCE(r.primary_recipient_id, r.id) AS recipient_id,
                   COALESCE(pr.name, r.name) AS recipient_name,
                   t.currency,
                   dec_sum(a.original_amount) AS total_owed,
                   dec_sum(a.paid_amount) AS total_paid,
                   CAST(COUNT(a.split_id) AS TEXT) AS split_count
              FROM agg_split_outstanding a
              JOIN recipients r ON r.id = a.recipient_id
            LEFT JOIN recipients pr ON pr.id = r.primary_recipient_id
              JOIN transaction_splits ts ON ts.id = a.split_id
              JOIN transactions t ON t.id = ts.transaction_id
             WHERE ts.is_settled = 0
             GROUP BY COALESCE(r.primary_recipient_id, r.id), COALESCE(pr.name, r.name), t.currency
            """
        ).map { row throws -> OwedRow in
            OwedRow(
                recipientId: RecipientID(rawValue: try row.integerId("recipient_id")),
                name: try row.text("recipient_name"),
                currency: AccountsArea.storedCurrencyCode(try row.optionalText("currency")),
                totalOwed: try PrecisionDecimal.from(try row.text("total_owed")),
                totalPaid: try PrecisionDecimal.from(try row.text("total_paid")),
                splitCount: Int(try row.text("split_count")) ?? 0)
        }
        let rates = try AccountsArea.latestRatesToEur(session)
        struct Entry {
            var name = ""
            var owed: [PrecisionDecimal] = []
            var paid: [PrecisionDecimal] = []
            var splitCount = 0
            var unconvertedCount = 0
            var unconvertedCurrencies: Set<String> = []
        }
        var recipients: [Entry] = []
        var order: [RecipientID] = []
        var position: [RecipientID: Int] = [:]
        for row in rows {
            if position[row.recipientId] == nil {
                position[row.recipientId] = recipients.count
                order.append(row.recipientId)
                recipients.append(Entry(name: row.name))
            }
            let index = position[row.recipientId] ?? 0
            recipients[index].splitCount += row.splitCount
            let convertedOwed = try AccountsArea.convert(row.totalOwed, from: row.currency, to: target, rates: rates)
            let convertedPaid = try AccountsArea.convert(row.totalPaid, from: row.currency, to: target, rates: rates)
            if let convertedOwed, let convertedPaid {
                recipients[index].owed.append(convertedOwed)
                recipients[index].paid.append(convertedPaid)
            } else if row.totalOwed.gt(row.totalPaid) {
                recipients[index].unconvertedCount += row.splitCount
                recipients[index].unconvertedCurrencies.insert(row.currency)
            }
        }
        // `computeOwedSummary`: cents-rounded figures, zero-remaining groups dropped,
        // remaining descending (JS sort is stable — the SQL order breaks ties).
        var projected: [(recipientId: RecipientID, owed: Double, paid: Double, remaining: Double)] = []
        for (offset, id) in order.enumerated() {
            let entry = recipients[offset]
            let exactOwed = entry.owed.reduce(PrecisionDecimal.zero) { $0.plus($1) }
            let exactPaid = entry.paid.reduce(PrecisionDecimal.zero) { $0.plus($1) }
            let totalOwed = DecimalMoney.roundToCents(exactOwed).toNumber
            let totalPaid = DecimalMoney.roundToCents(exactPaid).toNumber
            // Subtract the exact sums, then round once, as the recipient detail does: rounding
            // each side first could hide a recipient who still owes a cent (Astra report 4,
            // finding 11, Tor's choice). Swift only.
            let remaining = DecimalMoney.roundToCents(PrecisionDecimal.max(.zero, exactOwed.minus(exactPaid))).toNumber
            guard remaining > 0 else { continue }
            projected.append((id, totalOwed, totalPaid, remaining))
        }
        // A recipient whose only open splits lack a rate still owes money: keep the row
        // (with zero converted figures) after the convertible ones.
        let converted = Set(projected.map(\.recipientId))
        for (offset, id) in order.enumerated() where !converted.contains(id) {
            guard recipients[offset].unconvertedCount > 0 else { continue }
            projected.append((id, 0, 0, 0))
        }
        let sorted = projected.enumerated().sorted {
            $0.element.remaining == $1.element.remaining
                ? $0.offset < $1.offset : $0.element.remaining > $1.element.remaining
        }
        var allUnconvertedCount = 0
        var allUnconvertedCurrencies: Set<String> = []
        for entry in recipients {
            allUnconvertedCount += entry.unconvertedCount
            allUnconvertedCurrencies.formUnion(entry.unconvertedCurrencies)
        }
        let items = try sorted.map { pair in
            let entry = recipients[position[pair.element.recipientId] ?? 0]
            return OpenAPI.SplitOwed(
                recipientId: pair.element.recipientId, recipientName: entry.name,
                totalOwed: try ScreenValue.decimal(pair.element.owed), totalPaid: try ScreenValue.decimal(pair.element.paid),
                remaining: try ScreenValue.decimal(pair.element.remaining), splitCount: entry.splitCount,
                unconvertedCount: entry.unconvertedCount,
                unconvertedCurrencies: try entry.unconvertedCurrencies.sorted().map { try ScreenValue.currency($0) })
        }
        let remaining = DecimalMoney.roundToCents(
            try sorted.map { try PrecisionDecimal.from(SQLArguments.wireText($0.element.remaining)) }
                .reduce(PrecisionDecimal.zero) { $0.plus($1) })
        let summary = OpenAPI.OwedTotals(
            currency: try ScreenValue.currency(target), remaining: try ScreenValue.decimal(remaining),
            unconvertedCount: allUnconvertedCount,
            unconvertedCurrencies: try allUnconvertedCurrencies.sorted().map { try ScreenValue.currency($0) })
        return (items, summary)
    }

    /// `getOwedRecipientSummary`: the group's outstanding per currency, converted.
    static func owedRecipientSummary(_ session: BackendSession, recipient: RecipientID, target: String) throws
        -> OpenAPI.OwedTotals
    {
        let rows = try session.rows(
            """
            \(recipientGroup())
            SELECT t.currency,
                   dec_sum(dec_greatest(dec_sub(ts.amount, COALESCE(\(paid), '0')), '0')) AS remaining,
                   COUNT(ts.id) AS split_count
              FROM transaction_splits ts
              JOIN transactions t ON ts.transaction_id = t.id
             WHERE ts.recipient_id IN (SELECT id FROM recipient_group) AND ts.is_settled = 0
             GROUP BY t.currency
            """,
            [.integer(Int64(recipient.rawValue))])
        let rates = try AccountsArea.latestRatesToEur(session)
        var amounts: [PrecisionDecimal] = []
        var unconvertedCount = 0
        var unconvertedCurrencies: Set<String> = []
        for row in rows {
            let from = AccountsArea.storedCurrencyCode(try row.optionalText("currency"))
            let remaining = try PrecisionDecimal.from(try row.text("remaining"))
            let count = Int(try row.int64("split_count"))
            if let converted = try AccountsArea.convert(remaining, from: from, to: target, rates: rates) {
                amounts.append(converted)
            } else if !remaining.isZero {
                unconvertedCount += count
                unconvertedCurrencies.insert(from)
            }
        }
        let remaining = DecimalMoney.roundToCents(amounts.reduce(PrecisionDecimal.zero) { $0.plus($1) })
        return OpenAPI.OwedTotals(
            currency: try ScreenValue.currency(target), remaining: try ScreenValue.decimal(remaining),
            unconvertedCount: unconvertedCount,
            unconvertedCurrencies: try unconvertedCurrencies.sorted().map { try ScreenValue.currency($0) })
    }

    /// `getOwedByRecipient`: the group's unsettled splits, newest transaction first.
    static func owedByRecipient(
        _ session: BackendSession, recipient: RecipientID, page: PageParams?
    ) throws -> [OpenAPI.SplitOwedDetail] {
        var pageClause = ""
        var arguments: [SQLValue] = [.integer(Int64(recipient.rawValue))]
        if let page {
            pageClause = " LIMIT ?2 OFFSET ?3"
            arguments += [page.limit.sqlValue, page.offset.sqlValue]
        }
        let rows = try session.rows(
            """
            \(recipientGroup())
            SELECT \(splitColumns),
                   NULL AS recipient_name,
                   t.date AS transaction_date, t.memo AS transaction_memo,
                   t.amount AS transaction_amount, t.currency AS transaction_currency,
                   acct.name AS bank_account,
                   COALESCE(pr.name, r.name) AS transaction_recipient_name,
                   COALESCE(\(paid), '0') AS amount_paid
              FROM transaction_splits ts
              JOIN transactions t ON ts.transaction_id = t.id
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            LEFT JOIN accounts acct ON t.account_id = acct.id
             WHERE ts.recipient_id IN (SELECT id FROM recipient_group) AND ts.is_settled = 0
             ORDER BY t.date DESC\(pageClause)
            """,
            arguments)
        return try rows.map { row in
            let split = try split(row)
            let owed = try PrecisionDecimal.from(try row.text("amount"))
            let paidAmount = try PrecisionDecimal.from(try row.text("amount_paid"))
            let remaining = owed.minus(paidAmount)
            return OpenAPI.SplitOwedDetail(
                id: split.id, transactionId: split.transactionId, recipientId: split.recipientId,
                recipientName: split.recipientName, amount: split.amount, amountPaid: split.amountPaid, note: split.note,
                isSettled: split.isSettled, createdAt: split.createdAt, updatedAt: split.updatedAt,
                transactionDate: try ScreenValue.day(try row.text("transaction_date")),
                transactionMemo: try row.optionalText("transaction_memo"),
                transactionAmount: try amount(row, "transaction_amount"),
                transactionCurrency: try ScreenValue.currency(try row.text("transaction_currency")),
                bankAccount: try row.optionalText("bank_account"),
                transactionRecipientName: try row.optionalText("transaction_recipient_name"),
                remaining: try ScreenValue.decimal(
                    DecimalMoney.roundToCents(remaining.lt(.zero) ? PrecisionDecimal.zero : remaining)))
        }
    }

    static func countOwed(_ session: BackendSession, recipient: RecipientID) throws -> Int {
        let row = try session.row(
            """
            \(recipientGroup())
            SELECT COUNT(*) AS n FROM transaction_splits ts
             WHERE ts.recipient_id IN (SELECT id FROM recipient_group) AND ts.is_settled = 0
            """,
            [.integer(Int64(recipient.rawValue))])
        return (try row.map { try Int($0.int64("n")) }) ?? 0
    }

    // MARK: - Read handlers

    static func owedSummaryResult(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<OpenAPIOperations.GetSplitsOwed.Response>
    {
        try owedSummaryResult(session, target: try owedCurrency(request), page: page(request))
    }

    /// The typed core (ADR-276); the request parse stays for the parity envelope.
    static func owedSummaryResult(_ session: BackendSession, target: String, page: PageParams?) throws
        -> Answer<OpenAPIOperations.GetSplitsOwed.Response>
    {
        let (all, summary) = try owedSummary(session, target: target)
        let items = page.map { page in
            let first = min(page.offset.intValue, all.count)
            let last = first + min(page.limit.intValue, all.count - first)
            return Array(all[first..<last])
        } ?? all
        return Answer(
            .init(
                total: all.count, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(), items: items,
                summary: summary),
            omitting: ["limit", "offset"])
    }

    static func owedByRecipientResult(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<OpenAPIOperations.GetSplitOwedByRecipient.Response>
    {
        try owedByRecipientResult(
            session, recipient: RecipientID(rawValue: try pathId(request)),
            target: try owedCurrency(request), page: page(request))
    }

    /// The typed core (ADR-276); the request parse stays for the parity envelope.
    static func owedByRecipientResult(
        _ session: BackendSession, recipient: RecipientID, target: String, page: PageParams?
    ) throws -> Answer<OpenAPIOperations.GetSplitOwedByRecipient.Response> {
        let splits = try owedByRecipient(session, recipient: recipient, page: page)
        let total = (try page.map { _ in try countOwed(session, recipient: recipient) }) ?? splits.count
        return Answer(
            .init(
                total: total, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(), items: splits,
                summary: try owedRecipientSummary(session, recipient: recipient, target: target)),
            omitting: ["limit", "offset"])
    }

    static func splitsByTransaction(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<OpenAPI.SplitList>
    {
        try splitsByTransaction(session, transaction: TransactionID(rawValue: try pathId(request)), page: page(request))
    }

    /// The typed core (ADR-276); the request parse stays for the parity envelope.
    static func splitsByTransaction(
        _ session: BackendSession, transaction: TransactionID, page: PageParams?
    ) throws -> Answer<OpenAPI.SplitList> {
        var pageClause = ""
        var arguments: [SQLValue] = [.integer(Int64(transaction.rawValue))]
        if let page {
            pageClause = " LIMIT ?2 OFFSET ?3"
            arguments += [page.limit.sqlValue, page.offset.sqlValue]
        }
        let rows = try session.rows(
            """
            SELECT \(splitColumns), r.name AS recipient_name,
                   COALESCE(dec_sum(sp.amount), '0') AS amount_paid
              FROM transaction_splits ts
            LEFT JOIN recipients r ON r.id = ts.recipient_id
            LEFT JOIN split_payments sp ON sp.split_id = ts.id
             WHERE ts.transaction_id = ?
             GROUP BY ts.id, r.name
             ORDER BY ts.created_at\(pageClause)
            """,
            arguments)
        let items = try rows.map(split)
        let total = try page.map { _ -> Int in
            guard
                let count = try session.row(
                    "SELECT CAST(COUNT(*) AS TEXT) AS n FROM transaction_splits WHERE transaction_id = ?",
                    [.integer(Int64(transaction.rawValue))])
            else { return 0 }
            return Int(try count.text("n")) ?? 0
        } ?? items.count
        return Answer(
            .init(
                total: total, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(), items: items),
            omitting: ["limit", "offset"])
    }

    static func payments(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<OpenAPIOperations.GetSplitPayments.Response>
    {
        try payments(session, split: SplitID(rawValue: try pathId(request)), page: page(request))
    }

    static func payments(_ session: BackendSession, split: SplitID, page: PageParams?) throws
        -> Answer<OpenAPIOperations.GetSplitPayments.Response>
    {
        var pageClause = ""
        var arguments: [SQLValue] = [.integer(Int64(split.rawValue))]
        if let page {
            pageClause = " LIMIT ?2 OFFSET ?3"
            arguments += [page.limit.sqlValue, page.offset.sqlValue]
        }
        let rows = try session.rows(
            """
            SELECT id, split_id, amount, paid_at, note, created_at
              FROM split_payments
             WHERE split_id = ?
             ORDER BY paid_at DESC\(pageClause)
            """,
            arguments)
        let items = try rows.map(payment)
        let total = try page.map { _ -> Int in
            guard
                let count = try session.row(
                    "SELECT CAST(COUNT(*) AS TEXT) AS n FROM split_payments WHERE split_id = ?",
                    [.integer(Int64(split.rawValue))])
            else { return 0 }
            return Int(try count.text("n")) ?? 0
        } ?? items.count
        return Answer(
            .init(
                total: total, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(), items: items),
            omitting: ["limit", "offset"])
    }

    /// `getOwedExportRowsByRecipient` + the route's CSV grid: only `amount` is recomputed
    /// (the split remaining), everything else is the stored column's text.
    static func owedExport(_ session: BackendSession, request: InProcessRequest) throws -> HandlerResult {
        try owedExport(session, recipient: RecipientID(rawValue: try pathId(request)))
    }

    /// The typed core (ADR-276); the request parse stays for the parity envelope.
    static func owedExport(_ session: BackendSession, recipient: RecipientID) throws -> HandlerResult {
        let rows = try session.rows(
            """
            \(recipientGroup())
            SELECT t.date, acct.name AS bank_account,
                   COALESCE(pr.name, tr.name) AS recipient_name,
                   t.memo, dec_sub(ts.amount, COALESCE(\(paid), '0')) AS amount,
                   t.currency, t.balance,
                   CASE
                     WHEN c.id IS NOT NULL THEN c.path_name
                     WHEN rc.id IS NOT NULL THEN rc.path_name
                     WHEN pc.id IS NOT NULL THEN pc.path_name
                     ELSE ''
                   END AS category_name,
                   t.comment
              FROM transaction_splits ts
              JOIN transactions t ON ts.transaction_id = t.id
            LEFT JOIN accounts acct ON t.account_id = acct.id
            LEFT JOIN recipients tr ON t.recipient_id = tr.id
            LEFT JOIN recipients pr ON tr.primary_recipient_id = pr.id
            LEFT JOIN categories c ON t.category_id = c.id
            LEFT JOIN categories rc ON tr.default_category_id = rc.id AND t.category_is_none = 0
            LEFT JOIN categories pc ON pr.default_category_id = pc.id AND t.category_is_none = 0
             WHERE ts.recipient_id IN (SELECT id FROM recipient_group)
               AND ts.is_settled = 0
               AND dec_sign(dec_sub(ts.amount, COALESCE(\(paid), '0'))) > 0
             ORDER BY t.date ASC
            """,
            [.integer(Int64(recipient.rawValue))])
        guard !rows.isEmpty else {
            throw BackendHTTPError.notFound("No unsettled owed transactions found for recipient")
        }
        let header = "Date,Bank Account,Recipient,Memo,Amount,Currency,Balance,Category,Comment"
        let lines = try rows.map { row -> String in
            [
                TransactionExportArea.escape(try row.optionalText("date")),
                TransactionExportArea.escape(try row.optionalText("bank_account")),
                TransactionExportArea.escape(try row.optionalText("recipient_name")),
                TransactionExportArea.escape(try row.optionalText("memo")),
                TransactionExportArea.escape(
                    SQLArguments.wireText(
                        try PrecisionDecimal.from(try row.text("amount")).toNumber)),
                TransactionExportArea.escape(try row.optionalText("currency")),
                TransactionExportArea.escape(try row.optionalText("balance")),
                TransactionExportArea.escape(try row.optionalText("category_name")),
                TransactionExportArea.escape(try row.optionalText("comment")),
            ].joined(separator: ",")
        }
        let csv = ([header] + lines).joined(separator: "\n")
        let stamp = try SQLTimestamps.formatInstant(session.currentInstant())
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        let filename = "owed_transactions_recipient_\(recipient.rawValue)_\(String(stamp.prefix(19))).csv"
        return HandlerResult.fileAnswer(
            Data(csv.utf8),
            headers: [
                "Content-Type": "text/csv", "Content-Disposition": "attachment; filename=\(filename)",
            ])
    }

    // MARK: - Writes

    /// `createSplitSchema`: presence, id and amount checks, loose over the raw body.
    static func createSplitFields(
        _ body: WireValue?
    ) throws -> (transaction: TransactionID, recipient: RecipientID, amount: Double, note: String?) {
        guard let object = body?.objectValue else {
            throw BackendHTTPError.validation(expectedObject(body))
        }
        let rawTransaction = object["transaction_id"]
        let rawRecipient = object["recipient_id"]
        let rawAmount = object["amount"]
        // `!data.transaction_id || !data.recipient_id || data.amount == null` — the falsy
        // 0 hits the missing-fields message before validateId runs.
        if isFalsy(rawTransaction) || isFalsy(rawRecipient) || rawAmount == nil || rawAmount == .null {
            throw BackendHTTPError.validation(
                "Missing required fields: transaction_id, recipient_id, amount")
        }
        guard let transaction = TransactionsArea.validId(rawTransaction) else {
            throw BackendHTTPError.validation("transaction_id must be a positive integer")
        }
        guard let recipient = TransactionsArea.validId(rawRecipient) else {
            throw BackendHTTPError.validation("recipient_id must be a positive integer")
        }
        let number = rawAmount?.wireNumber ?? .nan
        guard number.isFinite else {
            throw BackendHTTPError.validation("amount must be a finite number")
        }
        return (
            TransactionID(rawValue: transaction), RecipientID(rawValue: recipient), number,
            rawNote(object["note"])
        )
    }

    static func createSplit(_ session: BackendSession, body: WireValue?) throws -> Answer<OpenAPI.Split> {
        let split = try session.transaction { () throws -> OpenAPI.Split in
            let input = try createSplitFields(body)
            guard let totals = try splitTotals(session, input.transaction) else {
                throw BackendHTTPError.notFound("Transaction not found")
            }
            try validateAllocation(
                new: try storedAmount(input.amount),
                transactionTotal: totals.total, currentSplitTotal: totals.splits)
            return try insertSplit(
                session, transaction: input.transaction, recipient: input.recipient,
                amount: input.amount, note: input.note)
        }
        return Answer(status: 201, split)
    }

    /// A candidate split row, prepared for the batch writer.
    struct PreparedSplit {
        let recipient: RecipientID
        let amount: Double
        let note: String?
    }

    /// `batchSplitsSchema`: every row parses or the request refuses before writing, and
    /// the 400 names every offending row.
    static func batchFields(_ body: WireValue?) throws -> (transaction: TransactionID, splits: [PreparedSplit]) {
        guard let object = body?.objectValue else {
            throw BackendHTTPError.validation(expectedObject(body))
        }
        let rawTransaction = object["transaction_id"]
        guard !isFalsy(rawTransaction), case .array(let rawSplits)? = object["splits"], !rawSplits.isEmpty
        else {
            throw BackendHTTPError.validation("Missing required fields: transaction_id, splits[]")
        }
        guard let transaction = TransactionsArea.validId(rawTransaction) else {
            throw BackendHTTPError.validation("transaction_id must be a positive integer")
        }
        var prepared: [PreparedSplit] = []
        var rejected: [String] = []
        for (index, raw) in rawSplits.enumerated() {
            guard let row = raw.objectValue else {
                rejected.append("splits[\(index)] (\(expectedObject(raw)))")
                continue
            }
            var issues: [String] = []
            let recipient = TransactionsArea.validId(row["recipient_id"])
            if recipient == nil { issues.append("recipient_id: recipient_id must be a positive integer") }
            let amount = row["amount"]?.wireNumber ?? .nan
            if row["amount"] == nil || row["amount"] == .null || !amount.isFinite {
                issues.append("amount: amount must be a finite number")
            }
            guard issues.isEmpty, let recipient else {
                rejected.append("splits[\(index)] (\(issues.joined(separator: ", ")))")
                continue
            }
            prepared.append(
                PreparedSplit(
                    recipient: RecipientID(rawValue: recipient), amount: amount, note: rawNote(row["note"])))
        }
        if !rejected.isEmpty {
            throw BackendHTTPError.validation(
                "Invalid splits, no splits were created: \(rejected.joined(separator: "; "))")
        }
        return (TransactionID(rawValue: transaction), prepared)
    }

    static func createBatch(_ session: BackendSession, body: WireValue?) throws -> Answer<SplitItems> {
        let (transaction, prepared) = try batchFields(body)
        return try createBatch(session, transaction: transaction, splits: prepared)
    }

    /// The typed core (ADR-276); the wire schema's checks stay on the parity envelope.
    static func createBatch(
        _ session: BackendSession, transaction: TransactionID, splits: [PreparedSplit]
    ) throws -> Answer<SplitItems> {
        let items = try session.transaction { () throws -> [OpenAPI.Split] in
            guard let totals = try splitTotals(session, transaction) else {
                throw BackendHTTPError.notFound("Transaction not found")
            }
            for split in splits {
                guard split.amount > 0, try storedAmount(split.amount).gt(.zero) else {
                    throw BackendHTTPError.validation("Split amount must be a positive number")
                }
            }
            let sum = try splits.reduce(PrecisionDecimal.zero) {
                $0.plus(try storedAmount($1.amount))
            }
            try validateAllocation(new: sum, transactionTotal: totals.total, currentSplitTotal: totals.splits)
            var marks: [String] = []
            var arguments: [SQLValue] = []
            for split in splits {
                marks.append("(?, ?, vision_numeric(?, 18, 4), ?)")
                arguments += [
                    .integer(Int64(transaction.rawValue)), .integer(Int64(split.recipient.rawValue)),
                    .text(SQLArguments.wireText(split.amount)),
                    split.note.map { SQLValue.text($0) } ?? .null,
                ]
            }
            let keys = try session.rows(
                """
                INSERT INTO transaction_splits (transaction_id, recipient_id, amount, note)
                VALUES \(marks.joined(separator: ", ")) RETURNING id
                """,
                arguments)
            let ids = WireValue.array(try keys.map { .int(try $0.integerId("id")) }).jsonText
            let rows = try session.rows(
                """
                SELECT \(splitColumns), '0' AS amount_paid, r.name AS recipient_name
                  FROM transaction_splits ts
                LEFT JOIN recipients r ON ts.recipient_id = r.id
                 WHERE ts.id IN (SELECT value FROM json_each(?))
                 ORDER BY ts.id
                """,
                [.text(ids)])
            return try rows.map(split)
        }
        return Answer(status: 201, SplitItems(items: items, total: items.count))
    }

    /// `bulkSplitSchema`: ids all-or-nothing (each entry named), the mode a fixed
    /// preset, the note at most 500 characters.
    static func bulkFields(_ body: WireValue?) throws -> (
        transactions: [TransactionID], recipient: RecipientID, mode: String, note: String?
    ) {
        guard let object = body?.objectValue else {
            throw BackendHTTPError.validation(expectedObject(body))
        }
        var issues: [String] = []
        var transactions: [TransactionID] = []
        if case .array(let ids)? = object["transaction_ids"], !ids.isEmpty, ids.count <= maxBulkIds {
            var rejected: [String] = []
            for (index, raw) in ids.enumerated() {
                if let id = TransactionsArea.validId(raw) {
                    transactions.append(TransactionID(rawValue: id))
                } else {
                    rejected.append("transaction_ids[\(index)] must be a positive integer")
                }
            }
            if !rejected.isEmpty { issues.append("transaction_ids: \(rejected.joined(separator: ", "))") }
        } else {
            issues.append("transaction_ids: transaction_ids must be a non-empty array of up to \(maxBulkIds) IDs")
        }
        let recipient = TransactionsArea.validId(object["recipient_id"])
        if recipient == nil {
            issues.append("recipient_id: recipient_id must be a positive integer")
        }
        let mode = AccountsArea.looseText(object["mode"] ?? .string(""))
        if !bulkModes.contains(mode) {
            issues.append("mode: mode must be one of: equal, full")
        }
        var note: String?
        if let rawNote = object["note"], rawNote != .null {
            if let text = rawNote.stringValue {
                note = text
                if text.utf16.count > 500 {
                    issues.append("note: Too big: expected string to have <=500 characters")
                }
            } else {
                issues.append("note: Invalid input: expected string, received \(rawNote.validationTypeName)")
            }
        }
        guard issues.isEmpty, let recipient else {
            throw BackendHTTPError.validation(issues.joined(separator: "; "))
        }
        return (transactions, RecipientID(rawValue: recipient), mode, note)
    }

    static func createBulk(_ session: BackendSession, body: WireValue?) throws -> Answer<OpenAPI.BulkSplitResult> {
        let (ids, recipient, mode, note) = try bulkFields(body)
        return try createBulk(session, transactions: ids, recipient: recipient, mode: mode, note: note)
    }

    /// The typed core (ADR-276); the wire schema's checks stay on the parity envelope.
    static func createBulk(
        _ session: BackendSession, transactions: [TransactionID], recipient: RecipientID, mode: String, note: String?
    ) throws -> Answer<OpenAPI.BulkSplitResult> {
        let result = try session.transaction { () throws -> OpenAPI.BulkSplitResult in
            guard
                try session.row("SELECT id FROM recipients WHERE id = ?", [.integer(Int64(recipient.rawValue))]) != nil
            else { throw BackendHTTPError.notFound("Recipient not found") }
            var seen: Set<TransactionID> = []
            let ordered = transactions.filter { seen.insert($0).inserted }.sorted { $0.rawValue < $1.rawValue }
            var items: [OpenAPI.Split] = []
            var skippedAlready = 0
            var skippedZero = 0
            var skippedMissing = 0
            for transaction in ordered {
                guard let totals = try splitTotals(session, transaction) else {
                    skippedMissing += 1
                    continue
                }
                if totals.splits.gt(.zero) {
                    skippedAlready += 1
                    continue
                }
                // `computeBulkSplitAmount`: half or the whole absolute total, on cents. The whole
                // of an amount past the cents is that amount: 1.006 rounded to 1.01 would exceed
                // its own transaction (Astra report 12 #15). Swift only.
                let isFull = mode == "full"  // lint:allow string-literal-compare the two bulk preset labels of lib/calculations/splits.ts
                let whole = totals.total.abs
                let cents = DecimalMoney.roundToCents(
                    isFull ? whole : try whole.dividedBy(PrecisionDecimal.from("2")))
                if cents.isZero || !cents.toNumber.isFinite {
                    skippedZero += 1
                    continue
                }
                let share = isFull ? whole : cents
                try validateAllocation(new: share, transactionTotal: totals.total, currentSplitTotal: totals.splits)
                items.append(
                    try insertSplit(
                        session, transaction: transaction, recipient: recipient,
                        amount: share.toNumber, note: note))
            }
            return .init(
                requested: transactions.count, split: items.count, skippedAlreadySplit: skippedAlready,
                skippedZeroAmount: skippedZero, skippedMissing: skippedMissing, items: items)
        }
        return Answer(status: 201, result)
    }

    /// `payBodySchema`: a positive amount; `paid_at` forwarded raw, today's day when unset.
    static func payFields(_ body: WireValue?) throws -> (amount: Double, note: String?, paidAt: String?) {
        guard let object = body?.objectValue else {
            throw BackendHTTPError.validation(expectedObject(body))
        }
        let number = object["amount"]?.wireNumber ?? .nan
        guard object["amount"] != nil, object["amount"] != .null, number.isFinite, number > 0 else {
            throw BackendHTTPError.validation("Payment amount must be a positive number")
        }
        return (number, rawNote(object["note"]), rawNote(object["paid_at"]))
    }

    static func pay(_ session: BackendSession, id: SplitID, body: WireValue?) throws -> Answer<OpenAPI.SplitPayment> {
        let input = try payFields(body)
        return try pay(session, id: id, amount: input.amount, note: input.note, paidAt: input.paidAt)
    }

    /// The typed core (ADR-276); the wire schema's checks stay on the parity envelope.
    static func pay(
        _ session: BackendSession, id: SplitID, amount: Double, note: String?, paidAt: String?
    ) throws -> Answer<OpenAPI.SplitPayment> {
        guard amount.isFinite, amount > 0 else {
            throw BackendHTTPError.validation("Payment amount must be a positive number")
        }
        let paid = try session.transaction { () throws -> OpenAPI.SplitPayment in
            guard
                let split = try session.row(
                    "SELECT id, amount, is_settled FROM transaction_splits WHERE id = ?",
                    [.integer(Int64(id.rawValue))])
            else { throw BackendHTTPError.notFound("Split not found") }
            if try split.bool("is_settled") {
                throw BackendHTTPError.validation("Split is already settled")
            }
            let exactAmount = try storedAmount(amount)
            guard exactAmount.gt(.zero) else {
                throw BackendHTTPError.validation("Payment amount must be a positive number")
            }
            let paidRow = try session.row(
                "SELECT COALESCE(dec_sum(amount), '0') AS paid FROM split_payments WHERE split_id = ?",
                [.integer(Int64(id.rawValue))])
            let alreadyPaid = try PrecisionDecimal.from(try (paidRow?.text("paid")) ?? "0")
            if alreadyPaid.plus(exactAmount).gt(try PrecisionDecimal.from(try split.text("amount")).toDecimalPlaces(4)) {
                throw BackendHTTPError.validation("Payment would exceed split outstanding balance")
            }
            let paidDay = paidAt ?? session.today()
            guard
                let row = try session.row(
                    """
                    INSERT INTO split_payments (split_id, amount, note, paid_at)
                    VALUES (?, vision_numeric(?, 18, 4), ?, ?)
                    RETURNING id, split_id, amount, paid_at, note, created_at
                    """,
                    [
                        .integer(Int64(id.rawValue)), .text(SQLArguments.wireText(amount)),
                        note.map { SQLValue.text($0) } ?? .null, .text(paidDay),
                    ])
            else { throw SQLRowDecodingError(column: "split_payments", problem: "payment INSERT returned no row") }
            _ = try session.rows(
                """
                UPDATE transaction_splits SET is_settled = 1
                 WHERE id = ? AND is_settled = 0
                   AND dec_ge(
                     (SELECT COALESCE(dec_sum(sp.amount), '0') FROM split_payments sp
                       WHERE sp.split_id = transaction_splits.id), amount)
                 RETURNING id
                """,
                [.integer(Int64(id.rawValue))])
            return try payment(row)
        }
        return Answer(status: 201, paid)
    }

    static func settle(_ session: BackendSession, id: SplitID) throws -> Answer<OpenAPI.Split> {
        let settled = try session.transaction { () throws -> OpenAPI.Split? in
            guard
                try session.row(
                    "UPDATE transaction_splits SET is_settled = 1 WHERE id = ? RETURNING id",
                    [.integer(Int64(id.rawValue))]) != nil
            else { return nil }
            guard
                let row = try session.row(
                    """
                    SELECT \(splitColumns), COALESCE(\(paid), '0') AS amount_paid,
                           r.name AS recipient_name
                      FROM transaction_splits ts
                    LEFT JOIN recipients r ON ts.recipient_id = r.id
                     WHERE ts.id = ?
                    """,
                    [.integer(Int64(id.rawValue))])
            else { return nil }
            return try split(row)
        }
        guard let settled else { throw BackendHTTPError.notFound("Split not found") }
        return Answer(settled)
    }

    static func settleAll(_ session: BackendSession, recipient: RecipientID) throws -> Answer<SettledCount> {
        let settled = try session.rows(
            """
            \(recipientGroup())
            UPDATE transaction_splits SET is_settled = 1
             WHERE recipient_id IN (SELECT id FROM recipient_group) AND is_settled = 0
             RETURNING id
            """,
            [.integer(Int64(recipient.rawValue))]).count
        return Answer(SettledCount(count: settled))
    }

    static func delete(_ session: BackendSession, id: SplitID) throws -> HandlerResult {
        guard
            try session.rows(
                "DELETE FROM transaction_splits WHERE id = ? RETURNING id", [.integer(Int64(id.rawValue))])
            .count > 0
        else { throw BackendHTTPError.notFound("Split not found") }
        return HandlerResult.noContent
    }

    // MARK: - Registration

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetSplitsOwed.self) { request in
            try await database.run { session in try SplitsArea.owedSummaryResult(session, request: request) }
        }
        backend.serve(OpenAPIOperations.GetSplitOwedByRecipient.self) { request in
            try await database.run { session in try SplitsArea.owedByRecipientResult(session, request: request) }
        }
        backend.serve(OpenAPIOperations.ExportSplitsOwedCsv.self) { request in
            try await database.run { session in try SplitsArea.owedExport(session, request: request) }
        }
        backend.serve(OpenAPIOperations.GetSplitsByTransaction.self) { request in
            try await database.run { session in try SplitsArea.splitsByTransaction(session, request: request) }
        }
        backend.serve(OpenAPIOperations.CreateSplit.self) { request in
            let body = try RequestBody.parseWire(request.body)
            return try await database.run { session in try SplitsArea.createSplit(session, body: body) }
        }
        backend.serve(OpenAPIOperations.CreateSplitBatch.self) { request in
            let body = try RequestBody.parseWire(request.body)
            return try await database.run { session in try SplitsArea.createBatch(session, body: body) }
        }
        backend.serve(OpenAPIOperations.CreateBulkSplits.self) { request in
            let body = try RequestBody.parseWire(request.body)
            return try await database.run { session in try SplitsArea.createBulk(session, body: body) }
        }
        backend.serve(OpenAPIOperations.PaySplit.self) { request in
            let id = SplitID(rawValue: try SplitsArea.pathId(request))
            let body = try RequestBody.parseWire(request.body)
            return try await database.run { session in try SplitsArea.pay(session, id: id, body: body) }
        }
        backend.serve(OpenAPIOperations.GetSplitPayments.self) { request in
            try await database.run { session in try SplitsArea.payments(session, request: request) }
        }
        backend.serve(OpenAPIOperations.SettleSplit.self) { request in
            let id = SplitID(rawValue: try SplitsArea.pathId(request))
            return try await database.run { session in try SplitsArea.settle(session, id: id) }
        }
        backend.serve(OpenAPIOperations.SettleAllSplitsForRecipient.self) { request in
            let recipient = RecipientID(rawValue: try SplitsArea.pathId(request))
            return try await database.run { session in try SplitsArea.settleAll(session, recipient: recipient) }
        }
        backend.serve(OpenAPIOperations.DeleteSplit.self) { request in
            let id = SplitID(rawValue: try SplitsArea.pathId(request))
            return try await database.run { session in try SplitsArea.delete(session, id: id) }
        }
    }
}

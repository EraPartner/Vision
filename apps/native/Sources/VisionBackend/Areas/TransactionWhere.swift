import Foundation
import VisionNativeCore

/// `buildTransactionWhere` of `lib/filterBuilder.ts`: the canonical transaction predicate over
/// `transactions t` joined with `recipients r`. Values bind in the order the clauses appear.
struct TransactionWhere: Sendable {
    /// `transaction_type`: money in or money out.
    enum Direction: String, Sendable { case income, expense }

    var transactionId: TransactionID?
    /// Only these rows, for a caller that has many ids at once; not a query parameter.
    var transactionIds: [TransactionID]?
    var startDate: String?
    var endDate: String?
    var accountId: AccountID?
    var accountIds: [Int]?
    var bankAccount: String?
    var bankAccounts: [String]?
    var categoryId: CategoryID?
    var categoryIds: [Int]?
    var recipientId: RecipientID?
    var recipientGroupId: RecipientID?
    var recipientName: String?
    var search: String?
    var active = true
    /// false leaves out transfers between own accounts, opening balances and balance corrections,
    /// as the statistics do; not a query parameter.
    var includeTransfers = true
    var transactionType: Direction?
    var amountMin: Double?
    var amountMax: Double?
    var amountSigned = false
    var tagSlugs: [String]?

    /// `MAX_LIST_SIZE`.
    static let maxListSize = 50
    /// `MIN_SEARCH_LENGTH`.
    static let minSearchLength = 2

    struct Clause: Sendable {
        let sql: String
        let arguments: [SQLValue]
    }

    /// `effectiveCategoryIn`: own category, else the recipient's default, else the primary's.
    private static func effectiveCategoryIn(_ descendants: String, _ arguments: [SQLValue]) -> Clause {
        Clause(
            sql: """
                (
                      t.category_id IN \(descendants)
                      OR (t.category_id IS NULL AND t.category_is_none = 0 AND t.recipient_id IN (SELECT id FROM recipients WHERE default_category_id IN \(descendants)))
                      OR (t.category_id IS NULL AND t.category_is_none = 0 AND t.recipient_id IN (
                        SELECT r2.id FROM recipients r2
                        JOIN recipients pr2 ON r2.primary_recipient_id = pr2.id
                        WHERE r2.default_category_id IS NULL AND pr2.default_category_id IN \(descendants)
                      ))
                    )
                """,
            arguments: arguments + arguments + arguments)
    }

    private static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }

    /// `list.slice(0, 50).map(trim).filter(Boolean)`.
    private static func trimmedList(_ values: [String]) -> [String] {
        values.prefix(maxListSize).map(TextWhitespace.trim).filter { !$0.isEmpty }
    }

    var clause: Clause { clause(active: "t.is_active = 1") }

    /// The same condition for a statement that reads columns of most transactions (`LedgerScan`).
    var ledgerClause: Clause { clause(active: LedgerScan.active) }

    /// Whether a filter needs the amount of every transaction.
    var filtersAmounts: Bool {
        transactionType != nil || amountMin?.isFinite == true
            || amountMax?.isFinite == true
    }

    private func clause(active activeSQL: String) -> Clause {
        var clauses = ["1=1"]
        var arguments: [SQLValue] = []
        func add(_ sql: String, _ values: [SQLValue] = []) {
            clauses.append(sql)
            arguments += values
        }
        if active { add(activeSQL) }
        if !includeTransfers { add("t.is_transfer = 0") }
        if let transactionId { add("t.id = ?", [transactionId.sqlValue]) }
        if let transactionIds {
            let ids = WireValue.array(transactionIds.map { .int($0.rawValue) }).jsonText
            add("t.id IN (SELECT value FROM json_each(?))", [.text(ids)])
        }
        if let startDate, !startDate.isEmpty { add("t.date >= ?", [.text(startDate)]) }
        if let endDate, !endDate.isEmpty { add("t.date <= ?", [.text(endDate)]) }
        if let accountId {
            add("t.account_id = ?", [accountId.sqlValue])
        } else if let accountIds, !accountIds.isEmpty {
            add("t.account_id IN (\(Self.placeholders(accountIds.count)))", accountIds.map { .integer(Int64($0)) })
        }
        if let bankAccount, !bankAccount.isEmpty {
            add(
                "t.account_id IN (SELECT fa.id FROM accounts fa WHERE ilike(fa.name, ?))", [.text(SQLText.contains(bankAccount))])
        } else if let bankAccounts, !bankAccounts.isEmpty {
            let safe = Self.trimmedList(bankAccounts)
            if !safe.isEmpty {
                add(
                    "t.account_id IN (SELECT fa.id FROM accounts fa WHERE fa.name IN (\(Self.placeholders(safe.count))))",
                    safe.map(SQLValue.text))
            }
        }
        if let categoryId {
            let clause = Self.effectiveCategoryIn(
                "(SELECT category_id FROM category_ancestors WHERE ancestor_id = ?)", [categoryId.sqlValue])
            add(clause.sql, clause.arguments)
        } else if let categoryIds, !categoryIds.isEmpty {
            let clause = Self.effectiveCategoryIn(
                "(SELECT category_id FROM category_ancestors WHERE ancestor_id IN (\(Self.placeholders(categoryIds.count))))",
                categoryIds.map { .integer(Int64($0)) })
            add(clause.sql, clause.arguments)
        }
        switch transactionType {
        case .income: add("dec_sign(t.amount) > 0")
        case .expense: add("dec_sign(t.amount) < 0")
        case nil: break
        }
        let amountColumn = amountSigned ? "t.amount" : "dec_abs(t.amount)"
        if let amountMin, amountMin.isFinite {
            add("dec_ge(\(amountColumn), ?)", [.text(SQLArguments.wireText(amountMin))])
        }
        if let amountMax, amountMax.isFinite {
            add("dec_le(\(amountColumn), ?)", [.text(SQLArguments.wireText(amountMax))])
        }
        if let recipientId {
            add(
                "t.recipient_id IN (SELECT id FROM recipients WHERE id = ? OR primary_recipient_id = ?)",
                [recipientId.sqlValue, recipientId.sqlValue])
        }
        if let recipientGroupId {
            let group = recipientGroupId.sqlValue
            add(
                """
                t.recipient_id IN (
                      SELECT id FROM recipients
                      WHERE id = ?
                         OR primary_recipient_id = ?
                         OR id = (SELECT primary_recipient_id FROM recipients WHERE id = ? AND primary_recipient_id IS NOT NULL)
                         OR primary_recipient_id = (SELECT primary_recipient_id FROM recipients WHERE id = ? AND primary_recipient_id IS NOT NULL)
                    )
                """, [group, group, group, group])
        }
        if let recipientName, !recipientName.isEmpty { add("ilike(r.name, ?)", [.text(SQLText.contains(recipientName))]) }
        let searchText = TextWhitespace.trim(search ?? "")
        if searchText.utf16.count >= Self.minSearchLength {
            let term = SQLValue.text(SQLText.contains(searchText))
            let matchingCategories =
                "SELECT sc.id FROM categories sc WHERE ilike(sc.path_name, ?) OR ilike(sc.general, ?) OR ilike(sc.detail, ?)"
            // The row's own columns are asked in one pass over the ledger.
            var own = ["st.memo", "st.comment", "st.currency"]
            func only(_ text: String, _ allowed: Set<UInt8>) -> Bool {
                !text.isEmpty && text.utf8.allSatisfy { allowed.contains($0) }
            }
            let digits = Set(UInt8(ascii: "0")...UInt8(ascii: "9"))
            if only(searchText, digits.union([UInt8(ascii: "."), UInt8(ascii: "-")])) {
                own.append("CAST(st.amount AS TEXT)")
            }
            if only(searchText, digits.union([UInt8(ascii: "-")])) {
                own.append("CAST(st.date AS TEXT)")
            }
            let branches = [
                "SELECT st.id FROM transactions st WHERE \(own.map { "ilike(\($0), ?)" }.joined(separator: " OR "))",
                "SELECT st.id FROM transactions st WHERE st.account_id IN (SELECT sa.id FROM accounts sa WHERE ilike(sa.name, ?))",
                """
                SELECT st.id FROM transactions st WHERE st.recipient_id IN (
                        SELECT sr.id FROM recipients sr WHERE ilike(sr.name, ?)
                        UNION
                        SELECT sr.id FROM recipients sr WHERE sr.primary_recipient_id IN (
                          SELECT srp.id FROM recipients srp WHERE ilike(srp.name, ?)
                        )
                      )
                """,
                "SELECT st.id FROM transactions st WHERE st.category_id IN (\(matchingCategories))",
                """
                SELECT st.id FROM transactions st WHERE st.category_is_none = 0 AND st.recipient_id IN (
                        SELECT sr.id FROM recipients sr WHERE sr.default_category_id IN (\(matchingCategories))
                        UNION
                        SELECT sr.id FROM recipients sr WHERE sr.primary_recipient_id IN (
                          SELECT srp.id FROM recipients srp WHERE srp.default_category_id IN (\(matchingCategories))
                        )
                      )
                """,
                """
                SELECT tt.transaction_id FROM transaction_tags tt
                        JOIN tags tg ON tg.id = tt.tag_id
                        WHERE tg.is_active = 1 AND ilike(tg.slug, ?)
                """,
            ]
            let terms = own.count + 1 + 2 + 3 + 6 + 1
            add("t.id IN (\(branches.joined(separator: " UNION ")))", Array(repeating: term, count: terms))
        }
        if let tagSlugs, !tagSlugs.isEmpty {
            let safe = Self.trimmedList(tagSlugs)
            if !safe.isEmpty {
                add(
                    """
                    EXISTS (
                            SELECT 1 FROM transaction_tags tt
                            JOIN tags tg ON tg.id = tt.tag_id
                            WHERE tt.transaction_id = t.id
                              AND tg.slug IN (SELECT value FROM json_each(?))
                              AND tg.is_active = 1
                          )
                    """, [.text(WireValue.array(safe.map(WireValue.string)).jsonText)])
            }
        }
        return Clause(sql: clauses.joined(separator: " AND "), arguments: arguments)
    }
}

extension TransactionWhere {
    /// The transactions screen's filters (ADR-276), the same for its list and its exports: the
    /// normalizations the query parse applies, that is the 200-unit search slice, the slug list,
    /// the unsigned absolute amounts and Needs category, which drops the category filters.
    init(_ filters: TransactionFilters, search text: String, includeExcluded: Bool) {
        self.init()
        transactionId = filters.transactionId
        startDate = filters.startDate.map(\.description)
        endDate = filters.endDate.map(\.description)
        accountId = filters.accountId
        bankAccount = filters.bankAccount.flatMap { $0.isEmpty ? nil : $0 }
        recipientId = filters.recipientId
        search = text.isEmpty ? nil : String(decoding: Array(text.utf16.prefix(200)), as: UTF16.self)
        transactionType = (filters.transactionType?.rawValue).flatMap(Direction.init)
        amountSigned = filters.amountSigned
        amountMin = Self.bound(filters.amountMin, signed: amountSigned)
        amountMax = Self.bound(filters.amountMax, signed: amountSigned)
        if let tags = filters.tags {
            let slugs = tags.joined(separator: ",").split(separator: ",", omittingEmptySubsequences: false)
                .map { TextWhitespace.trim(String($0)).lowercased() }.filter { !$0.isEmpty }
            tagSlugs = slugs.isEmpty ? nil : slugs
        }
        if !filters.uncategorised {
            categoryId = filters.categoryId
            categoryIds = filters.categoryIds.map { $0.map(\.rawValue) }
            active = !includeExcluded
        }
    }

    /// A typed amount as `parseAmountFilter` reads its text. The text is the way to the double:
    /// `NSDecimalNumber.doubleValue` makes 49.989999999999995 of 49.99, which then equals no row
    /// of 49.99 (A01-4).
    private static func bound(_ value: Decimal?, signed: Bool) -> Double? {
        guard let value, let number = Double(value.description) else { return nil }
        return signed ? number : abs(number)
    }
}

/// `parseAmountFilter`: `Number(value)` compared on magnitude unless `signed`; nil for a
/// missing, empty or unparseable value.
func parseAmountFilter(_ value: WireValue?, signed: Bool) -> Double? {
    guard let value, value != .null, value != .string("") else { return nil }
    let number = value.wireNumber
    guard number.isFinite else { return nil }
    return signed ? number : abs(number)
}

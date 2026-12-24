import VisionNativeCore

/// The running balance of an account's currency partition, walked row by row: a row the bank
/// stamped with a balance sets it, every other row adds its amount, and before the first stamp
/// the balance starts at zero.
///
/// `idx_transactions_bank_chronology` holds a partition's rows in this order, so a walk reads
/// only the rows it needs and sorts nothing. SQL window functions read, sort and format every
/// row of the partition instead.
enum LedgerBalances {
    /// One account's rows in one currency.
    struct Partition: Hashable {
        let account: AccountID?
        let currency: String
    }

    /// The days a partition's balance changed, in order. Each balance holds until the next one.
    struct DailyBalances {
        let partition: Partition
        /// The day the account closed: no balance from then on. Nil while it is open.
        let closingDay: String?
        var changes: [(day: String, balance: ExactDecimal)] = []
    }

    private struct Entry {
        let id: TransactionID
        let date: String
        let amount: ExactDecimal
        let stamp: ExactDecimal?
    }

    // MARK: Day by day

    /// The day-end balances from `first` through `last` of every partition of `accounts` with active
    /// rows, by account and currency. Rows before the range make up the balance `first` starts
    /// with; a partition has no balance before its first row. `accounts` holds the closing day of
    /// a closed account and nil for an open one (ADR-288).
    static func daily(
        _ session: BackendSession, accounts: [AccountID: String?], from first: String, through last: String
    ) throws -> [DailyBalances] {
        guard first <= last else { return [] }
        return try partitions(session, Set(accounts.keys)).compactMap { partition in
            let closingDay = partition.account.flatMap { accounts[$0] ?? nil }
            if let closingDay, closingDay <= first { return nil }
            // Newest first, down to the last stamp before the range: older rows cannot matter.
            let entries = try walk(session, partition, through: last) { $0.date < first && $0.stamp != nil }
            var daily = DailyBalances(partition: partition, closingDay: closingDay)
            try forEachBalance(entries) { entry, balance in
                let day = max(entry.date, first)
                if daily.changes.last?.day == day { daily.changes.removeLast() }
                daily.changes.append((day, balance))
            }
            return daily
        }
    }

    private static func partitions(_ session: BackendSession, _ accounts: Set<AccountID>) throws -> [Partition] {
        try session.rows(
            """
            SELECT DISTINCT t.account_id, t.currency FROM transactions t
            WHERE t.is_active = 1 AND t.account_id IS NOT NULL
            ORDER BY t.account_id, t.currency
            """
        ).map { row in
            Partition(account: AccountID(rawValue: try row.integerId("account_id")), currency: try row.text("currency"))
        }.filter { $0.account.map(accounts.contains) ?? false }
    }

    // MARK: Row by row

    /// The balance after each of `rows`, over every active row of its account and currency:
    /// neither the filter of a list nor an excluded row changes it. An excluded row in `rows`
    /// shows the balance without itself.
    static func balances(
        _ session: BackendSession, after rows: [TransactionRow]
    ) throws -> [TransactionID: ExactDecimal] {
        let pages = Dictionary(grouping: rows) { Partition(account: $0.accountId, currency: $0.currency ?? "EUR") }
        var balances: [TransactionID: ExactDecimal] = [:]
        for (partition, page) in pages {
            let ids = Set(page.map(\.id))
            var missing = ids
            let excluded = page.filter { !$0.isActive }.map(\.id)
            let entries = try walk(session, partition, and: excluded, through: page.map(\.date).max() ?? "") { entry in
                missing.remove(entry.id)
                return missing.isEmpty && entry.stamp != nil
            }
            try forEachBalance(entries) { entry, balance in
                if ids.contains(entry.id) { balances[entry.id] = balance }
            }
        }
        return balances
    }

    // MARK: The walk

    /// The partition's active rows newest first, up to the row `isLast` answers true for. The
    /// `excluded` rows take their places among them and count as nothing.
    private static func walk(
        _ session: BackendSession, _ partition: Partition, and excluded: [TransactionID] = [], through last: String,
        _ isLast: (Entry) -> Bool
    ) throws -> [Entry] {
        var entries: [Entry] = []
        // The index holds the active rows only, so a walk without excluded rows asks for those alone.
        let kept = excluded.isEmpty ? "t.is_active = 1" : "(t.is_active = 1 OR t.id IN (SELECT value FROM json_each(?)))"
        let ids = WireValue.array(excluded.map { .int($0.rawValue) }).jsonText
        try session.scan(
            """
            SELECT t.id, t.date, CASE WHEN t.is_active = 1 THEN t.amount ELSE '0' END,
                   CASE WHEN t.is_active = 1 THEN t.balance END
            FROM transactions t
            WHERE \(kept) AND t.account_id IS ? AND t.currency = ? AND t.date <= ?
            ORDER BY \(AccountBalanceSQL.newestFirst("t"))
            """,
            (excluded.isEmpty ? [] : [.text(ids)])
                + [partition.account?.sqlValue ?? .null, .text(partition.currency), .text(last)]
        ) { values in
            guard case .integer(let id) = values[0], case .text(let date) = values[1],
                let amount = try SQLArguments.decimal(values[2])
            else { return true }
            let entry = Entry(
                id: TransactionID(rawValue: Int(id)), date: date, amount: amount, stamp: try SQLArguments.decimal(values[3]))
            entries.append(entry)
            return !isLast(entry)
        }
        return entries
    }

    private static func forEachBalance(
        _ newestFirst: [Entry], _ body: (Entry, ExactDecimal) throws -> Void
    ) throws {
        var balance = ExactDecimal(coefficient: .zero, scale: 0)
        for entry in newestFirst.reversed() {
            balance = try entry.stamp ?? ExactDecimal.add(balance, entry.amount)
            try body(entry, balance)
        }
    }
}

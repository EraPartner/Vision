/// SQL for the reads that go over the whole ledger.
enum LedgerScan {
    /// `t.is_active = 1` for a statement that reads columns of most transactions.
    ///
    /// Nearly every transaction is active, but SQLite takes an index `WHERE is_active = 1` to be a
    /// short one: it walks that index and fetches every row of the table by id, out of order. The `+`
    /// keeps those indexes out. What is left are the indexes by day, account, payee and category, for
    /// a statement that filters by them, and else the table from start to end, in a third of the time.
    ///
    /// Not for a statement that an `is_active` index answers alone or puts in order: a bare count, the
    /// newest rows first, the running balances.
    static let active = "+t.is_active = 1"
}

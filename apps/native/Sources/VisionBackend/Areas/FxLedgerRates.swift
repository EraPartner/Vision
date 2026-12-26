import Foundation
import VisionNativeCore

/// The daily ECB rates of the currencies the ledger uses. The app itself stores one rate a day,
/// dated the day it runs, so a transaction from before the first launch had no rate of its own
/// day and was converted at today's (bug sweep A02-1), and a day whose rate was read before the
/// ECB published kept the day before's (A02-11).
extension FxBackfill {
    /// The setting that remembers, per currency, from which day through which day the ECB series
    /// was stored: `{ "USD": { "from": "2022-09-21", "through": "2026-12-22" } }`. It keeps the
    /// large history feed from being read again, also for a currency the ECB does not publish.
    static let ledgerSeriesKey = "fx_ledger_series"

    /// The startup run: the ledger's daily rates first, because the portfolio backfill stamps its
    /// rows from the stored rates.
    @discardableResult
    static func bringUpToDate(state: FxHistoricalCache, deps: Deps) async throws -> Result {
        await DiagnosticLog.shared.attempt("ledger rates") { try await completeLedgerRates(state: state, deps: deps) }
        defer { state.clearFetchCaches() }
        return try await backfill(state: state, deps: deps)
    }

    /// The currencies to convert, each with the day its series starts: a week before its first
    /// ledger day, which may be a weekend. The display currency counts from the first ledger day
    /// of all, since every euro row is converted into it.
    static func ledgerCurrencies(_ session: BackendSession) throws -> [(code: String, from: String)] {
        try session.rows(
            """
            SELECT used.code, add_days(least(MIN(used.day), ?1), -7) AS first_day FROM (
              SELECT UPPER(currency) AS code, date AS day FROM transactions WHERE is_active = 1
              UNION ALL
              SELECT UPPER(currency), planned_date FROM planned_transactions WHERE is_active = 1
              UNION ALL
              SELECT UPPER(currency), date FROM portfolio_transactions
              UNION ALL
              SELECT ?2, date FROM transactions WHERE is_active = 1
              UNION ALL
              SELECT ?2, date FROM portfolio_transactions
            ) used
            WHERE used.code IS NOT NULL AND used.code <> 'EUR' AND used.day IS NOT NULL
            GROUP BY used.code ORDER BY used.code
            """,
            [.text(session.today()), .text(try AiToolSupport.displayCurrency(nil, session))]
        ).map { (code: try $0.text("code"), from: try $0.text("first_day")) }
    }

    /// Stores the ECB's rate of every published day before today for the ledger's currencies, and
    /// corrects a stored day that differs. The 90-day feed is read every time; the full history
    /// only for a currency whose series does not reach from its first ledger day into that feed.
    /// With `onlyNew` nothing is read while every series starts early enough (after an import).
    /// `quoted` are currencies a price provider quotes in, each from the first day of the prices: a
    /// euro holding of a dollar share needs them although no booking is in dollars. Their series is
    /// kept up to date from then on, as every stored one is.
    /// Answers how many rates were added or corrected; 0 offline, and the next run tries again.
    @discardableResult
    static func completeLedgerRates(
        state: FxHistoricalCache, deps: Deps, onlyNew: Bool = false, quoted: [(code: String, from: String)] = []
    ) async throws -> Int {
        let (ledger, marks) = try await deps.database.run { session in
            (
                try ledgerCurrencies(session),
                try WarmupAdapters.storedSetting(session, ledgerSeriesKey)?.objectValue ?? WireObject()
            )
        }
        func mark(_ code: String) -> (from: String, through: String)? {
            guard let stored = marks[code]?.objectValue, let from = stored["from"]?.stringValue,
                let through = stored["through"]?.stringValue
            else { return nil }
            return (from, through)
        }
        var currencies = ledger
        for extra in quoted {
            if let place = currencies.firstIndex(where: { $0.code == extra.code }) {
                currencies[place].from = min(currencies[place].from, extra.from)
            } else {
                currencies.append(extra)
            }
        }
        for (code, _) in marks.entries where !currencies.contains(where: { $0.code == code }) {
            if let stored = mark(code) { currencies.append((code: code, from: stored.from)) }
        }
        if onlyNew, currencies.allSatisfy({ currency in mark(currency.code).map { $0.from <= currency.from } ?? false }) {
            return 0
        }
        guard !currencies.isEmpty else { return 0 }

        let recent = await fetchHistoricalFromEcb90d(state: state, deps: deps)
        let recentDays = recent.entries.map { $0.0 }
        guard let recentStart = recentDays.min(), let newest = recentDays.max() else { return 0 }
        let incomplete = Set(
            currencies.filter { currency in
                guard currency.from < recentStart else { return false }
                guard let stored = mark(currency.code) else { return true }
                return stored.from > currency.from || stored.through < recentStart
            }.map { $0.code })
        let full = incomplete.isEmpty ? WireObject() : await fetchHistoricalFromEcbFull(state: state, deps: deps)

        var rates: [WireValue] = []
        var updatedMarks = marks
        for currency in currencies {
            let needsHistory = incomplete.contains(currency.code)
            for (day, published) in (needsHistory ? full.entries : []) + recent.entries where day >= currency.from {
                guard case .number(let rate)? = published.objectValue?[currency.code] else { continue }
                rates.append(.array([.string(currency.code), .string(SQLArguments.wireText(rate)), .string(day)]))
            }
            if needsHistory && full.isEmpty { continue }
            var start = currency.from
            // A stored series that reaches into the feed goes on; an older one has a gap.
            if !needsHistory, let stored = mark(currency.code), stored.through >= recentStart {
                start = min(stored.from, start)
            }
            updatedMarks[currency.code] = .object(
                WireObject([("from", .string(start)), ("through", .string(newest))]))
        }
        let fetched = WireValue.array(rates).jsonText
        let series = WireValue.object(updatedMarks)
        return try await deps.database.run { session in
            try session.transaction {
                let changed = try storeLedgerRates(session, fetched)
                if series != .object(marks) { try WarmupAdapters.upsertSetting(session, ledgerSeriesKey, series) }
                if changed > 0 { try LedgerFollowUps.clearForecastCaches(session) }
                return changed
            }
        }
    }

    /// The collaborators of a run after an import: the policy gate sits in the fetcher, and the
    /// one-time repair of the portfolio backfill is not part of it.
    static func importDeps(_ database: BackendDatabase, _ fetcher: NetworkPolicyFetcher) -> Deps {
        Deps(
            database: database, fetcher: fetcher,
            now: { Date().timeIntervalSince1970 * 1000 }, networkAllowed: {}, getRepairFlag: { true },
            setRepairFlag: {})
    }

    /// `fetched` is a JSON array of `[currency, rate, day]`. Today's row stays what the latest
    /// refresh stored. A manual portfolio row that was stamped with a rate corrected here follows
    /// it; a rate that came with an imported row is evidence and stays.
    private static func storeLedgerRates(_ session: BackendSession, _ fetched: String) throws -> Int {
        let arguments: [SQLValue] = [.text(fetched), .text(session.today())]
        try session.write(
            """
            UPDATE portfolio_transactions AS pt SET fx_rate_to_eur = vision_numeric(f.value ->> 1, 20, 10)
            FROM json_each(?1) AS f
            JOIN exchange_rates er ON er.currency_code = f.value ->> 0 AND er.rate_date = ts_date(f.value ->> 2)
            WHERE er.rate_date < ?2 AND er.rate_to_eur <> vision_numeric(f.value ->> 1, 20, 10)
              AND UPPER(pt.currency) = er.currency_code AND pt.date = er.rate_date
              AND pt.fx_rate_to_eur = er.rate_to_eur
              AND pt.import_batch_id IS NULL AND pt.source_record_hash IS NULL AND pt.dedup_fingerprint IS NULL
            """, arguments)
        return try session.write(
            """
            INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest)
            SELECT f.value ->> 0, vision_numeric(f.value ->> 1, 20, 10), ts_date(f.value ->> 2), 0
            FROM json_each(?1) AS f WHERE f.value ->> 2 < ?2
            ON CONFLICT (currency_code, rate_date)
            DO UPDATE SET rate_to_eur = excluded.rate_to_eur, updated_at = now()
            WHERE exchange_rates.rate_to_eur <> excluded.rate_to_eur
            """, arguments)
    }
}

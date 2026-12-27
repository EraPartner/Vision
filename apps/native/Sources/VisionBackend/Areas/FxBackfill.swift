import Foundation
import VisionNativeCore
import Synchronization

/// The portfolio FX backfill of `services/currency/currencyConversionService.ts`
/// (`backfillPortfolioHistoricalRates` with `repairHistoricalRatesFromFullHistory` and
/// `stampTransactionFxRates`) and the deferred fetch half of `services/currency/rateFetcher.ts`
/// (`fetchHistoricalFromEcb90d`, `fetchHistoricalFromEcbFull`, `getRateToEurForDate` and
/// `getUnindexedRatesToEurForDates`): the one-time repair against the full ECB history with its
/// settings flag and tolerance, the missing-pair tier walk (exact stored row, 90-day feed, full
/// history, prior stored row) with its persistence and unresolved accounting, the stamping
/// UPDATE with its provenance filters and on-or-before window, and the 24-hour fetch caches with
/// the full history's idle eviction. Every outbound call is an injected collaborator of `Deps`;
/// the recorded scenarios of `parity/plans/fx-backfill.jsonl` pin each layer.
public enum FxBackfill: Sendable {
    /// `ECB_HISTORY_90D_URL`.
    static let history90dUrl =
        "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist-90d.xml"

    /// `ECB_HISTORY_FULL_URL`.
    static let historyFullUrl = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist.xml"

    /// `CACHE_LIFETIME_MS`: how long a fetched feed stays memoised.
    public static let cacheLifetimeMs = 24 * 60 * 60 * 1000.0

    /// `HISTORICAL_FULL_CACHE_IDLE_MS`: the idle window after which the full-history cache is
    /// dropped, re-armed on every fetch.
    static let fullCacheIdleMs = 60 * 60 * 1000.0

    /// The collaborators the backfill runs over, the Swift counterpart of the injected
    /// `FxBackfillDeps` and the rate fetcher's executor options. The app passes the live
    /// fetcher (wrapped by `NetworkPolicyFetcher` for `policyFetch`'s gate), the wall clock and
    /// the `user_settings` read/write of the repair flag; the parity replay passes scripted ones.
    public struct Deps: Sendable {
        public var database: BackendDatabase
        public var fetcher: any ProviderFetching
        public var now: @Sendable () -> Double
        /// `policyFetch`'s gate: refuses the exchange-rates source before any byte is sent.
        public var networkAllowed: @Sendable () async throws -> Void
        /// `settingsRepository.get("fx_full_history_repair_done") === true`.
        public var getRepairFlag: @Sendable () async throws -> Bool
        /// `settingsRepository.set("fx_full_history_repair_done", true)`.
        public var setRepairFlag: @Sendable () async throws -> Void

        public init(
            database: BackendDatabase,
            fetcher: any ProviderFetching,
            now: @escaping @Sendable () -> Double,
            networkAllowed: @escaping @Sendable () async throws -> Void,
            getRepairFlag: @escaping @Sendable () async throws -> Bool,
            setRepairFlag: @escaping @Sendable () async throws -> Void
        ) {
            self.database = database
            self.fetcher = fetcher
            self.now = now
            self.networkAllowed = networkAllowed
            self.getRepairFlag = getRepairFlag
            self.setRepairFlag = setRepairFlag
        }
    }

    /// The backfill's answer, `{ inserted, missing, repaired, stamped }`.
    public struct Result: Sendable {
        public var inserted: Int
        public var missing: Int
        public var repaired: Int
        public var stamped: Int

        init(inserted: Int = 0, missing: Int = 0, repaired: Int = 0, stamped: Int = 0) {
            self.inserted = inserted
            self.missing = missing
            self.repaired = repaired
            self.stamped = stamped
        }
    }

    /// One distinct non-EUR (currency, date) pair the backfill collects.
    struct Pair: Sendable {
        let currencyCode: String
        let rateDate: String
    }

    // MARK: - The backfill (`backfillPortfolioHistoricalRates`)

    /// The backfill over the injected collaborators. The pair and missing queries run before any
    /// fetch, the repair before the missing pairs, and the stamp last; a failed repair or stamp
    /// is swallowed, as the TypeScript only logs it.
    public static func backfill(state: FxHistoricalCache, deps: Deps) async throws -> Result {
        let pairs = try await deps.database.run { session -> [Pair] in
            try session.rows(
                """
                SELECT pt.currency AS currency_code, pt.date AS rate_date \
                FROM portfolio_transactions pt \
                WHERE pt.currency IS NOT NULL AND UPPER(pt.currency) <> 'EUR' \
                GROUP BY pt.currency, pt.date ORDER BY pt.date ASC
                """)
                .map { row in
                    Pair(
                        currencyCode: try row.optionalText("currency_code") ?? "",
                        rateDate: try row.optionalText("rate_date") ?? "")
                }
        }
        if pairs.isEmpty { return Result() }

        var repaired = 0
        do {
            repaired =
                try await repairHistoricalRates(fromFullHistory: pairs, state: state, deps: deps) ?? 0
        } catch let error as SQLRowDecodingError {
            // A contract violation is a data fault, not a transient failure: surface it.
            throw error
        } catch {
            // `logger.warn("Full-history FX repair failed — will retry next startup")`.
        }

        let missing = try await deps.database.run { session -> [Pair] in
            try session.rows(
                """
                SELECT pt.currency AS currency_code, pt.date AS rate_date \
                FROM portfolio_transactions pt \
                LEFT JOIN exchange_rates er ON er.currency_code = UPPER(pt.currency) AND er.rate_date = pt.date \
                WHERE pt.currency IS NOT NULL AND UPPER(pt.currency) <> 'EUR' AND er.id IS NULL \
                GROUP BY pt.currency, pt.date ORDER BY pt.date ASC
                """)
                .map { row in
                    Pair(
                        currencyCode: try row.optionalText("currency_code") ?? "",
                        rateDate: try row.optionalText("rate_date") ?? "")
                }
        }

        var inserted = 0
        var unresolved = 0
        var resolved: [Pair] = []
        for pair in missing {
            let currencyCode = normalized(pair.currencyCode)
            guard let rateDate = ExchangeRatesArea.normalizeDateInput(.string(pair.rateDate)),
                !currencyCode.isEmpty
            else { continue }

            // `getRateToEurForDate` persists rates it sources from ECB (90d or full history).
            // When it falls through to a prior stored rate no exact row appears — those pairs
            // count as unresolved rather than fabricating history.
            _ = try await rateToEur(
                currencyCode, dateText: rateDate, saveFetchedHistoricalRate: true,
                state: state, deps: deps)
            resolved.append(Pair(currencyCode: currencyCode, rateDate: rateDate))
        }

        // One batched existence check for every attempted pair, replacing the former per-row
        // SELECT (the N+1). Same accounting: a pair with an exact stored row now counts as
        // inserted, everything else unresolved.
        if !resolved.isEmpty {
            let wanted = resolved.map { pair -> WireValue in
                .array([.string(pair.currencyCode), .string(pair.rateDate)])
            }
            let present = try await deps.database.run { session -> Set<String> in
                try session.rows(
                    """
                    SELECT er.currency_code, er.rate_date AS "rate_date::text" \
                    FROM exchange_rates er \
                    JOIN (SELECT w.value ->> 0 AS currency_code, ts_date(w.value ->> 1) AS rate_date \
                    FROM json_each(?) AS w) AS want \
                    ON er.currency_code = want.currency_code AND er.rate_date = want.rate_date
                    """,
                    [.text(WireValue.array(wanted).jsonText)])
                    .reduce(into: Set<String>()) { set, row in
                        let code = try row.text("currency_code")
                        let day = String((try row.text("rate_date::text")).prefix(10))
                        set.insert("\(code)|\(day)")
                    }
            }
            for pair in resolved {
                if present.contains("\(pair.currencyCode)|\(pair.rateDate)") { inserted += 1 } else {
                    unresolved += 1
                }
            }
        }

        let stamped =
            await DiagnosticLog.shared.attempt("transaction rate stamps") {
                try await deps.database.run { session in try stampTransactionFxRates(session) }
            } ?? 0

        if inserted > 0 || repaired > 0 {
            state.clearFetchCaches()
        }

        return Result(
            inserted: inserted, missing: unresolved, repaired: repaired, stamped: stamped)
    }

    // MARK: - The one-time repair (`repairHistoricalRatesFromFullHistory`)

    /// Overwrite stored txn-date rates with true ECB full-history values (one-time). Nil when
    /// the repair could not run (offline); 0 when the flag says it already did.
    static func repairHistoricalRates(
        fromFullHistory pairs: [Pair], state: FxHistoricalCache, deps: Deps
    ) async throws -> Int? {
        if try await deps.getRepairFlag() { return 0 }

        let fullByDate = await fetchHistoricalFromEcbFull(state: state, deps: deps)
        if fullByDate.isEmpty { return nil }

        let currencies = orderedUnique(
            pairs.map { normalized($0.currencyCode) }.filter { !$0.isEmpty })
        let storedByKey = try await deps.database.run { session -> [String: Double] in
            try session.rows(
                """
                SELECT currency_code, to_char(rate_date, 'YYYY-MM-DD') AS rate_date, rate_to_eur \
                FROM exchange_rates \
                WHERE currency_code IN (SELECT value FROM json_each(?))
                """,
                [.text(WireValue.array(currencies.map { WireValue.string($0) }).jsonText)])
                .reduce(into: [String: Double]()) { map, row in
                    let code = try row.text("currency_code")
                    let day = try row.text("rate_date")
                    map["\(code):\(day)"] = Double(try row.text("rate_to_eur"))
                }
        }

        var corrections: [(code: String, day: String, rate: Double)] = []
        for pair in pairs {
            let code = normalized(pair.currencyCode)
            guard let dateStr = ExchangeRatesArea.normalizeDateInput(.string(pair.rateDate)),
                !code.isEmpty
            else { continue }

            guard let truth = try ExchangeRatesArea.rateOnOrBefore(fullByDate, currency: code, date: dateStr)
            else { continue }  // currency not published by ECB

            if let stored = storedByKey["\(code):\(dateStr)"],
                abs(stored - truth) <= abs(truth) * 1e-9
            { continue }

            corrections.append((code, dateStr, truth))
        }

        // One transaction, not one durable commit per rate. A failure stores none of them, and
        // the unset flag repeats the repair at the next start.
        if !corrections.isEmpty {
            let repairs = corrections
            try await deps.database.run { session in
                try session.transaction {
                    for (code, day, rate) in repairs { try saveHistoricalRate(session, code, day, rate) }
                }
            }
        }

        try await deps.setRepairFlag()
        return corrections.count
    }

    // MARK: - The stamp (`stampTransactionFxRates`)

    /// Stamp `fx_rate_to_eur` onto manual non-EUR transactions that lack it, using the stored
    /// rate on-or-before the transaction date (at most 7 days back). Source-provenance rows keep
    /// their booked FX evidence and immutable receipts.
    static func stampTransactionFxRates(_ session: BackendSession) throws -> Int {
        try session.write(
            """
            UPDATE portfolio_transactions AS pt \
            SET fx_rate_to_eur = vision_numeric(sub.rate, 20, 10) \
            FROM ( \
               SELECT pt2.id, \
                      (SELECT er.rate_to_eur \
                       FROM exchange_rates er \
                       WHERE er.currency_code = UPPER(pt2.currency) \
                         AND er.rate_date <= pt2.date \
                         AND er.rate_date >= add_days(pt2.date, -7) \
                       ORDER BY er.rate_date DESC \
                       LIMIT 1) AS rate \
               FROM portfolio_transactions pt2 \
               WHERE pt2.fx_rate_to_eur IS NULL \
                 AND pt2.import_batch_id IS NULL \
                 AND pt2.source_record_hash IS NULL \
                 AND pt2.dedup_fingerprint IS NULL \
                 AND pt2.currency IS NOT NULL \
                 AND UPPER(pt2.currency) <> 'EUR' \
            ) AS sub \
            WHERE pt.id = sub.id AND sub.rate IS NOT NULL \
              AND pt.fx_rate_to_eur IS NULL \
              AND pt.import_batch_id IS NULL \
              AND pt.source_record_hash IS NULL \
              AND pt.dedup_fingerprint IS NULL
            """)
    }

    // MARK: - The point lookup (`getRateToEurForDate`)

    /// Point lookup of a currency's rate on a specific day, walking the tiers: exact stored row →
    /// 90-day ECB feed → full ECB history → prior stored row. `saveFetchedHistoricalRate`
    /// persists rates sourced from ECB (default true).
    public static func rateToEur(
        _ currencyCode: String, dateText: String, saveFetchedHistoricalRate: Bool,
        state: FxHistoricalCache, deps: Deps
    ) async throws -> Double? {
        if currencyCode.isEmpty || currencyCode == "EUR" { return 1 }  // lint:allow string-literal-compare the currency code the TypeScript dispatches on
        guard let dateStr = ExchangeRatesArea.normalizeDateInput(.string(dateText)) else {
            return nil
        }

        if let exact = try await deps.database.run({ session in
            try session.row(
                "SELECT rate_to_eur FROM exchange_rates WHERE currency_code = ? AND rate_date = ts_date(?) LIMIT 1",
                [.text(currencyCode), .text(dateStr)]).map { Double(try $0.text("rate_to_eur")) }
        }) { return exact }

        // Recent dates: 90-day ECB feed (small download), on-or-before for weekends.
        let ecbByDate = await fetchHistoricalFromEcb90d(state: state, deps: deps)
        if let recentRate = try ExchangeRatesArea.rateOnOrBefore(ecbByDate, currency: currencyCode, date: dateStr) {
            if saveFetchedHistoricalRate {
                try await deps.database.run { session in
                    try saveHistoricalRate(session, currencyCode, dateStr, recentRate)
                }
            }
            return recentRate
        }

        // Older dates: full ECB history (back to 1999). Cached for 24h, and every resolved rate
        // is persisted, so the big download happens at most rarely.
        let fullByDate = await fetchHistoricalFromEcbFull(state: state, deps: deps)
        if let historicalRate = try ExchangeRatesArea.rateOnOrBefore(
            fullByDate, currency: currencyCode, date: dateStr)
        {
            if saveFetchedHistoricalRate {
                try await deps.database.run { session in
                    try saveHistoricalRate(session, currencyCode, dateStr, historicalRate)
                }
            }
            return historicalRate
        }

        // Last resort (e.g. non-ECB currencies): last stored quote on or before the date.
        return try await deps.database.run { session in
            try session.row(
                """
                SELECT rate_to_eur FROM exchange_rates WHERE currency_code = ? \
                AND rate_date <= ts_date(?) ORDER BY rate_date DESC LIMIT 1
                """,
                [.text(currencyCode), .text(dateStr)])
                .flatMap { Double(try $0.text("rate_to_eur")) }
        }
    }

    // MARK: - The set-based resolver (`getUnindexedRatesToEurForDates`)

    /// Resolve currency/date pairs with no prior stored quote from the ECB feeds. Both feeds are
    /// loaded at most once, all dates are resolved in memory, and successful points are persisted
    /// with one set-based statement. The answer keeps the pairs' order, as the TypeScript's Map
    /// insertion order does.
    public static func unindexedRatesToEur(
        datesByCurrency: [(currency: String, dates: [String])], saveFetchedHistoricalRates: Bool,
        state: FxHistoricalCache, deps: Deps
    ) async throws -> [(key: String, rate: Double)] {
        var pairs: [(currency: String, date: String)] = []
        for entry in datesByCurrency {
            let currency = normalized(entry.currency)
            if currency.isEmpty || currency == "EUR" { continue }  // lint:allow string-literal-compare the currency code the resolver skips
            for date in orderedUnique(entry.dates) {
                if let day = ExchangeRatesArea.normalizeDateInput(.string(date)) {
                    pairs.append((currency, day))
                }
            }
        }
        if pairs.isEmpty { return [] }

        var resolved: [(key: String, rate: Double)] = []
        var unresolved: [(currency: String, date: String)] = []
        let recentByDate = await fetchHistoricalFromEcb90d(state: state, deps: deps)
        for pair in pairs {
            if let rate = try ExchangeRatesArea.rateOnOrBefore(
                recentByDate, currency: pair.currency, date: pair.date)
            {
                resolved.append(("\(pair.currency):\(pair.date)", rate))
            } else {
                unresolved.append(pair)
            }
        }

        if !unresolved.isEmpty {
            let fullByDate = await fetchHistoricalFromEcbFull(state: state, deps: deps)
            for pair in unresolved {
                if let rate = try ExchangeRatesArea.rateOnOrBefore(
                    fullByDate, currency: pair.currency, date: pair.date)
                {
                    resolved.append(("\(pair.currency):\(pair.date)", rate))
                }
            }
        }

        if saveFetchedHistoricalRates && !resolved.isEmpty {
            // One JSON array of [currency, rate, date] triples. The rate travels as its
            // JavaScript text (what node-postgres sent) and is stored through vision_numeric()
            // at the column's NUMERIC(20,10); `WHERE true` keeps SQLite from reading ON
            // CONFLICT as a join constraint of the SELECT.
            let fetched = resolved.map { entry -> WireValue in
                let key = entry.key
                let separator = key.firstIndex(of: ":") ?? key.index(before: key.endIndex)
                return .array([
                    .string(String(key[key.startIndex..<separator])),
                    .string(SQLArguments.wireText(entry.rate)),
                    .string(String(key[key.index(after: separator)...])),
                ])
            }
            try await deps.database.run { session in
                _ = try session.rows(
                    """
                    INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest) \
                    SELECT f.value ->> 0, vision_numeric(f.value ->> 1, 20, 10), ts_date(f.value ->> 2), 0 \
                    FROM json_each(?) AS f WHERE true \
                    ON CONFLICT (currency_code, rate_date) \
                    DO UPDATE SET rate_to_eur = excluded.rate_to_eur, updated_at = now()
                    """,
                    [.text(WireValue.array(fetched).jsonText)])
            }
        }

        return resolved
    }

    // MARK: - The upsert (`saveHistoricalRate`)

    /// Upsert one historical (non-latest) rate row. `vision_numeric` is the write plugin's
    /// decimal canonicalisation, so the NUMERIC(20,10) column holds the same text the
    /// TypeScript stores.
    static func saveHistoricalRate(
        _ session: BackendSession, _ currencyCode: String, _ dateStr: String, _ rateToEur: Double
    ) throws {
        _ = try session.rows(
            """
            INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest) \
            VALUES (?, vision_numeric(?, 20, 10), ts_date(?), 0) \
            ON CONFLICT (currency_code, rate_date) DO UPDATE SET \
            rate_to_eur = excluded.rate_to_eur, updated_at = NOW()
            """,
            [.text(currencyCode), .text(SQLArguments.wireText(rateToEur)), .text(dateStr)])
    }

    // MARK: - The ECB feeds (`fetchHistoricalFromEcb90d` / `fetchHistoricalFromEcbFull`)

    /// The last ~90 days of ECB reference rates, memoised for `cacheLifetimeMs`. An empty map
    /// when the feed is unreachable.
    static func fetchHistoricalFromEcb90d(state: FxHistoricalCache, deps: Deps) async -> WireObject {
        if let cached = state.history90d, deps.now() - cached.timestamp < cacheLifetimeMs {
            return cached.byDate
        }
        do {
            try await deps.networkAllowed()
            guard let url = URL(string: history90dUrl) else { return WireObject() }
            let response = try await deps.fetcher.get(url, timeout: 8)
            guard response.ok else { return WireObject() }
            let byDate = ExchangeRatesArea.parseEcbHistoricalXml(response.text)
            state.setHistory90d(byDate, timestamp: deps.now())
            return byDate
        } catch {
            return WireObject()
        }
    }

    /// The full ECB reference-rate history (daily, back to 1999), memoised for
    /// `cacheLifetimeMs` and idle-evicted. An empty map when the feed is unreachable.
    static func fetchHistoricalFromEcbFull(state: FxHistoricalCache, deps: Deps) async -> WireObject {
        if let cached = state.historyFull, deps.now() - cached.timestamp < cacheLifetimeMs {
            state.touchFullCache()  // touch: keep a live cache from being evicted
            return cached.byDate
        }
        do {
            try await deps.networkAllowed()
            guard let url = URL(string: historyFullUrl) else { return WireObject() }
            let response = try await deps.fetcher.get(url, timeout: 30)
            guard response.ok else { return WireObject() }
            let byDate = ExchangeRatesArea.parseEcbHistoricalXml(response.text)
            if !byDate.isEmpty {
                state.setHistoryFull(byDate, timestamp: deps.now())
            }
            return byDate
        } catch {
            return WireObject()
        }
    }

    // MARK: - Helpers

    /// `(code || "").toUpperCase().trim()`.
    static func normalized(_ code: String) -> String {
        TextWhitespace.trim(code).uppercased()
    }

    /// `[...new Set(items)]`.
    static func orderedUnique(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for item in items where !seen.contains(item) {
            seen.insert(item)
            out.append(item)
        }
        return out
    }
}

/// The rate fetcher's module-level caches: the memoised 90-day and full ECB feeds, and the
/// full history's idle-eviction timer. One instance lives as long as the backend does.
public final class FxHistoricalCache: Sendable {
    private struct State {
        var history90d: (byDate: WireObject, timestamp: Double)?
        var historyFull: (byDate: WireObject, timestamp: Double)?
        var fullEviction: Task<Void, Never>?
    }

    private let lock = Mutex<State>(.init())

    public init() {}

    var history90d: (byDate: WireObject, timestamp: Double)? {
        lock.withLock { $0.history90d }
    }

    var historyFull: (byDate: WireObject, timestamp: Double)? {
        lock.withLock { $0.historyFull }
    }

    func setHistory90d(_ byDate: WireObject, timestamp: Double) {
        lock.withLock { $0.history90d = (byDate, timestamp) }
    }

    /// Populate the full cache and arm the idle eviction, cancelling the timer it replaces.
    func setHistoryFull(_ byDate: WireObject, timestamp: Double) {
        lock.withLock { state in
            state.historyFull = (byDate, timestamp)
            state.fullEviction?.cancel()
            state.fullEviction = Task<Void, Never> { [weak self] in
                if (try? await Task.sleep(
                    nanoseconds: UInt64(FxBackfill.fullCacheIdleMs * 1_000_000))) != nil
                {
                    self?.lock.withLock { inner in
                        inner.historyFull = nil
                        inner.fullEviction = nil
                    }
                }
            }
        }
    }

    /// `scheduleHistoricalFullEviction()` on a cache hit: the timer restarts, so an actively
    /// used cache lives as long as it is being used.
    func touchFullCache() {
        setHistoryFull(historyFull?.byDate ?? WireObject(), timestamp: historyFull?.timestamp ?? 0)
    }

    /// `clearHistoricalCache()`.
    public func clearFetchCaches() {
        lock.withLock { state in
            state.history90d = nil
            state.historyFull = nil
            state.fullEviction?.cancel()
            state.fullEviction = nil
        }
    }
}

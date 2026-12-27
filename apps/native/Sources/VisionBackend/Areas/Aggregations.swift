import Foundation
import VisionNativeCore

/// `routes/aggregations.ts` and the calc modules of `services/calculations/aggregation/`: the
/// canonical aggregation routes (ADR-010), each answering `{ data, meta }` inside the unified
/// envelope, with `meta.source` as the TypeScript labelled the request (`mv` or `live`); every answer
/// is computed from the ledger (ADR-297). The Bun caches over these reads (`bankBalancesResponseCache` and friends of
/// `services/info/cache.ts`) port as the response caches of ADR-273: a hit needs its TTL unexpired
/// and the write stamp unchanged, so an answer is reused only while the same data holds.
enum AggregationsArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, caches: BackendResponseCaches? = nil
    ) {
        backend.serve(OpenAPIOperations.GetBankBalances.self) { request in
            try await database.run { session in
                try AggregationsArea.bankBalances(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetMonthlySummary.self) { request in
            try await database.run { session in
                try AggregationsArea.monthlySummary(session, request: request)
            }
        }
        backend.serve(OpenAPIOperations.GetAverageVsCurrent.self) { request in
            try await database.run { session in
                try AggregationsArea.averageVsCurrent(session, request: request)
            }
        }
        backend.serve(OpenAPIOperations.GetRecipientInsights.self) { request in
            try await database.run { session in
                try AggregationsArea.recipientInsights(session, request: request)
            }
        }
        backend.serve(OpenAPIOperations.GetCategoryPivot.self) { request in
            try await database.run { session in
                try AggregationsArea.categoryPivot(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetRecipientByYear.self) { request in
            try await database.run { session in
                try AggregationsArea.recipientByYear(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetRecipientPivot.self) { request in
            try await database.run { session in
                try AggregationsArea.recipientPivot(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetTagPivot.self) { request in
            try await database.run { session in
                try AggregationsArea.tagPivot(session, request: request, caches: caches)
            }
        }
    }

    // MARK: - Query parameters

    /// `getTargetCurrency` of `routes/info/_queryParams.ts`: `currency`, else its
    /// `target_currency` alias, upper-cased and trimmed — EUR when absent, empty or malformed.
    /// The route reads the raw query value, so a repeated key (an array, comma-joined by
    /// `looseText`) falls back to EUR instead of answering a 400.
    static func targetCurrency(_ request: InProcessRequest) -> String {  // lint:allow raw-currency the normalized target currency of the route
        let raw = request.query("currency") ?? request.query("target_currency")
        guard let raw, !raw.isEmpty else { return "EUR" }
        let text = TextWhitespace.trim(raw.uppercased())
        return AccountsArea.isCurrencyCode(text) ? text : "EUR"
    }

    /// `new Date().toISOString()` on the session clock: milliseconds, `Z`.
    static func computedAt(_ session: BackendSession) throws -> String {
        let canonical = try SQLTimestamps.formatInstant(session.currentInstant())
        return SQLRow.isoMilliseconds(fromCanonical: canonical) ?? canonical
    }

    /// What an aggregation answers with: the payload the screens hold inside its `{ data, meta }`.
    typealias Enveloped<Value: Decodable & Equatable & Sendable> = Answer<AggregationEnvelope<Value>>

    /// The response envelope `res.ok({ data, meta })` of every aggregations route, with its own
    /// `meta.source` (`buildEnvelope`).
    static func envelope<Value>(
        _ session: BackendSession, _ value: Value, source: String = "live", computedAt cached: String? = nil,
        data: @escaping @autoclosure @Sendable () throws -> WireObject
    ) throws -> Enveloped<Value> {
        let computed = try cached ?? computedAt(session)
        return Answer(
            value: AggregationEnvelope(data: value),
            data: envelope(try data(), source: source, computedAt: computed))
    }

    /// The envelope of an answer that is a stored JSON document: the forecast payload, which
    /// the forecast tables keep as JSON (ADR-292).
    static func envelope(
        _ session: BackendSession, document: WireObject, source: String, computedAt cached: String?
    ) throws -> HandlerResult {
        HandlerResult(data: envelope(document, source: source, computedAt: try cached ?? computedAt(session)))
    }

    private static func envelope(_ data: WireObject, source: String, computedAt: String) -> JSONValue {
        WireValue.object(WireObject([
            ("data", .object(data)),
            ("meta", .object(WireObject([
                ("computedAt", .string(computedAt)),
                ("source", .string(source)),  // lint:allow string-literal-compare buildEnvelope's source labels
            ]))),
        ])).envelopeValue
    }

    // MARK: - GET /api/aggregations/bank-balances

    /// One partition of the current-balance query (`bankBalanceRowSchema`).
    struct BankPartRow {
        let accountId: AccountID
        let bankAccount: String
        let displayName: String?
        let currency: String
        let balance: PrecisionDecimal
        let statementBalances: [(currency: String, balance: Double, date: String)]
        let accountCurrency: String  // lint:allow raw-currency the stored account currency column
        let anchorDate: String?
        let postAnchorCount: String?
        let transactionCount: Int64
        let firstTransaction: String?
        let lastTransaction: String?
        let date: String
    }

    /// One account while the partitions fold (`accountsByName` of `getBankBalances`).
    struct BankAccountEntry {
        var accountId: AccountID
        var bankAccount: String
        var displayName: String
        var balance: PrecisionDecimal = .zero
        var parts: [AccountsArea.Partition] = []
        var statementBalances: [(currency: String, balance: Double, date: String)] = []
        var accountCurrency: String  // lint:allow raw-currency the stored account currency column
        var anchorDate: String?
        /// `parseInt(…, 10)` results, numbers as in the Bun route.
        var postAnchorCount: Double?
        var transactionCount: Double
        var firstTransaction: String?
        var lastTransaction: String?
        var unconvertedCurrencies: [String] = []
        var drift: Double?

        /// The account as the screens hold it.
        var screenValue: HomeBankBalances.Account {
            get throws {
                // Only accounts with transactions are listed, so each has a last one.
                guard let lastTransaction else { throw ScreenValue.refused(bankAccount) }
                return .init(
                    account_id: accountId, bank_account: bankAccount, display_name: displayName,
                    balance: try ScreenValue.decimal(balance), drift: try ScreenValue.decimal(ifPresent: drift),
                    anchor_date: anchorDate, post_anchor_count: try postAnchorCount.map { try ScreenValue.integer($0) },
                    transaction_count: try ScreenValue.integer(transactionCount), last_transaction: lastTransaction)
            }
        }

        var json: WireValue {
            var json = WireObject([
                ("account_id", .int(accountId.rawValue)),
                ("bank_account", .string(bankAccount)),
                ("display_name", .string(displayName)),
                ("balance", ForecastJSON.number(balance.toNumber)),
                ("transaction_count", .number(transactionCount)),
                ("first_transaction", firstTransaction.map(WireValue.string) ?? .null),
                ("last_transaction", lastTransaction.map(WireValue.string) ?? .null),
                ("unconverted_currencies", .array(unconvertedCurrencies.map(WireValue.string))),
            ])
            if let anchorDate { json["anchor_date"] = .string(anchorDate) }
            if let postAnchorCount { json["post_anchor_count"] = .number(postAnchorCount) }
            if let drift { json["drift"] = ForecastJSON.number(drift) }
            return .object(json)
        }
    }

    /// `statementPartition` of `accountBalanceSql.ts` over the raw partition rows: the account's
    /// own currency (both sides upper-cased), else the only partition that is not zero at cents,
    /// else zero in the account's currency.
    static func statementPartition(_ parts: [AccountsArea.Partition], accountCurrency: String) -> AccountsArea.Partition {  // lint:allow raw-currency the stored account currency column
        let want = AccountsArea.storedCurrencyCode(accountCurrency)
        let list = parts.map { AccountsArea.Partition(currency: AccountsArea.storedCurrencyCode($0.currency), balance: $0.balance) }
        if let own = list.first(where: { $0.currency == want }) { return own }
        let funded = list.filter { !$0.balance.toDecimalPlaces(2, .halfEven).isZero }
        if funded.count == 1 { return funded[0] }
        return AccountsArea.Partition(currency: want, balance: .zero)
    }

    /// `convertRowsToEur` with `useHistoricalRatesByDate`: the rate on or before the row's day
    /// from the stored history, else the latest stored rate, never a constant; a missing or zero
    /// rate leaves the amount unconverted. The arithmetic is the JavaScript `(amount * from) / to`
    /// on doubles.
    struct RateConverter {
        let target: String
        let latest: [String: Double]
        var index: [String: [(day: String, rate: Double)]] = [:]

        init(_ session: BackendSession, target: String, currencies: [String]) throws {
            self.target = AccountsArea.storedCurrencyCode(target)
            var latest: [String: Double] = [:]
            for (currency, rate) in try AccountsArea.latestRatesToEur(session) { latest[currency] = rate.toNumber }
            self.latest = latest
            let wanted = Set(currencies.map { AccountsArea.storedCurrencyCode($0) } + [self.target]).filter { $0 != "EUR" }
            if !wanted.isEmpty {
                self.index = try PricesArea.historicalRateIndex(session, currencies: wanted.sorted())
            }
        }

        /// `resolveRateWithFallback`: EUR is the index's base at 1.
        func rate(_ currency: String, _ day: String) -> Double? {
            if currency == "EUR" { return 1 }  // lint:allow string-literal-compare the fixed base currency of the FX index
            return PricesArea.findRate(index, currency, day) ?? latest[currency]
        }

        /// `amount_eur`, or nil when no stored rate converts the amount.
        func convert(_ amount: Double, from currency: String, on day: String) -> Double? {
            let from = AccountsArea.storedCurrencyCode(currency)
            let to = target
            if from == to { return amount }
            guard let fromRate = rate(from, day), fromRate != 0,
                let toRate = rate(to, day), toRate != 0
            else { return nil }
            return (amount * fromRate) / toRate
        }
    }

    /// `getBankBalances` (`repositories/infoRepositoryBanks.ts`): the current balance per
    /// non-liability, in-net-worth bank account with ledger activity (holdings-only wallets and
    /// crypto exchanges excluded, ADR-108), from the same anchor+delta laterals as the accounts
    /// hub, plus the daily balance history of the last 12 months, where a closed account counts
    /// until its closing day (ADR-288). Each currency partition converts
    /// at the rate of the day it represents (the headline at today); a partition without a stored
    /// rate is left out of the balances and the history and counted as unconverted.
    static func bankBalances(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil,
        includeHistory: Bool = true
    ) throws -> Enveloped<HomeBankBalances> {
        try bankBalances(session, target: targetCurrency(request), caches: caches, includeHistory: includeHistory)
    }

    /// The day of `today` twelve months back through `today`.
    private static func lastTwelveMonths(through today: String) throws -> [String] {
        let end = try SQLTimestamps.parseDate(today)
        var day = try SQLTimestamps.addMonths(end, -12)
        var days: [String] = []
        while SQLTimestamps.diffDays(end, day) >= 0 {
            days.append(SQLTimestamps.formatDate(day))
            day = try SQLTimestamps.addDays(day, 1)
        }
        return days
    }

    /// The day-end balances of the bank accounts the balances list shows, by account and currency.
    private static func bankBalanceHistory(
        _ session: BackendSession, days: [String]
    ) throws -> [(bankAccount: String, balances: LedgerBalances.DailyBalances)] {
        guard let first = days.first, let last = days.last else { return [] }
        var names: [AccountID: String] = [:]
        var closingDays: [AccountID: String?] = [:]
        for row in try session.rows(
            """
            SELECT a.id, a.name, \(AccountBalanceSQL.closingDay("a")) AS closing_day FROM accounts a
            WHERE a.type <> 'liability' AND a.type NOT IN ('crypto_exchange', 'wallet')
              AND \(AccountBalanceSQL.countsInHistory("a"))
            """)
        {
            let id = AccountID(rawValue: try row.integerId("id"))
            names[id] = try row.text("name")
            closingDays[id] = .some(try row.optionalText("closing_day"))
        }
        return try LedgerBalances.daily(session, accounts: closingDays, from: first, through: last).map {
            ($0.partition.account.flatMap { names[$0] } ?? "", $0)
        }
    }

    /// The bank balances over a typed target currency (ADR-276): the native service passes
    /// the code directly; the parity envelope keeps the query parse above. The PDF report shows
    /// only the current balances, so it reads no history (consolidated-95 #52).
    static func bankBalances(
        _ session: BackendSession, target: String, caches: BackendResponseCaches? = nil,  // lint:allow raw-currency the normalized target currency of the route
        includeHistory: Bool = true
    ) throws -> Enveloped<HomeBankBalances> {
        let build = { () throws -> Enveloped<HomeBankBalances> in
            let todayYmd = session.today()
            let asOf = "'\(todayYmd)'"
            let holdingsOnly = "'crypto_exchange', 'wallet'"

            let latestRows = try session.rows(
                """
                SELECT a.id AS account_id,
                       a.name AS bank_account,
                       COALESCE(a.display_name, a.name) AS display_name,
                       bal.currency,
                       bal.balance,
                       COALESCE((
                         SELECT json_group_array(json_object(
                                  'currency', s.currency,
                                  'balance', json(s.balance),
                                  'balance_date', to_char(s.balance_date, 'YYYY-MM-DD')
                                ))
                           FROM (
                             SELECT s0.currency, s0.balance, s0.balance_date
                               FROM account_statement_balances s0
                              WHERE s0.account_id = a.id
                              ORDER BY s0.currency
                           ) s
                       ), '[]') AS statement_balances,
                       COALESCE(a.currency, 'EUR') AS account_currency,
                       lb.anchor_date,
                       lb.post_anchor_count AS post_anchor_count,
                       to_char(\(asOf), 'YYYY-MM-DD') AS date,
                       tx.transaction_count AS transaction_count,
                       tx.first_transaction AS first_transaction,
                       tx.last_transaction AS last_transaction
                FROM accounts a
                \(AccountBalanceSQL.provenanceJoin(asOfDate: asOf))
                \(AccountBalanceSQL.balancePartitionsJoin(asOfDate: asOf))
                JOIN (
                  SELECT tx_acc.id AS tx_account_id,
                         (SELECT COUNT(*) FROM transactions t
                           WHERE t.account_id = tx_acc.id AND t.is_active = 1) AS transaction_count,
                         (SELECT MIN(t.date) FROM transactions t
                           WHERE t.account_id = tx_acc.id AND t.is_active = 1) AS first_transaction,
                         (SELECT MAX(t.date) FROM transactions t
                           WHERE t.account_id = tx_acc.id AND t.is_active = 1) AS last_transaction
                  FROM accounts tx_acc
                ) tx ON tx.tx_account_id = a.id
                WHERE a.type <> 'liability'
                  AND a.type NOT IN (\(holdingsOnly))
                  AND \(AccountBalanceSQL.countsNow("a"))
                  AND tx.transaction_count > 0
                ORDER BY a.name, bal.currency
                """)

            let days = includeHistory ? try lastTwelveMonths(through: todayYmd) : []
            let dailyBalances = try includeHistory ? bankBalanceHistory(session, days: days) : []

            let parts = try latestRows.map { row -> BankPartRow in
                BankPartRow(
                    accountId: AccountID(rawValue: try row.integerId("account_id")),
                    bankAccount: try row.text("bank_account"),
                    displayName: try row.optionalText("display_name"),
                    currency: (try row.optionalText("currency")).map { $0.isEmpty ? "EUR" : $0 } ?? "EUR",
                    balance: PortfolioSummaryResponse.decimal(try row.optionalText("balance")),
                    statementBalances: try statementBalances(try row.optionalText("statement_balances")),
                    accountCurrency: try row.text("account_currency"),
                    anchorDate: try row.optionalText("anchor_date"),
                    postAnchorCount: try row.optionalText("post_anchor_count"),
                    transactionCount: try row.int64("transaction_count"),
                    firstTransaction: try row.optionalText("first_transaction"),
                    lastTransaction: try row.optionalText("last_transaction"),
                    date: try row.text("date"))
            }

            // `batchConvertGroupsWithHistoricalRateFallback`: the current partitions anchor on the
            // query's `date` (today), the history rows carry none and fall back to `day`.
            let converter = try RateConverter(
                session, target: target,
                currencies: parts.map { $0.currency } + dailyBalances.map { $0.balances.partition.currency })

            var converted: [AccountID: [String: Double]] = [:]
            var unconverted = (count: 0, currencies: Set<String>())
            for part in parts {
                let amount = part.balance.toNumber
                if let value = converter.convert(amount, from: part.currency, on: part.date) {
                    converted[part.accountId, default: [:]][part.currency] = value
                }
            }

            // One entry per account: every partition keeps the account in the list, only the
            // converted partitions add to its balance.
            var accounts: [BankAccountEntry] = []
            var accountsByName: [String: Int] = [:]
            var balances: [Int: PrecisionDecimal] = [:]
            for part in parts {
                let index: Int
                if let known = accountsByName[part.bankAccount] {
                    index = known
                } else {
                    index = accounts.count
                    accountsByName[part.bankAccount] = index
                    let displayName = part.displayName ?? ""
                    accounts.append(BankAccountEntry(
                        accountId: part.accountId,
                        bankAccount: part.bankAccount,
                        displayName: displayName.isEmpty ? part.bankAccount : displayName,
                        statementBalances: part.statementBalances,
                        accountCurrency: part.accountCurrency,
                        anchorDate: part.anchorDate,
                        postAnchorCount: part.postAnchorCount.flatMap { IntegralDouble.parse($0) },
                        transactionCount: Double(part.transactionCount),
                        firstTransaction: part.firstTransaction,
                        lastTransaction: part.lastTransaction))
                }
                accounts[index].parts.append(AccountsArea.Partition(currency: part.currency, balance: part.balance))
                if let amount = converted[part.accountId]?[part.currency] {
                    balances[index] = (balances[index] ?? PrecisionDecimal.zero).plus(PortfolioSummaryResponse.decimal(amount))
                } else if !part.balance.isZero {
                    unconverted.count += 1
                    unconverted.currencies.insert(AccountsArea.storedCurrencyCode(part.currency))
                    accounts[index].unconvertedCurrencies.append(AccountsArea.storedCurrencyCode(part.currency))
                }
            }
            for index in accounts.indices {
                accounts[index].balance = balances[index] ?? PrecisionDecimal.zero
            }

            var totalNetPosition = PrecisionDecimal.zero
            for index in accounts.indices {
                accounts[index].balance = PortfolioSummaryResponse.decimal(PortfolioSummaryResponse.round(accounts[index].balance))
                let base = statementPartition(accounts[index].parts, accountCurrency: accounts[index].accountCurrency)
                let statement = accounts[index].statementBalances.first { $0.currency == base.currency }?.balance
                accounts[index].drift = statement.map { value in
                    PortfolioSummaryResponse.round(PortfolioSummaryResponse.decimal(value).minus(base.balance))
                }
                totalNetPosition = totalNetPosition.plus(accounts[index].balance)
            }

            // The history: one converted point per (account, day), the multi-currency partitions
            // summed after conversion.
            var sumsByAccount: [String: [PrecisionDecimal?]] = [:]
            for (bankAccount, balances) in dailyBalances where !bankAccount.isEmpty {
                var sums = sumsByAccount[bankAccount] ?? Array(repeating: nil, count: days.count)
                var next = 0
                var amount: Double?
                var converted: (value: Double, decimal: PrecisionDecimal)?
                for (index, day) in days.enumerated() {
                    if let closingDay = balances.closingDay, day >= closingDay { break }
                    while next < balances.changes.count, balances.changes[next].day <= day {
                        amount = PortfolioSummaryResponse.decimal(balances.changes[next].balance.description).toNumber
                        next += 1
                    }
                    guard let amount,
                        let value = converter.convert(amount, from: balances.partition.currency, on: day)
                    else { continue }
                    // The same balance at the same rate, on most days.
                    if converted?.value != value { converted = (value, PortfolioSummaryResponse.decimal(value)) }
                    sums[index] = (sums[index] ?? .zero).plus(converted?.decimal ?? .zero)
                }
                sumsByAccount[bankAccount] = sums
            }

            var history: [String: [HomeBankBalances.Point]] = [:]
            var totals = [PrecisionDecimal?](repeating: nil, count: days.count)
            for (bankAccount, sums) in sumsByAccount {
                var points: [HomeBankBalances.Point] = []
                for (index, sum) in sums.enumerated() {
                    guard let sum else { continue }
                    let balance = PortfolioSummaryResponse.round(sum)
                    totals[index] = (totals[index] ?? .zero).plus(PortfolioSummaryResponse.decimal(balance))
                    points.append(.init(date: days[index], balance: try ScreenValue.decimal(balance)))
                }
                if !points.isEmpty { history[bankAccount] = points }
            }

            let totalHistory = try zip(days, totals).compactMap { day, total in
                try total.map {
                    HomeBankBalances.Point(date: day, balance: try ScreenValue.decimal(PortfolioSummaryResponse.round($0)))
                }
            }

            let unconvertedCurrencies = unconverted.currencies.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            let answer = HomeBankBalances(
                accounts: try accounts.map { try $0.screenValue },
                total_net_position: try ScreenValue.decimal(PortfolioSummaryResponse.round(totalNetPosition)),
                history: history, total_history: totalHistory, unconverted_count: unconverted.count)
            let entries = accounts
            return try envelope(
                session, answer, data: answer.wire(entries, unconvertedCurrencies: unconvertedCurrencies))
        }
        guard let caches else { return try build() }
        return try caches.bankBalances.resolve(
            key: includeHistory ? target : "current:\(target)", ttlMs: 60_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    /// The `statement_balances` JSON: `[{ currency, balance, balance_date }]`, the balance a JSON
    /// number (`json()` of the NUMERIC column).
    static func statementBalances(_ text: String?) throws -> [(currency: String, balance: Double, date: String)] {
        guard let text, case .array(let items)? = WireValue.parse(text) else { return [] }
        var readings: [(currency: String, balance: Double, date: String)] = []
        for item in items {
            guard let object = item.objectValue,
                let currency = object["currency"]?.stringValue,
                let date = object["balance_date"]?.stringValue
            else { continue }
            let balance: Double
            switch object["balance"] {
            case .number(let value): balance = value
            default: balance = 0
            }
            readings.append((currency, balance, date))
        }
        return readings
    }
}

extension HomeBankBalances {
    /// The route's payload, whose accounts carry more than the screens show.
    fileprivate func wire(
        _ accounts: [AggregationsArea.BankAccountEntry], unconvertedCurrencies: [String]
    ) -> WireObject {
        func points(_ points: [Point]) -> WireValue {
            .array(points.map { point in
                .object(WireObject([
                    ("date", .string(point.date)), ("balance", .decimal(point.balance)),
                ]))
            })
        }
        return WireObject([
            ("accounts", .array(accounts.map(\.json))),
            ("total_net_position", .decimal(total_net_position)),
            ("history", .object(WireObject(history.map { ($0.key, points($0.value)) }))),
            ("total_history", points(total_history)),
            ("unconverted_count", .int(unconvertedCount)),
            ("unconverted_currencies", .array(unconvertedCurrencies.map(WireValue.string))),
        ])
    }
}

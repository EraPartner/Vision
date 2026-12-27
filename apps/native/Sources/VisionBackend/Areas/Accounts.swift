import Foundation
import VisionNativeCore

/// An `accounts` row (`accountRowSchema` of `database/rowSchemas.ts`).
struct AccountRow: Equatable, Sendable {
    /// `COLUMN_LIST` of `accountRepository.ts`, in its order.
    static let columns = """
        id, name, display_name, institution, currency, type, liquidity_class, spendable, in_net_worth, \
        tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active, closed_at, \
        created_at, updated_at
        """

    let id: AccountID
    let name: String
    let displayName: String?
    let institution: String?
    let currency: String
    let type: String
    let liquidityClass: String
    let spendable: Bool
    let inNetWorth: Bool
    let taxWrapper: String
    let owner: String
    let multiCurrencyCash: Bool
    let hasCashSleeve: Bool
    let fundingAccountId: AccountID?
    let isActive: Bool
    let closedAt: Instant?
    let createdAt: Instant
    let updatedAt: Instant

    init(_ row: SQLRow) throws {
        id = AccountID(rawValue: try row.integerId("id"))
        name = try row.text("name")
        displayName = try row.optionalText("display_name")
        institution = try row.optionalText("institution")
        currency = try row.text("currency")
        type = try row.text("type")
        liquidityClass = try row.text("liquidity_class")
        spendable = try row.bool("spendable")
        inNetWorth = try row.bool("in_net_worth")
        taxWrapper = try row.text("tax_wrapper")
        owner = try row.text("owner")
        multiCurrencyCash = try row.bool("multi_currency_cash")
        hasCashSleeve = try row.bool("has_cash_sleeve")
        if try row.optionalInt64("funding_account_id") != nil {
            fundingAccountId = AccountID(rawValue: try row.integerId("funding_account_id"))
        } else {
            fundingAccountId = nil
        }
        isActive = try row.bool("is_active")
        if try row.optionalText("closed_at") != nil {
            closedAt = try row.instant("closed_at")
        } else {
            closedAt = nil
        }
        createdAt = try row.instant("created_at")
        updatedAt = try row.instant("updated_at")
    }

    /// The row as `res.json` writes it.
    var json: [String: JSONValue] {
        [
            "id": .int(id.rawValue), "name": .string(name), "display_name": displayName.map(JSONValue.string) ?? .null,
            "institution": institution.map(JSONValue.string) ?? .null, "currency": .string(currency),
            "type": .string(type), "liquidity_class": .string(liquidityClass), "spendable": .bool(spendable),
            "in_net_worth": .bool(inNetWorth), "tax_wrapper": .string(taxWrapper), "owner": .string(owner),
            "multi_currency_cash": .bool(multiCurrencyCash), "has_cash_sleeve": .bool(hasCashSleeve),
            "funding_account_id": fundingAccountId.map { JSONValue.int($0.rawValue) } ?? .null, "is_active": .bool(isActive),
            "closed_at": closedAt.map { JSONValue.string($0.text) } ?? .null, "created_at": .string(createdAt.text),
            "updated_at": .string(updatedAt.text),
        ]
    }

    /// The fields of `OpenAPI.Account` the wire leaves out when they are empty.
    static let optionalFields: Set = [
        "statement_balances", "computed_balance", "balance_parts", "balance_incomplete", "unconverted_currencies",
        "reconcilable_balance", "reconcilable_currency", "anchor_date", "post_anchor_count", "anchored_currencies",
        "has_transactions", "limit", "offset",
    ]

    /// What the list adds to a row.
    struct Listed {
        let anchorDate: String?
        let postAnchorCount: Double?
        let anchoredCurrencies: [String]?
        let hasTransactions: Bool
        let statements: [AccountsArea.Statement]
        let computedBalance: Double
        let parts: [AccountsArea.Partition]
        let unconverted: [String]
        let base: AccountsArea.Partition
        let baseBalance: Double
        let drift: Double?
    }

    /// The row as the screens hold it.
    func screenValue(_ listed: Listed? = nil) throws -> OpenAPI.Account {
        OpenAPI.Account(
            id: id, name: name, displayName: displayName, institution: institution,
            currency: try ScreenValue.currency(currency), type: .init(rawValue: type),
            liquidityClass: .init(rawValue: liquidityClass), spendable: spendable, inNetWorth: inNetWorth,
            taxWrapper: .init(rawValue: taxWrapper), owner: .init(rawValue: owner), multiCurrencyCash: multiCurrencyCash,
            hasCashSleeve: hasCashSleeve, fundingAccountId: fundingAccountId,
            statementBalances: try listed?.statements.map {
                .init(
                    currency: try ScreenValue.currency($0.currency), balance: try ScreenValue.decimal($0.balance),
                    balanceDate: try ScreenValue.day($0.date))
            },
            computedBalance: try ScreenValue.decimal(ifPresent: listed?.computedBalance),
            balanceParts: try listed?.parts.map {
                .init(currency: try ScreenValue.currency($0.currency), balance: try ScreenValue.decimal($0.balance.toNumber))
            },
            balanceIncomplete: listed.map { !$0.unconverted.isEmpty },
            unconvertedCurrencies: try listed?.unconverted.map { try ScreenValue.currency($0) },
            reconcilableBalance: try ScreenValue.decimal(ifPresent: listed?.baseBalance),
            reconcilableCurrency: try ScreenValue.currency(ifPresent: listed?.base.currency),
            drift: try ScreenValue.decimal(ifPresent: listed?.drift), anchorDate: try ScreenValue.day(ifPresent: listed?.anchorDate),
            postAnchorCount: try listed?.postAnchorCount.map { try ScreenValue.integer($0) },
            anchoredCurrencies: try listed?.anchoredCurrencies?.map { try ScreenValue.currency($0) },
            hasTransactions: listed?.hasTransactions, isActive: isActive, closedAt: closedAt, createdAt: createdAt,
            updatedAt: updatedAt)
    }
}

/// `routes/accounts.ts`, `services/accountService.ts` and `repositories/accountRepository.ts` for
/// the list, the hub totals, and the create, update and delete of one account. The other account
/// operations (close, merge, opening balance, statement balances, reconcile) stay on Bun.
///
/// The Bun caches over `accounts` are the `/api/info` response caches, which the TypeScript
/// writes clear with `invalidatePortfolioCaches`: they re-validate on `PRAGMA data_version`
/// (ADR-270 decision 4), so a write here clears them too.
enum AccountsArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, followUps: LedgerFollowUps
    ) {
        backend.serve(OpenAPIOperations.GetAccounts.self) { request in
            let active = QueryInput.activeOrAll(request.query("active"))
            let page = PageParams.optional(
                limit: request.query("limit"), offset: request.query("offset"), maxLimit: 1000)
            return try await database.run { session in
                try AccountsArea.list(session, active: active, page: page)
            }
        }
        backend.serve(OpenAPIOperations.GetAccountTotals.self) { request in
            try await database.run { session in
                try AccountsArea.accountTotals(session, request: request)
            }
        }
        backend.serve(OpenAPIOperations.CreateAccount.self) { request in
            let fields = try AccountsArea.sanitize(try RequestBody.parseWire(request.body), requireName: true)
            return try await database.run { session in
                try AccountsArea.create(session, fields)
            }
        }
        backend.serve(OpenAPIOperations.UpdateAccount.self) { request in
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            let fields = try AccountsArea.sanitize(try RequestBody.parseWire(request.body), requireName: false)
            return try await database.run { session in
                try AccountsArea.update(session, id: id, fields)
            }
        }
        backend.serve(OpenAPIOperations.SetAccountStatementBalance.self) { request in
            let body = try RequestBody.parseWire(request.body)
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            let currency = request.pathParameters["currency"] ?? ""
            return try await database.run { session in
                try AccountsArea.setStatementBalance(session, id: id, currency: currency, body: body)
            }
        }
        backend.serve(OpenAPIOperations.DeleteAccount.self) { request in
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            return try await database.run { session in
                try AccountsArea.remove(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.PreviewAccountPortfolioLots.self) { request in
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            return try await database.run { session in
                try AccountsArea.portfolioLotPreview(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.CloseAccount.self) { request in
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            let body = try RequestBody.parseWire(request.body)
            let result = try await database.run { session in
                try AccountsArea.close(session, id: id, body: body)
            }
            // routes/accounts.ts: the new anchor or adjustment feeds the views and forecasts.
            followUps.scheduleAggregationRefresh()
            return result
        }
        backend.serve(OpenAPIOperations.PreviewAccountMerge.self) { request in
            let source = AccountID(rawValue: try RequestID.pathParameter(request))
            let into = try AccountsArea.mergePreviewTarget(request.query("into"))
            return try await database.run { session in
                try AccountsArea.mergePreview(session, source: source, target: into)
            }
        }
        backend.serve(OpenAPIOperations.MergeAccounts.self) { request in
            let target = AccountID(rawValue: try RequestID.pathParameter(request))
            let body = try RequestBody.parseWire(request.body)
            let sourceIds = try AccountsArea.mergeBodySourceIds(body)
            if sourceIds.contains(target.rawValue) {
                throw BackendHTTPError.validation("source_ids must not include the survivor account")
            }
            let result = try await database.run { session in
                try AccountsArea.merge(session, target: target, sources: sourceIds)
            }
            // Released transfer legs may pair with a third account, and otherwise count as
            // income and spending (A02-6).
            followUps.scheduleReconcile()
            return result
        }
        backend.serve(OpenAPIOperations.SetAccountOpeningBalance.self) { request in
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            let body = try RequestBody.parseWire(request.body)
            let result = try await database.run { session in
                try AccountsArea.openingBalance(session, id: id, body: body)
            }
            // routes/accounts.ts: the new anchor or adjustment feeds the views and forecasts.
            followUps.scheduleAggregationRefresh()
            return result
        }
        backend.serve(OpenAPIOperations.ReconcileAccount.self) { request in
            let id = AccountID(rawValue: try RequestID.pathParameter(request))
            let body = try RequestBody.parseWire(request.body)
            let result = try await database.run { session in
                try AccountsArea.reconcile(session, id: id, body: body)
            }
            // routes/accounts.ts: the new anchor or adjustment feeds the views and forecasts.
            followUps.scheduleAggregationRefresh()
            return result
        }
    }

    // MARK: - GET /api/accounts

    /// `accountRepository.getAll`: the account rows with their provenance columns, balance
    /// partitions and statement readings, ordered by name.
    static func getAllRows(_ session: BackendSession, active: Bool?, page: PageParams?) throws -> [SQLRow] {
        let activeFilter = active.map { $0 ? " AND a.is_active = 1" : " AND a.is_active = 0" } ?? ""
        var arguments: [SQLValue] = [.text(session.today())]
        var pageClause = ""
        if let page {
            pageClause = " LIMIT ?2 OFFSET ?3"
            arguments += [page.limit.sqlValue, page.offset.sqlValue]
        }
        let selected = AccountRow.columns.split(separator: ",")
            .map { "a." + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
        return try session.rows(
            """
            SELECT \(selected),
                   lb.anchor_date,
                   lb.post_anchor_count,
                   bp.balance_parts,
                   (
                     SELECT json_group_array(json_object(
                              'currency', s.currency,
                              'balance', json(s.balance),
                              'balance_date', to_char(s.balance_date, 'YYYY-MM-DD')
                            ))
                       FROM (
                         SELECT currency, balance, balance_date
                           FROM account_statement_balances
                          WHERE account_id = a.id
                          ORDER BY currency
                       ) s
                   ) AS statement_balances,
                   (
                     SELECT json_group_array(t3.currency)
                       FROM (
                         SELECT DISTINCT currency FROM transactions
                          WHERE account_id = a.id AND is_active = 1 AND balance IS NOT NULL AND date <= ?1
                       ) t3
                   ) AS anchored_currencies,
                   (
                     SELECT 1 FROM transactions t2
                     WHERE t2.account_id = a.id AND t2.is_active = 1
                     ORDER BY t2.date DESC
                     LIMIT 1
                   ) IS NOT NULL AS has_transactions
            FROM accounts a
            \(AccountBalanceSQL.provenanceJoin(asOfDate: "?1"))
            \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?1"))
            WHERE 1=1\(activeFilter) ORDER BY a.name\(pageClause)
            """, arguments)
    }

    /// Every account's row, which the list and the totals of one screen share while nothing is
    /// written (consolidated-95 #51).
    static func allRows(_ session: BackendSession, caches: BackendResponseCaches?) throws -> [SQLRow] {
        guard let caches else { return try getAllRows(session, active: nil, page: nil) }
        return try caches.accountRows.resolve(
            key: session.today(), ttlMs: 60_000, nowMs: session.currentInstant().ms, stamp: session.changeStamp()
        ) { try getAllRows(session, active: nil, page: nil) }
    }

    /// `accountRepository.getAll` then `accountService.list`.
    static func list(
        _ session: BackendSession, active: Bool?, page: PageParams?, caches: BackendResponseCaches? = nil
    ) throws -> Answer<OpenAPI.AccountList> {
        let rows = active == nil && page == nil
            ? try allRows(session, caches: caches) : try getAllRows(session, active: active, page: page)
        let rates = try latestRatesToEur(session)
        let items = try rows.map { try listItem($0, rates: rates) }
        let total: Int
        if page == nil {
            total = rows.count
        } else {
            var filter = ""
            var countArguments: [SQLValue] = []
            if let active {
                filter = " WHERE a.is_active = ?"
                countArguments.append(.integer(active ? 1 : 0))
            }
            let count = try session.row(
                "SELECT CAST(COUNT(*) AS TEXT) AS count FROM accounts a\(filter)", countArguments)
            total = try TagsArea.countValue(count, "account count")
        }
        return Answer(
            OpenAPI.AccountList(
                total: total, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(), items: items,
                links: []),
            omitting: AccountRow.optionalFields)
    }

    // MARK: - GET /api/accounts/totals

    /// The portfolio population of `accountTotalsService.ts` (`PORTFOLIO_TYPES`), whose ledger
    /// balances join the group subtotals beside the position value.
    static let portfolioTypes = ["brokerage", "crypto_exchange", "wallet"]

    /// `HOLDINGS_ONLY_TYPES`: the group's `cash` subtotal skips their ledger balances.
    static let holdingsOnlyTypes = ["crypto_exchange", "wallet"]


    /// `optionalQueryString(req.query, name)`: a repeated key is a 400.
    static func totalsSingle(_ request: InProcessRequest, _ name: String) throws -> String? {
        let values = request.queryItems.filter { $0.name == name }.map { $0.value ?? "" }
        if values.count > 1 { throw BackendHTTPError.validation("\(name) must be a single value") }
        return values.first
    }

    /// `assertCurrency` over `optionalQueryString(req.query, "currency")`: a repeated key is a
    /// 400, an absent or empty value is EUR, and anything that is not an upper-case 3-letter
    /// code after upper-casing and trimming is a 400 with the field's message.
    static func totalsCurrency(_ request: InProcessRequest) throws -> String {  // lint:allow raw-currency the normalized query currency of the route
        guard let raw = try totalsSingle(request, "currency"), !raw.isEmpty else { return "EUR" }
        let text = TextWhitespace.trim(raw.uppercased())
        guard isCurrencyCode(text) else {
            throw BackendHTTPError.validation("currency must be a 3-letter ISO code")
        }
        return text
    }

    /// One converted account of `computeAccountTotals` (`ConvertedAccount`).
    struct TotalsAccount {
        let id: Int
        let type: String
        let isActive: Bool
        let inNetWorth: Bool
        let balance: PrecisionDecimal
        let unconvertedCurrencies: [String]

        /// `groupOf`: archived wins over everything, then the liability and portfolio types.
        var group: String {
            if !isActive { return "archived" }
            if type == "liability" { return "liabilities" }  // lint:allow string-literal-compare the account types of the TypeScript service
            if AccountsArea.portfolioTypes.contains(type) { return "portfolio" }
            return "cash"
        }
    }

    /// `total`: the sum of the converted balances plus the accounts with a left-out partition.
    static func totalsSum(_ accounts: [TotalsAccount]) -> (sum: PrecisionDecimal, unconvertedCount: Int, unconvertedCurrencies: [String]) {
        let incomplete = accounts.filter { !$0.unconvertedCurrencies.isEmpty }
        let currencies = Set(incomplete.flatMap { $0.unconvertedCurrencies })
            .sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
        return (
            accounts.reduce(PrecisionDecimal.zero) { $0.plus($1.balance) },
            incomplete.count, currencies
        )
    }

    /// `holdingsByAccount`: the position value per account from the canonical portfolio summary
    /// (`getPortfolioSummary(target)` through the shared Bun cache; here every request computes
    /// it), or nil when the summary cannot be computed — `holdings_unavailable`.
    static func totalsHoldings(
        _ session: BackendSession, target: String, caches: BackendResponseCaches?  // lint:allow raw-currency the normalized display currency
    ) throws -> [Int: PrecisionDecimal]? {
        guard let summary = try? PortfolioSummaryResponse.active(session, target: target, caches: caches)
        else { return nil }
        var values: [Int: PrecisionDecimal] = [:]
        for row in summary.byAccount {
            guard let accountId = row.accountId?.rawValue, row.contributionKind == .position else { continue }
            values[accountId] = (values[accountId] ?? PrecisionDecimal.zero)
                .plus(PortfolioSummaryResponse.decimal(row.currentValue.description))
        }
        return values
    }

    /// `computeAccountTotals` (`services/accountTotalsService.ts`): every account's computed
    /// balance converted into one display currency at the latest stored rates, the per-group
    /// subtotals (ledger cash plus the portfolio summary's position value) and the net-cash line.
    /// A partition without a rate is left out and its account is counted as unconverted.
    static func accountTotals(_ session: BackendSession, request: InProcessRequest) throws -> Answer<OpenAPI.AccountTotals> {
        try accountTotals(session, target: try totalsCurrency(request))
    }

    /// The totals over a typed target currency (ADR-275): the route parses the query, the
    /// native service passes the code.
    static func accountTotals(
        _ session: BackendSession, target: String, caches: BackendResponseCaches? = nil
    ) throws -> Answer<OpenAPI.AccountTotals> {
        let rates = try latestRatesToEur(session)
        var accounts: [TotalsAccount] = []
        for row in try allRows(session, caches: caches) {
            let account = try AccountRow(row)
            let parts = try balanceParts(try row.optionalText("balance_parts"))
            var amounts: [PrecisionDecimal] = []
            var unconverted: [String] = []
            for part in parts {
                let from = storedCurrencyCode(part.currency)
                if let converted = try convert(part.balance, from: from, to: target, rates: rates) {
                    amounts.append(converted)
                } else if !part.balance.isZero {
                    unconverted.append(from)
                }
            }
            accounts.append(TotalsAccount(
                id: account.id.rawValue, type: account.type, isActive: account.isActive,
                inNetWorth: account.inNetWorth,
                balance: amounts.reduce(PrecisionDecimal.zero) { $0.plus($1) },
                unconvertedCurrencies: unconverted))
        }

        let holdings = accounts.contains { portfolioTypes.contains($0.type) }
            ? try totalsHoldings(session, target: target, caches: caches)
            : [:]

        func groupTotal(_ id: String) throws -> OpenAPI.AccountGroupTotal {
            let members = accounts.filter { $0.group == id }
            let cash = totalsSum(members.filter { !holdingsOnlyTypes.contains($0.type) })
            let portfolioMembers = members.filter { portfolioTypes.contains($0.type) }
            let holdingsTotal = portfolioMembers.reduce(PrecisionDecimal.zero) { $0.plus(holdings?[$1.id] ?? PrecisionDecimal.zero) }
            return OpenAPI.AccountGroupTotal(
                total: try ScreenValue.decimal(PortfolioSummaryResponse.round(cash.sum.plus(holdingsTotal))),
                cash: try ScreenValue.decimal(PortfolioSummaryResponse.round(cash.sum)),
                holdings: try ScreenValue.decimal(PortfolioSummaryResponse.round(holdingsTotal)),
                holdingsUnavailable: !portfolioMembers.isEmpty && holdings == nil,
                unconvertedCount: cash.unconvertedCount,
                unconvertedCurrencies: try cash.unconvertedCurrencies.map { try ScreenValue.currency($0) })
        }
        let netCash = totalsSum(
            accounts.filter { $0.isActive && $0.inNetWorth && !portfolioTypes.contains($0.type) })
        return Answer(
            OpenAPI.AccountTotals(
                currency: try ScreenValue.currency(target),
                netCash: .init(
                    total: try ScreenValue.decimal(PortfolioSummaryResponse.round(netCash.sum)),
                    unconvertedCount: netCash.unconvertedCount,
                    unconvertedCurrencies: try netCash.unconvertedCurrencies.map { try ScreenValue.currency($0) }),
                groups: .init(
                    cash: try groupTotal("cash"), portfolio: try groupTotal("portfolio"),
                    liabilities: try groupTotal("liabilities"), archived: try groupTotal("archived")),
                accounts: try accounts.map { account in
                    .init(
                        id: AccountID(rawValue: account.id), group: .init(rawValue: account.group),
                        convertedBalance: try ScreenValue.decimal(PortfolioSummaryResponse.round(account.balance)),
                        unconvertedCurrencies: try account.unconvertedCurrencies.map { try ScreenValue.currency($0) })
                }))
    }

    /// One `accountService.list` item: the row, its partitions converted into the account's
    /// currency at the latest stored rates, and the drift of the reconciliation base.
    static func listItem(_ row: SQLRow, rates: [String: PrecisionDecimal]) throws -> OpenAPI.Account {
        let account = try AccountRow(row)
        let postAnchorCount = try row.optionalText("post_anchor_count").map { count in
            // `parseInt(row.post_anchor_count, 10)` of a COUNT(*) cast to text.
            guard let parsed = IntegralDouble.parse(count) else {
                throw SQLRowDecodingError(column: "post_anchor_count", problem: "\(count) is not an integer")
            }
            return parsed
        }
        // The currencies with a stamped balance, so the opening balance of another currency
        // stays available (Astra report 1, finding 29).
        var anchoredCurrencies: [String]?
        if let text = try row.optionalText("anchored_currencies"), case .array(let values)? = WireValue.parse(text) {
            let codes = Set(values.map { storedCurrencyCode($0.stringValue) })
            if !codes.isEmpty {
                anchoredCurrencies = codes.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            }
        }
        let parts = try balanceParts(try row.optionalText("balance_parts"))
        let accountCurrency = storedCurrencyCode(account.currency)
        var total = PrecisionDecimal.zero
        var unconverted: [String] = []
        for part in parts {
            guard let converted = try convert(part.balance, from: part.currency, to: accountCurrency, rates: rates)
            else {
                if !part.balance.isZero { unconverted.append(part.currency) }
                continue
            }
            total = total.plus(converted)
        }
        let base = statementPartition(parts, of: account)
        let baseBalance = base.balance.toDecimalPlaces(2).toNumber
        let statements = try statementBalances(try row.optionalText("statement_balances"))
        let statementBalance = statements.first { $0.currency == base.currency }?.balance

        let drift = try statementBalance.map {
            try PrecisionDecimal($0).minus(try PrecisionDecimal(baseBalance)).toDecimalPlaces(2).toNumber
        }
        return try account.screenValue(
            AccountRow.Listed(
                anchorDate: try row.optionalText("anchor_date"), postAnchorCount: postAnchorCount,
                anchoredCurrencies: anchoredCurrencies, hasTransactions: try row.bool("has_transactions"),
                statements: statements, computedBalance: total.toDecimalPlaces(2).toNumber, parts: parts,
                unconverted: unconverted, base: base, baseBalance: baseBalance, drift: drift))
    }

    /// A JavaScript number as `JSON.stringify` writes it.
    static func number(_ value: Double) -> JSONValue { WireValue.number(value).envelopeValue }

    struct Partition: Equatable {
        let currency: String
        let balance: PrecisionDecimal
    }

    /// The `balance_parts` JSON: `{ balance, currency }` with the balance as decimal text.
    static func balanceParts(_ text: String?) throws -> [Partition] {
        guard let text else { return [] }
        guard case .array(let items)? = WireValue.parse(text) else {
            throw SQLRowDecodingError(column: "balance_parts", problem: "is not a JSON array")
        }
        return try items.map { item in
            guard let object = item.objectValue, let balance = object["balance"]?.stringValue else {
                throw SQLRowDecodingError(column: "balance_parts", problem: "has a malformed partition")
            }
            return Partition(
                currency: storedCurrencyCode(object["currency"]?.stringValue), balance: try PrecisionDecimal.from(balance))
        }
    }

    struct Statement: Equatable {
        let currency: String
        let balance: Double
        let date: String
    }

    /// The `statement_balances` JSON: `{ currency, balance, balance_date }` with a numeric balance.
    static func statementBalances(_ text: String?) throws -> [Statement] {
        guard let text else { return [] }
        guard case .array(let items)? = WireValue.parse(text) else {
            throw SQLRowDecodingError(column: "statement_balances", problem: "is not a JSON array")
        }
        return try items.map { item in
            guard let object = item.objectValue, case .number(let balance)? = object["balance"],
                let date = object["balance_date"]?.stringValue
            else { throw SQLRowDecodingError(column: "statement_balances", problem: "has a malformed reading") }
            // `toNumber(toDecimal(balance))` gives the number back.
            return Statement(currency: storedCurrencyCode(object["currency"]?.stringValue), balance: balance, date: date)
        }
    }

    /// `storedCurrencyCode`: upper case, `EUR` when empty or missing.
    static func storedCurrencyCode(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "EUR" }
        return value.uppercased()
    }

    /// `isCurrencyCode`: three ASCII capitals.
    static func isCurrencyCode(_ text: String) -> Bool {
        text.utf8.count == 3 && text.utf8.allSatisfy { (65...90).contains($0) }
    }

    /// `loadLatestRatesToEur`: EUR at 1 and every stored latest rate above 0.
    static func latestRatesToEur(_ session: BackendSession) throws -> [String: PrecisionDecimal] {
        var rates = ["EUR": PrecisionDecimal.one]
        let rows = try session.rows(
            "SELECT currency_code, rate_to_eur FROM exchange_rates WHERE is_latest = 1 ORDER BY currency_code ASC")
        for row in rows {
            let code = try row.text("currency_code").uppercased()
            // A rate decimal.js reads as NaN or an infinity fails `isFinite()`.
            guard isCurrencyCode(code), let rate = try? PrecisionDecimal.from(try row.optionalText("rate_to_eur")),
                rate.gt(.zero)
            else { continue }
            rates[code] = rate
        }
        return rates
    }

    /// `convertAtLatestRates`: through EUR, or nil when either side has no rate.
    static func convert(_ amount: PrecisionDecimal, from source: String, to target: String, rates: [String: PrecisionDecimal]) throws
        -> PrecisionDecimal?
    {
        if source == target { return amount }
        guard let fromRate = rates[source], let toRate = rates[target] else { return nil }
        return try amount.times(fromRate).dividedBy(toRate)
    }

    /// `statementPartition`: the account's own currency, else the only partition that is not
    /// zero at cents, else zero in the account's currency.
    static func statementPartition(_ parts: [Partition], of account: AccountRow) -> Partition {
        let want = storedCurrencyCode(account.currency)
        if let own = parts.first(where: { $0.currency == want }) { return own }
        let funded = parts.filter { !$0.balance.toDecimalPlaces(2).isZero }
        if funded.count == 1 { return funded[0] }
        return Partition(currency: want, balance: .zero)
    }

    // MARK: - Request bodies

    static let accountTypes = ["checking", "savings", "brokerage", "crypto_exchange", "wallet", "pension", "liability"]
    static let liquidityClasses = ["liquid", "semi_liquid", "illiquid"]
    static let taxWrappers = ["none", "pension", "tax_advantaged"]
    static let owners = ["me", "partner", "joint"]

    static let nameMessage = "name is required and must be a non-empty string"

    /// `nameField`: a string that is not blank, stored trimmed.
    static let nameField = ValidationSchema.transform(
        ValidationSchema.errored(.string, nameMessage).check(
            .refine(nameMessage) { value in
                guard let text = value?.stringValue else { return true }
                return !TextWhitespace.trim(text).isEmpty
            })
    ) { value, _ in
        guard let text = value?.stringValue else { return value }
        return WireValue.string(TextWhitespace.trim(text))
    }

    /// `clearableStringField`: null clears, a string is trimmed.
    static func clearableString(_ key: String) -> ValidationSchema {
        ValidationSchema.transform(ValidationSchema.errored(.string, "\(key) must be a string").nullable) { value, _ in
            guard let text = value?.stringValue else { return value }
            return .string(TextWhitespace.trim(text))
        }.optional
    }

    /// `currencyField`: `assertCurrency`, and a null or empty code is refused too.
    static let currencyField = ValidationSchema.transform(.unknown) { value, issues in
        let message = "currency must be a 3-letter ISO code"
        guard let value, value != .null, value != .string("") else {
            issues.append(ValidationIssue(message: message))
            return nil
        }
        let code = TextWhitespace.trim(value.wireString.uppercased())
        guard isCurrencyCode(code) else {
            issues.append(ValidationIssue(message: message))
            return nil
        }
        return .string(code)
    }.optional

    static func enumField(_ key: String, _ allowed: [String]) -> ValidationSchema {
        ValidationSchema.errored(.enumeration(allowed), "\(key) must be one of: \(allowed.joined(separator: ", "))").optional
    }

    static func boolField(_ key: String) -> ValidationSchema {
        ValidationSchema.errored(.boolean, "\(key) must be a boolean").optional
    }

    /// `fundingAccountIdField`: null clears; otherwise `validateId`.
    static let fundingAccountIdField = ValidationSchema.transform(.unknown) { value, issues in
        guard let value, value != .null else { return value }
        guard let id = RequestID.valid(value) else {
            issues.append(ValidationIssue(message: "funding_account_id must be a positive integer"))
            return nil
        }
        return .number(id)
    }.optional

    /// `accountUpdateSchema` (every field optional) or `accountCreateSchema` (name required).
    static func schema(requireName: Bool) -> ValidationSchema {
        .object(
            [
                ("name", requireName ? nameField : nameField.optional),
                ("display_name", clearableString("display_name")),
                ("institution", clearableString("institution")),
                ("currency", currencyField),
                ("type", enumField("type", accountTypes)),
                ("liquidity_class", enumField("liquidity_class", liquidityClasses)),
                ("tax_wrapper", enumField("tax_wrapper", taxWrappers)),
                ("owner", enumField("owner", owners)),
                ("spendable", boolField("spendable")),
                ("in_net_worth", boolField("in_net_worth")),
                ("multi_currency_cash", boolField("multi_currency_cash")),
                ("has_cash_sleeve", boolField("has_cash_sleeve")),
                ("is_active", boolField("is_active")),
                ("funding_account_id", fundingAccountIdField),
                ("statement_balance", ValidationSchema.never.optional),
                ("statement_balance_date", ValidationSchema.never.optional),
            ], .strip)
    }

    /// The validated fields of a create or update body, in the schema's order.
    struct Fields: Sendable {
        var columns: [(String, SQLValue)]

        func has(_ column: String) -> Bool { columns.contains { $0.0 == column } }

        subscript(column: String) -> SQLValue? {
            get { columns.first { $0.0 == column }?.1 }
            set {
                guard let newValue else {
                    columns.removeAll { $0.0 == column }
                    return
                }
                if let index = columns.firstIndex(where: { $0.0 == column }) {
                    columns[index].1 = newValue
                } else {
                    columns.append((column, newValue))
                }
            }
        }

        /// `fields.name` in the conflict message: the trimmed name, or `undefined`.
        var nameText: String {
            if case .text(let name)? = self["name"] { return name }
            return "undefined"
        }

        /// `fields.funding_account_id` when it names an account.
        var fundingAccountId: AccountID? {
            if case .integer(let id)? = self["funding_account_id"] { return AccountID(rawValue: Int(id)) }
            return nil
        }
    }

    /// `sanitize` for the typed create body (ADR-276): the same trims, checks and column
    /// order as the wire schema, without the JSON round-trip. The parity envelope keeps the
    /// schema parse below.
    static func sanitize(_ body: OpenAPI.AccountCreate) throws -> Fields {
        var columns: [(String, SQLValue)] = []
        let trimmedName = TextWhitespace.trim(body.name)
        guard !trimmedName.isEmpty else { throw BackendHTTPError.validation(nameMessage) }
        columns.append(("name", .text(trimmedName)))
        if let displayName = body.displayName {
            columns.append(("display_name", .text(TextWhitespace.trim(displayName))))
        }
        if let institution = body.institution {
            columns.append(("institution", .text(TextWhitespace.trim(institution))))
        }
        guard let currency = body.currency else {
            throw BackendHTTPError.validation("currency must be a 3-letter ISO code")
        }
        columns.append(("currency", .text(currency.rawValue)))
        if let type = body.type { columns.append(("type", .text(type.rawValue))) }
        if let liquidity = body.liquidityClass { columns.append(("liquidity_class", .text(liquidity.rawValue))) }
        if let wrapper = body.taxWrapper { columns.append(("tax_wrapper", .text(wrapper.rawValue))) }
        if let owner = body.owner { columns.append(("owner", .text(owner.rawValue))) }
        if let spendable = body.spendable { columns.append(("spendable", .integer(spendable ? 1 : 0))) }
        if let inNetWorth = body.inNetWorth { columns.append(("in_net_worth", .integer(inNetWorth ? 1 : 0))) }
        if let multiCurrencyCash = body.multiCurrencyCash {
            columns.append(("multi_currency_cash", .integer(multiCurrencyCash ? 1 : 0)))
        }
        if let hasCashSleeve = body.hasCashSleeve { columns.append(("has_cash_sleeve", .integer(hasCashSleeve ? 1 : 0))) }
        if let funding = body.fundingAccountId { columns.append(("funding_account_id", .integer(Int64(funding.rawValue)))) }
        return Fields(columns: columns)
    }

    /// `sanitize` for the screen patch (ADR-276): every field optional, an explicit `null`
    /// display name or institution clears it.
    static func sanitize(_ patch: AccountPatch) throws -> Fields {
        var columns: [(String, SQLValue)] = []
        if let name = patch.name {
            let trimmed = TextWhitespace.trim(name)
            guard !trimmed.isEmpty else { throw BackendHTTPError.validation(nameMessage) }
            columns.append(("name", .text(trimmed)))
        }
        if let displayName = patch.displayName {
            columns.append(("display_name", displayName.map { .text(TextWhitespace.trim($0)) } ?? .null))
        }
        if let institution = patch.institution {
            columns.append(("institution", institution.map { .text(TextWhitespace.trim($0)) } ?? .null))
        }
        if let currency = patch.currency { columns.append(("currency", .text(currency.rawValue))) }
        if let type = patch.type { columns.append(("type", .text(type.rawValue))) }
        if let liquidity = patch.liquidityClass { columns.append(("liquidity_class", .text(liquidity.rawValue))) }
        if let wrapper = patch.taxWrapper { columns.append(("tax_wrapper", .text(wrapper.rawValue))) }
        if let owner = patch.owner { columns.append(("owner", .text(owner.rawValue))) }
        if let spendable = patch.spendable { columns.append(("spendable", .integer(spendable ? 1 : 0))) }
        if let inNetWorth = patch.inNetWorth { columns.append(("in_net_worth", .integer(inNetWorth ? 1 : 0))) }
        if let multiCurrencyCash = patch.multiCurrencyCash {
            columns.append(("multi_currency_cash", .integer(multiCurrencyCash ? 1 : 0)))
        }
        if let hasCashSleeve = patch.hasCashSleeve { columns.append(("has_cash_sleeve", .integer(hasCashSleeve ? 1 : 0))) }
        if let isActive = patch.isActive { columns.append(("is_active", .integer(isActive ? 1 : 0))) }
        return Fields(columns: columns)
    }

    /// `sanitize`: the schema's parse, or the 400 of its issues.
    static func sanitize(_ body: WireValue?, requireName: Bool) throws -> Fields {
        switch schema(requireName: requireName).parse(body) {
        case .failure(let failure):
            throw BackendHTTPError.validation(failure.message)
        case .success(let output):
            guard case .object(let object)? = output else { return Fields(columns: []) }
            return Fields(
                columns: object.entries.compactMap { key, value in
                    // The never-fields cannot pass, so every key left is a writable column.
                    switch value {
                    case .null: return (key, .null)
                    case .bool(let flag): return (key, .integer(flag ? 1 : 0))
                    case .number(let number): return (key, IntegralDouble(value: number).sqlValue)
                    case .string(let text): return (key, .text(text))
                    case .array, .object: return nil
                    }
                })
        }
    }

    // MARK: - Writes

    static func getById(_ session: BackendSession, _ id: AccountID) throws -> AccountRow? {
        try session.row("SELECT \(AccountRow.columns) FROM accounts WHERE id = ?", [.integer(Int64(id.rawValue))])
            .map(AccountRow.init)
    }

    /// `assertFundingAccountValid`: the funding account exists, is not the account itself,
    /// and does not close a cycle (walked upward from it, stopping at a repeat).
    static func assertFundingAccountValid(_ session: BackendSession, _ funding: AccountID?, of account: AccountID?) throws {
        guard let funding else { return }
        if let account, funding == account {
            throw BackendHTTPError.validation("funding_account_id cannot reference the account itself")
        }
        guard let fundingRow = try getById(session, funding) else {
            throw BackendHTTPError.validation(
                "funding_account_id \(funding.rawValue) does not reference an existing account")
        }
        guard let account else { return }
        var seen: Set<AccountID> = [funding]
        var ancestor = fundingRow.fundingAccountId
        while let current = ancestor {
            if current == account {
                throw BackendHTTPError.validation("funding_account_id \(funding.rawValue) would create a funding cycle")
            }
            if seen.contains(current) { return }
            seen.insert(current)
            guard let row = try getById(session, current) else { return }
            ancestor = row.fundingAccountId
        }
    }

    /// `withFundingGraphTransaction` when the body touches the funding graph, else plain.
    static func fundingGraph<T>(_ session: BackendSession, _ fields: Fields, _ body: () throws -> T) throws -> T {
        fields.has("funding_account_id") ? try session.transaction(body) : try body()
    }

    /// The service's mapping of a create or update constraint error.
    static func writeError(_ error: any Error, _ fields: Fields) -> any Error {
        guard let error = error as? DatabaseError else { return error }
        if error.code == "23505" {
            return BackendHTTPError.conflict("An account named \"\(fields.nameText)\" already exists")
        }
        if error.code == "23503" {
            return BackendHTTPError.validation("funding_account_id does not reference an existing account")
        }
        return error
    }

    /// `accountService.create`: 201 with the new row.
    static func create(_ session: BackendSession, _ fields: Fields) throws -> Answer<OpenAPI.Account> {
        let account = try fundingGraph(session, fields) { () throws -> AccountRow in
            try assertFundingAccountValid(session, fields.fundingAccountId, of: nil)
            do {
                let names = fields.columns.map { $0.0 }.joined(separator: ", ")
                let marks = Array(repeating: "?", count: fields.columns.count).joined(separator: ", ")
                guard
                    let row = try session.row(
                        "INSERT INTO accounts (\(names)) VALUES (\(marks)) RETURNING \(AccountRow.columns)",
                        fields.columns.map { $0.1 })
                else { throw SQLRowDecodingError(column: "accounts", problem: "account INSERT returned no row") }
                return try AccountRow(row)
            } catch {
                throw writeError(error, fields)
            }
        }
        return Answer(
            status: 201, value: try account.screenValue(),
            data: .object(account.json.merging(["links": .array([])]) { $1 }))
    }

    /// `accountService.update`: the lifecycle stamps, then the changed row.
    static func update(_ session: BackendSession, id: AccountID, _ input: Fields) throws -> Answer<OpenAPI.Account> {
        var fields = input
        let account = try session.transaction { () throws -> AccountRow in
            try assertFundingAccountValid(session, fields.fundingAccountId, of: id)
            var current: AccountRow?
            if fields.has("is_active") || fields.has("name") {
                current = try getById(session, id)
                if current == nil { throw BackendHTTPError.notFound("Account \(id.rawValue) not found") }
            }
            // Closing stamps `closed_at` (a repeated close keeps it); reopening clears it.
            // `in_net_worth` stays the user's choice: a closed account counts only for the days
            // before it closed, and as before once it is reopened (ADR-288).
            if fields["is_active"] == .integer(0), current?.isActive == true {
                fields["closed_at"] = .text(try SQLTimestamps.formatInstant(session.currentInstant()))
            } else if fields["is_active"] == .integer(1) {
                fields["closed_at"] = SQLValue.null
            }
            let row: SQLRow?
            do {
                if fields.columns.isEmpty {
                    row = try session.row("SELECT \(AccountRow.columns) FROM accounts WHERE id = ?", [.integer(Int64(id.rawValue))])
                } else {
                    let assignments = fields.columns.map { "\($0.0) = ?" }.joined(separator: ", ")
                    row = try session.row(
                        "UPDATE accounts SET \(assignments), updated_at = now() WHERE id = ? RETURNING \(AccountRow.columns)",
                        fields.columns.map { $0.1 } + [.integer(Int64(id.rawValue))])
                }
            } catch {
                throw writeError(error, fields)
            }
            guard let row else { throw BackendHTTPError.notFound("Account \(id.rawValue) not found") }
            let updated = try AccountRow(row)
            // The bank's files keep the old name: their next import must still find this
            // account (ADR-288).
            if let current, current.name.lowercased() != updated.name.lowercased() {
                try AccountImportLabels.keepName(session, current.name, of: id)
            }
            return updated
        }
        return Answer(
            value: try account.screenValue(), data: .object(account.json.merging(["links": .array([])]) { $1 }))
    }

    /// `accountService.remove`: 204, 404 when absent, 409 while rows still reference it.
    static func remove(_ session: BackendSession, id: AccountID) throws -> HandlerResult {
        let removed = try session.transaction { () throws -> SQLRow? in
            do {
                return try session.row("DELETE FROM accounts WHERE id = ? RETURNING id", [.integer(Int64(id.rawValue))])
            } catch let error as DatabaseError where error.code == "23503" || error.code == "23001" {
                throw BackendHTTPError.conflict(
                    "Account \(id.rawValue) still has activity referencing it and cannot be deleted. Close the account instead.")
            }
        }
        guard removed != nil else { throw BackendHTTPError.notFound("Account \(id.rawValue) not found") }
        return .noContent
    }

    // MARK: - PUT /api/accounts/{id}/statement-balances/{currency}

    /// `looseText` of `lib/looseText.ts`: arrays joined with commas (a null element is `null`),
    /// objects as JSON, anything else `String(value)`; undefined is `undefined`.
    static func looseText(_ value: WireValue?) -> String {
        switch value {
        case nil: return "undefined"
        case .string(let text)?: return text
        case .array(let items)?: return items.map { looseText($0) }.joined(separator: ",")
        case .object?: return value?.jsonText ?? ""
        case let other?: return other.wireString
        }
    }

    /// `statementBalanceField` unwrapped: null stays null, else `validateNumber` within ±1e12.
    static let statementBalanceValue = ValidationSchema.transform(.unknown) { value, issues in
        if value == .null { return .null }
        let number = value?.wireNumber ?? .nan
        guard number.isFinite else {
            issues.append(ValidationIssue(message: "statement_balance must be a finite number"))
            return nil
        }
        guard number >= -1e12, number <= 1e12 else {
            issues.append(
                ValidationIssue(message: "statement_balance must be between -1000000000000 and 1000000000000"))
            return nil
        }
        return .number(number)
    }

    /// `statementBalanceDateField` unwrapped: null stays null, else a real `YYYY-MM-DD` day. A
    /// year below 100 fails, as `Date.UTC` reads it as 19xx.
    static let statementDateValue = ValidationSchema.transform(.unknown) { value, issues in
        if value == .null { return .null }
        let text = looseText(value)
        let year = Int(text.prefix(4)) ?? 0
        guard ValidationSchema.isISODate(text), year >= 100 else {
            issues.append(ValidationIssue(message: "statement_balance_date must be a valid ISO date (YYYY-MM-DD)"))
            return nil
        }
        return .string(text)
    }

    static let statementReadingSchema = ValidationSchema.object(
        [("balance", statementBalanceValue), ("date", statementDateValue)], .strip)

    /// `accountService.setStatementBalance`: replace one currency's statement reading.
    static func setStatementBalance(_ session: BackendSession, id: AccountID, currency: String, body: WireValue?) throws
        -> HandlerResult
    {
        guard try getById(session, id) != nil else {
            throw BackendHTTPError.notFound("Account \(id.rawValue) not found")
        }
        // `assertCurrency`: an empty code is the service's own refusal, with the same message.
        let code = TextWhitespace.trim(currency.uppercased())
        guard isCurrencyCode(code) else { throw BackendHTTPError.validation("currency must be a 3-letter ISO code") }
        let balance: Double
        let date: String
        switch statementReadingSchema.parse(body) {
        case .failure(let failure):
            throw BackendHTTPError.validation(failure.issues.map(\.message).joined(separator: "; "))
        case .success(let output):
            guard case .object(let reading)? = output, case .number(let number)? = reading["balance"],
                case .string(let day)? = reading["date"]
            else { throw BackendHTTPError.validation("balance and date are required") }
            balance = number
            date = day
        }
        return try setStatementBalance(session, id: id, currency: code, balance: balance, date: date)
    }

    /// The typed statement-reading write (ADR-276); the parity envelope keeps the schema parse.
    static func setStatementBalance(
        _ session: BackendSession, id: AccountID, currency: String, balance: Double, date: String
    ) throws -> HandlerResult {
        guard try getById(session, id) != nil else {
            throw BackendHTTPError.notFound("Account \(id.rawValue) not found")
        }
        // `assertCurrency`: an empty code is the service's own refusal, with the same message.
        let code = TextWhitespace.trim(currency.uppercased())
        guard isCurrencyCode(code) else { throw BackendHTTPError.validation("currency must be a 3-letter ISO code") }
        guard balance.isFinite, !date.isEmpty else {
            throw BackendHTTPError.validation("balance and date are required")
        }
        // `decimalText` then the writer's NUMERIC(18, 4) coercion.
        guard
            let row = try session.row(
                """
                INSERT INTO account_statement_balances (account_id, currency, balance, balance_date)
                VALUES (?, ?, vision_numeric(?, 18, 4), ?)
                ON CONFLICT (account_id, currency) DO UPDATE SET balance = excluded.balance,
                  balance_date = excluded.balance_date
                RETURNING account_id, currency, balance, to_char(balance_date, 'YYYY-MM-DD') AS balance_date
                """,
                [
                    .integer(Int64(id.rawValue)), .text(code), .text(SQLArguments.wireText(balance)),
                    .text(date),
                ])
        else { throw SQLRowDecodingError(column: "account_statement_balances", problem: "the upsert returned no row") }
        let stored = try PrecisionDecimal.from(try row.text("balance"))
        return HandlerResult(
            data: .object([
                "account_id": .int(try row.integerId("account_id")), "currency": .string(try row.text("currency")),
                "balance": number(stored.toNumber), "balance_date": .string(try row.text("balance_date")),
                "links": .array([]),
            ]))
    }

    // MARK: - P14 (account operations)

    /// `recipientRepository.getOrCreateSystemId`: the shared SYSTEM recipient, inserted inactive.
    static func systemRecipientId(_ session: BackendSession) throws -> Int {
        let name = RecipientsArea.systemName
        let normalized = RecipientText.normalizeForMatching(name)
        if let row = try session.row("SELECT id FROM recipients WHERE normalized_name = ?", [.text(normalized)]) {
            return try row.integerId("id")
        }
        guard
            let row = try session.row(
                """
                INSERT INTO recipients (name, normalized_name, is_active)
                VALUES (?, ?, 0)
                ON CONFLICT (normalized_name) DO UPDATE SET normalized_name = excluded.normalized_name
                RETURNING id
                """,
                [.text(name), .text(normalized)])
        else {
            throw SQLRowDecodingError(column: "recipients", problem: "the system recipient upsert returned no row")
        }
        return try row.integerId("id")
    }

    /// The account's `balance_parts` for `asOf`, or an empty array without rows.
    static func currentBalanceParts(_ session: BackendSession, id: AccountID) throws -> [Partition] {
        let parts = try session.row(
            """
            SELECT bp.balance_parts
              FROM accounts a
              \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?1"))
             WHERE a.id = ?2
            """,
            [.text(session.today()), .integer(Int64(id.rawValue))])
        return try balanceParts(try parts?.optionalText("balance_parts"))
    }

    /// `previewAccountPortfolioLots`: the account-wide lot event selection.
    static func portfolioLotPreview(_ session: BackendSession, id: AccountID) throws
        -> Answer<OpenAPIOperations.PreviewAccountPortfolioLots.Response>
    {
        guard try getById(session, id) != nil else {
            throw BackendHTTPError.notFound("Account \(id.rawValue) not found")
        }
        let types = WireValue.array([.string("buy"), .string("gift"), .string("sell")]).jsonText
        let rows = try session.rows(
            """
            SELECT id, COUNT(*) OVER () AS eligible
              FROM portfolio_transactions
             WHERE account_id = ? AND type IN (SELECT value FROM json_each(?))
             ORDER BY id ASC
             LIMIT 501
            """,
            [.integer(Int64(id.rawValue)), .text(types)])
        let eligible = (try rows.first.map { Int(try $0.int64("eligible")) }) ?? 0
        let transactionIds = eligible <= 500 ? try rows.map { try $0.integerId("id") } : []
        return Answer(
            .init(
                accountId: id, eligibleCount: eligible, transactionIds: transactionIds.map { TransactionID(rawValue: $0) },
                limit: 500), links: true)
    }

    /// `closeAccount`: an idempotent close, with one zero-out adjustment per non-zero partition.
    static func close(_ session: BackendSession, id: AccountID, body: WireValue?) throws -> HandlerResult {
        var rawHandling: WireValue = .string("")
        if let value = body?.objectValue?["balance_handling"], value != .null { rawHandling = value }
        return try close(session, id: id, handling: looseText(rawHandling))
    }

    /// The close over its typed balance handling (ADR-276): the native service passes the
    /// label directly; the parity envelope keeps the body parse above.
    static func close(_ session: BackendSession, id: AccountID, handling: String) throws -> HandlerResult {
        guard handling == "preserve" || handling == "adjustment" else {  // lint:allow string-literal-compare the two balance_handling labels of accountCloseService
            throw BackendHTTPError.validation(
                "balance_handling is required and must be 'preserve' or 'adjustment'")
        }
        let outcome = try session.transaction { () -> (alreadyClosed: Bool, adjustments: [[String: JSONValue]]) in
            guard let account = try session.row(
                "SELECT id, is_active FROM accounts WHERE id = ?", [.integer(Int64(id.rawValue))])
            else { throw BackendHTTPError.notFound("Account \(id.rawValue) not found") }
            if !(try account.bool("is_active")) { return (true, []) }
            var inserted: [[String: JSONValue]] = []
            if handling == "adjustment" {  // lint:allow string-literal-compare the two balance_handling labels of accountCloseService
                let partitions = try currentBalanceParts(session, id: id)
                var stamped: [(amount: Double, currency: String)] = []
                for part in partitions {
                    let amount = DecimalMoney.roundToCents(part.balance).negated.toNumber
                    if abs(amount) >= 0.005 {
                        stamped.append((amount, part.currency.uppercased()))
                    }
                }
                if !stamped.isEmpty {
                let recipient = try systemRecipientId(session)
                let parts = WireValue.array(
                    stamped.map { pair -> WireValue in
                        WireValue.object(
                            WireObject([
                                ("amount", WireValue.string(SQLArguments.wireText(pair.amount))),
                                ("currency", WireValue.string(pair.currency)),
                            ]))
                    }
                ).jsonText
                let rows = try session.rows(
                    """
                    INSERT INTO transactions
                      (date, amount, currency, memo, account_id, recipient_id, is_transfer, transfer_source, is_active)
                    SELECT ?, vision_numeric(p.value ->> '$.amount', 18, 4), p.value ->> '$.currency',
                           'ACCOUNT CLOSE ADJUSTMENT', ?, ?, 1, 'adjustment', 1
                      FROM (SELECT value FROM json_each(?) ORDER BY key) p
                    RETURNING id, amount, currency, transfer_source
                    """,
                    [
                        .text(session.today()), .integer(Int64(id.rawValue)), .integer(Int64(recipient)),
                        .text(parts),
                    ])
                let insertedRows = try rows.map { (try $0.integerId("id"), $0) }.sorted { $0.0 < $1.0 }.map { $0.1 }
                inserted = try insertedRows.map { row in
                    [
                        "id": .int(try row.integerId("id")),
                        "amount": number(try PrecisionDecimal.from(try row.text("amount")).toNumber),
                        "currency": .string(try row.text("currency")),
                        "transfer_source": .string(try row.text("transfer_source")),
                    ]
                }
                }
            }
            _ = try session.rows(
                """
                UPDATE accounts
                   SET is_active = 0, closed_at = COALESCE(closed_at, now()), updated_at = now()
                 WHERE id = ?
                """,
                [.integer(Int64(id.rawValue))])
            return (false, inserted)
        }
        return HandlerResult(
            data: .object([
                "account_id": .int(id.rawValue), "balance_handling": .string(handling),
                "already_closed": .bool(outcome.alreadyClosed),
                "adjustments": .array(outcome.adjustments.map(JSONValue.object)), "links": .array([]),
            ]))
    }

    /// `mergePreviewQuery`: `?into=` as a strict positive integer, `1e3` refused.
    static func mergePreviewTarget(_ raw: String?) throws -> AccountID {
        if let value = TransactionsArea.validId(.string(raw ?? "")) {
            return AccountID(rawValue: value)
        }
        throw BackendHTTPError.validation("into must be a positive integer account id")
    }

    struct StampRange {
        let minDate: String
        let maxDate: String
    }

    /// `getStampedDateRangesByAccount`: the active stamped rows' date range per account.
    static func stampRanges(_ session: BackendSession, ids: [Int]) throws -> [StampRange] {
        let json = WireValue.array(ids.map(WireValue.int)).jsonText
        return try session.rows(
            """
            SELECT account_id, to_char(MIN(date), 'YYYY-MM-DD') AS min_date, to_char(MAX(date), 'YYYY-MM-DD') AS max_date
              FROM transactions
             WHERE account_id IN (SELECT value FROM json_each(?)) AND is_active = 1 AND balance IS NOT NULL
             GROUP BY account_id
            """,
            [.text(json)]).map {
                StampRange(minDate: try $0.text("min_date"), maxDate: try $0.text("max_date"))
            }
    }

    /// `stampRangesOverlap`: closed ranges, pairwise — lexicographic day text compares as dates.
    static func stampRangesOverlap(_ ranges: [StampRange]) -> Bool {
        for index in ranges.indices {
            for other in ranges[(index + 1)...] where
                ranges[index].minDate <= other.maxDate && other.minDate <= ranges[index].maxDate
            {
                return true
            }
        }
        return false
    }

    /// `getOpeningAnchorsByAccount` then `collidingAnchorCurrencies`.
    static func collidingAnchorCurrencies(_ session: BackendSession, ids: [Int]) throws -> [String] {
        let json = WireValue.array(ids.map(WireValue.int)).jsonText
        let anchors = try session.rows(
            """
            SELECT account_id, currency FROM transactions
             WHERE account_id IN (SELECT value FROM json_each(?)) AND transfer_source = 'opening'
            """,
            [.text(json)])
        var accountsByCurrency: [String: Set<Int>] = [:]
        for anchor in anchors {
            let code = storedCurrencyCode(try anchor.optionalText("currency"))
            accountsByCurrency[code, default: []].insert(try anchor.integerId("account_id"))
        }
        return accountsByCurrency.filter { $0.value.count > 1 }.map(\.key).sorted()
    }

    /// `previewMergeprojectedBalanceParts` — the anchor+delta partitions of survivor + source as
    /// one account: the union relabelled as the survivor over a CTE that shadows `transactions`.
    static func projectedBalanceParts(_ session: BackendSession, target: AccountID, union: [Int]) throws -> [Partition] {
        let unionJson = WireValue.array(union.map(WireValue.int)).jsonText
        let row = try session.row(
            """
            WITH transactions AS (
              SELECT CAST(?2 AS INTEGER) AS account_id, src.date, src.amount, src.currency,
                     src.is_active, src.balance, src.bank_sequence, src.id
                FROM main.transactions src
               WHERE src.account_id IN (SELECT value FROM json_each(?1))
            )
            SELECT bp.balance_parts
              FROM accounts a
              \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?3"))
             WHERE a.id = ?2
            """,
            [.text(unionJson), .integer(Int64(target.rawValue)), .text(session.today())])
        return try balanceParts(try row?.optionalText("balance_parts"))
    }

    /// `countOf`: the rows of one table whose column references the source account.
    static func referenceCount(_ session: BackendSession, table: String, column: String, id: AccountID) throws -> Int {
        let row = try session.row(
            "SELECT COUNT(*) AS n FROM \(table) WHERE \(column) = ?", [.integer(Int64(id.rawValue))])
        return (try row.map { Int(try $0.int64("n")) }) ?? 0
    }

    static func mergePreview(
        _ session: BackendSession, source: AccountID, target: AccountID
    ) throws -> Answer<OpenAPIOperations.PreviewAccountMerge.Response> {
        if target == source { throw BackendHTTPError.validation("An account cannot be merged into itself") }
        guard let targetRow = try session.row("SELECT id, currency FROM accounts WHERE id = ?", [.integer(Int64(target.rawValue))])
        else { throw BackendHTTPError.notFound("Account \(target.rawValue) not found") }
        guard try session.row("SELECT id FROM accounts WHERE id = ?", [.integer(Int64(source.rawValue))]) != nil
        else { throw BackendHTTPError.notFound("Account \(source.rawValue) not found") }
        let targetCurrency = storedCurrencyCode(try targetRow.optionalText("currency"))
        let union = [target.rawValue, source.rawValue]
        let partitions = try projectedBalanceParts(session, target: target, union: union)
        let rates = try latestRatesToEur(session)
        var total = PrecisionDecimal.zero
        var unconverted: [String] = []
        for part in partitions {
            if let converted = try convert(part.balance, from: part.currency, to: targetCurrency, rates: rates) {
                total = total.plus(converted)
            } else if !part.balance.isZero {
                unconverted.append(part.currency)
            }
        }
        func references(_ table: String, _ column: String) throws -> Int {
            try referenceCount(session, table: table, column: column, id: source)
        }
        let preview = OpenAPIOperations.PreviewAccountMerge.Response(
            into: target.rawValue, source: source.rawValue,
            reassigned: .init(
                transactions: try references("transactions", "account_id"),
                planned: try references("planned_transactions", "account_id"),
                portfolio: try references("portfolio_transactions", "account_id"),
                funding: try references("accounts", "funding_account_id")),
            projectedBalance: try ScreenValue.decimal(DecimalMoney.roundToCents(total).toNumber),
            projectedBalanceCurrency: try ScreenValue.currency(targetCurrency),
            balanceParts: try partitions.map {
                .init(currency: try ScreenValue.currency($0.currency), balance: try ScreenValue.decimal($0.balance.toNumber))
            },
            projectedBalanceIncomplete: !unconverted.isEmpty,
            unconvertedCurrencies: try unconverted.map { try ScreenValue.currency($0) },
            stampsInterleaved: try stampRangesOverlap(stampRanges(session, ids: union)),
            openingAnchorCollision: try !collidingAnchorCurrencies(session, ids: union).isEmpty,
            custodyHistory: try mergeCustodyHistory(session, source: source))
        return Answer(preview, links: true)
    }

    /// The most custody records the merge preview lists; the counts cover them all.
    static let maxPreviewCustodyRecords = 50

    /// The imported custody history that makes POST /merge refuse this source (Astra
    /// consolidated C3): the counts `assertNoMergeCustodyHistory` checks, and the records
    /// themselves, newest first, so the person can find the imports to undo.
    static func mergeCustodyHistory(_ session: BackendSession, source: AccountID) throws
        -> OpenAPIOperations.PreviewAccountMerge.Response.CustodyHistory
    {
        let id = SQLValue.integer(Int64(source.rawValue))
        let counts = try session.row(
            """
            SELECT
              (SELECT count(*) FROM portfolio_asset_adjustments WHERE account_id = ?1) AS adjustments,
              (SELECT count(*) FROM portfolio_asset_transfers
                WHERE source_account_id = ?1 OR destination_account_id = ?1) AS transfers
            """, [id])
        let adjustments = Int(try counts?.int64("adjustments") ?? 0)
        let transfers = Int(try counts?.int64("transfers") ?? 0)
        guard adjustments + transfers > 0 else {
            return .init(adjustments: 0, transfers: 0, records: [])
        }
        let rows = try session.rows(
            """
            SELECT * FROM (
              SELECT 'adjustment' AS kind, r.id, r.date, r.units, r.investment_id,
                     NULL AS other_account_id, NULL AS direction, r.import_batch_id
                FROM portfolio_asset_adjustments r WHERE r.account_id = ?1
              UNION ALL
              SELECT 'transfer' AS kind, r.id, r.date, r.units, r.investment_id,
                     CASE WHEN r.source_account_id = ?1 THEN r.destination_account_id ELSE r.source_account_id END,
                     CASE WHEN r.source_account_id = ?1 THEN 'out' ELSE 'in' END, r.import_batch_id
                FROM portfolio_asset_transfers r
               WHERE r.source_account_id = ?1 OR r.destination_account_id = ?1
            ) c
            LEFT JOIN (SELECT id AS inv_id, name AS investment_name, symbol AS investment_symbol FROM investments) i
              ON i.inv_id = c.investment_id
            LEFT JOIN (SELECT id AS batch_id, source_filename FROM portfolio_import_batches) b
              ON b.batch_id = c.import_batch_id
            ORDER BY c.date DESC, c.id DESC
            LIMIT ?2
            """, [id, .integer(Int64(maxPreviewCustodyRecords))])
        return .init(
            adjustments: adjustments, transfers: transfers,
            records: try rows.map { row in
                .init(
                    kind: .init(rawValue: try row.text("kind")) ?? .adjustment, id: try row.integerId("id"),
                    date: try ScreenValue.day(try row.text("date")), units: try row.text("units"),
                    investmentId: try row.integerId("investment_id"),
                    investmentName: try row.optionalText("investment_name"),
                    investmentSymbol: try row.optionalText("investment_symbol"),
                    direction: try row.optionalText("direction").flatMap { .init(rawValue: $0) },
                    otherAccountId: try row.optionalInt64("other_account_id").map { AccountID(rawValue: Int($0)) },
                    importBatchId: try row.integerId("import_batch_id"),
                    importFilename: try row.optionalText("source_filename"))
            })
    }

    /// `mergeBody`: every entry validated as sent, so a malformed entry rejects the whole request.
    static let maxMergeSources = 500

    static func mergeBodySourceIds(_ body: WireValue?) throws -> [Int] {
        var ids: [Int] = []
        guard let object = body?.objectValue else {
            if body == nil || body == .null { return ids }
            throw BackendHTTPError.validation("Invalid input: expected object, received \(body?.validationTypeName ?? "array")")
        }
        guard case .array(let rawIds)? = object["source_ids"] else { return ids }
        if rawIds.count > maxMergeSources {
            throw BackendHTTPError.validation("source_ids must contain at most \(maxMergeSources) accounts")
        }
        var rejected: [String] = []
        for (index, raw) in rawIds.enumerated() {
            if let id = TransactionsArea.validId(raw) {
                ids.append(id)
            } else {
                rejected.append("source_ids[\(index)] (\(raw.jsonText))")
            }
        }
        if !rejected.isEmpty {
            throw BackendHTTPError.validation(
                "source_ids must contain only integers, no accounts were merged: \(rejected.joined(separator: "; "))")
        }
        return ids
    }

    /// `assertMergeFundingCycleSafe`: a repointed funding edge may not close a cycle.
    static func assertMergeFundingCycleSafe(_ session: BackendSession, target: AccountID, sources: [Int]) throws {
        let sourceSet = Set(sources)
        var visited: Set<AccountID> = []
        var current = target
        var traversedRepointedEdge = false
        while !visited.contains(current) {
            visited.insert(current)
            guard
                let account = try getById(session, current),
                let rawParent = account.fundingAccountId
            else { return }
            let parent = sourceSet.contains(rawParent.rawValue) ? target : rawParent
            if parent != rawParent { traversedRepointedEdge = true }
            current = parent
        }
        if traversedRepointedEdge {
            throw BackendHTTPError.validation("Merging these accounts would create a funding-account cycle")
        }
    }

    /// `mergeAccounts`: repoint every reference, then delete the sources — atomically.
    /// Imported custody history (asset adjustments and asset transfers) references its accounts
    /// with ON DELETE RESTRICT, and a transfer between two merged accounts cannot be repointed
    /// (source and destination must differ), so the merge refuses before any write instead of
    /// failing on the source delete (Astra consolidated C3).
    static func assertNoMergeCustodyHistory(_ session: BackendSession, sourceJson: String) throws {
        let row = try session.row(
            """
            SELECT
              (SELECT count(*) FROM portfolio_asset_adjustments
                WHERE account_id IN (SELECT value FROM json_each(?1))) AS adjustments,
              (SELECT count(*) FROM portfolio_asset_transfers
                WHERE source_account_id IN (SELECT value FROM json_each(?1))
                   OR destination_account_id IN (SELECT value FROM json_each(?1))) AS transfers
            """, [.text(sourceJson)])
        let adjustments = Int(try row?.int64("adjustments") ?? 0)
        let transfers = Int(try row?.int64("transfers") ?? 0)
        guard adjustments == 0 && transfers == 0 else {
            throw BackendHTTPError.validation(
                "The account to merge has imported custody history (\(adjustments) asset adjustment(s), "
                    + "\(transfers) asset transfer(s)) that a merge cannot move. "
                    + "Undo the imports that created it, then merge.")
        }
    }

    /// What a merge moved to the surviving account.
    struct Merged: Codable, Equatable {
        struct Reassigned: Codable, Equatable {
            let transactions: Int
            let planned: Int
            let portfolio: Int
            let funding: Int
        }

        let into: AccountID
        let merged: [Int]
        let reassigned: Reassigned
        let stampsInterleaved: Bool
    }

    static func merge(_ session: BackendSession, target: AccountID, sources: [Int]) throws -> Answer<Merged> {
        var seen: Set<Int> = []
        let ids = sources.filter { seen.insert($0).inserted }
        // Here as well as in the route: the screens call this directly, and merging an account
        // into itself would delete it.
        if ids.contains(target.rawValue) {
            throw BackendHTTPError.validation("source_ids must not include the survivor account")
        }
        if ids.isEmpty {
            throw BackendHTTPError.validation("Provide at least one distinct source account to merge")
        }
        return try session.transaction {
            guard let survivor = try getById(session, target) else {
                throw BackendHTTPError.notFound("Account \(target.rawValue) not found")
            }
            let sourceJson = WireValue.array(ids.map(WireValue.int)).jsonText
            let found = try session.rows(
                "SELECT id FROM accounts WHERE id IN (SELECT value FROM json_each(?))", [.text(sourceJson)])
            let foundIds = Set(try found.map { try $0.integerId("id") })
            let missing = ids.filter { !foundIds.contains($0) }
            if !missing.isEmpty {
                throw BackendHTTPError.notFound("Account(s) not found: \(missing.map(String.init).joined(separator: ", "))")
            }
            try assertOpen(survivor)
            try assertMergeFundingCycleSafe(session, target: target, sources: ids)
            try assertNoMergeCustodyHistory(session, sourceJson: sourceJson)
            let union = [target.rawValue] + ids
            let stampsInterleaved = try stampRangesOverlap(stampRanges(session, ids: union))
            let collisions = try collidingAnchorCurrencies(session, ids: union)
            if !collisions.isEmpty {
                throw BackendHTTPError.validation(
                    "More than one of these accounts has an opening balance in \(collisions.joined(separator: ", ")). "
                        + "Remove the opening balance from all but one of them, then merge "
                        + "(an account can hold only one opening balance per currency).")
            }
            let arguments: [SQLValue] = [.integer(Int64(target.rawValue)), .text(sourceJson)]
            // The affected-row count, as the TypeScript repoints read it; no id list is built.
            func repointed(_ sql: String) throws -> Int {
                try session.write(sql, arguments)
            }
            let transactions = try repointed(
                "UPDATE transactions SET account_id = ?1 WHERE account_id IN (SELECT value FROM json_each(?2))")
            // A transfer whose two legs now sit in the survivor breaks the distinct-account
            // rule: release both legs so neither stays excluded from income and spending
            // (Astra report 4, finding 15). Swift only. System legs (anchors, adjustments,
            // trade cash legs) keep their marks.
            try session.write(
                """
                UPDATE transactions SET is_transfer = 0, transfer_peer_id = NULL, transfer_source = NULL
                 WHERE account_id = ?1 AND transfer_source IN ('auto', 'manual')
                   AND transfer_peer_id IN (SELECT id FROM transactions WHERE account_id = ?1)
                """, [.integer(Int64(target.rawValue))])
            let planned = try repointed(
                "UPDATE planned_transactions SET account_id = ?1 WHERE account_id IN (SELECT value FROM json_each(?2))")
            let portfolio = try repointed(
                "UPDATE portfolio_transactions SET account_id = ?1 WHERE account_id IN (SELECT value FROM json_each(?2))")
            _ = try repointed(
                "UPDATE portfolio_import_batches SET account_id = ?1 WHERE account_id IN (SELECT value FROM json_each(?2))")
            let funding = try repointed(
                "UPDATE accounts SET funding_account_id = ?1 WHERE funding_account_id IN (SELECT value FROM json_each(?2))")
            if stampsInterleaved {
                _ = try session.rows(
                    "DELETE FROM account_statement_balances WHERE account_id = ?", [.integer(Int64(target.rawValue))])
            }
            try AccountImportLabels.adopt(session, target: target, sourceJson: sourceJson)
            _ = try session.rows(
                "DELETE FROM accounts WHERE id IN (SELECT value FROM json_each(?)) AND id <> ?",
                [.text(sourceJson), .integer(Int64(target.rawValue))])
            return Answer(
                Merged(
                    into: target, merged: ids,
                    reassigned: .init(transactions: transactions, planned: planned, portfolio: portfolio, funding: funding),
                    stampsInterleaved: stampsInterleaved),
                links: true)
        }
    }

    /// `validateDateString`: `new Date` accepts any `YYYY-MM-DD` with a real month, rolling days.
    static func openingBalanceDate(_ text: String) -> String? {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        func value(_ range: Range<Int>) -> Int { range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) } }
        guard [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy({ (48...57).contains(bytes[$0]) }) else { return nil }
        let month = value(5..<7)
        let day = value(8..<10)
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        return text
    }

    /// The transaction row as `transactionRowSchema` wires it: amounts as decimal text, the
    /// date as its UTC-midnight instant.
    static func rawTransactionJSON(_ row: SQLRow) throws -> JSONValue {
        func nullableId(_ column: String) throws -> JSONValue {
            try row.optionalInt64(column).map { JSONValue.int(Int($0)) } ?? .null
        }
        func nullableText(_ column: String) throws -> JSONValue {
            try row.optionalText(column).map(JSONValue.string) ?? .null
        }
        return .object([
            "id": .int(try row.integerId("id")),
            "date": .string(try row.text("row_date")),
            "amount": .string(try row.text("amount")),
            "currency": .string(try row.text("currency")),
            "balance": try nullableText("balance"),
            "memo": try nullableText("memo"),
            "comment": try nullableText("comment"),
            "recipient_id": .int(try row.integerId("recipient_id")),
            "recipient_bank_account_id": try nullableId("recipient_bank_account_id"),
            "category_id": try nullableId("category_id"),
            "is_active": .bool(try row.bool("is_active")),
            "created_at": .string(try row.instant("created_at").text),
            "updated_at": .string(try row.instant("updated_at").text),
            "import_batch_id": try nullableId("import_batch_id"),
            "matched_pattern_id": try nullableId("matched_pattern_id"),
            "is_transfer": .bool(try row.bool("is_transfer")),
            "transfer_peer_id": try nullableId("transfer_peer_id"),
            "transfer_source": try nullableText("transfer_source"),
            "account_id": try nullableId("account_id"),
            "source_record_hash": try nullableText("source_record_hash"),
            "dedup_fingerprint": try nullableText("dedup_fingerprint"),
            "dedup_fingerprint_version": try nullableId("dedup_fingerprint_version"),
            "bank_sequence": try nullableText("bank_sequence"),
        ])
    }

    /// The `RETURNING` columns of the opening-balance anchor upsert.
    static let anchorColumns = """
        id, to_char(date, 'YYYY-MM-DD') || 'T00:00:00.000Z' AS row_date, amount, currency, balance, memo, comment,
        recipient_id, recipient_bank_account_id, category_id, is_active, created_at, updated_at, import_batch_id,
        matched_pattern_id, is_transfer, transfer_peer_id, transfer_source, account_id, source_record_hash,
        dedup_fingerprint, dedup_fingerprint_version, bank_sequence
        """

    /// What the account screen shows of a saved opening balance.
    struct OpeningBalanceReceipt: Decodable, Equatable {
        let warning: String?
    }

    /// The stored opening-balance anchor of an account and currency, which the dialog edits.
    static func openingAnchor(
        _ session: BackendSession, id: AccountID, currency: CurrencyCode
    ) throws -> OpenAPI.Account.StatementBalancesItem? {
        let row = try session.row(
            """
            SELECT balance, to_char(date, 'YYYY-MM-DD') AS day FROM transactions
             WHERE account_id = ? AND currency = ? AND transfer_source = 'opening' AND is_active = 1
               AND balance IS NOT NULL
            """, [.integer(Int64(id.rawValue)), .text(currency.rawValue)])
        guard let row else { return nil }
        guard let day = CalendarDay(try row.text("day")),
            let balance = Decimal(string: try row.text("balance"), locale: Locale(identifier: "en_US_POSIX"))
        else {
            throw SQLRowDecodingError(column: "transactions", problem: "invalid opening balance")
        }
        return OpenAPI.Account.StatementBalancesItem(currency: currency, balance: balance, balanceDate: day)
    }

    /// No total contains a closed account, so nothing gives it a new balance (A02-8). Swift only.
    static func assertOpen(_ account: AccountRow) throws {
        if !account.isActive {
            throw BackendHTTPError.validation("Reopen the account before changing its ledger balance")
        }
    }

    /// `setOpeningBalance`: stamp or refresh the single opening-balance anchor of an account+currency.
    static func openingBalance(_ session: BackendSession, id: AccountID, body: WireValue?) throws
        -> Answer<OpeningBalanceReceipt>
    {
        let object = body?.objectValue
        var balance = Double.nan
        if let value = object?["balance"], value != .null, value != .string(""), value.wireNumber.isFinite {
            balance = value.wireNumber
        }
        let rawDate = object?["date"]
        let day = (rawDate == nil || rawDate == .null) ? "" : looseText(rawDate)
        var currency: String?
        if let rawCurrency = object?["currency"], rawCurrency != .null, rawCurrency != .string("") {
            currency = TextWhitespace.trim(rawCurrency.wireString.uppercased())
        }
        return try openingBalance(session, id: id, balance: balance, day: day, currency: currency)
    }

    /// The typed opening-balance write (ADR-276): the wire schema's checks on typed values;
    /// the parity envelope keeps the WireValue body parse above.
    static func openingBalance(
        _ session: BackendSession, id: AccountID, balance: Double, day: String, currency: String?
    ) throws -> Answer<OpeningBalanceReceipt> {
        guard let account = try getById(session, id) else {
            throw BackendHTTPError.notFound("Account \(id.rawValue) not found")
        }
        var issues: [String] = []
        if !balance.isFinite { issues.append("balance is required and must be a number") }
        if day.isEmpty {
            issues.append("date is required and must be an ISO date (YYYY-MM-DD)")
        } else if !TransactionsArea.isYmdShape(day) {
            // `validateDateString`'s regex reject keeps its own wording before the
            // month/day range read adds "date is not a valid date".
            issues.append("date must be in YYYY-MM-DD format")
        } else if openingBalanceDate(day) == nil {
            issues.append("date is not a valid date")
        }
        var code: String?
        if let currency, !currency.isEmpty {
            let upper = TextWhitespace.trim(currency.uppercased())
            if isCurrencyCode(upper) {
                code = upper
            } else {
                issues.append("currency must be a 3-letter ISO code")
            }
        }
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        let anchorCurrency = code ?? storedCurrencyCode(account.currency)
        return try session.transaction {
            try assertOpen(account)
            let earliest = try session.row(
                """
                SELECT to_char(MIN(date), 'YYYY-MM-DD') AS earliest
                  FROM transactions
                 WHERE account_id = ? AND is_active = 1 AND currency = ? AND transfer_source IS NOT 'opening'
                """,
                [.integer(Int64(id.rawValue)), .text(anchorCurrency)])
            let warning: String?
            if let earliest, let first = try earliest.optionalText("earliest"), first <= day {
                warning =
                    "Opening-balance date does not precede existing activity; a later import-stamped balance will override this anchor."
            } else {
                warning = nil
            }
            let recipient = try systemRecipientId(session)
            // `followed`: rows of the new day sort after the stored anchor, so an anchor updated in
            // place would have them added on top of the balance the user typed (A02-2).
            let existing = try session.row(
                """
                SELECT o.id, EXISTS (
                         SELECT 1 FROM transactions t
                          WHERE t.account_id = o.account_id AND t.currency = o.currency AND t.date = ?3
                            AND (\(AccountBalanceSQL.chronology("t")), t.id) > (\(AccountBalanceSQL.chronology("o")), o.id)
                       ) AS followed
                  FROM transactions o
                 WHERE o.account_id = ?1 AND o.transfer_source = 'opening' AND o.currency = ?2
                 LIMIT 1
                """,
                [.integer(Int64(id.rawValue)), .text(anchorCurrency), .text(day)])
            let replaced = try existing.flatMap { row in try row.bool("followed") ? Int64(try row.integerId("id")) : nil }
            let balanceText = SQLArguments.wireText(balance)
            let anchor: SQLRow
            if let existing, replaced == nil {
                guard
                    let row = try session.row(
                        """
                        UPDATE transactions
                           SET balance = vision_numeric(?, 18, 4), date = ?, memo = 'OPENING BALANCE',
                               amount = vision_numeric(0, 18, 4), is_active = 1, updated_at = now()
                         WHERE id = ?
                        RETURNING \(AccountsArea.anchorColumns)
                        """,
                        [.text(balanceText), .text(day), .integer(Int64(try existing.integerId("id")))])
                else {
                    throw SQLRowDecodingError(column: "transactions", problem: "the anchor UPDATE returned no row")
                }
                anchor = row
            } else {
                // The unique index allows one opening anchor: the replaced row steps aside first.
                if let replaced {
                    try session.write(
                        "UPDATE transactions SET transfer_source = 'adjustment' WHERE id = ?", [.integer(replaced)])
                }
                let previous: SQLValue = replaced.map(SQLValue.integer) ?? .null
                guard
                    let row = try session.row(
                        """
                        INSERT INTO transactions
                          (date, amount, balance, currency, memo, account_id, recipient_id, is_transfer, transfer_source, is_active,
                           comment, category_id)
                        VALUES (?1, vision_numeric(0, 18, 4), vision_numeric(?2, 18, 4), ?3, 'OPENING BALANCE', ?4, ?5, 1, 'opening', 1,
                           (SELECT comment FROM transactions WHERE id = ?6),
                           (SELECT category_id FROM transactions WHERE id = ?6))
                        RETURNING \(AccountsArea.anchorColumns)
                        """,
                        [
                            .text(day), .text(balanceText), .text(anchorCurrency),
                            .integer(Int64(id.rawValue)), .integer(Int64(recipient)), previous,
                        ])
                else {
                    throw SQLRowDecodingError(column: "transactions", problem: "the anchor INSERT returned no row")
                }
                if let replaced {
                    let stored = Int64(try row.integerId("id"))
                    for table in ["attachments", "transaction_tags", "transaction_splits"] {
                        try session.write(
                            "UPDATE \(table) SET transaction_id = ? WHERE transaction_id = ?",
                            [.integer(stored), .integer(replaced)])
                    }
                    try session.write("DELETE FROM transactions WHERE id = ?", [.integer(replaced)])
                }
                anchor = row
            }
            return Answer(
                value: OpeningBalanceReceipt(warning: warning),
                data: .object([
                    "transaction": try rawTransactionJSON(anchor), "warning": warning.map(JSONValue.string) ?? .null, "links": .array([]),
                ]))
        }
    }

    /// `reconcileAccount`: resolve the account's drift by accepting the ledger or stamping a delta.
    static func reconcile(_ session: BackendSession, id: AccountID, body: WireValue?) throws -> HandlerResult {
        let object = body?.objectValue
        let mode = looseText(object?["mode"] ?? .string(""))
        var currency: String?
        if let rawCurrency = object?["currency"], rawCurrency != .null, rawCurrency != .string("") {
            currency = TextWhitespace.trim(rawCurrency.wireString.uppercased())
        }
        return try reconcile(session, id: id, mode: mode, currency: currency)
    }

    /// The typed reconcile core (ADR-276); the parity envelope keeps the WireValue body parse.
    static func reconcile(_ session: BackendSession, id: AccountID, mode: String, currency: String?) throws
        -> HandlerResult
    {
        guard mode == "accept" || mode == "adjustment" else {  // lint:allow string-literal-compare the two reconcile modes of reconcileService
            throw BackendHTTPError.validation("mode is required and must be 'accept' or 'adjustment'")
        }
        var requestedCode: String?
        if let currency, !currency.isEmpty {
            let code = TextWhitespace.trim(currency.uppercased())
            guard isCurrencyCode(code) else {
                throw BackendHTTPError.validation("currency must be a 3-letter ISO code")
            }
            requestedCode = code
        }
        return try session.transaction {
            guard let account = try getById(session, id) else {
                throw BackendHTTPError.notFound("Account \(id.rawValue) not found")
            }
            let currencyValue: SQLValue = requestedCode.map(SQLValue.text) ?? .null
            let row = try session.row(
                """
                SELECT a.currency AS account_currency, COALESCE(?2, a.currency) AS reconcile_currency,
                       s.balance AS statement_balance, bp.balance_parts
                  FROM accounts a
                  \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?1"))
                  LEFT JOIN account_statement_balances s
                    ON s.account_id = a.id AND s.currency = COALESCE(?2, a.currency)
                 WHERE a.id = ?3
                """,
                [.text(session.today()), currencyValue, .integer(Int64(id.rawValue))])
            guard let row else { throw BackendHTTPError.notFound("Account \(id.rawValue) not found") }
            guard let statementText = try row.optionalText("statement_balance") else {
                throw BackendHTTPError.validation("Account has no statement balance to reconcile against")
            }
            let parts = try balanceParts(try row.optionalText("balance_parts"))
            let fallbackBase = statementPartition(parts, of: account)
            // The statement was read in the account currency; a fallback partition in another
            // currency would post the drift unconverted in that currency (Astra consolidated C1).
            let statementCurrency = storedCurrencyCode(account.currency)
            if requestedCode == nil, fallbackBase.currency.uppercased() != statementCurrency.uppercased() {
                throw BackendHTTPError.validation(
                    "The statement balance is in \(statementCurrency) but the ledger balance is in "
                        + "\(fallbackBase.currency.uppercased()). Choose the currency to reconcile.")
            }
            let reconcileCurrency = (requestedCode ?? fallbackBase.currency).uppercased()
            let exactPart = parts.first { $0.currency.uppercased() == reconcileCurrency }
            let base: Partition
            if requestedCode != nil {
                base = Partition(currency: reconcileCurrency, balance: exactPart?.balance ?? .zero)
            } else {
                base = fallbackBase
            }
            let statement = try PrecisionDecimal.from(statementText).toNumber
            let computed = DecimalMoney.roundToCents(base.balance).toNumber
            let drift = try PrecisionDecimal.from(SQLArguments.wireText(statement))
                .minus(PrecisionDecimal.from(SQLArguments.wireText(computed))).toNumber
            if abs(drift) < 0.005 {
                throw BackendHTTPError.validation("Account is already reconciled (no drift to resolve)")
            }
            if mode == "accept" {  // lint:allow string-literal-compare the two reconcile modes of reconcileService
                guard
                    let upserted = try session.row(
                        """
                        INSERT INTO account_statement_balances (account_id, currency, balance, balance_date)
                        VALUES (?, ?, vision_numeric(?, 18, 4), ?)
                        ON CONFLICT (account_id, currency) DO UPDATE SET balance = excluded.balance,
                          balance_date = excluded.balance_date
                        RETURNING balance
                        """,
                        [
                            .integer(Int64(id.rawValue)), .text(reconcileCurrency),
                            .text(SQLArguments.wireText(computed)), .text(session.today()),
                        ])
                else {
                    throw SQLRowDecodingError(
                        column: "account_statement_balances", problem: "the upsert returned no row")
                }
                return HandlerResult(
                    data: .object([
                        "mode": .string(mode), "drift": .int(0), "currency": .string(reconcileCurrency),
                        "statement_balance": number(try PrecisionDecimal.from(try upserted.text("balance")).toNumber),
                        "computed_balance": number(computed), "transaction": .null, "links": .array([]),
                    ]))
            }
            try assertOpen(account)
            let recipient = try systemRecipientId(session)
            guard
                let inserted = try session.row(
                    """
                    INSERT INTO transactions
                      (date, amount, currency, memo, account_id, recipient_id, is_transfer, transfer_source, is_active)
                    VALUES (?, vision_numeric(?, 18, 4), ?, 'BALANCE ADJUSTMENT', ?, ?, 1, 'adjustment', 1)
                    RETURNING id, amount, transfer_source
                    """,
                    [
                        .text(session.today()), .text(SQLArguments.wireText(drift)), .text(base.currency),
                        .integer(Int64(id.rawValue)), .integer(Int64(recipient)),
                    ])
            else {
                throw SQLRowDecodingError(column: "transactions", problem: "the adjustment INSERT returned no row")
            }
            return HandlerResult(
                data: .object([
                    "mode": .string(mode), "drift": .int(0), "currency": .string(reconcileCurrency),
                    "statement_balance": number(statement), "computed_balance": number(statement),
                    "transaction": .object([
                        "id": .int(try inserted.integerId("id")),
                        "amount": number(try PrecisionDecimal.from(try inserted.text("amount")).toNumber),
                        "transfer_source": .string(try inserted.text("transfer_source")),
                    ]),
                    "links": .array([]),
                ]))
        }
    }
}

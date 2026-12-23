public import Foundation
public import VisionNativeCore

/// The native accounts service of ADR-275: the screens' `AccountsService` served from the
/// in-process areas — the account list and mutations of `AccountsArea`, the portfolio summary
/// and converted totals, the per-account ledger and planned rows, and the lot re-tag — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. Bodies travel
/// through the area's JS value schemas until Phase 2 replaces them; the conversions live at
/// this seam.
public struct BackendAccountsService: AccountsService, Sendable {
    let scope: ServiceScope
    private let followUps: LedgerFollowUps
    private let caches: BackendResponseCaches

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(
            database: dependencies.database, followUps: dependencies.followUps, caches: dependencies.caches)
    }

    init(database: BackendDatabase, followUps: LedgerFollowUps, caches: BackendResponseCaches) {
        scope = ServiceScope(database)
        self.followUps = followUps
        self.caches = caches
    }

    public func accounts(active: String) async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll(active), page: nil, caches: caches)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    public func portfolioAccountRows(currency: CurrencyCode) async throws -> AccountPortfolioSummary {
        try await call { session in
            let summary = try InfoFiguresArea.portfolioSummary(
                session, target: currency.rawValue, all: false, caches: caches)
            let rows = try summary.data.decode(PortfolioAccountRowsRequest.Response.self)
            return AccountPortfolioSummary(byAccount: rows.byAccount, accountTotals: rows.accountTotals)
        }
    }

    public func accountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals {
        try await call { session in
            let totals = try AccountsArea.accountTotals(session, target: currency.rawValue, caches: caches)
            return try totals.data.decode(OpenAPI.AccountTotals.self)
        }
    }

    public func ledger(accountId: AccountID, offset: Int, limit: Int) async throws -> AccountLedgerPage {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.accountId = accountId
            query.filters.active = true
            query.limit = IntegralDouble(value: Double(limit))
            query.offset = IntegralDouble(value: Double(offset))
            query.sortBy = "date"
            query.sortDir = "desc"
            query.includeBalance = true
            let page = try TransactionsArea.list(session, query)
            let list = try page.data.decode(OpenAPI.TransactionList.self)
            return AccountLedgerPage(rows: list.items.map(AccountLedgerRow.init), total: list.total)
        }
    }

    public func plannedRows(accountId: AccountID) async throws -> AccountPlannedPage {
        try await call { session in
            var filters = PlannedArea.Filters()
            filters.accountId = accountId
            filters.isExecuted = false
            filters.active = true
            let page = try PlannedArea.getAll(session, filters, limit: 5000, offset: 0)
            // `getAll` answers the rows themselves, not a list object (Astra report 9 #5).
            let rows = try JSONValue.array(page.0.map(\.json)).decode([OpenAPI.PlannedTransaction].self)
            return AccountPlannedPage(rows: rows.map(AccountPlannedRow.init), total: page.1)
        }
    }

    public func createAccount(_ body: OpenAPI.AccountCreate) async throws -> AccountID {
        try await perform {
            let fields = try AccountsArea.sanitize(body)
            return try await run { session in
                let created = try AccountsArea.create(session, fields)
                return try created.data.decode(OpenAPIOperations.CreateAccount.Response.self).id
            }
        }
    }

    public func updateAccount(id: AccountID, patch: AccountPatch) async throws {
        try await perform {
            let fields = try AccountsArea.sanitize(patch)
            try await run { session in
                _ = try AccountsArea.update(session, id: id, fields)
            }
        }
    }

    public func deleteAccount(id: AccountID) async throws {
        try await call { session in
            _ = try AccountsArea.remove(session, id: id)
        }
    }

    public func setOpeningBalance(
        id: AccountID, balance: Decimal, date: String, currency: CurrencyCode
    ) async throws -> String? {
        let result = try await call { session in
            try AccountsArea.openingBalance(
                session, id: id, balance: NSDecimalNumber(decimal: balance).doubleValue, day: date, currency: currency.rawValue)
        }
        followUps.scheduleAggregationRefresh()
        return result.data["warning"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    public func statementHistory(
        id: AccountID, currency: CurrencyCode
    ) async throws -> [OpenAPI.Account.StatementBalancesItem]? {
        try await call { session in
            try session.rows(
                """
                SELECT balance, balance_date FROM account_statement_history
                WHERE account_id = ? AND currency = ? ORDER BY id DESC LIMIT 20
                """, [.integer(Int64(id.rawValue)), .text(currency.rawValue)]
            ).map { row in
                guard let date = CalendarDay(try row.text("balance_date")),
                    let balance = Decimal(string: try row.text("balance"), locale: Locale(identifier: "en_US_POSIX"))
                else {
                    throw SQLRowDecodingError(column: "account_statement_history", problem: "invalid reading")
                }
                return OpenAPI.Account.StatementBalancesItem(currency: currency, balance: balance, balanceDate: date)
            }
        }
    }

    public func setStatementBalance(
        id: AccountID, currency: CurrencyCode, balance: Decimal, date: String
    ) async throws {
        try await call { session in
            _ = try AccountsArea.setStatementBalance(
                session, id: id, currency: currency.rawValue,
                balance: NSDecimalNumber(decimal: balance).doubleValue, date: date)
        }
    }

    public func reconcile(
        id: AccountID, mode: ReconcileMode, currency: CurrencyCode, reading: StatementReading?
    ) async throws {
        try await call { session in
            try session.transaction {
                if let reading {
                    _ = try AccountsArea.setStatementBalance(
                        session, id: id, currency: currency.rawValue,
                        balance: NSDecimalNumber(decimal: reading.balance).doubleValue, date: reading.date)
                }
                _ = try AccountsArea.reconcile(session, id: id, mode: mode.rawValue, currency: currency.rawValue)
            }
        }
        followUps.scheduleAggregationRefresh()
    }

    public func mergePreview(sourceId: AccountID, targetId: AccountID) async throws -> AccountMergePreview {
        try await call { session in
            let data = try AccountsArea.mergePreview(session, source: sourceId, target: targetId).data
                .decode(OpenAPIOperations.PreviewAccountMerge.Response.self)
            return AccountMergePreview(
                into: data.into.map(AccountID.init(rawValue:)) ?? targetId,
                source: data.source.map(AccountID.init(rawValue:)) ?? sourceId,
                transactions: data.reassigned?.transactions ?? 0, planned: data.reassigned?.planned ?? 0,
                projectedBalance: data.projectedBalance ?? 0,
                projectedBalanceCurrency: data.projectedBalanceCurrency,
                balanceParts: (data.balanceParts ?? []).map { part in
                    OpenAPI.Account.BalancePartsItem(currency: part.currency, balance: part.balance)
                },
                projectedBalanceIncomplete: data.projectedBalanceIncomplete ?? false,
                unconvertedCurrencies: data.unconvertedCurrencies ?? [],
                stampsInterleaved: data.stampsInterleaved ?? false,
                openingBalancesCollide: data.openingAnchorCollision ?? false,
                custody: .init(data.custodyHistory))
        }
    }

    public func merge(targetId: AccountID, sourceIds: [AccountID]) async throws -> AccountMergeCounts {
        let answer = try await call { session in
            try AccountsArea.merge(session, target: targetId, sources: sourceIds.map(\.rawValue)).data
                .decode(JSONValue.self)
        }
        let reassigned = answer["reassigned"]?.objectValue
        return AccountMergeCounts(
            transactions: reassigned?["transactions"].flatMap(Self.wholeNumber) ?? 0,
            planned: reassigned?["planned"].flatMap(Self.wholeNumber) ?? 0)
    }

    public func closeAccount(id: AccountID, balanceHandling: CloseBalanceHandling) async throws {
        _ = try await call { session in
            try AccountsArea.close(session, id: id, handling: balanceHandling.rawValue)
        }
        followUps.scheduleAggregationRefresh()
    }

    public func lotPreview(accountId: AccountID) async throws -> AccountLotPreview {
        try await call { session in
            let data = try AccountsArea.portfolioLotPreview(session, id: accountId).data
                .decode(OpenAPIOperations.PreviewAccountPortfolioLots.Response.self)
            return AccountLotPreview(
                accountId: data.accountId, eligibleCount: data.eligibleCount,
                transactionIds: data.transactionIds, limit: data.limit)
        }
    }

    public func retagLots(_ request: LotRetagRequest) async throws -> LotRetagReceipt {
        let input = PortfolioTransactionsArea.RetagRequest(
            transactionIds: request.transactionIds.map(\.rawValue),
            fromAccountId: request.fromAccountId.rawValue,
            toAccountId: request.toAccountId?.rawValue,
            idempotencyKey: request.idempotencyKey)
        return try await call { session in
            let receipt = try PortfolioTransactionsArea.retag(session, input).data
                .decode(LotRetagOperation.Response.self)
            return LotRetagReceipt(movedCount: receipt.movedCount)
        }
    }

    // MARK: - The seam's helpers


    /// A typed request body as the area's JS schema reads it.
    static func items(of page: HandlerResult) throws -> JSONValue {
        guard let items = page.data["items"] else {
            throw DomainError.internal("the account page lost its shape")
        }
        return items
    }

    static func wholeNumber(_ value: JSONValue?) -> Int? {
        if case .int(let number) = value { return number }
        if case .double(let number) = value { return number.isFinite ? IntegralDouble.saturating(number) : nil }
        return nil
    }
}

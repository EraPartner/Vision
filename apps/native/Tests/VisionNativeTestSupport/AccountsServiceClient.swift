public import Foundation
public import VisionNativeCore

extension APIClient: AccountsService {
    public func accounts(active: String) async throws -> [OpenAPI.Account] {
        try await send(OpenAPIOperations.GetAccounts(active: active)).items
    }

    public func portfolioAccountRows(currency: CurrencyCode) async throws -> AccountPortfolioSummary {
        let data = try await send(PortfolioAccountRowsRequest(currency: currency))
        return AccountPortfolioSummary(byAccount: data.byAccount, accountTotals: data.accountTotals)
    }

    public func accountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals {
        try await send(OpenAPIOperations.GetAccountTotals(currency: currency))
    }

    public func ledger(accountId: AccountID, offset: Int, limit: Int) async throws -> AccountLedgerPage {
        let list = try await send(
            OpenAPIOperations.GetTransactions(
                limit: limit, offset: offset, accountId: accountId, sortBy: "date", sortDir: "desc",
                includeBalance: true))
        return AccountLedgerPage(rows: list.items.map(AccountLedgerRow.init), total: list.total)
    }

    public func plannedRows(accountId: AccountID) async throws -> AccountPlannedPage {
        let list = try await send(
            OpenAPIOperations.GetPlannedTransactions(limit: 5000, accountId: accountId, isExecuted: false, active: true))
        return AccountPlannedPage(rows: list.items.map(AccountPlannedRow.init), total: list.total)
    }

    public func createAccount(_ body: OpenAPI.AccountCreate) async throws -> AccountID {
        try await send(OpenAPIOperations.CreateAccount(body: body)).id
    }

    public func updateAccount(id: AccountID, patch: AccountPatch) async throws {
        _ = try await send(AccountPatchRequest(id: id, patch: patch))
    }

    public func deleteAccount(id: AccountID) async throws {
        _ = try await send(OpenAPIOperations.DeleteAccount(id: id))
    }

    public func setOpeningBalance(id: AccountID, balance: Decimal, date: String, currency: CurrencyCode) async throws -> String? {
        let answer = try await send(
            OpenAPIOperations.SetAccountOpeningBalance(
                id: id, body: .init(balance: balance, date: CalendarDay(validating: date), currency: currency)))
        return answer.objectValue?["warning"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    public func setStatementBalance(id: AccountID, currency: CurrencyCode, balance: Decimal, date: String) async throws {
        _ = try await send(
            OpenAPIOperations.SetAccountStatementBalance(
                id: id, currency: currency, body: .init(balance: balance, date: CalendarDay(validating: date))))
    }

    public func reconcile(
        id: AccountID, mode: ReconcileMode, currency: CurrencyCode, reading: StatementReading?
    ) async throws {
        if let reading {
            try await setStatementBalance(id: id, currency: currency, balance: reading.balance, date: reading.date)
        }
        _ = try await send(OpenAPIOperations.ReconcileAccount(id: id, body: .init(mode: .init(rawValue: mode.rawValue), currency: currency)))
    }

    public func mergePreview(sourceId: AccountID, targetId: AccountID) async throws -> AccountMergePreview {
        let data = try await send(OpenAPIOperations.PreviewAccountMerge(id: sourceId, into: targetId.rawValue))
        return AccountMergePreview(
            into: data.into.map(AccountID.init(rawValue:)) ?? targetId,
            source: data.source.map(AccountID.init(rawValue:)) ?? sourceId,
            transactions: data.reassigned?.transactions ?? 0, planned: data.reassigned?.planned ?? 0,
            projectedBalance: data.projectedBalance ?? 0, projectedBalanceCurrency: data.projectedBalanceCurrency,
            balanceParts: (data.balanceParts ?? []).map { part in
                OpenAPI.Account.BalancePartsItem(currency: part.currency, balance: part.balance)
            },
            projectedBalanceIncomplete: data.projectedBalanceIncomplete ?? false,
            unconvertedCurrencies: data.unconvertedCurrencies ?? [], stampsInterleaved: data.stampsInterleaved ?? false,
            balancesOnBoth: data.balancesOnBoth ?? false,
            openingBalancesCollide: data.openingAnchorCollision ?? false, custody: .init(data.custodyHistory))
    }

    public func merge(targetId: AccountID, sourceIds: [AccountID]) async throws -> AccountMergeCounts {
        let answer = try await send(OpenAPIOperations.MergeAccounts(id: targetId, body: .init(sourceIds: sourceIds)))
        let reassigned = answer.objectValue?["reassigned"]?.objectValue
        return AccountMergeCounts(
            transactions: reassigned?["transactions"].flatMap(Self.wholeNumber) ?? 0,
            planned: reassigned?["planned"].flatMap(Self.wholeNumber) ?? 0)
    }

    public func closeAccount(id: AccountID, balanceHandling: CloseBalanceHandling) async throws {
        _ = try await send(OpenAPIOperations.CloseAccount(id: id, body: .init(balanceHandling: .init(rawValue: balanceHandling.rawValue))))
    }

    public func lotPreview(accountId: AccountID) async throws -> AccountLotPreview {
        let data = try await send(OpenAPIOperations.PreviewAccountPortfolioLots(id: accountId))
        return AccountLotPreview(
            accountId: data.accountId, eligibleCount: data.eligibleCount, transactionIds: data.transactionIds,
            limit: data.limit)
    }

    public func retagLots(_ request: LotRetagRequest) async throws -> LotRetagReceipt {
        let receipt = try await send(LotRetagOperation(request: request))
        return LotRetagReceipt(movedCount: receipt.movedCount)
    }
}

/// `PATCH /api/accounts/{id}` (operationId `updateAccount`) with `AccountPatch`. The answer
/// is not read (the web refetches the list), so any body is accepted.
public struct AccountPatchRequest: APIOperation {
    public typealias Response = APIEmpty
    public static let operationId = OpenAPIOperations.UpdateAccount.operationId
    public static let method = OpenAPIOperations.UpdateAccount.method
    public static let pathTemplate = OpenAPIOperations.UpdateAccount.pathTemplate

    public let id: AccountID
    public let patch: AccountPatch

    public init(id: AccountID, patch: AccountPatch) {
        self.id = id
        self.patch = patch
    }

    public var path: String { OpenAPIOperations.UpdateAccount(id: id, body: OpenAPI.AccountUpdate()).path }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(patch)
    }
}

/// `PUT /api/investments/transactions/broker` (operationId `bulkRetagPortfolioTransactions`):
/// the generated body drops a `nil` `to_account_id`, but the field is required and `null`
/// means Unassigned.
public struct LotRetagOperation: APIOperation {
    public typealias Response = OpenAPI.PortfolioBrokerRetagReceipt
    public static let operationId = OpenAPIOperations.BulkRetagPortfolioTransactions.operationId
    public static let method = OpenAPIOperations.BulkRetagPortfolioTransactions.method
    public static let pathTemplate = OpenAPIOperations.BulkRetagPortfolioTransactions.pathTemplate

    public let request: LotRetagRequest

    public init(request: LotRetagRequest) {
        self.request = request
    }

    public var path: String { Self.pathTemplate }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(request)
    }
}

/// `GET /api/info/portfolio-summary?currency=` (operationId `getPortfolioSummary`): the spec
/// types its response as the whole envelope (`allOf`), which the generator takes for the
/// `data`, so this request reads the one part the accounts screens need.
public struct PortfolioAccountRowsRequest: APIOperation {
    public static let operationId = OpenAPIOperations.GetPortfolioSummary.operationId
    public static let method = OpenAPIOperations.GetPortfolioSummary.method
    public static let pathTemplate = OpenAPIOperations.GetPortfolioSummary.pathTemplate

    /// `data.byAccount` and `data.accountTotals`; absent reads as no rows.
    public struct Response: Decodable, Equatable, Sendable {
        public let byAccount: [PortfolioAccountRow]
        public let accountTotals: [PortfolioAccountTotalsRow]

        enum CodingKeys: String, CodingKey {
            case byAccount, accountTotals
        }

        public init(byAccount: [PortfolioAccountRow], accountTotals: [PortfolioAccountTotalsRow] = []) {
            self.byAccount = byAccount
            self.accountTotals = accountTotals
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            byAccount = try container.decodeIfPresent([PortfolioAccountRow].self, forKey: .byAccount) ?? []
            accountTotals =
                try container.decodeIfPresent([PortfolioAccountTotalsRow].self, forKey: .accountTotals) ?? []
        }
    }

    public let currency: CurrencyCode

    public init(currency: CurrencyCode) {
        self.currency = currency
    }

    public var path: String { Self.pathTemplate }

    public var queryItems: [URLQueryItem] {
        OpenAPIOperations.GetPortfolioSummary(currency: currency).queryItems
    }
}

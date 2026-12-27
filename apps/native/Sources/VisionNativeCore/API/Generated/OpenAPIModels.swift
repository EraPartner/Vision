// Hand-maintained Swift source (ADR-280). It was once generated from openapi.yaml;
// that generator is gone and this file is now the source of truth: edit it directly.

public import Foundation

/// The OpenAPI component schemas that the operations the app calls use. Calendar days are `CalendarDay` and timestamps `Instant`; numbers are
/// `Decimal`; ids, currencies, string enums and oneOf unions are typed (`OpenAPIIdentifiers.swift`,
/// `CurrencyCode`, enums with `.unknown`, enums with associated values).
public enum OpenAPI {}

extension OpenAPI {
    public struct Account: Codable, Equatable, Sendable {
        public let id: AccountID
        public let name: String
        public let displayName: String?
        public let institution: String?
        /// ISO 4217 currency code
        public let currency: CurrencyCode
        public let type: AccountType
        public let liquidityClass: LiquidityClass
        public let spendable: Bool
        public let inNetWorth: Bool
        public let taxWrapper: TaxWrapper
        public let owner: Owner
        public let multiCurrencyCash: Bool
        public let hasCashSleeve: Bool
        public let fundingAccountId: AccountID?
        /// Authoritative statement readings per native currency (ADR-089 D2).
        public let statementBalances: [StatementBalancesItem]?
        /// The account's anchor+delta computed balance (ADR-094), denominated in `currency`. On a
        /// multi-currency account each currency partition is computed separately and converted into
        /// `currency` at the latest stored exchange rate, so this figure moves with exchange rates. A
        /// partition without a stored source or target rate is excluded rather than converted at a
        /// built-in constant or 1:1; when that happens `balance_incomplete` is true, the currency is
        /// listed in `unconverted_currencies` and the native amount is available in `balance_parts`.
        public let computedBalance: Decimal?
        /// Native per-currency ledger balances; only returned by the list endpoint.
        public let balanceParts: [BalancePartsItem]?
        /// Whether computed_balance excludes at least one partition because a conversion rate is
        /// unavailable; only returned by the list endpoint.
        public let balanceIncomplete: Bool?
        /// Currency codes excluded from computed_balance because a conversion rate is unavailable; only
        /// returned by the list endpoint.
        public let unconvertedCurrencies: [CurrencyCode]?
        /// The reconciliation base: the computed balance of the single currency partition the selected
        /// statement reading is a statement for, in `reconcilable_currency` and NOT FX-converted.
        /// Equals `computed_balance` for a single-currency account and differs on a multi-currency one,
        /// so the reconcile dialog previews an entered reading against THIS figure — it is what `POST
        /// /accounts/{id}/reconcile` resolves against. The declared `currency` partition wins whenever
        /// it exists, including at exactly zero. Zero/sub-cent filtering applies only to the fallback
        /// when that partition is absent. Only returned by the list endpoint.
        public let reconcilableBalance: Decimal?
        /// Currency of `reconcilable_balance` and `drift` — normally `currency`, but the account's sole
        /// funded partition's code when the declared currency partition is absent and the ledger
        /// contains one funded foreign partition. Only returned by the list endpoint.
        public let reconcilableCurrency: CurrencyCode?
        /// selected statement balance − reconcilable_balance, in `reconcilable_currency` (ADR-094);
        /// null if no statement balance. Native-currency by design — never statement balance −
        /// computed_balance, which on a multi-currency account would make the badge move with the daily
        /// exchange rate.
        public let drift: Decimal?
        /// YYYY-MM-DD date of the stamped statement balance anchoring computed_balance (WP-A1
        /// provenance); absent when nothing is stamped. Only returned by the list endpoint.
        public let anchorDate: CalendarDay?
        /// Active ledger entries after the anchor, or all active entries when unstamped — the "{n}
        /// entries since" / "sum of {n} entries" figure (WP-A1 provenance). Only returned by the list
        /// endpoint.
        public let postAnchorCount: Int?
        /// Currency codes (sorted) that have a stamped balance row on or before today, so a
        /// per-currency opening balance knows which partitions are already anchored; absent when
        /// nothing is stamped. Only returned by the list endpoint.
        public let anchoredCurrencies: [CurrencyCode]?
        /// Whether the account has any active ledger rows; only returned by the list endpoint.
        public let hasTransactions: Bool?
        public let isActive: Bool
        /// Server-stamped when the account is closed (is_active=false); cleared on reactivate (ADR-088
        /// addendum, D5)
        public let closedAt: Instant?
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: AccountID, name: String, displayName: String? = nil, institution: String? = nil, currency: CurrencyCode, type: AccountType, liquidityClass: LiquidityClass, spendable: Bool, inNetWorth: Bool, taxWrapper: TaxWrapper, owner: Owner, multiCurrencyCash: Bool, hasCashSleeve: Bool, fundingAccountId: AccountID? = nil, statementBalances: [StatementBalancesItem]? = nil, computedBalance: Decimal? = nil, balanceParts: [BalancePartsItem]? = nil, balanceIncomplete: Bool? = nil, unconvertedCurrencies: [CurrencyCode]? = nil, reconcilableBalance: Decimal? = nil, reconcilableCurrency: CurrencyCode? = nil, drift: Decimal? = nil, anchorDate: CalendarDay? = nil, postAnchorCount: Int? = nil, anchoredCurrencies: [CurrencyCode]? = nil, hasTransactions: Bool? = nil, isActive: Bool, closedAt: Instant? = nil, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.name = name
            self.displayName = displayName
            self.institution = institution
            self.currency = currency
            self.type = type
            self.liquidityClass = liquidityClass
            self.spendable = spendable
            self.inNetWorth = inNetWorth
            self.taxWrapper = taxWrapper
            self.owner = owner
            self.multiCurrencyCash = multiCurrencyCash
            self.hasCashSleeve = hasCashSleeve
            self.fundingAccountId = fundingAccountId
            self.statementBalances = statementBalances
            self.computedBalance = computedBalance
            self.balanceParts = balanceParts
            self.balanceIncomplete = balanceIncomplete
            self.unconvertedCurrencies = unconvertedCurrencies
            self.reconcilableBalance = reconcilableBalance
            self.reconcilableCurrency = reconcilableCurrency
            self.drift = drift
            self.anchorDate = anchorDate
            self.postAnchorCount = postAnchorCount
            self.anchoredCurrencies = anchoredCurrencies
            self.hasTransactions = hasTransactions
            self.isActive = isActive
            self.closedAt = closedAt
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case displayName = "display_name"
            case institution = "institution"
            case currency = "currency"
            case type = "type"
            case liquidityClass = "liquidity_class"
            case spendable = "spendable"
            case inNetWorth = "in_net_worth"
            case taxWrapper = "tax_wrapper"
            case owner = "owner"
            case multiCurrencyCash = "multi_currency_cash"
            case hasCashSleeve = "has_cash_sleeve"
            case fundingAccountId = "funding_account_id"
            case statementBalances = "statement_balances"
            case computedBalance = "computed_balance"
            case balanceParts = "balance_parts"
            case balanceIncomplete = "balance_incomplete"
            case unconvertedCurrencies = "unconverted_currencies"
            case reconcilableBalance = "reconcilable_balance"
            case reconcilableCurrency = "reconcilable_currency"
            case drift = "drift"
            case anchorDate = "anchor_date"
            case postAnchorCount = "post_anchor_count"
            case anchoredCurrencies = "anchored_currencies"
            case hasTransactions = "has_transactions"
            case isActive = "is_active"
            case closedAt = "closed_at"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum AccountType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case checking
            case savings
            case brokerage
            case cryptoExchange
            case wallet
            case pension
            case liability
            case unknown(String)

            public static var allKnownCases: [AccountType] {
                [.checking, .savings, .brokerage, .cryptoExchange, .wallet, .pension, .liability]
            }

            public static var allCases: [AccountType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "checking": self = .checking
                case "savings": self = .savings
                case "brokerage": self = .brokerage
                case "crypto_exchange": self = .cryptoExchange
                case "wallet": self = .wallet
                case "pension": self = .pension
                case "liability": self = .liability
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .checking: return "checking"
                case .savings: return "savings"
                case .brokerage: return "brokerage"
                case .cryptoExchange: return "crypto_exchange"
                case .wallet: return "wallet"
                case .pension: return "pension"
                case .liability: return "liability"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum LiquidityClass: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case liquid
            case semiLiquid
            case illiquid
            case unknown(String)

            public static var allKnownCases: [LiquidityClass] {
                [.liquid, .semiLiquid, .illiquid]
            }

            public static var allCases: [LiquidityClass] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "liquid": self = .liquid
                case "semi_liquid": self = .semiLiquid
                case "illiquid": self = .illiquid
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .liquid: return "liquid"
                case .semiLiquid: return "semi_liquid"
                case .illiquid: return "illiquid"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum TaxWrapper: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case none
            case pension
            case taxAdvantaged
            case unknown(String)

            public static var allKnownCases: [TaxWrapper] {
                [.none, .pension, .taxAdvantaged]
            }

            public static var allCases: [TaxWrapper] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "none": self = .none
                case "pension": self = .pension
                case "tax_advantaged": self = .taxAdvantaged
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .none: return "none"
                case .pension: return "pension"
                case .taxAdvantaged: return "tax_advantaged"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Owner: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case me
            case partner
            case joint
            case unknown(String)

            public static var allKnownCases: [Owner] {
                [.me, .partner, .joint]
            }

            public static var allCases: [Owner] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "me": self = .me
                case "partner": self = .partner
                case "joint": self = .joint
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .me: return "me"
                case .partner: return "partner"
                case .joint: return "joint"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct StatementBalancesItem: Codable, Equatable, Sendable {
            public let currency: CurrencyCode
            public let balance: Decimal
            public let balanceDate: CalendarDay

            public init(currency: CurrencyCode, balance: Decimal, balanceDate: CalendarDay) {
                self.currency = currency
                self.balance = balance
                self.balanceDate = balanceDate
            }

            enum CodingKeys: String, CodingKey {
                case currency = "currency"
                case balance = "balance"
                case balanceDate = "balance_date"
            }
        }

        public struct BalancePartsItem: Codable, Equatable, Sendable {
            public let currency: CurrencyCode
            public let balance: Decimal

            public init(currency: CurrencyCode, balance: Decimal) {
                self.currency = currency
                self.balance = balance
            }

            enum CodingKeys: String, CodingKey {
                case currency = "currency"
                case balance = "balance"
            }
        }
    }

    public struct AccountCreate: Codable, Equatable, Sendable {
        public let name: String
        public let displayName: String?
        public let institution: String?
        public let currency: CurrencyCode?
        public let type: AccountCreateType?
        public let liquidityClass: LiquidityClass?
        public let spendable: Bool?
        public let inNetWorth: Bool?
        public let taxWrapper: TaxWrapper?
        public let owner: Owner?
        public let multiCurrencyCash: Bool?
        public let hasCashSleeve: Bool?
        public let fundingAccountId: AccountID?

        public init(name: String, displayName: String? = nil, institution: String? = nil, currency: CurrencyCode? = nil, type: AccountCreateType? = nil, liquidityClass: LiquidityClass? = nil, spendable: Bool? = nil, inNetWorth: Bool? = nil, taxWrapper: TaxWrapper? = nil, owner: Owner? = nil, multiCurrencyCash: Bool? = nil, hasCashSleeve: Bool? = nil, fundingAccountId: AccountID? = nil) {
            self.name = name
            self.displayName = displayName
            self.institution = institution
            self.currency = currency
            self.type = type
            self.liquidityClass = liquidityClass
            self.spendable = spendable
            self.inNetWorth = inNetWorth
            self.taxWrapper = taxWrapper
            self.owner = owner
            self.multiCurrencyCash = multiCurrencyCash
            self.hasCashSleeve = hasCashSleeve
            self.fundingAccountId = fundingAccountId
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case displayName = "display_name"
            case institution = "institution"
            case currency = "currency"
            case type = "type"
            case liquidityClass = "liquidity_class"
            case spendable = "spendable"
            case inNetWorth = "in_net_worth"
            case taxWrapper = "tax_wrapper"
            case owner = "owner"
            case multiCurrencyCash = "multi_currency_cash"
            case hasCashSleeve = "has_cash_sleeve"
            case fundingAccountId = "funding_account_id"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum AccountCreateType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case checking
            case savings
            case brokerage
            case cryptoExchange
            case wallet
            case pension
            case liability
            case unknown(String)

            public static var allKnownCases: [AccountCreateType] {
                [.checking, .savings, .brokerage, .cryptoExchange, .wallet, .pension, .liability]
            }

            public static var allCases: [AccountCreateType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "checking": self = .checking
                case "savings": self = .savings
                case "brokerage": self = .brokerage
                case "crypto_exchange": self = .cryptoExchange
                case "wallet": self = .wallet
                case "pension": self = .pension
                case "liability": self = .liability
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .checking: return "checking"
                case .savings: return "savings"
                case .brokerage: return "brokerage"
                case .cryptoExchange: return "crypto_exchange"
                case .wallet: return "wallet"
                case .pension: return "pension"
                case .liability: return "liability"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum LiquidityClass: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case liquid
            case semiLiquid
            case illiquid
            case unknown(String)

            public static var allKnownCases: [LiquidityClass] {
                [.liquid, .semiLiquid, .illiquid]
            }

            public static var allCases: [LiquidityClass] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "liquid": self = .liquid
                case "semi_liquid": self = .semiLiquid
                case "illiquid": self = .illiquid
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .liquid: return "liquid"
                case .semiLiquid: return "semi_liquid"
                case .illiquid: return "illiquid"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum TaxWrapper: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case none
            case pension
            case taxAdvantaged
            case unknown(String)

            public static var allKnownCases: [TaxWrapper] {
                [.none, .pension, .taxAdvantaged]
            }

            public static var allCases: [TaxWrapper] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "none": self = .none
                case "pension": self = .pension
                case "tax_advantaged": self = .taxAdvantaged
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .none: return "none"
                case .pension: return "pension"
                case .taxAdvantaged: return "tax_advantaged"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Owner: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case me
            case partner
            case joint
            case unknown(String)

            public static var allKnownCases: [Owner] {
                [.me, .partner, .joint]
            }

            public static var allCases: [Owner] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "me": self = .me
                case "partner": self = .partner
                case "joint": self = .joint
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .me: return "me"
                case .partner: return "partner"
                case .joint: return "joint"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct AccountGroupTotal: Codable, Equatable, Sendable {
        /// cash + holdings.
        public let total: Decimal
        /// Converted ledger balances; crypto_exchange and wallet accounts excluded.
        public let cash: Decimal
        /// Portfolio-summary position value of the group's portfolio-type accounts.
        public let holdings: Decimal
        /// The portfolio summary could not be computed; holdings is 0.
        public let holdingsUnavailable: Bool
        /// Accounts with a balance partition left out for want of a stored rate.
        public let unconvertedCount: Int
        public let unconvertedCurrencies: [CurrencyCode]

        public init(total: Decimal, cash: Decimal, holdings: Decimal, holdingsUnavailable: Bool, unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode]) {
            self.total = total
            self.cash = cash
            self.holdings = holdings
            self.holdingsUnavailable = holdingsUnavailable
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case cash = "cash"
            case holdings = "holdings"
            case holdingsUnavailable = "holdings_unavailable"
            case unconvertedCount = "unconverted_count"
            case unconvertedCurrencies = "unconverted_currencies"
        }
    }

    public struct AccountList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int?
        public let offset: Int?
        public let items: [OpenAPI.Account]
        public let links: [OpenAPI.Link]?

        public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.Account], links: [OpenAPI.Link]? = nil) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
        }
    }

    public struct AccountTotals: Codable, Equatable, Sendable {
        public let currency: CurrencyCode
        /// Active, in_net_worth accounts outside brokerage, crypto_exchange and wallet.
        public let netCash: NetCash
        public let groups: Groups
        public let accounts: [AccountsItem]

        public init(currency: CurrencyCode, netCash: NetCash, groups: Groups, accounts: [AccountsItem]) {
            self.currency = currency
            self.netCash = netCash
            self.groups = groups
            self.accounts = accounts
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case netCash = "net_cash"
            case groups = "groups"
            case accounts = "accounts"
        }

        public struct NetCash: Codable, Equatable, Sendable {
            public let total: Decimal
            public let unconvertedCount: Int
            public let unconvertedCurrencies: [CurrencyCode]

            public init(total: Decimal, unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode]) {
                self.total = total
                self.unconvertedCount = unconvertedCount
                self.unconvertedCurrencies = unconvertedCurrencies
            }

            enum CodingKeys: String, CodingKey {
                case total = "total"
                case unconvertedCount = "unconverted_count"
                case unconvertedCurrencies = "unconverted_currencies"
            }
        }

        public struct Groups: Codable, Equatable, Sendable {
            public let cash: OpenAPI.AccountGroupTotal
            public let portfolio: OpenAPI.AccountGroupTotal
            public let liabilities: OpenAPI.AccountGroupTotal
            public let archived: OpenAPI.AccountGroupTotal

            public init(cash: OpenAPI.AccountGroupTotal, portfolio: OpenAPI.AccountGroupTotal, liabilities: OpenAPI.AccountGroupTotal, archived: OpenAPI.AccountGroupTotal) {
                self.cash = cash
                self.portfolio = portfolio
                self.liabilities = liabilities
                self.archived = archived
            }

            enum CodingKeys: String, CodingKey {
                case cash = "cash"
                case portfolio = "portfolio"
                case liabilities = "liabilities"
                case archived = "archived"
            }
        }

        public struct AccountsItem: Codable, Equatable, Sendable {
            public let id: AccountID
            public let group: Group
            /// Sum of the account's convertible balance partitions.
            public let convertedBalance: Decimal
            public let unconvertedCurrencies: [CurrencyCode]

            public init(id: AccountID, group: Group, convertedBalance: Decimal, unconvertedCurrencies: [CurrencyCode]) {
                self.id = id
                self.group = group
                self.convertedBalance = convertedBalance
                self.unconvertedCurrencies = unconvertedCurrencies
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
                case group = "group"
                case convertedBalance = "converted_balance"
                case unconvertedCurrencies = "unconverted_currencies"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Group: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case cash
                case portfolio
                case liabilities
                case archived
                case unknown(String)

                public static var allKnownCases: [Group] {
                    [.cash, .portfolio, .liabilities, .archived]
                }

                public static var allCases: [Group] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "cash": self = .cash
                    case "portfolio": self = .portfolio
                    case "liabilities": self = .liabilities
                    case "archived": self = .archived
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .cash: return "cash"
                    case .portfolio: return "portfolio"
                    case .liabilities: return "liabilities"
                    case .archived: return "archived"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AccountUpdate: Codable, Equatable, Sendable {
        public let name: String?
        public let displayName: Nullable<String>
        public let institution: Nullable<String>
        public let currency: CurrencyCode?
        public let type: AccountUpdateType?
        public let liquidityClass: LiquidityClass?
        public let spendable: Bool?
        public let inNetWorth: Bool?
        public let taxWrapper: TaxWrapper?
        public let owner: Owner?
        public let multiCurrencyCash: Bool?
        public let hasCashSleeve: Bool?
        public let fundingAccountId: AccountID?
        public let isActive: Bool?

        public init(name: String? = nil, displayName: Nullable<String> = .absent, institution: Nullable<String> = .absent, currency: CurrencyCode? = nil, type: AccountUpdateType? = nil, liquidityClass: LiquidityClass? = nil, spendable: Bool? = nil, inNetWorth: Bool? = nil, taxWrapper: TaxWrapper? = nil, owner: Owner? = nil, multiCurrencyCash: Bool? = nil, hasCashSleeve: Bool? = nil, fundingAccountId: AccountID? = nil, isActive: Bool? = nil) {
            self.name = name
            self.displayName = displayName
            self.institution = institution
            self.currency = currency
            self.type = type
            self.liquidityClass = liquidityClass
            self.spendable = spendable
            self.inNetWorth = inNetWorth
            self.taxWrapper = taxWrapper
            self.owner = owner
            self.multiCurrencyCash = multiCurrencyCash
            self.hasCashSleeve = hasCashSleeve
            self.fundingAccountId = fundingAccountId
            self.isActive = isActive
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case displayName = "display_name"
            case institution = "institution"
            case currency = "currency"
            case type = "type"
            case liquidityClass = "liquidity_class"
            case spendable = "spendable"
            case inNetWorth = "in_net_worth"
            case taxWrapper = "tax_wrapper"
            case owner = "owner"
            case multiCurrencyCash = "multi_currency_cash"
            case hasCashSleeve = "has_cash_sleeve"
            case fundingAccountId = "funding_account_id"
            case isActive = "is_active"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decodeIfPresent(String.self, forKey: .name)
            self.displayName = try container.decodeNullable(String.self, forKey: .displayName)
            self.institution = try container.decodeNullable(String.self, forKey: .institution)
            self.currency = try container.decodeIfPresent(CurrencyCode.self, forKey: .currency)
            self.type = try container.decodeIfPresent(AccountUpdateType.self, forKey: .type)
            self.liquidityClass = try container.decodeIfPresent(LiquidityClass.self, forKey: .liquidityClass)
            self.spendable = try container.decodeIfPresent(Bool.self, forKey: .spendable)
            self.inNetWorth = try container.decodeIfPresent(Bool.self, forKey: .inNetWorth)
            self.taxWrapper = try container.decodeIfPresent(TaxWrapper.self, forKey: .taxWrapper)
            self.owner = try container.decodeIfPresent(Owner.self, forKey: .owner)
            self.multiCurrencyCash = try container.decodeIfPresent(Bool.self, forKey: .multiCurrencyCash)
            self.hasCashSleeve = try container.decodeIfPresent(Bool.self, forKey: .hasCashSleeve)
            self.fundingAccountId = try container.decodeIfPresent(AccountID.self, forKey: .fundingAccountId)
            self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeNullable(displayName, forKey: .displayName)
            try container.encodeNullable(institution, forKey: .institution)
            try container.encodeIfPresent(currency, forKey: .currency)
            try container.encodeIfPresent(type, forKey: .type)
            try container.encodeIfPresent(liquidityClass, forKey: .liquidityClass)
            try container.encodeIfPresent(spendable, forKey: .spendable)
            try container.encodeIfPresent(inNetWorth, forKey: .inNetWorth)
            try container.encodeIfPresent(taxWrapper, forKey: .taxWrapper)
            try container.encodeIfPresent(owner, forKey: .owner)
            try container.encodeIfPresent(multiCurrencyCash, forKey: .multiCurrencyCash)
            try container.encodeIfPresent(hasCashSleeve, forKey: .hasCashSleeve)
            try container.encodeIfPresent(fundingAccountId, forKey: .fundingAccountId)
            try container.encodeIfPresent(isActive, forKey: .isActive)
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum AccountUpdateType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case checking
            case savings
            case brokerage
            case cryptoExchange
            case wallet
            case pension
            case liability
            case unknown(String)

            public static var allKnownCases: [AccountUpdateType] {
                [.checking, .savings, .brokerage, .cryptoExchange, .wallet, .pension, .liability]
            }

            public static var allCases: [AccountUpdateType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "checking": self = .checking
                case "savings": self = .savings
                case "brokerage": self = .brokerage
                case "crypto_exchange": self = .cryptoExchange
                case "wallet": self = .wallet
                case "pension": self = .pension
                case "liability": self = .liability
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .checking: return "checking"
                case .savings: return "savings"
                case .brokerage: return "brokerage"
                case .cryptoExchange: return "crypto_exchange"
                case .wallet: return "wallet"
                case .pension: return "pension"
                case .liability: return "liability"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum LiquidityClass: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case liquid
            case semiLiquid
            case illiquid
            case unknown(String)

            public static var allKnownCases: [LiquidityClass] {
                [.liquid, .semiLiquid, .illiquid]
            }

            public static var allCases: [LiquidityClass] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "liquid": self = .liquid
                case "semi_liquid": self = .semiLiquid
                case "illiquid": self = .illiquid
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .liquid: return "liquid"
                case .semiLiquid: return "semi_liquid"
                case .illiquid: return "illiquid"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum TaxWrapper: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case none
            case pension
            case taxAdvantaged
            case unknown(String)

            public static var allKnownCases: [TaxWrapper] {
                [.none, .pension, .taxAdvantaged]
            }

            public static var allCases: [TaxWrapper] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "none": self = .none
                case "pension": self = .pension
                case "tax_advantaged": self = .taxAdvantaged
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .none: return "none"
                case .pension: return "pension"
                case .taxAdvantaged: return "tax_advantaged"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Owner: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case me
            case partner
            case joint
            case unknown(String)

            public static var allKnownCases: [Owner] {
                [.me, .partner, .joint]
            }

            public static var allCases: [Owner] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "me": self = .me
                case "partner": self = .partner
                case "joint": self = .joint
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .me: return "me"
                case .partner: return "partner"
                case .joint: return "joint"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct AggregationCategoryPivot: Codable, Equatable, Sendable {
        public let data: OpenAPI.CategoryPivotData
        public let meta: OpenAPI.AggregationMeta

        public init(data: OpenAPI.CategoryPivotData, meta: OpenAPI.AggregationMeta) {
            self.data = data
            self.meta = meta
        }

        enum CodingKeys: String, CodingKey {
            case data = "data"
            case meta = "meta"
        }
    }

    public struct AggregationForecast: Codable, Equatable, Sendable {
        public let data: Data
        public let meta: OpenAPI.AggregationMeta

        public init(data: Data, meta: OpenAPI.AggregationMeta) {
            self.data = data
            self.meta = meta
        }

        enum CodingKeys: String, CodingKey {
            case data = "data"
            case meta = "meta"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let methods: [JSONValue]

            public init(methods: [JSONValue]) {
                self.methods = methods
            }

            enum CodingKeys: String, CodingKey {
                case methods = "methods"
            }
        }
    }

    /// Provenance of an aggregation payload (ADR-011): when it was computed and whether it came from a
    /// materialized view (`mv`), a live query (`live`) or a forecast cache (`cache`).
    public struct AggregationMeta: Codable, Equatable, Sendable {
        public let computedAt: Instant
        public let source: String

        public init(computedAt: Instant, source: String) {
            self.computedAt = computedAt
            self.source = source
        }

        enum CodingKeys: String, CodingKey {
            case computedAt = "computedAt"
            case source = "source"
        }
    }

    public struct AggregationPeriodPivot: Codable, Equatable, Sendable {
        public let data: Data
        public let meta: OpenAPI.AggregationMeta

        public init(data: Data, meta: OpenAPI.AggregationMeta) {
            self.data = data
            self.meta = meta
        }

        enum CodingKeys: String, CodingKey {
            case data = "data"
            case meta = "meta"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let conversion: OpenAPI.PeriodPivotConversion

            public init(conversion: OpenAPI.PeriodPivotConversion) {
                self.conversion = conversion
            }

            enum CodingKeys: String, CodingKey {
                case conversion = "conversion"
            }
        }
    }

    public struct AggregationUnconverted: Codable, Equatable, Sendable {
        public let data: OpenAPI.UnconvertedAmounts
        public let meta: OpenAPI.AggregationMeta

        public init(data: OpenAPI.UnconvertedAmounts, meta: OpenAPI.AggregationMeta) {
            self.data = data
            self.meta = meta
        }

        enum CodingKeys: String, CodingKey {
            case data = "data"
            case meta = "meta"
        }
    }

    public struct AiAnalysisEditProposal: Codable, Equatable, Sendable {
        public let schemaVersion: Int
        public let savedAnalysisId: SavedAnalysisID
        public let baseVersion: Int
        public let rationale: String
        public let operations: [OperationsItem]

        public init(schemaVersion: Int, savedAnalysisId: SavedAnalysisID, baseVersion: Int, rationale: String, operations: [OperationsItem]) {
            self.schemaVersion = schemaVersion
            self.savedAnalysisId = savedAnalysisId
            self.baseVersion = baseVersion
            self.rationale = rationale
            self.operations = operations
        }

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schemaVersion"
            case savedAnalysisId = "savedAnalysisId"
            case baseVersion = "baseVersion"
            case rationale = "rationale"
            case operations = "operations"
        }

        public struct OperationsItem: Codable, Equatable, Sendable {
            public let op: Op
            public let path: String
            public let value: JSONValue?

            public init(op: Op, path: String, value: JSONValue? = nil) {
                self.op = op
                self.path = path
                self.value = value
            }

            enum CodingKeys: String, CodingKey {
                case op = "op"
                case path = "path"
                case value = "value"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Op: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case add
                case replace
                case remove
                case unknown(String)

                public static var allKnownCases: [Op] {
                    [.add, .replace, .remove]
                }

                public static var allCases: [Op] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "add": self = .add
                    case "replace": self = .replace
                    case "remove": self = .remove
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .add: return "add"
                    case .replace: return "replace"
                    case .remove: return "remove"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AiConversation: Codable, Equatable, Sendable {
        public let id: AiConversationID
        public let title: String
        public let model: String
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: AiConversationID, title: String, model: String, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.title = title
            self.model = model
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case title = "title"
            case model = "model"
            case createdAt = "createdAt"
            case updatedAt = "updatedAt"
        }
    }

    public struct AiConversationDetail: Codable, Equatable, Sendable {
        public let conversation: OpenAPI.AiConversation
        public let messages: [OpenAPI.AiMessage]

        public init(conversation: OpenAPI.AiConversation, messages: [OpenAPI.AiMessage]) {
            self.conversation = conversation
            self.messages = messages
        }

        enum CodingKeys: String, CodingKey {
            case conversation = "conversation"
            case messages = "messages"
        }
    }

    public struct AiInvestigationRequest: Codable, Equatable, Sendable {
        public let question: String
        public let route: Route?
        public let researchMode: ResearchMode?
        /// Explicit public-only search text; never derived from question.
        public let publicWebQuery: String?
        public let publicSymbols: [String]?
        public let publicMacroQueries: [String]?
        public let clarification: String?
        /// Ollama model name, or the configured default when omitted.
        public let model: String?
        public let depth: Depth?
        public let language: Language?
        public let scope: Scope
        public let savedAnalysisId: SavedAnalysisID?

        public init(question: String, route: Route? = nil, researchMode: ResearchMode? = nil, publicWebQuery: String? = nil, publicSymbols: [String]? = nil, publicMacroQueries: [String]? = nil, clarification: String? = nil, model: String? = nil, depth: Depth? = nil, language: Language? = nil, scope: Scope, savedAnalysisId: SavedAnalysisID? = nil) {
            self.question = question
            self.route = route
            self.researchMode = researchMode
            self.publicWebQuery = publicWebQuery
            self.publicSymbols = publicSymbols
            self.publicMacroQueries = publicMacroQueries
            self.clarification = clarification
            self.model = model
            self.depth = depth
            self.language = language
            self.scope = scope
            self.savedAnalysisId = savedAnalysisId
        }

        enum CodingKeys: String, CodingKey {
            case question = "question"
            case route = "route"
            case researchMode = "researchMode"
            case publicWebQuery = "publicWebQuery"
            case publicSymbols = "publicSymbols"
            case publicMacroQueries = "publicMacroQueries"
            case clarification = "clarification"
            case model = "model"
            case depth = "depth"
            case language = "language"
            case scope = "scope"
            case savedAnalysisId = "savedAnalysisId"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Route: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case local
            case unknown(String)

            public static var allKnownCases: [Route] {
                [.local]
            }

            public static var allCases: [Route] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "local": self = .local
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .local: return "local"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ResearchMode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case localOnly
            case publicProviders
            case publicWeb
            case unknown(String)

            public static var allKnownCases: [ResearchMode] {
                [.localOnly, .publicProviders, .publicWeb]
            }

            public static var allCases: [ResearchMode] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "local-only": self = .localOnly
                case "public-providers": self = .publicProviders
                case "public-web": self = .publicWeb
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .localOnly: return "local-only"
                case .publicProviders: return "public-providers"
                case .publicWeb: return "public-web"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Depth: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case quick
            case detailed
            case unknown(String)

            public static var allKnownCases: [Depth] {
                [.quick, .detailed]
            }

            public static var allCases: [Depth] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "quick": self = .quick
                case "detailed": self = .detailed
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .quick: return "quick"
                case .detailed: return "detailed"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Language: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case en
            case nl
            case unknown(String)

            public static var allKnownCases: [Language] {
                [.en, .nl]
            }

            public static var allCases: [Language] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "en": self = .en
                case "nl": self = .nl
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .en: return "en"
                case .nl: return "nl"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct Scope: Codable, Equatable, Sendable {
            public let workspaces: [WorkspacesItem]
            public let accountIds: [AccountID]?
            public let investmentIds: [InvestmentID]?
            public let dateFrom: CalendarDay?
            public let dateTo: CalendarDay?
            public let currency: CurrencyCode?
            public let constraints: [String]?

            public init(workspaces: [WorkspacesItem], accountIds: [AccountID]? = nil, investmentIds: [InvestmentID]? = nil, dateFrom: CalendarDay? = nil, dateTo: CalendarDay? = nil, currency: CurrencyCode? = nil, constraints: [String]? = nil) {
                self.workspaces = workspaces
                self.accountIds = accountIds
                self.investmentIds = investmentIds
                self.dateFrom = dateFrom
                self.dateTo = dateTo
                self.currency = currency
                self.constraints = constraints
            }

            enum CodingKeys: String, CodingKey {
                case workspaces = "workspaces"
                case accountIds = "accountIds"
                case investmentIds = "investmentIds"
                case dateFrom = "dateFrom"
                case dateTo = "dateTo"
                case currency = "currency"
                case constraints = "constraints"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum WorkspacesItem: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case budgeting
                case portfolio
                case research
                case crossWorkspace
                case unknown(String)

                public static var allKnownCases: [WorkspacesItem] {
                    [.budgeting, .portfolio, .research, .crossWorkspace]
                }

                public static var allCases: [WorkspacesItem] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "budgeting": self = .budgeting
                    case "portfolio": self = .portfolio
                    case "research": self = .research
                    case "cross-workspace": self = .crossWorkspace
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .budgeting: return "budgeting"
                    case .portfolio: return "portfolio"
                    case .research: return "research"
                    case .crossWorkspace: return "cross-workspace"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AiMessage: Codable, Equatable, Sendable {
        public let id: AiMessageID
        public let conversationId: AiConversationID
        public let role: Role
        public let content: String?
        public let toolName: String?
        public let toolArgs: JSONValue?
        public let toolResult: JSONValue?
        public let toolPresentation: OpenAPI.AiToolPresentation?
        public let status: Status
        public let createdAt: Instant

        public init(id: AiMessageID, conversationId: AiConversationID, role: Role, content: String? = nil, toolName: String? = nil, toolArgs: JSONValue? = nil, toolResult: JSONValue? = nil, toolPresentation: OpenAPI.AiToolPresentation? = nil, status: Status, createdAt: Instant) {
            self.id = id
            self.conversationId = conversationId
            self.role = role
            self.content = content
            self.toolName = toolName
            self.toolArgs = toolArgs
            self.toolResult = toolResult
            self.toolPresentation = toolPresentation
            self.status = status
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case conversationId = "conversationId"
            case role = "role"
            case content = "content"
            case toolName = "toolName"
            case toolArgs = "toolArgs"
            case toolResult = "toolResult"
            case toolPresentation = "toolPresentation"
            case status = "status"
            case createdAt = "createdAt"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Role: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case user
            case assistant
            case tool
            case system
            case unknown(String)

            public static var allKnownCases: [Role] {
                [.user, .assistant, .tool, .system]
            }

            public static var allCases: [Role] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "user": self = .user
                case "assistant": self = .assistant
                case "tool": self = .tool
                case "system": self = .system
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .user: return "user"
                case .assistant: return "assistant"
                case .tool: return "tool"
                case .system: return "system"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case complete
            case streaming
            case aborted
            case error
            case unknown(String)

            public static var allKnownCases: [Status] {
                [.complete, .streaming, .aborted, .error]
            }

            public static var allCases: [Status] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "complete": self = .complete
                case "streaming": self = .streaming
                case "aborted": self = .aborted
                case "error": self = .error
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .complete: return "complete"
                case .streaming: return "streaming"
                case .aborted: return "aborted"
                case .error: return "error"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct AiModelFit: Codable, Equatable, Sendable {
        public let model: String
        public let totalMemoryBytes: Int
        public let weightBytes: Int?
        public let kvBytesPerToken: Int?
        public let maxNumCtx: Int?

        public init(model: String, totalMemoryBytes: Int, weightBytes: Int? = nil, kvBytesPerToken: Int? = nil, maxNumCtx: Int? = nil) {
            self.model = model
            self.totalMemoryBytes = totalMemoryBytes
            self.weightBytes = weightBytes
            self.kvBytesPerToken = kvBytesPerToken
            self.maxNumCtx = maxNumCtx
        }

        enum CodingKeys: String, CodingKey {
            case model = "model"
            case totalMemoryBytes = "totalMemoryBytes"
            case weightBytes = "weightBytes"
            case kvBytesPerToken = "kvBytesPerToken"
            case maxNumCtx = "maxNumCtx"
        }
    }

    public struct AiModelResidencyRequest: Codable, Equatable, Sendable {
        /// Defaults to the configured default model.
        public let model: String?

        public init(model: String? = nil) {
            self.model = model
        }

        enum CodingKeys: String, CodingKey {
            case model = "model"
        }
    }

    /// Additive outgoing-message metadata inferred by shared TypeScript from the original JSON tool
    /// result; stored results and provider prompts remain unchanged. Nested array rows and first-row
    /// ordered keys retain the existing web behavior.
    public struct AiToolPresentation: Codable, Equatable, Sendable {
        public let renderAs: String
        public let rows: [JSONValue]
        public let columns: [String]
        public let xKey: String
        public let yKeys: [String]
        public let rowCount: Int
        public let pieRenderable: Bool
        /// Empty when the first y key is unavailable or the source numeric sum is not positive;
        /// otherwise retains negative values and Recharts default sector composition.
        public let pieRows: [PieRowsItem]

        public init(renderAs: String, rows: [JSONValue], columns: [String], xKey: String, yKeys: [String], rowCount: Int, pieRenderable: Bool, pieRows: [PieRowsItem]) {
            self.renderAs = renderAs
            self.rows = rows
            self.columns = columns
            self.xKey = xKey
            self.yKeys = yKeys
            self.rowCount = rowCount
            self.pieRenderable = pieRenderable
            self.pieRows = pieRows
        }

        enum CodingKeys: String, CodingKey {
            case renderAs = "renderAs"
            case rows = "rows"
            case columns = "columns"
            case xKey = "xKey"
            case yKeys = "yKeys"
            case rowCount = "rowCount"
            case pieRenderable = "pieRenderable"
            case pieRows = "pieRows"
        }

        public struct PieRowsItem: Codable, Equatable, Sendable {
            public let name: String
            public let value: Decimal
            public let percent: Decimal
            public let labelPercent: Decimal
            public let startAngle: Decimal
            public let endAngle: Decimal

            public init(name: String, value: Decimal, percent: Decimal, labelPercent: Decimal, startAngle: Decimal, endAngle: Decimal) {
                self.name = name
                self.value = value
                self.percent = percent
                self.labelPercent = labelPercent
                self.startAngle = startAngle
                self.endAngle = endAngle
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case value = "value"
                case percent = "percent"
                case labelPercent = "labelPercent"
                case startAngle = "startAngle"
                case endAngle = "endAngle"
            }
        }
    }

    public struct AnalysisColumnRef: Codable, Equatable, Sendable {
        public let id: AnalysisColumnID

        public init(id: AnalysisColumnID) {
            self.id = id
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
        }
    }

    public struct AnalysisMonitor: Codable, Equatable, Sendable {
        public let id: AnalysisMonitorID
        public let kind: Kind
        public let title: String
        public let enabled: Bool
        public let savedAnalysisId: SavedAnalysisID?
        public let dossierId: ResearchDossierID?
        public let historicalTargetId: String
        public let targetLabel: String
        public let targetAvailable: Bool
        public let fieldId: String?
        public let `operator`: Operator?
        public let threshold: String?
        public let intervalMinutes: Int
        public let cooldownMinutes: Int
        public let nextDueAt: Instant
        public let lastCheckedAt: Instant?
        public let lastStatus: String?
        public let lastObservation: OpenAPI.AnalysisMonitorObservation?
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: AnalysisMonitorID, kind: Kind, title: String, enabled: Bool, savedAnalysisId: SavedAnalysisID? = nil, dossierId: ResearchDossierID? = nil, historicalTargetId: String, targetLabel: String, targetAvailable: Bool, fieldId: String? = nil, `operator`: Operator? = nil, threshold: String? = nil, intervalMinutes: Int, cooldownMinutes: Int, nextDueAt: Instant, lastCheckedAt: Instant? = nil, lastStatus: String? = nil, lastObservation: OpenAPI.AnalysisMonitorObservation? = nil, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.kind = kind
            self.title = title
            self.enabled = enabled
            self.savedAnalysisId = savedAnalysisId
            self.dossierId = dossierId
            self.historicalTargetId = historicalTargetId
            self.targetLabel = targetLabel
            self.targetAvailable = targetAvailable
            self.fieldId = fieldId
            self.operator = `operator`
            self.threshold = threshold
            self.intervalMinutes = intervalMinutes
            self.cooldownMinutes = cooldownMinutes
            self.nextDueAt = nextDueAt
            self.lastCheckedAt = lastCheckedAt
            self.lastStatus = lastStatus
            self.lastObservation = lastObservation
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case kind = "kind"
            case title = "title"
            case enabled = "enabled"
            case savedAnalysisId = "savedAnalysisId"
            case dossierId = "dossierId"
            case historicalTargetId = "historicalTargetId"
            case targetLabel = "targetLabel"
            case targetAvailable = "targetAvailable"
            case fieldId = "fieldId"
            case `operator` = "operator"
            case threshold = "threshold"
            case intervalMinutes = "intervalMinutes"
            case cooldownMinutes = "cooldownMinutes"
            case nextDueAt = "nextDueAt"
            case lastCheckedAt = "lastCheckedAt"
            case lastStatus = "lastStatus"
            case lastObservation = "lastObservation"
            case createdAt = "createdAt"
            case updatedAt = "updatedAt"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case analysisThreshold
            case dossierEvidence
            case unknown(String)

            public static var allKnownCases: [Kind] {
                [.analysisThreshold, .dossierEvidence]
            }

            public static var allCases: [Kind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "analysis-threshold": self = .analysisThreshold
                case "dossier-evidence": self = .dossierEvidence
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .analysisThreshold: return "analysis-threshold"
                case .dossierEvidence: return "dossier-evidence"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Operator: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case above
            case below
            case unknown(String)

            public static var allKnownCases: [Operator] {
                [.above, .below]
            }

            public static var allCases: [Operator] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "above": self = .above
                case "below": self = .below
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .above: return "above"
                case .below: return "below"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    /// Tells its branches apart by `kind`. An unlisted value decodes to `.unknown` and encodes back unchanged.
    public enum AnalysisMonitorCreate: Codable, Equatable, Sendable {
        case analysisThreshold(AnalysisThresholdVariant)
        case dossierEvidence(DossierEvidenceVariant)
        case unknown(JSONValue)

        private enum TagKey: String, CodingKey {
            case tag = "kind"
        }

        public init(from decoder: any Decoder) throws {
            let probe = try decoder.container(keyedBy: TagKey.self)
            switch try probe.decode(String.self, forKey: .tag) {
            case "analysis-threshold": self = .analysisThreshold(try AnalysisThresholdVariant(from: decoder))
            case "dossier-evidence": self = .dossierEvidence(try DossierEvidenceVariant(from: decoder))
            default: self = .unknown(try JSONValue(from: decoder))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .analysisThreshold(let value): try value.encode(to: encoder)
            case .dossierEvidence(let value): try value.encode(to: encoder)
            case .unknown(let value): try value.encode(to: encoder)
            }
        }

        public struct AnalysisThresholdVariant: Codable, Equatable, Sendable {
            public let kind: Kind
            public let title: String
            public let savedAnalysisId: SavedAnalysisID
            public let fieldId: String
            public let `operator`: Operator
            /// Exact decimal string; never a JSON number.
            public let threshold: String
            public let intervalMinutes: Int?
            public let cooldownMinutes: Int?

            public init(kind: Kind, title: String, savedAnalysisId: SavedAnalysisID, fieldId: String, `operator`: Operator, threshold: String, intervalMinutes: Int? = nil, cooldownMinutes: Int? = nil) {
                self.kind = kind
                self.title = title
                self.savedAnalysisId = savedAnalysisId
                self.fieldId = fieldId
                self.operator = `operator`
                self.threshold = threshold
                self.intervalMinutes = intervalMinutes
                self.cooldownMinutes = cooldownMinutes
            }

            enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case title = "title"
                case savedAnalysisId = "savedAnalysisId"
                case fieldId = "fieldId"
                case `operator` = "operator"
                case threshold = "threshold"
                case intervalMinutes = "intervalMinutes"
                case cooldownMinutes = "cooldownMinutes"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case analysisThreshold
                case unknown(String)

                public static var allKnownCases: [Kind] {
                    [.analysisThreshold]
                }

                public static var allCases: [Kind] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "analysis-threshold": self = .analysisThreshold
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .analysisThreshold: return "analysis-threshold"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Operator: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case above
                case below
                case unknown(String)

                public static var allKnownCases: [Operator] {
                    [.above, .below]
                }

                public static var allCases: [Operator] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "above": self = .above
                    case "below": self = .below
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .above: return "above"
                    case .below: return "below"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct DossierEvidenceVariant: Codable, Equatable, Sendable {
            public let kind: Kind
            public let title: String
            public let dossierId: ResearchDossierID
            public let intervalMinutes: Int?
            public let cooldownMinutes: Int?

            public init(kind: Kind, title: String, dossierId: ResearchDossierID, intervalMinutes: Int? = nil, cooldownMinutes: Int? = nil) {
                self.kind = kind
                self.title = title
                self.dossierId = dossierId
                self.intervalMinutes = intervalMinutes
                self.cooldownMinutes = cooldownMinutes
            }

            enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case title = "title"
                case dossierId = "dossierId"
                case intervalMinutes = "intervalMinutes"
                case cooldownMinutes = "cooldownMinutes"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case dossierEvidence
                case unknown(String)

                public static var allKnownCases: [Kind] {
                    [.dossierEvidence]
                }

                public static var allCases: [Kind] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "dossier-evidence": self = .dossierEvidence
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .dossierEvidence: return "dossier-evidence"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AnalysisMonitorEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.AnalysisMonitor?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.AnalysisMonitor? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct AnalysisMonitorListEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: Data?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: Data? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let items: [OpenAPI.AnalysisMonitor]
            public let total: Int
            public let limit: Int
            public let offset: Int

            public init(items: [OpenAPI.AnalysisMonitor], total: Int, limit: Int, offset: Int) {
                self.items = items
                self.total = total
                self.limit = limit
                self.offset = offset
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
                case limit = "limit"
                case offset = "offset"
            }
        }
    }

    public struct AnalysisMonitorNotification: Codable, Equatable, Sendable {
        public let id: AnalysisMonitorNotificationID
        public let monitorId: AnalysisMonitorID
        public let observationId: AnalysisMonitorObservationID
        public let kind: Kind
        public let title: String
        public let reasonCode: String
        public let reason: String
        public let previousValue: String?
        public let currentValue: String?
        public let createdAt: Instant
        public let readAt: Instant?

        public init(id: AnalysisMonitorNotificationID, monitorId: AnalysisMonitorID, observationId: AnalysisMonitorObservationID, kind: Kind, title: String, reasonCode: String, reason: String, previousValue: String? = nil, currentValue: String? = nil, createdAt: Instant, readAt: Instant? = nil) {
            self.id = id
            self.monitorId = monitorId
            self.observationId = observationId
            self.kind = kind
            self.title = title
            self.reasonCode = reasonCode
            self.reason = reason
            self.previousValue = previousValue
            self.currentValue = currentValue
            self.createdAt = createdAt
            self.readAt = readAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case monitorId = "monitorId"
            case observationId = "observationId"
            case kind = "kind"
            case title = "title"
            case reasonCode = "reasonCode"
            case reason = "reason"
            case previousValue = "previousValue"
            case currentValue = "currentValue"
            case createdAt = "createdAt"
            case readAt = "readAt"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case analysisThreshold
            case dossierEvidence
            case unknown(String)

            public static var allKnownCases: [Kind] {
                [.analysisThreshold, .dossierEvidence]
            }

            public static var allCases: [Kind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "analysis-threshold": self = .analysisThreshold
                case "dossier-evidence": self = .dossierEvidence
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .analysisThreshold: return "analysis-threshold"
                case .dossierEvidence: return "dossier-evidence"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct AnalysisMonitorNotificationEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.AnalysisMonitorNotification?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.AnalysisMonitorNotification? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct AnalysisMonitorNotificationListEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: Data?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: Data? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let items: [OpenAPI.AnalysisMonitorNotification]
            public let total: Int
            public let unreadCount: Int
            public let limit: Int
            public let offset: Int

            public init(items: [OpenAPI.AnalysisMonitorNotification], total: Int, unreadCount: Int, limit: Int, offset: Int) {
                self.items = items
                self.total = total
                self.unreadCount = unreadCount
                self.limit = limit
                self.offset = offset
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
                case unreadCount = "unreadCount"
                case limit = "limit"
                case offset = "offset"
            }
        }
    }

    public struct AnalysisMonitorObservation: Codable, Equatable, Sendable {
        public let id: AnalysisMonitorObservationID
        public let monitorId: AnalysisMonitorID
        public let status: Status
        public let previousValue: String?
        public let currentValue: String?
        public let previousEvidenceVersion: Int?
        public let currentEvidenceVersion: Int?
        public let analysisDefinitionVersion: Int?
        public let analysisRunId: AnalysisRunID?
        public let historicalAnalysisRunId: AnalysisRunID?
        public let analysisRunStatus: String?
        public let analysisWindow: JSONValue?
        public let coverage: Coverage
        public let reasonCode: String
        public let reason: String
        public let checkedAt: Instant

        public init(id: AnalysisMonitorObservationID, monitorId: AnalysisMonitorID, status: Status, previousValue: String? = nil, currentValue: String? = nil, previousEvidenceVersion: Int? = nil, currentEvidenceVersion: Int? = nil, analysisDefinitionVersion: Int? = nil, analysisRunId: AnalysisRunID? = nil, historicalAnalysisRunId: AnalysisRunID? = nil, analysisRunStatus: String? = nil, analysisWindow: JSONValue? = nil, coverage: Coverage, reasonCode: String, reason: String, checkedAt: Instant) {
            self.id = id
            self.monitorId = monitorId
            self.status = status
            self.previousValue = previousValue
            self.currentValue = currentValue
            self.previousEvidenceVersion = previousEvidenceVersion
            self.currentEvidenceVersion = currentEvidenceVersion
            self.analysisDefinitionVersion = analysisDefinitionVersion
            self.analysisRunId = analysisRunId
            self.historicalAnalysisRunId = historicalAnalysisRunId
            self.analysisRunStatus = analysisRunStatus
            self.analysisWindow = analysisWindow
            self.coverage = coverage
            self.reasonCode = reasonCode
            self.reason = reason
            self.checkedAt = checkedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case monitorId = "monitorId"
            case status = "status"
            case previousValue = "previousValue"
            case currentValue = "currentValue"
            case previousEvidenceVersion = "previousEvidenceVersion"
            case currentEvidenceVersion = "currentEvidenceVersion"
            case analysisDefinitionVersion = "analysisDefinitionVersion"
            case analysisRunId = "analysisRunId"
            case historicalAnalysisRunId = "historicalAnalysisRunId"
            case analysisRunStatus = "analysisRunStatus"
            case analysisWindow = "analysisWindow"
            case coverage = "coverage"
            case reasonCode = "reasonCode"
            case reason = "reason"
            case checkedAt = "checkedAt"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case baseline
            case unchanged
            case triggered
            case cooldownPending
            case partial
            case stale
            case failed
            case unknown(String)

            public static var allKnownCases: [Status] {
                [.baseline, .unchanged, .triggered, .cooldownPending, .partial, .stale, .failed]
            }

            public static var allCases: [Status] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "baseline": self = .baseline
                case "unchanged": self = .unchanged
                case "triggered": self = .triggered
                case "cooldown-pending": self = .cooldownPending
                case "partial": self = .partial
                case "stale": self = .stale
                case "failed": self = .failed
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .baseline: return "baseline"
                case .unchanged: return "unchanged"
                case .triggered: return "triggered"
                case .cooldownPending: return "cooldown-pending"
                case .partial: return "partial"
                case .stale: return "stale"
                case .failed: return "failed"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct Coverage: Codable, Equatable, Sendable {
            public let status: Status
            public let reason: String

            public init(status: Status, reason: String) {
                self.status = status
                self.reason = reason
            }

            enum CodingKeys: String, CodingKey {
                case status = "status"
                case reason = "reason"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case unknownValue
                case unknown(String)

                public static var allKnownCases: [Status] {
                    [.unknownValue]
                }

                public static var allCases: [Status] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "unknown": self = .unknownValue
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .unknownValue: return "unknown"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AnalysisMonitorObservationEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.AnalysisMonitorObservation?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.AnalysisMonitorObservation? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct AnalysisMonitorObservationListEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: Data?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: Data? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let items: [OpenAPI.AnalysisMonitorObservation]
            public let total: Int
            public let limit: Int
            public let offset: Int

            public init(items: [OpenAPI.AnalysisMonitorObservation], total: Int, limit: Int, offset: Int) {
                self.items = items
                self.total = total
                self.limit = limit
                self.offset = offset
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
                case limit = "limit"
                case offset = "offset"
            }
        }
    }

    /// Numeric condition fields are valid only for analysis-threshold monitors.
    public struct AnalysisMonitorUpdate: Codable, Equatable, Sendable {
        public let title: String?
        public let enabled: Bool?
        public let fieldId: String?
        public let `operator`: Operator?
        public let threshold: String?
        public let intervalMinutes: Int?
        public let cooldownMinutes: Int?

        public init(title: String? = nil, enabled: Bool? = nil, fieldId: String? = nil, `operator`: Operator? = nil, threshold: String? = nil, intervalMinutes: Int? = nil, cooldownMinutes: Int? = nil) {
            self.title = title
            self.enabled = enabled
            self.fieldId = fieldId
            self.operator = `operator`
            self.threshold = threshold
            self.intervalMinutes = intervalMinutes
            self.cooldownMinutes = cooldownMinutes
        }

        enum CodingKeys: String, CodingKey {
            case title = "title"
            case enabled = "enabled"
            case fieldId = "fieldId"
            case `operator` = "operator"
            case threshold = "threshold"
            case intervalMinutes = "intervalMinutes"
            case cooldownMinutes = "cooldownMinutes"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Operator: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case above
            case below
            case unknown(String)

            public static var allKnownCases: [Operator] {
                [.above, .below]
            }

            public static var allCases: [Operator] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "above": self = .above
                case "below": self = .below
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .above: return "above"
                case .below: return "below"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    /// Tells its branches apart by `mode`. An unlisted value decodes to `.unknown` and encodes back unchanged.
    public enum AnalysisQuerySpec: Codable, Equatable, Sendable {
        case visual(VisualVariant)
        case sql(SqlVariant)
        case unknown(JSONValue)

        private enum TagKey: String, CodingKey {
            case tag = "mode"
        }

        public init(from decoder: any Decoder) throws {
            let probe = try decoder.container(keyedBy: TagKey.self)
            switch try probe.decode(String.self, forKey: .tag) {
            case "visual": self = .visual(try VisualVariant(from: decoder))
            case "sql": self = .sql(try SqlVariant(from: decoder))
            default: self = .unknown(try JSONValue(from: decoder))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .visual(let value): try value.encode(to: encoder)
            case .sql(let value): try value.encode(to: encoder)
            case .unknown(let value): try value.encode(to: encoder)
            }
        }

        public struct VisualVariant: Codable, Equatable, Sendable {
            public let mode: Mode
            public let plan: OpenAPI.AnalysisVisualPlan

            public init(mode: Mode, plan: OpenAPI.AnalysisVisualPlan) {
                self.mode = mode
                self.plan = plan
            }

            enum CodingKeys: String, CodingKey {
                case mode = "mode"
                case plan = "plan"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Mode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case visual
                case unknown(String)

                public static var allKnownCases: [Mode] {
                    [.visual]
                }

                public static var allCases: [Mode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "visual": self = .visual
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .visual: return "visual"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct SqlVariant: Codable, Equatable, Sendable {
            public let mode: Mode
            public let sql: String
            public let datasetIds: [String]
            public let columns: [OpenAPI.AnalysisColumnRef]?
            public let visualOrigin: OpenAPI.AnalysisVisualPlan?

            public init(mode: Mode, sql: String, datasetIds: [String], columns: [OpenAPI.AnalysisColumnRef]? = nil, visualOrigin: OpenAPI.AnalysisVisualPlan? = nil) {
                self.mode = mode
                self.sql = sql
                self.datasetIds = datasetIds
                self.columns = columns
                self.visualOrigin = visualOrigin
            }

            enum CodingKeys: String, CodingKey {
                case mode = "mode"
                case sql = "sql"
                case datasetIds = "datasetIds"
                case columns = "columns"
                case visualOrigin = "visualOrigin"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Mode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case sql
                case unknown(String)

                public static var allKnownCases: [Mode] {
                    [.sql]
                }

                public static var allCases: [Mode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "sql": self = .sql
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .sql: return "sql"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AnalysisVisualFilter: Codable, Equatable, Sendable {
        public let fieldId: String
        public let `operator`: String
        public let value: Value?

        public init(fieldId: String, `operator`: String, value: Value? = nil) {
            self.fieldId = fieldId
            self.operator = `operator`
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case fieldId = "fieldId"
            case `operator` = "operator"
            case value = "value"
        }

        /// One of string, number, boolean; decoded by its JSON type.
        public enum Value: Codable, Equatable, Sendable {
            case boolean(Bool)
            case number(Decimal)
            case string(String)

            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let value = try? container.decode(Bool.self) {
                    self = .boolean(value)
                    return
                }
                if let value = try? container.decode(Decimal.self) {
                    self = .number(value)
                    return
                }
                if let value = try? container.decode(String.self) {
                    self = .string(value)
                    return
                }
                throw DecodingError.typeMismatch(
                    Value.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected string or number or boolean."))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .boolean(let value): try container.encode(value)
                case .number(let value): try container.encode(value)
                case .string(let value): try container.encode(value)
                }
            }
        }
    }

    /// Visual analysis plan. The route checks these field types; the catalog compiler owns semantic
    /// validation. Unknown keys are kept. A null option means the same as leaving it out.
    public struct AnalysisVisualPlan: Codable, Equatable, Sendable {
        public let datasetId: String
        public let fields: [String]?
        public let groups: [String]?
        public let measures: [String]?
        public let joins: [String]?
        public let filters: [OpenAPI.AnalysisVisualFilter]?
        public let orderBy: [OrderByItem]?
        public let limit: Decimal?
        public let reportingCurrency: CurrencyCode?
        public let from: String?
        public let to: String?
        public let symbol: String?
        public let range: String?
        public let costBasisMethod: String?
        public let generatedSql: String?

        public init(datasetId: String, fields: [String]? = nil, groups: [String]? = nil, measures: [String]? = nil, joins: [String]? = nil, filters: [OpenAPI.AnalysisVisualFilter]? = nil, orderBy: [OrderByItem]? = nil, limit: Decimal? = nil, reportingCurrency: CurrencyCode? = nil, from: String? = nil, to: String? = nil, symbol: String? = nil, range: String? = nil, costBasisMethod: String? = nil, generatedSql: String? = nil) {
            self.datasetId = datasetId
            self.fields = fields
            self.groups = groups
            self.measures = measures
            self.joins = joins
            self.filters = filters
            self.orderBy = orderBy
            self.limit = limit
            self.reportingCurrency = reportingCurrency
            self.from = from
            self.to = to
            self.symbol = symbol
            self.range = range
            self.costBasisMethod = costBasisMethod
            self.generatedSql = generatedSql
        }

        enum CodingKeys: String, CodingKey {
            case datasetId = "datasetId"
            case fields = "fields"
            case groups = "groups"
            case measures = "measures"
            case joins = "joins"
            case filters = "filters"
            case orderBy = "orderBy"
            case limit = "limit"
            case reportingCurrency = "reportingCurrency"
            case from = "from"
            case to = "to"
            case symbol = "symbol"
            case range = "range"
            case costBasisMethod = "costBasisMethod"
            case generatedSql = "generatedSql"
        }

        public struct OrderByItem: Codable, Equatable, Sendable {
            public let id: AnalysisColumnID
            public let direction: Direction

            public init(id: AnalysisColumnID, direction: Direction) {
                self.id = id
                self.direction = direction
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
                case direction = "direction"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Direction: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case asc
                case desc
                case unknown(String)

                public static var allKnownCases: [Direction] {
                    [.asc, .desc]
                }

                public static var allCases: [Direction] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "asc": self = .asc
                    case "desc": self = .desc
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .asc: return "asc"
                    case .desc: return "desc"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct AnalysisWorkbenchInput: Codable, Equatable, Sendable {
        public let steps: [JSONValue]?
        public let time: JSONValue?

        public init(steps: [JSONValue]? = nil, time: JSONValue? = nil) {
            self.steps = steps
            self.time = time
        }

        enum CodingKeys: String, CodingKey {
            case steps = "steps"
            case time = "time"
        }
    }

    /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
    public enum AssetClass: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
        case stock
        case etf
        case crypto
        case metals
        case realEstate
        case savings
        case bond
        case unknown(String)

        public static var allKnownCases: [AssetClass] {
            [.stock, .etf, .crypto, .metals, .realEstate, .savings, .bond]
        }

        public static var allCases: [AssetClass] { allKnownCases }

        public init(rawValue: String) {
            switch rawValue {
            case "stock": self = .stock
            case "etf": self = .etf
            case "crypto": self = .crypto
            case "metals": self = .metals
            case "real_estate": self = .realEstate
            case "savings": self = .savings
            case "bond": self = .bond
            default: self = .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .stock: return "stock"
            case .etf: return "etf"
            case .crypto: return "crypto"
            case .metals: return "metals"
            case .realEstate: return "real_estate"
            case .savings: return "savings"
            case .bond: return "bond"
            case .unknown(let value): return value
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public struct Attachment: Codable, Equatable, Sendable {
        /// BIGSERIAL identity, serialized as a decimal string.
        public let id: AttachmentID
        public let transactionId: TransactionID
        public let filename: String
        public let storedPath: String
        public let mimeType: String
        public let sizeBytes: Int
        public let createdAt: Instant

        public init(id: AttachmentID, transactionId: TransactionID, filename: String, storedPath: String, mimeType: String, sizeBytes: Int, createdAt: Instant) {
            self.id = id
            self.transactionId = transactionId
            self.filename = filename
            self.storedPath = storedPath
            self.mimeType = mimeType
            self.sizeBytes = sizeBytes
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case transactionId = "transaction_id"
            case filename = "filename"
            case storedPath = "stored_path"
            case mimeType = "mime_type"
            case sizeBytes = "size_bytes"
            case createdAt = "created_at"
        }
    }

    public struct BelgianPortfolioTaxAssetCosts: Codable, Equatable, Sendable {
        public let assetClass: String
        public let taxes: Decimal
        public let fees: Decimal
        public let total: Decimal

        public init(assetClass: String, taxes: Decimal, fees: Decimal, total: Decimal) {
            self.assetClass = assetClass
            self.taxes = taxes
            self.fees = fees
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case assetClass = "assetClass"
            case taxes = "taxes"
            case fees = "fees"
            case total = "total"
        }
    }

    /// Percent-valued display badges, computed by TypeScript from the fraction-valued rates.
    public struct BelgianPortfolioTaxBadgePercent: Codable, Equatable, Sendable {
        public let securitiesAccountTaxRate: Decimal
        public let capitalGainsTaxRate: Decimal
        public let reyndersTaxRate: Decimal
        public let dividendWHTRate: Decimal

        public init(securitiesAccountTaxRate: Decimal, capitalGainsTaxRate: Decimal, reyndersTaxRate: Decimal, dividendWHTRate: Decimal) {
            self.securitiesAccountTaxRate = securitiesAccountTaxRate
            self.capitalGainsTaxRate = capitalGainsTaxRate
            self.reyndersTaxRate = reyndersTaxRate
            self.dividendWHTRate = dividendWHTRate
        }

        enum CodingKeys: String, CodingKey {
            case securitiesAccountTaxRate = "securitiesAccountTaxRate"
            case capitalGainsTaxRate = "capitalGainsTaxRate"
            case reyndersTaxRate = "reyndersTaxRate"
            case dividendWHTRate = "dividendWHTRate"
        }
    }

    public struct BelgianPortfolioTaxCostEntry: Codable, Equatable, Sendable {
        public let nameKey: String
        public let value: Decimal

        public init(nameKey: String, value: Decimal) {
            self.nameKey = nameKey
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case nameKey = "nameKey"
            case value = "value"
        }
    }

    public struct BelgianPortfolioTaxDashboard: Codable, Equatable, Sendable {
        /// Additive (ADR-216). Currencies of amounts left out because no stored rate converts them;
        /// empty when everything converted.
        public let unconvertedCurrencies: [CurrencyCode]
        /// Additive (ADR-216). Figures that miss such an amount: totals, taxBreakdown, feeBreakdown,
        /// taxByAssetClass, investmentBreakdown, yearlyCostTrend, dividend, or estimates.<name>. A tax
        /// estimate in this list is a lower bound, not a guess.
        public let incompleteFigures: [String]
        public let year: Int
        public let currency: CurrencyCode
        public let isEmpty: Bool
        public let hasProfile: Bool
        public let hasInKindIncomeUnclassified: Bool
        public let totals: OpenAPI.BelgianPortfolioTaxTotals
        public let taxBreakdown: [OpenAPI.BelgianPortfolioTaxCostEntry]
        public let feeBreakdown: [OpenAPI.BelgianPortfolioTaxCostEntry]
        public let taxByAssetClass: [OpenAPI.BelgianPortfolioTaxAssetCosts]
        public let investmentBreakdown: [OpenAPI.BelgianPortfolioTaxInvestmentCosts]
        public let yearlyCostTrend: [OpenAPI.BelgianPortfolioTaxMonthlyCosts]
        public let dividend: OpenAPI.BelgianPortfolioTaxDividend
        public let estimates: OpenAPI.BelgianPortfolioTaxEstimates
        public let taxTable: OpenAPI.BelgianPortfolioTaxRates
        public let summaries: [OpenAPI.BelgianPortfolioTaxSummary]
        public let records: [OpenAPI.Setting]

        public init(unconvertedCurrencies: [CurrencyCode], incompleteFigures: [String], year: Int, currency: CurrencyCode, isEmpty: Bool, hasProfile: Bool, hasInKindIncomeUnclassified: Bool, totals: OpenAPI.BelgianPortfolioTaxTotals, taxBreakdown: [OpenAPI.BelgianPortfolioTaxCostEntry], feeBreakdown: [OpenAPI.BelgianPortfolioTaxCostEntry], taxByAssetClass: [OpenAPI.BelgianPortfolioTaxAssetCosts], investmentBreakdown: [OpenAPI.BelgianPortfolioTaxInvestmentCosts], yearlyCostTrend: [OpenAPI.BelgianPortfolioTaxMonthlyCosts], dividend: OpenAPI.BelgianPortfolioTaxDividend, estimates: OpenAPI.BelgianPortfolioTaxEstimates, taxTable: OpenAPI.BelgianPortfolioTaxRates, summaries: [OpenAPI.BelgianPortfolioTaxSummary], records: [OpenAPI.Setting]) {
            self.unconvertedCurrencies = unconvertedCurrencies
            self.incompleteFigures = incompleteFigures
            self.year = year
            self.currency = currency
            self.isEmpty = isEmpty
            self.hasProfile = hasProfile
            self.hasInKindIncomeUnclassified = hasInKindIncomeUnclassified
            self.totals = totals
            self.taxBreakdown = taxBreakdown
            self.feeBreakdown = feeBreakdown
            self.taxByAssetClass = taxByAssetClass
            self.investmentBreakdown = investmentBreakdown
            self.yearlyCostTrend = yearlyCostTrend
            self.dividend = dividend
            self.estimates = estimates
            self.taxTable = taxTable
            self.summaries = summaries
            self.records = records
        }

        enum CodingKeys: String, CodingKey {
            case unconvertedCurrencies = "unconvertedCurrencies"
            case incompleteFigures = "incompleteFigures"
            case year = "year"
            case currency = "currency"
            case isEmpty = "isEmpty"
            case hasProfile = "hasProfile"
            case hasInKindIncomeUnclassified = "hasInKindIncomeUnclassified"
            case totals = "totals"
            case taxBreakdown = "taxBreakdown"
            case feeBreakdown = "feeBreakdown"
            case taxByAssetClass = "taxByAssetClass"
            case investmentBreakdown = "investmentBreakdown"
            case yearlyCostTrend = "yearlyCostTrend"
            case dividend = "dividend"
            case estimates = "estimates"
            case taxTable = "taxTable"
            case summaries = "summaries"
            case records = "records"
        }
    }

    /// Unknown ordinary dividend conventions leave gross base, reclaim, and net cost null.
    /// Included-in-units dividends are excluded; married reclaim uses a doubled exemption while
    /// dividendExemption is the single-taxpayer table value.
    public struct BelgianPortfolioTaxDividend: Codable, Equatable, Sendable {
        public let totalDividendIncome: Decimal
        public let dividendWhtRecorded: Decimal
        public let grossDividendWht: Decimal
        public let dividendExemption: Decimal
        public let grossDividendBase: Decimal?
        public let dividendWhtReclaim: Decimal?
        public let dividendWhtNetCost: Decimal?
        public let unknownDividendConventionCount: Int

        public init(totalDividendIncome: Decimal, dividendWhtRecorded: Decimal, grossDividendWht: Decimal, dividendExemption: Decimal, grossDividendBase: Decimal? = nil, dividendWhtReclaim: Decimal? = nil, dividendWhtNetCost: Decimal? = nil, unknownDividendConventionCount: Int) {
            self.totalDividendIncome = totalDividendIncome
            self.dividendWhtRecorded = dividendWhtRecorded
            self.grossDividendWht = grossDividendWht
            self.dividendExemption = dividendExemption
            self.grossDividendBase = grossDividendBase
            self.dividendWhtReclaim = dividendWhtReclaim
            self.dividendWhtNetCost = dividendWhtNetCost
            self.unknownDividendConventionCount = unknownDividendConventionCount
        }

        enum CodingKeys: String, CodingKey {
            case totalDividendIncome = "totalDividendIncome"
            case dividendWhtRecorded = "dividendWhtRecorded"
            case grossDividendWht = "grossDividendWht"
            case dividendExemption = "dividendExemption"
            case grossDividendBase = "grossDividendBase"
            case dividendWhtReclaim = "dividendWhtReclaim"
            case dividendWhtNetCost = "dividendWhtNetCost"
            case unknownDividendConventionCount = "unknownDividendConventionCount"
        }
    }

    public struct BelgianPortfolioTaxEstimates: Codable, Equatable, Sendable {
        public let tobRecorded: Decimal
        public let tobAutoEstimate: Decimal
        public let tacrEstimate: Decimal
        public let reyndersEstimate: Decimal
        public let cgtEstimate: Decimal

        public init(tobRecorded: Decimal, tobAutoEstimate: Decimal, tacrEstimate: Decimal, reyndersEstimate: Decimal, cgtEstimate: Decimal) {
            self.tobRecorded = tobRecorded
            self.tobAutoEstimate = tobAutoEstimate
            self.tacrEstimate = tacrEstimate
            self.reyndersEstimate = reyndersEstimate
            self.cgtEstimate = cgtEstimate
        }

        enum CodingKeys: String, CodingKey {
            case tobRecorded = "tobRecorded"
            case tobAutoEstimate = "tobAutoEstimate"
            case tacrEstimate = "tacrEstimate"
            case reyndersEstimate = "reyndersEstimate"
            case cgtEstimate = "cgtEstimate"
        }
    }

    /// realizedGain and all cost amounts are already expressed in the response currency; assetClass is
    /// the untranslated localization suffix.
    public struct BelgianPortfolioTaxInvestmentCosts: Codable, Equatable, Sendable {
        public let id: InvestmentID
        public let name: String
        public let symbol: String?
        public let assetClass: String
        public let recordedTaxes: Decimal
        public let recordedFees: Decimal
        public let manualTaxes: Decimal
        public let manualFees: Decimal
        public let taxes: Decimal
        public let fees: Decimal
        public let total: Decimal
        public let realizedGain: Decimal
        public let currency: CurrencyCode

        public init(id: InvestmentID, name: String, symbol: String? = nil, assetClass: String, recordedTaxes: Decimal, recordedFees: Decimal, manualTaxes: Decimal, manualFees: Decimal, taxes: Decimal, fees: Decimal, total: Decimal, realizedGain: Decimal, currency: CurrencyCode) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.assetClass = assetClass
            self.recordedTaxes = recordedTaxes
            self.recordedFees = recordedFees
            self.manualTaxes = manualTaxes
            self.manualFees = manualFees
            self.taxes = taxes
            self.fees = fees
            self.total = total
            self.realizedGain = realizedGain
            self.currency = currency
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case symbol = "symbol"
            case assetClass = "assetClass"
            case recordedTaxes = "recordedTaxes"
            case recordedFees = "recordedFees"
            case manualTaxes = "manualTaxes"
            case manualFees = "manualFees"
            case taxes = "taxes"
            case fees = "fees"
            case total = "total"
            case realizedGain = "realizedGain"
            case currency = "currency"
        }
    }

    /// YYYY-MM ordinary-transaction costs, including zero-cost months with transactions. Manual
    /// adjustments are excluded.
    public struct BelgianPortfolioTaxMonthlyCosts: Codable, Equatable, Sendable {
        public let period: String
        public let taxes: Decimal
        public let fees: Decimal

        public init(period: String, taxes: Decimal, fees: Decimal) {
            self.period = period
            self.taxes = taxes
            self.fees = fees
        }

        enum CodingKeys: String, CodingKey {
            case period = "period"
            case taxes = "taxes"
            case fees = "fees"
        }
    }

    public struct BelgianPortfolioTaxRates: Codable, Equatable, Sendable {
        public let securitiesAccountTaxRate: Decimal
        public let capitalGainsTaxRate: Decimal
        public let reyndersTaxRate: Decimal
        public let dividendWHTRate: Decimal
        public let securitiesAccountTaxThreshold: Decimal
        public let badgePercent: OpenAPI.BelgianPortfolioTaxBadgePercent

        public init(securitiesAccountTaxRate: Decimal, capitalGainsTaxRate: Decimal, reyndersTaxRate: Decimal, dividendWHTRate: Decimal, securitiesAccountTaxThreshold: Decimal, badgePercent: OpenAPI.BelgianPortfolioTaxBadgePercent) {
            self.securitiesAccountTaxRate = securitiesAccountTaxRate
            self.capitalGainsTaxRate = capitalGainsTaxRate
            self.reyndersTaxRate = reyndersTaxRate
            self.dividendWHTRate = dividendWHTRate
            self.securitiesAccountTaxThreshold = securitiesAccountTaxThreshold
            self.badgePercent = badgePercent
        }

        enum CodingKeys: String, CodingKey {
            case securitiesAccountTaxRate = "securitiesAccountTaxRate"
            case capitalGainsTaxRate = "capitalGainsTaxRate"
            case reyndersTaxRate = "reyndersTaxRate"
            case dividendWHTRate = "dividendWHTRate"
            case securitiesAccountTaxThreshold = "securitiesAccountTaxThreshold"
            case badgePercent = "badgePercent"
        }
    }

    public struct BelgianPortfolioTaxSummary: Codable, Equatable, Sendable {
        public let id: InvestmentID
        public let name: String
        public let symbol: String?
        public let assetClass: String
        public let currency: CurrencyCode

        public init(id: InvestmentID, name: String, symbol: String? = nil, assetClass: String, currency: CurrencyCode) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.assetClass = assetClass
            self.currency = currency
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case symbol = "symbol"
            case assetClass = "assetClass"
            case currency = "currency"
        }
    }

    /// Server-computed display totals. effectiveTaxRate is a percent; totalPIT is selected-year
    /// frozen-first. Historical realized/unrealized gains retain the web all-time holdings calculation.
    public struct BelgianPortfolioTaxTotals: Codable, Equatable, Sendable {
        public let totalTaxes: Decimal
        public let totalFees: Decimal
        public let totalTaxesAndFees: Decimal
        public let totalRecordedTaxes: Decimal
        public let totalRecordedFees: Decimal
        public let totalManualTaxes: Decimal
        public let totalManualFees: Decimal
        public let totalManualCosts: Decimal
        public let totalRealizedGain: Decimal
        public let totalUnrealizedGain: Decimal
        public let effectiveTaxRate: Decimal
        public let totalPIT: Decimal
        public let portfolioTaxesPlusPIT: Decimal

        public init(totalTaxes: Decimal, totalFees: Decimal, totalTaxesAndFees: Decimal, totalRecordedTaxes: Decimal, totalRecordedFees: Decimal, totalManualTaxes: Decimal, totalManualFees: Decimal, totalManualCosts: Decimal, totalRealizedGain: Decimal, totalUnrealizedGain: Decimal, effectiveTaxRate: Decimal, totalPIT: Decimal, portfolioTaxesPlusPIT: Decimal) {
            self.totalTaxes = totalTaxes
            self.totalFees = totalFees
            self.totalTaxesAndFees = totalTaxesAndFees
            self.totalRecordedTaxes = totalRecordedTaxes
            self.totalRecordedFees = totalRecordedFees
            self.totalManualTaxes = totalManualTaxes
            self.totalManualFees = totalManualFees
            self.totalManualCosts = totalManualCosts
            self.totalRealizedGain = totalRealizedGain
            self.totalUnrealizedGain = totalUnrealizedGain
            self.effectiveTaxRate = effectiveTaxRate
            self.totalPIT = totalPIT
            self.portfolioTaxesPlusPIT = portfolioTaxesPlusPIT
        }

        enum CodingKeys: String, CodingKey {
            case totalTaxes = "totalTaxes"
            case totalFees = "totalFees"
            case totalTaxesAndFees = "totalTaxesAndFees"
            case totalRecordedTaxes = "totalRecordedTaxes"
            case totalRecordedFees = "totalRecordedFees"
            case totalManualTaxes = "totalManualTaxes"
            case totalManualFees = "totalManualFees"
            case totalManualCosts = "totalManualCosts"
            case totalRealizedGain = "totalRealizedGain"
            case totalUnrealizedGain = "totalUnrealizedGain"
            case effectiveTaxRate = "effectiveTaxRate"
            case totalPIT = "totalPIT"
            case portfolioTaxesPlusPIT = "portfolioTaxesPlusPIT"
        }
    }

    public struct BelgianTaxActivityTaxResult: Codable, Equatable, Sendable {
        public let activityId: TaxPartnerActivityID
        public let kind: Kind
        public let forfaitCategory: ForfaitCategory
        public let grossIncome: Decimal
        public let employeeSocialSecurity: Decimal
        /// Self-employed social contributions deducted before the forfait (art. 52, 7°).
        public let socialContributionsPaid: Decimal
        /// Category expenses allocated pro rata to this activity.
        public let professionalExpenses: Decimal
        public let netProfessionalIncome: Decimal

        public init(activityId: TaxPartnerActivityID, kind: Kind, forfaitCategory: ForfaitCategory, grossIncome: Decimal, employeeSocialSecurity: Decimal, socialContributionsPaid: Decimal, professionalExpenses: Decimal, netProfessionalIncome: Decimal) {
            self.activityId = activityId
            self.kind = kind
            self.forfaitCategory = forfaitCategory
            self.grossIncome = grossIncome
            self.employeeSocialSecurity = employeeSocialSecurity
            self.socialContributionsPaid = socialContributionsPaid
            self.professionalExpenses = professionalExpenses
            self.netProfessionalIncome = netProfessionalIncome
        }

        enum CodingKeys: String, CodingKey {
            case activityId = "activityId"
            case kind = "kind"
            case forfaitCategory = "forfaitCategory"
            case grossIncome = "grossIncome"
            case employeeSocialSecurity = "employeeSocialSecurity"
            case socialContributionsPaid = "socialContributionsPaid"
            case professionalExpenses = "professionalExpenses"
            case netProfessionalIncome = "netProfessionalIncome"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case employee
            case civilServant
            case director
            case selfEmployedProfits
            case selfEmployedFees
            case helpingSpouse
            case pension
            case otherProfessional
            case netProfessionalAmount
            case unknown(String)

            public static var allKnownCases: [Kind] {
                [.employee, .civilServant, .director, .selfEmployedProfits, .selfEmployedFees, .helpingSpouse, .pension, .otherProfessional, .netProfessionalAmount]
            }

            public static var allCases: [Kind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "employee": self = .employee
                case "civil_servant": self = .civilServant
                case "director": self = .director
                case "self_employed_profits": self = .selfEmployedProfits
                case "self_employed_fees": self = .selfEmployedFees
                case "helping_spouse": self = .helpingSpouse
                case "pension": self = .pension
                case "other_professional": self = .otherProfessional
                case "net_professional_amount": self = .netProfessionalAmount
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .employee: return "employee"
                case .civilServant: return "civil_servant"
                case .director: return "director"
                case .selfEmployedProfits: return "self_employed_profits"
                case .selfEmployedFees: return "self_employed_fees"
                case .helpingSpouse: return "helping_spouse"
                case .pension: return "pension"
                case .otherProfessional: return "other_professional"
                case .netProfessionalAmount: return "net_professional_amount"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ForfaitCategory: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case director
            case helpingSpouse
            case remuneration
            case profits
            case fees
            case none
            case unknown(String)

            public static var allKnownCases: [ForfaitCategory] {
                [.director, .helpingSpouse, .remuneration, .profits, .fees, .none]
            }

            public static var allCases: [ForfaitCategory] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "director": self = .director
                case "helping_spouse": self = .helpingSpouse
                case "remuneration": self = .remuneration
                case "profits": self = .profits
                case "fees": self = .fees
                case "none": self = .none
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .director: return "director"
                case .helpingSpouse: return "helping_spouse"
                case .remuneration: return "remuneration"
                case .profits: return "profits"
                case .fees: return "fees"
                case .none: return "none"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxAssessmentDecision: Codable, Equatable, Sendable {
        public let mode: Mode
        public let reason: Reason
        /// Article the decision rests on, e.g. "WIB 92 art. 126 §2 al. 1, 1°".
        public let legalBasis: String
        /// True when the taxpayer may elect the other mode (year of death, art. 126 §3).
        public let electable: Bool?
        /// Partners assessed for the year (the survivor only after a death in an earlier year).
        public let partnerIds: [PartnerIdsItem]

        public init(mode: Mode, reason: Reason, legalBasis: String, electable: Bool? = nil, partnerIds: [PartnerIdsItem]) {
            self.mode = mode
            self.reason = reason
            self.legalBasis = legalBasis
            self.electable = electable
            self.partnerIds = partnerIds
        }

        enum CodingKeys: String, CodingKey {
            case mode = "mode"
            case reason = "reason"
            case legalBasis = "legalBasis"
            case electable = "electable"
            case partnerIds = "partnerIds"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Mode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case single
            case separate
            case joint
            case unknown(String)

            public static var allKnownCases: [Mode] {
                [.single, .separate, .joint]
            }

            public static var allCases: [Mode] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "single": self = .single
                case "separate": self = .separate
                case "joint": self = .joint
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .single: return "single"
                case .separate: return "separate"
                case .joint: return "joint"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Reason: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case onePartner
            case noLegalUnion
            case unionYear
            case unionYearAfterLegalCohabitation
            case unionInForce
            case factualSeparationYear
            case factuallySeparated
            case dissolutionYear
            case dissolved
            case deathYear
            case deathYearJointElection
            case survivingPartner
            case treatyExemptIncome
            case legacyAssumedJoint
            case unknown(String)

            public static var allKnownCases: [Reason] {
                [.onePartner, .noLegalUnion, .unionYear, .unionYearAfterLegalCohabitation, .unionInForce, .factualSeparationYear, .factuallySeparated, .dissolutionYear, .dissolved, .deathYear, .deathYearJointElection, .survivingPartner, .treatyExemptIncome, .legacyAssumedJoint]
            }

            public static var allCases: [Reason] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "one_partner": self = .onePartner
                case "no_legal_union": self = .noLegalUnion
                case "union_year": self = .unionYear
                case "union_year_after_legal_cohabitation": self = .unionYearAfterLegalCohabitation
                case "union_in_force": self = .unionInForce
                case "factual_separation_year": self = .factualSeparationYear
                case "factually_separated": self = .factuallySeparated
                case "dissolution_year": self = .dissolutionYear
                case "dissolved": self = .dissolved
                case "death_year": self = .deathYear
                case "death_year_joint_election": self = .deathYearJointElection
                case "surviving_partner": self = .survivingPartner
                case "treaty_exempt_income": self = .treatyExemptIncome
                case "legacy_assumed_joint": self = .legacyAssumedJoint
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .onePartner: return "one_partner"
                case .noLegalUnion: return "no_legal_union"
                case .unionYear: return "union_year"
                case .unionYearAfterLegalCohabitation: return "union_year_after_legal_cohabitation"
                case .unionInForce: return "union_in_force"
                case .factualSeparationYear: return "factual_separation_year"
                case .factuallySeparated: return "factually_separated"
                case .dissolutionYear: return "dissolution_year"
                case .dissolved: return "dissolved"
                case .deathYear: return "death_year"
                case .deathYearJointElection: return "death_year_joint_election"
                case .survivingPartner: return "surviving_partner"
                case .treatyExemptIncome: return "treaty_exempt_income"
                case .legacyAssumedJoint: return "legacy_assumed_joint"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PartnerIdsItem: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [PartnerIdsItem] {
                [.a, .b]
            }

            public static var allCases: [PartnerIdsItem] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxBracketTax: Codable, Equatable, Sendable {
        public let b1: Decimal
        public let b2: Decimal
        public let b3: Decimal
        public let b4: Decimal
        public let total: Decimal

        public init(b1: Decimal, b2: Decimal, b3: Decimal, b4: Decimal, total: Decimal) {
            self.b1 = b1
            self.b2 = b2
            self.b3 = b3
            self.b4 = b4
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case b1 = "b1"
            case b2 = "b2"
            case b3 = "b3"
            case b4 = "b4"
            case total = "total"
        }
    }

    public struct BelgianTaxCalculation: Codable, Equatable, Sendable {
        /// The taxpayer's own gross income (salary + other taxable income).
        public let grossIncome: Decimal
        /// Spouse's professional income counted under a joint assessment (0 otherwise). `totalPIT` and
        /// the special social security contribution cover both spouses, so `householdGrossIncome`,
        /// `netTakeHome` and `effectiveRate` include it.
        public let spouseProfessionalIncome: Decimal
        /// `grossIncome + spouseProfessionalIncome`; the base of `netTakeHome` and `effectiveRate`.
        public let householdGrossIncome: Decimal
        public let employeeSocialSecurity: Decimal
        /// Social contributions of self-employed activities, as entered; part of `totalTaxBurden`. Left out
        /// when none are entered.
        public let selfEmployedContributions: Decimal?
        public let specialSocialSecurityContribution: Decimal
        public let personalExemptionAmount: Decimal
        public let netIncomeAfterSS: Decimal
        public let professionalExpenses: Decimal
        public let otherDeductionsTotal: Decimal
        public let deductions: [String: Decimal]
        public let taxableIncome: Decimal
        public let federalPITBracket1: Decimal
        public let federalPITBracket2: Decimal
        public let federalPITBracket3: Decimal
        public let federalPITBracket4: Decimal
        /// Federal PIT before any reduction (exemption, credits).
        public let federalPITBeforeExemption: Decimal
        public let personalExemptionBenefit: Decimal
        public let federalTaxCredits: Decimal
        /// Regime applied for own-home credit, if any.
        public let ownHomeCreditRegime: OwnHomeCreditRegime
        /// Estimated regional own-home tax credit (Flemish woonbonus / Walloon chèque habitat).
        public let ownHomeCredit: Decimal
        /// Sum of reductions actually applied to PIT (clamped — never exceeds gross PIT).
        public let taxReductions: Decimal
        /// Reduction for pensions (WIB 92 arts 147-153), part of `federalTaxCredits`. Absent on
        /// calculations frozen before 2026-10-11.
        public let pensionReduction: Decimal?
        public let federalPITAfterReductions: Decimal
        public let communalSurcharge: Decimal
        /// Federal PIT after reductions + communal surcharge (income tax only).
        public let totalPIT: Decimal
        /// Income tax + social security + special SS contribution + property tax estimate.
        public let totalTaxBurden: Decimal
        public let effectiveRate: Decimal
        public let marginalRate: Decimal
        public let netTakeHome: Decimal
        public let monthlyTaxReserve: Decimal
        public let propertyTaxEstimate: Decimal
        /// Estimated dividend WHT reclaimable through the tax return (first €X of dividends).
        public let dividendWhtReclaim: Decimal
        /// Estimated savings deposit interest non-recoverable tax (15% above exemption).
        public let savingsInterestTax: Decimal
        /// Income transferred to the non-earning / lower-earning spouse under the marital quotient. 0
        /// when filing status is single or when both spouses earn comparably.
        public let maritalQuotientTransfer: Decimal
        /// Estimated tax reduction attributable to the marital quotient (informational).
        public let maritalQuotientBenefit: Decimal
        /// Estimated service-voucher regional credit (after marital quotient).
        public let serviceVoucherCredit: Decimal
        public let breakdown: [BreakdownItem]

        public init(grossIncome: Decimal, spouseProfessionalIncome: Decimal, householdGrossIncome: Decimal, employeeSocialSecurity: Decimal, selfEmployedContributions: Decimal? = nil, specialSocialSecurityContribution: Decimal, personalExemptionAmount: Decimal, netIncomeAfterSS: Decimal, professionalExpenses: Decimal, otherDeductionsTotal: Decimal, deductions: [String: Decimal], taxableIncome: Decimal, federalPITBracket1: Decimal, federalPITBracket2: Decimal, federalPITBracket3: Decimal, federalPITBracket4: Decimal, federalPITBeforeExemption: Decimal, personalExemptionBenefit: Decimal, federalTaxCredits: Decimal, ownHomeCreditRegime: OwnHomeCreditRegime, ownHomeCredit: Decimal, taxReductions: Decimal, pensionReduction: Decimal? = nil, federalPITAfterReductions: Decimal, communalSurcharge: Decimal, totalPIT: Decimal, totalTaxBurden: Decimal, effectiveRate: Decimal, marginalRate: Decimal, netTakeHome: Decimal, monthlyTaxReserve: Decimal, propertyTaxEstimate: Decimal, dividendWhtReclaim: Decimal, savingsInterestTax: Decimal, maritalQuotientTransfer: Decimal, maritalQuotientBenefit: Decimal, serviceVoucherCredit: Decimal, breakdown: [BreakdownItem]) {
            self.grossIncome = grossIncome
            self.spouseProfessionalIncome = spouseProfessionalIncome
            self.householdGrossIncome = householdGrossIncome
            self.employeeSocialSecurity = employeeSocialSecurity
            self.selfEmployedContributions = selfEmployedContributions
            self.specialSocialSecurityContribution = specialSocialSecurityContribution
            self.personalExemptionAmount = personalExemptionAmount
            self.netIncomeAfterSS = netIncomeAfterSS
            self.professionalExpenses = professionalExpenses
            self.otherDeductionsTotal = otherDeductionsTotal
            self.deductions = deductions
            self.taxableIncome = taxableIncome
            self.federalPITBracket1 = federalPITBracket1
            self.federalPITBracket2 = federalPITBracket2
            self.federalPITBracket3 = federalPITBracket3
            self.federalPITBracket4 = federalPITBracket4
            self.federalPITBeforeExemption = federalPITBeforeExemption
            self.personalExemptionBenefit = personalExemptionBenefit
            self.federalTaxCredits = federalTaxCredits
            self.ownHomeCreditRegime = ownHomeCreditRegime
            self.ownHomeCredit = ownHomeCredit
            self.taxReductions = taxReductions
            self.pensionReduction = pensionReduction
            self.federalPITAfterReductions = federalPITAfterReductions
            self.communalSurcharge = communalSurcharge
            self.totalPIT = totalPIT
            self.totalTaxBurden = totalTaxBurden
            self.effectiveRate = effectiveRate
            self.marginalRate = marginalRate
            self.netTakeHome = netTakeHome
            self.monthlyTaxReserve = monthlyTaxReserve
            self.propertyTaxEstimate = propertyTaxEstimate
            self.dividendWhtReclaim = dividendWhtReclaim
            self.savingsInterestTax = savingsInterestTax
            self.maritalQuotientTransfer = maritalQuotientTransfer
            self.maritalQuotientBenefit = maritalQuotientBenefit
            self.serviceVoucherCredit = serviceVoucherCredit
            self.breakdown = breakdown
        }

        enum CodingKeys: String, CodingKey {
            case grossIncome = "grossIncome"
            case spouseProfessionalIncome = "spouseProfessionalIncome"
            case householdGrossIncome = "householdGrossIncome"
            case employeeSocialSecurity = "employeeSocialSecurity"
            case selfEmployedContributions = "selfEmployedContributions"
            case specialSocialSecurityContribution = "specialSocialSecurityContribution"
            case personalExemptionAmount = "personalExemptionAmount"
            case netIncomeAfterSS = "netIncomeAfterSS"
            case professionalExpenses = "professionalExpenses"
            case otherDeductionsTotal = "otherDeductionsTotal"
            case deductions = "deductions"
            case taxableIncome = "taxableIncome"
            case federalPITBracket1 = "federalPITBracket1"
            case federalPITBracket2 = "federalPITBracket2"
            case federalPITBracket3 = "federalPITBracket3"
            case federalPITBracket4 = "federalPITBracket4"
            case federalPITBeforeExemption = "federalPITBeforeExemption"
            case personalExemptionBenefit = "personalExemptionBenefit"
            case federalTaxCredits = "federalTaxCredits"
            case ownHomeCreditRegime = "ownHomeCreditRegime"
            case ownHomeCredit = "ownHomeCredit"
            case taxReductions = "taxReductions"
            case pensionReduction = "pensionReduction"
            case federalPITAfterReductions = "federalPITAfterReductions"
            case communalSurcharge = "communalSurcharge"
            case totalPIT = "totalPIT"
            case totalTaxBurden = "totalTaxBurden"
            case effectiveRate = "effectiveRate"
            case marginalRate = "marginalRate"
            case netTakeHome = "netTakeHome"
            case monthlyTaxReserve = "monthlyTaxReserve"
            case propertyTaxEstimate = "propertyTaxEstimate"
            case dividendWhtReclaim = "dividendWhtReclaim"
            case savingsInterestTax = "savingsInterestTax"
            case maritalQuotientTransfer = "maritalQuotientTransfer"
            case maritalQuotientBenefit = "maritalQuotientBenefit"
            case serviceVoucherCredit = "serviceVoucherCredit"
            case breakdown = "breakdown"
        }

        /// Regime applied for own-home credit, if any.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum OwnHomeCreditRegime: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case none
            case flemishWoonbonus
            case walloonChequeHabitat
            case unknown(String)

            public static var allKnownCases: [OwnHomeCreditRegime] {
                [.none, .flemishWoonbonus, .walloonChequeHabitat]
            }

            public static var allCases: [OwnHomeCreditRegime] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "none": self = .none
                case "flemish_woonbonus": self = .flemishWoonbonus
                case "walloon_cheque_habitat": self = .walloonChequeHabitat
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .none: return "none"
                case .flemishWoonbonus: return "flemish_woonbonus"
                case .walloonChequeHabitat: return "walloon_cheque_habitat"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct BreakdownItem: Codable, Equatable, Sendable {
            /// English calculation-side label. Not a display string: the on-screen PIT table renders its
            /// own translated rows (`tax.pit.row.*`). Consumers that do surface a row translate it
            /// themselves.
            public let label: String
            public let amount: Decimal
            public let rate: Decimal?
            public let bracket: String?
            /// 1-based bracket ordinal, present only on progressive-bracket rows. Carried explicitly
            /// because empty brackets are omitted from the array, so position does not imply the bracket
            /// number. Maps to the `tax.pit.row.bracket{n}` translation keys.
            public let bracketNumber: Decimal?

            public init(label: String, amount: Decimal, rate: Decimal? = nil, bracket: String? = nil, bracketNumber: Decimal? = nil) {
                self.label = label
                self.amount = amount
                self.rate = rate
                self.bracket = bracket
                self.bracketNumber = bracketNumber
            }

            enum CodingKeys: String, CodingKey {
                case label = "label"
                case amount = "amount"
                case rate = "rate"
                case bracket = "bracket"
                case bracketNumber = "bracketNumber"
            }
        }
    }

    public struct BelgianTaxCategoryTaxResult: Codable, Equatable, Sendable {
        public let category: Category
        public let method: Method
        public let grossAfterContributions: Decimal
        public let professionalExpenses: Decimal
        public let unionDuesApplied: Decimal
        /// Category net income, clamped at 0 (no loss offset).
        public let netIncome: Decimal

        public init(category: Category, method: Method, grossAfterContributions: Decimal, professionalExpenses: Decimal, unionDuesApplied: Decimal, netIncome: Decimal) {
            self.category = category
            self.method = method
            self.grossAfterContributions = grossAfterContributions
            self.professionalExpenses = professionalExpenses
            self.unionDuesApplied = unionDuesApplied
            self.netIncome = netIncome
        }

        enum CodingKeys: String, CodingKey {
            case category = "category"
            case method = "method"
            case grossAfterContributions = "grossAfterContributions"
            case professionalExpenses = "professionalExpenses"
            case unionDuesApplied = "unionDuesApplied"
            case netIncome = "netIncome"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Category: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case director
            case helpingSpouse
            case remuneration
            case profits
            case fees
            case none
            case unknown(String)

            public static var allKnownCases: [Category] {
                [.director, .helpingSpouse, .remuneration, .profits, .fees, .none]
            }

            public static var allCases: [Category] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "director": self = .director
                case "helping_spouse": self = .helpingSpouse
                case "remuneration": self = .remuneration
                case "profits": self = .profits
                case "fees": self = .fees
                case "none": self = .none
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .director: return "director"
                case .helpingSpouse: return "helping_spouse"
                case .remuneration: return "remuneration"
                case .profits: return "profits"
                case .fees: return "fees"
                case .none: return "none"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Method: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case lumpSum
            case actual
            case unknown(String)

            public static var allKnownCases: [Method] {
                [.lumpSum, .actual]
            }

            public static var allCases: [Method] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "lump_sum": self = .lumpSum
                case "actual": self = .actual
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .lumpSum: return "lump_sum"
                case .actual: return "actual"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxComputation: Codable, Equatable, Sendable {
        public let result: OpenAPI.BelgianTaxHouseholdTaxResult
        public let calculation: OpenAPI.BelgianTaxCalculation

        public init(result: OpenAPI.BelgianTaxHouseholdTaxResult, calculation: OpenAPI.BelgianTaxCalculation) {
            self.result = result
            self.calculation = calculation
        }

        enum CodingKeys: String, CodingKey {
            case result = "result"
            case calculation = "calculation"
        }
    }

    public struct BelgianTaxDashboard: Codable, Equatable, Sendable {
        /// Additive (ADR-216). Currencies of amounts left out because no stored rate converts them;
        /// empty when everything converted.
        public let unconvertedCurrencies: [CurrencyCode]
        /// Additive (ADR-216). Response fields that miss such an amount, from yearlyIncome,
        /// monthlyIncomeTax, recordedIncomeByPartner, portfolioTaxesForYear, totalTaxIncludingPortfolio
        /// and totalTaxIncludingPropertyEstimate.
        public let incompleteFigures: [String]
        /// Additive (ADR-216). The year whose tax table was used, when the viewed year has none of its own.
        public let tableYear: Int?
        public let year: Int
        public let currency: CurrencyCode
        public let isHistorical: Bool
        public let hasIncomeSources: Bool
        public let hasStatsData: Bool
        public let isEmpty: Bool
        public let portfolioTaxesForYear: Decimal
        public let totalTaxIncludingPortfolio: Decimal
        public let totalTaxIncludingPropertyEstimate: Decimal?
        public let yearlyIncome: [OpenAPI.BelgianTaxDashboardYearlyIncome]
        public let monthlyIncomeTax: [OpenAPI.BelgianTaxDashboardMonthlyIncome]
        public let recordedIncomeByPartner: RecordedIncomeByPartner?
        public let yearCalculations: [OpenAPI.BelgianTaxDashboardYearCalculation]
        /// Existing projected v1 profile for the viewed year; presentation only. The household remains
        /// the editable source.
        public let currentInputs: JSONValue
        /// Complete v1 projection for the existing input-column CSV format; includes fields omitted
        /// from the short current-inputs card.
        public let exportProfile: JSONValue
        public let suggestions: [SuggestionsItem]
        public let householdBreakdownRows: [OpenAPI.BelgianTaxDashboardHouseholdRow]
        public let rules: [OpenAPI.BelgianTaxDashboardRuleSection]

        public init(unconvertedCurrencies: [CurrencyCode], incompleteFigures: [String], tableYear: Int? = nil, year: Int, currency: CurrencyCode, isHistorical: Bool, hasIncomeSources: Bool, hasStatsData: Bool, isEmpty: Bool, portfolioTaxesForYear: Decimal, totalTaxIncludingPortfolio: Decimal, totalTaxIncludingPropertyEstimate: Decimal? = nil, yearlyIncome: [OpenAPI.BelgianTaxDashboardYearlyIncome], monthlyIncomeTax: [OpenAPI.BelgianTaxDashboardMonthlyIncome], recordedIncomeByPartner: RecordedIncomeByPartner? = nil, yearCalculations: [OpenAPI.BelgianTaxDashboardYearCalculation], currentInputs: JSONValue, exportProfile: JSONValue, suggestions: [SuggestionsItem], householdBreakdownRows: [OpenAPI.BelgianTaxDashboardHouseholdRow], rules: [OpenAPI.BelgianTaxDashboardRuleSection]) {
            self.unconvertedCurrencies = unconvertedCurrencies
            self.incompleteFigures = incompleteFigures
            self.tableYear = tableYear
            self.year = year
            self.currency = currency
            self.isHistorical = isHistorical
            self.hasIncomeSources = hasIncomeSources
            self.hasStatsData = hasStatsData
            self.isEmpty = isEmpty
            self.portfolioTaxesForYear = portfolioTaxesForYear
            self.totalTaxIncludingPortfolio = totalTaxIncludingPortfolio
            self.totalTaxIncludingPropertyEstimate = totalTaxIncludingPropertyEstimate
            self.yearlyIncome = yearlyIncome
            self.monthlyIncomeTax = monthlyIncomeTax
            self.recordedIncomeByPartner = recordedIncomeByPartner
            self.yearCalculations = yearCalculations
            self.currentInputs = currentInputs
            self.exportProfile = exportProfile
            self.suggestions = suggestions
            self.householdBreakdownRows = householdBreakdownRows
            self.rules = rules
        }

        enum CodingKeys: String, CodingKey {
            case unconvertedCurrencies = "unconvertedCurrencies"
            case incompleteFigures = "incompleteFigures"
            case tableYear = "tableYear"
            case year = "year"
            case currency = "currency"
            case isHistorical = "isHistorical"
            case hasIncomeSources = "hasIncomeSources"
            case hasStatsData = "hasStatsData"
            case isEmpty = "isEmpty"
            case portfolioTaxesForYear = "portfolioTaxesForYear"
            case totalTaxIncludingPortfolio = "totalTaxIncludingPortfolio"
            case totalTaxIncludingPropertyEstimate = "totalTaxIncludingPropertyEstimate"
            case yearlyIncome = "yearlyIncome"
            case monthlyIncomeTax = "monthlyIncomeTax"
            case recordedIncomeByPartner = "recordedIncomeByPartner"
            case yearCalculations = "yearCalculations"
            case currentInputs = "currentInputs"
            case exportProfile = "exportProfile"
            case suggestions = "suggestions"
            case householdBreakdownRows = "householdBreakdownRows"
            case rules = "rules"
        }

        public struct RecordedIncomeByPartner: Codable, Equatable, Sendable {
            public let a: Decimal
            public let b: Decimal

            public init(a: Decimal, b: Decimal) {
                self.a = a
                self.b = b
            }

            enum CodingKeys: String, CodingKey {
                case a = "A"
                case b = "B"
            }
        }

        public struct SuggestionsItem: Codable, Equatable, Sendable {
            public let id: String
            public let titleKey: String
            public let descriptionKey: String
            public let descriptionParams: [String: Decimal]?
            public let estimate: Decimal?
            public let noteKey: String?

            public init(id: String, titleKey: String, descriptionKey: String, descriptionParams: [String: Decimal]? = nil, estimate: Decimal? = nil, noteKey: String? = nil) {
                self.id = id
                self.titleKey = titleKey
                self.descriptionKey = descriptionKey
                self.descriptionParams = descriptionParams
                self.estimate = estimate
                self.noteKey = noteKey
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
                case titleKey = "titleKey"
                case descriptionKey = "descriptionKey"
                case descriptionParams = "descriptionParams"
                case estimate = "estimate"
                case noteKey = "noteKey"
            }
        }
    }

    public struct BelgianTaxDashboardHouseholdRow: Codable, Equatable, Sendable {
        public let key: String
        public let tone: Tone
        public let partnerAmounts: [String: Decimal]
        public let household: Decimal

        public init(key: String, tone: Tone, partnerAmounts: [String: Decimal], household: Decimal) {
            self.key = key
            self.tone = tone
            self.partnerAmounts = partnerAmounts
            self.household = household
        }

        enum CodingKeys: String, CodingKey {
            case key = "key"
            case tone = "tone"
            case partnerAmounts = "partnerAmounts"
            case household = "household"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Tone: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case base
            case reduction
            case adjustment
            case total
            case unknown(String)

            public static var allKnownCases: [Tone] {
                [.base, .reduction, .adjustment, .total]
            }

            public static var allCases: [Tone] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "base": self = .base
                case "reduction": self = .reduction
                case "adjustment": self = .adjustment
                case "total": self = .total
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .base: return "base"
                case .reduction: return "reduction"
                case .adjustment: return "adjustment"
                case .total: return "total"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxDashboardMonthlyIncome: Codable, Equatable, Sendable {
        public let period: String
        public let income: Decimal
        public let estimatedTax: Decimal

        public init(period: String, income: Decimal, estimatedTax: Decimal) {
            self.period = period
            self.income = income
            self.estimatedTax = estimatedTax
        }

        enum CodingKeys: String, CodingKey {
            case period = "period"
            case income = "income"
            case estimatedTax = "estimatedTax"
        }
    }

    public struct BelgianTaxDashboardRuleSection: Codable, Equatable, Sendable {
        public let titleKey: String
        public let itemKeys: [String]

        public init(titleKey: String, itemKeys: [String]) {
            self.titleKey = titleKey
            self.itemKeys = itemKeys
        }

        enum CodingKeys: String, CodingKey {
            case titleKey = "titleKey"
            case itemKeys = "itemKeys"
        }
    }

    public struct BelgianTaxDashboardYearCalculation: Codable, Equatable, Sendable {
        public let year: Int
        public let calculation: OpenAPI.BelgianTaxHistoricalCalculation
        public let isFiled: Bool
        public let hasFrozenCalculation: Bool
        public let isCurrent: Bool
        public let hasSnapshot: Bool
        public let hasTransactions: Bool

        public init(year: Int, calculation: OpenAPI.BelgianTaxHistoricalCalculation, isFiled: Bool, hasFrozenCalculation: Bool, isCurrent: Bool, hasSnapshot: Bool, hasTransactions: Bool) {
            self.year = year
            self.calculation = calculation
            self.isFiled = isFiled
            self.hasFrozenCalculation = hasFrozenCalculation
            self.isCurrent = isCurrent
            self.hasSnapshot = hasSnapshot
            self.hasTransactions = hasTransactions
        }

        enum CodingKeys: String, CodingKey {
            case year = "year"
            case calculation = "calculation"
            case isFiled = "isFiled"
            case hasFrozenCalculation = "hasFrozenCalculation"
            case isCurrent = "isCurrent"
            case hasSnapshot = "hasSnapshot"
            case hasTransactions = "hasTransactions"
        }
    }

    public struct BelgianTaxDashboardYearlyIncome: Codable, Equatable, Sendable {
        public let year: String
        public let income: Decimal
        public let estimatedTax: Decimal
        public let netAfterTax: Decimal
        public let isApproximated: Bool
        /// Additive (ADR-216). The year whose tax table was used, when this year has none of its own.
        public let tableYear: Int?

        public init(year: String, income: Decimal, estimatedTax: Decimal, netAfterTax: Decimal, isApproximated: Bool, tableYear: Int? = nil) {
            self.year = year
            self.income = income
            self.estimatedTax = estimatedTax
            self.netAfterTax = netAfterTax
            self.isApproximated = isApproximated
            self.tableYear = tableYear
        }

        enum CodingKeys: String, CodingKey {
            case year = "year"
            case income = "income"
            case estimatedTax = "estimatedTax"
            case netAfterTax = "netAfterTax"
            case isApproximated = "isApproximated"
            case tableYear = "tableYear"
        }
    }

    public struct BelgianTaxExemptionAllocation: Codable, Equatable, Sendable {
        public let basic: Decimal
        public let disability: Decimal
        public let dependentSupplements: Decimal
        public let isolatedParentSupplement: Decimal
        /// basic + disability + dependentSupplements + isolatedParentSupplement.
        public let ownTotal: Decimal
        /// Unused exemption received from the other spouse (joint assessment).
        public let transferredIn: Decimal
        /// Unused exemption passed to the other spouse (joint assessment).
        public let transferredOut: Decimal
        /// ownTotal + transferredIn − transferredOut.
        public let total: Decimal
        /// Part of `total` charged on the taxable income: min(total, taxable income).
        public let applied: Decimal

        public init(basic: Decimal, disability: Decimal, dependentSupplements: Decimal, isolatedParentSupplement: Decimal, ownTotal: Decimal, transferredIn: Decimal, transferredOut: Decimal, total: Decimal, applied: Decimal) {
            self.basic = basic
            self.disability = disability
            self.dependentSupplements = dependentSupplements
            self.isolatedParentSupplement = isolatedParentSupplement
            self.ownTotal = ownTotal
            self.transferredIn = transferredIn
            self.transferredOut = transferredOut
            self.total = total
            self.applied = applied
        }

        enum CodingKeys: String, CodingKey {
            case basic = "basic"
            case disability = "disability"
            case dependentSupplements = "dependentSupplements"
            case isolatedParentSupplement = "isolatedParentSupplement"
            case ownTotal = "ownTotal"
            case transferredIn = "transferredIn"
            case transferredOut = "transferredOut"
            case total = "total"
            case applied = "applied"
        }
    }

    /// Display calculation: current results contain every field. Frozen legacy calculations are
    /// returned verbatim and may lack fields introduced later; omitted figures must remain unavailable,
    /// never silently recomputed or filled with zero.
    public struct BelgianTaxHistoricalCalculation: Codable, Equatable, Sendable {
        /// The taxpayer's own gross income (salary + other taxable income).
        public let grossIncome: Decimal?
        /// Spouse's professional income counted under a joint assessment (0 otherwise). `totalPIT` and
        /// the special social security contribution cover both spouses, so `householdGrossIncome`,
        /// `netTakeHome` and `effectiveRate` include it.
        public let spouseProfessionalIncome: Decimal?
        /// `grossIncome + spouseProfessionalIncome`; the base of `netTakeHome` and `effectiveRate`.
        public let householdGrossIncome: Decimal?
        public let employeeSocialSecurity: Decimal?
        /// Social contributions of self-employed activities, as entered; part of `totalTaxBurden`. Left out
        /// when none are entered.
        public let selfEmployedContributions: Decimal?
        public let specialSocialSecurityContribution: Decimal?
        public let personalExemptionAmount: Decimal?
        public let netIncomeAfterSS: Decimal?
        public let professionalExpenses: Decimal?
        public let otherDeductionsTotal: Decimal?
        public let deductions: [String: Decimal]?
        public let taxableIncome: Decimal?
        public let federalPITBracket1: Decimal?
        public let federalPITBracket2: Decimal?
        public let federalPITBracket3: Decimal?
        public let federalPITBracket4: Decimal?
        /// Federal PIT before any reduction (exemption, credits).
        public let federalPITBeforeExemption: Decimal?
        public let personalExemptionBenefit: Decimal?
        public let federalTaxCredits: Decimal?
        /// Regime applied for own-home credit, if any.
        public let ownHomeCreditRegime: OwnHomeCreditRegime?
        /// Estimated regional own-home tax credit (Flemish woonbonus / Walloon chèque habitat).
        public let ownHomeCredit: Decimal?
        /// Sum of reductions actually applied to PIT (clamped — never exceeds gross PIT).
        public let taxReductions: Decimal?
        /// Reduction for pensions (WIB 92 arts 147-153), part of `federalTaxCredits`. Absent on
        /// calculations frozen before 2026-10-11.
        public let pensionReduction: Decimal?
        public let federalPITAfterReductions: Decimal?
        public let communalSurcharge: Decimal?
        /// Federal PIT after reductions + communal surcharge (income tax only).
        public let totalPIT: Decimal
        /// Income tax + social security + special SS contribution + property tax estimate.
        public let totalTaxBurden: Decimal?
        public let effectiveRate: Decimal?
        public let marginalRate: Decimal?
        public let netTakeHome: Decimal?
        public let monthlyTaxReserve: Decimal?
        public let propertyTaxEstimate: Decimal?
        /// Estimated dividend WHT reclaimable through the tax return (first €X of dividends).
        public let dividendWhtReclaim: Decimal?
        /// Estimated savings deposit interest non-recoverable tax (15% above exemption).
        public let savingsInterestTax: Decimal?
        /// Income transferred to the non-earning / lower-earning spouse under the marital quotient. 0
        /// when filing status is single or when both spouses earn comparably.
        public let maritalQuotientTransfer: Decimal?
        /// Estimated tax reduction attributable to the marital quotient (informational).
        public let maritalQuotientBenefit: Decimal?
        /// Estimated service-voucher regional credit (after marital quotient).
        public let serviceVoucherCredit: Decimal?
        public let breakdown: [BreakdownItem]?

        public init(grossIncome: Decimal? = nil, spouseProfessionalIncome: Decimal? = nil, householdGrossIncome: Decimal? = nil, employeeSocialSecurity: Decimal? = nil, selfEmployedContributions: Decimal? = nil, specialSocialSecurityContribution: Decimal? = nil, personalExemptionAmount: Decimal? = nil, netIncomeAfterSS: Decimal? = nil, professionalExpenses: Decimal? = nil, otherDeductionsTotal: Decimal? = nil, deductions: [String: Decimal]? = nil, taxableIncome: Decimal? = nil, federalPITBracket1: Decimal? = nil, federalPITBracket2: Decimal? = nil, federalPITBracket3: Decimal? = nil, federalPITBracket4: Decimal? = nil, federalPITBeforeExemption: Decimal? = nil, personalExemptionBenefit: Decimal? = nil, federalTaxCredits: Decimal? = nil, ownHomeCreditRegime: OwnHomeCreditRegime? = nil, ownHomeCredit: Decimal? = nil, taxReductions: Decimal? = nil, pensionReduction: Decimal? = nil, federalPITAfterReductions: Decimal? = nil, communalSurcharge: Decimal? = nil, totalPIT: Decimal, totalTaxBurden: Decimal? = nil, effectiveRate: Decimal? = nil, marginalRate: Decimal? = nil, netTakeHome: Decimal? = nil, monthlyTaxReserve: Decimal? = nil, propertyTaxEstimate: Decimal? = nil, dividendWhtReclaim: Decimal? = nil, savingsInterestTax: Decimal? = nil, maritalQuotientTransfer: Decimal? = nil, maritalQuotientBenefit: Decimal? = nil, serviceVoucherCredit: Decimal? = nil, breakdown: [BreakdownItem]? = nil) {
            self.grossIncome = grossIncome
            self.spouseProfessionalIncome = spouseProfessionalIncome
            self.householdGrossIncome = householdGrossIncome
            self.employeeSocialSecurity = employeeSocialSecurity
            self.selfEmployedContributions = selfEmployedContributions
            self.specialSocialSecurityContribution = specialSocialSecurityContribution
            self.personalExemptionAmount = personalExemptionAmount
            self.netIncomeAfterSS = netIncomeAfterSS
            self.professionalExpenses = professionalExpenses
            self.otherDeductionsTotal = otherDeductionsTotal
            self.deductions = deductions
            self.taxableIncome = taxableIncome
            self.federalPITBracket1 = federalPITBracket1
            self.federalPITBracket2 = federalPITBracket2
            self.federalPITBracket3 = federalPITBracket3
            self.federalPITBracket4 = federalPITBracket4
            self.federalPITBeforeExemption = federalPITBeforeExemption
            self.personalExemptionBenefit = personalExemptionBenefit
            self.federalTaxCredits = federalTaxCredits
            self.ownHomeCreditRegime = ownHomeCreditRegime
            self.ownHomeCredit = ownHomeCredit
            self.taxReductions = taxReductions
            self.pensionReduction = pensionReduction
            self.federalPITAfterReductions = federalPITAfterReductions
            self.communalSurcharge = communalSurcharge
            self.totalPIT = totalPIT
            self.totalTaxBurden = totalTaxBurden
            self.effectiveRate = effectiveRate
            self.marginalRate = marginalRate
            self.netTakeHome = netTakeHome
            self.monthlyTaxReserve = monthlyTaxReserve
            self.propertyTaxEstimate = propertyTaxEstimate
            self.dividendWhtReclaim = dividendWhtReclaim
            self.savingsInterestTax = savingsInterestTax
            self.maritalQuotientTransfer = maritalQuotientTransfer
            self.maritalQuotientBenefit = maritalQuotientBenefit
            self.serviceVoucherCredit = serviceVoucherCredit
            self.breakdown = breakdown
        }

        enum CodingKeys: String, CodingKey {
            case grossIncome = "grossIncome"
            case spouseProfessionalIncome = "spouseProfessionalIncome"
            case householdGrossIncome = "householdGrossIncome"
            case employeeSocialSecurity = "employeeSocialSecurity"
            case selfEmployedContributions = "selfEmployedContributions"
            case specialSocialSecurityContribution = "specialSocialSecurityContribution"
            case personalExemptionAmount = "personalExemptionAmount"
            case netIncomeAfterSS = "netIncomeAfterSS"
            case professionalExpenses = "professionalExpenses"
            case otherDeductionsTotal = "otherDeductionsTotal"
            case deductions = "deductions"
            case taxableIncome = "taxableIncome"
            case federalPITBracket1 = "federalPITBracket1"
            case federalPITBracket2 = "federalPITBracket2"
            case federalPITBracket3 = "federalPITBracket3"
            case federalPITBracket4 = "federalPITBracket4"
            case federalPITBeforeExemption = "federalPITBeforeExemption"
            case personalExemptionBenefit = "personalExemptionBenefit"
            case federalTaxCredits = "federalTaxCredits"
            case ownHomeCreditRegime = "ownHomeCreditRegime"
            case ownHomeCredit = "ownHomeCredit"
            case taxReductions = "taxReductions"
            case pensionReduction = "pensionReduction"
            case federalPITAfterReductions = "federalPITAfterReductions"
            case communalSurcharge = "communalSurcharge"
            case totalPIT = "totalPIT"
            case totalTaxBurden = "totalTaxBurden"
            case effectiveRate = "effectiveRate"
            case marginalRate = "marginalRate"
            case netTakeHome = "netTakeHome"
            case monthlyTaxReserve = "monthlyTaxReserve"
            case propertyTaxEstimate = "propertyTaxEstimate"
            case dividendWhtReclaim = "dividendWhtReclaim"
            case savingsInterestTax = "savingsInterestTax"
            case maritalQuotientTransfer = "maritalQuotientTransfer"
            case maritalQuotientBenefit = "maritalQuotientBenefit"
            case serviceVoucherCredit = "serviceVoucherCredit"
            case breakdown = "breakdown"
        }

        /// Regime applied for own-home credit, if any.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum OwnHomeCreditRegime: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case none
            case flemishWoonbonus
            case walloonChequeHabitat
            case unknown(String)

            public static var allKnownCases: [OwnHomeCreditRegime] {
                [.none, .flemishWoonbonus, .walloonChequeHabitat]
            }

            public static var allCases: [OwnHomeCreditRegime] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "none": self = .none
                case "flemish_woonbonus": self = .flemishWoonbonus
                case "walloon_cheque_habitat": self = .walloonChequeHabitat
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .none: return "none"
                case .flemishWoonbonus: return "flemish_woonbonus"
                case .walloonChequeHabitat: return "walloon_cheque_habitat"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct BreakdownItem: Codable, Equatable, Sendable {
            /// English calculation-side label. Not a display string: the on-screen PIT table renders its
            /// own translated rows (`tax.pit.row.*`). Consumers that do surface a row translate it
            /// themselves.
            public let label: String
            public let amount: Decimal
            public let rate: Decimal?
            public let bracket: String?
            /// 1-based bracket ordinal, present only on progressive-bracket rows. Carried explicitly
            /// because empty brackets are omitted from the array, so position does not imply the bracket
            /// number. Maps to the `tax.pit.row.bracket{n}` translation keys.
            public let bracketNumber: Decimal?

            public init(label: String, amount: Decimal, rate: Decimal? = nil, bracket: String? = nil, bracketNumber: Decimal? = nil) {
                self.label = label
                self.amount = amount
                self.rate = rate
                self.bracket = bracket
                self.bracketNumber = bracketNumber
            }

            enum CodingKeys: String, CodingKey {
                case label = "label"
                case amount = "amount"
                case rate = "rate"
                case bracket = "bracket"
                case bracketNumber = "bracketNumber"
            }
        }
    }

    public struct BelgianTaxHouseholdCsssResult: Codable, Equatable, Sendable {
        public let scale: Scale
        /// Household base under joint assessment, otherwise the sum of each subject partner's base.
        public let base: Decimal
        public let total: Decimal

        public init(scale: Scale, base: Decimal, total: Decimal) {
            self.scale = scale
            self.base = base
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case scale = "scale"
            case base = "base"
            case total = "total"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Scale: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case single
            case joint
            case none
            case unknown(String)

            public static var allKnownCases: [Scale] {
                [.single, .joint, .none]
            }

            public static var allCases: [Scale] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "single": self = .single
                case "joint": self = .joint
                case "none": self = .none
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .single: return "single"
                case .joint: return "joint"
                case .none: return "none"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    /// V2 household; accepts the same fields and limits as belgian_tax_household_v2 settings. Partner
    /// and activity IDs must be unique, partner A is required, partner references must exist, and
    /// pensionKind/netProfessionalIncome are restricted to their matching activity kinds.
    public struct BelgianTaxHouseholdInput: Codable, Equatable, Sendable {
        public let version: Int
        public let taxYear: Int
        public let profileConfigured: Bool
        public let region: Region
        public let communalSurchargePercent: Decimal
        public let partners: [OpenAPI.BelgianTaxInputPartner]
        public let relationship: OpenAPI.BelgianTaxInputRelationship
        public let dependents: OpenAPI.BelgianTaxInputDependents
        public let home: OpenAPI.BelgianTaxInputHome
        public let taxIncomeCategoryIds: [CategoryID]?
        public let migratedFrom: OpenAPI.BelgianTaxInputMigratedFrom?

        public init(version: Int, taxYear: Int, profileConfigured: Bool, region: Region, communalSurchargePercent: Decimal, partners: [OpenAPI.BelgianTaxInputPartner], relationship: OpenAPI.BelgianTaxInputRelationship, dependents: OpenAPI.BelgianTaxInputDependents, home: OpenAPI.BelgianTaxInputHome, taxIncomeCategoryIds: [CategoryID]? = nil, migratedFrom: OpenAPI.BelgianTaxInputMigratedFrom? = nil) {
            self.version = version
            self.taxYear = taxYear
            self.profileConfigured = profileConfigured
            self.region = region
            self.communalSurchargePercent = communalSurchargePercent
            self.partners = partners
            self.relationship = relationship
            self.dependents = dependents
            self.home = home
            self.taxIncomeCategoryIds = taxIncomeCategoryIds
            self.migratedFrom = migratedFrom
        }

        enum CodingKeys: String, CodingKey {
            case version = "version"
            case taxYear = "taxYear"
            case profileConfigured = "profileConfigured"
            case region = "region"
            case communalSurchargePercent = "communalSurchargePercent"
            case partners = "partners"
            case relationship = "relationship"
            case dependents = "dependents"
            case home = "home"
            case taxIncomeCategoryIds = "taxIncomeCategoryIds"
            case migratedFrom = "migratedFrom"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Region: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case flanders
            case wallonia
            case brussels
            case unknown(String)

            public static var allKnownCases: [Region] {
                [.flanders, .wallonia, .brussels]
            }

            public static var allCases: [Region] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "flanders": self = .flanders
                case "wallonia": self = .wallonia
                case "brussels": self = .brussels
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .flanders: return "flanders"
                case .wallonia: return "wallonia"
                case .brussels: return "brussels"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxHouseholdTaxIssue: Codable, Equatable, Sendable {
        public let code: Code
        public let severity: Severity
        public let partnerId: PartnerId?
        public let activityId: TaxPartnerActivityID?

        public init(code: Code, severity: Severity, partnerId: PartnerId? = nil, activityId: TaxPartnerActivityID? = nil) {
            self.code = code
            self.severity = severity
            self.partnerId = partnerId
            self.activityId = activityId
        }

        enum CodingKeys: String, CodingKey {
            case code = "code"
            case severity = "severity"
            case partnerId = "partnerId"
            case activityId = "activityId"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Code: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case relationshipDatesMissing
            case treatyExemptSeparateAssessment
            case deceasedPartnerNotAssessed
            case directorContributionsNotDeducted
            case forfaitCategoryAggregationUnverified
            case unionDuesOutsideRemunerationClaim
            case lossOffsetNotModelled
            case jointReductionAllocationUnverified
            case csssMixedActivityBaseUnverified
            case refundableChildCreditNotModelled
            case isolatedParentSupplementNotGranted
            case seniorQuotientCapBirthYearsMissing
            case woonbonusChildrenAtLoanStartMissing
            case pensionReductionActivityIncomeNotExcluded
            case pensionExclusionOtherIncomeCountedAsActivity
            case pensionQuotientPartialExclusionUnverified
            case donationJointCeilingUnverified
            case mortgageRegionNotUsed
            case unknown(String)

            public static var allKnownCases: [Code] {
                [.relationshipDatesMissing, .treatyExemptSeparateAssessment, .deceasedPartnerNotAssessed, .directorContributionsNotDeducted, .forfaitCategoryAggregationUnverified, .unionDuesOutsideRemunerationClaim, .lossOffsetNotModelled, .jointReductionAllocationUnverified, .csssMixedActivityBaseUnverified, .refundableChildCreditNotModelled, .isolatedParentSupplementNotGranted, .seniorQuotientCapBirthYearsMissing, .woonbonusChildrenAtLoanStartMissing, .pensionReductionActivityIncomeNotExcluded, .pensionExclusionOtherIncomeCountedAsActivity, .pensionQuotientPartialExclusionUnverified, .donationJointCeilingUnverified, .mortgageRegionNotUsed]
            }

            public static var allCases: [Code] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "relationship_dates_missing": self = .relationshipDatesMissing
                case "treaty_exempt_separate_assessment": self = .treatyExemptSeparateAssessment
                case "deceased_partner_not_assessed": self = .deceasedPartnerNotAssessed
                case "director_contributions_not_deducted": self = .directorContributionsNotDeducted
                case "forfait_category_aggregation_unverified": self = .forfaitCategoryAggregationUnverified
                case "union_dues_outside_remuneration_claim": self = .unionDuesOutsideRemunerationClaim
                case "loss_offset_not_modelled": self = .lossOffsetNotModelled
                case "joint_reduction_allocation_unverified": self = .jointReductionAllocationUnverified
                case "csss_mixed_activity_base_unverified": self = .csssMixedActivityBaseUnverified
                case "refundable_child_credit_not_modelled": self = .refundableChildCreditNotModelled
                case "isolated_parent_supplement_not_granted": self = .isolatedParentSupplementNotGranted
                case "senior_quotient_cap_birth_years_missing": self = .seniorQuotientCapBirthYearsMissing
                case "woonbonus_children_at_loan_start_missing": self = .woonbonusChildrenAtLoanStartMissing
                case "pension_reduction_activity_income_not_excluded": self = .pensionReductionActivityIncomeNotExcluded
                case "pension_exclusion_other_income_counted_as_activity": self = .pensionExclusionOtherIncomeCountedAsActivity
                case "pension_quotient_partial_exclusion_unverified": self = .pensionQuotientPartialExclusionUnverified
                case "donation_joint_ceiling_unverified": self = .donationJointCeilingUnverified
                case "mortgage_region_not_used": self = .mortgageRegionNotUsed
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .relationshipDatesMissing: return "relationship_dates_missing"
                case .treatyExemptSeparateAssessment: return "treaty_exempt_separate_assessment"
                case .deceasedPartnerNotAssessed: return "deceased_partner_not_assessed"
                case .directorContributionsNotDeducted: return "director_contributions_not_deducted"
                case .forfaitCategoryAggregationUnverified: return "forfait_category_aggregation_unverified"
                case .unionDuesOutsideRemunerationClaim: return "union_dues_outside_remuneration_claim"
                case .lossOffsetNotModelled: return "loss_offset_not_modelled"
                case .jointReductionAllocationUnverified: return "joint_reduction_allocation_unverified"
                case .csssMixedActivityBaseUnverified: return "csss_mixed_activity_base_unverified"
                case .refundableChildCreditNotModelled: return "refundable_child_credit_not_modelled"
                case .isolatedParentSupplementNotGranted: return "isolated_parent_supplement_not_granted"
                case .seniorQuotientCapBirthYearsMissing: return "senior_quotient_cap_birth_years_missing"
                case .woonbonusChildrenAtLoanStartMissing: return "woonbonus_children_at_loan_start_missing"
                case .pensionReductionActivityIncomeNotExcluded: return "pension_reduction_activity_income_not_excluded"
                case .pensionExclusionOtherIncomeCountedAsActivity: return "pension_exclusion_other_income_counted_as_activity"
                case .pensionQuotientPartialExclusionUnverified: return "pension_quotient_partial_exclusion_unverified"
                case .donationJointCeilingUnverified: return "donation_joint_ceiling_unverified"
                case .mortgageRegionNotUsed: return "mortgage_region_not_used"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Severity: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case info
            case warning
            case needsSource
            case unknown(String)

            public static var allKnownCases: [Severity] {
                [.info, .warning, .needsSource]
            }

            public static var allCases: [Severity] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "info": self = .info
                case "warning": self = .warning
                case "needs_source": self = .needsSource
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .info: return "info"
                case .warning: return "warning"
                case .needsSource: return "needs_source"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [PartnerId] {
                [.a, .b]
            }

            public static var allCases: [PartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxHouseholdTaxResult: Codable, Equatable, Sendable {
        public let engineVersion: Int
        public let incomeYear: Int
        public let assessment: OpenAPI.BelgianTaxAssessmentDecision
        public let partners: [OpenAPI.BelgianTaxPartnerTaxResult]
        public let quotient: OpenAPI.BelgianTaxMaritalQuotientResult
        public let csss: OpenAPI.BelgianTaxHouseholdCsssResult
        public let propertyTaxEstimate: Decimal
        public let totals: OpenAPI.BelgianTaxHouseholdTotals
        public let issues: [OpenAPI.BelgianTaxHouseholdTaxIssue]

        public init(engineVersion: Int, incomeYear: Int, assessment: OpenAPI.BelgianTaxAssessmentDecision, partners: [OpenAPI.BelgianTaxPartnerTaxResult], quotient: OpenAPI.BelgianTaxMaritalQuotientResult, csss: OpenAPI.BelgianTaxHouseholdCsssResult, propertyTaxEstimate: Decimal, totals: OpenAPI.BelgianTaxHouseholdTotals, issues: [OpenAPI.BelgianTaxHouseholdTaxIssue]) {
            self.engineVersion = engineVersion
            self.incomeYear = incomeYear
            self.assessment = assessment
            self.partners = partners
            self.quotient = quotient
            self.csss = csss
            self.propertyTaxEstimate = propertyTaxEstimate
            self.totals = totals
            self.issues = issues
        }

        enum CodingKeys: String, CodingKey {
            case engineVersion = "engineVersion"
            case incomeYear = "incomeYear"
            case assessment = "assessment"
            case partners = "partners"
            case quotient = "quotient"
            case csss = "csss"
            case propertyTaxEstimate = "propertyTaxEstimate"
            case totals = "totals"
            case issues = "issues"
        }
    }

    public struct BelgianTaxHouseholdTotals: Codable, Equatable, Sendable {
        /// Cash income: gross activity income, other taxable income and already-net amounts.
        public let grossIncome: Decimal
        public let employeeSocialSecurity: Decimal
        public let professionalExpenses: Decimal
        public let netProfessionalIncome: Decimal
        public let taxableIncome: Decimal
        public let federalPITBeforeExemption: Decimal
        public let personalExemptionBenefit: Decimal
        public let taxReductions: Decimal
        public let federalPITAfterReductions: Decimal
        public let communalSurcharge: Decimal
        public let totalPIT: Decimal
        public let specialSocialSecurityContribution: Decimal
        public let propertyTaxEstimate: Decimal
        public let totalTaxBurden: Decimal
        public let netTakeHome: Decimal
        public let dividendWhtReclaim: Decimal
        public let savingsInterestTax: Decimal
        /// Refundable child tax credit (art. 134 §3); always 0 until the formula is sourced.
        public let refundableChildCredit: Decimal

        public init(grossIncome: Decimal, employeeSocialSecurity: Decimal, professionalExpenses: Decimal, netProfessionalIncome: Decimal, taxableIncome: Decimal, federalPITBeforeExemption: Decimal, personalExemptionBenefit: Decimal, taxReductions: Decimal, federalPITAfterReductions: Decimal, communalSurcharge: Decimal, totalPIT: Decimal, specialSocialSecurityContribution: Decimal, propertyTaxEstimate: Decimal, totalTaxBurden: Decimal, netTakeHome: Decimal, dividendWhtReclaim: Decimal, savingsInterestTax: Decimal, refundableChildCredit: Decimal) {
            self.grossIncome = grossIncome
            self.employeeSocialSecurity = employeeSocialSecurity
            self.professionalExpenses = professionalExpenses
            self.netProfessionalIncome = netProfessionalIncome
            self.taxableIncome = taxableIncome
            self.federalPITBeforeExemption = federalPITBeforeExemption
            self.personalExemptionBenefit = personalExemptionBenefit
            self.taxReductions = taxReductions
            self.federalPITAfterReductions = federalPITAfterReductions
            self.communalSurcharge = communalSurcharge
            self.totalPIT = totalPIT
            self.specialSocialSecurityContribution = specialSocialSecurityContribution
            self.propertyTaxEstimate = propertyTaxEstimate
            self.totalTaxBurden = totalTaxBurden
            self.netTakeHome = netTakeHome
            self.dividendWhtReclaim = dividendWhtReclaim
            self.savingsInterestTax = savingsInterestTax
            self.refundableChildCredit = refundableChildCredit
        }

        enum CodingKeys: String, CodingKey {
            case grossIncome = "grossIncome"
            case employeeSocialSecurity = "employeeSocialSecurity"
            case professionalExpenses = "professionalExpenses"
            case netProfessionalIncome = "netProfessionalIncome"
            case taxableIncome = "taxableIncome"
            case federalPITBeforeExemption = "federalPITBeforeExemption"
            case personalExemptionBenefit = "personalExemptionBenefit"
            case taxReductions = "taxReductions"
            case federalPITAfterReductions = "federalPITAfterReductions"
            case communalSurcharge = "communalSurcharge"
            case totalPIT = "totalPIT"
            case specialSocialSecurityContribution = "specialSocialSecurityContribution"
            case propertyTaxEstimate = "propertyTaxEstimate"
            case totalTaxBurden = "totalTaxBurden"
            case netTakeHome = "netTakeHome"
            case dividendWhtReclaim = "dividendWhtReclaim"
            case savingsInterestTax = "savingsInterestTax"
            case refundableChildCredit = "refundableChildCredit"
        }
    }

    public struct BelgianTaxInputDependents: Codable, Equatable, Sendable {
        public let children: Int
        public let childrenUnder3: Int?
        public let childrenDisabled: Int?
        public let otherPersons: Int
        public let otherPersonsDisabled: Int?
        public let claimantPartnerId: ClaimantPartnerId?

        public init(children: Int, childrenUnder3: Int? = nil, childrenDisabled: Int? = nil, otherPersons: Int, otherPersonsDisabled: Int? = nil, claimantPartnerId: ClaimantPartnerId? = nil) {
            self.children = children
            self.childrenUnder3 = childrenUnder3
            self.childrenDisabled = childrenDisabled
            self.otherPersons = otherPersons
            self.otherPersonsDisabled = otherPersonsDisabled
            self.claimantPartnerId = claimantPartnerId
        }

        enum CodingKeys: String, CodingKey {
            case children = "children"
            case childrenUnder3 = "childrenUnder3"
            case childrenDisabled = "childrenDisabled"
            case otherPersons = "otherPersons"
            case otherPersonsDisabled = "otherPersonsDisabled"
            case claimantPartnerId = "claimantPartnerId"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ClaimantPartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [ClaimantPartnerId] {
                [.a, .b]
            }

            public static var allCases: [ClaimantPartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxInputHome: Codable, Equatable, Sendable {
        public let cadastralIncome: Decimal
        public let cadastralCentimesOverride: Decimal?
        public let additionalResidences: [OpenAPI.BelgianTaxInputHomeAdditionalResidence]?
        public let mortgageInterestPaid: Decimal
        public let mortgageCapitalRepaid: Decimal?
        public let mortgageStartYear: Int?
        public let mortgageRegion: MortgageRegion?
        public let mortgageIsPrimaryResidence: Bool?
        public let mortgageCreditPartnerId: MortgageCreditPartnerId?
        public let mortgageSharePartnerB: Decimal?
        public let firstQualifyingYear: Int?
        public let woonbonusChildrenAtLoanStart: Int?

        public init(cadastralIncome: Decimal, cadastralCentimesOverride: Decimal? = nil, additionalResidences: [OpenAPI.BelgianTaxInputHomeAdditionalResidence]? = nil, mortgageInterestPaid: Decimal, mortgageCapitalRepaid: Decimal? = nil, mortgageStartYear: Int? = nil, mortgageRegion: MortgageRegion? = nil, mortgageIsPrimaryResidence: Bool? = nil, mortgageCreditPartnerId: MortgageCreditPartnerId? = nil, mortgageSharePartnerB: Decimal? = nil, firstQualifyingYear: Int? = nil, woonbonusChildrenAtLoanStart: Int? = nil) {
            self.cadastralIncome = cadastralIncome
            self.cadastralCentimesOverride = cadastralCentimesOverride
            self.additionalResidences = additionalResidences
            self.mortgageInterestPaid = mortgageInterestPaid
            self.mortgageCapitalRepaid = mortgageCapitalRepaid
            self.mortgageStartYear = mortgageStartYear
            self.mortgageRegion = mortgageRegion
            self.mortgageIsPrimaryResidence = mortgageIsPrimaryResidence
            self.mortgageCreditPartnerId = mortgageCreditPartnerId
            self.mortgageSharePartnerB = mortgageSharePartnerB
            self.firstQualifyingYear = firstQualifyingYear
            self.woonbonusChildrenAtLoanStart = woonbonusChildrenAtLoanStart
        }

        enum CodingKeys: String, CodingKey {
            case cadastralIncome = "cadastralIncome"
            case cadastralCentimesOverride = "cadastralCentimesOverride"
            case additionalResidences = "additionalResidences"
            case mortgageInterestPaid = "mortgageInterestPaid"
            case mortgageCapitalRepaid = "mortgageCapitalRepaid"
            case mortgageStartYear = "mortgageStartYear"
            case mortgageRegion = "mortgageRegion"
            case mortgageIsPrimaryResidence = "mortgageIsPrimaryResidence"
            case mortgageCreditPartnerId = "mortgageCreditPartnerId"
            case mortgageSharePartnerB = "mortgageSharePartnerB"
            case firstQualifyingYear = "firstQualifyingYear"
            case woonbonusChildrenAtLoanStart = "woonbonusChildrenAtLoanStart"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum MortgageRegion: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case flanders
            case wallonia
            case brussels
            case unknown(String)

            public static var allKnownCases: [MortgageRegion] {
                [.flanders, .wallonia, .brussels]
            }

            public static var allCases: [MortgageRegion] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "flanders": self = .flanders
                case "wallonia": self = .wallonia
                case "brussels": self = .brussels
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .flanders: return "flanders"
                case .wallonia: return "wallonia"
                case .brussels: return "brussels"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum MortgageCreditPartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [MortgageCreditPartnerId] {
                [.a, .b]
            }

            public static var allCases: [MortgageCreditPartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxInputHomeAdditionalResidence: Codable, Equatable, Sendable {
        public let label: String?
        public let cadastralIncome: Decimal
        public let region: Region?
        public let isOwnHome: Bool?
        public let centimesOverride: Decimal?

        public init(label: String? = nil, cadastralIncome: Decimal, region: Region? = nil, isOwnHome: Bool? = nil, centimesOverride: Decimal? = nil) {
            self.label = label
            self.cadastralIncome = cadastralIncome
            self.region = region
            self.isOwnHome = isOwnHome
            self.centimesOverride = centimesOverride
        }

        enum CodingKeys: String, CodingKey {
            case label = "label"
            case cadastralIncome = "cadastralIncome"
            case region = "region"
            case isOwnHome = "isOwnHome"
            case centimesOverride = "centimesOverride"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Region: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case flanders
            case wallonia
            case brussels
            case unknown(String)

            public static var allKnownCases: [Region] {
                [.flanders, .wallonia, .brussels]
            }

            public static var allCases: [Region] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "flanders": self = .flanders
                case "wallonia": self = .wallonia
                case "brussels": self = .brussels
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .flanders: return "flanders"
                case .wallonia: return "wallonia"
                case .brussels: return "brussels"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxInputMigratedFrom: Codable, Equatable, Sendable {
        public let fromVersion: Decimal
        public let unmappedFields: [OpenAPI.BelgianTaxInputMigratedFromUnmappedField]

        public init(fromVersion: Decimal, unmappedFields: [OpenAPI.BelgianTaxInputMigratedFromUnmappedField]) {
            self.fromVersion = fromVersion
            self.unmappedFields = unmappedFields
        }

        enum CodingKeys: String, CodingKey {
            case fromVersion = "fromVersion"
            case unmappedFields = "unmappedFields"
        }
    }

    public struct BelgianTaxInputMigratedFromUnmappedField: Codable, Equatable, Sendable {
        public let field: String
        public let note: String
        public let value: JSONValue?

        public init(field: String, note: String, value: JSONValue? = nil) {
            self.field = field
            self.note = note
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case field = "field"
            case note = "note"
            case value = "value"
        }
    }

    public struct BelgianTaxInputPartner: Codable, Equatable, Sendable {
        public let id: Id
        public let displayName: String?
        public let birthYear: Int?
        public let isDisabled: Bool
        public let isIsolatedParent: Bool?
        public let activities: [OpenAPI.BelgianTaxInputPartnerActivity]
        public let professionalExpenses: [String: ProfessionalExpensesValue]
        public let unionDues: Decimal
        public let otherTaxableIncome: Decimal
        public let alimonyPaid: Decimal
        public let treatyExemptProfessionalIncome: Decimal?
        public let reductions: OpenAPI.BelgianTaxInputPartnerReductions
        public let annualDividendIncome: Decimal?
        public let annualSavingsInterest: Decimal?

        public init(id: Id, displayName: String? = nil, birthYear: Int? = nil, isDisabled: Bool, isIsolatedParent: Bool? = nil, activities: [OpenAPI.BelgianTaxInputPartnerActivity], professionalExpenses: [String: ProfessionalExpensesValue], unionDues: Decimal, otherTaxableIncome: Decimal, alimonyPaid: Decimal, treatyExemptProfessionalIncome: Decimal? = nil, reductions: OpenAPI.BelgianTaxInputPartnerReductions, annualDividendIncome: Decimal? = nil, annualSavingsInterest: Decimal? = nil) {
            self.id = id
            self.displayName = displayName
            self.birthYear = birthYear
            self.isDisabled = isDisabled
            self.isIsolatedParent = isIsolatedParent
            self.activities = activities
            self.professionalExpenses = professionalExpenses
            self.unionDues = unionDues
            self.otherTaxableIncome = otherTaxableIncome
            self.alimonyPaid = alimonyPaid
            self.treatyExemptProfessionalIncome = treatyExemptProfessionalIncome
            self.reductions = reductions
            self.annualDividendIncome = annualDividendIncome
            self.annualSavingsInterest = annualSavingsInterest
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case displayName = "displayName"
            case birthYear = "birthYear"
            case isDisabled = "isDisabled"
            case isIsolatedParent = "isIsolatedParent"
            case activities = "activities"
            case professionalExpenses = "professionalExpenses"
            case unionDues = "unionDues"
            case otherTaxableIncome = "otherTaxableIncome"
            case alimonyPaid = "alimonyPaid"
            case treatyExemptProfessionalIncome = "treatyExemptProfessionalIncome"
            case reductions = "reductions"
            case annualDividendIncome = "annualDividendIncome"
            case annualSavingsInterest = "annualSavingsInterest"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Id: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [Id] {
                [.a, .b]
            }

            public static var allCases: [Id] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct ProfessionalExpensesValue: Codable, Equatable, Sendable {
            public let method: Method
            public let actualAmount: Decimal

            public init(method: Method, actualAmount: Decimal) {
                self.method = method
                self.actualAmount = actualAmount
            }

            enum CodingKeys: String, CodingKey {
                case method = "method"
                case actualAmount = "actualAmount"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Method: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case lumpSum
                case actual
                case unknown(String)

                public static var allKnownCases: [Method] {
                    [.lumpSum, .actual]
                }

                public static var allCases: [Method] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "lump_sum": self = .lumpSum
                    case "actual": self = .actual
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .lumpSum: return "lump_sum"
                    case .actual: return "actual"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct BelgianTaxInputPartnerActivity: Codable, Equatable, Sendable {
        public let id: TaxPartnerActivityID
        public let kind: Kind
        public let label: String?
        public let grossIncome: Decimal
        public let netProfessionalIncome: Decimal?
        public let pensionKind: PensionKind?
        public let startDate: CalendarDay?
        public let endDate: CalendarDay?
        public let selfEmployedOccupation: SelfEmployedOccupation?
        public let socialContributionsPaid: Decimal?
        public let withholdingTax: Decimal?
        public let prepayments: Decimal?
        public let sourceRefs: [String]?

        public init(id: TaxPartnerActivityID, kind: Kind, label: String? = nil, grossIncome: Decimal, netProfessionalIncome: Decimal? = nil, pensionKind: PensionKind? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, selfEmployedOccupation: SelfEmployedOccupation? = nil, socialContributionsPaid: Decimal? = nil, withholdingTax: Decimal? = nil, prepayments: Decimal? = nil, sourceRefs: [String]? = nil) {
            self.id = id
            self.kind = kind
            self.label = label
            self.grossIncome = grossIncome
            self.netProfessionalIncome = netProfessionalIncome
            self.pensionKind = pensionKind
            self.startDate = startDate
            self.endDate = endDate
            self.selfEmployedOccupation = selfEmployedOccupation
            self.socialContributionsPaid = socialContributionsPaid
            self.withholdingTax = withholdingTax
            self.prepayments = prepayments
            self.sourceRefs = sourceRefs
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case kind = "kind"
            case label = "label"
            case grossIncome = "grossIncome"
            case netProfessionalIncome = "netProfessionalIncome"
            case pensionKind = "pensionKind"
            case startDate = "startDate"
            case endDate = "endDate"
            case selfEmployedOccupation = "selfEmployedOccupation"
            case socialContributionsPaid = "socialContributionsPaid"
            case withholdingTax = "withholdingTax"
            case prepayments = "prepayments"
            case sourceRefs = "sourceRefs"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case employee
            case civilServant
            case director
            case selfEmployedProfits
            case selfEmployedFees
            case helpingSpouse
            case pension
            case otherProfessional
            case netProfessionalAmount
            case unknown(String)

            public static var allKnownCases: [Kind] {
                [.employee, .civilServant, .director, .selfEmployedProfits, .selfEmployedFees, .helpingSpouse, .pension, .otherProfessional, .netProfessionalAmount]
            }

            public static var allCases: [Kind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "employee": self = .employee
                case "civil_servant": self = .civilServant
                case "director": self = .director
                case "self_employed_profits": self = .selfEmployedProfits
                case "self_employed_fees": self = .selfEmployedFees
                case "helping_spouse": self = .helpingSpouse
                case "pension": self = .pension
                case "other_professional": self = .otherProfessional
                case "net_professional_amount": self = .netProfessionalAmount
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .employee: return "employee"
                case .civilServant: return "civil_servant"
                case .director: return "director"
                case .selfEmployedProfits: return "self_employed_profits"
                case .selfEmployedFees: return "self_employed_fees"
                case .helpingSpouse: return "helping_spouse"
                case .pension: return "pension"
                case .otherProfessional: return "other_professional"
                case .netProfessionalAmount: return "net_professional_amount"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PensionKind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case statutoryFromLegalAge
            case survivorOrTransition
            case other
            case unknown(String)

            public static var allKnownCases: [PensionKind] {
                [.statutoryFromLegalAge, .survivorOrTransition, .other]
            }

            public static var allCases: [PensionKind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "statutory_from_legal_age": self = .statutoryFromLegalAge
                case "survivor_or_transition": self = .survivorOrTransition
                case "other": self = .other
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .statutoryFromLegalAge: return "statutory_from_legal_age"
                case .survivorOrTransition: return "survivor_or_transition"
                case .other: return "other"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum SelfEmployedOccupation: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case main
            case secondary
            case unknown(String)

            public static var allKnownCases: [SelfEmployedOccupation] {
                [.main, .secondary]
            }

            public static var allCases: [SelfEmployedOccupation] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "main": self = .main
                case "secondary": self = .secondary
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .main: return "main"
                case .secondary: return "secondary"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxInputPartnerReductions: Codable, Equatable, Sendable {
        public let personalPensionContributions: Decimal
        public let pensionScheme: PensionScheme?
        public let pensionEligible: Bool?
        public let lifeInsurancePremiums: Decimal
        public let lifeInsuranceEligible: Bool?
        public let employeeGroupInsuranceContributions: Decimal?
        public let employeeGroupInsuranceEligible: Bool?
        public let charitableDonations: Decimal
        public let charitableDonationsEligible: Bool?
        public let childcareCosts: Decimal
        public let childcareEligibleDays: Int?
        public let childcareEligible: Bool?
        public let domesticHelpCosts: Decimal?
        public let domesticHelpEligible: Bool?
        public let serviceVoucherCount: Int?
        public let serviceVoucherSpend: Decimal?
        public let serviceVoucherEligible: Bool?
        public let medicalExpenses: Decimal

        public init(personalPensionContributions: Decimal, pensionScheme: PensionScheme? = nil, pensionEligible: Bool? = nil, lifeInsurancePremiums: Decimal, lifeInsuranceEligible: Bool? = nil, employeeGroupInsuranceContributions: Decimal? = nil, employeeGroupInsuranceEligible: Bool? = nil, charitableDonations: Decimal, charitableDonationsEligible: Bool? = nil, childcareCosts: Decimal, childcareEligibleDays: Int? = nil, childcareEligible: Bool? = nil, domesticHelpCosts: Decimal? = nil, domesticHelpEligible: Bool? = nil, serviceVoucherCount: Int? = nil, serviceVoucherSpend: Decimal? = nil, serviceVoucherEligible: Bool? = nil, medicalExpenses: Decimal) {
            self.personalPensionContributions = personalPensionContributions
            self.pensionScheme = pensionScheme
            self.pensionEligible = pensionEligible
            self.lifeInsurancePremiums = lifeInsurancePremiums
            self.lifeInsuranceEligible = lifeInsuranceEligible
            self.employeeGroupInsuranceContributions = employeeGroupInsuranceContributions
            self.employeeGroupInsuranceEligible = employeeGroupInsuranceEligible
            self.charitableDonations = charitableDonations
            self.charitableDonationsEligible = charitableDonationsEligible
            self.childcareCosts = childcareCosts
            self.childcareEligibleDays = childcareEligibleDays
            self.childcareEligible = childcareEligible
            self.domesticHelpCosts = domesticHelpCosts
            self.domesticHelpEligible = domesticHelpEligible
            self.serviceVoucherCount = serviceVoucherCount
            self.serviceVoucherSpend = serviceVoucherSpend
            self.serviceVoucherEligible = serviceVoucherEligible
            self.medicalExpenses = medicalExpenses
        }

        enum CodingKeys: String, CodingKey {
            case personalPensionContributions = "personalPensionContributions"
            case pensionScheme = "pensionScheme"
            case pensionEligible = "pensionEligible"
            case lifeInsurancePremiums = "lifeInsurancePremiums"
            case lifeInsuranceEligible = "lifeInsuranceEligible"
            case employeeGroupInsuranceContributions = "employeeGroupInsuranceContributions"
            case employeeGroupInsuranceEligible = "employeeGroupInsuranceEligible"
            case charitableDonations = "charitableDonations"
            case charitableDonationsEligible = "charitableDonationsEligible"
            case childcareCosts = "childcareCosts"
            case childcareEligibleDays = "childcareEligibleDays"
            case childcareEligible = "childcareEligible"
            case domesticHelpCosts = "domesticHelpCosts"
            case domesticHelpEligible = "domesticHelpEligible"
            case serviceVoucherCount = "serviceVoucherCount"
            case serviceVoucherSpend = "serviceVoucherSpend"
            case serviceVoucherEligible = "serviceVoucherEligible"
            case medicalExpenses = "medicalExpenses"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PensionScheme: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case _1050
            case _1350
            case unknown(String)

            public static var allKnownCases: [PensionScheme] {
                [._1050, ._1350]
            }

            public static var allCases: [PensionScheme] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "1050": self = ._1050
                case "1350": self = ._1350
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case ._1050: return "1050"
                case ._1350: return "1350"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxInputRelationship: Codable, Equatable, Sendable {
        public let events: [OpenAPI.BelgianTaxInputRelationshipEvent]
        public let deathYearElection: DeathYearElection?
        public let legacyAssumedJoint: Bool?

        public init(events: [OpenAPI.BelgianTaxInputRelationshipEvent], deathYearElection: DeathYearElection? = nil, legacyAssumedJoint: Bool? = nil) {
            self.events = events
            self.deathYearElection = deathYearElection
            self.legacyAssumedJoint = legacyAssumedJoint
        }

        enum CodingKeys: String, CodingKey {
            case events = "events"
            case deathYearElection = "deathYearElection"
            case legacyAssumedJoint = "legacyAssumedJoint"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum DeathYearElection: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case joint
            case separate
            case unknown(String)

            public static var allKnownCases: [DeathYearElection] {
                [.joint, .separate]
            }

            public static var allCases: [DeathYearElection] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "joint": self = .joint
                case "separate": self = .separate
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .joint: return "joint"
                case .separate: return "separate"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxInputRelationshipEvent: Codable, Equatable, Sendable {
        public let id: TaxRelationshipEventID
        public let kind: Kind
        public let date: CalendarDay
        public let partnerId: PartnerId?

        public init(id: TaxRelationshipEventID, kind: Kind, date: CalendarDay, partnerId: PartnerId? = nil) {
            self.id = id
            self.kind = kind
            self.date = date
            self.partnerId = partnerId
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case kind = "kind"
            case date = "date"
            case partnerId = "partnerId"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case marriage
            case legalCohabitation
            case legalCohabitationEnded
            case factualCohabitationStart
            case factualSeparation
            case divorce
            case death
            case unknown(String)

            public static var allKnownCases: [Kind] {
                [.marriage, .legalCohabitation, .legalCohabitationEnded, .factualCohabitationStart, .factualSeparation, .divorce, .death]
            }

            public static var allCases: [Kind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "marriage": self = .marriage
                case "legal_cohabitation": self = .legalCohabitation
                case "legal_cohabitation_ended": self = .legalCohabitationEnded
                case "factual_cohabitation_start": self = .factualCohabitationStart
                case "factual_separation": self = .factualSeparation
                case "divorce": self = .divorce
                case "death": self = .death
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .marriage: return "marriage"
                case .legalCohabitation: return "legal_cohabitation"
                case .legalCohabitationEnded: return "legal_cohabitation_ended"
                case .factualCohabitationStart: return "factual_cohabitation_start"
                case .factualSeparation: return "factual_separation"
                case .divorce: return "divorce"
                case .death: return "death"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [PartnerId] {
                [.a, .b]
            }

            public static var allCases: [PartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxMaritalQuotientResult: Codable, Equatable, Sendable {
        public let applied: Bool
        public let transfer: Decimal
        public let fromPartnerId: FromPartnerId?
        public let toPartnerId: ToPartnerId?
        /// min(30% of the household professional income, cap).
        public let target: Decimal
        public let cap: Decimal
        /// Combined tax saving (0 when not applied).
        public let benefit: Decimal

        public init(applied: Bool, transfer: Decimal, fromPartnerId: FromPartnerId? = nil, toPartnerId: ToPartnerId? = nil, target: Decimal, cap: Decimal, benefit: Decimal) {
            self.applied = applied
            self.transfer = transfer
            self.fromPartnerId = fromPartnerId
            self.toPartnerId = toPartnerId
            self.target = target
            self.cap = cap
            self.benefit = benefit
        }

        enum CodingKeys: String, CodingKey {
            case applied = "applied"
            case transfer = "transfer"
            case fromPartnerId = "fromPartnerId"
            case toPartnerId = "toPartnerId"
            case target = "target"
            case cap = "cap"
            case benefit = "benefit"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum FromPartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [FromPartnerId] {
                [.a, .b]
            }

            public static var allCases: [FromPartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ToPartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [ToPartnerId] {
                [.a, .b]
            }

            public static var allCases: [ToPartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxOverview: Codable, Equatable, Sendable {
        public let year: Int
        public let liveYear: Int
        public let isHistorical: Bool
        public let hasSnapshot: Bool
        public let hasProfile: Bool
        public let householdMigrationNeeded: Bool
        public let snapshotsMigrationNeeded: Bool
        public let storedValueInvalid: Bool
        public let household: OpenAPI.BelgianTaxHouseholdInput
        public let liveHousehold: OpenAPI.BelgianTaxHouseholdInput
        public let householdSnapshots: [String: OpenAPI.BelgianTaxHouseholdInput]
        public let snapshotMetas: [String: JSONValue]
        public let metadata: JSONValue
        public let calculation: OpenAPI.BelgianTaxHistoricalCalculation
        public let result: OpenAPI.BelgianTaxHouseholdTaxResult
        public let calculationSource: CalculationSource
        public let householdResultSource: HouseholdResultSource
        public let warnings: [OpenAPI.BelgianTaxSettingsWarning]
        public let records: [OpenAPI.Setting]

        public init(year: Int, liveYear: Int, isHistorical: Bool, hasSnapshot: Bool, hasProfile: Bool, householdMigrationNeeded: Bool, snapshotsMigrationNeeded: Bool, storedValueInvalid: Bool, household: OpenAPI.BelgianTaxHouseholdInput, liveHousehold: OpenAPI.BelgianTaxHouseholdInput, householdSnapshots: [String: OpenAPI.BelgianTaxHouseholdInput], snapshotMetas: [String: JSONValue], metadata: JSONValue, calculation: OpenAPI.BelgianTaxHistoricalCalculation, result: OpenAPI.BelgianTaxHouseholdTaxResult, calculationSource: CalculationSource, householdResultSource: HouseholdResultSource, warnings: [OpenAPI.BelgianTaxSettingsWarning], records: [OpenAPI.Setting]) {
            self.year = year
            self.liveYear = liveYear
            self.isHistorical = isHistorical
            self.hasSnapshot = hasSnapshot
            self.hasProfile = hasProfile
            self.householdMigrationNeeded = householdMigrationNeeded
            self.snapshotsMigrationNeeded = snapshotsMigrationNeeded
            self.storedValueInvalid = storedValueInvalid
            self.household = household
            self.liveHousehold = liveHousehold
            self.householdSnapshots = householdSnapshots
            self.snapshotMetas = snapshotMetas
            self.metadata = metadata
            self.calculation = calculation
            self.result = result
            self.calculationSource = calculationSource
            self.householdResultSource = householdResultSource
            self.warnings = warnings
            self.records = records
        }

        enum CodingKeys: String, CodingKey {
            case year = "year"
            case liveYear = "liveYear"
            case isHistorical = "isHistorical"
            case hasSnapshot = "hasSnapshot"
            case hasProfile = "hasProfile"
            case householdMigrationNeeded = "householdMigrationNeeded"
            case snapshotsMigrationNeeded = "snapshotsMigrationNeeded"
            case storedValueInvalid = "storedValueInvalid"
            case household = "household"
            case liveHousehold = "liveHousehold"
            case householdSnapshots = "householdSnapshots"
            case snapshotMetas = "snapshotMetas"
            case metadata = "metadata"
            case calculation = "calculation"
            case result = "result"
            case calculationSource = "calculationSource"
            case householdResultSource = "householdResultSource"
            case warnings = "warnings"
            case records = "records"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum CalculationSource: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case frozen
            case computed
            case unknown(String)

            public static var allKnownCases: [CalculationSource] {
                [.frozen, .computed]
            }

            public static var allCases: [CalculationSource] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "frozen": self = .frozen
                case "computed": self = .computed
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .frozen: return "frozen"
                case .computed: return "computed"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum HouseholdResultSource: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case frozen
            case computed
            case unknown(String)

            public static var allKnownCases: [HouseholdResultSource] {
                [.frozen, .computed]
            }

            public static var allCases: [HouseholdResultSource] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "frozen": self = .frozen
                case "computed": self = .computed
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .frozen: return "frozen"
                case .computed: return "computed"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxPartnerTaxResult: Codable, Equatable, Sendable {
        public let partnerId: PartnerId
        public let activities: [OpenAPI.BelgianTaxActivityTaxResult]
        public let categories: [OpenAPI.BelgianTaxCategoryTaxResult]
        /// Gross income of the activities that carry a gross figure (not `net_professional_amount`).
        public let grossIncome: Decimal
        public let employeeSocialSecurity: Decimal
        public let professionalExpenses: Decimal
        public let unionDuesApplied: Decimal
        public let netProfessionalIncome: Decimal
        public let otherTaxableIncome: Decimal
        public let alimonyDeduction: Decimal
        /// Net professional + other income − alimony, before the marital quotient.
        public let taxableIncomeBeforeQuotient: Decimal
        /// Positive when the quotient adds income to this partner, negative when it removes some.
        public let quotientAdjustment: Decimal
        public let taxableIncome: Decimal
        public let bracketTax: OpenAPI.BelgianTaxBracketTax
        public let exemption: OpenAPI.BelgianTaxExemptionAllocation
        public let exemptionBenefit: Decimal
        public let pitAfterExemption: Decimal
        public let reductions: OpenAPI.BelgianTaxTaxReductionBreakdown
        public let ownHomeCreditRegime: OwnHomeCreditRegime
        public let ownHomeCredit: Decimal
        /// Reduction for pensions of this partner (WIB 92 arts 147-153, per spouse by art. 150).
        public let pensionReduction: Decimal
        /// Reductions charged on this partner's tax: min(pension reduction + reductions + own-home
        /// credit, tax).
        public let reductionsApplied: Decimal
        public let federalPITAfterReductions: Decimal
        public let communalSurcharge: Decimal
        public let totalPIT: Decimal
        public let specialSocialSecurityContribution: Decimal
        public let csssSubject: Bool
        public let dividendWhtReclaim: Decimal
        public let savingsInterestTax: Decimal
        public let marginalRate: Decimal

        public init(partnerId: PartnerId, activities: [OpenAPI.BelgianTaxActivityTaxResult], categories: [OpenAPI.BelgianTaxCategoryTaxResult], grossIncome: Decimal, employeeSocialSecurity: Decimal, professionalExpenses: Decimal, unionDuesApplied: Decimal, netProfessionalIncome: Decimal, otherTaxableIncome: Decimal, alimonyDeduction: Decimal, taxableIncomeBeforeQuotient: Decimal, quotientAdjustment: Decimal, taxableIncome: Decimal, bracketTax: OpenAPI.BelgianTaxBracketTax, exemption: OpenAPI.BelgianTaxExemptionAllocation, exemptionBenefit: Decimal, pitAfterExemption: Decimal, reductions: OpenAPI.BelgianTaxTaxReductionBreakdown, ownHomeCreditRegime: OwnHomeCreditRegime, ownHomeCredit: Decimal, pensionReduction: Decimal, reductionsApplied: Decimal, federalPITAfterReductions: Decimal, communalSurcharge: Decimal, totalPIT: Decimal, specialSocialSecurityContribution: Decimal, csssSubject: Bool, dividendWhtReclaim: Decimal, savingsInterestTax: Decimal, marginalRate: Decimal) {
            self.partnerId = partnerId
            self.activities = activities
            self.categories = categories
            self.grossIncome = grossIncome
            self.employeeSocialSecurity = employeeSocialSecurity
            self.professionalExpenses = professionalExpenses
            self.unionDuesApplied = unionDuesApplied
            self.netProfessionalIncome = netProfessionalIncome
            self.otherTaxableIncome = otherTaxableIncome
            self.alimonyDeduction = alimonyDeduction
            self.taxableIncomeBeforeQuotient = taxableIncomeBeforeQuotient
            self.quotientAdjustment = quotientAdjustment
            self.taxableIncome = taxableIncome
            self.bracketTax = bracketTax
            self.exemption = exemption
            self.exemptionBenefit = exemptionBenefit
            self.pitAfterExemption = pitAfterExemption
            self.reductions = reductions
            self.ownHomeCreditRegime = ownHomeCreditRegime
            self.ownHomeCredit = ownHomeCredit
            self.pensionReduction = pensionReduction
            self.reductionsApplied = reductionsApplied
            self.federalPITAfterReductions = federalPITAfterReductions
            self.communalSurcharge = communalSurcharge
            self.totalPIT = totalPIT
            self.specialSocialSecurityContribution = specialSocialSecurityContribution
            self.csssSubject = csssSubject
            self.dividendWhtReclaim = dividendWhtReclaim
            self.savingsInterestTax = savingsInterestTax
            self.marginalRate = marginalRate
        }

        enum CodingKeys: String, CodingKey {
            case partnerId = "partnerId"
            case activities = "activities"
            case categories = "categories"
            case grossIncome = "grossIncome"
            case employeeSocialSecurity = "employeeSocialSecurity"
            case professionalExpenses = "professionalExpenses"
            case unionDuesApplied = "unionDuesApplied"
            case netProfessionalIncome = "netProfessionalIncome"
            case otherTaxableIncome = "otherTaxableIncome"
            case alimonyDeduction = "alimonyDeduction"
            case taxableIncomeBeforeQuotient = "taxableIncomeBeforeQuotient"
            case quotientAdjustment = "quotientAdjustment"
            case taxableIncome = "taxableIncome"
            case bracketTax = "bracketTax"
            case exemption = "exemption"
            case exemptionBenefit = "exemptionBenefit"
            case pitAfterExemption = "pitAfterExemption"
            case reductions = "reductions"
            case ownHomeCreditRegime = "ownHomeCreditRegime"
            case ownHomeCredit = "ownHomeCredit"
            case pensionReduction = "pensionReduction"
            case reductionsApplied = "reductionsApplied"
            case federalPITAfterReductions = "federalPITAfterReductions"
            case communalSurcharge = "communalSurcharge"
            case totalPIT = "totalPIT"
            case specialSocialSecurityContribution = "specialSocialSecurityContribution"
            case csssSubject = "csssSubject"
            case dividendWhtReclaim = "dividendWhtReclaim"
            case savingsInterestTax = "savingsInterestTax"
            case marginalRate = "marginalRate"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PartnerId: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case a
            case b
            case unknown(String)

            public static var allKnownCases: [PartnerId] {
                [.a, .b]
            }

            public static var allCases: [PartnerId] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "A": self = .a
                case "B": self = .b
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .a: return "A"
                case .b: return "B"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum OwnHomeCreditRegime: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case none
            case flemishWoonbonus
            case walloonChequeHabitat
            case unknown(String)

            public static var allKnownCases: [OwnHomeCreditRegime] {
                [.none, .flemishWoonbonus, .walloonChequeHabitat]
            }

            public static var allCases: [OwnHomeCreditRegime] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "none": self = .none
                case "flemish_woonbonus": self = .flemishWoonbonus
                case "walloon_cheque_habitat": self = .walloonChequeHabitat
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .none: return "none"
                case .flemishWoonbonus: return "flemish_woonbonus"
                case .walloonChequeHabitat: return "walloon_cheque_habitat"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxSettingsWarning: Codable, Equatable, Sendable {
        public let key: String
        public let kind: Kind
        public let issues: [String]

        public init(key: String, kind: Kind, issues: [String]) {
            self.key = key
            self.kind = kind
            self.issues = issues
        }

        enum CodingKeys: String, CodingKey {
            case key = "key"
            case kind = "kind"
            case issues = "issues"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case invalidStored
            case invalidUpgrade
            case unknown(String)

            public static var allKnownCases: [Kind] {
                [.invalidStored, .invalidUpgrade]
            }

            public static var allCases: [Kind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "invalid_stored": self = .invalidStored
                case "invalid_upgrade": self = .invalidUpgrade
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .invalidStored: return "invalid_stored"
                case .invalidUpgrade: return "invalid_upgrade"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct BelgianTaxTaxReductionBreakdown: Codable, Equatable, Sendable {
        public let pension: Decimal
        public let lifeInsurance: Decimal
        public let groupInsurance: Decimal
        public let donations: Decimal
        public let childcare: Decimal
        public let domesticHelp: Decimal
        public let serviceVouchers: Decimal
        /// Sum of the reductions above, before the cap at the tax due (own-home credit excluded).
        public let total: Decimal

        public init(pension: Decimal, lifeInsurance: Decimal, groupInsurance: Decimal, donations: Decimal, childcare: Decimal, domesticHelp: Decimal, serviceVouchers: Decimal, total: Decimal) {
            self.pension = pension
            self.lifeInsurance = lifeInsurance
            self.groupInsurance = groupInsurance
            self.donations = donations
            self.childcare = childcare
            self.domesticHelp = domesticHelp
            self.serviceVouchers = serviceVouchers
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case pension = "pension"
            case lifeInsurance = "lifeInsurance"
            case groupInsurance = "groupInsurance"
            case donations = "donations"
            case childcare = "childcare"
            case domesticHelp = "domesticHelp"
            case serviceVouchers = "serviceVouchers"
            case total = "total"
        }
    }

    /// Selects transactions to act on. Explicit-id mode accepts only `ids`. Filter mode requires both
    /// `filter` and the `expected_count` shown when the user confirmed the action.
    /// Tells its branches apart by which of `ids`, `filter` is present.
    public enum BulkSelection: Codable, Equatable, Sendable {
        case ids(IdsVariant)
        case filter(FilterVariant)

        private enum ProbeKey: String, CodingKey {
            case ids = "ids"
            case filter = "filter"
        }

        public init(from decoder: any Decoder) throws {
            let probe = try decoder.container(keyedBy: ProbeKey.self)
            if probe.contains(.ids) {
                self = .ids(try IdsVariant(from: decoder))
                return
            }
            if probe.contains(.filter) {
                self = .filter(try FilterVariant(from: decoder))
                return
            }
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "No variant of BulkSelection matches (needs ids or filter)."))
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .ids(let value): try value.encode(to: encoder)
            case .filter(let value): try value.encode(to: encoder)
            }
        }

        public struct IdsVariant: Codable, Equatable, Sendable {
            public let ids: [Int]

            public init(ids: [Int]) {
                self.ids = ids
            }

            enum CodingKeys: String, CodingKey {
                case ids = "ids"
            }
        }

        public struct FilterVariant: Codable, Equatable, Sendable {
            public let filter: OpenAPI.BulkTransactionFilter
            /// Count shown when the user confirmed the action.
            public let expectedCount: Int

            public init(filter: OpenAPI.BulkTransactionFilter, expectedCount: Int) {
                self.filter = filter
                self.expectedCount = expectedCount
            }

            enum CodingKeys: String, CodingKey {
                case filter = "filter"
                case expectedCount = "expected_count"
            }
        }
    }

    public struct BulkSplitResult: Codable, Equatable, Sendable {
        public let requested: Int
        public let split: Int
        public let skippedAlreadySplit: Int
        public let skippedZeroAmount: Int
        public let skippedMissing: Int
        public let items: [OpenAPI.Split]

        public init(requested: Int, split: Int, skippedAlreadySplit: Int, skippedZeroAmount: Int, skippedMissing: Int, items: [OpenAPI.Split]) {
            self.requested = requested
            self.split = split
            self.skippedAlreadySplit = skippedAlreadySplit
            self.skippedZeroAmount = skippedZeroAmount
            self.skippedMissing = skippedMissing
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case requested = "requested"
            case split = "split"
            case skippedAlreadySplit = "skipped_already_split"
            case skippedZeroAmount = "skipped_zero_amount"
            case skippedMissing = "skipped_missing"
            case items = "items"
        }
    }

    public struct BulkTagRequest: Codable, Equatable, Sendable {
        public let transactionIds: [TransactionID]
        public let addSlugs: [String]?
        public let removeSlugs: [String]?

        public init(transactionIds: [TransactionID], addSlugs: [String]? = nil, removeSlugs: [String]? = nil) {
            self.transactionIds = transactionIds
            self.addSlugs = addSlugs
            self.removeSlugs = removeSlugs
        }

        enum CodingKeys: String, CodingKey {
            case transactionIds = "transaction_ids"
            case addSlugs = "add_slugs"
            case removeSlugs = "remove_slugs"
        }
    }

    public struct BulkTagResult: Codable, Equatable, Sendable {
        public let added: Int
        public let removed: Int
        public let transactionsAffected: Int

        public init(added: Int, removed: Int, transactionsAffected: Int) {
            self.added = added
            self.removed = removed
            self.transactionsAffected = transactionsAffected
        }

        enum CodingKeys: String, CodingKey {
            case added = "added"
            case removed = "removed"
            case transactionsAffected = "transactions_affected"
        }
    }

    /// Filter-mode selector. Every field is validated and an unknown key, a wrong type or a malformed
    /// value rejects the whole request with a 400 — these endpoints include a hard DELETE, and a filter
    /// field that was skipped rather than rejected made the action cover a WIDER set of rows than the
    /// caller named. Absent, `null` and empty (`""`, `[]`) still mean "no filter on this field". Each
    /// field also accepts its camelCase spelling, but not both spellings at once.
    public struct BulkTransactionFilter: Codable, Equatable, Sendable {
        public let transactionId: TransactionID?
        public let startDate: CalendarDay?
        public let endDate: CalendarDay?
        public let accountId: AccountID?
        /// Substring match on the account name
        public let bankAccount: String?
        /// Exact account names. Must be an array, not a comma string.
        public let bankAccounts: [String]?
        public let categoryId: CategoryID?
        /// Must be an array of integers, not a comma string.
        public let categoryIds: [Int]?
        /// Defaults to false. When true, selects the uncategorised queue the list endpoint's
        /// `uncategorised=true` returns: active rows whose effective category is empty. `active`,
        /// `category_id` and `category_ids` are then ignored.
        public let uncategorised: Bool?
        public let recipientId: RecipientID?
        public let recipientGroupId: RecipientGroupID?
        public let recipientName: String?
        public let search: String?
        /// Defaults to true (active rows only) when omitted.
        public let active: Bool?
        public let transactionType: TransactionType?
        public let amountMin: Decimal?
        public let amountMax: Decimal?
        /// Defaults to false, comparing amount_min/amount_max against |amount|; true compares against
        /// the signed amount.
        public let amountSigned: Bool?
        /// Tag slugs, as an array or a comma-separated string.
        public let tags: Tags?

        public init(transactionId: TransactionID? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, accountId: AccountID? = nil, bankAccount: String? = nil, bankAccounts: [String]? = nil, categoryId: CategoryID? = nil, categoryIds: [Int]? = nil, uncategorised: Bool? = nil, recipientId: RecipientID? = nil, recipientGroupId: RecipientGroupID? = nil, recipientName: String? = nil, search: String? = nil, active: Bool? = nil, transactionType: TransactionType? = nil, amountMin: Decimal? = nil, amountMax: Decimal? = nil, amountSigned: Bool? = nil, tags: Tags? = nil) {
            self.transactionId = transactionId
            self.startDate = startDate
            self.endDate = endDate
            self.accountId = accountId
            self.bankAccount = bankAccount
            self.bankAccounts = bankAccounts
            self.categoryId = categoryId
            self.categoryIds = categoryIds
            self.uncategorised = uncategorised
            self.recipientId = recipientId
            self.recipientGroupId = recipientGroupId
            self.recipientName = recipientName
            self.search = search
            self.active = active
            self.transactionType = transactionType
            self.amountMin = amountMin
            self.amountMax = amountMax
            self.amountSigned = amountSigned
            self.tags = tags
        }

        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case startDate = "start_date"
            case endDate = "end_date"
            case accountId = "account_id"
            case bankAccount = "bank_account"
            case bankAccounts = "bank_accounts"
            case categoryId = "category_id"
            case categoryIds = "category_ids"
            case uncategorised = "uncategorised"
            case recipientId = "recipient_id"
            case recipientGroupId = "recipient_group_id"
            case recipientName = "recipient_name"
            case search = "search"
            case active = "active"
            case transactionType = "transaction_type"
            case amountMin = "amount_min"
            case amountMax = "amount_max"
            case amountSigned = "amount_signed"
            case tags = "tags"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum TransactionType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case income
            case expense
            case unknown(String)

            public static var allKnownCases: [TransactionType] {
                [.income, .expense]
            }

            public static var allCases: [TransactionType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "income": self = .income
                case "expense": self = .expense
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .income: return "income"
                case .expense: return "expense"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// Tag slugs, as an array or a comma-separated string.
        /// One of array, string; decoded by its JSON type.
        public enum Tags: Codable, Equatable, Sendable {
            case string(String)
            case array([String])

            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let value = try? container.decode(String.self) {
                    self = .string(value)
                    return
                }
                if let value = try? container.decode([String].self) {
                    self = .array(value)
                    return
                }
                throw DecodingError.typeMismatch(
                    Tags.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected array or string."))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .string(let value): try container.encode(value)
                case .array(let value): try container.encode(value)
                }
            }
        }
    }

    public struct CashForecastInsight: Codable, Equatable, Sendable {
        public let month: String
        public let currency: CurrencyCode
        /// Zero-based expected income minus outflows at month end; not an account balance.
        public let monthEndNetCashflow: Decimal
        public let monthEndNetCashflowLow: Decimal?
        public let monthEndNetCashflowHigh: Decimal?
        public let movedSignificantly: Bool
        public let prominence: Prominence
        public let methodId: String

        public init(month: String, currency: CurrencyCode, monthEndNetCashflow: Decimal, monthEndNetCashflowLow: Decimal? = nil, monthEndNetCashflowHigh: Decimal? = nil, movedSignificantly: Bool, prominence: Prominence, methodId: String) {
            self.month = month
            self.currency = currency
            self.monthEndNetCashflow = monthEndNetCashflow
            self.monthEndNetCashflowLow = monthEndNetCashflowLow
            self.monthEndNetCashflowHigh = monthEndNetCashflowHigh
            self.movedSignificantly = movedSignificantly
            self.prominence = prominence
            self.methodId = methodId
        }

        enum CodingKeys: String, CodingKey {
            case month = "month"
            case currency = "currency"
            case monthEndNetCashflow = "monthEndNetCashflow"
            case monthEndNetCashflowLow = "monthEndNetCashflowLow"
            case monthEndNetCashflowHigh = "monthEndNetCashflowHigh"
            case movedSignificantly = "movedSignificantly"
            case prominence = "prominence"
            case methodId = "methodId"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Prominence: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case alert
            case standing
            case unknown(String)

            public static var allKnownCases: [Prominence] {
                [.alert, .standing]
            }

            public static var allCases: [Prominence] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "alert": self = .alert
                case "standing": self = .standing
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .alert: return "alert"
                case .standing: return "standing"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct Category: Codable, Equatable, Sendable {
        public let id: CategoryID
        public let general: String
        public let detail: String
        public let description: String?
        public let isActive: Bool
        public let createdAt: Instant?
        public let updatedAt: Instant?
        public let links: [OpenAPI.Link]

        public init(id: CategoryID, general: String, detail: String, description: String? = nil, isActive: Bool, createdAt: Instant? = nil, updatedAt: Instant? = nil, links: [OpenAPI.Link]) {
            self.id = id
            self.general = general
            self.detail = detail
            self.description = description
            self.isActive = isActive
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case general = "general"
            case detail = "detail"
            case description = "description"
            case isActive = "is_active"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case links = "links"
        }
    }

    public struct CategoryCreate: Codable, Equatable, Sendable {
        public let general: String
        public let detail: String
        public let description: String?

        public init(general: String, detail: String, description: String? = nil) {
            self.general = general
            self.detail = detail
            self.description = description
        }

        enum CodingKeys: String, CodingKey {
            case general = "general"
            case detail = "detail"
            case description = "description"
        }
    }

    public struct CategoryList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int?
        public let offset: Int?
        public let items: [OpenAPI.Category]
        public let links: [OpenAPI.Link]

        public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.Category], links: [OpenAPI.Link]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
        }
    }

    public struct CategoryNode: Codable, Equatable, Sendable {
        public let id: CategoryID
        public let name: String
        public let parentId: CategoryID?
        public let pathIds: [CategoryID]
        public let path: [String]
        /// Display projection only. Use path or pathIds for hierarchy logic.
        public let categoryName: String
        public let depth: Int
        public let description: String?
        public let isActive: Bool
        public let hierarchyOnly: Bool
        public let legacyCompatible: Bool

        public init(id: CategoryID, name: String, parentId: CategoryID? = nil, pathIds: [CategoryID], path: [String], categoryName: String, depth: Int, description: String? = nil, isActive: Bool, hierarchyOnly: Bool, legacyCompatible: Bool) {
            self.id = id
            self.name = name
            self.parentId = parentId
            self.pathIds = pathIds
            self.path = path
            self.categoryName = categoryName
            self.depth = depth
            self.description = description
            self.isActive = isActive
            self.hierarchyOnly = hierarchyOnly
            self.legacyCompatible = legacyCompatible
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case parentId = "parentId"
            case pathIds = "pathIds"
            case path = "path"
            case categoryName = "category_name"
            case depth = "depth"
            case description = "description"
            case isActive = "is_active"
            case hierarchyOnly = "hierarchyOnly"
            case legacyCompatible = "legacyCompatible"
        }
    }

    public struct CategoryNodeCreate: Codable, Equatable, Sendable {
        public let name: String
        public let parentId: CategoryID?
        public let description: String?

        public init(name: String, parentId: CategoryID? = nil, description: String? = nil) {
            self.name = name
            self.parentId = parentId
            self.description = description
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case parentId = "parentId"
            case description = "description"
        }
    }

    public struct CategoryNodeEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.CategoryNode?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.CategoryNode? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct CategoryNodeUpdate: Codable, Equatable, Sendable {
        public let name: String?
        public let parentId: Nullable<CategoryID>
        public let description: Nullable<String>
        public let isActive: Bool?

        public init(name: String? = nil, parentId: Nullable<CategoryID> = .absent, description: Nullable<String> = .absent, isActive: Bool? = nil) {
            self.name = name
            self.parentId = parentId
            self.description = description
            self.isActive = isActive
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case parentId = "parentId"
            case description = "description"
            case isActive = "is_active"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decodeIfPresent(String.self, forKey: .name)
            self.parentId = try container.decodeNullable(CategoryID.self, forKey: .parentId)
            self.description = try container.decodeNullable(String.self, forKey: .description)
            self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeNullable(parentId, forKey: .parentId)
            try container.encodeNullable(description, forKey: .description)
            try container.encodeIfPresent(isActive, forKey: .isActive)
        }
    }

    public struct CategoryPivotData: Codable, Equatable, Sendable {
        /// Additive (ADR-216). Transactions left out of every cell because no stored rate converts
        /// their currency.
        public let unconvertedCount: Int
        public let unconvertedCurrencies: [CurrencyCode]
        public let categoryPivot: [String: [CategoryPivotValueItem]]

        public init(unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode], categoryPivot: [String: [CategoryPivotValueItem]]) {
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
            self.categoryPivot = categoryPivot
        }

        enum CodingKeys: String, CodingKey {
            case unconvertedCount = "unconverted_count"
            case unconvertedCurrencies = "unconverted_currencies"
            case categoryPivot = "categoryPivot"
        }

        public struct CategoryPivotValueItem: Codable, Equatable, Sendable {
            public let categoryId: CategoryID?
            public let categoryName: String
            public let categoryPathIds: [CategoryID]
            public let categoryPathSegments: [String]
            public let total: Decimal
            public let income: Decimal
            public let expense: Decimal
            public let transactionCount: Int
            /// Additive (ADR-201). Part of `income` booked on accounts whose owner is `partner` or `joint`;
            /// present only when one of them is non-zero. The rest of `income` is on `me` accounts or on
            /// transactions without an account.
            public let incomeByOwner: IncomeByOwner?

            public init(categoryId: CategoryID? = nil, categoryName: String, categoryPathIds: [CategoryID], categoryPathSegments: [String], total: Decimal, income: Decimal, expense: Decimal, transactionCount: Int, incomeByOwner: IncomeByOwner? = nil) {
                self.categoryId = categoryId
                self.categoryName = categoryName
                self.categoryPathIds = categoryPathIds
                self.categoryPathSegments = categoryPathSegments
                self.total = total
                self.income = income
                self.expense = expense
                self.transactionCount = transactionCount
                self.incomeByOwner = incomeByOwner
            }

            enum CodingKeys: String, CodingKey {
                case categoryId = "categoryId"
                case categoryName = "categoryName"
                case categoryPathIds = "categoryPathIds"
                case categoryPathSegments = "categoryPathSegments"
                case total = "total"
                case income = "income"
                case expense = "expense"
                case transactionCount = "transactionCount"
                case incomeByOwner = "incomeByOwner"
            }

            public struct IncomeByOwner: Codable, Equatable, Sendable {
                public let partner: Decimal?
                public let joint: Decimal?

                public init(partner: Decimal? = nil, joint: Decimal? = nil) {
                    self.partner = partner
                    self.joint = joint
                }

                enum CodingKeys: String, CodingKey {
                    case partner = "partner"
                    case joint = "joint"
                }
            }
        }
    }

    public struct CategoryTreeEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: Data?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: Data? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let items: [OpenAPI.CategoryNode]
            public let total: Int

            public init(items: [OpenAPI.CategoryNode], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }
        }
    }

    /// Generic custom numeric grammar, independent of the CSV delimiter. Auto rejects values with
    /// conflicting valid decimal/grouping interpretations. Choose decimal_dot or decimal_comma to
    /// disambiguate. Ambiguity rejects the complete import with a row/column diagnostic before staging.
    /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
    public enum CsvNumberFormat: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
        case auto
        case decimalDot
        case decimalComma
        case unknown(String)

        public static var allKnownCases: [CsvNumberFormat] {
            [.auto, .decimalDot, .decimalComma]
        }

        public static var allCases: [CsvNumberFormat] { allKnownCases }

        public init(rawValue: String) {
            switch rawValue {
            case "auto": self = .auto
            case "decimal_dot": self = .decimalDot
            case "decimal_comma": self = .decimalComma
            default: self = .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .auto: return "auto"
            case .decimalDot: return "decimal_dot"
            case .decimalComma: return "decimal_comma"
            case .unknown(let value): return value
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public struct CustomParserConfig: Codable, Equatable, Sendable {
        public let id: CustomParserConfigID
        public let name: String
        public let config: OpenAPI.TransactionParserConfig
        public let createdAt: Instant?
        public let updatedAt: Instant?

        public init(id: CustomParserConfigID, name: String, config: OpenAPI.TransactionParserConfig, createdAt: Instant? = nil, updatedAt: Instant? = nil) {
            self.id = id
            self.name = name
            self.config = config
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case config = "config"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }
    }

    public struct DbEditorColumn: Codable, Equatable, Sendable {
        public let name: String
        /// information_schema data_type
        public let dataType: String
        /// information_schema udt_name
        public let udtName: String
        public let nullable: Bool
        public let hasDefault: Bool
        public let generated: Bool
        /// False for generated and identity-always columns
        public let writable: Bool

        public init(name: String, dataType: String, udtName: String, nullable: Bool, hasDefault: Bool, generated: Bool, writable: Bool) {
            self.name = name
            self.dataType = dataType
            self.udtName = udtName
            self.nullable = nullable
            self.hasDefault = hasDefault
            self.generated = generated
            self.writable = writable
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case dataType = "dataType"
            case udtName = "udtName"
            case nullable = "nullable"
            case hasDefault = "hasDefault"
            case generated = "generated"
            case writable = "writable"
        }
    }

    /// A dry run returns `count` and `statements`; a commit returns `applied`, `results` and
    /// `refreshScheduled`.
    public struct DbEditorMutationResult: Codable, Equatable, Sendable {
        public let dryRun: Bool
        /// Dry run only
        public let count: Int?
        /// Dry run only
        public let statements: [OpenAPI.DbEditorStatement]?
        /// Commit only
        public let applied: Int?
        /// Commit only
        public let results: [ResultsItem]?
        /// Commit only; true when the dashboard materialized views refresh
        public let refreshScheduled: Bool?

        public init(dryRun: Bool, count: Int? = nil, statements: [OpenAPI.DbEditorStatement]? = nil, applied: Int? = nil, results: [ResultsItem]? = nil, refreshScheduled: Bool? = nil) {
            self.dryRun = dryRun
            self.count = count
            self.statements = statements
            self.applied = applied
            self.results = results
            self.refreshScheduled = refreshScheduled
        }

        enum CodingKeys: String, CodingKey {
            case dryRun = "dryRun"
            case count = "count"
            case statements = "statements"
            case applied = "applied"
            case results = "results"
            case refreshScheduled = "refreshScheduled"
        }

        public struct ResultsItem: Codable, Equatable, Sendable {
            public let op: String
            /// The written row; absent for a delete
            public let after: [String: JSONValue]?

            public init(op: String, after: [String: JSONValue]? = nil) {
                self.op = op
                self.after = after
            }

            enum CodingKeys: String, CodingKey {
                case op = "op"
                case after = "after"
            }
        }
    }

    public struct DbEditorRows: Codable, Equatable, Sendable {
        public let table: String
        public let columns: [OpenAPI.DbEditorColumn]
        public let primaryKey: [String]
        /// The page's rows by column name; each row also carries its `__xmin` row version as text.
        public let rows: [[String: JSONValue]]
        /// Exact total only when the first page is shorter than the requested limit.
        public let total: Int?
        public let limit: Int
        public let hasMore: Bool
        /// Opaque cursor of the next page, null on the last page
        public let nextCursor: String?

        public init(table: String, columns: [OpenAPI.DbEditorColumn], primaryKey: [String], rows: [[String: JSONValue]], total: Int? = nil, limit: Int, hasMore: Bool, nextCursor: String? = nil) {
            self.table = table
            self.columns = columns
            self.primaryKey = primaryKey
            self.rows = rows
            self.total = total
            self.limit = limit
            self.hasMore = hasMore
            self.nextCursor = nextCursor
        }

        enum CodingKeys: String, CodingKey {
            case table = "table"
            case columns = "columns"
            case primaryKey = "primaryKey"
            case rows = "rows"
            case total = "total"
            case limit = "limit"
            case hasMore = "hasMore"
            case nextCursor = "nextCursor"
        }
    }

    public struct DbEditorStatement: Codable, Equatable, Sendable {
        public let op: String
        /// The SQL statement with its parameters rendered as literals
        public let preview: String

        public init(op: String, preview: String) {
            self.op = op
            self.preview = preview
        }

        enum CodingKeys: String, CodingKey {
            case op = "op"
            case preview = "preview"
        }
    }

    public struct DbEditorTableSchema: Codable, Equatable, Sendable {
        public let table: String
        public let columns: [OpenAPI.DbEditorColumn]
        public let primaryKey: [String]

        public init(table: String, columns: [OpenAPI.DbEditorColumn], primaryKey: [String]) {
            self.table = table
            self.columns = columns
            self.primaryKey = primaryKey
        }

        enum CodingKeys: String, CodingKey {
            case table = "table"
            case columns = "columns"
            case primaryKey = "primaryKey"
        }
    }

    public struct DbStats: Codable, Equatable, Sendable {
        public let tables: [OpenAPI.DbTableStat]
        /// pg_size_pretty of the database size
        public let dbSize: String?

        public init(tables: [OpenAPI.DbTableStat], dbSize: String? = nil) {
            self.tables = tables
            self.dbSize = dbSize
        }

        enum CodingKeys: String, CodingKey {
            case tables = "tables"
            case dbSize = "db_size"
        }
    }

    public struct DbTableStat: Codable, Equatable, Sendable {
        public let tableName: String
        /// Exact row count (count(*)), as decimal text
        public let liveRows: String
        /// When this backend last ran VACUUM (ISO 8601)
        public let lastVacuum: String?
        /// When this backend last ran ANALYZE on the table (ISO 8601)
        public let lastAnalyze: String?
        /// Human-readable size of the table and its indexes
        public let size: String
        /// BIGINT byte count, as decimal text
        public let sizeBytes: String

        public init(tableName: String, liveRows: String, lastVacuum: String? = nil, lastAnalyze: String? = nil, size: String, sizeBytes: String) {
            self.tableName = tableName
            self.liveRows = liveRows
            self.lastVacuum = lastVacuum
            self.lastAnalyze = lastAnalyze
            self.size = size
            self.sizeBytes = sizeBytes
        }

        enum CodingKeys: String, CodingKey {
            case tableName = "table_name"
            case liveRows = "live_rows"
            case lastVacuum = "last_vacuum"
            case lastAnalyze = "last_analyze"
            case size = "size"
            case sizeBytes = "size_bytes"
        }
    }

    public struct DbVacuumResult: Codable, Equatable, Sendable {
        /// The vacuumed table, or `all` for every table
        public let vacuumed: String

        public init(vacuumed: String) {
            self.vacuumed = vacuumed
        }

        enum CodingKeys: String, CodingKey {
            case vacuumed = "vacuumed"
        }
    }

    public struct EndpointEntry: Codable, Equatable, Sendable {
        public let method: String
        public let path: String

        public init(method: String, path: String) {
            self.method = method
            self.path = path
        }

        enum CodingKeys: String, CodingKey {
            case method = "method"
            case path = "path"
        }
    }

    public struct EndpointList: Codable, Equatable, Sendable {
        public let items: [OpenAPI.EndpointEntry]
        public let total: Int

        public init(items: [OpenAPI.EndpointEntry], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct Envelope: Codable, Equatable, Sendable {
        public let ok: Bool
        /// Present on success
        public let data: JSONValue?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: JSONValue? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ErrorPayload: Codable, Equatable, Sendable {
        public let message: String
        public let code: String?
        public let status: Int?

        public init(message: String, code: String? = nil, status: Int? = nil) {
            self.message = message
            self.code = code
            self.status = status
        }

        enum CodingKeys: String, CodingKey {
            case message = "message"
            case code = "code"
            case status = "status"
        }
    }

    public struct ExchangeRate: Codable, Equatable, Sendable {
        /// ISO 4217 currency code
        public let currency: CurrencyCode
        /// The value of one unit in EUR
        public let rateToEur: Decimal
        public let rateDate: CalendarDay
        public let fetchedAt: Instant

        public init(currency: CurrencyCode, rateToEur: Decimal, rateDate: CalendarDay, fetchedAt: Instant) {
            self.currency = currency
            self.rateToEur = rateToEur
            self.rateDate = rateDate
            self.fetchedAt = fetchedAt
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case rateToEur = "rate_to_eur"
            case rateDate = "rate_date"
            case fetchedAt = "fetched_at"
        }
    }

    public struct ExchangeRates: Codable, Equatable, Sendable {
        public let totalRates: Int
        public let rates: [OpenAPI.ExchangeRate]
        /// `database` when rates are stored. `fallback` when none are stored yet; amounts in other
        /// currencies are then unavailable (flagged), never converted at built-in constants.
        public let source: Source
        /// The stored rate date is before today
        public let isStale: Bool
        public let lastFetchedAt: Instant?

        public init(totalRates: Int, rates: [OpenAPI.ExchangeRate], source: Source, isStale: Bool, lastFetchedAt: Instant? = nil) {
            self.totalRates = totalRates
            self.rates = rates
            self.source = source
            self.isStale = isStale
            self.lastFetchedAt = lastFetchedAt
        }

        enum CodingKeys: String, CodingKey {
            case totalRates = "total_rates"
            case rates = "rates"
            case source = "source"
            case isStale = "is_stale"
            case lastFetchedAt = "last_fetched_at"
        }

        /// `database` when rates are stored. `fallback` when none are stored yet; amounts in other
        /// currencies are then unavailable (flagged), never converted at built-in constants.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Source: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case database
            case fallback
            case unknown(String)

            public static var allKnownCases: [Source] {
                [.database, .fallback]
            }

            public static var allCases: [Source] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "database": self = .database
                case "fallback": self = .fallback
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .database: return "database"
                case .fallback: return "fallback"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct FundHoldingRow: Codable, Equatable, Sendable {
        public let provenance: Provenance
        public let name: String
        public let identifiers: [OpenAPI.PortfolioSecurityIdentifier]
        public let instrumentType: InstrumentType
        public let exposureKind: ExposureKind
        public let exposureStatus: ExposureStatus
        public let unsupportedReason: String?
        public let weightPercent: String
        public let currency: CurrencyCode?
        public let countryCode: String?

        public init(provenance: Provenance, name: String, identifiers: [OpenAPI.PortfolioSecurityIdentifier], instrumentType: InstrumentType, exposureKind: ExposureKind, exposureStatus: ExposureStatus, unsupportedReason: String? = nil, weightPercent: String, currency: CurrencyCode? = nil, countryCode: String? = nil) {
            self.provenance = provenance
            self.name = name
            self.identifiers = identifiers
            self.instrumentType = instrumentType
            self.exposureKind = exposureKind
            self.exposureStatus = exposureStatus
            self.unsupportedReason = unsupportedReason
            self.weightPercent = weightPercent
            self.currency = currency
            self.countryCode = countryCode
        }

        enum CodingKeys: String, CodingKey {
            case provenance = "provenance"
            case name = "name"
            case identifiers = "identifiers"
            case instrumentType = "instrumentType"
            case exposureKind = "exposureKind"
            case exposureStatus = "exposureStatus"
            case unsupportedReason = "unsupportedReason"
            case weightPercent = "weightPercent"
            case currency = "currency"
            case countryCode = "countryCode"
        }

        public struct Provenance: Codable, Equatable, Sendable {
            public let rowNumber: Int
            public let sheetName: String?

            public init(rowNumber: Int, sheetName: String? = nil) {
                self.rowNumber = rowNumber
                self.sheetName = sheetName
            }

            enum CodingKeys: String, CodingKey {
                case rowNumber = "rowNumber"
                case sheetName = "sheetName"
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum InstrumentType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case equity
            case bond
            case cash
            case fund
            case derivative
            case other
            case unknown(String)

            public static var allKnownCases: [InstrumentType] {
                [.equity, .bond, .cash, .fund, .derivative, .other]
            }

            public static var allCases: [InstrumentType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "equity": self = .equity
                case "bond": self = .bond
                case "cash": self = .cash
                case "fund": self = .fund
                case "derivative": self = .derivative
                case "other": self = .other
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .equity: return "equity"
                case .bond: return "bond"
                case .cash: return "cash"
                case .fund: return "fund"
                case .derivative: return "derivative"
                case .other: return "other"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ExposureKind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case direct
            case cash
            case nestedFund
            case derivative
            case synthetic
            case unknownValue
            case unknown(String)

            public static var allKnownCases: [ExposureKind] {
                [.direct, .cash, .nestedFund, .derivative, .synthetic, .unknownValue]
            }

            public static var allCases: [ExposureKind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "direct": self = .direct
                case "cash": self = .cash
                case "nested-fund": self = .nestedFund
                case "derivative": self = .derivative
                case "synthetic": self = .synthetic
                case "unknown": self = .unknownValue
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .direct: return "direct"
                case .cash: return "cash"
                case .nestedFund: return "nested-fund"
                case .derivative: return "derivative"
                case .synthetic: return "synthetic"
                case .unknownValue: return "unknown"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ExposureStatus: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case supported
            case unsupported
            case unknown(String)

            public static var allKnownCases: [ExposureStatus] {
                [.supported, .unsupported]
            }

            public static var allCases: [ExposureStatus] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "supported": self = .supported
                case "unsupported": self = .unsupported
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .supported: return "supported"
                case .unsupported: return "unsupported"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct FundHoldingsDocument: Codable, Equatable, Sendable {
        public let contractVersion: Int
        public let fund: OpenAPI.FundHoldingsIdentity
        public let shareClass: OpenAPI.FundHoldingsShareClass
        public let source: Source
        public let holdings: [OpenAPI.FundHoldingRow]
        public let coverage: Coverage
        public let staleness: Staleness

        public init(contractVersion: Int, fund: OpenAPI.FundHoldingsIdentity, shareClass: OpenAPI.FundHoldingsShareClass, source: Source, holdings: [OpenAPI.FundHoldingRow], coverage: Coverage, staleness: Staleness) {
            self.contractVersion = contractVersion
            self.fund = fund
            self.shareClass = shareClass
            self.source = source
            self.holdings = holdings
            self.coverage = coverage
            self.staleness = staleness
        }

        enum CodingKeys: String, CodingKey {
            case contractVersion = "contractVersion"
            case fund = "fund"
            case shareClass = "shareClass"
            case source = "source"
            case holdings = "holdings"
            case coverage = "coverage"
            case staleness = "staleness"
        }

        public struct Source: Codable, Equatable, Sendable {
            public let kind: Kind
            public let providerName: String?
            public let fileName: String
            public let sourceUrl: String?
            public let asOfDate: CalendarDay
            public let retrievedAt: Instant
            public let license: License

            public init(kind: Kind, providerName: String? = nil, fileName: String, sourceUrl: String? = nil, asOfDate: CalendarDay, retrievedAt: Instant, license: License) {
                self.kind = kind
                self.providerName = providerName
                self.fileName = fileName
                self.sourceUrl = sourceUrl
                self.asOfDate = asOfDate
                self.retrievedAt = retrievedAt
                self.license = license
            }

            enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case providerName = "providerName"
                case fileName = "fileName"
                case sourceUrl = "sourceUrl"
                case asOfDate = "asOfDate"
                case retrievedAt = "retrievedAt"
                case license = "license"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case userSuppliedFile
                case unknown(String)

                public static var allKnownCases: [Kind] {
                    [.userSuppliedFile]
                }

                public static var allCases: [Kind] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "user-supplied-file": self = .userSuppliedFile
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .userSuppliedFile: return "user-supplied-file"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }

            public struct License: Codable, Equatable, Sendable {
                public let status: Status
                public let redistribution: Redistribution
                public let termsUrl: String?
                public let note: String?

                public init(status: Status, redistribution: Redistribution, termsUrl: String? = nil, note: String? = nil) {
                    self.status = status
                    self.redistribution = redistribution
                    self.termsUrl = termsUrl
                    self.note = note
                }

                enum CodingKeys: String, CodingKey {
                    case status = "status"
                    case redistribution = "redistribution"
                    case termsUrl = "termsUrl"
                    case note = "note"
                }

                /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
                public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                    case userProvided
                    case permissionConfirmed
                    case unknownValue
                    case restricted
                    case unknown(String)

                    public static var allKnownCases: [Status] {
                        [.userProvided, .permissionConfirmed, .unknownValue, .restricted]
                    }

                    public static var allCases: [Status] { allKnownCases }

                    public init(rawValue: String) {
                        switch rawValue {
                        case "user-provided": self = .userProvided
                        case "permission-confirmed": self = .permissionConfirmed
                        case "unknown": self = .unknownValue
                        case "restricted": self = .restricted
                        default: self = .unknown(rawValue)
                        }
                    }

                    public var rawValue: String {
                        switch self {
                        case .userProvided: return "user-provided"
                        case .permissionConfirmed: return "permission-confirmed"
                        case .unknownValue: return "unknown"
                        case .restricted: return "restricted"
                        case .unknown(let value): return value
                        }
                    }

                    public init(from decoder: any Decoder) throws {
                        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                    }

                    public func encode(to encoder: any Encoder) throws {
                        var container = encoder.singleValueContainer()
                        try container.encode(rawValue)
                    }
                }

                /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
                public enum Redistribution: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                    case allowed
                    case forbidden
                    case unknownValue
                    case unknown(String)

                    public static var allKnownCases: [Redistribution] {
                        [.allowed, .forbidden, .unknownValue]
                    }

                    public static var allCases: [Redistribution] { allKnownCases }

                    public init(rawValue: String) {
                        switch rawValue {
                        case "allowed": self = .allowed
                        case "forbidden": self = .forbidden
                        case "unknown": self = .unknownValue
                        default: self = .unknown(rawValue)
                        }
                    }

                    public var rawValue: String {
                        switch self {
                        case .allowed: return "allowed"
                        case .forbidden: return "forbidden"
                        case .unknownValue: return "unknown"
                        case .unknown(let value): return value
                        }
                    }

                    public init(from decoder: any Decoder) throws {
                        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                    }

                    public func encode(to encoder: any Encoder) throws {
                        var container = encoder.singleValueContainer()
                        try container.encode(rawValue)
                    }
                }
            }
        }

        public struct Coverage: Codable, Equatable, Sendable {
            public let status: Status
            public let reportedWeightPercent: String
            public let supportedWeightPercent: String
            public let unsupportedWeightPercent: String
            public let missingWeightPercent: String

            public init(status: Status, reportedWeightPercent: String, supportedWeightPercent: String, unsupportedWeightPercent: String, missingWeightPercent: String) {
                self.status = status
                self.reportedWeightPercent = reportedWeightPercent
                self.supportedWeightPercent = supportedWeightPercent
                self.unsupportedWeightPercent = unsupportedWeightPercent
                self.missingWeightPercent = missingWeightPercent
            }

            enum CodingKeys: String, CodingKey {
                case status = "status"
                case reportedWeightPercent = "reportedWeightPercent"
                case supportedWeightPercent = "supportedWeightPercent"
                case unsupportedWeightPercent = "unsupportedWeightPercent"
                case missingWeightPercent = "missingWeightPercent"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case complete
                case partial
                case unknown(String)

                public static var allKnownCases: [Status] {
                    [.complete, .partial]
                }

                public static var allCases: [Status] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "complete": self = .complete
                    case "partial": self = .partial
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .complete: return "complete"
                    case .partial: return "partial"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct Staleness: Codable, Equatable, Sendable {
            public let evaluatedAt: CalendarDay
            public let maximumAgeDays: Int
            public let ageDays: Int
            public let status: Status

            public init(evaluatedAt: CalendarDay, maximumAgeDays: Int, ageDays: Int, status: Status) {
                self.evaluatedAt = evaluatedAt
                self.maximumAgeDays = maximumAgeDays
                self.ageDays = ageDays
                self.status = status
            }

            enum CodingKeys: String, CodingKey {
                case evaluatedAt = "evaluatedAt"
                case maximumAgeDays = "maximumAgeDays"
                case ageDays = "ageDays"
                case status = "status"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case current
                case stale
                case unknown(String)

                public static var allKnownCases: [Status] {
                    [.current, .stale]
                }

                public static var allCases: [Status] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "current": self = .current
                    case "stale": self = .stale
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .current: return "current"
                    case .stale: return "stale"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct FundHoldingsIdentity: Codable, Equatable, Sendable {
        public let name: String
        public let identifiers: [OpenAPI.PortfolioSecurityIdentifier]
        public let currency: CurrencyCode?

        public init(name: String, identifiers: [OpenAPI.PortfolioSecurityIdentifier], currency: CurrencyCode? = nil) {
            self.name = name
            self.identifiers = identifiers
            self.currency = currency
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case identifiers = "identifiers"
            case currency = "currency"
        }
    }

    public struct FundHoldingsShareClass: Codable, Equatable, Sendable {
        public let name: String
        public let identifiers: [OpenAPI.PortfolioSecurityIdentifier]
        public let currency: CurrencyCode

        public init(name: String, identifiers: [OpenAPI.PortfolioSecurityIdentifier], currency: CurrencyCode) {
            self.name = name
            self.identifiers = identifiers
            self.currency = currency
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case identifiers = "identifiers"
            case currency = "currency"
        }
    }

    public struct ImportBatch: Codable, Equatable, Sendable {
        /// BIGINT id serialized as a decimal string.
        public let id: ImportBatchID
        public let adapterName: String
        public let sourceFilename: String?
        /// BIGINT id serialized as a decimal string.
        public let sourceSizeBytes: String?
        /// Present on batch-detail responses; omitted from batch-list rows.
        public let customConfig: JSONValue?
        public let status: Status
        public let rowsTotal: Int
        public let rowsImported: Int
        public let rowsDuplicate: Int
        public let rowsError: Int
        public let errorSummary: String?
        public let startedAt: Instant
        public let completedAt: Instant?
        public let transactionsRemaining: Int

        public init(id: ImportBatchID, adapterName: String, sourceFilename: String? = nil, sourceSizeBytes: String? = nil, customConfig: JSONValue? = nil, status: Status, rowsTotal: Int, rowsImported: Int, rowsDuplicate: Int, rowsError: Int, errorSummary: String? = nil, startedAt: Instant, completedAt: Instant? = nil, transactionsRemaining: Int) {
            self.id = id
            self.adapterName = adapterName
            self.sourceFilename = sourceFilename
            self.sourceSizeBytes = sourceSizeBytes
            self.customConfig = customConfig
            self.status = status
            self.rowsTotal = rowsTotal
            self.rowsImported = rowsImported
            self.rowsDuplicate = rowsDuplicate
            self.rowsError = rowsError
            self.errorSummary = errorSummary
            self.startedAt = startedAt
            self.completedAt = completedAt
            self.transactionsRemaining = transactionsRemaining
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case adapterName = "adapter_name"
            case sourceFilename = "source_filename"
            case sourceSizeBytes = "source_size_bytes"
            case customConfig = "custom_config"
            case status = "status"
            case rowsTotal = "rows_total"
            case rowsImported = "rows_imported"
            case rowsDuplicate = "rows_duplicate"
            case rowsError = "rows_error"
            case errorSummary = "error_summary"
            case startedAt = "started_at"
            case completedAt = "completed_at"
            case transactionsRemaining = "transactions_remaining"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case pending
            case staging
            case validating
            case matching
            case awaitingReview
            case committing
            case complete
            case failed
            case aborted
            case unknown(String)

            public static var allKnownCases: [Status] {
                [.pending, .staging, .validating, .matching, .awaitingReview, .committing, .complete, .failed, .aborted]
            }

            public static var allCases: [Status] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "pending": self = .pending
                case "staging": self = .staging
                case "validating": self = .validating
                case "matching": self = .matching
                case "awaiting_review": self = .awaitingReview
                case "committing": self = .committing
                case "complete": self = .complete
                case "failed": self = .failed
                case "aborted": self = .aborted
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .pending: return "pending"
                case .staging: return "staging"
                case .validating: return "validating"
                case .matching: return "matching"
                case .awaitingReview: return "awaiting_review"
                case .committing: return "committing"
                case .complete: return "complete"
                case .failed: return "failed"
                case .aborted: return "aborted"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct InfoMessage: Codable, Equatable, Sendable {
        public let message: String

        public init(message: String) {
            self.message = message
        }

        enum CodingKeys: String, CodingKey {
            case message = "message"
        }
    }

    /// Tells its branches apart by `kind`. An unlisted value decodes to `.unknown` and encodes back unchanged.
    public enum InsightDismissalRequest: Codable, Equatable, Sendable {
        case subscriptionNewOrSubscriptionPriceChange(SubscriptionNewOrSubscriptionPriceChangeVariant)
        case categoryOutlier(CategoryOutlierVariant)
        case unknown(JSONValue)

        private enum TagKey: String, CodingKey {
            case tag = "kind"
        }

        public init(from decoder: any Decoder) throws {
            let probe = try decoder.container(keyedBy: TagKey.self)
            switch try probe.decode(String.self, forKey: .tag) {
            case "subscription_new", "subscription_price_change": self = .subscriptionNewOrSubscriptionPriceChange(try SubscriptionNewOrSubscriptionPriceChangeVariant(from: decoder))
            case "category_outlier": self = .categoryOutlier(try CategoryOutlierVariant(from: decoder))
            default: self = .unknown(try JSONValue(from: decoder))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .subscriptionNewOrSubscriptionPriceChange(let value): try value.encode(to: encoder)
            case .categoryOutlier(let value): try value.encode(to: encoder)
            case .unknown(let value): try value.encode(to: encoder)
            }
        }

        public struct SubscriptionNewOrSubscriptionPriceChangeVariant: Codable, Equatable, Sendable {
            public let kind: Kind
            public let recipientId: RecipientID

            public init(kind: Kind, recipientId: RecipientID) {
                self.kind = kind
                self.recipientId = recipientId
            }

            enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case recipientId = "recipient_id"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case subscriptionNew
                case subscriptionPriceChange
                case unknown(String)

                public static var allKnownCases: [Kind] {
                    [.subscriptionNew, .subscriptionPriceChange]
                }

                public static var allCases: [Kind] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "subscription_new": self = .subscriptionNew
                    case "subscription_price_change": self = .subscriptionPriceChange
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .subscriptionNew: return "subscription_new"
                    case .subscriptionPriceChange: return "subscription_price_change"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct CategoryOutlierVariant: Codable, Equatable, Sendable {
            public let kind: Kind
            public let categoryId: CategoryID
            public let monthKey: String

            public init(kind: Kind, categoryId: CategoryID, monthKey: String) {
                self.kind = kind
                self.categoryId = categoryId
                self.monthKey = monthKey
            }

            enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case categoryId = "category_id"
                case monthKey = "month_key"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case categoryOutlier
                case unknown(String)

                public static var allKnownCases: [Kind] {
                    [.categoryOutlier]
                }

                public static var allCases: [Kind] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "category_outlier": self = .categoryOutlier
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .categoryOutlier: return "category_outlier"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct InsightsCountData: Codable, Equatable, Sendable {
        public let count: Int?
        public let status: Status
        public let computedAt: Instant?

        public init(count: Int? = nil, status: Status, computedAt: Instant? = nil) {
            self.count = count
            self.status = status
            self.computedAt = computedAt
        }

        enum CodingKeys: String, CodingKey {
            case count = "count"
            case status = "status"
            case computedAt = "computed_at"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case ready
            case pending
            case unavailable
            case unknown(String)

            public static var allKnownCases: [Status] {
                [.ready, .pending, .unavailable]
            }

            public static var allCases: [Status] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "ready": self = .ready
                case "pending": self = .pending
                case "unavailable": self = .unavailable
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .ready: return "ready"
                case .pending: return "pending"
                case .unavailable: return "unavailable"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct InsightsCountEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.InsightsCountData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.InsightsCountData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct InsightsDigestData: Codable, Equatable, Sendable {
        public let subscriptionCreep: SubscriptionCreep
        public let categoryOutliers: [JSONValue]
        public let cashForecast: OpenAPI.CashForecastInsight?

        public init(subscriptionCreep: SubscriptionCreep, categoryOutliers: [JSONValue], cashForecast: OpenAPI.CashForecastInsight? = nil) {
            self.subscriptionCreep = subscriptionCreep
            self.categoryOutliers = categoryOutliers
            self.cashForecast = cashForecast
        }

        enum CodingKeys: String, CodingKey {
            case subscriptionCreep = "subscriptionCreep"
            case categoryOutliers = "categoryOutliers"
            case cashForecast = "cashForecast"
        }

        public struct SubscriptionCreep: Codable, Equatable, Sendable {
            public let new: [JSONValue]
            public let priceChanges: [JSONValue]

            public init(new: [JSONValue], priceChanges: [JSONValue]) {
                self.new = new
                self.priceChanges = priceChanges
            }

            enum CodingKeys: String, CodingKey {
                case new = "new"
                case priceChanges = "priceChanges"
            }
        }
    }

    public struct InsightsDigestEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.InsightsDigestData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.InsightsDigestData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct InstrumentProviderMapping: Codable, Equatable, Sendable {
        public let id: InstrumentProviderMappingID
        public let instrumentKey: String
        public let keyType: KeyType
        public let provider: String
        public let providerSymbol: String?
        public let resolvedName: String?
        public let exchange: String?
        public let currency: String?
        public let status: String
        public let verifiedAt: String?
        public let createdAt: String?
        public let updatedAt: String?

        public init(id: InstrumentProviderMappingID, instrumentKey: String, keyType: KeyType, provider: String, providerSymbol: String? = nil, resolvedName: String? = nil, exchange: String? = nil, currency: String? = nil, status: String, verifiedAt: String? = nil, createdAt: String? = nil, updatedAt: String? = nil) {
            self.id = id
            self.instrumentKey = instrumentKey
            self.keyType = keyType
            self.provider = provider
            self.providerSymbol = providerSymbol
            self.resolvedName = resolvedName
            self.exchange = exchange
            self.currency = currency
            self.status = status
            self.verifiedAt = verifiedAt
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case instrumentKey = "instrument_key"
            case keyType = "key_type"
            case provider = "provider"
            case providerSymbol = "provider_symbol"
            case resolvedName = "resolved_name"
            case exchange = "exchange"
            case currency = "currency"
            case status = "status"
            case verifiedAt = "verified_at"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum KeyType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case isin
            case `internal`
            case unknown(String)

            public static var allKnownCases: [KeyType] {
                [.isin, .`internal`]
            }

            public static var allCases: [KeyType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "isin": self = .isin
                case "internal": self = .`internal`
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .isin: return "isin"
                case .`internal`: return "internal"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct Investment: Codable, Equatable, Sendable {
        public let id: InvestmentID
        public let name: String
        public let symbol: String?
        public let assetClass: OpenAPI.AssetClass
        public let currency: CurrencyCode
        public let currentPrice: Decimal?
        public let interestRate: Decimal?
        public let maturityDate: CalendarDay?
        public let location: String?
        public let municipality: String?
        public let cadastralIncome: Decimal?
        public let municipalityTaxRate: Decimal?
        public let notes: String?
        public let priceProvider: OpenAPI.PriceProvider?
        public let priceProviderId: String?
        public let priceProviderUrl: String?
        public let priceProviderLatestUrl: String?
        public let priceProviderLatestPath: String?
        public let priceProviderHistoryUrl: String?
        public let priceProviderHistoryPath: String?
        public let priceProviderHistoryTsPath: String?
        public let priceProviderHistoryPricePath: String?
        public let priceUpdatedAt: Instant?
        public let isActive: Bool
        public let showInTicker: Bool
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: InvestmentID, name: String, symbol: String? = nil, assetClass: OpenAPI.AssetClass, currency: CurrencyCode, currentPrice: Decimal? = nil, interestRate: Decimal? = nil, maturityDate: CalendarDay? = nil, location: String? = nil, municipality: String? = nil, cadastralIncome: Decimal? = nil, municipalityTaxRate: Decimal? = nil, notes: String? = nil, priceProvider: OpenAPI.PriceProvider? = nil, priceProviderId: String? = nil, priceProviderUrl: String? = nil, priceProviderLatestUrl: String? = nil, priceProviderLatestPath: String? = nil, priceProviderHistoryUrl: String? = nil, priceProviderHistoryPath: String? = nil, priceProviderHistoryTsPath: String? = nil, priceProviderHistoryPricePath: String? = nil, priceUpdatedAt: Instant? = nil, isActive: Bool, showInTicker: Bool, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.assetClass = assetClass
            self.currency = currency
            self.currentPrice = currentPrice
            self.interestRate = interestRate
            self.maturityDate = maturityDate
            self.location = location
            self.municipality = municipality
            self.cadastralIncome = cadastralIncome
            self.municipalityTaxRate = municipalityTaxRate
            self.notes = notes
            self.priceProvider = priceProvider
            self.priceProviderId = priceProviderId
            self.priceProviderUrl = priceProviderUrl
            self.priceProviderLatestUrl = priceProviderLatestUrl
            self.priceProviderLatestPath = priceProviderLatestPath
            self.priceProviderHistoryUrl = priceProviderHistoryUrl
            self.priceProviderHistoryPath = priceProviderHistoryPath
            self.priceProviderHistoryTsPath = priceProviderHistoryTsPath
            self.priceProviderHistoryPricePath = priceProviderHistoryPricePath
            self.priceUpdatedAt = priceUpdatedAt
            self.isActive = isActive
            self.showInTicker = showInTicker
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case symbol = "symbol"
            case assetClass = "asset_class"
            case currency = "currency"
            case currentPrice = "current_price"
            case interestRate = "interest_rate"
            case maturityDate = "maturity_date"
            case location = "location"
            case municipality = "municipality"
            case cadastralIncome = "cadastral_income"
            case municipalityTaxRate = "municipality_tax_rate"
            case notes = "notes"
            case priceProvider = "price_provider"
            case priceProviderId = "price_provider_id"
            case priceProviderUrl = "price_provider_url"
            case priceProviderLatestUrl = "price_provider_latest_url"
            case priceProviderLatestPath = "price_provider_latest_path"
            case priceProviderHistoryUrl = "price_provider_history_url"
            case priceProviderHistoryPath = "price_provider_history_path"
            case priceProviderHistoryTsPath = "price_provider_history_ts_path"
            case priceProviderHistoryPricePath = "price_provider_history_price_path"
            case priceUpdatedAt = "price_updated_at"
            case isActive = "is_active"
            case showInTicker = "show_in_ticker"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }
    }

    public struct InvestmentCreateRequest: Codable, Equatable, Sendable {
        public let name: String
        public let symbol: String?
        /// Asset class is immutable on updates; the existing value may be resubmitted.
        public let assetClass: String
        /// Trimmed and normalized uppercase. Omit on create for EUR; cannot be cleared.
        public let currency: CurrencyCode?
        public let currentPrice: Decimal?
        public let interestRate: Decimal?
        public let cadastralIncome: Decimal?
        public let municipalityTaxRate: Decimal?
        public let maturityDate: CalendarDay?
        public let location: String?
        public let municipality: String?
        public let notes: String?
        public let priceProvider: String?
        public let priceProviderId: String?
        public let priceProviderUrl: String?
        public let priceProviderLatestUrl: String?
        public let priceProviderLatestPath: String?
        public let priceProviderHistoryUrl: String?
        public let priceProviderHistoryPath: String?
        public let priceProviderHistoryTsPath: String?
        public let priceProviderHistoryPricePath: String?

        public init(name: String, symbol: String? = nil, assetClass: String, currency: CurrencyCode? = nil, currentPrice: Decimal? = nil, interestRate: Decimal? = nil, cadastralIncome: Decimal? = nil, municipalityTaxRate: Decimal? = nil, maturityDate: CalendarDay? = nil, location: String? = nil, municipality: String? = nil, notes: String? = nil, priceProvider: String? = nil, priceProviderId: String? = nil, priceProviderUrl: String? = nil, priceProviderLatestUrl: String? = nil, priceProviderLatestPath: String? = nil, priceProviderHistoryUrl: String? = nil, priceProviderHistoryPath: String? = nil, priceProviderHistoryTsPath: String? = nil, priceProviderHistoryPricePath: String? = nil) {
            self.name = name
            self.symbol = symbol
            self.assetClass = assetClass
            self.currency = currency
            self.currentPrice = currentPrice
            self.interestRate = interestRate
            self.cadastralIncome = cadastralIncome
            self.municipalityTaxRate = municipalityTaxRate
            self.maturityDate = maturityDate
            self.location = location
            self.municipality = municipality
            self.notes = notes
            self.priceProvider = priceProvider
            self.priceProviderId = priceProviderId
            self.priceProviderUrl = priceProviderUrl
            self.priceProviderLatestUrl = priceProviderLatestUrl
            self.priceProviderLatestPath = priceProviderLatestPath
            self.priceProviderHistoryUrl = priceProviderHistoryUrl
            self.priceProviderHistoryPath = priceProviderHistoryPath
            self.priceProviderHistoryTsPath = priceProviderHistoryTsPath
            self.priceProviderHistoryPricePath = priceProviderHistoryPricePath
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case symbol = "symbol"
            case assetClass = "asset_class"
            case currency = "currency"
            case currentPrice = "current_price"
            case interestRate = "interest_rate"
            case cadastralIncome = "cadastral_income"
            case municipalityTaxRate = "municipality_tax_rate"
            case maturityDate = "maturity_date"
            case location = "location"
            case municipality = "municipality"
            case notes = "notes"
            case priceProvider = "price_provider"
            case priceProviderId = "price_provider_id"
            case priceProviderUrl = "price_provider_url"
            case priceProviderLatestUrl = "price_provider_latest_url"
            case priceProviderLatestPath = "price_provider_latest_path"
            case priceProviderHistoryUrl = "price_provider_history_url"
            case priceProviderHistoryPath = "price_provider_history_path"
            case priceProviderHistoryTsPath = "price_provider_history_ts_path"
            case priceProviderHistoryPricePath = "price_provider_history_price_path"
        }
    }

    public struct InvestmentList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int
        public let offset: Int
        public let items: [OpenAPI.Investment]
        public let links: [OpenAPI.Link]

        public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.Investment], links: [OpenAPI.Link]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
        }
    }

    public struct InvestmentPriceHistoryData: Codable, Equatable, Sendable {
        public let investmentId: InvestmentID
        public let provider: String
        public let points: [OpenAPI.InvestmentPriceHistoryPoint]

        public init(investmentId: InvestmentID, provider: String, points: [OpenAPI.InvestmentPriceHistoryPoint]) {
            self.investmentId = investmentId
            self.provider = provider
            self.points = points
        }

        enum CodingKeys: String, CodingKey {
            case investmentId = "investment_id"
            case provider = "provider"
            case points = "points"
        }
    }

    public struct InvestmentPriceHistoryPoint: Codable, Equatable, Sendable {
        public let timestampMs: Decimal
        public let price: Decimal

        public init(timestampMs: Decimal, price: Decimal) {
            self.timestampMs = timestampMs
            self.price = price
        }

        enum CodingKeys: String, CodingKey {
            case timestampMs = "timestampMs"
            case price = "price"
        }
    }

    public struct InvestmentUpdateRequest: Codable, Equatable, Sendable {
        public let name: String?
        public let symbol: String?
        /// Asset class is immutable on updates; the existing value may be resubmitted.
        public let assetClass: OpenAPI.AssetClass?
        /// Trimmed and normalized uppercase. Omit on create for EUR; cannot be cleared.
        public let currency: CurrencyCode?
        public let currentPrice: Decimal?
        public let interestRate: Decimal?
        public let cadastralIncome: Decimal?
        public let municipalityTaxRate: Decimal?
        public let maturityDate: CalendarDay?
        public let location: String?
        public let municipality: String?
        public let notes: String?
        public let priceProvider: String?
        public let priceProviderId: String?
        public let priceProviderUrl: String?
        public let priceProviderLatestUrl: String?
        public let priceProviderLatestPath: String?
        public let priceProviderHistoryUrl: String?
        public let priceProviderHistoryPath: String?
        public let priceProviderHistoryTsPath: String?
        public let priceProviderHistoryPricePath: String?
        public let isActive: Bool?
        public let showInTicker: Bool?
        public let priceUpdatedAt: Instant?

        public init(name: String? = nil, symbol: String? = nil, assetClass: OpenAPI.AssetClass? = nil, currency: CurrencyCode? = nil, currentPrice: Decimal? = nil, interestRate: Decimal? = nil, cadastralIncome: Decimal? = nil, municipalityTaxRate: Decimal? = nil, maturityDate: CalendarDay? = nil, location: String? = nil, municipality: String? = nil, notes: String? = nil, priceProvider: String? = nil, priceProviderId: String? = nil, priceProviderUrl: String? = nil, priceProviderLatestUrl: String? = nil, priceProviderLatestPath: String? = nil, priceProviderHistoryUrl: String? = nil, priceProviderHistoryPath: String? = nil, priceProviderHistoryTsPath: String? = nil, priceProviderHistoryPricePath: String? = nil, isActive: Bool? = nil, showInTicker: Bool? = nil, priceUpdatedAt: Instant? = nil) {
            self.name = name
            self.symbol = symbol
            self.assetClass = assetClass
            self.currency = currency
            self.currentPrice = currentPrice
            self.interestRate = interestRate
            self.cadastralIncome = cadastralIncome
            self.municipalityTaxRate = municipalityTaxRate
            self.maturityDate = maturityDate
            self.location = location
            self.municipality = municipality
            self.notes = notes
            self.priceProvider = priceProvider
            self.priceProviderId = priceProviderId
            self.priceProviderUrl = priceProviderUrl
            self.priceProviderLatestUrl = priceProviderLatestUrl
            self.priceProviderLatestPath = priceProviderLatestPath
            self.priceProviderHistoryUrl = priceProviderHistoryUrl
            self.priceProviderHistoryPath = priceProviderHistoryPath
            self.priceProviderHistoryTsPath = priceProviderHistoryTsPath
            self.priceProviderHistoryPricePath = priceProviderHistoryPricePath
            self.isActive = isActive
            self.showInTicker = showInTicker
            self.priceUpdatedAt = priceUpdatedAt
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case symbol = "symbol"
            case assetClass = "asset_class"
            case currency = "currency"
            case currentPrice = "current_price"
            case interestRate = "interest_rate"
            case cadastralIncome = "cadastral_income"
            case municipalityTaxRate = "municipality_tax_rate"
            case maturityDate = "maturity_date"
            case location = "location"
            case municipality = "municipality"
            case notes = "notes"
            case priceProvider = "price_provider"
            case priceProviderId = "price_provider_id"
            case priceProviderUrl = "price_provider_url"
            case priceProviderLatestUrl = "price_provider_latest_url"
            case priceProviderLatestPath = "price_provider_latest_path"
            case priceProviderHistoryUrl = "price_provider_history_url"
            case priceProviderHistoryPath = "price_provider_history_path"
            case priceProviderHistoryTsPath = "price_provider_history_ts_path"
            case priceProviderHistoryPricePath = "price_provider_history_price_path"
            case isActive = "is_active"
            case showInTicker = "show_in_ticker"
            case priceUpdatedAt = "price_updated_at"
        }
    }

    public struct Link: Codable, Equatable, Sendable {
        public let rel: String
        public let href: String
        public let method: String
        public let title: String?

        public init(rel: String, href: String, method: String, title: String? = nil) {
            self.rel = rel
            self.href = href
            self.method = method
            self.title = title
        }

        enum CodingKeys: String, CodingKey {
            case rel = "rel"
            case href = "href"
            case method = "method"
            case title = "title"
        }
    }

    public struct MarketNewsData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.MarketNewsItem]
        public let total: Int

        public init(items: [OpenAPI.MarketNewsItem], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct MarketNewsItem: Codable, Equatable, Sendable {
        public let title: String?
        public let link: String?
        public let publisher: String?
        public let publishedAt: Decimal?
        public let thumbnail: String?
        public let relatedSymbols: [String]

        public init(title: String? = nil, link: String? = nil, publisher: String? = nil, publishedAt: Decimal? = nil, thumbnail: String? = nil, relatedSymbols: [String]) {
            self.title = title
            self.link = link
            self.publisher = publisher
            self.publishedAt = publishedAt
            self.thumbnail = thumbnail
            self.relatedSymbols = relatedSymbols
        }

        enum CodingKeys: String, CodingKey {
            case title = "title"
            case link = "link"
            case publisher = "publisher"
            case publishedAt = "publishedAt"
            case thumbnail = "thumbnail"
            case relatedSymbols = "relatedSymbols"
        }
    }

    public struct MarketQuoteData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.MarketQuoteItem]
        public let total: Int

        public init(items: [OpenAPI.MarketQuoteItem], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct MarketQuoteItem: Codable, Equatable, Sendable {
        public let symbol: String
        public let currency: String
        public let name: String?
        public let exchange: String?
        public let type: String?
        public let price: Decimal?
        public let change: Decimal?
        public let changePercent: Decimal?
        public let open: Decimal?
        public let dayHigh: Decimal?
        public let dayLow: Decimal?
        public let prevClose: Decimal?
        public let volume: Decimal?
        public let avgVolume: Decimal?
        public let high52w: Decimal?
        public let low52w: Decimal?
        public let analystConsensus: OpenAPI.ResearchAnalystConsensus?
        public let recentAnalystActions: [JSONValue]?

        public init(symbol: String, currency: String, name: String? = nil, exchange: String? = nil, type: String? = nil, price: Decimal? = nil, change: Decimal? = nil, changePercent: Decimal? = nil, open: Decimal? = nil, dayHigh: Decimal? = nil, dayLow: Decimal? = nil, prevClose: Decimal? = nil, volume: Decimal? = nil, avgVolume: Decimal? = nil, high52w: Decimal? = nil, low52w: Decimal? = nil, analystConsensus: OpenAPI.ResearchAnalystConsensus? = nil, recentAnalystActions: [JSONValue]? = nil) {
            self.symbol = symbol
            self.currency = currency
            self.name = name
            self.exchange = exchange
            self.type = type
            self.price = price
            self.change = change
            self.changePercent = changePercent
            self.open = open
            self.dayHigh = dayHigh
            self.dayLow = dayLow
            self.prevClose = prevClose
            self.volume = volume
            self.avgVolume = avgVolume
            self.high52w = high52w
            self.low52w = low52w
            self.analystConsensus = analystConsensus
            self.recentAnalystActions = recentAnalystActions
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case currency = "currency"
            case name = "name"
            case exchange = "exchange"
            case type = "type"
            case price = "price"
            case change = "change"
            case changePercent = "changePercent"
            case open = "open"
            case dayHigh = "dayHigh"
            case dayLow = "dayLow"
            case prevClose = "prevClose"
            case volume = "volume"
            case avgVolume = "avgVolume"
            case high52w = "high52w"
            case low52w = "low52w"
            case analystConsensus = "analystConsensus"
            case recentAnalystActions = "recentAnalystActions"
        }
    }

    public struct MarketSearchData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.MarketSearchResult]

        public init(items: [OpenAPI.MarketSearchResult]) {
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
        }
    }

    public struct MarketSearchResult: Codable, Equatable, Sendable {
        public let symbol: String
        public let name: String
        public let exchange: String
        public let currency: String?
        public let type: String

        public init(symbol: String, name: String, exchange: String, currency: String? = nil, type: String) {
            self.symbol = symbol
            self.name = name
            self.exchange = exchange
            self.currency = currency
            self.type = type
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case name = "name"
            case exchange = "exchange"
            case currency = "currency"
            case type = "type"
        }
    }

    public struct NetWorthByAccountResponse: Codable, Equatable, Sendable {
        public let currency: CurrencyCode
        /// Ordered by account id, the unassigned row last.
        public let rows: [OpenAPI.NetWorthByAccountRow]
        /// Σ row totals; null while any cash balance is unconverted.
        public let total: Decimal?
        public let unconvertedAccountIds: [AccountID]

        public init(currency: CurrencyCode, rows: [OpenAPI.NetWorthByAccountRow], total: Decimal? = nil, unconvertedAccountIds: [AccountID]) {
            self.currency = currency
            self.rows = rows
            self.total = total
            self.unconvertedAccountIds = unconvertedAccountIds
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case rows = "rows"
            case total = "total"
            case unconvertedAccountIds = "unconvertedAccountIds"
        }
    }

    public struct NetWorthByAccountRow: Codable, Equatable, Sendable {
        /// null for holdings not assigned to an account.
        public let accountId: AccountID?
        /// Account display_name or name; null for the unassigned row or an unknown account.
        public let name: String?
        public let type: String?
        public let cashCurrency: CurrencyCode?
        /// Cash balance at the latest stored rate. 0 for accounts outside net worth, holdings-only
        /// accounts (crypto_exchange, wallet) and the unassigned row; null when the account currency
        /// has no rate.
        public let cash: Decimal?
        /// Σ live portfolio-summary byAccount currentValue.
        public let holdings: Decimal
        /// cash + holdings; null when cash is null.
        public let total: Decimal?
        public let unconverted: Bool

        public init(accountId: AccountID? = nil, name: String? = nil, type: String? = nil, cashCurrency: CurrencyCode? = nil, cash: Decimal? = nil, holdings: Decimal, total: Decimal? = nil, unconverted: Bool) {
            self.accountId = accountId
            self.name = name
            self.type = type
            self.cashCurrency = cashCurrency
            self.cash = cash
            self.holdings = holdings
            self.total = total
            self.unconverted = unconverted
        }

        enum CodingKeys: String, CodingKey {
            case accountId = "accountId"
            case name = "name"
            case type = "type"
            case cashCurrency = "cashCurrency"
            case cash = "cash"
            case holdings = "holdings"
            case total = "total"
            case unconverted = "unconverted"
        }
    }

    public struct NetWorthResponse: Codable, Equatable, Sendable {
        /// Additive (ADR-216). Currencies of account balances left out of `liquid`, `liabilities` and
        /// the snapshots because no stored rate converts them; empty when every balance converted.
        public let unconvertedCurrencies: [CurrencyCode]
        public let current: Current
        public let monthlyChange: Decimal
        public let monthlyChangePercent: Decimal
        public let snapshots: [OpenAPI.NetWorthSnapshot]
        public let snapshotsTotal: Int?
        public let snapshotsLimit: Int?
        public let snapshotsOffset: Int?

        public init(unconvertedCurrencies: [CurrencyCode], current: Current, monthlyChange: Decimal, monthlyChangePercent: Decimal, snapshots: [OpenAPI.NetWorthSnapshot], snapshotsTotal: Int? = nil, snapshotsLimit: Int? = nil, snapshotsOffset: Int? = nil) {
            self.unconvertedCurrencies = unconvertedCurrencies
            self.current = current
            self.monthlyChange = monthlyChange
            self.monthlyChangePercent = monthlyChangePercent
            self.snapshots = snapshots
            self.snapshotsTotal = snapshotsTotal
            self.snapshotsLimit = snapshotsLimit
            self.snapshotsOffset = snapshotsOffset
        }

        enum CodingKeys: String, CodingKey {
            case unconvertedCurrencies = "unconvertedCurrencies"
            case current = "current"
            case monthlyChange = "monthlyChange"
            case monthlyChangePercent = "monthlyChangePercent"
            case snapshots = "snapshots"
            case snapshotsTotal = "snapshotsTotal"
            case snapshotsLimit = "snapshotsLimit"
            case snapshotsOffset = "snapshotsOffset"
        }

        public struct Current: Codable, Equatable, Sendable {
            public let liquid: Decimal
            public let liabilities: Decimal
            public let investments: Decimal
            public let netWorth: Decimal
            public let currency: CurrencyCode

            public init(liquid: Decimal, liabilities: Decimal, investments: Decimal, netWorth: Decimal, currency: CurrencyCode) {
                self.liquid = liquid
                self.liabilities = liabilities
                self.investments = investments
                self.netWorth = netWorth
                self.currency = currency
            }

            enum CodingKeys: String, CodingKey {
                case liquid = "liquid"
                case liabilities = "liabilities"
                case investments = "investments"
                case netWorth = "netWorth"
                case currency = "currency"
            }
        }
    }

    public struct NetWorthSnapshot: Codable, Equatable, Sendable {
        public let date: CalendarDay
        public let liquid: Decimal
        /// Σ liability-account balances (negative); split out of liquid so debt is not counted as a
        /// liquid asset (ADR-092).
        public let liabilities: Decimal
        public let investments: Decimal
        public let netWorth: Decimal

        public init(date: CalendarDay, liquid: Decimal, liabilities: Decimal, investments: Decimal, netWorth: Decimal) {
            self.date = date
            self.liquid = liquid
            self.liabilities = liabilities
            self.investments = investments
            self.netWorth = netWorth
        }

        enum CodingKeys: String, CodingKey {
            case date = "date"
            case liquid = "liquid"
            case liabilities = "liabilities"
            case investments = "investments"
            case netWorth = "netWorth"
        }
    }

    public struct OllamaModel: Codable, Equatable, Sendable {
        public let name: String
        public let size: Int?
        public let family: String?
        public let parameterSize: String?
        public let quantization: String?
        public let modifiedAt: String?

        public init(name: String, size: Int? = nil, family: String? = nil, parameterSize: String? = nil, quantization: String? = nil, modifiedAt: String? = nil) {
            self.name = name
            self.size = size
            self.family = family
            self.parameterSize = parameterSize
            self.quantization = quantization
            self.modifiedAt = modifiedAt
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case size = "size"
            case family = "family"
            case parameterSize = "parameterSize"
            case quantization = "quantization"
            case modifiedAt = "modifiedAt"
        }
    }

    public struct OllamaStatus: Codable, Equatable, Sendable {
        public let ok: Bool
        public let baseUrl: String
        public let displayUrl: String
        public let modelCount: Int
        public let error: String?
        public let code: String?
        public let hint: String?
        public let defaultModel: String
        public let enabled: Bool

        public init(ok: Bool, baseUrl: String, displayUrl: String, modelCount: Int, error: String? = nil, code: String? = nil, hint: String? = nil, defaultModel: String, enabled: Bool) {
            self.ok = ok
            self.baseUrl = baseUrl
            self.displayUrl = displayUrl
            self.modelCount = modelCount
            self.error = error
            self.code = code
            self.hint = hint
            self.defaultModel = defaultModel
            self.enabled = enabled
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case baseUrl = "baseUrl"
            case displayUrl = "displayUrl"
            case modelCount = "modelCount"
            case error = "error"
            case code = "code"
            case hint = "hint"
            case defaultModel = "defaultModel"
            case enabled = "enabled"
        }
    }

    public struct OwedTotals: Codable, Equatable, Sendable {
        public let currency: CurrencyCode
        public let remaining: Decimal
        /// Open splits left out for want of a stored rate.
        public let unconvertedCount: Int
        public let unconvertedCurrencies: [CurrencyCode]

        public init(currency: CurrencyCode, remaining: Decimal, unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode]) {
            self.currency = currency
            self.remaining = remaining
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case remaining = "remaining"
            case unconvertedCount = "unconverted_count"
            case unconvertedCurrencies = "unconverted_currencies"
        }
    }

    /// Conversion contract of a period pivot. `usedHistoricalFallback` and `affectedCurrencies` report
    /// rows converted at the latest stored rate because no historical rate exists on or before their
    /// date. Additive (ADR-216): rows with no stored rate at all are left out of the pivot;
    /// `unconvertedCount` counts their transactions and `unconvertedCurrencies` lists their currencies.
    public struct PeriodPivotConversion: Codable, Equatable, Sendable {
        public let usedHistoricalFallback: Bool
        public let affectedCurrencies: [CurrencyCode]
        public let unconvertedCount: Int
        public let unconvertedCurrencies: [CurrencyCode]

        public init(usedHistoricalFallback: Bool, affectedCurrencies: [CurrencyCode], unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode]) {
            self.usedHistoricalFallback = usedHistoricalFallback
            self.affectedCurrencies = affectedCurrencies
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }

        enum CodingKeys: String, CodingKey {
            case usedHistoricalFallback = "usedHistoricalFallback"
            case affectedCurrencies = "affectedCurrencies"
            case unconvertedCount = "unconvertedCount"
            case unconvertedCurrencies = "unconvertedCurrencies"
        }
    }

    public struct PlannedLoanScheduleEntry: Codable, Equatable, Sendable {
        public let installmentNumber: Int
        public let dueDate: CalendarDay
        public let paymentAmount: Decimal
        public let principalAmount: Decimal
        public let interestAmount: Decimal
        public let remainingPrincipal: Decimal

        public init(installmentNumber: Int, dueDate: CalendarDay, paymentAmount: Decimal, principalAmount: Decimal, interestAmount: Decimal, remainingPrincipal: Decimal) {
            self.installmentNumber = installmentNumber
            self.dueDate = dueDate
            self.paymentAmount = paymentAmount
            self.principalAmount = principalAmount
            self.interestAmount = interestAmount
            self.remainingPrincipal = remainingPrincipal
        }

        enum CodingKeys: String, CodingKey {
            case installmentNumber = "installment_number"
            case dueDate = "due_date"
            case paymentAmount = "payment_amount"
            case principalAmount = "principal_amount"
            case interestAmount = "interest_amount"
            case remainingPrincipal = "remaining_principal"
        }
    }

    /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
    public enum PlannedLoanType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
        case amortizing
        case fixedPrincipal
        case interestOnly
        case unknown(String)

        public static var allKnownCases: [PlannedLoanType] {
            [.amortizing, .fixedPrincipal, .interestOnly]
        }

        public static var allCases: [PlannedLoanType] { allKnownCases }

        public init(rawValue: String) {
            switch rawValue {
            case "amortizing": self = .amortizing
            case "fixed_principal": self = .fixedPrincipal
            case "interest_only": self = .interestOnly
            default: self = .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .amortizing: return "amortizing"
            case .fixedPrincipal: return "fixed_principal"
            case .interestOnly: return "interest_only"
            case .unknown(let value): return value
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public struct PlannedTotals: Codable, Equatable, Sendable {
        public let currency: CurrencyCode
        public let today: CalendarDay
        public let monthEnd: CalendarDay
        public let restOfMonth: RestOfMonth
        public let monthlyEquivalent: MonthlyEquivalent
        /// Today and the seven days after it (eight entries), every recurring occurrence counted on its
        /// own day. `unconverted_count` counts the occurrences on that day without a stored rate.
        public let nextDays: [NextDaysItem]
        /// The `next_days` window summed; `unconverted_count` counts rows without a stored rate, like
        /// `rest_of_month`.
        public let nextDaysTotal: NextDaysTotal

        public init(currency: CurrencyCode, today: CalendarDay, monthEnd: CalendarDay, restOfMonth: RestOfMonth, monthlyEquivalent: MonthlyEquivalent, nextDays: [NextDaysItem], nextDaysTotal: NextDaysTotal) {
            self.currency = currency
            self.today = today
            self.monthEnd = monthEnd
            self.restOfMonth = restOfMonth
            self.monthlyEquivalent = monthlyEquivalent
            self.nextDays = nextDays
            self.nextDaysTotal = nextDaysTotal
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case today = "today"
            case monthEnd = "month_end"
            case restOfMonth = "rest_of_month"
            case monthlyEquivalent = "monthly_equivalent"
            case nextDays = "next_days"
            case nextDaysTotal = "next_days_total"
        }

        public struct RestOfMonth: Codable, Equatable, Sendable {
            public let incoming: Decimal
            /// Negative or zero.
            public let outgoing: Decimal
            public let unconvertedCount: Int

            public init(incoming: Decimal, outgoing: Decimal, unconvertedCount: Int) {
                self.incoming = incoming
                self.outgoing = outgoing
                self.unconvertedCount = unconvertedCount
            }

            enum CodingKeys: String, CodingKey {
                case incoming = "incoming"
                case outgoing = "outgoing"
                case unconvertedCount = "unconverted_count"
            }
        }

        public struct MonthlyEquivalent: Codable, Equatable, Sendable {
            public let total: Decimal
            public let unconvertedCount: Int

            public init(total: Decimal, unconvertedCount: Int) {
                self.total = total
                self.unconvertedCount = unconvertedCount
            }

            enum CodingKeys: String, CodingKey {
                case total = "total"
                case unconvertedCount = "unconverted_count"
            }
        }

        public struct NextDaysItem: Codable, Equatable, Sendable {
            public let date: CalendarDay
            public let incoming: Decimal
            /// Negative or zero.
            public let outgoing: Decimal
            public let unconvertedCount: Int

            public init(date: CalendarDay, incoming: Decimal, outgoing: Decimal, unconvertedCount: Int) {
                self.date = date
                self.incoming = incoming
                self.outgoing = outgoing
                self.unconvertedCount = unconvertedCount
            }

            enum CodingKeys: String, CodingKey {
                case date = "date"
                case incoming = "incoming"
                case outgoing = "outgoing"
                case unconvertedCount = "unconverted_count"
            }
        }

        public struct NextDaysTotal: Codable, Equatable, Sendable {
            public let from: CalendarDay
            public let to: CalendarDay
            public let incoming: Decimal
            /// Negative or zero.
            public let outgoing: Decimal
            public let net: Decimal
            public let unconvertedCount: Int

            public init(from: CalendarDay, to: CalendarDay, incoming: Decimal, outgoing: Decimal, net: Decimal, unconvertedCount: Int) {
                self.from = from
                self.to = to
                self.incoming = incoming
                self.outgoing = outgoing
                self.net = net
                self.unconvertedCount = unconvertedCount
            }

            enum CodingKeys: String, CodingKey {
                case from = "from"
                case to = "to"
                case incoming = "incoming"
                case outgoing = "outgoing"
                case net = "net"
                case unconvertedCount = "unconverted_count"
            }
        }
    }

    public struct PlannedTransaction: Codable, Equatable, Sendable {
        public let id: PlannedTransactionID
        public let plannedDate: CalendarDay
        /// Display name of the linked account; null or absent when account_id is null
        public let bankAccount: String?
        /// Stable linked account identity
        public let accountId: AccountID?
        public let recipientId: RecipientID?
        public let recipientName: String?
        public let memo: String?
        public let amount: Decimal
        public let currency: CurrencyCode?
        public let categoryId: CategoryID?
        public let categoryName: String?
        public let comment: String?
        public let url: String?
        public let isRecurring: Bool
        public let recurrencePattern: String?
        /// Recurrence bound — the series completes once the next occurrence would fall past this date.
        public let recurrenceEndDate: CalendarDay?
        /// Recurrence bound — the series completes at this execution count.
        public let maxOccurrences: Int?
        public let isLoan: Bool?
        public let loanType: OpenAPI.PlannedLoanType?
        public let loanPrincipal: Decimal?
        public let loanAnnualInterestRate: Decimal?
        public let loanTermMonths: Int?
        public let loanStartDate: CalendarDay?
        public let loanPaymentDay: Int?
        public let loanRegularPaymentAmount: Decimal?
        public let loanFirstPaymentDate: CalendarDay?
        public let loanSchedule: [OpenAPI.PlannedLoanScheduleEntry]?
        public let isExecuted: Bool
        public let lastExecutedDate: CalendarDay?
        public let executedTransactionId: TransactionID?
        public let executionCount: Int
        public let executions: [OpenAPI.PlannedTransactionExecution]?
        /// Tags attached to this planned transaction
        public let tags: [OpenAPI.TransactionTagRef]?
        public let isActive: Bool
        public let createdAt: Instant?
        public let updatedAt: Instant?
        public let links: [OpenAPI.Link]

        public init(id: PlannedTransactionID, plannedDate: CalendarDay, bankAccount: String? = nil, accountId: AccountID? = nil, recipientId: RecipientID? = nil, recipientName: String? = nil, memo: String? = nil, amount: Decimal, currency: CurrencyCode? = nil, categoryId: CategoryID? = nil, categoryName: String? = nil, comment: String? = nil, url: String? = nil, isRecurring: Bool, recurrencePattern: String? = nil, recurrenceEndDate: CalendarDay? = nil, maxOccurrences: Int? = nil, isLoan: Bool? = nil, loanType: OpenAPI.PlannedLoanType? = nil, loanPrincipal: Decimal? = nil, loanAnnualInterestRate: Decimal? = nil, loanTermMonths: Int? = nil, loanStartDate: CalendarDay? = nil, loanPaymentDay: Int? = nil, loanRegularPaymentAmount: Decimal? = nil, loanFirstPaymentDate: CalendarDay? = nil, loanSchedule: [OpenAPI.PlannedLoanScheduleEntry]? = nil, isExecuted: Bool, lastExecutedDate: CalendarDay? = nil, executedTransactionId: TransactionID? = nil, executionCount: Int, executions: [OpenAPI.PlannedTransactionExecution]? = nil, tags: [OpenAPI.TransactionTagRef]? = nil, isActive: Bool, createdAt: Instant? = nil, updatedAt: Instant? = nil, links: [OpenAPI.Link]) {
            self.id = id
            self.plannedDate = plannedDate
            self.bankAccount = bankAccount
            self.accountId = accountId
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.memo = memo
            self.amount = amount
            self.currency = currency
            self.categoryId = categoryId
            self.categoryName = categoryName
            self.comment = comment
            self.url = url
            self.isRecurring = isRecurring
            self.recurrencePattern = recurrencePattern
            self.recurrenceEndDate = recurrenceEndDate
            self.maxOccurrences = maxOccurrences
            self.isLoan = isLoan
            self.loanType = loanType
            self.loanPrincipal = loanPrincipal
            self.loanAnnualInterestRate = loanAnnualInterestRate
            self.loanTermMonths = loanTermMonths
            self.loanStartDate = loanStartDate
            self.loanPaymentDay = loanPaymentDay
            self.loanRegularPaymentAmount = loanRegularPaymentAmount
            self.loanFirstPaymentDate = loanFirstPaymentDate
            self.loanSchedule = loanSchedule
            self.isExecuted = isExecuted
            self.lastExecutedDate = lastExecutedDate
            self.executedTransactionId = executedTransactionId
            self.executionCount = executionCount
            self.executions = executions
            self.tags = tags
            self.isActive = isActive
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case plannedDate = "planned_date"
            case bankAccount = "bank_account"
            case accountId = "account_id"
            case recipientId = "recipient_id"
            case recipientName = "recipient_name"
            case memo = "memo"
            case amount = "amount"
            case currency = "currency"
            case categoryId = "category_id"
            case categoryName = "category_name"
            case comment = "comment"
            case url = "url"
            case isRecurring = "is_recurring"
            case recurrencePattern = "recurrence_pattern"
            case recurrenceEndDate = "recurrence_end_date"
            case maxOccurrences = "max_occurrences"
            case isLoan = "is_loan"
            case loanType = "loan_type"
            case loanPrincipal = "loan_principal"
            case loanAnnualInterestRate = "loan_annual_interest_rate"
            case loanTermMonths = "loan_term_months"
            case loanStartDate = "loan_start_date"
            case loanPaymentDay = "loan_payment_day"
            case loanRegularPaymentAmount = "loan_regular_payment_amount"
            case loanFirstPaymentDate = "loan_first_payment_date"
            case loanSchedule = "loan_schedule"
            case isExecuted = "is_executed"
            case lastExecutedDate = "last_executed_date"
            case executedTransactionId = "executed_transaction_id"
            case executionCount = "execution_count"
            case executions = "executions"
            case tags = "tags"
            case isActive = "is_active"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case links = "links"
        }
    }

    public struct PlannedTransactionCreate: Codable, Equatable, Sendable {
        public let plannedDate: CalendarDay
        /// Canonical account identity
        public let accountId: AccountID
        public let recipientId: RecipientID?
        public let memo: String?
        public let amount: Decimal
        public let currency: CurrencyCode?
        public let categoryId: CategoryID?
        public let comment: String?
        public let url: String?
        public let isRecurring: Bool?
        public let recurrencePattern: String?
        /// Recurrence bound — the series completes once the next occurrence would fall past this date.
        public let recurrenceEndDate: CalendarDay?
        /// Recurrence bound — the series completes at this execution count.
        public let maxOccurrences: Int?
        public let isLoan: Bool?
        public let loanType: OpenAPI.PlannedLoanType?
        public let loanPrincipal: Decimal?
        public let loanAnnualInterestRate: Decimal?
        public let loanTermMonths: Int?
        public let loanStartDate: CalendarDay?
        public let loanPaymentDay: Int?
        /// Tag slugs to assign
        public let tags: [String]?

        public init(plannedDate: CalendarDay, accountId: AccountID, recipientId: RecipientID? = nil, memo: String? = nil, amount: Decimal, currency: CurrencyCode? = nil, categoryId: CategoryID? = nil, comment: String? = nil, url: String? = nil, isRecurring: Bool? = nil, recurrencePattern: String? = nil, recurrenceEndDate: CalendarDay? = nil, maxOccurrences: Int? = nil, isLoan: Bool? = nil, loanType: OpenAPI.PlannedLoanType? = nil, loanPrincipal: Decimal? = nil, loanAnnualInterestRate: Decimal? = nil, loanTermMonths: Int? = nil, loanStartDate: CalendarDay? = nil, loanPaymentDay: Int? = nil, tags: [String]? = nil) {
            self.plannedDate = plannedDate
            self.accountId = accountId
            self.recipientId = recipientId
            self.memo = memo
            self.amount = amount
            self.currency = currency
            self.categoryId = categoryId
            self.comment = comment
            self.url = url
            self.isRecurring = isRecurring
            self.recurrencePattern = recurrencePattern
            self.recurrenceEndDate = recurrenceEndDate
            self.maxOccurrences = maxOccurrences
            self.isLoan = isLoan
            self.loanType = loanType
            self.loanPrincipal = loanPrincipal
            self.loanAnnualInterestRate = loanAnnualInterestRate
            self.loanTermMonths = loanTermMonths
            self.loanStartDate = loanStartDate
            self.loanPaymentDay = loanPaymentDay
            self.tags = tags
        }

        enum CodingKeys: String, CodingKey {
            case plannedDate = "planned_date"
            case accountId = "account_id"
            case recipientId = "recipient_id"
            case memo = "memo"
            case amount = "amount"
            case currency = "currency"
            case categoryId = "category_id"
            case comment = "comment"
            case url = "url"
            case isRecurring = "is_recurring"
            case recurrencePattern = "recurrence_pattern"
            case recurrenceEndDate = "recurrence_end_date"
            case maxOccurrences = "max_occurrences"
            case isLoan = "is_loan"
            case loanType = "loan_type"
            case loanPrincipal = "loan_principal"
            case loanAnnualInterestRate = "loan_annual_interest_rate"
            case loanTermMonths = "loan_term_months"
            case loanStartDate = "loan_start_date"
            case loanPaymentDay = "loan_payment_day"
            case tags = "tags"
        }
    }

    public struct PlannedTransactionExecution: Codable, Equatable, Sendable {
        public let id: PlannedTransactionExecutionID
        public let executedTransactionId: TransactionID
        public let executionDate: CalendarDay
        public let createdAt: Instant?

        public init(id: PlannedTransactionExecutionID, executedTransactionId: TransactionID, executionDate: CalendarDay, createdAt: Instant? = nil) {
            self.id = id
            self.executedTransactionId = executedTransactionId
            self.executionDate = executionDate
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case executedTransactionId = "executed_transaction_id"
            case executionDate = "execution_date"
            case createdAt = "created_at"
        }
    }

    public struct PlannedTransactionList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int
        public let offset: Int
        public let items: [OpenAPI.PlannedTransaction]
        public let links: [OpenAPI.Link]

        public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.PlannedTransaction], links: [OpenAPI.Link]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
        }
    }

    public struct PortfolioAssetClassTotals: Codable, Equatable, Sendable {
        public let assetClass: String
        public let holdingCount: Int
        /// Σ currentValue.
        public let totalPortfolioValue: Decimal
        /// Σ totalBuyCost
        public let totalInvested: Decimal
        public let totalGainLoss: Decimal
        public let totalRealizedGain: Decimal
        public let totalUnrealizedGain: Decimal
        public let totalIncome: Decimal
        public let totalDividends: Decimal
        public let totalInKindIncome: Decimal
        public let totalFees: Decimal
        public let totalTaxes: Decimal
        /// Σ feesAndTaxes.
        public let totalFeesAndTaxes: Decimal
        /// Σ (gainLoss − totalIncome).
        public let netReturnExcludingIncome: Decimal
        /// Σ (gainLoss − totalIncome + totalDividends).
        public let netReturnWithDividends: Decimal
        public let totalAppreciation: Decimal
        /// Σ propertyReturn.
        public let totalPropertyReturn: Decimal
        public let totalAccruedInterest: Decimal
        public let totalProjectedAnnualInterest: Decimal
        /// Σ (interestRate × currentValue) / Σ currentValue, in percent; 0 without value.
        public let valueWeightedInterestRate: Decimal
        /// Σ monthlyRent of the holdings that have a rate.
        public let estimatedMonthlyRent: Decimal
        /// Some holding's monthlyRent is null.
        public let monthlyRentRateMissing: Bool
        public let usedFallbackRate: Bool

        public init(assetClass: String, holdingCount: Int, totalPortfolioValue: Decimal, totalInvested: Decimal, totalGainLoss: Decimal, totalRealizedGain: Decimal, totalUnrealizedGain: Decimal, totalIncome: Decimal, totalDividends: Decimal, totalInKindIncome: Decimal, totalFees: Decimal, totalTaxes: Decimal, totalFeesAndTaxes: Decimal, netReturnExcludingIncome: Decimal, netReturnWithDividends: Decimal, totalAppreciation: Decimal, totalPropertyReturn: Decimal, totalAccruedInterest: Decimal, totalProjectedAnnualInterest: Decimal, valueWeightedInterestRate: Decimal, estimatedMonthlyRent: Decimal, monthlyRentRateMissing: Bool, usedFallbackRate: Bool) {
            self.assetClass = assetClass
            self.holdingCount = holdingCount
            self.totalPortfolioValue = totalPortfolioValue
            self.totalInvested = totalInvested
            self.totalGainLoss = totalGainLoss
            self.totalRealizedGain = totalRealizedGain
            self.totalUnrealizedGain = totalUnrealizedGain
            self.totalIncome = totalIncome
            self.totalDividends = totalDividends
            self.totalInKindIncome = totalInKindIncome
            self.totalFees = totalFees
            self.totalTaxes = totalTaxes
            self.totalFeesAndTaxes = totalFeesAndTaxes
            self.netReturnExcludingIncome = netReturnExcludingIncome
            self.netReturnWithDividends = netReturnWithDividends
            self.totalAppreciation = totalAppreciation
            self.totalPropertyReturn = totalPropertyReturn
            self.totalAccruedInterest = totalAccruedInterest
            self.totalProjectedAnnualInterest = totalProjectedAnnualInterest
            self.valueWeightedInterestRate = valueWeightedInterestRate
            self.estimatedMonthlyRent = estimatedMonthlyRent
            self.monthlyRentRateMissing = monthlyRentRateMissing
            self.usedFallbackRate = usedFallbackRate
        }

        enum CodingKeys: String, CodingKey {
            case assetClass = "assetClass"
            case holdingCount = "holdingCount"
            case totalPortfolioValue = "totalPortfolioValue"
            case totalInvested = "totalInvested"
            case totalGainLoss = "totalGainLoss"
            case totalRealizedGain = "totalRealizedGain"
            case totalUnrealizedGain = "totalUnrealizedGain"
            case totalIncome = "totalIncome"
            case totalDividends = "totalDividends"
            case totalInKindIncome = "totalInKindIncome"
            case totalFees = "totalFees"
            case totalTaxes = "totalTaxes"
            case totalFeesAndTaxes = "totalFeesAndTaxes"
            case netReturnExcludingIncome = "netReturnExcludingIncome"
            case netReturnWithDividends = "netReturnWithDividends"
            case totalAppreciation = "totalAppreciation"
            case totalPropertyReturn = "totalPropertyReturn"
            case totalAccruedInterest = "totalAccruedInterest"
            case totalProjectedAnnualInterest = "totalProjectedAnnualInterest"
            case valueWeightedInterestRate = "valueWeightedInterestRate"
            case estimatedMonthlyRent = "estimatedMonthlyRent"
            case monthlyRentRateMissing = "monthlyRentRateMissing"
            case usedFallbackRate = "usedFallbackRate"
        }
    }

    public struct PortfolioAssetGroupTotals: Codable, Equatable, Sendable {
        public let group: Group
        public let assetClasses: [String]
        public let holdingCount: Int
        /// Σ currentValue.
        public let totalPortfolioValue: Decimal
        /// Σ totalBuyCost
        public let totalInvested: Decimal
        public let totalGainLoss: Decimal
        public let totalRealizedGain: Decimal
        public let totalUnrealizedGain: Decimal
        public let totalIncome: Decimal
        public let totalDividends: Decimal
        public let totalInKindIncome: Decimal
        public let totalFees: Decimal
        public let totalTaxes: Decimal
        /// Σ feesAndTaxes.
        public let totalFeesAndTaxes: Decimal
        /// Σ (gainLoss − totalIncome).
        public let netReturnExcludingIncome: Decimal
        /// Σ (gainLoss − totalIncome + totalDividends).
        public let netReturnWithDividends: Decimal
        public let totalAppreciation: Decimal
        /// Σ propertyReturn.
        public let totalPropertyReturn: Decimal
        public let totalAccruedInterest: Decimal
        public let totalProjectedAnnualInterest: Decimal
        /// Σ (interestRate × currentValue) / Σ currentValue, in percent; 0 without value.
        public let valueWeightedInterestRate: Decimal
        /// Σ monthlyRent of the holdings that have a rate.
        public let estimatedMonthlyRent: Decimal
        /// Some holding's monthlyRent is null.
        public let monthlyRentRateMissing: Bool
        public let usedFallbackRate: Bool

        public init(group: Group, assetClasses: [String], holdingCount: Int, totalPortfolioValue: Decimal, totalInvested: Decimal, totalGainLoss: Decimal, totalRealizedGain: Decimal, totalUnrealizedGain: Decimal, totalIncome: Decimal, totalDividends: Decimal, totalInKindIncome: Decimal, totalFees: Decimal, totalTaxes: Decimal, totalFeesAndTaxes: Decimal, netReturnExcludingIncome: Decimal, netReturnWithDividends: Decimal, totalAppreciation: Decimal, totalPropertyReturn: Decimal, totalAccruedInterest: Decimal, totalProjectedAnnualInterest: Decimal, valueWeightedInterestRate: Decimal, estimatedMonthlyRent: Decimal, monthlyRentRateMissing: Bool, usedFallbackRate: Bool) {
            self.group = group
            self.assetClasses = assetClasses
            self.holdingCount = holdingCount
            self.totalPortfolioValue = totalPortfolioValue
            self.totalInvested = totalInvested
            self.totalGainLoss = totalGainLoss
            self.totalRealizedGain = totalRealizedGain
            self.totalUnrealizedGain = totalUnrealizedGain
            self.totalIncome = totalIncome
            self.totalDividends = totalDividends
            self.totalInKindIncome = totalInKindIncome
            self.totalFees = totalFees
            self.totalTaxes = totalTaxes
            self.totalFeesAndTaxes = totalFeesAndTaxes
            self.netReturnExcludingIncome = netReturnExcludingIncome
            self.netReturnWithDividends = netReturnWithDividends
            self.totalAppreciation = totalAppreciation
            self.totalPropertyReturn = totalPropertyReturn
            self.totalAccruedInterest = totalAccruedInterest
            self.totalProjectedAnnualInterest = totalProjectedAnnualInterest
            self.valueWeightedInterestRate = valueWeightedInterestRate
            self.estimatedMonthlyRent = estimatedMonthlyRent
            self.monthlyRentRateMissing = monthlyRentRateMissing
            self.usedFallbackRate = usedFallbackRate
        }

        enum CodingKeys: String, CodingKey {
            case group = "group"
            case assetClasses = "assetClasses"
            case holdingCount = "holdingCount"
            case totalPortfolioValue = "totalPortfolioValue"
            case totalInvested = "totalInvested"
            case totalGainLoss = "totalGainLoss"
            case totalRealizedGain = "totalRealizedGain"
            case totalUnrealizedGain = "totalUnrealizedGain"
            case totalIncome = "totalIncome"
            case totalDividends = "totalDividends"
            case totalInKindIncome = "totalInKindIncome"
            case totalFees = "totalFees"
            case totalTaxes = "totalTaxes"
            case totalFeesAndTaxes = "totalFeesAndTaxes"
            case netReturnExcludingIncome = "netReturnExcludingIncome"
            case netReturnWithDividends = "netReturnWithDividends"
            case totalAppreciation = "totalAppreciation"
            case totalPropertyReturn = "totalPropertyReturn"
            case totalAccruedInterest = "totalAccruedInterest"
            case totalProjectedAnnualInterest = "totalProjectedAnnualInterest"
            case valueWeightedInterestRate = "valueWeightedInterestRate"
            case estimatedMonthlyRent = "estimatedMonthlyRent"
            case monthlyRentRateMissing = "monthlyRentRateMissing"
            case usedFallbackRate = "usedFallbackRate"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Group: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case stocksEtfs
            case crypto
            case metals
            case realEstate
            case savingsBonds
            case unknown(String)

            public static var allKnownCases: [Group] {
                [.stocksEtfs, .crypto, .metals, .realEstate, .savingsBonds]
            }

            public static var allCases: [Group] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "stocks_etfs": self = .stocksEtfs
                case "crypto": self = .crypto
                case "metals": self = .metals
                case "real_estate": self = .realEstate
                case "savings_bonds": self = .savingsBonds
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .stocksEtfs: return "stocks_etfs"
                case .crypto: return "crypto"
                case .metals: return "metals"
                case .realEstate: return "real_estate"
                case .savingsBonds: return "savings_bonds"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioBrokerRetagReceipt: Codable, Equatable, Sendable {
        public let idempotencyKey: String
        public let fromAccountId: AccountID?
        public let toAccountId: AccountID?
        public let transactionIds: [TransactionID]
        public let previousAssignments: [PreviousAssignmentsItem]
        public let selectedCount: Int
        public let changedCount: Int
        public let replayed: Bool

        public init(idempotencyKey: String, fromAccountId: AccountID? = nil, toAccountId: AccountID? = nil, transactionIds: [TransactionID], previousAssignments: [PreviousAssignmentsItem], selectedCount: Int, changedCount: Int, replayed: Bool) {
            self.idempotencyKey = idempotencyKey
            self.fromAccountId = fromAccountId
            self.toAccountId = toAccountId
            self.transactionIds = transactionIds
            self.previousAssignments = previousAssignments
            self.selectedCount = selectedCount
            self.changedCount = changedCount
            self.replayed = replayed
        }

        enum CodingKeys: String, CodingKey {
            case idempotencyKey = "idempotency_key"
            case fromAccountId = "from_account_id"
            case toAccountId = "to_account_id"
            case transactionIds = "transaction_ids"
            case previousAssignments = "previous_assignments"
            case selectedCount = "selected_count"
            case changedCount = "changed_count"
            case replayed = "replayed"
        }

        public struct PreviousAssignmentsItem: Codable, Equatable, Sendable {
            public let transactionId: TransactionID
            public let accountId: AccountID?

            public init(transactionId: TransactionID, accountId: AccountID? = nil) {
                self.transactionId = transactionId
                self.accountId = accountId
            }

            enum CodingKeys: String, CodingKey {
                case transactionId = "transaction_id"
                case accountId = "account_id"
            }
        }
    }

    public struct PortfolioExposure: Codable, Equatable, Sendable {
        public let currency: CurrencyCode
        public let computedAt: Instant
        public let totalValue: Decimal
        public let uncoveredValue: Decimal
        public let uncoveredWeightPercent: Decimal
        public let coveredCashValue: Decimal
        public let coveredCashWeightPercent: Decimal
        public let fundSources: [OpenAPI.PortfolioExposureFundSource]
        public let issuer: OpenAPI.PortfolioExposureDimension
        public let sector: OpenAPI.PortfolioExposureDimension
        public let issuerCountry: OpenAPI.PortfolioExposureDimension
        public let warnings: [JSONValue]
        public let scopeNotes: [String]

        public init(currency: CurrencyCode, computedAt: Instant, totalValue: Decimal, uncoveredValue: Decimal, uncoveredWeightPercent: Decimal, coveredCashValue: Decimal, coveredCashWeightPercent: Decimal, fundSources: [OpenAPI.PortfolioExposureFundSource], issuer: OpenAPI.PortfolioExposureDimension, sector: OpenAPI.PortfolioExposureDimension, issuerCountry: OpenAPI.PortfolioExposureDimension, warnings: [JSONValue], scopeNotes: [String]) {
            self.currency = currency
            self.computedAt = computedAt
            self.totalValue = totalValue
            self.uncoveredValue = uncoveredValue
            self.uncoveredWeightPercent = uncoveredWeightPercent
            self.coveredCashValue = coveredCashValue
            self.coveredCashWeightPercent = coveredCashWeightPercent
            self.fundSources = fundSources
            self.issuer = issuer
            self.sector = sector
            self.issuerCountry = issuerCountry
            self.warnings = warnings
            self.scopeNotes = scopeNotes
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case computedAt = "computedAt"
            case totalValue = "totalValue"
            case uncoveredValue = "uncoveredValue"
            case uncoveredWeightPercent = "uncoveredWeightPercent"
            case coveredCashValue = "coveredCashValue"
            case coveredCashWeightPercent = "coveredCashWeightPercent"
            case fundSources = "fundSources"
            case issuer = "issuer"
            case sector = "sector"
            case issuerCountry = "issuerCountry"
            case warnings = "warnings"
            case scopeNotes = "scopeNotes"
        }
    }

    public struct PortfolioExposureBundle: Codable, Equatable, Sendable {
        public let classifications: [OpenAPI.PortfolioExposureClassification]
        public let fundDocuments: [FundDocumentsItem]

        public init(classifications: [OpenAPI.PortfolioExposureClassification], fundDocuments: [FundDocumentsItem]) {
            self.classifications = classifications
            self.fundDocuments = fundDocuments
        }

        enum CodingKeys: String, CodingKey {
            case classifications = "classifications"
            case fundDocuments = "fundDocuments"
        }

        public struct FundDocumentsItem: Codable, Equatable, Sendable {
            public let investmentId: InvestmentID
            public let shareClassIdentifier: OpenAPI.PortfolioSecurityIdentifier
            public let document: OpenAPI.FundHoldingsDocument

            public init(investmentId: InvestmentID, shareClassIdentifier: OpenAPI.PortfolioSecurityIdentifier, document: OpenAPI.FundHoldingsDocument) {
                self.investmentId = investmentId
                self.shareClassIdentifier = shareClassIdentifier
                self.document = document
            }

            enum CodingKeys: String, CodingKey {
                case investmentId = "investmentId"
                case shareClassIdentifier = "shareClassIdentifier"
                case document = "document"
            }
        }
    }

    /// Exactly one of investmentId or identifier must be present.
    public struct PortfolioExposureClassification: Codable, Equatable, Sendable {
        public let investmentId: InvestmentID?
        public let identifier: OpenAPI.PortfolioSecurityIdentifier?
        public let issuerId: String
        public let issuerName: String
        public let sector: String?
        public let issuerCountryCode: String?
        public let sourceLabel: String

        public init(investmentId: InvestmentID? = nil, identifier: OpenAPI.PortfolioSecurityIdentifier? = nil, issuerId: String, issuerName: String, sector: String? = nil, issuerCountryCode: String? = nil, sourceLabel: String) {
            self.investmentId = investmentId
            self.identifier = identifier
            self.issuerId = issuerId
            self.issuerName = issuerName
            self.sector = sector
            self.issuerCountryCode = issuerCountryCode
            self.sourceLabel = sourceLabel
        }

        enum CodingKeys: String, CodingKey {
            case investmentId = "investmentId"
            case identifier = "identifier"
            case issuerId = "issuerId"
            case issuerName = "issuerName"
            case sector = "sector"
            case issuerCountryCode = "issuerCountryCode"
            case sourceLabel = "sourceLabel"
        }
    }

    public struct PortfolioExposureClassifications: Codable, Equatable, Sendable {
        public let items: [ItemsItem]
        public let issuers: [IssuersItem]
        public let sectors: [String]

        public init(items: [ItemsItem], issuers: [IssuersItem], sectors: [String]) {
            self.items = items
            self.issuers = issuers
            self.sectors = sectors
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case issuers = "issuers"
            case sectors = "sectors"
        }

        public struct ItemsItem: Codable, Equatable, Sendable {
            public let investmentId: InvestmentID
            public let name: String
            public let symbol: String?
            public let assetClass: String
            public let hasFundDocument: Bool
            public let classification: Classification?

            public init(investmentId: InvestmentID, name: String, symbol: String? = nil, assetClass: String, hasFundDocument: Bool, classification: Classification? = nil) {
                self.investmentId = investmentId
                self.name = name
                self.symbol = symbol
                self.assetClass = assetClass
                self.hasFundDocument = hasFundDocument
                self.classification = classification
            }

            enum CodingKeys: String, CodingKey {
                case investmentId = "investmentId"
                case name = "name"
                case symbol = "symbol"
                case assetClass = "assetClass"
                case hasFundDocument = "hasFundDocument"
                case classification = "classification"
            }

            public struct Classification: Codable, Equatable, Sendable {
                public let issuerId: String
                public let issuerName: String
                public let sector: String?
                public let issuerCountryCode: String?
                public let origin: Origin
                public let sourceLabel: String
                public let updatedAt: Instant

                public init(issuerId: String, issuerName: String, sector: String? = nil, issuerCountryCode: String? = nil, origin: Origin, sourceLabel: String, updatedAt: Instant) {
                    self.issuerId = issuerId
                    self.issuerName = issuerName
                    self.sector = sector
                    self.issuerCountryCode = issuerCountryCode
                    self.origin = origin
                    self.sourceLabel = sourceLabel
                    self.updatedAt = updatedAt
                }

                enum CodingKeys: String, CodingKey {
                    case issuerId = "issuerId"
                    case issuerName = "issuerName"
                    case sector = "sector"
                    case issuerCountryCode = "issuerCountryCode"
                    case origin = "origin"
                    case sourceLabel = "sourceLabel"
                    case updatedAt = "updatedAt"
                }

                /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
                public enum Origin: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                    case `import`
                    case manual
                    case unknown(String)

                    public static var allKnownCases: [Origin] {
                        [.`import`, .manual]
                    }

                    public static var allCases: [Origin] { allKnownCases }

                    public init(rawValue: String) {
                        switch rawValue {
                        case "import": self = .`import`
                        case "manual": self = .manual
                        default: self = .unknown(rawValue)
                        }
                    }

                    public var rawValue: String {
                        switch self {
                        case .`import`: return "import"
                        case .manual: return "manual"
                        case .unknown(let value): return value
                        }
                    }

                    public init(from decoder: any Decoder) throws {
                        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                    }

                    public func encode(to encoder: any Encoder) throws {
                        var container = encoder.singleValueContainer()
                        try container.encode(rawValue)
                    }
                }
            }
        }

        public struct IssuersItem: Codable, Equatable, Sendable {
            public let issuerId: String
            public let issuerName: String

            public init(issuerId: String, issuerName: String) {
                self.issuerId = issuerId
                self.issuerName = issuerName
            }

            enum CodingKeys: String, CodingKey {
                case issuerId = "issuerId"
                case issuerName = "issuerName"
            }
        }
    }

    public struct PortfolioExposureContribution: Codable, Equatable, Sendable {
        public let sourceType: SourceType
        public let investmentId: InvestmentID
        public let investmentName: String
        public let sourceFundName: String?
        public let amount: Decimal
        public let sourceAsOfDate: CalendarDay?
        public let stale: Bool

        public init(sourceType: SourceType, investmentId: InvestmentID, investmentName: String, sourceFundName: String? = nil, amount: Decimal, sourceAsOfDate: CalendarDay? = nil, stale: Bool) {
            self.sourceType = sourceType
            self.investmentId = investmentId
            self.investmentName = investmentName
            self.sourceFundName = sourceFundName
            self.amount = amount
            self.sourceAsOfDate = sourceAsOfDate
            self.stale = stale
        }

        enum CodingKeys: String, CodingKey {
            case sourceType = "sourceType"
            case investmentId = "investmentId"
            case investmentName = "investmentName"
            case sourceFundName = "sourceFundName"
            case amount = "amount"
            case sourceAsOfDate = "sourceAsOfDate"
            case stale = "stale"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum SourceType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case direct
            case fund
            case unknown(String)

            public static var allKnownCases: [SourceType] {
                [.direct, .fund]
            }

            public static var allCases: [SourceType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "direct": self = .direct
                case "fund": self = .fund
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .direct: return "direct"
                case .fund: return "fund"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioExposureDimension: Codable, Equatable, Sendable {
        public let rows: [RowsItem]
        public let classifiedValue: Decimal
        public let classifiedWeightPercent: Decimal
        public let unclassifiedValue: Decimal
        public let unclassifiedWeightPercent: Decimal

        public init(rows: [RowsItem], classifiedValue: Decimal, classifiedWeightPercent: Decimal, unclassifiedValue: Decimal, unclassifiedWeightPercent: Decimal) {
            self.rows = rows
            self.classifiedValue = classifiedValue
            self.classifiedWeightPercent = classifiedWeightPercent
            self.unclassifiedValue = unclassifiedValue
            self.unclassifiedWeightPercent = unclassifiedWeightPercent
        }

        enum CodingKeys: String, CodingKey {
            case rows = "rows"
            case classifiedValue = "classifiedValue"
            case classifiedWeightPercent = "classifiedWeightPercent"
            case unclassifiedValue = "unclassifiedValue"
            case unclassifiedWeightPercent = "unclassifiedWeightPercent"
        }

        public struct RowsItem: Codable, Equatable, Sendable {
            public let id: String
            public let label: String
            public let amount: Decimal
            public let weightPercent: Decimal
            public let contributions: [OpenAPI.PortfolioExposureContribution]

            public init(id: String, label: String, amount: Decimal, weightPercent: Decimal, contributions: [OpenAPI.PortfolioExposureContribution]) {
                self.id = id
                self.label = label
                self.amount = amount
                self.weightPercent = weightPercent
                self.contributions = contributions
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
                case label = "label"
                case amount = "amount"
                case weightPercent = "weightPercent"
                case contributions = "contributions"
            }
        }
    }

    public struct PortfolioExposureFundSource: Codable, Equatable, Sendable {
        public let investmentId: InvestmentID
        public let investmentName: String
        public let asOfDate: CalendarDay
        public let evaluatedAt: CalendarDay
        public let ageDays: Int
        public let maximumAgeDays: Int
        public let stale: Bool
        public let coverageStatus: CoverageStatus

        public init(investmentId: InvestmentID, investmentName: String, asOfDate: CalendarDay, evaluatedAt: CalendarDay, ageDays: Int, maximumAgeDays: Int, stale: Bool, coverageStatus: CoverageStatus) {
            self.investmentId = investmentId
            self.investmentName = investmentName
            self.asOfDate = asOfDate
            self.evaluatedAt = evaluatedAt
            self.ageDays = ageDays
            self.maximumAgeDays = maximumAgeDays
            self.stale = stale
            self.coverageStatus = coverageStatus
        }

        enum CodingKeys: String, CodingKey {
            case investmentId = "investmentId"
            case investmentName = "investmentName"
            case asOfDate = "asOfDate"
            case evaluatedAt = "evaluatedAt"
            case ageDays = "ageDays"
            case maximumAgeDays = "maximumAgeDays"
            case stale = "stale"
            case coverageStatus = "coverageStatus"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum CoverageStatus: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case complete
            case partial
            case unknown(String)

            public static var allKnownCases: [CoverageStatus] {
                [.complete, .partial]
            }

            public static var allCases: [CoverageStatus] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "complete": self = .complete
                case "partial": self = .partial
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .complete: return "complete"
                case .partial: return "partial"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioImportBatch: Codable, Equatable, Sendable {
        public let id: PortfolioImportBatchID
        public let adapterName: String
        public let sourceFilename: String?
        public let sourceSizeBytes: Int?
        /// Brokerage account the batch imports into (ADR-095); null when unassigned.
        public let accountId: AccountID?
        public let status: Status
        public let rowsTotal: Int
        public let rowsImported: Int
        public let rowsDuplicate: Int
        public let rowsError: Int
        public let errorSummary: String?
        public let startedAt: Instant
        public let completedAt: Instant?

        public init(id: PortfolioImportBatchID, adapterName: String, sourceFilename: String? = nil, sourceSizeBytes: Int? = nil, accountId: AccountID? = nil, status: Status, rowsTotal: Int, rowsImported: Int, rowsDuplicate: Int, rowsError: Int, errorSummary: String? = nil, startedAt: Instant, completedAt: Instant? = nil) {
            self.id = id
            self.adapterName = adapterName
            self.sourceFilename = sourceFilename
            self.sourceSizeBytes = sourceSizeBytes
            self.accountId = accountId
            self.status = status
            self.rowsTotal = rowsTotal
            self.rowsImported = rowsImported
            self.rowsDuplicate = rowsDuplicate
            self.rowsError = rowsError
            self.errorSummary = errorSummary
            self.startedAt = startedAt
            self.completedAt = completedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case adapterName = "adapter_name"
            case sourceFilename = "source_filename"
            case sourceSizeBytes = "source_size_bytes"
            case accountId = "account_id"
            case status = "status"
            case rowsTotal = "rows_total"
            case rowsImported = "rows_imported"
            case rowsDuplicate = "rows_duplicate"
            case rowsError = "rows_error"
            case errorSummary = "error_summary"
            case startedAt = "started_at"
            case completedAt = "completed_at"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case pending
            case staging
            case validating
            case matching
            case committing
            case complete
            case completeWithErrors
            case failed
            case aborted
            case awaitingReview
            case unknown(String)

            public static var allKnownCases: [Status] {
                [.pending, .staging, .validating, .matching, .committing, .complete, .completeWithErrors, .failed, .aborted, .awaitingReview]
            }

            public static var allCases: [Status] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "pending": self = .pending
                case "staging": self = .staging
                case "validating": self = .validating
                case "matching": self = .matching
                case "committing": self = .committing
                case "complete": self = .complete
                case "complete_with_errors": self = .completeWithErrors
                case "failed": self = .failed
                case "aborted": self = .aborted
                case "awaiting_review": self = .awaitingReview
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .pending: return "pending"
                case .staging: return "staging"
                case .validating: return "validating"
                case .matching: return "matching"
                case .committing: return "committing"
                case .complete: return "complete"
                case .completeWithErrors: return "complete_with_errors"
                case .failed: return "failed"
                case .aborted: return "aborted"
                case .awaitingReview: return "awaiting_review"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioImportPreviewData: Codable, Equatable, Sendable {
        public let batchId: PortfolioImportBatchNumericID
        public let accountId: AccountID?
        public let accountName: String?
        /// True only when account_id still names an active portfolio account.
        public let accountValid: Bool
        public let groups: [JSONValue]
        public let totals: [String: Int]

        public init(batchId: PortfolioImportBatchNumericID, accountId: AccountID? = nil, accountName: String? = nil, accountValid: Bool, groups: [JSONValue], totals: [String: Int]) {
            self.batchId = batchId
            self.accountId = accountId
            self.accountName = accountName
            self.accountValid = accountValid
            self.groups = groups
            self.totals = totals
        }

        enum CodingKeys: String, CodingKey {
            case batchId = "batch_id"
            case accountId = "account_id"
            case accountName = "account_name"
            case accountValid = "account_valid"
            case groups = "groups"
            case totals = "totals"
        }
    }

    public struct PortfolioImportPreviewEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.PortfolioImportPreviewData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.PortfolioImportPreviewData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct PortfolioImportReconciliationCommitResult: Codable, Equatable, Sendable {
        /// Newly recorded transactions, including in-kind income recorded with the included_in_units
        /// role.
        public let imported: Int
        /// Source rows settled as already recorded. Adopted rows are counted only in adopted, so
        /// imported, duplicates and adopted are disjoint.
        public let duplicates: Int
        public let adopted: Int
        public let errors: Int
        public let batches: [BatchesItem]

        public init(imported: Int, duplicates: Int, adopted: Int, errors: Int, batches: [BatchesItem]) {
            self.imported = imported
            self.duplicates = duplicates
            self.adopted = adopted
            self.errors = errors
            self.batches = batches
        }

        enum CodingKeys: String, CodingKey {
            case imported = "imported"
            case duplicates = "duplicates"
            case adopted = "adopted"
            case errors = "errors"
            case batches = "batches"
        }

        public struct BatchesItem: Codable, Equatable, Sendable {
            /// Newly recorded transactions, including in-kind income recorded with the included_in_units
            /// role.
            public let imported: Int
            /// Source rows settled as already recorded. Adopted rows are counted only in adopted, so
            /// imported, duplicates and adopted are disjoint.
            public let duplicates: Int
            public let adopted: Int
            public let errors: Int
            public let batchId: PortfolioImportBatchNumericID

            public init(imported: Int, duplicates: Int, adopted: Int, errors: Int, batchId: PortfolioImportBatchNumericID) {
                self.imported = imported
                self.duplicates = duplicates
                self.adopted = adopted
                self.errors = errors
                self.batchId = batchId
            }

            enum CodingKeys: String, CodingKey {
                case imported = "imported"
                case duplicates = "duplicates"
                case adopted = "adopted"
                case errors = "errors"
                case batchId = "batch_id"
            }
        }
    }

    public struct PortfolioImportReconciliationPlan: Codable, Equatable, Sendable {
        public let batchIds: [PortfolioImportBatchNumericID]
        public let adoptPolicy: AdoptPolicy?
        public let batchPolicies: [BatchPoliciesItem]
        /// The applied row_choices, sorted by batch and row.
        public let rowChoices: [RowChoicesItem]
        public let ready: Bool
        /// One reviewed outcome per selected staged row: insert, adopt, duplicate, duplicate_source,
        /// cash, transfer, adjustment, internal_annotation, settled, blocked or policy_required.
        /// In-kind income is an insert whose source carries income_recognition_role=included_in_units.
        /// Rows that another export of the same broker history records carry crossFormat=true:
        /// duplicate_source names the selected twin row, duplicate names the existing transaction, and
        /// an adopt with cash=true corrects or adopts an existing brokerage cash transaction (an IBKR
        /// CSV movement to the funding workbook's own currency, or a manual entry with the same signed
        /// amount and currency within seven days). A near match the owner paired by choosing
        /// prefer_source carries policy=prefer_source on its duplicate or duplicate_source. A cash row
        /// whose identity the cash ledger already holds is a duplicate with cash=true, as commit
        /// settles it.
        public let actions: [ActionsItem]
        /// Rows that cannot be imported yet, each with a reason. Cross-format reasons are
        /// cross_format_source_conflict (the other export or an edited ledger row disagrees),
        /// ambiguous_funding_history and ambiguous_cash_history (more than one candidate could be the
        /// same movement), funding_date_mismatch (an IBKR CSV deposit or withdrawal matches a funding
        /// workbook movement in type, account and value, but its date is up to ten days outside the
        /// request and completion window), funding_date_ambiguous (several such IBKR look-alikes that
        /// cannot be matched one to one; clears only on the row_choices answer keep_both),
        /// cross_format_identity_missing (an otherwise identical Saxo CSV and XLSX row without a
        /// booking record id on one side) and cross_format_identity_ambiguous (several such Saxo
        /// look-alikes that cannot be matched one to one; clears only on the row_choices answer
        /// keep_both). funding_date_mismatch and cross_format_identity_missing clear on prefer_source
        /// (one event) or on row_choices (same_transaction records the pair once, keep_both keeps
        /// both); preserve_existing leaves them blocked. A per-row answer outranks the statement
        /// policy, and answers that disagree across a pair leave it blocked.
        /// existing_assigned_or_imported_history (a same-size trade within seven days that this account
        /// already holds, without a differing source id of the same specialized export format) and
        /// ambiguous_history clear on row_choices. Nothing in a blocked plan is written.
        public let blockers: [JSONValue]
        /// Counts of actions in this plan by action kind.
        public let summary: [String: Int]

        public init(batchIds: [PortfolioImportBatchNumericID], adoptPolicy: AdoptPolicy? = nil, batchPolicies: [BatchPoliciesItem], rowChoices: [RowChoicesItem], ready: Bool, actions: [ActionsItem], blockers: [JSONValue], summary: [String: Int]) {
            self.batchIds = batchIds
            self.adoptPolicy = adoptPolicy
            self.batchPolicies = batchPolicies
            self.rowChoices = rowChoices
            self.ready = ready
            self.actions = actions
            self.blockers = blockers
            self.summary = summary
        }

        enum CodingKeys: String, CodingKey {
            case batchIds = "batchIds"
            case adoptPolicy = "adoptPolicy"
            case batchPolicies = "batchPolicies"
            case rowChoices = "rowChoices"
            case ready = "ready"
            case actions = "actions"
            case blockers = "blockers"
            case summary = "summary"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum AdoptPolicy: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case preserveExisting
            case preferSource
            case unknown(String)

            public static var allKnownCases: [AdoptPolicy] {
                [.preserveExisting, .preferSource]
            }

            public static var allCases: [AdoptPolicy] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "preserve_existing": self = .preserveExisting
                case "prefer_source": self = .preferSource
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .preserveExisting: return "preserve_existing"
                case .preferSource: return "prefer_source"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct BatchPoliciesItem: Codable, Equatable, Sendable {
            public let batchId: PortfolioImportBatchNumericID
            public let adoptPolicy: AdoptPolicy

            public init(batchId: PortfolioImportBatchNumericID, adoptPolicy: AdoptPolicy) {
                self.batchId = batchId
                self.adoptPolicy = adoptPolicy
            }

            enum CodingKeys: String, CodingKey {
                case batchId = "batchId"
                case adoptPolicy = "adoptPolicy"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum AdoptPolicy: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case preserveExisting
                case preferSource
                case unknown(String)

                public static var allKnownCases: [AdoptPolicy] {
                    [.preserveExisting, .preferSource]
                }

                public static var allCases: [AdoptPolicy] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "preserve_existing": self = .preserveExisting
                    case "prefer_source": self = .preferSource
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .preserveExisting: return "preserve_existing"
                    case .preferSource: return "prefer_source"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct RowChoicesItem: Codable, Equatable, Sendable {
            public let batchId: PortfolioImportBatchNumericID
            public let rowId: PortfolioImportRowID
            public let choice: Choice

            public init(batchId: PortfolioImportBatchNumericID, rowId: PortfolioImportRowID, choice: Choice) {
                self.batchId = batchId
                self.rowId = rowId
                self.choice = choice
            }

            enum CodingKeys: String, CodingKey {
                case batchId = "batchId"
                case rowId = "rowId"
                case choice = "choice"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Choice: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case keepBoth
                case sameTransaction
                case unknown(String)

                public static var allKnownCases: [Choice] {
                    [.keepBoth, .sameTransaction]
                }

                public static var allCases: [Choice] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "keep_both": self = .keepBoth
                    case "same_transaction": self = .sameTransaction
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .keepBoth: return "keep_both"
                    case .sameTransaction: return "same_transaction"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct ActionsItem: Codable, Equatable, Sendable {
            public let batchId: PortfolioImportBatchNumericID
            public let rowId: PortfolioImportRowID
            public let rowOrdinal: Int
            public let action: String
            public let investmentId: InvestmentID?
            /// Existing canonical transaction for an adoption or an owned duplicate.
            public let existingTransactionId: TransactionID?
            /// Settled against another export of the same broker history or a manual cash entry.
            public let crossFormat: Bool?
            /// The existing transaction is brokerage cash, not a portfolio transaction.
            public let cash: Bool?
            /// For duplicate_source, the selected staged row that records the same event.
            public let duplicateOfRowId: PortfolioImportRowID?

            public init(batchId: PortfolioImportBatchNumericID, rowId: PortfolioImportRowID, rowOrdinal: Int, action: String, investmentId: InvestmentID? = nil, existingTransactionId: TransactionID? = nil, crossFormat: Bool? = nil, cash: Bool? = nil, duplicateOfRowId: PortfolioImportRowID? = nil) {
                self.batchId = batchId
                self.rowId = rowId
                self.rowOrdinal = rowOrdinal
                self.action = action
                self.investmentId = investmentId
                self.existingTransactionId = existingTransactionId
                self.crossFormat = crossFormat
                self.cash = cash
                self.duplicateOfRowId = duplicateOfRowId
            }

            enum CodingKeys: String, CodingKey {
                case batchId = "batchId"
                case rowId = "rowId"
                case rowOrdinal = "rowOrdinal"
                case action = "action"
                case investmentId = "investmentId"
                case existingTransactionId = "existingTransactionId"
                case crossFormat = "crossFormat"
                case cash = "cash"
                case duplicateOfRowId = "duplicateOfRowId"
            }
        }
    }

    /// Shared preview and commit body. Unknown fields, including the removed reconciliation_scope,
    /// cash_funding_policy and expected_plan_fingerprint, are rejected with 400.
    public struct PortfolioImportReconciliationRequest: Codable, Equatable, Sendable {
        public let batchIds: [PortfolioImportBatchNumericID]
        /// Preserve recorded facts, or use proven source facts while preserving known original transfer
        /// basis.
        public let adoptPolicy: AdoptPolicy?
        /// Explicit per-batch overrides of adopt_policy. Each selected batch may occur at most once;
        /// IDs outside batch_ids reject.
        public let batchPolicies: [BatchPoliciesItem]?
        /// The owner's answer for staged rows that resemble an existing transaction on the same account
        /// (existing_assigned_or_imported_history or ambiguous_history), a Saxo row without a booking
        /// record id (cross_format_identity_missing, cross_format_identity_ambiguous), or an IBKR
        /// funding movement dated just outside its workbook twin's window (funding_date_mismatch,
        /// funding_date_ambiguous). keep_both records the row as a new transaction; same_transaction
        /// settles it as a duplicate of its single existing candidate, Saxo twin or IBKR funding twin.
        /// Each row may occur at most once; a row outside the selected batches rejects with 400.
        public let rowChoices: [RowChoicesItem]?

        public init(batchIds: [PortfolioImportBatchNumericID], adoptPolicy: AdoptPolicy? = nil, batchPolicies: [BatchPoliciesItem]? = nil, rowChoices: [RowChoicesItem]? = nil) {
            self.batchIds = batchIds
            self.adoptPolicy = adoptPolicy
            self.batchPolicies = batchPolicies
            self.rowChoices = rowChoices
        }

        enum CodingKeys: String, CodingKey {
            case batchIds = "batch_ids"
            case adoptPolicy = "adopt_policy"
            case batchPolicies = "batch_policies"
            case rowChoices = "row_choices"
        }

        /// Preserve recorded facts, or use proven source facts while preserving known original transfer
        /// basis.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum AdoptPolicy: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case preserveExisting
            case preferSource
            case unknown(String)

            public static var allKnownCases: [AdoptPolicy] {
                [.preserveExisting, .preferSource]
            }

            public static var allCases: [AdoptPolicy] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "preserve_existing": self = .preserveExisting
                case "prefer_source": self = .preferSource
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .preserveExisting: return "preserve_existing"
                case .preferSource: return "prefer_source"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct BatchPoliciesItem: Codable, Equatable, Sendable {
            public let batchId: PortfolioImportBatchNumericID
            public let adoptPolicy: AdoptPolicy

            public init(batchId: PortfolioImportBatchNumericID, adoptPolicy: AdoptPolicy) {
                self.batchId = batchId
                self.adoptPolicy = adoptPolicy
            }

            enum CodingKeys: String, CodingKey {
                case batchId = "batch_id"
                case adoptPolicy = "adopt_policy"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum AdoptPolicy: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case preserveExisting
                case preferSource
                case unknown(String)

                public static var allKnownCases: [AdoptPolicy] {
                    [.preserveExisting, .preferSource]
                }

                public static var allCases: [AdoptPolicy] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "preserve_existing": self = .preserveExisting
                    case "prefer_source": self = .preferSource
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .preserveExisting: return "preserve_existing"
                    case .preferSource: return "prefer_source"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }

        public struct RowChoicesItem: Codable, Equatable, Sendable {
            public let batchId: PortfolioImportBatchNumericID
            public let rowId: PortfolioImportRowID
            public let choice: Choice

            public init(batchId: PortfolioImportBatchNumericID, rowId: PortfolioImportRowID, choice: Choice) {
                self.batchId = batchId
                self.rowId = rowId
                self.choice = choice
            }

            enum CodingKeys: String, CodingKey {
                case batchId = "batch_id"
                case rowId = "row_id"
                case choice = "choice"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Choice: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case keepBoth
                case sameTransaction
                case unknown(String)

                public static var allKnownCases: [Choice] {
                    [.keepBoth, .sameTransaction]
                }

                public static var allCases: [Choice] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "keep_both": self = .keepBoth
                    case "same_transaction": self = .sameTransaction
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .keepBoth: return "keep_both"
                    case .sameTransaction: return "same_transaction"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    /// Investments may appear once across set and clear. Set rows become manual and imports skip them;
    /// cleared rows are deleted.
    public struct PortfolioManualClassificationChanges: Codable, Equatable, Sendable {
        public let set: [SetItem]?
        public let clear: [Int]?

        public init(set: [SetItem]? = nil, clear: [Int]? = nil) {
            self.set = set
            self.clear = clear
        }

        enum CodingKeys: String, CodingKey {
            case set = "set"
            case clear = "clear"
        }

        public struct SetItem: Codable, Equatable, Sendable {
            public let investmentId: InvestmentID
            public let issuerName: String
            public let sector: String?
            public let issuerCountryCode: String?

            public init(investmentId: InvestmentID, issuerName: String, sector: String? = nil, issuerCountryCode: String? = nil) {
                self.investmentId = investmentId
                self.issuerName = issuerName
                self.sector = sector
                self.issuerCountryCode = issuerCountryCode
            }

            enum CodingKeys: String, CodingKey {
                case investmentId = "investmentId"
                case issuerName = "issuerName"
                case sector = "sector"
                case issuerCountryCode = "issuerCountryCode"
            }
        }
    }

    public struct PortfolioParserConfig: Codable, Equatable, Sendable {
        public let id: PortfolioParserConfigID
        public let name: String
        public let config: Config
        public let createdAt: Instant?
        public let updatedAt: Instant?

        public init(id: PortfolioParserConfigID, name: String, config: Config, createdAt: Instant? = nil, updatedAt: Instant? = nil) {
            self.id = id
            self.name = name
            self.config = config
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case config = "config"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }

        public struct Config: Codable, Equatable, Sendable {
            /// Optional active portfolio account used as the file-level broker destination.
            public let accountId: AccountID?
            /// Optional custody account receiving asset withdrawals.
            public let transferDestinationAccountId: AccountID?
            /// Optional custody account supplying incoming asset returns.
            public let transferOriginAccountId: AccountID?
            /// Optional explicit known-zero basis policy for Kinesis yield unit receipts and reversals.
            public let yieldBasisPolicy: YieldBasisPolicy?

            public init(accountId: AccountID? = nil, transferDestinationAccountId: AccountID? = nil, transferOriginAccountId: AccountID? = nil, yieldBasisPolicy: YieldBasisPolicy? = nil) {
                self.accountId = accountId
                self.transferDestinationAccountId = transferDestinationAccountId
                self.transferOriginAccountId = transferOriginAccountId
                self.yieldBasisPolicy = yieldBasisPolicy
            }

            enum CodingKeys: String, CodingKey {
                case accountId = "accountId"
                case transferDestinationAccountId = "transferDestinationAccountId"
                case transferOriginAccountId = "transferOriginAccountId"
                case yieldBasisPolicy = "yieldBasisPolicy"
            }

            /// Optional explicit known-zero basis policy for Kinesis yield unit receipts and reversals.
            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum YieldBasisPolicy: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case zero
                case unknown(String)

                public static var allKnownCases: [YieldBasisPolicy] {
                    [.zero]
                }

                public static var allCases: [YieldBasisPolicy] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "zero": self = .zero
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .zero: return "zero"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    public struct PortfolioSecurityIdentifier: Codable, Equatable, Sendable {
        public let type: PortfolioSecurityIdentifierType
        public let value: String
        /// Allowed only for ticker identifiers.
        public let exchange: String?

        public init(type: PortfolioSecurityIdentifierType, value: String, exchange: String? = nil) {
            self.type = type
            self.value = value
            self.exchange = exchange
        }

        enum CodingKeys: String, CodingKey {
            case type = "type"
            case value = "value"
            case exchange = "exchange"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PortfolioSecurityIdentifierType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case isin
            case ticker
            case sedol
            case cusip
            case lei
            case proprietary
            case unknown(String)

            public static var allKnownCases: [PortfolioSecurityIdentifierType] {
                [.isin, .ticker, .sedol, .cusip, .lei, .proprietary]
            }

            public static var allCases: [PortfolioSecurityIdentifierType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "isin": self = .isin
                case "ticker": self = .ticker
                case "sedol": self = .sedol
                case "cusip": self = .cusip
                case "lei": self = .lei
                case "proprietary": self = .proprietary
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .isin: return "isin"
                case .ticker: return "ticker"
                case .sedol: return "sedol"
                case .cusip: return "cusip"
                case .lei: return "lei"
                case .proprietary: return "proprietary"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioSummaryAccountTotals: Codable, Equatable, Sendable {
        public let accountId: AccountID?
        /// Stable machine-readable identity for accountless contributions.
        public let assignment: Assignment
        public let oversold: Bool
        public let currentValue: Decimal
        public let totalInvested: Decimal
        public let realizedGain: Decimal
        public let unrealizedGain: Decimal
        public let gainLoss: Decimal

        public init(accountId: AccountID? = nil, assignment: Assignment, oversold: Bool, currentValue: Decimal, totalInvested: Decimal, realizedGain: Decimal, unrealizedGain: Decimal, gainLoss: Decimal) {
            self.accountId = accountId
            self.assignment = assignment
            self.oversold = oversold
            self.currentValue = currentValue
            self.totalInvested = totalInvested
            self.realizedGain = realizedGain
            self.unrealizedGain = unrealizedGain
            self.gainLoss = gainLoss
        }

        enum CodingKeys: String, CodingKey {
            case accountId = "account_id"
            case assignment = "assignment"
            case oversold = "oversold"
            case currentValue = "currentValue"
            case totalInvested = "totalInvested"
            case realizedGain = "realizedGain"
            case unrealizedGain = "unrealizedGain"
            case gainLoss = "gainLoss"
        }

        /// Stable machine-readable identity for accountless contributions.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Assignment: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case account
            case unassigned
            case unknown(String)

            public static var allKnownCases: [Assignment] {
                [.account, .unassigned]
            }

            public static var allCases: [Assignment] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "account": self = .account
                case "unassigned": self = .unassigned
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .account: return "account"
                case .unassigned: return "unassigned"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioSummaryByAccountItem: Codable, Equatable, Sendable {
        public let accountId: AccountID?
        /// Stable machine-readable identity for accountless contributions.
        public let assignment: Assignment
        /// Lot-bearing position result or standalone income/adjustment partition.
        public let contributionKind: ContributionKind
        public let oversold: Bool
        public let currentValue: Decimal
        public let totalInvested: Decimal
        public let realizedGain: Decimal
        public let unrealizedGain: Decimal
        public let gainLoss: Decimal

        public init(accountId: AccountID? = nil, assignment: Assignment, contributionKind: ContributionKind, oversold: Bool, currentValue: Decimal, totalInvested: Decimal, realizedGain: Decimal, unrealizedGain: Decimal, gainLoss: Decimal) {
            self.accountId = accountId
            self.assignment = assignment
            self.contributionKind = contributionKind
            self.oversold = oversold
            self.currentValue = currentValue
            self.totalInvested = totalInvested
            self.realizedGain = realizedGain
            self.unrealizedGain = unrealizedGain
            self.gainLoss = gainLoss
        }

        enum CodingKeys: String, CodingKey {
            case accountId = "account_id"
            case assignment = "assignment"
            case contributionKind = "contribution_kind"
            case oversold = "oversold"
            case currentValue = "currentValue"
            case totalInvested = "totalInvested"
            case realizedGain = "realizedGain"
            case unrealizedGain = "unrealizedGain"
            case gainLoss = "gainLoss"
        }

        /// Stable machine-readable identity for accountless contributions.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Assignment: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case account
            case unassigned
            case unknown(String)

            public static var allKnownCases: [Assignment] {
                [.account, .unassigned]
            }

            public static var allCases: [Assignment] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "account": self = .account
                case "unassigned": self = .unassigned
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .account: return "account"
                case .unassigned: return "unassigned"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// Lot-bearing position result or standalone income/adjustment partition.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ContributionKind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case position
            case nonPosition
            case unknown(String)

            public static var allKnownCases: [ContributionKind] {
                [.position, .nonPosition]
            }

            public static var allCases: [ContributionKind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "position": self = .position
                case "non_position": self = .nonPosition
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .position: return "position"
                case .nonPosition: return "non_position"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioSummaryData: Codable, Equatable, Sendable {
        public let currency: CurrencyCode
        public let computedAt: Instant
        /// Earliest ordinary transaction on active investments, independent of selected performance
        /// chart period and investment creation dates. Custody/adjustment event dates and inactive
        /// investments are excluded. Omitted when no qualifying transaction exists.
        public let firstInvestmentDate: CalendarDay?
        public let totals: OpenAPI.PortfolioSummaryTotals
        /// Inactive-only presentation matching the web archive's ordinary CRUD replay and current quote
        /// FX. Supplied when active=false, separate from canonical dated-FX summaries/totals. In-kind
        /// income remains canonical dated data; broker byAccount remains a separate canonical snapshot.
        public let archivedPresentation: [OpenAPI.PortfolioSummaryItem]?
        public let summaries: [OpenAPI.PortfolioSummaryItem]
        public let byAccount: [OpenAPI.PortfolioSummaryByAccountItem]
        /// Portfolio-wide figures per broker account (account_id null for unassigned), summed over
        /// every investment and contribution kind with Decimal and rounded once, sorted by currentValue
        /// descending. The Portfolio broker filter's holdings and P/L subtotals.
        public let accountTotals: [OpenAPI.PortfolioSummaryAccountTotals]
        /// Totals per asset class present in `summaries` (archived holdings included when
        /// active=false), in canonical class order.
        public let byAssetClass: [OpenAPI.PortfolioAssetClassTotals]
        /// Totals per asset page group (stocks_etfs, crypto, metals, real_estate, savings_bonds),
        /// always all five in that order, zero when empty.
        public let byAssetGroup: [OpenAPI.PortfolioAssetGroupTotals]
        /// Imported, source-owned account fees without an instrument, converted at transaction-date
        /// rates and counted once per canonical cash transaction. Separate from investment totals, cost
        /// basis and return series. Optional for compatibility with older responses; absence means
        /// unavailable.
        public let brokerageCashFees: BrokerageCashFees?
        /// Separate archived holding income subtotals, converted from each literal income currency at
        /// its transaction date to the response currency. Always present on current responses, empty
        /// when none; optional for older-reader compatibility. Absence means unknown, not a
        /// current-rate conversion. Active totals and archived ordinary units, basis, gains and income
        /// remain unchanged.
        public let archivedInKindIncome: [ArchivedInKindIncomeItem]?

        public init(currency: CurrencyCode, computedAt: Instant, firstInvestmentDate: CalendarDay? = nil, totals: OpenAPI.PortfolioSummaryTotals, archivedPresentation: [OpenAPI.PortfolioSummaryItem]? = nil, summaries: [OpenAPI.PortfolioSummaryItem], byAccount: [OpenAPI.PortfolioSummaryByAccountItem], accountTotals: [OpenAPI.PortfolioSummaryAccountTotals], byAssetClass: [OpenAPI.PortfolioAssetClassTotals], byAssetGroup: [OpenAPI.PortfolioAssetGroupTotals], brokerageCashFees: BrokerageCashFees? = nil, archivedInKindIncome: [ArchivedInKindIncomeItem]? = nil) {
            self.currency = currency
            self.computedAt = computedAt
            self.firstInvestmentDate = firstInvestmentDate
            self.totals = totals
            self.archivedPresentation = archivedPresentation
            self.summaries = summaries
            self.byAccount = byAccount
            self.accountTotals = accountTotals
            self.byAssetClass = byAssetClass
            self.byAssetGroup = byAssetGroup
            self.brokerageCashFees = brokerageCashFees
            self.archivedInKindIncome = archivedInKindIncome
        }

        enum CodingKeys: String, CodingKey {
            case currency = "currency"
            case computedAt = "computed_at"
            case firstInvestmentDate = "firstInvestmentDate"
            case totals = "totals"
            case archivedPresentation = "archivedPresentation"
            case summaries = "summaries"
            case byAccount = "byAccount"
            case accountTotals = "accountTotals"
            case byAssetClass = "byAssetClass"
            case byAssetGroup = "byAssetGroup"
            case brokerageCashFees = "brokerageCashFees"
            case archivedInKindIncome = "archivedInKindIncome"
        }

        public struct BrokerageCashFees: Codable, Equatable, Sendable {
            public let total: Decimal
            /// totals.totalGainLoss minus this account fee subtotal.
            public let gainAfterFees: Decimal
            /// A missing historical fee rate required a current-rate fallback.
            public let usedFallbackRate: Bool
            public let byAccount: [ByAccountItem]

            public init(total: Decimal, gainAfterFees: Decimal, usedFallbackRate: Bool, byAccount: [ByAccountItem]) {
                self.total = total
                self.gainAfterFees = gainAfterFees
                self.usedFallbackRate = usedFallbackRate
                self.byAccount = byAccount
            }

            enum CodingKeys: String, CodingKey {
                case total = "total"
                case gainAfterFees = "gainAfterFees"
                case usedFallbackRate = "usedFallbackRate"
                case byAccount = "byAccount"
            }

            public struct ByAccountItem: Codable, Equatable, Sendable {
                public let accountId: AccountID
                public let total: Decimal

                public init(accountId: AccountID, total: Decimal) {
                    self.accountId = accountId
                    self.total = total
                }

                enum CodingKeys: String, CodingKey {
                    case accountId = "account_id"
                    case total = "total"
                }
            }
        }

        public struct ArchivedInKindIncomeItem: Codable, Equatable, Sendable {
            public let id: InvestmentID
            public let totalInKindIncome: Decimal

            public init(id: InvestmentID, totalInKindIncome: Decimal) {
                self.id = id
                self.totalInKindIncome = totalInKindIncome
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
                case totalInKindIncome = "totalInKindIncome"
            }
        }
    }

    public struct PortfolioSummaryEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.PortfolioSummaryData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.PortfolioSummaryData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct PortfolioSummaryItem: Codable, Equatable, Sendable {
        public let id: InvestmentID
        public let name: String?
        public let symbol: String?
        public let asset_class: String?
        public let assetClass: String?
        public let currency: CurrencyCode?
        public let originalCurrency: CurrencyCode?
        public let summarySource: String?
        public let isActive: Bool?
        /// A transaction-date rate was missing (current-rate fallback), or the holding's currency has
        /// no latest stored rate, in which case the current figures stay unconverted rather than use a
        /// built-in constant. Archived presentation rows set it only for the missing stored rate.
        public let usedFallbackRate: Bool?
        public let gainLossPercent: Decimal?
        public let interestRate: Decimal?
        /// Ordinary history count on archivedPresentation; at most 1000 as in the existing web archive.
        public let transactionCount: Int?
        public let currentPrice: Decimal?
        public let currentValue: Decimal?
        public let totalInvested: Decimal?
        public let totalBuyCost: Decimal?
        public let totalSellProceeds: Decimal?
        public let totalFees: Decimal?
        public let totalTaxes: Decimal?
        public let totalDividends: Decimal?
        public let totalIncome: Decimal?
        public let avgCostBasis: Decimal?
        public let realizedGain: Decimal?
        public let unrealizedGain: Decimal?
        public let totalGain: Decimal?
        public let gainLoss: Decimal?
        public let assetGain: Decimal?
        public let fxGain: Decimal?
        public let nativeCurrentValue: Decimal?
        public let accruedInterest: Decimal?
        public let projectedAnnualInterest: Decimal?
        public let totalAppreciation: Decimal?
        public let nativeCurrentPrice: Decimal?
        public let nativeAvgCostBasis: Decimal?
        public let unrealizedGainPercent: Decimal?
        /// Latest ordinary rent amount in its booking currency, without FX conversion. The Real Estate
        /// page reads monthlyRent instead.
        public let estimatedMonthlyRent: Decimal?
        /// Latest rent_income amount (by date, then id) converted from its booking currency to the
        /// response currency at the latest stored rate. 0 without rent; null when no stored rate
        /// exists.
        public let monthlyRent: Decimal?
        /// totalFees + totalTaxes, from the rounded fields.
        public let feesAndTaxes: Decimal?
        /// Real Estate return shown per property, totalAppreciation + totalIncome − totalFees −
        /// totalTaxes, from the rounded fields.
        public let propertyReturn: Decimal?
        public let createdAt: Instant?
        public let updatedAt: Instant?
        /// Current units including custody fees and unit adjustments, rounded to eight decimal places.
        public let totalUnits: Decimal?
        /// Literal income already represented by acquired units, converted to the response currency.
        /// Separate from ordinary totalDividends/totalIncome and never added to gain again. Absence in
        /// an older response means zero.
        public let totalInKindIncome: Decimal?
        /// False while any unit transaction remains unassigned to a broker account.
        public let fullyAssigned: Bool
        /// True when at least one assigned broker partition sold more units than its lots provide.
        public let oversold: Bool
        /// Exact current holdings and profit/loss partitions for this investment.
        public let byAccount: [OpenAPI.PortfolioSummaryByAccountItem]
        /// This investment's figures per broker account (account_id null for unassigned), every
        /// contribution kind summed with Decimal and rounded once. The Portfolio broker filter reads
        /// these instead of adding byAccount rows.
        public let accountTotals: [OpenAPI.PortfolioSummaryAccountTotals]

        public init(id: InvestmentID, name: String? = nil, symbol: String? = nil, asset_class: String? = nil, assetClass: String? = nil, currency: CurrencyCode? = nil, originalCurrency: CurrencyCode? = nil, summarySource: String? = nil, isActive: Bool? = nil, usedFallbackRate: Bool? = nil, gainLossPercent: Decimal? = nil, interestRate: Decimal? = nil, transactionCount: Int? = nil, currentPrice: Decimal? = nil, currentValue: Decimal? = nil, totalInvested: Decimal? = nil, totalBuyCost: Decimal? = nil, totalSellProceeds: Decimal? = nil, totalFees: Decimal? = nil, totalTaxes: Decimal? = nil, totalDividends: Decimal? = nil, totalIncome: Decimal? = nil, avgCostBasis: Decimal? = nil, realizedGain: Decimal? = nil, unrealizedGain: Decimal? = nil, totalGain: Decimal? = nil, gainLoss: Decimal? = nil, assetGain: Decimal? = nil, fxGain: Decimal? = nil, nativeCurrentValue: Decimal? = nil, accruedInterest: Decimal? = nil, projectedAnnualInterest: Decimal? = nil, totalAppreciation: Decimal? = nil, nativeCurrentPrice: Decimal? = nil, nativeAvgCostBasis: Decimal? = nil, unrealizedGainPercent: Decimal? = nil, estimatedMonthlyRent: Decimal? = nil, monthlyRent: Decimal? = nil, feesAndTaxes: Decimal? = nil, propertyReturn: Decimal? = nil, createdAt: Instant? = nil, updatedAt: Instant? = nil, totalUnits: Decimal? = nil, totalInKindIncome: Decimal? = nil, fullyAssigned: Bool, oversold: Bool, byAccount: [OpenAPI.PortfolioSummaryByAccountItem], accountTotals: [OpenAPI.PortfolioSummaryAccountTotals]) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.asset_class = asset_class
            self.assetClass = assetClass
            self.currency = currency
            self.originalCurrency = originalCurrency
            self.summarySource = summarySource
            self.isActive = isActive
            self.usedFallbackRate = usedFallbackRate
            self.gainLossPercent = gainLossPercent
            self.interestRate = interestRate
            self.transactionCount = transactionCount
            self.currentPrice = currentPrice
            self.currentValue = currentValue
            self.totalInvested = totalInvested
            self.totalBuyCost = totalBuyCost
            self.totalSellProceeds = totalSellProceeds
            self.totalFees = totalFees
            self.totalTaxes = totalTaxes
            self.totalDividends = totalDividends
            self.totalIncome = totalIncome
            self.avgCostBasis = avgCostBasis
            self.realizedGain = realizedGain
            self.unrealizedGain = unrealizedGain
            self.totalGain = totalGain
            self.gainLoss = gainLoss
            self.assetGain = assetGain
            self.fxGain = fxGain
            self.nativeCurrentValue = nativeCurrentValue
            self.accruedInterest = accruedInterest
            self.projectedAnnualInterest = projectedAnnualInterest
            self.totalAppreciation = totalAppreciation
            self.nativeCurrentPrice = nativeCurrentPrice
            self.nativeAvgCostBasis = nativeAvgCostBasis
            self.unrealizedGainPercent = unrealizedGainPercent
            self.estimatedMonthlyRent = estimatedMonthlyRent
            self.monthlyRent = monthlyRent
            self.feesAndTaxes = feesAndTaxes
            self.propertyReturn = propertyReturn
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.totalUnits = totalUnits
            self.totalInKindIncome = totalInKindIncome
            self.fullyAssigned = fullyAssigned
            self.oversold = oversold
            self.byAccount = byAccount
            self.accountTotals = accountTotals
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case symbol = "symbol"
            case asset_class = "asset_class"
            case assetClass = "assetClass"
            case currency = "currency"
            case originalCurrency = "originalCurrency"
            case summarySource = "summarySource"
            case isActive = "is_active"
            case usedFallbackRate = "usedFallbackRate"
            case gainLossPercent = "gainLossPercent"
            case interestRate = "interestRate"
            case transactionCount = "transactionCount"
            case currentPrice = "currentPrice"
            case currentValue = "currentValue"
            case totalInvested = "totalInvested"
            case totalBuyCost = "totalBuyCost"
            case totalSellProceeds = "totalSellProceeds"
            case totalFees = "totalFees"
            case totalTaxes = "totalTaxes"
            case totalDividends = "totalDividends"
            case totalIncome = "totalIncome"
            case avgCostBasis = "avgCostBasis"
            case realizedGain = "realizedGain"
            case unrealizedGain = "unrealizedGain"
            case totalGain = "totalGain"
            case gainLoss = "gainLoss"
            case assetGain = "assetGain"
            case fxGain = "fxGain"
            case nativeCurrentValue = "nativeCurrentValue"
            case accruedInterest = "accruedInterest"
            case projectedAnnualInterest = "projectedAnnualInterest"
            case totalAppreciation = "totalAppreciation"
            case nativeCurrentPrice = "nativeCurrentPrice"
            case nativeAvgCostBasis = "nativeAvgCostBasis"
            case unrealizedGainPercent = "unrealizedGainPercent"
            case estimatedMonthlyRent = "estimatedMonthlyRent"
            case monthlyRent = "monthlyRent"
            case feesAndTaxes = "feesAndTaxes"
            case propertyReturn = "propertyReturn"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case totalUnits = "totalUnits"
            case totalInKindIncome = "totalInKindIncome"
            case fullyAssigned = "fullyAssigned"
            case oversold = "oversold"
            case byAccount = "byAccount"
            case accountTotals = "accountTotals"
        }
    }

    public struct PortfolioSummaryTotals: Codable, Equatable, Sendable {
        public let totalPortfolioValue: Decimal
        public let totalInvested: Decimal
        public let totalGainLoss: Decimal
        public let totalRealizedGain: Decimal
        public let totalUnrealizedGain: Decimal
        public let totalGain: Decimal
        public let totalIncome: Decimal
        public let totalDividends: Decimal
        public let totalInKindIncome: Decimal
        public let totalFees: Decimal
        public let totalTaxes: Decimal
        public let totalAssetGain: Decimal
        public let totalFxGain: Decimal
        public let totalReturnPct: Decimal
        public let usedFallbackRate: Bool

        public init(totalPortfolioValue: Decimal, totalInvested: Decimal, totalGainLoss: Decimal, totalRealizedGain: Decimal, totalUnrealizedGain: Decimal, totalGain: Decimal, totalIncome: Decimal, totalDividends: Decimal, totalInKindIncome: Decimal, totalFees: Decimal, totalTaxes: Decimal, totalAssetGain: Decimal, totalFxGain: Decimal, totalReturnPct: Decimal, usedFallbackRate: Bool) {
            self.totalPortfolioValue = totalPortfolioValue
            self.totalInvested = totalInvested
            self.totalGainLoss = totalGainLoss
            self.totalRealizedGain = totalRealizedGain
            self.totalUnrealizedGain = totalUnrealizedGain
            self.totalGain = totalGain
            self.totalIncome = totalIncome
            self.totalDividends = totalDividends
            self.totalInKindIncome = totalInKindIncome
            self.totalFees = totalFees
            self.totalTaxes = totalTaxes
            self.totalAssetGain = totalAssetGain
            self.totalFxGain = totalFxGain
            self.totalReturnPct = totalReturnPct
            self.usedFallbackRate = usedFallbackRate
        }

        enum CodingKeys: String, CodingKey {
            case totalPortfolioValue = "totalPortfolioValue"
            case totalInvested = "totalInvested"
            case totalGainLoss = "totalGainLoss"
            case totalRealizedGain = "totalRealizedGain"
            case totalUnrealizedGain = "totalUnrealizedGain"
            case totalGain = "totalGain"
            case totalIncome = "totalIncome"
            case totalDividends = "totalDividends"
            case totalInKindIncome = "totalInKindIncome"
            case totalFees = "totalFees"
            case totalTaxes = "totalTaxes"
            case totalAssetGain = "totalAssetGain"
            case totalFxGain = "totalFxGain"
            case totalReturnPct = "totalReturnPct"
            case usedFallbackRate = "usedFallbackRate"
        }
    }

    public struct PortfolioTransaction: Codable, Equatable, Sendable {
        public let id: PortfolioTransactionID
        public let investmentId: InvestmentID
        public let type: OpenAPI.PortfolioTxnType
        public let date: CalendarDay
        public let amount: Decimal
        public let units: Decimal?
        public let pricePerUnit: Decimal?
        public let fees: Decimal?
        public let taxes: Decimal?
        /// Whether a dividend transaction's amount is before or after withholding tax. Unknown for
        /// legacy or unclassified rows and ignored for non-dividend transactions.
        public let dividendAmountConvention: DividendAmountConvention
        /// Read-only accounting role. included_in_units is allowed only for dividends whose literal
        /// income is already represented by proved acquired units. Amount and source facts are
        /// retained, but ordinary income and gain totals exclude the row. The role does not classify
        /// legal tax treatment. Older responses and immutable snapshots without this field mean
        /// standard; explicit role setters are rejected by create/update endpoints.
        public let incomeRecognitionRole: IncomeRecognitionRole?
        public let currency: CurrencyCode
        public let fxRateToEur: Decimal?
        /// Owning account for the lot (ADR-091); null = unassigned/global
        public let accountId: AccountID?
        /// Portfolio-import batch that created the row. The BIGINT id is serialized as a decimal
        /// string; null means the transaction was created manually or predates batch attribution.
        public let importBatchId: PortfolioImportBatchID?
        public let note: String?
        public let isRecurring: Bool
        public let recurrenceInterval: OpenAPI.RecurrenceInterval?
        public let recurrenceEndDate: CalendarDay?
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: PortfolioTransactionID, investmentId: InvestmentID, type: OpenAPI.PortfolioTxnType, date: CalendarDay, amount: Decimal, units: Decimal? = nil, pricePerUnit: Decimal? = nil, fees: Decimal? = nil, taxes: Decimal? = nil, dividendAmountConvention: DividendAmountConvention, incomeRecognitionRole: IncomeRecognitionRole? = nil, currency: CurrencyCode, fxRateToEur: Decimal? = nil, accountId: AccountID? = nil, importBatchId: PortfolioImportBatchID? = nil, note: String? = nil, isRecurring: Bool, recurrenceInterval: OpenAPI.RecurrenceInterval? = nil, recurrenceEndDate: CalendarDay? = nil, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.investmentId = investmentId
            self.type = type
            self.date = date
            self.amount = amount
            self.units = units
            self.pricePerUnit = pricePerUnit
            self.fees = fees
            self.taxes = taxes
            self.dividendAmountConvention = dividendAmountConvention
            self.incomeRecognitionRole = incomeRecognitionRole
            self.currency = currency
            self.fxRateToEur = fxRateToEur
            self.accountId = accountId
            self.importBatchId = importBatchId
            self.note = note
            self.isRecurring = isRecurring
            self.recurrenceInterval = recurrenceInterval
            self.recurrenceEndDate = recurrenceEndDate
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case investmentId = "investment_id"
            case type = "type"
            case date = "date"
            case amount = "amount"
            case units = "units"
            case pricePerUnit = "price_per_unit"
            case fees = "fees"
            case taxes = "taxes"
            case dividendAmountConvention = "dividend_amount_convention"
            case incomeRecognitionRole = "income_recognition_role"
            case currency = "currency"
            case fxRateToEur = "fx_rate_to_eur"
            case accountId = "account_id"
            case importBatchId = "import_batch_id"
            case note = "note"
            case isRecurring = "is_recurring"
            case recurrenceInterval = "recurrence_interval"
            case recurrenceEndDate = "recurrence_end_date"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }

        /// Whether a dividend transaction's amount is before or after withholding tax. Unknown for legacy
        /// or unclassified rows and ignored for non-dividend transactions.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum DividendAmountConvention: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case gross
            case net
            case unknownValue
            case unknown(String)

            public static var allKnownCases: [DividendAmountConvention] {
                [.gross, .net, .unknownValue]
            }

            public static var allCases: [DividendAmountConvention] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "gross": self = .gross
                case "net": self = .net
                case "unknown": self = .unknownValue
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .gross: return "gross"
                case .net: return "net"
                case .unknownValue: return "unknown"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// Read-only accounting role. included_in_units is allowed only for dividends whose literal income
        /// is already represented by proved acquired units. Amount and source facts are retained, but
        /// ordinary income and gain totals exclude the row. The role does not classify legal tax treatment.
        /// Older responses and immutable snapshots without this field mean standard; explicit role setters
        /// are rejected by create/update endpoints.
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum IncomeRecognitionRole: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case standard
            case includedInUnits
            case unknown(String)

            public static var allKnownCases: [IncomeRecognitionRole] {
                [.standard, .includedInUnits]
            }

            public static var allCases: [IncomeRecognitionRole] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "standard": self = .standard
                case "included_in_units": self = .includedInUnits
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .standard: return "standard"
                case .includedInUnits: return "included_in_units"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct PortfolioTransactionList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int
        public let offset: Int
        public let items: [OpenAPI.PortfolioTransaction]
        public let links: [OpenAPI.Link]

        public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.PortfolioTransaction], links: [OpenAPI.Link]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
        }
    }

    /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
    public enum PortfolioTxnType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
        case buy
        case sell
        case dividend
        case fee
        case tax
        case interest
        case rentIncome
        case appreciation
        case gift
        case split
        case merger
        case spinoff
        case returnOfCapital
        case unknown(String)

        public static var allKnownCases: [PortfolioTxnType] {
            [.buy, .sell, .dividend, .fee, .tax, .interest, .rentIncome, .appreciation, .gift, .split, .merger, .spinoff, .returnOfCapital]
        }

        public static var allCases: [PortfolioTxnType] { allKnownCases }

        public init(rawValue: String) {
            switch rawValue {
            case "buy": self = .buy
            case "sell": self = .sell
            case "dividend": self = .dividend
            case "fee": self = .fee
            case "tax": self = .tax
            case "interest": self = .interest
            case "rent_income": self = .rentIncome
            case "appreciation": self = .appreciation
            case "gift": self = .gift
            case "split": self = .split
            case "merger": self = .merger
            case "spinoff": self = .spinoff
            case "return_of_capital": self = .returnOfCapital
            default: self = .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .buy: return "buy"
            case .sell: return "sell"
            case .dividend: return "dividend"
            case .fee: return "fee"
            case .tax: return "tax"
            case .interest: return "interest"
            case .rentIncome: return "rent_income"
            case .appreciation: return "appreciation"
            case .gift: return "gift"
            case .split: return "split"
            case .merger: return "merger"
            case .spinoff: return "spinoff"
            case .returnOfCapital: return "return_of_capital"
            case .unknown(let value): return value
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
    public enum PriceProvider: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
        case manual
        case binance
        case yahoo
        case custom
        case kinesis
        case unknown(String)

        public static var allKnownCases: [PriceProvider] {
            [.manual, .binance, .yahoo, .custom, .kinesis]
        }

        public static var allCases: [PriceProvider] { allKnownCases }

        public init(rawValue: String) {
            switch rawValue {
            case "manual": self = .manual
            case "binance": self = .binance
            case "yahoo": self = .yahoo
            case "custom": self = .custom
            case "kinesis": self = .kinesis
            default: self = .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .manual: return "manual"
            case .binance: return "binance"
            case .yahoo: return "yahoo"
            case .custom: return "custom"
            case .kinesis: return "kinesis"
            case .unknown(let value): return value
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public struct ProbeResult: Codable, Equatable, Sendable {
        public let ok: Bool
        public let provider: OpenAPI.ProviderHealth
        /// The probe error, only when ok is false
        public let error: String?

        public init(ok: Bool, provider: OpenAPI.ProviderHealth, error: String? = nil) {
            self.ok = ok
            self.provider = provider
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case provider = "provider"
            case error = "error"
        }
    }

    public struct ProviderHealth: Codable, Equatable, Sendable {
        public let provider: String
        /// The provider kind: price, fx, inflation or research
        public let kind: String
        public let label: String
        public let lastSuccessAt: Instant?
        public let lastErrorAt: Instant?
        public let lastError: String?
        public let consecutiveFailures: Int
        public let updatedAt: Instant?

        public init(provider: String, kind: String, label: String, lastSuccessAt: Instant? = nil, lastErrorAt: Instant? = nil, lastError: String? = nil, consecutiveFailures: Int, updatedAt: Instant? = nil) {
            self.provider = provider
            self.kind = kind
            self.label = label
            self.lastSuccessAt = lastSuccessAt
            self.lastErrorAt = lastErrorAt
            self.lastError = lastError
            self.consecutiveFailures = consecutiveFailures
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case provider = "provider"
            case kind = "kind"
            case label = "label"
            case lastSuccessAt = "last_success_at"
            case lastErrorAt = "last_error_at"
            case lastError = "last_error"
            case consecutiveFailures = "consecutive_failures"
            case updatedAt = "updated_at"
        }
    }

    public struct ProviderHealthList: Codable, Equatable, Sendable {
        public let items: [OpenAPI.ProviderHealth]
        public let total: Int

        public init(items: [OpenAPI.ProviderHealth], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct Recipient: Codable, Equatable, Sendable {
        public let id: RecipientID
        public let name: String
        public let primaryBankAccount: String?
        public let defaultCategoryId: CategoryID?
        public let defaultCategoryName: String?
        public let primaryRecipientId: RecipientID?
        public let primaryRecipientName: String?
        public let aliasCount: Int?
        public let notes: String?
        public let isActive: Bool
        public let createdAt: Instant?
        public let updatedAt: Instant?
        public let links: [OpenAPI.Link]

        public init(id: RecipientID, name: String, primaryBankAccount: String? = nil, defaultCategoryId: CategoryID? = nil, defaultCategoryName: String? = nil, primaryRecipientId: RecipientID? = nil, primaryRecipientName: String? = nil, aliasCount: Int? = nil, notes: String? = nil, isActive: Bool, createdAt: Instant? = nil, updatedAt: Instant? = nil, links: [OpenAPI.Link]) {
            self.id = id
            self.name = name
            self.primaryBankAccount = primaryBankAccount
            self.defaultCategoryId = defaultCategoryId
            self.defaultCategoryName = defaultCategoryName
            self.primaryRecipientId = primaryRecipientId
            self.primaryRecipientName = primaryRecipientName
            self.aliasCount = aliasCount
            self.notes = notes
            self.isActive = isActive
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case primaryBankAccount = "primary_bank_account"
            case defaultCategoryId = "default_category_id"
            case defaultCategoryName = "default_category_name"
            case primaryRecipientId = "primary_recipient_id"
            case primaryRecipientName = "primary_recipient_name"
            case aliasCount = "alias_count"
            case notes = "notes"
            case isActive = "is_active"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case links = "links"
        }
    }

    public struct RecipientCreate: Codable, Equatable, Sendable {
        public let name: String
        public let defaultCategoryId: CategoryID?
        public let notes: String?

        public init(name: String, defaultCategoryId: CategoryID? = nil, notes: String? = nil) {
            self.name = name
            self.defaultCategoryId = defaultCategoryId
            self.notes = notes
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case defaultCategoryId = "default_category_id"
            case notes = "notes"
        }
    }

    public struct RecipientList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int
        public let offset: Int
        public let items: [OpenAPI.Recipient]
        public let links: [OpenAPI.Link]

        public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.Recipient], links: [OpenAPI.Link]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
        }
    }

    /// A `recipient_match_patterns` row as `listPatternsForRecipient` selects it.
    public struct RecipientPattern: Codable, Equatable, Sendable {
        public let id: RecipientPatternID
        public let pattern: String
        public let patternKind: PatternKind
        public let caseSensitive: Bool
        public let priority: Int
        public let isActive: Bool
        public let source: Source
        public let notes: String?
        public let createdAt: Instant
        public let updatedAt: Instant?
        /// Native app only (ADR-277): present and true when the one-time regex engine review found that
        /// the pattern no longer compiles, or no longer matches a name it assigned in a past import,
        /// under Swift Regex. Absent otherwise. Editing the pattern's text, kind or case flag clears
        /// it.
        public let needsReview: Bool?

        public init(id: RecipientPatternID, pattern: String, patternKind: PatternKind, caseSensitive: Bool, priority: Int, isActive: Bool, source: Source, notes: String? = nil, createdAt: Instant, updatedAt: Instant? = nil, needsReview: Bool? = nil) {
            self.id = id
            self.pattern = pattern
            self.patternKind = patternKind
            self.caseSensitive = caseSensitive
            self.priority = priority
            self.isActive = isActive
            self.source = source
            self.notes = notes
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.needsReview = needsReview
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case pattern = "pattern"
            case patternKind = "pattern_kind"
            case caseSensitive = "case_sensitive"
            case priority = "priority"
            case isActive = "is_active"
            case source = "source"
            case notes = "notes"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case needsReview = "needs_review"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum PatternKind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case literalPrefix
            case glob
            case regex
            case unknown(String)

            public static var allKnownCases: [PatternKind] {
                [.literalPrefix, .glob, .regex]
            }

            public static var allCases: [PatternKind] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "literal_prefix": self = .literalPrefix
                case "glob": self = .glob
                case "regex": self = .regex
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .literalPrefix: return "literal_prefix"
                case .glob: return "glob"
                case .regex: return "regex"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Source: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case user
            case suggested
            case system
            case unknown(String)

            public static var allKnownCases: [Source] {
                [.user, .suggested, .system]
            }

            public static var allCases: [Source] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "user": self = .user
                case "suggested": self = .suggested
                case "system": self = .system
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .user: return "user"
                case .suggested: return "suggested"
                case .system: return "system"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    /// `null` name or is_active leaves that field unchanged. Each field must have the stated JSON type;
    /// a string such as "false" for is_active returns 400.
    public struct RecipientUpdate: Codable, Equatable, Sendable {
        public let name: String?
        public let defaultCategoryId: Nullable<CategoryID>
        public let notes: String?
        public let isActive: Bool?

        public init(name: String? = nil, defaultCategoryId: Nullable<CategoryID> = .absent, notes: String? = nil, isActive: Bool? = nil) {
            self.name = name
            self.defaultCategoryId = defaultCategoryId
            self.notes = notes
            self.isActive = isActive
        }

        enum CodingKeys: String, CodingKey {
            case name = "name"
            case defaultCategoryId = "default_category_id"
            case notes = "notes"
            case isActive = "is_active"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decodeIfPresent(String.self, forKey: .name)
            self.defaultCategoryId = try container.decodeNullable(CategoryID.self, forKey: .defaultCategoryId)
            self.notes = try container.decodeIfPresent(String.self, forKey: .notes)
            self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeNullable(defaultCategoryId, forKey: .defaultCategoryId)
            try container.encodeIfPresent(notes, forKey: .notes)
            try container.encodeIfPresent(isActive, forKey: .isActive)
        }
    }

    /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
    public enum RecurrenceInterval: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
        case daily
        case weekly
        case biweekly
        case monthly
        case quarterly
        case yearly
        case unknown(String)

        public static var allKnownCases: [RecurrenceInterval] {
            [.daily, .weekly, .biweekly, .monthly, .quarterly, .yearly]
        }

        public static var allCases: [RecurrenceInterval] { allKnownCases }

        public init(rawValue: String) {
            switch rawValue {
            case "daily": self = .daily
            case "weekly": self = .weekly
            case "biweekly": self = .biweekly
            case "monthly": self = .monthly
            case "quarterly": self = .quarterly
            case "yearly": self = .yearly
            default: self = .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .daily: return "daily"
            case .weekly: return "weekly"
            case .biweekly: return "biweekly"
            case .monthly: return "monthly"
            case .quarterly: return "quarterly"
            case .yearly: return "yearly"
            case .unknown(let value): return value
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public struct ResearchAnalystAction: Codable, Equatable, Sendable {
        public let date: ResearchAnalystActionDate?
        public let firm: String?
        public let toGrade: String?
        public let fromGrade: String?
        public let action: String?

        public init(date: ResearchAnalystActionDate? = nil, firm: String? = nil, toGrade: String? = nil, fromGrade: String? = nil, action: String? = nil) {
            self.date = date
            self.firm = firm
            self.toGrade = toGrade
            self.fromGrade = fromGrade
            self.action = action
        }

        enum CodingKeys: String, CodingKey {
            case date = "date"
            case firm = "firm"
            case toGrade = "toGrade"
            case fromGrade = "fromGrade"
            case action = "action"
        }

        /// One of string, number; decoded by its JSON type.
        public enum ResearchAnalystActionDate: Codable, Equatable, Sendable {
            case number(Decimal)
            case string(String)

            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let value = try? container.decode(Decimal.self) {
                    self = .number(value)
                    return
                }
                if let value = try? container.decode(String.self) {
                    self = .string(value)
                    return
                }
                throw DecodingError.typeMismatch(
                    ResearchAnalystActionDate.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected string or number."))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .number(let value): try container.encode(value)
                case .string(let value): try container.encode(value)
                }
            }
        }
    }

    public struct ResearchAnalystConsensus: Codable, Equatable, Sendable {
        public let strongBuy: Decimal
        public let buy: Decimal
        public let hold: Decimal
        public let sell: Decimal
        public let strongSell: Decimal

        public init(strongBuy: Decimal, buy: Decimal, hold: Decimal, sell: Decimal, strongSell: Decimal) {
            self.strongBuy = strongBuy
            self.buy = buy
            self.hold = hold
            self.sell = sell
            self.strongSell = strongSell
        }

        enum CodingKeys: String, CodingKey {
            case strongBuy = "strongBuy"
            case buy = "buy"
            case hold = "hold"
            case sell = "sell"
            case strongSell = "strongSell"
        }
    }

    public struct ResearchAnalystData: Codable, Equatable, Sendable {
        public let symbol: String?
        public let consensus: OpenAPI.ResearchAnalystConsensus?
        public let targetMean: Decimal?
        public let targetHigh: Decimal?
        public let targetLow: Decimal?
        public let numberOfAnalysts: Decimal?
        public let recentActions: [OpenAPI.ResearchAnalystAction]?

        public init(symbol: String? = nil, consensus: OpenAPI.ResearchAnalystConsensus? = nil, targetMean: Decimal? = nil, targetHigh: Decimal? = nil, targetLow: Decimal? = nil, numberOfAnalysts: Decimal? = nil, recentActions: [OpenAPI.ResearchAnalystAction]? = nil) {
            self.symbol = symbol
            self.consensus = consensus
            self.targetMean = targetMean
            self.targetHigh = targetHigh
            self.targetLow = targetLow
            self.numberOfAnalysts = numberOfAnalysts
            self.recentActions = recentActions
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case consensus = "consensus"
            case targetMean = "targetMean"
            case targetHigh = "targetHigh"
            case targetLow = "targetLow"
            case numberOfAnalysts = "numberOfAnalysts"
            case recentActions = "recentActions"
        }
    }

    public struct ResearchAnalystEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchAnalystData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchAnalystData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    public struct ResearchChartData: Codable, Equatable, Sendable {
        public let symbol: String?
        public let currency: String?
        public let points: [OpenAPI.ResearchChartPoint]

        public init(symbol: String? = nil, currency: String? = nil, points: [OpenAPI.ResearchChartPoint]) {
            self.symbol = symbol
            self.currency = currency
            self.points = points
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case currency = "currency"
            case points = "points"
        }
    }

    public struct ResearchChartEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchChartData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchChartData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    public struct ResearchChartPoint: Codable, Equatable, Sendable {
        public let time: Decimal
        public let close: Decimal?
        public let high: Decimal?
        public let low: Decimal?
        public let volume: Decimal?

        public init(time: Decimal, close: Decimal? = nil, high: Decimal? = nil, low: Decimal? = nil, volume: Decimal? = nil) {
            self.time = time
            self.close = close
            self.high = high
            self.low = low
            self.volume = volume
        }

        enum CodingKeys: String, CodingKey {
            case time = "time"
            case close = "close"
            case high = "high"
            case low = "low"
            case volume = "volume"
        }
    }

    public struct ResearchDossier: Codable, Equatable, Sendable {
        public let title: String
        public let workspace: Workspace
        public let question: String
        public let userThesis: String?
        public let assumptions: [String]?
        public let openQuestions: [String]?
        public let conclusion: String?
        public let reviewDate: CalendarDay?
        public let evidence: [OpenAPI.ResearchDossierEvidence]?
        public let links: OpenAPI.ResearchDossierLinks?
        public let id: ResearchDossierID
        public let version: Int
        public let linkDetails: [LinkDetailsItem]
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(title: String, workspace: Workspace, question: String, userThesis: String? = nil, assumptions: [String]? = nil, openQuestions: [String]? = nil, conclusion: String? = nil, reviewDate: CalendarDay? = nil, evidence: [OpenAPI.ResearchDossierEvidence]? = nil, links: OpenAPI.ResearchDossierLinks? = nil, id: ResearchDossierID, version: Int, linkDetails: [LinkDetailsItem], createdAt: Instant, updatedAt: Instant) {
            self.title = title
            self.workspace = workspace
            self.question = question
            self.userThesis = userThesis
            self.assumptions = assumptions
            self.openQuestions = openQuestions
            self.conclusion = conclusion
            self.reviewDate = reviewDate
            self.evidence = evidence
            self.links = links
            self.id = id
            self.version = version
            self.linkDetails = linkDetails
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case title = "title"
            case workspace = "workspace"
            case question = "question"
            case userThesis = "userThesis"
            case assumptions = "assumptions"
            case openQuestions = "openQuestions"
            case conclusion = "conclusion"
            case reviewDate = "reviewDate"
            case evidence = "evidence"
            case links = "links"
            case id = "id"
            case version = "version"
            case linkDetails = "linkDetails"
            case createdAt = "createdAt"
            case updatedAt = "updatedAt"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Workspace: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case budgeting
            case portfolio
            case research
            case crossWorkspace
            case unknown(String)

            public static var allKnownCases: [Workspace] {
                [.budgeting, .portfolio, .research, .crossWorkspace]
            }

            public static var allCases: [Workspace] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "budgeting": self = .budgeting
                case "portfolio": self = .portfolio
                case "research": self = .research
                case "cross-workspace": self = .crossWorkspace
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .budgeting: return "budgeting"
                case .portfolio: return "portfolio"
                case .research: return "research"
                case .crossWorkspace: return "cross-workspace"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct LinkDetailsItem: Codable, Equatable, Sendable {
            public let kind: Kind
            public let historicalId: String
            public let labelSnapshot: String
            /// Integer for category/investment, string for saved analysis; null after deletion.
            public let liveId: LiveId?
            public let status: Status

            public init(kind: Kind, historicalId: String, labelSnapshot: String, liveId: LiveId? = nil, status: Status) {
                self.kind = kind
                self.historicalId = historicalId
                self.labelSnapshot = labelSnapshot
                self.liveId = liveId
                self.status = status
            }

            enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case historicalId = "historicalId"
                case labelSnapshot = "labelSnapshot"
                case liveId = "liveId"
                case status = "status"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case category
                case investment
                case savedAnalysis
                case unknown(String)

                public static var allKnownCases: [Kind] {
                    [.category, .investment, .savedAnalysis]
                }

                public static var allCases: [Kind] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "category": self = .category
                    case "investment": self = .investment
                    case "saved-analysis": self = .savedAnalysis
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .category: return "category"
                    case .investment: return "investment"
                    case .savedAnalysis: return "saved-analysis"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }

            /// Integer for category/investment, string for saved analysis; null after deletion.
            /// One of integer, string; decoded by its JSON type.
            public enum LiveId: Codable, Equatable, Sendable {
                case integer(Int)
                case string(String)

                public init(from decoder: any Decoder) throws {
                    let container = try decoder.singleValueContainer()
                    if let value = try? container.decode(Int.self) {
                        self = .integer(value)
                        return
                    }
                    if let value = try? container.decode(String.self) {
                        self = .string(value)
                        return
                    }
                    throw DecodingError.typeMismatch(
                        LiveId.self,
                        DecodingError.Context(
                            codingPath: decoder.codingPath,
                            debugDescription: "Expected integer or string."))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    switch self {
                    case .integer(let value): try container.encode(value)
                    case .string(let value): try container.encode(value)
                    }
                }
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case live
                case deleted
                case unknown(String)

                public static var allKnownCases: [Status] {
                    [.live, .deleted]
                }

                public static var allCases: [Status] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "live": self = .live
                    case "deleted": self = .deleted
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .live: return "live"
                    case .deleted: return "deleted"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }
        }
    }

    /// User-authored research record. Optional arrays, strings and links receive empty defaults;
    /// evidence id may be omitted on input and is generated on save. The server rejects unknown request
    /// properties; this reusable content schema also describes version snapshots.
    public struct ResearchDossierContent: Codable, Equatable, Sendable {
        public let title: String
        public let workspace: Workspace
        public let question: String
        public let userThesis: String?
        public let assumptions: [String]?
        public let openQuestions: [String]?
        public let conclusion: String?
        public let reviewDate: CalendarDay?
        public let evidence: [OpenAPI.ResearchDossierEvidence]?
        public let links: OpenAPI.ResearchDossierLinks?

        public init(title: String, workspace: Workspace, question: String, userThesis: String? = nil, assumptions: [String]? = nil, openQuestions: [String]? = nil, conclusion: String? = nil, reviewDate: CalendarDay? = nil, evidence: [OpenAPI.ResearchDossierEvidence]? = nil, links: OpenAPI.ResearchDossierLinks? = nil) {
            self.title = title
            self.workspace = workspace
            self.question = question
            self.userThesis = userThesis
            self.assumptions = assumptions
            self.openQuestions = openQuestions
            self.conclusion = conclusion
            self.reviewDate = reviewDate
            self.evidence = evidence
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case title = "title"
            case workspace = "workspace"
            case question = "question"
            case userThesis = "userThesis"
            case assumptions = "assumptions"
            case openQuestions = "openQuestions"
            case conclusion = "conclusion"
            case reviewDate = "reviewDate"
            case evidence = "evidence"
            case links = "links"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Workspace: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case budgeting
            case portfolio
            case research
            case crossWorkspace
            case unknown(String)

            public static var allKnownCases: [Workspace] {
                [.budgeting, .portfolio, .research, .crossWorkspace]
            }

            public static var allCases: [Workspace] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "budgeting": self = .budgeting
                case "portfolio": self = .portfolio
                case "research": self = .research
                case "cross-workspace": self = .crossWorkspace
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .budgeting: return "budgeting"
                case .portfolio: return "portfolio"
                case .research: return "research"
                case .crossWorkspace: return "cross-workspace"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchDossierEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchDossier?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchDossier? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ResearchDossierEvidence: Codable, Equatable, Sendable {
        public let id: ResearchDossierEvidenceID?
        public let stance: Stance
        public let origin: Origin
        public let claim: String
        public let source: OpenAPI.ResearchDossierSource
        public let notes: String?

        public init(id: ResearchDossierEvidenceID? = nil, stance: Stance, origin: Origin, claim: String, source: OpenAPI.ResearchDossierSource, notes: String? = nil) {
            self.id = id
            self.stance = stance
            self.origin = origin
            self.claim = claim
            self.source = source
            self.notes = notes
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case stance = "stance"
            case origin = "origin"
            case claim = "claim"
            case source = "source"
            case notes = "notes"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Stance: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case support
            case oppose
            case context
            case unknown(String)

            public static var allKnownCases: [Stance] {
                [.support, .oppose, .context]
            }

            public static var allCases: [Stance] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "support": self = .support
                case "oppose": self = .oppose
                case "context": self = .context
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .support: return "support"
                case .oppose: return "oppose"
                case .context: return "context"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Origin: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case user
            case aiDraft
            case unknown(String)

            public static var allKnownCases: [Origin] {
                [.user, .aiDraft]
            }

            public static var allCases: [Origin] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "user": self = .user
                case "ai-draft": self = .aiDraft
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .user: return "user"
                case .aiDraft: return "ai-draft"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchDossierExport: Codable, Equatable, Sendable {
        public let schemaVersion: Int
        public let exportedAt: Instant
        public let dossiers: [DossiersItem]

        public init(schemaVersion: Int, exportedAt: Instant, dossiers: [DossiersItem]) {
            self.schemaVersion = schemaVersion
            self.exportedAt = exportedAt
            self.dossiers = dossiers
        }

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schemaVersion"
            case exportedAt = "exportedAt"
            case dossiers = "dossiers"
        }

        public struct DossiersItem: Codable, Equatable, Sendable {
            public let title: String
            public let workspace: Workspace
            public let question: String
            public let userThesis: String?
            public let assumptions: [String]?
            public let openQuestions: [String]?
            public let conclusion: String?
            public let reviewDate: CalendarDay?
            public let evidence: [OpenAPI.ResearchDossierEvidence]?
            public let links: OpenAPI.ResearchDossierLinks?
            public let id: ResearchDossierID
            public let version: Int
            public let linkDetails: [LinkDetailsItem]
            public let createdAt: Instant
            public let updatedAt: Instant
            public let versions: [OpenAPI.ResearchDossierVersion]

            public init(title: String, workspace: Workspace, question: String, userThesis: String? = nil, assumptions: [String]? = nil, openQuestions: [String]? = nil, conclusion: String? = nil, reviewDate: CalendarDay? = nil, evidence: [OpenAPI.ResearchDossierEvidence]? = nil, links: OpenAPI.ResearchDossierLinks? = nil, id: ResearchDossierID, version: Int, linkDetails: [LinkDetailsItem], createdAt: Instant, updatedAt: Instant, versions: [OpenAPI.ResearchDossierVersion]) {
                self.title = title
                self.workspace = workspace
                self.question = question
                self.userThesis = userThesis
                self.assumptions = assumptions
                self.openQuestions = openQuestions
                self.conclusion = conclusion
                self.reviewDate = reviewDate
                self.evidence = evidence
                self.links = links
                self.id = id
                self.version = version
                self.linkDetails = linkDetails
                self.createdAt = createdAt
                self.updatedAt = updatedAt
                self.versions = versions
            }

            enum CodingKeys: String, CodingKey {
                case title = "title"
                case workspace = "workspace"
                case question = "question"
                case userThesis = "userThesis"
                case assumptions = "assumptions"
                case openQuestions = "openQuestions"
                case conclusion = "conclusion"
                case reviewDate = "reviewDate"
                case evidence = "evidence"
                case links = "links"
                case id = "id"
                case version = "version"
                case linkDetails = "linkDetails"
                case createdAt = "createdAt"
                case updatedAt = "updatedAt"
                case versions = "versions"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Workspace: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case budgeting
                case portfolio
                case research
                case crossWorkspace
                case unknown(String)

                public static var allKnownCases: [Workspace] {
                    [.budgeting, .portfolio, .research, .crossWorkspace]
                }

                public static var allCases: [Workspace] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "budgeting": self = .budgeting
                    case "portfolio": self = .portfolio
                    case "research": self = .research
                    case "cross-workspace": self = .crossWorkspace
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .budgeting: return "budgeting"
                    case .portfolio: return "portfolio"
                    case .research: return "research"
                    case .crossWorkspace: return "cross-workspace"
                    case .unknown(let value): return value
                    }
                }

                public init(from decoder: any Decoder) throws {
                    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                }

                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode(rawValue)
                }
            }

            public struct LinkDetailsItem: Codable, Equatable, Sendable {
                public let kind: Kind
                public let historicalId: String
                public let labelSnapshot: String
                /// Integer for category/investment, string for saved analysis; null after deletion.
                public let liveId: LiveId?
                public let status: Status

                public init(kind: Kind, historicalId: String, labelSnapshot: String, liveId: LiveId? = nil, status: Status) {
                    self.kind = kind
                    self.historicalId = historicalId
                    self.labelSnapshot = labelSnapshot
                    self.liveId = liveId
                    self.status = status
                }

                enum CodingKeys: String, CodingKey {
                    case kind = "kind"
                    case historicalId = "historicalId"
                    case labelSnapshot = "labelSnapshot"
                    case liveId = "liveId"
                    case status = "status"
                }

                /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
                public enum Kind: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                    case category
                    case investment
                    case savedAnalysis
                    case unknown(String)

                    public static var allKnownCases: [Kind] {
                        [.category, .investment, .savedAnalysis]
                    }

                    public static var allCases: [Kind] { allKnownCases }

                    public init(rawValue: String) {
                        switch rawValue {
                        case "category": self = .category
                        case "investment": self = .investment
                        case "saved-analysis": self = .savedAnalysis
                        default: self = .unknown(rawValue)
                        }
                    }

                    public var rawValue: String {
                        switch self {
                        case .category: return "category"
                        case .investment: return "investment"
                        case .savedAnalysis: return "saved-analysis"
                        case .unknown(let value): return value
                        }
                    }

                    public init(from decoder: any Decoder) throws {
                        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                    }

                    public func encode(to encoder: any Encoder) throws {
                        var container = encoder.singleValueContainer()
                        try container.encode(rawValue)
                    }
                }

                /// Integer for category/investment, string for saved analysis; null after deletion.
                /// One of integer, string; decoded by its JSON type.
                public enum LiveId: Codable, Equatable, Sendable {
                    case integer(Int)
                    case string(String)

                    public init(from decoder: any Decoder) throws {
                        let container = try decoder.singleValueContainer()
                        if let value = try? container.decode(Int.self) {
                            self = .integer(value)
                            return
                        }
                        if let value = try? container.decode(String.self) {
                            self = .string(value)
                            return
                        }
                        throw DecodingError.typeMismatch(
                            LiveId.self,
                            DecodingError.Context(
                                codingPath: decoder.codingPath,
                                debugDescription: "Expected integer or string."))
                    }

                    public func encode(to encoder: any Encoder) throws {
                        var container = encoder.singleValueContainer()
                        switch self {
                        case .integer(let value): try container.encode(value)
                        case .string(let value): try container.encode(value)
                        }
                    }
                }

                /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
                public enum Status: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                    case live
                    case deleted
                    case unknown(String)

                    public static var allKnownCases: [Status] {
                        [.live, .deleted]
                    }

                    public static var allCases: [Status] { allKnownCases }

                    public init(rawValue: String) {
                        switch rawValue {
                        case "live": self = .live
                        case "deleted": self = .deleted
                        default: self = .unknown(rawValue)
                        }
                    }

                    public var rawValue: String {
                        switch self {
                        case .live: return "live"
                        case .deleted: return "deleted"
                        case .unknown(let value): return value
                        }
                    }

                    public init(from decoder: any Decoder) throws {
                        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
                    }

                    public func encode(to encoder: any Encoder) throws {
                        var container = encoder.singleValueContainer()
                        try container.encode(rawValue)
                    }
                }
            }
        }
    }

    public struct ResearchDossierExportEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchDossierExport?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchDossierExport? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    /// Current live links only; deleted targets appear in linkDetails instead.
    public struct ResearchDossierLinks: Codable, Equatable, Sendable {
        public let categoryIds: [CategoryID]
        public let investmentIds: [InvestmentID]
        public let savedAnalysisIds: [SavedAnalysisID]

        public init(categoryIds: [CategoryID], investmentIds: [InvestmentID], savedAnalysisIds: [SavedAnalysisID]) {
            self.categoryIds = categoryIds
            self.investmentIds = investmentIds
            self.savedAnalysisIds = savedAnalysisIds
        }

        enum CodingKeys: String, CodingKey {
            case categoryIds = "categoryIds"
            case investmentIds = "investmentIds"
            case savedAnalysisIds = "savedAnalysisIds"
        }
    }

    public struct ResearchDossierListEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: Data?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: Data? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let items: [OpenAPI.ResearchDossierSummary]
            public let total: Int
            public let limit: Int
            public let offset: Int

            public init(items: [OpenAPI.ResearchDossierSummary], total: Int, limit: Int, offset: Int) {
                self.items = items
                self.total = total
                self.limit = limit
                self.offset = offset
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
                case limit = "limit"
                case offset = "offset"
            }
        }
    }

    /// Citation snapshot. Document metadata is optional, but requires documentId when present; the
    /// server pins document version and digest on save. The snapshot remains after source deletion.
    public struct ResearchDossierSource: Codable, Equatable, Sendable {
        public let title: String
        public let reference: String
        public let sourceDate: CalendarDay?
        public let accessedAt: Instant?
        public let documentId: ResearchDocumentID?
        public let documentVersion: Int?
        public let passageOrdinal: Int?
        public let contentSha256: String?

        public init(title: String, reference: String, sourceDate: CalendarDay? = nil, accessedAt: Instant? = nil, documentId: ResearchDocumentID? = nil, documentVersion: Int? = nil, passageOrdinal: Int? = nil, contentSha256: String? = nil) {
            self.title = title
            self.reference = reference
            self.sourceDate = sourceDate
            self.accessedAt = accessedAt
            self.documentId = documentId
            self.documentVersion = documentVersion
            self.passageOrdinal = passageOrdinal
            self.contentSha256 = contentSha256
        }

        enum CodingKeys: String, CodingKey {
            case title = "title"
            case reference = "reference"
            case sourceDate = "sourceDate"
            case accessedAt = "accessedAt"
            case documentId = "documentId"
            case documentVersion = "documentVersion"
            case passageOrdinal = "passageOrdinal"
            case contentSha256 = "contentSha256"
        }
    }

    public struct ResearchDossierSummary: Codable, Equatable, Sendable {
        public let id: ResearchDossierID
        public let title: String
        public let workspace: Workspace
        public let version: Int
        public let question: String
        public let reviewDate: CalendarDay?
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: ResearchDossierID, title: String, workspace: Workspace, version: Int, question: String, reviewDate: CalendarDay? = nil, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.title = title
            self.workspace = workspace
            self.version = version
            self.question = question
            self.reviewDate = reviewDate
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case title = "title"
            case workspace = "workspace"
            case version = "version"
            case question = "question"
            case reviewDate = "reviewDate"
            case createdAt = "createdAt"
            case updatedAt = "updatedAt"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Workspace: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case budgeting
            case portfolio
            case research
            case crossWorkspace
            case unknown(String)

            public static var allKnownCases: [Workspace] {
                [.budgeting, .portfolio, .research, .crossWorkspace]
            }

            public static var allCases: [Workspace] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "budgeting": self = .budgeting
                case "portfolio": self = .portfolio
                case "research": self = .research
                case "cross-workspace": self = .crossWorkspace
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .budgeting: return "budgeting"
                case .portfolio: return "portfolio"
                case .research: return "research"
                case .crossWorkspace: return "cross-workspace"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchDossierVersion: Codable, Equatable, Sendable {
        public let version: Int
        public let snapshot: OpenAPI.ResearchDossierContent
        public let createdAt: Instant

        public init(version: Int, snapshot: OpenAPI.ResearchDossierContent, createdAt: Instant) {
            self.version = version
            self.snapshot = snapshot
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case version = "version"
            case snapshot = "snapshot"
            case createdAt = "createdAt"
        }
    }

    public struct ResearchDossierVersionsEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: Data?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: Data? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }

        public struct Data: Codable, Equatable, Sendable {
            public let items: [OpenAPI.ResearchDossierVersion]

            public init(items: [OpenAPI.ResearchDossierVersion]) {
                self.items = items
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
            }
        }
    }

    public struct ResearchForecastForwardHolding: Codable, Equatable, Sendable {
        public let symbol: String
        public let expectedAnnual: Decimal
        public let growth: Decimal
        public let dividendYield: Decimal?

        public init(symbol: String, expectedAnnual: Decimal, growth: Decimal, dividendYield: Decimal? = nil) {
            self.symbol = symbol
            self.expectedAnnual = expectedAnnual
            self.growth = growth
            self.dividendYield = dividendYield
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case expectedAnnual = "expectedAnnual"
            case growth = "growth"
            case dividendYield = "dividendYield"
        }
    }

    public struct ResearchForecastPoint: Codable, Equatable, Sendable {
        public let monthIndex: Int
        public let date: String
        public let netInvested: Decimal?
        public let p10: Decimal?
        public let p25: Decimal?
        public let p50: Decimal?
        public let p75: Decimal?
        public let p90: Decimal?

        public init(monthIndex: Int, date: String, netInvested: Decimal? = nil, p10: Decimal? = nil, p25: Decimal? = nil, p50: Decimal? = nil, p75: Decimal? = nil, p90: Decimal? = nil) {
            self.monthIndex = monthIndex
            self.date = date
            self.netInvested = netInvested
            self.p10 = p10
            self.p25 = p25
            self.p50 = p50
            self.p75 = p75
            self.p90 = p90
        }

        enum CodingKeys: String, CodingKey {
            case monthIndex = "monthIndex"
            case date = "date"
            case netInvested = "netInvested"
            case p10 = "p10"
            case p25 = "p25"
            case p50 = "p50"
            case p75 = "p75"
            case p90 = "p90"
        }
    }

    public struct ResearchForecastProjected: Codable, Equatable, Sendable {
        public let mean: Decimal?
        public let p10: Decimal?
        public let p25: Decimal?
        public let p50: Decimal?
        public let p75: Decimal?
        public let p90: Decimal?

        public init(mean: Decimal? = nil, p10: Decimal? = nil, p25: Decimal? = nil, p50: Decimal? = nil, p75: Decimal? = nil, p90: Decimal? = nil) {
            self.mean = mean
            self.p10 = p10
            self.p25 = p25
            self.p50 = p50
            self.p75 = p75
            self.p90 = p90
        }

        enum CodingKeys: String, CodingKey {
            case mean = "mean"
            case p10 = "p10"
            case p25 = "p25"
            case p50 = "p50"
            case p75 = "p75"
            case p90 = "p90"
        }
    }

    public struct ResearchFundamentals: Codable, Equatable, Sendable {
        public let symbol: String?
        public let name: String?
        public let currency: String?
        public let marketCap: Decimal?
        public let pe: Decimal?
        public let forwardPE: Decimal?
        public let dividendYield: Decimal?
        public let eps: Decimal?
        public let beta: Decimal?
        public let priceToBook: Decimal?
        public let profitMargin: Decimal?
        public let revenue: Decimal?
        public let returnOnEquity: Decimal?
        public let sector: String?
        public let pegRatio: Decimal?
        public let payoutRatio: Decimal?
        public let grossMargin: Decimal?
        public let operatingMargin: Decimal?
        public let revenueGrowth: Decimal?
        public let earningsGrowth: Decimal?
        public let debtToEquity: Decimal?
        public let currentRatio: Decimal?
        public let quickRatio: Decimal?
        public let interestCoverage: Decimal?
        public let freeCashFlow: Decimal?
        public let fcfYield: Decimal?

        public init(symbol: String? = nil, name: String? = nil, currency: String? = nil, marketCap: Decimal? = nil, pe: Decimal? = nil, forwardPE: Decimal? = nil, dividendYield: Decimal? = nil, eps: Decimal? = nil, beta: Decimal? = nil, priceToBook: Decimal? = nil, profitMargin: Decimal? = nil, revenue: Decimal? = nil, returnOnEquity: Decimal? = nil, sector: String? = nil, pegRatio: Decimal? = nil, payoutRatio: Decimal? = nil, grossMargin: Decimal? = nil, operatingMargin: Decimal? = nil, revenueGrowth: Decimal? = nil, earningsGrowth: Decimal? = nil, debtToEquity: Decimal? = nil, currentRatio: Decimal? = nil, quickRatio: Decimal? = nil, interestCoverage: Decimal? = nil, freeCashFlow: Decimal? = nil, fcfYield: Decimal? = nil) {
            self.symbol = symbol
            self.name = name
            self.currency = currency
            self.marketCap = marketCap
            self.pe = pe
            self.forwardPE = forwardPE
            self.dividendYield = dividendYield
            self.eps = eps
            self.beta = beta
            self.priceToBook = priceToBook
            self.profitMargin = profitMargin
            self.revenue = revenue
            self.returnOnEquity = returnOnEquity
            self.sector = sector
            self.pegRatio = pegRatio
            self.payoutRatio = payoutRatio
            self.grossMargin = grossMargin
            self.operatingMargin = operatingMargin
            self.revenueGrowth = revenueGrowth
            self.earningsGrowth = earningsGrowth
            self.debtToEquity = debtToEquity
            self.currentRatio = currentRatio
            self.quickRatio = quickRatio
            self.interestCoverage = interestCoverage
            self.freeCashFlow = freeCashFlow
            self.fcfYield = fcfYield
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case name = "name"
            case currency = "currency"
            case marketCap = "marketCap"
            case pe = "pe"
            case forwardPE = "forwardPE"
            case dividendYield = "dividendYield"
            case eps = "eps"
            case beta = "beta"
            case priceToBook = "priceToBook"
            case profitMargin = "profitMargin"
            case revenue = "revenue"
            case returnOnEquity = "returnOnEquity"
            case sector = "sector"
            case pegRatio = "pegRatio"
            case payoutRatio = "payoutRatio"
            case grossMargin = "grossMargin"
            case operatingMargin = "operatingMargin"
            case revenueGrowth = "revenueGrowth"
            case earningsGrowth = "earningsGrowth"
            case debtToEquity = "debtToEquity"
            case currentRatio = "currentRatio"
            case quickRatio = "quickRatio"
            case interestCoverage = "interestCoverage"
            case freeCashFlow = "freeCashFlow"
            case fcfYield = "fcfYield"
        }
    }

    public struct ResearchMacroSearchData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.ResearchMacroSeriesItem]

        public init(items: [OpenAPI.ResearchMacroSeriesItem]) {
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
        }
    }

    public struct ResearchMacroSearchEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchMacroSearchData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchMacroSearchData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    public struct ResearchMacroSeriesData: Codable, Equatable, Sendable {
        public let provider: Provider
        public let seriesId: String
        public let title: String?
        public let units: String?
        public let frequency: String?
        public let points: [OpenAPI.ResearchChartPoint]

        public init(provider: Provider, seriesId: String, title: String? = nil, units: String? = nil, frequency: String? = nil, points: [OpenAPI.ResearchChartPoint]) {
            self.provider = provider
            self.seriesId = seriesId
            self.title = title
            self.units = units
            self.frequency = frequency
            self.points = points
        }

        enum CodingKeys: String, CodingKey {
            case provider = "provider"
            case seriesId = "seriesId"
            case title = "title"
            case units = "units"
            case frequency = "frequency"
            case points = "points"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Provider: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case fred
            case eurostat
            case dbnomics
            case unknown(String)

            public static var allKnownCases: [Provider] {
                [.fred, .eurostat, .dbnomics]
            }

            public static var allCases: [Provider] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "fred": self = .fred
                case "eurostat": self = .eurostat
                case "dbnomics": self = .dbnomics
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .fred: return "fred"
                case .eurostat: return "eurostat"
                case .dbnomics: return "dbnomics"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchMacroSeriesEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchMacroSeriesData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchMacroSeriesData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    public struct ResearchMacroSeriesItem: Codable, Equatable, Sendable {
        public let provider: Provider
        public let seriesId: String
        public let title: String?
        public let region: String?
        public let units: String?
        public let frequency: String?
        public let source: String?

        public init(provider: Provider, seriesId: String, title: String? = nil, region: String? = nil, units: String? = nil, frequency: String? = nil, source: String? = nil) {
            self.provider = provider
            self.seriesId = seriesId
            self.title = title
            self.region = region
            self.units = units
            self.frequency = frequency
            self.source = source
        }

        enum CodingKeys: String, CodingKey {
            case provider = "provider"
            case seriesId = "seriesId"
            case title = "title"
            case region = "region"
            case units = "units"
            case frequency = "frequency"
            case source = "source"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Provider: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case fred
            case eurostat
            case dbnomics
            case unknown(String)

            public static var allKnownCases: [Provider] {
                [.fred, .eurostat, .dbnomics]
            }

            public static var allCases: [Provider] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "fred": self = .fred
                case "eurostat": self = .eurostat
                case "dbnomics": self = .dbnomics
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .fred: return "fred"
                case .eurostat: return "eurostat"
                case .dbnomics: return "dbnomics"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchMappingAuditData: Codable, Equatable, Sendable {
        public let ok: Bool
        public let quotes: [QuotesItem]
        public let discrepancies: [JSONValue]

        public init(ok: Bool, quotes: [QuotesItem], discrepancies: [JSONValue]) {
            self.ok = ok
            self.quotes = quotes
            self.discrepancies = discrepancies
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case quotes = "quotes"
            case discrepancies = "discrepancies"
        }

        public struct QuotesItem: Codable, Equatable, Sendable {
            public let provider: String
            public let currency: String?
            public let price: Decimal?
            public let skipped: String?
            public let error: String?

            public init(provider: String, currency: String? = nil, price: Decimal? = nil, skipped: String? = nil, error: String? = nil) {
                self.provider = provider
                self.currency = currency
                self.price = price
                self.skipped = skipped
                self.error = error
            }

            enum CodingKeys: String, CodingKey {
                case provider = "provider"
                case currency = "currency"
                case price = "price"
                case skipped = "skipped"
                case error = "error"
            }
        }
    }

    public struct ResearchMappingAuditEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchMappingAuditData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchMappingAuditData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ResearchMappingProposal: Codable, Equatable, Sendable {
        public let provider: String
        public let status: String
        public let providerSymbol: String?
        public let resolvedName: String?
        public let exchange: String?
        public let currency: String?
        public let candidates: [OpenAPI.ResearchSearchItem]?
        public let fromStore: Bool?
        public let fromHolding: Bool?
        public let reason: String?
        public let error: String?

        public init(provider: String, status: String, providerSymbol: String? = nil, resolvedName: String? = nil, exchange: String? = nil, currency: String? = nil, candidates: [OpenAPI.ResearchSearchItem]? = nil, fromStore: Bool? = nil, fromHolding: Bool? = nil, reason: String? = nil, error: String? = nil) {
            self.provider = provider
            self.status = status
            self.providerSymbol = providerSymbol
            self.resolvedName = resolvedName
            self.exchange = exchange
            self.currency = currency
            self.candidates = candidates
            self.fromStore = fromStore
            self.fromHolding = fromHolding
            self.reason = reason
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case provider = "provider"
            case status = "status"
            case providerSymbol = "providerSymbol"
            case resolvedName = "resolvedName"
            case exchange = "exchange"
            case currency = "currency"
            case candidates = "candidates"
            case fromStore = "fromStore"
            case fromHolding = "fromHolding"
            case reason = "reason"
            case error = "error"
        }
    }

    public struct ResearchMappingResolveData: Codable, Equatable, Sendable {
        public let instrumentKey: String
        public let keyType: KeyType
        public let proposals: [OpenAPI.ResearchMappingProposal]
        public let existing: [OpenAPI.InstrumentProviderMapping]

        public init(instrumentKey: String, keyType: KeyType, proposals: [OpenAPI.ResearchMappingProposal], existing: [OpenAPI.InstrumentProviderMapping]) {
            self.instrumentKey = instrumentKey
            self.keyType = keyType
            self.proposals = proposals
            self.existing = existing
        }

        enum CodingKeys: String, CodingKey {
            case instrumentKey = "instrument_key"
            case keyType = "key_type"
            case proposals = "proposals"
            case existing = "existing"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum KeyType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case isin
            case `internal`
            case unknown(String)

            public static var allKnownCases: [KeyType] {
                [.isin, .`internal`]
            }

            public static var allCases: [KeyType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "isin": self = .isin
                case "internal": self = .`internal`
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .isin: return "isin"
                case .`internal`: return "internal"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchMappingResolveEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchMappingResolveData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchMappingResolveData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ResearchMappingsData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.InstrumentProviderMapping]
        public let total: Int

        public init(items: [OpenAPI.InstrumentProviderMapping], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct ResearchMappingsEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchMappingsData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchMappingsData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ResearchMeta: Codable, Equatable, Sendable {
        public let provider: String?
        public let source: Source
        public let requestId: String?

        public init(provider: String? = nil, source: Source, requestId: String? = nil) {
            self.provider = provider
            self.source = source
            self.requestId = requestId
        }

        enum CodingKeys: String, CodingKey {
            case provider = "provider"
            case source = "source"
            case requestId = "requestId"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Source: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case cache
            case live
            case unavailable
            case unknown(String)

            public static var allKnownCases: [Source] {
                [.cache, .live, .unavailable]
            }

            public static var allCases: [Source] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "cache": self = .cache
                case "live": self = .live
                case "unavailable": self = .unavailable
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .cache: return "cache"
                case .live: return "live"
                case .unavailable: return "unavailable"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchNewsArticle: Codable, Equatable, Sendable {
        public let title: String?
        public let link: String?
        public let publisher: String?
        public let publishedAt: Decimal?
        public let thumbnail: String?
        public let relatedSymbols: [String]?

        public init(title: String? = nil, link: String? = nil, publisher: String? = nil, publishedAt: Decimal? = nil, thumbnail: String? = nil, relatedSymbols: [String]? = nil) {
            self.title = title
            self.link = link
            self.publisher = publisher
            self.publishedAt = publishedAt
            self.thumbnail = thumbnail
            self.relatedSymbols = relatedSymbols
        }

        enum CodingKeys: String, CodingKey {
            case title = "title"
            case link = "link"
            case publisher = "publisher"
            case publishedAt = "publishedAt"
            case thumbnail = "thumbnail"
            case relatedSymbols = "relatedSymbols"
        }
    }

    public struct ResearchNewsData: Codable, Equatable, Sendable {
        public let articles: [OpenAPI.ResearchNewsArticle]

        public init(articles: [OpenAPI.ResearchNewsArticle]) {
            self.articles = articles
        }

        enum CodingKeys: String, CodingKey {
            case articles = "articles"
        }
    }

    public struct ResearchNewsEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchNewsData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchNewsData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    /// available=false contains a reason and optional historyDays. Computed monetary fields can
    /// serialize null on numeric overflow. Such an available response is rejected by the maintained
    /// PortfolioForecastSchema validity guard; nullable wire representation never authorizes invented
    /// zero values or a comparison.
    public struct ResearchPortfolioForecastData: Codable, Equatable, Sendable {
        public let available: Bool
        public let reason: Reason?
        public let currency: CurrencyCode?
        public let method: Method?
        public let horizonMonths: Int?
        public let paths: Int?
        public let seed: String?
        public let historyDays: Int?
        public let flowArtifactDays: Int?
        public let lowConfidence: Bool?
        public let startValue: Decimal?
        public let startInvested: Decimal?
        public let monthlyContribution: Decimal?
        /// Month at which target probability is evaluated
        public let goalMonth: Int?
        public let totalContributions: Decimal?
        public let netInvested: Decimal?
        public let expectedAnnualReturn: Decimal?
        public let historicalAnnualReturn: Decimal?
        public let annualVolatility: Decimal?
        public let forwardBlend: Decimal?
        public let usedForward: Bool?
        public let forwardHoldings: [OpenAPI.ResearchForecastForwardHolding]?
        public let projected: OpenAPI.ResearchForecastProjected?
        public let probBelowInvested: Decimal?
        public let targetValue: Decimal?
        public let probTarget: Decimal?
        public let points: [OpenAPI.ResearchForecastPoint]?

        public init(available: Bool, reason: Reason? = nil, currency: CurrencyCode? = nil, method: Method? = nil, horizonMonths: Int? = nil, paths: Int? = nil, seed: String? = nil, historyDays: Int? = nil, flowArtifactDays: Int? = nil, lowConfidence: Bool? = nil, startValue: Decimal? = nil, startInvested: Decimal? = nil, monthlyContribution: Decimal? = nil, goalMonth: Int? = nil, totalContributions: Decimal? = nil, netInvested: Decimal? = nil, expectedAnnualReturn: Decimal? = nil, historicalAnnualReturn: Decimal? = nil, annualVolatility: Decimal? = nil, forwardBlend: Decimal? = nil, usedForward: Bool? = nil, forwardHoldings: [OpenAPI.ResearchForecastForwardHolding]? = nil, projected: OpenAPI.ResearchForecastProjected? = nil, probBelowInvested: Decimal? = nil, targetValue: Decimal? = nil, probTarget: Decimal? = nil, points: [OpenAPI.ResearchForecastPoint]? = nil) {
            self.available = available
            self.reason = reason
            self.currency = currency
            self.method = method
            self.horizonMonths = horizonMonths
            self.paths = paths
            self.seed = seed
            self.historyDays = historyDays
            self.flowArtifactDays = flowArtifactDays
            self.lowConfidence = lowConfidence
            self.startValue = startValue
            self.startInvested = startInvested
            self.monthlyContribution = monthlyContribution
            self.goalMonth = goalMonth
            self.totalContributions = totalContributions
            self.netInvested = netInvested
            self.expectedAnnualReturn = expectedAnnualReturn
            self.historicalAnnualReturn = historicalAnnualReturn
            self.annualVolatility = annualVolatility
            self.forwardBlend = forwardBlend
            self.usedForward = usedForward
            self.forwardHoldings = forwardHoldings
            self.projected = projected
            self.probBelowInvested = probBelowInvested
            self.targetValue = targetValue
            self.probTarget = probTarget
            self.points = points
        }

        enum CodingKeys: String, CodingKey {
            case available = "available"
            case reason = "reason"
            case currency = "currency"
            case method = "method"
            case horizonMonths = "horizonMonths"
            case paths = "paths"
            case seed = "seed"
            case historyDays = "historyDays"
            case flowArtifactDays = "flowArtifactDays"
            case lowConfidence = "lowConfidence"
            case startValue = "startValue"
            case startInvested = "startInvested"
            case monthlyContribution = "monthlyContribution"
            case goalMonth = "goalMonth"
            case totalContributions = "totalContributions"
            case netInvested = "netInvested"
            case expectedAnnualReturn = "expectedAnnualReturn"
            case historicalAnnualReturn = "historicalAnnualReturn"
            case annualVolatility = "annualVolatility"
            case forwardBlend = "forwardBlend"
            case usedForward = "usedForward"
            case forwardHoldings = "forwardHoldings"
            case projected = "projected"
            case probBelowInvested = "probBelowInvested"
            case targetValue = "targetValue"
            case probTarget = "probTarget"
            case points = "points"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Reason: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case noHoldings
            case insufficientHistory
            case unknown(String)

            public static var allKnownCases: [Reason] {
                [.noHoldings, .insufficientHistory]
            }

            public static var allCases: [Reason] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "no_holdings": self = .noHoldings
                case "insufficient_history": self = .insufficientHistory
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .noHoldings: return "no_holdings"
                case .insufficientHistory: return "insufficient_history"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Method: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case parametric
            case blockBootstrap
            case unknown(String)

            public static var allKnownCases: [Method] {
                [.parametric, .blockBootstrap]
            }

            public static var allCases: [Method] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "parametric": self = .parametric
                case "block_bootstrap": self = .blockBootstrap
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .parametric: return "parametric"
                case .blockBootstrap: return "block_bootstrap"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchPortfolioForecastEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchPortfolioForecastData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchPortfolioForecastData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ResearchProviderKeyStatus: Codable, Equatable, Sendable {
        public let provider: String
        public let label: String
        public let envVar: String
        public let configured: Bool
        public let source: Source
        public let masked: String?

        public init(provider: String, label: String, envVar: String, configured: Bool, source: Source, masked: String? = nil) {
            self.provider = provider
            self.label = label
            self.envVar = envVar
            self.configured = configured
            self.source = source
            self.masked = masked
        }

        enum CodingKeys: String, CodingKey {
            case provider = "provider"
            case label = "label"
            case envVar = "envVar"
            case configured = "configured"
            case source = "source"
            case masked = "masked"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Source: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case settings
            case env
            case none
            case unknown(String)

            public static var allKnownCases: [Source] {
                [.settings, .env, .none]
            }

            public static var allCases: [Source] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "settings": self = .settings
                case "env": self = .env
                case "none": self = .none
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .settings: return "settings"
                case .env: return "env"
                case .none: return "none"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchProviderKeysData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.ResearchProviderKeyStatus]
        public let total: Int

        public init(items: [OpenAPI.ResearchProviderKeyStatus], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct ResearchProviderKeysEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let data: OpenAPI.ResearchProviderKeysData?
        public let error: OpenAPI.ErrorPayload?

        public init(ok: Bool, data: OpenAPI.ResearchProviderKeysData? = nil, error: OpenAPI.ErrorPayload? = nil) {
            self.ok = ok
            self.data = data
            self.error = error
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case data = "data"
            case error = "error"
        }
    }

    public struct ResearchScorecard: Codable, Equatable, Sendable {
        public let score: Decimal?
        public let grade: Grade
        public let evaluated: Int
        public let counts: Counts
        public let flags: [OpenAPI.ResearchScorecardFlag]

        public init(score: Decimal? = nil, grade: Grade, evaluated: Int, counts: Counts, flags: [OpenAPI.ResearchScorecardFlag]) {
            self.score = score
            self.grade = grade
            self.evaluated = evaluated
            self.counts = counts
            self.flags = flags
        }

        enum CodingKeys: String, CodingKey {
            case score = "score"
            case grade = "grade"
            case evaluated = "evaluated"
            case counts = "counts"
            case flags = "flags"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Grade: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case strong
            case healthy
            case mixed
            case weak
            case poor
            case unknownValue
            case unknown(String)

            public static var allKnownCases: [Grade] {
                [.strong, .healthy, .mixed, .weak, .poor, .unknownValue]
            }

            public static var allCases: [Grade] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "strong": self = .strong
                case "healthy": self = .healthy
                case "mixed": self = .mixed
                case "weak": self = .weak
                case "poor": self = .poor
                case "unknown": self = .unknownValue
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .strong: return "strong"
                case .healthy: return "healthy"
                case .mixed: return "mixed"
                case .weak: return "weak"
                case .poor: return "poor"
                case .unknownValue: return "unknown"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        public struct Counts: Codable, Equatable, Sendable {
            public let ok: Int
            public let caution: Int
            public let warn: Int
            public let risk: Int

            public init(ok: Int, caution: Int, warn: Int, risk: Int) {
                self.ok = ok
                self.caution = caution
                self.warn = warn
                self.risk = risk
            }

            enum CodingKeys: String, CodingKey {
                case ok = "ok"
                case caution = "caution"
                case warn = "warn"
                case risk = "risk"
            }
        }
    }

    public struct ResearchScorecardData: Codable, Equatable, Sendable {
        public let symbol: String
        public let fundamentals: OpenAPI.ResearchFundamentals
        public let scorecard: OpenAPI.ResearchScorecard

        public init(symbol: String, fundamentals: OpenAPI.ResearchFundamentals, scorecard: OpenAPI.ResearchScorecard) {
            self.symbol = symbol
            self.fundamentals = fundamentals
            self.scorecard = scorecard
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case fundamentals = "fundamentals"
            case scorecard = "scorecard"
        }
    }

    public struct ResearchScorecardEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchScorecardData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchScorecardData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    public struct ResearchScorecardFlag: Codable, Equatable, Sendable {
        public let metric: String
        public let category: Category
        public let better: Better
        public let value: Decimal
        public let severity: Severity
        public let code: String
        public let reasonKey: String
        public let reason: String
        public let benchmark: String

        public init(metric: String, category: Category, better: Better, value: Decimal, severity: Severity, code: String, reasonKey: String, reason: String, benchmark: String) {
            self.metric = metric
            self.category = category
            self.better = better
            self.value = value
            self.severity = severity
            self.code = code
            self.reasonKey = reasonKey
            self.reason = reason
            self.benchmark = benchmark
        }

        enum CodingKeys: String, CodingKey {
            case metric = "metric"
            case category = "category"
            case better = "better"
            case value = "value"
            case severity = "severity"
            case code = "code"
            case reasonKey = "reasonKey"
            case reason = "reason"
            case benchmark = "benchmark"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Category: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case liquidity
            case leverage
            case profitability
            case cashflow
            case growth
            case valuation
            case dividend
            case unknown(String)

            public static var allKnownCases: [Category] {
                [.liquidity, .leverage, .profitability, .cashflow, .growth, .valuation, .dividend]
            }

            public static var allCases: [Category] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "liquidity": self = .liquidity
                case "leverage": self = .leverage
                case "profitability": self = .profitability
                case "cashflow": self = .cashflow
                case "growth": self = .growth
                case "valuation": self = .valuation
                case "dividend": self = .dividend
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .liquidity: return "liquidity"
                case .leverage: return "leverage"
                case .profitability: return "profitability"
                case .cashflow: return "cashflow"
                case .growth: return "growth"
                case .valuation: return "valuation"
                case .dividend: return "dividend"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Better: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case higher
            case lower
            case unknown(String)

            public static var allKnownCases: [Better] {
                [.higher, .lower]
            }

            public static var allCases: [Better] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "higher": self = .higher
                case "lower": self = .lower
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .higher: return "higher"
                case .lower: return "lower"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum Severity: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case ok
            case caution
            case warn
            case risk
            case unknown(String)

            public static var allKnownCases: [Severity] {
                [.ok, .caution, .warn, .risk]
            }

            public static var allCases: [Severity] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "ok": self = .ok
                case "caution": self = .caution
                case "warn": self = .warn
                case "risk": self = .risk
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .ok: return "ok"
                case .caution: return "caution"
                case .warn: return "warn"
                case .risk: return "risk"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct ResearchSearchData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.ResearchSearchItem]

        public init(items: [OpenAPI.ResearchSearchItem]) {
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
        }
    }

    public struct ResearchSearchEnvelope: Codable, Equatable, Sendable {
        public let ok: Bool
        public let meta: OpenAPI.ResearchMeta?
        public let error: OpenAPI.ErrorPayload?
        public let data: OpenAPI.ResearchSearchData?

        public init(ok: Bool, meta: OpenAPI.ResearchMeta? = nil, error: OpenAPI.ErrorPayload? = nil, data: OpenAPI.ResearchSearchData? = nil) {
            self.ok = ok
            self.meta = meta
            self.error = error
            self.data = data
        }

        enum CodingKeys: String, CodingKey {
            case ok = "ok"
            case meta = "meta"
            case error = "error"
            case data = "data"
        }
    }

    public struct ResearchSearchItem: Codable, Equatable, Sendable {
        public let symbol: String?
        public let name: String?
        public let type: String?
        public let exchange: String?

        public init(symbol: String? = nil, name: String? = nil, type: String? = nil, exchange: String? = nil) {
            self.symbol = symbol
            self.name = name
            self.type = type
            self.exchange = exchange
        }

        enum CodingKeys: String, CodingKey {
            case symbol = "symbol"
            case name = "name"
            case type = "type"
            case exchange = "exchange"
        }
    }

    public struct RouteMetric: Codable, Equatable, Sendable {
        /// METHOD:path
        public let route: String
        public let method: String
        public let path: String
        public let count: Int
        public let errors: Int
        /// errors / count, from 0 to 1
        public let errorRate: Decimal
        public let p50Ms: Decimal?
        public let p95Ms: Decimal?
        public let windowMinutes: Decimal

        public init(route: String, method: String, path: String, count: Int, errors: Int, errorRate: Decimal, p50Ms: Decimal? = nil, p95Ms: Decimal? = nil, windowMinutes: Decimal) {
            self.route = route
            self.method = method
            self.path = path
            self.count = count
            self.errors = errors
            self.errorRate = errorRate
            self.p50Ms = p50Ms
            self.p95Ms = p95Ms
            self.windowMinutes = windowMinutes
        }

        enum CodingKeys: String, CodingKey {
            case route = "route"
            case method = "method"
            case path = "path"
            case count = "count"
            case errors = "errors"
            case errorRate = "error_rate"
            case p50Ms = "p50_ms"
            case p95Ms = "p95_ms"
            case windowMinutes = "window_minutes"
        }
    }

    public struct RouteMetricList: Codable, Equatable, Sendable {
        public let items: [OpenAPI.RouteMetric]
        public let total: Int

        public init(items: [OpenAPI.RouteMetric], total: Int) {
            self.items = items
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
        }
    }

    public struct SavedChart: Codable, Equatable, Sendable {
        public let id: SavedChartID
        public let name: String
        public let chartType: ChartType
        /// ranked is only valid with chart_type=bar; line:ranked and area:ranked return 400
        public let chartVariant: ChartVariant
        /// Ignored when chart_variant=ranked
        public let timeBucket: TimeBucket
        /// Ignored when all_categories=true
        public let categoryIds: [Int]
        /// Ignored when all_recipients=true
        public let recipientIds: [RecipientID]
        /// Ignored when all_tags=true
        public let tagIds: [TagID]
        public let allCategories: Bool
        public let allRecipients: Bool
        public let allTags: Bool
        public let dateRangeStart: CalendarDay?
        public let dateRangeEnd: CalendarDay?
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: SavedChartID, name: String, chartType: ChartType, chartVariant: ChartVariant, timeBucket: TimeBucket, categoryIds: [Int], recipientIds: [RecipientID], tagIds: [TagID], allCategories: Bool, allRecipients: Bool, allTags: Bool, dateRangeStart: CalendarDay? = nil, dateRangeEnd: CalendarDay? = nil, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.name = name
            self.chartType = chartType
            self.chartVariant = chartVariant
            self.timeBucket = timeBucket
            self.categoryIds = categoryIds
            self.recipientIds = recipientIds
            self.tagIds = tagIds
            self.allCategories = allCategories
            self.allRecipients = allRecipients
            self.allTags = allTags
            self.dateRangeStart = dateRangeStart
            self.dateRangeEnd = dateRangeEnd
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case chartType = "chart_type"
            case chartVariant = "chart_variant"
            case timeBucket = "time_bucket"
            case categoryIds = "category_ids"
            case recipientIds = "recipient_ids"
            case tagIds = "tag_ids"
            case allCategories = "all_categories"
            case allRecipients = "all_recipients"
            case allTags = "all_tags"
            case dateRangeStart = "date_range_start"
            case dateRangeEnd = "date_range_end"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ChartType: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case line
            case bar
            case area
            case unknown(String)

            public static var allKnownCases: [ChartType] {
                [.line, .bar, .area]
            }

            public static var allCases: [ChartType] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "line": self = .line
                case "bar": self = .bar
                case "area": self = .area
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .line: return "line"
                case .bar: return "bar"
                case .area: return "area"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// ranked is only valid with chart_type=bar; line:ranked and area:ranked return 400
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum ChartVariant: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case `default`
            case stacked
            case grouped
            case ranked
            case unknown(String)

            public static var allKnownCases: [ChartVariant] {
                [.`default`, .stacked, .grouped, .ranked]
            }

            public static var allCases: [ChartVariant] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "default": self = .`default`
                case "stacked": self = .stacked
                case "grouped": self = .grouped
                case "ranked": self = .ranked
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .`default`: return "default"
                case .stacked: return "stacked"
                case .grouped: return "grouped"
                case .ranked: return "ranked"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }

        /// Ignored when chart_variant=ranked
        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum TimeBucket: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case monthly
            case yearly
            case unknown(String)

            public static var allKnownCases: [TimeBucket] {
                [.monthly, .yearly]
            }

            public static var allCases: [TimeBucket] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "monthly": self = .monthly
                case "yearly": self = .yearly
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .monthly: return "monthly"
                case .yearly: return "yearly"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }

    public struct Setting: Codable, Equatable, Sendable {
        public let key: String
        public let value: JSONValue
        public let expected: OpenAPI.SettingBaseline

        public init(key: String, value: JSONValue, expected: OpenAPI.SettingBaseline) {
            self.key = key
            self.value = value
            self.expected = expected
        }

        enum CodingKeys: String, CodingKey {
            case key = "key"
            case value = "value"
            case expected = "expected"
        }
    }

    /// Persisted JSON from the read that produced the edit. Absence is distinct from JSON null.
    /// Tells its branches apart by `exists`.
    public enum SettingBaseline: Codable, Equatable, Sendable {
        case existsFalse(ExistsFalseVariant)
        case existsTrue(ExistsTrueVariant)

        private enum TagKey: String, CodingKey {
            case tag = "exists"
        }

        public init(from decoder: any Decoder) throws {
            let probe = try decoder.container(keyedBy: TagKey.self)
            switch try probe.decode(Bool.self, forKey: .tag) {
            case false: self = .existsFalse(try ExistsFalseVariant(from: decoder))
            case true: self = .existsTrue(try ExistsTrueVariant(from: decoder))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .existsFalse(let value): try value.encode(to: encoder)
            case .existsTrue(let value): try value.encode(to: encoder)
            }
        }

        public struct ExistsFalseVariant: Codable, Equatable, Sendable {
            public let exists: Bool

            public init(exists: Bool) {
                self.exists = exists
            }

            enum CodingKeys: String, CodingKey {
                case exists = "exists"
            }
        }

        public struct ExistsTrueVariant: Codable, Equatable, Sendable {
            public let exists: Bool
            public let value: JSONValue

            public init(exists: Bool, value: JSONValue) {
                self.exists = exists
                self.value = value
            }

            enum CodingKeys: String, CodingKey {
                case exists = "exists"
                case value = "value"
            }
        }
    }

    public struct Split: Codable, Equatable, Sendable {
        public let id: SplitID
        public let transactionId: TransactionID
        public let recipientId: RecipientID
        public let recipientName: String?
        public let amount: Decimal
        public let amountPaid: Decimal
        public let note: String?
        public let isSettled: Bool
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: SplitID, transactionId: TransactionID, recipientId: RecipientID, recipientName: String? = nil, amount: Decimal, amountPaid: Decimal, note: String? = nil, isSettled: Bool, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.transactionId = transactionId
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.amount = amount
            self.amountPaid = amountPaid
            self.note = note
            self.isSettled = isSettled
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case transactionId = "transaction_id"
            case recipientId = "recipient_id"
            case recipientName = "recipient_name"
            case amount = "amount"
            case amountPaid = "amount_paid"
            case note = "note"
            case isSettled = "is_settled"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }
    }

    public struct SplitList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int?
        public let offset: Int?
        public let items: [OpenAPI.Split]

        public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.Split]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
        }
    }

    /// Owed, paid and remaining amounts converted to the requested currency at the latest stored
    /// exchange rates, per transaction currency. Open splits in a currency without a stored rate are
    /// left out and counted.
    public struct SplitOwed: Codable, Equatable, Sendable {
        public let recipientId: RecipientID
        public let recipientName: String
        public let totalOwed: Decimal
        public let totalPaid: Decimal
        public let remaining: Decimal
        public let splitCount: Int
        /// Open splits left out for want of a stored rate.
        public let unconvertedCount: Int
        public let unconvertedCurrencies: [CurrencyCode]

        public init(recipientId: RecipientID, recipientName: String, totalOwed: Decimal, totalPaid: Decimal, remaining: Decimal, splitCount: Int, unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode]) {
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.totalOwed = totalOwed
            self.totalPaid = totalPaid
            self.remaining = remaining
            self.splitCount = splitCount
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }

        enum CodingKeys: String, CodingKey {
            case recipientId = "recipient_id"
            case recipientName = "recipient_name"
            case totalOwed = "total_owed"
            case totalPaid = "total_paid"
            case remaining = "remaining"
            case splitCount = "split_count"
            case unconvertedCount = "unconverted_count"
            case unconvertedCurrencies = "unconverted_currencies"
        }
    }

    public struct SplitOwedDetail: Codable, Equatable, Sendable {
        public let id: SplitID
        public let transactionId: TransactionID
        public let recipientId: RecipientID
        public let recipientName: String?
        public let amount: Decimal
        public let amountPaid: Decimal
        public let note: String?
        public let isSettled: Bool
        public let createdAt: Instant
        public let updatedAt: Instant
        public let transactionDate: CalendarDay
        public let transactionMemo: String?
        public let transactionAmount: Decimal
        public let transactionCurrency: CurrencyCode
        public let bankAccount: String?
        public let transactionRecipientName: String?
        public let remaining: Decimal

        public init(id: SplitID, transactionId: TransactionID, recipientId: RecipientID, recipientName: String? = nil, amount: Decimal, amountPaid: Decimal, note: String? = nil, isSettled: Bool, createdAt: Instant, updatedAt: Instant, transactionDate: CalendarDay, transactionMemo: String? = nil, transactionAmount: Decimal, transactionCurrency: CurrencyCode, bankAccount: String? = nil, transactionRecipientName: String? = nil, remaining: Decimal) {
            self.id = id
            self.transactionId = transactionId
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.amount = amount
            self.amountPaid = amountPaid
            self.note = note
            self.isSettled = isSettled
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.transactionDate = transactionDate
            self.transactionMemo = transactionMemo
            self.transactionAmount = transactionAmount
            self.transactionCurrency = transactionCurrency
            self.bankAccount = bankAccount
            self.transactionRecipientName = transactionRecipientName
            self.remaining = remaining
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case transactionId = "transaction_id"
            case recipientId = "recipient_id"
            case recipientName = "recipient_name"
            case amount = "amount"
            case amountPaid = "amount_paid"
            case note = "note"
            case isSettled = "is_settled"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case transactionDate = "transaction_date"
            case transactionMemo = "transaction_memo"
            case transactionAmount = "transaction_amount"
            case transactionCurrency = "transaction_currency"
            case bankAccount = "bank_account"
            case transactionRecipientName = "transaction_recipient_name"
            case remaining = "remaining"
        }
    }

    public struct SplitPayment: Codable, Equatable, Sendable {
        public let id: SplitPaymentID
        public let splitId: SplitID
        public let amount: Decimal
        public let note: String?
        public let paidAt: CalendarDay
        public let createdAt: Instant

        public init(id: SplitPaymentID, splitId: SplitID, amount: Decimal, note: String? = nil, paidAt: CalendarDay, createdAt: Instant) {
            self.id = id
            self.splitId = splitId
            self.amount = amount
            self.note = note
            self.paidAt = paidAt
            self.createdAt = createdAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case splitId = "split_id"
            case amount = "amount"
            case note = "note"
            case paidAt = "paid_at"
            case createdAt = "created_at"
        }
    }

    public struct Tag: Codable, Equatable, Sendable {
        public let id: TagID
        public let slug: String
        public let color: String?
        public let isActive: Bool
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: TagID, slug: String, color: String? = nil, isActive: Bool, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.slug = slug
            self.color = color
            self.isActive = isActive
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case slug = "slug"
            case color = "color"
            case isActive = "is_active"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }
    }

    public struct TagCreate: Codable, Equatable, Sendable {
        /// Slugified by the server; empty after normalization returns 400.
        public let slug: String
        public let color: String?

        public init(slug: String, color: String? = nil) {
            self.slug = slug
            self.color = color
        }

        enum CodingKeys: String, CodingKey {
            case slug = "slug"
            case color = "color"
        }
    }

    public struct TagList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int?
        public let offset: Int?
        public let items: [OpenAPI.Tag]

        public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.Tag]) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
        }
    }

    public struct Transaction: Codable, Equatable, Sendable {
        public let id: TransactionID
        /// YYYY-MM-DD
        public let transactionDate: CalendarDay
        /// Stable linked account identity
        public let accountId: AccountID?
        /// True when ordinary income/spending statistics exclude this internal movement.
        public let isTransfer: Bool?
        /// Existing transaction on the other account, when a reciprocal transfer is paired.
        public let transferPeerId: TransactionID?
        /// Origin of transfer classification, including automatic, manual, system or brokerage.
        public let transferSource: String?
        /// Canonical display name projected from the linked account (null when account_id is); use
        /// account_id as the stable identity
        public let bankAccount: String?
        public let recipientId: RecipientID?
        public let recipientName: String?
        public let memo: String?
        public let amount: Decimal
        public let amountEur: Decimal?
        /// Additive (ADR-216). Present only on a normalize_to_eur read whose row currency has no stored
        /// rate: `amount_eur` then holds the native amount, exactly as on a read without
        /// normalize_to_eur.
        public let amountEurUnconverted: Bool?
        public let currency: CurrencyCode?
        public let balance: Decimal?
        /// Per-account, per-currency running balance over the filtered set before pagination. The
        /// latest preceding stored statement balance resets the cumulative amount; later unstamped rows
        /// advance it. Present only when include_balance=true. Rows with no currency are treated as
        /// EUR.
        public let runningBalance: Decimal?
        public let categoryId: CategoryID?
        /// Format: GENERAL:DETAIL
        public let categoryName: String?
        public let comment: String?
        /// False when the transaction is excluded from totals and statistics.
        public let isActive: Bool?
        /// Tags attached to this transaction
        public let tags: [OpenAPI.TransactionTagRef]?
        public let createdAt: Instant?
        public let updatedAt: Instant?
        public let links: [OpenAPI.Link]

        public init(id: TransactionID, transactionDate: CalendarDay, accountId: AccountID? = nil, isTransfer: Bool? = nil, transferPeerId: TransactionID? = nil, transferSource: String? = nil, bankAccount: String? = nil, recipientId: RecipientID? = nil, recipientName: String? = nil, memo: String? = nil, amount: Decimal, amountEur: Decimal? = nil, amountEurUnconverted: Bool? = nil, currency: CurrencyCode? = nil, balance: Decimal? = nil, runningBalance: Decimal? = nil, categoryId: CategoryID? = nil, categoryName: String? = nil, comment: String? = nil, isActive: Bool? = nil, tags: [OpenAPI.TransactionTagRef]? = nil, createdAt: Instant? = nil, updatedAt: Instant? = nil, links: [OpenAPI.Link]) {
            self.id = id
            self.transactionDate = transactionDate
            self.accountId = accountId
            self.isTransfer = isTransfer
            self.transferPeerId = transferPeerId
            self.transferSource = transferSource
            self.bankAccount = bankAccount
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.memo = memo
            self.amount = amount
            self.amountEur = amountEur
            self.amountEurUnconverted = amountEurUnconverted
            self.currency = currency
            self.balance = balance
            self.runningBalance = runningBalance
            self.categoryId = categoryId
            self.categoryName = categoryName
            self.comment = comment
            self.isActive = isActive
            self.tags = tags
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.links = links
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case transactionDate = "transaction_date"
            case accountId = "account_id"
            case isTransfer = "is_transfer"
            case transferPeerId = "transfer_peer_id"
            case transferSource = "transfer_source"
            case bankAccount = "bank_account"
            case recipientId = "recipient_id"
            case recipientName = "recipient_name"
            case memo = "memo"
            case amount = "amount"
            case amountEur = "amount_eur"
            case amountEurUnconverted = "amount_eur_unconverted"
            case currency = "currency"
            case balance = "balance"
            case runningBalance = "running_balance"
            case categoryId = "category_id"
            case categoryName = "category_name"
            case comment = "comment"
            case isActive = "is_active"
            case tags = "tags"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case links = "links"
        }
    }

    public struct TransactionCreate: Codable, Equatable, Sendable {
        public let transactionDate: CalendarDay
        /// Canonical account identity
        public let accountId: AccountID
        public let recipientId: RecipientID
        public let memo: String?
        public let amount: Decimal
        public let currency: CurrencyCode?
        public let balance: Decimal?
        /// Absent or null files the transaction uncategorized. Validated since 2026-08-11 — before that
        /// this operation forwarded the field raw and a malformed value reached Postgres as a cast
        /// error (500).
        public let categoryId: CategoryID?
        public let comment: String?
        /// Tag slugs to assign (replaces existing tags)
        public let tags: [String]?
        /// Explicit confirmation that a matching active manual transaction is intentional. Omit or
        /// false to retain the default 409 duplicate guard.
        public let allowDuplicate: Bool?

        public init(transactionDate: CalendarDay, accountId: AccountID, recipientId: RecipientID, memo: String? = nil, amount: Decimal, currency: CurrencyCode? = nil, balance: Decimal? = nil, categoryId: CategoryID? = nil, comment: String? = nil, tags: [String]? = nil, allowDuplicate: Bool? = nil) {
            self.transactionDate = transactionDate
            self.accountId = accountId
            self.recipientId = recipientId
            self.memo = memo
            self.amount = amount
            self.currency = currency
            self.balance = balance
            self.categoryId = categoryId
            self.comment = comment
            self.tags = tags
            self.allowDuplicate = allowDuplicate
        }

        enum CodingKeys: String, CodingKey {
            case transactionDate = "transaction_date"
            case accountId = "account_id"
            case recipientId = "recipient_id"
            case memo = "memo"
            case amount = "amount"
            case currency = "currency"
            case balance = "balance"
            case categoryId = "category_id"
            case comment = "comment"
            case tags = "tags"
            case allowDuplicate = "allow_duplicate"
        }
    }

    public struct TransactionList: Codable, Equatable, Sendable {
        public let total: Int
        public let limit: Int
        public let offset: Int
        public let items: [OpenAPI.Transaction]
        public let links: [OpenAPI.Link]
        /// Additive (ADR-216), present only with normalize_to_eur=true. Rows on this page whose
        /// currency has no stored rate; each carries amount_eur_unconverted=true.
        public let unconvertedCount: Int?
        /// Additive (ADR-216), present only with normalize_to_eur=true.
        public let unconvertedCurrencies: [CurrencyCode]?

        public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.Transaction], links: [OpenAPI.Link], unconvertedCount: Int? = nil, unconvertedCurrencies: [CurrencyCode]? = nil) {
            self.total = total
            self.limit = limit
            self.offset = offset
            self.items = items
            self.links = links
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }

        enum CodingKeys: String, CodingKey {
            case total = "total"
            case limit = "limit"
            case offset = "offset"
            case items = "items"
            case links = "links"
            case unconvertedCount = "unconverted_count"
            case unconvertedCurrencies = "unconverted_currencies"
        }
    }

    public struct TransactionParserConfig: Codable, Equatable, Sendable {
        public let dateColumn: String?
        public let recipientColumn: String?
        public let amountColumn: String?
        public let memoColumn: String?
        /// strptime-style date format, default `%Y-%m-%d`.
        public let dateFormat: String?
        /// CSV delimiter, default ','
        public let separator: String?
        /// UTF-8, Latin-1 (latin1, latin-1, iso-8859-1), or windows-1252.
        public let encoding: String?
        /// Physical leading lines before the CSV header.
        public let skipRows: Int?
        public let numberFormat: OpenAPI.CsvNumberFormat?

        public init(dateColumn: String? = nil, recipientColumn: String? = nil, amountColumn: String? = nil, memoColumn: String? = nil, dateFormat: String? = nil, separator: String? = nil, encoding: String? = nil, skipRows: Int? = nil, numberFormat: OpenAPI.CsvNumberFormat? = nil) {
            self.dateColumn = dateColumn
            self.recipientColumn = recipientColumn
            self.amountColumn = amountColumn
            self.memoColumn = memoColumn
            self.dateFormat = dateFormat
            self.separator = separator
            self.encoding = encoding
            self.skipRows = skipRows
            self.numberFormat = numberFormat
        }

        enum CodingKeys: String, CodingKey {
            case dateColumn = "dateColumn"
            case recipientColumn = "recipientColumn"
            case amountColumn = "amountColumn"
            case memoColumn = "memoColumn"
            case dateFormat = "dateFormat"
            case separator = "separator"
            case encoding = "encoding"
            case skipRows = "skipRows"
            case numberFormat = "number_format"
        }
    }

    /// A tag as transaction and planned-transaction reads embed it (no timestamps).
    public struct TransactionTagRef: Codable, Equatable, Sendable {
        public let id: TagID
        public let slug: String
        public let color: String?
        public let isActive: Bool

        public init(id: TagID, slug: String, color: String? = nil, isActive: Bool) {
            self.id = id
            self.slug = slug
            self.color = color
            self.isActive = isActive
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case slug = "slug"
            case color = "color"
            case isActive = "is_active"
        }
    }

    /// PATCH semantics: an explicit null on a nullable field clears the stored value; an absent key
    /// leaves it unchanged.
    public struct TransactionUpdate: Codable, Equatable, Sendable {
        public let transactionDate: CalendarDay?
        public let accountId: AccountID?
        public let recipientId: Nullable<RecipientID>
        public let recipientName: String?
        public let memo: String?
        public let amount: Decimal?
        public let currency: CurrencyCode?
        public let categoryId: Nullable<CategoryID>
        public let categoryName: String?
        public let comment: String?
        public let isActive: Bool?
        /// Tag slugs to assign (replaces existing tags when present)
        public let tags: [String]?

        public init(transactionDate: CalendarDay? = nil, accountId: AccountID? = nil, recipientId: Nullable<RecipientID> = .absent, recipientName: String? = nil, memo: String? = nil, amount: Decimal? = nil, currency: CurrencyCode? = nil, categoryId: Nullable<CategoryID> = .absent, categoryName: String? = nil, comment: String? = nil, isActive: Bool? = nil, tags: [String]? = nil) {
            self.transactionDate = transactionDate
            self.accountId = accountId
            self.recipientId = recipientId
            self.recipientName = recipientName
            self.memo = memo
            self.amount = amount
            self.currency = currency
            self.categoryId = categoryId
            self.categoryName = categoryName
            self.comment = comment
            self.isActive = isActive
            self.tags = tags
        }

        enum CodingKeys: String, CodingKey {
            case transactionDate = "transaction_date"
            case accountId = "account_id"
            case recipientId = "recipient_id"
            case recipientName = "recipient_name"
            case memo = "memo"
            case amount = "amount"
            case currency = "currency"
            case categoryId = "category_id"
            case categoryName = "category_name"
            case comment = "comment"
            case isActive = "is_active"
            case tags = "tags"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.transactionDate = try container.decodeIfPresent(CalendarDay.self, forKey: .transactionDate)
            self.accountId = try container.decodeIfPresent(AccountID.self, forKey: .accountId)
            self.recipientId = try container.decodeNullable(RecipientID.self, forKey: .recipientId)
            self.recipientName = try container.decodeIfPresent(String.self, forKey: .recipientName)
            self.memo = try container.decodeIfPresent(String.self, forKey: .memo)
            self.amount = try container.decodeIfPresent(Decimal.self, forKey: .amount)
            self.currency = try container.decodeIfPresent(CurrencyCode.self, forKey: .currency)
            self.categoryId = try container.decodeNullable(CategoryID.self, forKey: .categoryId)
            self.categoryName = try container.decodeIfPresent(String.self, forKey: .categoryName)
            self.comment = try container.decodeIfPresent(String.self, forKey: .comment)
            self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
            self.tags = try container.decodeIfPresent([String].self, forKey: .tags)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(transactionDate, forKey: .transactionDate)
            try container.encodeIfPresent(accountId, forKey: .accountId)
            try container.encodeNullable(recipientId, forKey: .recipientId)
            try container.encodeIfPresent(recipientName, forKey: .recipientName)
            try container.encodeIfPresent(memo, forKey: .memo)
            try container.encodeIfPresent(amount, forKey: .amount)
            try container.encodeIfPresent(currency, forKey: .currency)
            try container.encodeNullable(categoryId, forKey: .categoryId)
            try container.encodeIfPresent(categoryName, forKey: .categoryName)
            try container.encodeIfPresent(comment, forKey: .comment)
            try container.encodeIfPresent(isActive, forKey: .isActive)
            try container.encodeIfPresent(tags, forKey: .tags)
        }
    }

    /// Additive (ADR-216). An amount without a stored exchange rate is left out of every figure of the
    /// response, never added 1:1 or at a constant. `unconverted_count` counts the records left out
    /// (transactions unless the operation says otherwise) and `unconverted_currencies` lists their
    /// currencies, sorted. Both are zero/empty when every amount converted.
    public struct UnconvertedAmounts: Codable, Equatable, Sendable {
        public let unconvertedCount: Int
        public let unconvertedCurrencies: [CurrencyCode]

        public init(unconvertedCount: Int, unconvertedCurrencies: [CurrencyCode]) {
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }

        enum CodingKeys: String, CodingKey {
            case unconvertedCount = "unconverted_count"
            case unconvertedCurrencies = "unconverted_currencies"
        }
    }

    public struct WatchlistData: Codable, Equatable, Sendable {
        public let items: [OpenAPI.WatchlistItem]
        public let total: Int
        public let limit: Int
        public let offset: Int

        public init(items: [OpenAPI.WatchlistItem], total: Int, limit: Int, offset: Int) {
            self.items = items
            self.total = total
            self.limit = limit
            self.offset = offset
        }

        enum CodingKeys: String, CodingKey {
            case items = "items"
            case total = "total"
            case limit = "limit"
            case offset = "offset"
        }
    }

    public struct WatchlistItem: Codable, Equatable, Sendable {
        public let id: WatchlistItemID
        public let name: String
        public let symbol: String?
        public let assetClass: AssetClass
        public let targetPrice: Decimal
        public let currency: CurrencyCode
        public let notes: String?
        public let priceProviderId: String?
        /// Live price snapshotted when the item was added (ADR-097 backtest).
        public let addedPrice: Decimal?
        public let createdAt: Instant
        public let updatedAt: Instant

        public init(id: WatchlistItemID, name: String, symbol: String? = nil, assetClass: AssetClass, targetPrice: Decimal, currency: CurrencyCode, notes: String? = nil, priceProviderId: String? = nil, addedPrice: Decimal? = nil, createdAt: Instant, updatedAt: Instant) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.assetClass = assetClass
            self.targetPrice = targetPrice
            self.currency = currency
            self.notes = notes
            self.priceProviderId = priceProviderId
            self.addedPrice = addedPrice
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case symbol = "symbol"
            case assetClass = "asset_class"
            case targetPrice = "target_price"
            case currency = "currency"
            case notes = "notes"
            case priceProviderId = "price_provider_id"
            case addedPrice = "added_price"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }

        /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
        public enum AssetClass: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
            case stock
            case etf
            case crypto
            case metals
            case unknown(String)

            public static var allKnownCases: [AssetClass] {
                [.stock, .etf, .crypto, .metals]
            }

            public static var allCases: [AssetClass] { allKnownCases }

            public init(rawValue: String) {
                switch rawValue {
                case "stock": self = .stock
                case "etf": self = .etf
                case "crypto": self = .crypto
                case "metals": self = .metals
                default: self = .unknown(rawValue)
                }
            }

            public var rawValue: String {
                switch self {
                case .stock: return "stock"
                case .etf: return "etf"
                case .crypto: return "crypto"
                case .metals: return "metals"
                case .unknown(let value): return value
                }
            }

            public init(from decoder: any Decoder) throws {
                self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(rawValue)
            }
        }
    }
}

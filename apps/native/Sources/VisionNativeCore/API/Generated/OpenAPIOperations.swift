// Hand-maintained Swift source (ADR-280). It was once generated from openapi.yaml;
// that generator is gone and this file is now the source of truth: edit it directly.

public import Foundation

/// One struct per OpenAPI operationId the app calls; `operationIds` lists them.
public enum OpenAPIOperations {
    public static let operationIds = ["getExchangeRates", "refreshExchangeRates", "adminDatabaseStats", "adminProvidersHealth", "adminProviderProbe", "adminMetricsRequests", "adminListEndpoints", "getSetting", "getSettings", "researchListProviderKeys", "researchSetProviderKey", "researchClearProviderKey", "adminDatabaseVacuum", "adminGetTableSchema", "adminGetTableRows", "adminMutateTableRows", "getPlannedTransactions", "createPlannedTransaction", "updatePlannedTransaction", "deletePlannedTransaction", "executePlannedTransaction", "getPlannedMatchSuggestions", "getRecurringPatterns", "getRecipients", "getRecipient", "getAccounts", "getCategoryTree", "createCategory", "getTags", "createTag", "getTransactions", "saveSetting", "getSupportedAdapters", "getCustomParsers", "createCustomParser", "updateCustomParser", "deleteCustomParser", "getImportBatches", "deleteImportBatch", "previewImportBatch", "overrideImportRow", "overrideImportRowCategory", "commitImportBatch", "updateRecipient", "getInfoBanks", "exportTransactionsCsv", "exportTransactionsJson", "getTransaction", "createTransaction", "updateTransaction", "deleteTransaction", "bulkUpdateTransactions", "getTransactionAttachments", "downloadAttachment", "deleteAttachment", "bulkDeleteTransactions", "bulkExportTransactions", "bulkTagTransactions", "markTransfer", "createRecipient", "getSplitsByTransaction", "createSplit", "createSplitBatch", "createBulkSplits", "getSplitsOwed", "getSplitOwedByRecipient", "exportSplitsOwedCsv", "paySplit", "getSplitPayments", "settleSplit", "settleAllSplitsForRecipient", "deleteSplit", "createAccount", "updateAccount", "deleteAccount", "previewAccountPortfolioLots", "closeAccount", "mergeAccounts", "previewAccountMerge", "setAccountOpeningBalance", "reconcileAccount", "setAccountStatementBalance", "bulkRetagPortfolioTransactions", "getPortfolioSummary", "createCategoryNode", "updateCategoryNode", "deleteCategoryNode", "mergeCategoryNode", "deleteRecipient", "mergeRecipient", "unmergeRecipient", "getRecipientPatterns", "createRecipientPattern", "previewRecipientPattern", "updateRecipientPattern", "deleteRecipientPattern", "getMonthlySummary", "getAverageVsCurrent", "getBankBalances", "getNetWorth", "getCashflowForecastMethods", "getCashflowForecastRolling", "getCashflowForecastAccuracy", "getTransactionCount", "getCategories", "getCategoryPivot", "getRecipientInsights", "getRecipientByYear", "getSankey", "getInsightsDigest", "dismissInsight", "getSavedCharts", "createSavedChart", "updateSavedChart", "deleteSavedChart", "getRecipientPivot", "getTagPivot", "computeBelgianTax", "getBelgianTaxOverview", "saveSettings", "getBelgianTaxDashboard", "getDeductionCandidates", "getInvestments", "createInvestment", "updateInvestment", "deleteInvestment", "getInvestment", "getInvestmentTransactions", "createInvestmentTransaction", "updatePortfolioTransaction", "deletePortfolioTransaction", "getPortfolioPerformance", "getPortfolioPerformanceByBroker", "getPortfolioExposure", "upsertPortfolioExposureSources", "getPortfolioExposureClassifications", "savePortfolioExposureClassifications", "refreshInvestmentPrices", "listInvestmentProviders", "getInvestmentPriceHistory", "getInvestmentSummary", "marketQuote", "marketNews", "marketChart", "computeRebalance", "computeCommitmentAwareCash", "getBulkPortfolioTransactions", "getPortfolioParsers", "createPortfolioParser", "updatePortfolioParser", "deletePortfolioParser", "getPortfolioImportBatches", "getPortfolioImportBatch", "deletePortfolioImportBatch", "previewPortfolioImportBatch", "portfolioImportRowInvestmentOverride", "portfolioImportRowsInvestmentOverride", "previewPortfolioImportReconciliation", "commitReviewedPortfolioImports", "commitPortfolioImportBatch", "getBelgianPortfolioTaxDashboard", "getAnalysisCatalog", "executeAnalysis", "cancelAnalysis", "drillAnalysis", "executeAnalysisPivot", "evaluateAnalysisExtension", "listSavedAnalyses", "getSavedAnalysis", "createSavedAnalysis", "updateSavedAnalysis", "deleteSavedAnalysis", "runSavedAnalysis", "listSavedAnalysisVersions", "restoreSavedAnalysisVersion", "generateAnalysisProposal", "previewAnalysisProposal", "applyAnalysisProposal", "listAnalysisMonitors", "createAnalysisMonitor", "patchAnalysisMonitor", "deleteAnalysisMonitor", "checkAnalysisMonitor", "listAnalysisMonitorObservations", "listAnalysisMonitorNotifications", "readAnalysisMonitorNotification", "listResearchDossiers", "researchSearch", "researchChart", "researchScorecard", "researchAnalyst", "researchNews", "marketSearch", "getWatchlist", "addToWatchlist", "updateWatchlistItem", "deleteWatchlistItem", "researchListMappings", "researchResolveMappings", "researchSaveMappings", "researchDeleteMapping", "researchAuditMappings", "researchPortfolioForecast", "researchMacroSearch", "researchMacroSeries", "createResearchDossier", "getResearchDossier", "updateResearchDossier", "deleteResearchDossier", "listResearchDossierVersions", "restoreResearchDossier", "exportResearchDossiers", "exportResearchDossier", "listAiResearchDocuments", "getAiStatus", "getAiModels", "getAiModelFit", "warmAiModel", "releaseAiModel", "getAiConversations", "createAiConversation", "getAiConversation", "updateAiConversation", "deleteAiConversation", "createAiInvestigation", "getAiInvestigation", "deleteAiInvestigation", "resumeAiInvestigation", "cancelAiInvestigation", "deleteAiResearchDocument", "getInsightsCount", "getAccountTotals", "getNetWorthByAccount", "getPlannedTotals"]
}

extension OpenAPIOperations {
    /// GET /api/info/exchange-rates: Get cached FX exchange rates
    public struct GetExchangeRates: APIOperation {
        public typealias Response = OpenAPI.ExchangeRates
        public static let operationId = "getExchangeRates"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/exchange-rates"

        /// Serve the stored rates without starting a background refresh when they are stale (default
        /// false). Accepts true/false/1/0.
        public var dbOnly: Bool?

        public init(dbOnly: Bool? = nil) {
            self.dbOnly = dbOnly
        }

        public var path: String { "/api/info/exchange-rates" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let dbOnly { items.append(URLQueryItem(name: "db_only", value: APIQuery.value(dbOnly))) }
            return items
        }
    }

    /// POST /api/info/exchange-rates/refresh: Force-refresh FX exchange rates from provider
    public struct RefreshExchangeRates: APIOperation {
        public typealias Response = OpenAPI.InfoMessage
        public static let operationId = "refreshExchangeRates"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/info/exchange-rates/refresh"

        public init() {}

        public var path: String { "/api/info/exchange-rates/refresh" }
    }

    /// GET /api/admin/database/stats: Database size and table row counts
    public struct AdminDatabaseStats: APIOperation {
        public typealias Response = OpenAPI.DbStats
        public static let operationId = "adminDatabaseStats"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/admin/database/stats"

        public init() {}

        public var path: String { "/api/admin/database/stats" }
    }

    /// GET /api/admin/providers/health: Check all price-provider health
    public struct AdminProvidersHealth: APIOperation {
        public typealias Response = OpenAPI.ProviderHealthList
        public static let operationId = "adminProvidersHealth"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/admin/providers/health"

        public init() {}

        public var path: String { "/api/admin/providers/health" }
    }

    /// POST /api/admin/providers/{provider}/probe: Probe specific price provider
    public struct AdminProviderProbe: APIOperation {
        public typealias Response = OpenAPI.ProbeResult
        public static let operationId = "adminProviderProbe"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/admin/providers/{provider}/probe"

        public var provider: String

        public init(provider: String) {
            self.provider = provider
        }

        public var path: String { "/api/admin/providers/\(APIPath.segment(APIQuery.value(provider)))/probe" }
    }

    /// GET /api/admin/metrics/requests: Get request metrics (rate, errors, latencies)
    public struct AdminMetricsRequests: APIOperation {
        public typealias Response = OpenAPI.RouteMetricList
        public static let operationId = "adminMetricsRequests"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/admin/metrics/requests"

        public init() {}

        public var path: String { "/api/admin/metrics/requests" }
    }

    /// GET /api/admin/endpoints: List all registered API endpoints
    public struct AdminListEndpoints: APIOperation {
        public typealias Response = OpenAPI.EndpointList
        public static let operationId = "adminListEndpoints"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/admin/endpoints"

        public init() {}

        public var path: String { "/api/admin/endpoints" }
    }

    /// GET /api/settings/{key}: Get single setting
    public struct GetSetting: APIOperation {
        public typealias Response = OpenAPI.Setting
        public static let operationId = "getSetting"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/settings/{key}"

        public var key: String

        public init(key: String) {
            self.key = key
        }

        public var path: String { "/api/settings/\(APIPath.segment(APIQuery.value(key)))" }
    }

    /// GET /api/settings: Get all settings
    public struct GetSettings: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getSettings"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/settings"

        /// Return data as {settings, expected} maps from the same database read. Only the literal
        /// values `true` and `false` are accepted; any other value or a repeated key returns 400.
        public var withBaselines: Bool?

        public init(withBaselines: Bool? = nil) {
            self.withBaselines = withBaselines
        }

        public var path: String { "/api/settings" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let withBaselines { items.append(URLQueryItem(name: "withBaselines", value: APIQuery.value(withBaselines))) }
            return items
        }
    }

    /// GET /api/research/provider-keys: List keyed-provider API-key statuses (masked; never the full
    /// key)
    public struct ResearchListProviderKeys: APIOperation {
        public typealias Response = OpenAPI.ResearchProviderKeysEnvelope
        public static let operationId = "researchListProviderKeys"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/provider-keys"

        public init() {}

        public var path: String { "/api/research/provider-keys" }
    }

    /// PUT /api/research/provider-keys/{provider}: Set or replace a provider's API key (takes effect
    /// immediately)
    public struct ResearchSetProviderKey: APIOperation {
        public typealias Response = OpenAPI.ResearchProviderKeysEnvelope
        public static let operationId = "researchSetProviderKey"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/research/provider-keys/{provider}"

        public var provider: String
        public var body: Body

        public init(provider: String, body: Body) {
            self.provider = provider
            self.body = body
        }

        public var path: String { "/api/research/provider-keys/\(APIPath.segment(APIQuery.value(provider)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let apiKey: String

            public init(apiKey: String) {
                self.apiKey = apiKey
            }

            enum CodingKeys: String, CodingKey {
                case apiKey = "api_key"
            }
        }
    }

    /// DELETE /api/research/provider-keys/{provider}: Clear a provider's stored API key (env fallback
    /// then applies)
    public struct ResearchClearProviderKey: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "researchClearProviderKey"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/research/provider-keys/{provider}"

        public var provider: String

        public init(provider: String) {
            self.provider = provider
        }

        public var path: String { "/api/research/provider-keys/\(APIPath.segment(APIQuery.value(provider)))" }
    }

    /// POST /api/admin/database/vacuum: Run VACUUM ANALYZE on database
    public struct AdminDatabaseVacuum: APIOperation {
        public typealias Response = OpenAPI.DbVacuumResult
        public static let operationId = "adminDatabaseVacuum"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/admin/database/vacuum"

        public var body: Body?

        public init(body: Body? = nil) {
            self.body = body
        }

        public var path: String { "/api/admin/database/vacuum" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }

        public struct Body: Codable, Equatable, Sendable {
            /// User table to vacuum; omit or null for every table
            public let table: String?

            public init(table: String? = nil) {
                self.table = table
            }

            enum CodingKeys: String, CodingKey {
                case table = "table"
            }
        }
    }

    /// GET /api/admin/database/tables/{table}/schema: Get a table's column metadata (Data Editor,
    /// ADR-101)
    public struct AdminGetTableSchema: APIOperation {
        public typealias Response = OpenAPI.DbEditorTableSchema
        public static let operationId = "adminGetTableSchema"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/admin/database/tables/{table}/schema"

        /// Table name (validated against the live catalog)
        public var table: String

        public init(table: String) {
            self.table = table
        }

        public var path: String { "/api/admin/database/tables/\(APIPath.segment(APIQuery.value(table)))/schema" }
    }

    /// GET /api/admin/database/tables/{table}/rows: Read paginated rows from a table (Data Editor,
    /// ADR-101)
    public struct AdminGetTableRows: APIOperation {
        public typealias Response = OpenAPI.DbEditorRows
        public static let operationId = "adminGetTableRows"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/admin/database/tables/{table}/rows"

        public var table: String
        public var limit: Int?
        /// Opaque continuation cursor returned by the preceding page. It is bound to the table, sort,
        /// direction, and filters.
        public var cursor: String?
        public var orderBy: String?
        public var dir: String?
        /// JSON-encoded array of `{ column, op?, value? }` objects; `column` and `op` are strings.
        /// Invalid JSON, a non-array, or a non-object entry returns 400.
        public var filters: String?

        public init(table: String, limit: Int? = nil, cursor: String? = nil, orderBy: String? = nil, dir: String? = nil, filters: String? = nil) {
            self.table = table
            self.limit = limit
            self.cursor = cursor
            self.orderBy = orderBy
            self.dir = dir
            self.filters = filters
        }

        public var path: String { "/api/admin/database/tables/\(APIPath.segment(APIQuery.value(table)))/rows" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let cursor { items.append(URLQueryItem(name: "cursor", value: APIQuery.value(cursor))) }
            if let orderBy { items.append(URLQueryItem(name: "orderBy", value: APIQuery.value(orderBy))) }
            if let dir { items.append(URLQueryItem(name: "dir", value: APIQuery.value(dir))) }
            if let filters { items.append(URLQueryItem(name: "filters", value: APIQuery.value(filters))) }
            return items
        }
    }

    /// POST /api/admin/database/tables/{table}/mutate: Apply row mutations to a table (Data Editor,
    /// ADR-101)
    public struct AdminMutateTableRows: APIOperation {
        public typealias Response = OpenAPI.DbEditorMutationResult
        public static let operationId = "adminMutateTableRows"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/admin/database/tables/{table}/mutate"

        public var table: String
        public var body: Body

        public init(table: String, body: Body) {
            self.table = table
            self.body = body
        }

        public var path: String { "/api/admin/database/tables/\(APIPath.segment(APIQuery.value(table)))/mutate" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Preview the SQL statements without applying them. Must be a JSON boolean; a string such as
            /// "true" returns 400.
            public let dryRun: Bool?
            public let changes: [ChangesItem]

            public init(dryRun: Bool? = nil, changes: [ChangesItem]) {
                self.dryRun = dryRun
                self.changes = changes
            }

            enum CodingKeys: String, CodingKey {
                case dryRun = "dryRun"
                case changes = "changes"
            }

            public struct ChangesItem: Codable, Equatable, Sendable {
                public let op: Op
                /// Primary-key column values (required for update/delete)
                public let pk: JSONValue?
                /// Column values for an insert
                public let values: JSONValue?
                /// Column values to write for an update
                public let set: JSONValue?
                /// Optimistic-concurrency token captured at read time
                public let xmin: Xmin?

                public init(op: Op, pk: JSONValue? = nil, values: JSONValue? = nil, set: JSONValue? = nil, xmin: Xmin? = nil) {
                    self.op = op
                    self.pk = pk
                    self.values = values
                    self.set = set
                    self.xmin = xmin
                }

                enum CodingKeys: String, CodingKey {
                    case op = "op"
                    case pk = "pk"
                    case values = "values"
                    case set = "set"
                    case xmin = "xmin"
                }

                /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
                public enum Op: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                    case insert
                    case update
                    case delete
                    case unknown(String)

                    public static var allKnownCases: [Op] {
                        [.insert, .update, .delete]
                    }

                    public static var allCases: [Op] { allKnownCases }

                    public init(rawValue: String) {
                        switch rawValue {
                        case "insert": self = .insert
                        case "update": self = .update
                        case "delete": self = .delete
                        default: self = .unknown(rawValue)
                        }
                    }

                    public var rawValue: String {
                        switch self {
                        case .insert: return "insert"
                        case .update: return "update"
                        case .delete: return "delete"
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

                /// Optimistic-concurrency token captured at read time
                /// One of string, number; decoded by its JSON type.
                public enum Xmin: Codable, Equatable, Sendable {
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
                            Xmin.self,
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
        }
    }

    /// GET /api/planned-transactions: List planned transactions
    public struct GetPlannedTransactions: APIOperation {
        public typealias Response = OpenAPI.PlannedTransactionList
        public static let operationId = "getPlannedTransactions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/planned-transactions"

        public var limit: Int?
        public var offset: Int?
        public var bankAccount: String?
        /// Exact account foreign-key filter; takes precedence over bank_account.
        public var accountId: AccountID?
        public var isRecurring: Bool?
        public var isExecuted: Bool?
        /// true (the default) lists active payments only; false includes paused ones.
        public var active: Bool?

        public init(limit: Int? = nil, offset: Int? = nil, bankAccount: String? = nil, accountId: AccountID? = nil, isRecurring: Bool? = nil, isExecuted: Bool? = nil, active: Bool? = nil) {
            self.limit = limit
            self.offset = offset
            self.bankAccount = bankAccount
            self.accountId = accountId
            self.isRecurring = isRecurring
            self.isExecuted = isExecuted
            self.active = active
        }

        public var path: String { "/api/planned-transactions" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            if let bankAccount { items.append(URLQueryItem(name: "bank_account", value: APIQuery.value(bankAccount))) }
            if let accountId { items.append(URLQueryItem(name: "account_id", value: APIQuery.value(accountId))) }
            if let isRecurring { items.append(URLQueryItem(name: "is_recurring", value: APIQuery.value(isRecurring))) }
            if let isExecuted { items.append(URLQueryItem(name: "is_executed", value: APIQuery.value(isExecuted))) }
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            return items
        }
    }

    /// POST /api/planned-transactions: Create planned transaction
    public struct CreatePlannedTransaction: APIOperation {
        public typealias Response = OpenAPI.PlannedTransaction
        public static let operationId = "createPlannedTransaction"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/planned-transactions"

        public var body: OpenAPI.PlannedTransactionCreate

        public init(body: OpenAPI.PlannedTransactionCreate) {
            self.body = body
        }

        public var path: String { "/api/planned-transactions" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// PATCH /api/planned-transactions/{id}: Update planned transaction
    public struct UpdatePlannedTransaction: APIOperation {
        public typealias Response = OpenAPI.PlannedTransaction
        public static let operationId = "updatePlannedTransaction"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/planned-transactions/{id}"

        public var id: PlannedTransactionID
        public var body: Body

        public init(id: PlannedTransactionID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/planned-transactions/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let plannedDate: CalendarDay?
            /// Canonical account identity (the retired bank_account string is rejected)
            public let accountId: AccountID?
            public let recipientId: RecipientID?
            public let memo: String?
            public let amount: Decimal?
            public let currency: CurrencyCode?
            public let categoryId: CategoryID?
            public let comment: String?
            public let url: String?
            public let isRecurring: Bool?
            public let recurrencePattern: String?
            public let recurrenceEndDate: Nullable<CalendarDay>
            public let maxOccurrences: Nullable<Int>
            public let isActive: Bool?
            public let isLoan: Bool?
            public let loanType: OpenAPI.PlannedLoanType?
            public let loanPrincipal: Decimal?
            public let loanAnnualInterestRate: Decimal?
            public let loanTermMonths: Int?
            public let loanStartDate: CalendarDay?
            public let loanPaymentDay: Int?
            /// Tag slugs; replaces the attached set
            public let tags: [String]?

            public init(plannedDate: CalendarDay? = nil, accountId: AccountID? = nil, recipientId: RecipientID? = nil, memo: String? = nil, amount: Decimal? = nil, currency: CurrencyCode? = nil, categoryId: CategoryID? = nil, comment: String? = nil, url: String? = nil, isRecurring: Bool? = nil, recurrencePattern: String? = nil, recurrenceEndDate: Nullable<CalendarDay> = .absent, maxOccurrences: Nullable<Int> = .absent, isActive: Bool? = nil, isLoan: Bool? = nil, loanType: OpenAPI.PlannedLoanType? = nil, loanPrincipal: Decimal? = nil, loanAnnualInterestRate: Decimal? = nil, loanTermMonths: Int? = nil, loanStartDate: CalendarDay? = nil, loanPaymentDay: Int? = nil, tags: [String]? = nil) {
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
                self.isActive = isActive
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
                case isActive = "is_active"
                case isLoan = "is_loan"
                case loanType = "loan_type"
                case loanPrincipal = "loan_principal"
                case loanAnnualInterestRate = "loan_annual_interest_rate"
                case loanTermMonths = "loan_term_months"
                case loanStartDate = "loan_start_date"
                case loanPaymentDay = "loan_payment_day"
                case tags = "tags"
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.plannedDate = try container.decodeIfPresent(CalendarDay.self, forKey: .plannedDate)
                self.accountId = try container.decodeIfPresent(AccountID.self, forKey: .accountId)
                self.recipientId = try container.decodeIfPresent(RecipientID.self, forKey: .recipientId)
                self.memo = try container.decodeIfPresent(String.self, forKey: .memo)
                self.amount = try container.decodeIfPresent(Decimal.self, forKey: .amount)
                self.currency = try container.decodeIfPresent(CurrencyCode.self, forKey: .currency)
                self.categoryId = try container.decodeIfPresent(CategoryID.self, forKey: .categoryId)
                self.comment = try container.decodeIfPresent(String.self, forKey: .comment)
                self.url = try container.decodeIfPresent(String.self, forKey: .url)
                self.isRecurring = try container.decodeIfPresent(Bool.self, forKey: .isRecurring)
                self.recurrencePattern = try container.decodeIfPresent(String.self, forKey: .recurrencePattern)
                self.recurrenceEndDate = try container.decodeNullable(CalendarDay.self, forKey: .recurrenceEndDate)
                self.maxOccurrences = try container.decodeNullable(Int.self, forKey: .maxOccurrences)
                self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
                self.isLoan = try container.decodeIfPresent(Bool.self, forKey: .isLoan)
                self.loanType = try container.decodeIfPresent(OpenAPI.PlannedLoanType.self, forKey: .loanType)
                self.loanPrincipal = try container.decodeIfPresent(Decimal.self, forKey: .loanPrincipal)
                self.loanAnnualInterestRate = try container.decodeIfPresent(Decimal.self, forKey: .loanAnnualInterestRate)
                self.loanTermMonths = try container.decodeIfPresent(Int.self, forKey: .loanTermMonths)
                self.loanStartDate = try container.decodeIfPresent(CalendarDay.self, forKey: .loanStartDate)
                self.loanPaymentDay = try container.decodeIfPresent(Int.self, forKey: .loanPaymentDay)
                self.tags = try container.decodeIfPresent([String].self, forKey: .tags)
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(plannedDate, forKey: .plannedDate)
                try container.encodeIfPresent(accountId, forKey: .accountId)
                try container.encodeIfPresent(recipientId, forKey: .recipientId)
                try container.encodeIfPresent(memo, forKey: .memo)
                try container.encodeIfPresent(amount, forKey: .amount)
                try container.encodeIfPresent(currency, forKey: .currency)
                try container.encodeIfPresent(categoryId, forKey: .categoryId)
                try container.encodeIfPresent(comment, forKey: .comment)
                try container.encodeIfPresent(url, forKey: .url)
                try container.encodeIfPresent(isRecurring, forKey: .isRecurring)
                try container.encodeIfPresent(recurrencePattern, forKey: .recurrencePattern)
                try container.encodeNullable(recurrenceEndDate, forKey: .recurrenceEndDate)
                try container.encodeNullable(maxOccurrences, forKey: .maxOccurrences)
                try container.encodeIfPresent(isActive, forKey: .isActive)
                try container.encodeIfPresent(isLoan, forKey: .isLoan)
                try container.encodeIfPresent(loanType, forKey: .loanType)
                try container.encodeIfPresent(loanPrincipal, forKey: .loanPrincipal)
                try container.encodeIfPresent(loanAnnualInterestRate, forKey: .loanAnnualInterestRate)
                try container.encodeIfPresent(loanTermMonths, forKey: .loanTermMonths)
                try container.encodeIfPresent(loanStartDate, forKey: .loanStartDate)
                try container.encodeIfPresent(loanPaymentDay, forKey: .loanPaymentDay)
                try container.encodeIfPresent(tags, forKey: .tags)
            }
        }
    }

    /// DELETE /api/planned-transactions/{id}: Delete planned transaction
    public struct DeletePlannedTransaction: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deletePlannedTransaction"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/planned-transactions/{id}"

        public var id: PlannedTransactionID

        public init(id: PlannedTransactionID) {
            self.id = id
        }

        public var path: String { "/api/planned-transactions/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/planned-transactions/{id}/execute: Link a real transaction and advance the planned
    /// payment
    public struct ExecutePlannedTransaction: APIOperation {
        public typealias Response = OpenAPI.PlannedTransaction
        public static let operationId = "executePlannedTransaction"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/planned-transactions/{id}/execute"

        public var id: PlannedTransactionID
        public var body: Body

        public init(id: PlannedTransactionID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/planned-transactions/\(APIPath.segment(APIQuery.value(id)))/execute" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let executedTransactionId: TransactionID
            public let executionDate: CalendarDay?

            public init(executedTransactionId: TransactionID, executionDate: CalendarDay? = nil) {
                self.executedTransactionId = executedTransactionId
                self.executionDate = executionDate
            }

            enum CodingKeys: String, CodingKey {
                case executedTransactionId = "executed_transaction_id"
                case executionDate = "execution_date"
            }
        }
    }

    /// GET /api/planned-transactions/match-suggestions: List planned payments with likely-matching
    /// unlinked transactions
    public struct GetPlannedMatchSuggestions: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getPlannedMatchSuggestions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/planned-transactions/match-suggestions"

        public init() {}

        public var path: String { "/api/planned-transactions/match-suggestions" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let items: [ItemsItem]

            public init(total: Int, items: [ItemsItem]) {
                self.total = total
                self.items = items
            }

            enum CodingKeys: String, CodingKey {
                case total = "total"
                case items = "items"
            }

            public struct ItemsItem: Codable, Equatable, Sendable {
                public let planned: Planned?
                public let candidates: [CandidatesItem]?

                public init(planned: Planned? = nil, candidates: [CandidatesItem]? = nil) {
                    self.planned = planned
                    self.candidates = candidates
                }

                enum CodingKeys: String, CodingKey {
                    case planned = "planned"
                    case candidates = "candidates"
                }

                public struct Planned: Codable, Equatable, Sendable {
                    public let id: PlannedTransactionID?
                    public let recipientId: RecipientID?
                    public let recipientName: String?
                    public let amount: Decimal?
                    public let plannedDate: String?
                    public let currency: CurrencyCode?
                    public let isRecurring: Bool?

                    public init(id: PlannedTransactionID? = nil, recipientId: RecipientID? = nil, recipientName: String? = nil, amount: Decimal? = nil, plannedDate: String? = nil, currency: CurrencyCode? = nil, isRecurring: Bool? = nil) {
                        self.id = id
                        self.recipientId = recipientId
                        self.recipientName = recipientName
                        self.amount = amount
                        self.plannedDate = plannedDate
                        self.currency = currency
                        self.isRecurring = isRecurring
                    }

                    enum CodingKeys: String, CodingKey {
                        case id = "id"
                        case recipientId = "recipient_id"
                        case recipientName = "recipient_name"
                        case amount = "amount"
                        case plannedDate = "planned_date"
                        case currency = "currency"
                        case isRecurring = "is_recurring"
                    }
                }

                public struct CandidatesItem: Codable, Equatable, Sendable {
                    public let id: TransactionID?
                    public let recipientName: String?
                    public let amount: Decimal?
                    public let transactionDate: String?
                    public let currency: CurrencyCode?
                    public let memo: String?

                    public init(id: TransactionID? = nil, recipientName: String? = nil, amount: Decimal? = nil, transactionDate: String? = nil, currency: CurrencyCode? = nil, memo: String? = nil) {
                        self.id = id
                        self.recipientName = recipientName
                        self.amount = amount
                        self.transactionDate = transactionDate
                        self.currency = currency
                        self.memo = memo
                    }

                    enum CodingKeys: String, CodingKey {
                        case id = "id"
                        case recipientName = "recipient_name"
                        case amount = "amount"
                        case transactionDate = "transaction_date"
                        case currency = "currency"
                        case memo = "memo"
                    }
                }
            }
        }
    }

    /// GET /api/info/recurring-patterns: Detect recurring transaction patterns
    public struct GetRecurringPatterns: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getRecurringPatterns"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/recurring-patterns"

        public init() {}

        public var path: String { "/api/info/recurring-patterns" }
    }

    /// GET /api/recipients: List recipients
    public struct GetRecipients: APIOperation {
        public typealias Response = OpenAPI.RecipientList
        public static let operationId = "getRecipients"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/recipients"

        public var limit: Int?
        public var offset: Int?
        public var name: String?
        /// Truncated to 200 characters.
        public var search: String?
        /// Empty means no filter; any other non-id value returns 400.
        public var defaultCategoryId: CategoryID?
        /// Accepts true/false/1/0 (default true); other values use the default.
        public var active: Bool?
        public var uncategorized: Bool?
        public var sortBy: String?
        /// Any other value uses the default order.
        public var sortDir: String?

        public init(limit: Int? = nil, offset: Int? = nil, name: String? = nil, search: String? = nil, defaultCategoryId: CategoryID? = nil, active: Bool? = nil, uncategorized: Bool? = nil, sortBy: String? = nil, sortDir: String? = nil) {
            self.limit = limit
            self.offset = offset
            self.name = name
            self.search = search
            self.defaultCategoryId = defaultCategoryId
            self.active = active
            self.uncategorized = uncategorized
            self.sortBy = sortBy
            self.sortDir = sortDir
        }

        public var path: String { "/api/recipients" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            if let name { items.append(URLQueryItem(name: "name", value: APIQuery.value(name))) }
            if let search { items.append(URLQueryItem(name: "search", value: APIQuery.value(search))) }
            if let defaultCategoryId { items.append(URLQueryItem(name: "default_category_id", value: APIQuery.value(defaultCategoryId))) }
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            if let uncategorized { items.append(URLQueryItem(name: "uncategorized", value: APIQuery.value(uncategorized))) }
            if let sortBy { items.append(URLQueryItem(name: "sort_by", value: APIQuery.value(sortBy))) }
            if let sortDir { items.append(URLQueryItem(name: "sort_dir", value: APIQuery.value(sortDir))) }
            return items
        }
    }

    /// GET /api/recipients/{id}: Get recipient
    public struct GetRecipient: APIOperation {
        public typealias Response = OpenAPI.Recipient
        public static let operationId = "getRecipient"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/recipients/{id}"

        public var id: RecipientID

        public init(id: RecipientID) {
            self.id = id
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/accounts: List accounts
    public struct GetAccounts: APIOperation {
        public typealias Response = OpenAPI.AccountList
        public static let operationId = "getAccounts"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/accounts"

        /// Filter by active status (default true)
        public var active: String?
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(active: String? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.active = active
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/accounts" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// GET /api/categories/tree: List all category hierarchy nodes, including assignable roots
    public struct GetCategoryTree: APIOperation {
        public typealias Response = OpenAPI.CategoryTreeEnvelope
        public static let operationId = "getCategoryTree"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/categories/tree"

        public init() {}

        public var path: String { "/api/categories/tree" }
    }

    /// POST /api/categories: Create or get existing category
    public struct CreateCategory: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "createCategory"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/categories"

        public var body: OpenAPI.CategoryCreate

        public init(body: OpenAPI.CategoryCreate) {
            self.body = body
        }

        public var path: String { "/api/categories" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let id: CategoryID
            public let general: String
            public let detail: String
            public let description: String?
            public let isActive: Bool
            public let createdAt: Instant?
            public let updatedAt: Instant?
            public let links: [OpenAPI.Link]
            public let created: Bool

            public init(id: CategoryID, general: String, detail: String, description: String? = nil, isActive: Bool, createdAt: Instant? = nil, updatedAt: Instant? = nil, links: [OpenAPI.Link], created: Bool) {
                self.id = id
                self.general = general
                self.detail = detail
                self.description = description
                self.isActive = isActive
                self.createdAt = createdAt
                self.updatedAt = updatedAt
                self.links = links
                self.created = created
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
                case created = "created"
            }
        }
    }

    /// GET /api/tags: List tags
    public struct GetTags: APIOperation {
        public typealias Response = OpenAPI.TagList
        public static let operationId = "getTags"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/tags"

        /// Filter by active status (default true; `all` disables the filter). Accepts true/false/1/0;
        /// other values use the default.
        public var active: String?
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(active: String? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.active = active
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/tags" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/tags: Create or reactivate tag
    public struct CreateTag: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "createTag"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/tags"

        public var body: OpenAPI.TagCreate

        public init(body: OpenAPI.TagCreate) {
            self.body = body
        }

        public var path: String { "/api/tags" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let id: TagID
            public let slug: String
            public let color: String?
            public let isActive: Bool
            public let createdAt: Instant
            public let updatedAt: Instant
            public let created: Bool

            public init(id: TagID, slug: String, color: String? = nil, isActive: Bool, createdAt: Instant, updatedAt: Instant, created: Bool) {
                self.id = id
                self.slug = slug
                self.color = color
                self.isActive = isActive
                self.createdAt = createdAt
                self.updatedAt = updatedAt
                self.created = created
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
                case slug = "slug"
                case color = "color"
                case isActive = "is_active"
                case createdAt = "created_at"
                case updatedAt = "updated_at"
                case created = "created"
            }
        }
    }

    /// GET /api/transactions: List transactions
    public struct GetTransactions: APIOperation {
        public typealias Response = OpenAPI.TransactionList
        public static let operationId = "getTransactions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/transactions"

        public var limit: Int?
        public var offset: Int?
        public var startDate: CalendarDay?
        public var endDate: CalendarDay?
        /// Preferred account filter (exact FK match, ADR-088); bank_account remains a substring escape
        /// hatch
        public var accountId: AccountID?
        public var bankAccount: String?
        public var categoryId: CategoryID?
        public var recipientId: RecipientID?
        public var search: String?
        public var sortBy: String?
        public var sortDir: String?
        /// Comma-separated tag slugs — OR filter
        public var tags: String?
        /// Fetch a single transaction by id (exact match)
        public var transactionId: TransactionID?
        /// Comma-separated category ids — OR filter. Every element must be a plain base-10 integer in
        /// 1..2147483647; a malformed element returns 400 VALIDATION_ERROR (the parser used to
        /// truncate/drop it). An absent or empty value means no filter.
        public var categoryIds: String?
        /// Filter by primary (grouped) recipient id
        public var recipientGroupId: RecipientGroupID?
        /// Filter by recipient display name (substring)
        public var recipientName: String?
        /// Include only active (default true) or inactive rows
        public var active: Bool?
        /// Include the running-balance column on each row
        public var includeBalance: Bool?
        /// Filter by kind (e.g. income/expense)
        public var transactionType: String?
        /// Minimum amount (see amount_signed for sign semantics)
        public var amountMin: Decimal?
        /// Maximum amount (see amount_signed)
        public var amountMax: Decimal?
        /// Exact amount — shorthand for amount_min == amount_max
        public var amountExact: Decimal?
        /// When true, amount_* compare signed values; otherwise magnitude
        public var amountSigned: Bool?
        /// When true, return the active uncategorised queue and its filtered size as total; category
        /// filters are ignored consistently and pagination affects items only.
        public var uncategorised: Bool?
        /// Convert amounts to EUR (or target_currency) at read time
        public var normalizeToEur: Bool?
        /// Target currency for normalize_to_eur (defaults to EUR)
        public var targetCurrency: CurrencyCode?

        public init(limit: Int? = nil, offset: Int? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, accountId: AccountID? = nil, bankAccount: String? = nil, categoryId: CategoryID? = nil, recipientId: RecipientID? = nil, search: String? = nil, sortBy: String? = nil, sortDir: String? = nil, tags: String? = nil, transactionId: TransactionID? = nil, categoryIds: String? = nil, recipientGroupId: RecipientGroupID? = nil, recipientName: String? = nil, active: Bool? = nil, includeBalance: Bool? = nil, transactionType: String? = nil, amountMin: Decimal? = nil, amountMax: Decimal? = nil, amountExact: Decimal? = nil, amountSigned: Bool? = nil, uncategorised: Bool? = nil, normalizeToEur: Bool? = nil, targetCurrency: CurrencyCode? = nil) {
            self.limit = limit
            self.offset = offset
            self.startDate = startDate
            self.endDate = endDate
            self.accountId = accountId
            self.bankAccount = bankAccount
            self.categoryId = categoryId
            self.recipientId = recipientId
            self.search = search
            self.sortBy = sortBy
            self.sortDir = sortDir
            self.tags = tags
            self.transactionId = transactionId
            self.categoryIds = categoryIds
            self.recipientGroupId = recipientGroupId
            self.recipientName = recipientName
            self.active = active
            self.includeBalance = includeBalance
            self.transactionType = transactionType
            self.amountMin = amountMin
            self.amountMax = amountMax
            self.amountExact = amountExact
            self.amountSigned = amountSigned
            self.uncategorised = uncategorised
            self.normalizeToEur = normalizeToEur
            self.targetCurrency = targetCurrency
        }

        public var path: String { "/api/transactions" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let accountId { items.append(URLQueryItem(name: "account_id", value: APIQuery.value(accountId))) }
            if let bankAccount { items.append(URLQueryItem(name: "bank_account", value: APIQuery.value(bankAccount))) }
            if let categoryId { items.append(URLQueryItem(name: "category_id", value: APIQuery.value(categoryId))) }
            if let recipientId { items.append(URLQueryItem(name: "recipient_id", value: APIQuery.value(recipientId))) }
            if let search { items.append(URLQueryItem(name: "search", value: APIQuery.value(search))) }
            if let sortBy { items.append(URLQueryItem(name: "sort_by", value: APIQuery.value(sortBy))) }
            if let sortDir { items.append(URLQueryItem(name: "sort_dir", value: APIQuery.value(sortDir))) }
            if let tags { items.append(URLQueryItem(name: "tags", value: APIQuery.value(tags))) }
            if let transactionId { items.append(URLQueryItem(name: "transaction_id", value: APIQuery.value(transactionId))) }
            if let categoryIds { items.append(URLQueryItem(name: "category_ids", value: APIQuery.value(categoryIds))) }
            if let recipientGroupId { items.append(URLQueryItem(name: "recipient_group_id", value: APIQuery.value(recipientGroupId))) }
            if let recipientName { items.append(URLQueryItem(name: "recipient_name", value: APIQuery.value(recipientName))) }
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            if let includeBalance { items.append(URLQueryItem(name: "include_balance", value: APIQuery.value(includeBalance))) }
            if let transactionType { items.append(URLQueryItem(name: "transaction_type", value: APIQuery.value(transactionType))) }
            if let amountMin { items.append(URLQueryItem(name: "amount_min", value: APIQuery.value(amountMin))) }
            if let amountMax { items.append(URLQueryItem(name: "amount_max", value: APIQuery.value(amountMax))) }
            if let amountExact { items.append(URLQueryItem(name: "amount_exact", value: APIQuery.value(amountExact))) }
            if let amountSigned { items.append(URLQueryItem(name: "amount_signed", value: APIQuery.value(amountSigned))) }
            if let uncategorised { items.append(URLQueryItem(name: "uncategorised", value: APIQuery.value(uncategorised))) }
            if let normalizeToEur { items.append(URLQueryItem(name: "normalize_to_eur", value: APIQuery.value(normalizeToEur))) }
            if let targetCurrency { items.append(URLQueryItem(name: "target_currency", value: APIQuery.value(targetCurrency))) }
            return items
        }
    }

    /// PUT /api/settings/{key}: Save setting
    public struct SaveSetting: APIOperation {
        public typealias Response = OpenAPI.Setting
        public static let operationId = "saveSetting"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/settings/{key}"

        public var key: String
        public var body: Body

        public init(key: String, body: Body) {
            self.key = key
            self.body = body
        }

        public var path: String { "/api/settings/\(APIPath.segment(APIQuery.value(key)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let value: JSONValue
            public let expected: OpenAPI.SettingBaseline

            public init(value: JSONValue, expected: OpenAPI.SettingBaseline) {
                self.value = value
                self.expected = expected
            }

            enum CodingKeys: String, CodingKey {
                case value = "value"
                case expected = "expected"
            }
        }
    }

    /// GET /api/info/supported-adapters: List supported CSV import adapters
    public struct GetSupportedAdapters: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getSupportedAdapters"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/supported-adapters"

        public init() {}

        public var path: String { "/api/info/supported-adapters" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [ItemsItem]
            public let total: Int

            public init(items: [ItemsItem], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }

            public struct ItemsItem: Codable, Equatable, Sendable {
                public let key: String
                public let name: String
                public let adapterClass: String?

                public init(key: String, name: String, adapterClass: String? = nil) {
                    self.key = key
                    self.name = name
                    self.adapterClass = adapterClass
                }

                enum CodingKeys: String, CodingKey {
                    case key = "key"
                    case name = "name"
                    case adapterClass = "adapter_class"
                }
            }
        }
    }

    /// GET /api/import/parsers: List saved custom CSV parser configs
    public struct GetCustomParsers: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getCustomParsers"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/import/parsers"

        public init() {}

        public var path: String { "/api/import/parsers" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [OpenAPI.CustomParserConfig]
            public let total: Int

            public init(items: [OpenAPI.CustomParserConfig], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }
        }
    }

    /// POST /api/import/parsers: Create a saved custom CSV parser config
    public struct CreateCustomParser: APIOperation {
        public typealias Response = OpenAPI.CustomParserConfig
        public static let operationId = "createCustomParser"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/import/parsers"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/import/parsers" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String
            public let config: OpenAPI.TransactionParserConfig

            public init(name: String, config: OpenAPI.TransactionParserConfig) {
                self.name = name
                self.config = config
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case config = "config"
            }
        }
    }

    /// PATCH /api/import/parsers/{id}: Update a saved custom CSV parser config
    public struct UpdateCustomParser: APIOperation {
        public typealias Response = OpenAPI.CustomParserConfig
        public static let operationId = "updateCustomParser"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/import/parsers/{id}"

        public var id: CustomParserConfigID
        public var body: Body

        public init(id: CustomParserConfigID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/import/parsers/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String?
            public let config: OpenAPI.TransactionParserConfig?

            public init(name: String? = nil, config: OpenAPI.TransactionParserConfig? = nil) {
                self.name = name
                self.config = config
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case config = "config"
            }
        }
    }

    /// DELETE /api/import/parsers/{id}: Delete a saved custom CSV parser config
    public struct DeleteCustomParser: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteCustomParser"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/import/parsers/{id}"

        public var id: CustomParserConfigID

        public init(id: CustomParserConfigID) {
            self.id = id
        }

        public var path: String { "/api/import/parsers/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/import/batches: List import batches
    public struct GetImportBatches: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getImportBatches"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/import/batches"

        /// Page size (default 50, clamped to 200)
        public var limit: Int?
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/import/batches" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int
            public let offset: Int
            public let items: [OpenAPI.ImportBatch]

            public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.ImportBatch]) {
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
    }

    /// DELETE /api/import/batches/{id}: Rollback import batch (deletes committed transactions, marks
    /// batch aborted)
    public struct DeleteImportBatch: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "deleteImportBatch"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/import/batches/{id}"

        public var id: ImportBatchID

        public init(id: ImportBatchID) {
            self.id = id
        }

        public var path: String { "/api/import/batches/\(APIPath.segment(APIQuery.value(id)))" }

        public struct ResponseData: Codable, Equatable, Sendable {
            /// Committed transactions removed.
            public let deleted: Int
            /// Payees the batch created that no longer have transactions.
            public let recipientsRemoved: Int

            public init(deleted: Int, recipientsRemoved: Int) {
                self.deleted = deleted
                self.recipientsRemoved = recipientsRemoved
            }

            enum CodingKeys: String, CodingKey {
                case deleted = "deleted"
                case recipientsRemoved = "recipientsRemoved"
            }
        }
    }

    /// GET /api/import/batches/{id}/preview: Preview import batch rows before commit
    public struct PreviewImportBatch: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "previewImportBatch"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/import/batches/{id}/preview"

        public var id: ImportBatchID
        public var limit: Int?
        public var offset: Int?

        public init(id: ImportBatchID, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/import/batches/\(APIPath.segment(APIQuery.value(id)))/preview" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/import/batches/{id}/rows/{rowId}/override: Override the matched recipient for a staged
    /// row
    public struct OverrideImportRow: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "overrideImportRow"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/import/batches/{id}/rows/{rowId}/override"

        public var id: ImportBatchID
        public var rowId: ImportRowID
        public var body: Body

        public init(id: ImportBatchID, rowId: ImportRowID, body: Body) {
            self.id = id
            self.rowId = rowId
            self.body = body
        }

        public var path: String { "/api/import/batches/\(APIPath.segment(APIQuery.value(id)))/rows/\(APIPath.segment(APIQuery.value(rowId)))/override" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Recipient to attribute the staged row to. `null` — or an absent field — clears the override.
            /// A present value must be a positive integer; a malformed one is rejected rather than coerced,
            /// because a coerced id names a different recipient and the batch then commits the transaction
            /// against it.
            public let recipientId: RecipientID?

            public init(recipientId: RecipientID? = nil) {
                self.recipientId = recipientId
            }

            enum CodingKeys: String, CodingKey {
                case recipientId = "recipient_id"
            }
        }
    }

    /// POST /api/import/batches/{id}/rows/{rowId}/category-override: Override category for a staged row
    public struct OverrideImportRowCategory: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "overrideImportRowCategory"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/import/batches/{id}/rows/{rowId}/category-override"

        public var id: ImportBatchID
        public var rowId: ImportRowID
        public var body: Body

        public init(id: ImportBatchID, rowId: ImportRowID, body: Body) {
            self.id = id
            self.rowId = rowId
            self.body = body
        }

        public var path: String { "/api/import/batches/\(APIPath.segment(APIQuery.value(id)))/rows/\(APIPath.segment(APIQuery.value(rowId)))/category-override" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Category to attribute the staged row to. `null` — or an absent field — clears the override.
            /// A present value must be a positive integer that exists; a malformed one is rejected rather
            /// than coerced, since a coerced id names a different category and passes the existence check.
            public let categoryId: CategoryID?

            public init(categoryId: CategoryID? = nil) {
                self.categoryId = categoryId
            }

            enum CodingKeys: String, CodingKey {
                case categoryId = "category_id"
            }
        }
    }

    /// POST /api/import/batches/{id}/commit: Commit import batch — writes transactions to DB
    public struct CommitImportBatch: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "commitImportBatch"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/import/batches/{id}/commit"

        public var id: ImportBatchID

        public init(id: ImportBatchID) {
            self.id = id
        }

        public var path: String { "/api/import/batches/\(APIPath.segment(APIQuery.value(id)))/commit" }
    }

    /// PATCH /api/recipients/{id}: Update recipient
    public struct UpdateRecipient: APIOperation {
        public typealias Response = OpenAPI.Recipient
        public static let operationId = "updateRecipient"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/recipients/{id}"

        public var id: RecipientID
        public var body: OpenAPI.RecipientUpdate

        public init(id: RecipientID, body: OpenAPI.RecipientUpdate) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// GET /api/info/banks: List distinct bank accounts
    public struct GetInfoBanks: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getInfoBanks"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/banks"

        public init() {}

        public var path: String { "/api/info/banks" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [String]
            public let total: Int

            public init(items: [String], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }
        }
    }

    /// GET /api/transactions/export/csv: Export transactions as CSV (streaming)
    public struct ExportTransactionsCsv: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "exportTransactionsCsv"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/transactions/export/csv"

        public var startDate: CalendarDay?
        public var endDate: CalendarDay?
        /// Preferred account filter (exact FK match, ADR-088); bank_account remains a substring escape
        /// hatch
        public var accountId: AccountID?
        /// Comma-separated account ids (exact FK match, ADR-088); preferred over bank_accounts. Every
        /// element must be a plain base-10 integer in 1..2147483647; a malformed element returns 400
        /// VALIDATION_ERROR rather than being dropped, which used to widen the export to every account.
        /// Capped at 50 entries after validation.
        public var accountIds: String?
        public var bankAccount: String?
        /// Comma-separated account labels (legacy escape hatch next to account_ids); blank entries are
        /// dropped and the list is capped at 50 entries.
        public var bankAccounts: String?
        /// Comma-separated category ids. Every element must be a plain base-10 integer in
        /// 1..2147483647; a malformed element returns 400 VALIDATION_ERROR.
        public var categoryIds: String?
        public var includeBalance: Bool?
        /// Comma-separated tag slugs — OR filter
        public var tags: String?
        /// Restrict the export to one transaction id (the list filter of the same name).
        public var transactionId: TransactionID?
        public var recipientId: RecipientID?
        public var categoryId: CategoryID?
        /// Free-text search, as on the list endpoint (truncated to 200 characters).
        public var search: String?
        /// income or expense; any other value is ignored.
        public var transactionType: String?
        public var amountMin: Decimal?
        public var amountMax: Decimal?
        /// Compare amount_min/amount_max against the signed amount instead of its absolute value.
        public var amountSigned: Bool?

        public init(startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, accountId: AccountID? = nil, accountIds: String? = nil, bankAccount: String? = nil, bankAccounts: String? = nil, categoryIds: String? = nil, includeBalance: Bool? = nil, tags: String? = nil, transactionId: TransactionID? = nil, recipientId: RecipientID? = nil, categoryId: CategoryID? = nil, search: String? = nil, transactionType: String? = nil, amountMin: Decimal? = nil, amountMax: Decimal? = nil, amountSigned: Bool? = nil) {
            self.startDate = startDate
            self.endDate = endDate
            self.accountId = accountId
            self.accountIds = accountIds
            self.bankAccount = bankAccount
            self.bankAccounts = bankAccounts
            self.categoryIds = categoryIds
            self.includeBalance = includeBalance
            self.tags = tags
            self.transactionId = transactionId
            self.recipientId = recipientId
            self.categoryId = categoryId
            self.search = search
            self.transactionType = transactionType
            self.amountMin = amountMin
            self.amountMax = amountMax
            self.amountSigned = amountSigned
        }

        public var path: String { "/api/transactions/export/csv" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let accountId { items.append(URLQueryItem(name: "account_id", value: APIQuery.value(accountId))) }
            if let accountIds { items.append(URLQueryItem(name: "account_ids", value: APIQuery.value(accountIds))) }
            if let bankAccount { items.append(URLQueryItem(name: "bank_account", value: APIQuery.value(bankAccount))) }
            if let bankAccounts { items.append(URLQueryItem(name: "bank_accounts", value: APIQuery.value(bankAccounts))) }
            if let categoryIds { items.append(URLQueryItem(name: "category_ids", value: APIQuery.value(categoryIds))) }
            if let includeBalance { items.append(URLQueryItem(name: "include_balance", value: APIQuery.value(includeBalance))) }
            if let tags { items.append(URLQueryItem(name: "tags", value: APIQuery.value(tags))) }
            if let transactionId { items.append(URLQueryItem(name: "transaction_id", value: APIQuery.value(transactionId))) }
            if let recipientId { items.append(URLQueryItem(name: "recipient_id", value: APIQuery.value(recipientId))) }
            if let categoryId { items.append(URLQueryItem(name: "category_id", value: APIQuery.value(categoryId))) }
            if let search { items.append(URLQueryItem(name: "search", value: APIQuery.value(search))) }
            if let transactionType { items.append(URLQueryItem(name: "transaction_type", value: APIQuery.value(transactionType))) }
            if let amountMin { items.append(URLQueryItem(name: "amount_min", value: APIQuery.value(amountMin))) }
            if let amountMax { items.append(URLQueryItem(name: "amount_max", value: APIQuery.value(amountMax))) }
            if let amountSigned { items.append(URLQueryItem(name: "amount_signed", value: APIQuery.value(amountSigned))) }
            return items
        }
    }

    /// GET /api/transactions/export/json: Export transactions as NDJSON (streaming)
    public struct ExportTransactionsJson: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "exportTransactionsJson"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/transactions/export/json"

        public var startDate: CalendarDay?
        public var endDate: CalendarDay?
        /// Preferred account filter (exact FK match, ADR-088); bank_account remains a substring escape
        /// hatch
        public var accountId: AccountID?
        /// Comma-separated account ids (exact FK match, ADR-088); preferred over bank_accounts. Every
        /// element must be a plain base-10 integer in 1..2147483647; a malformed element returns 400
        /// VALIDATION_ERROR rather than being dropped, which used to widen the export to every account.
        /// Capped at 50 entries after validation.
        public var accountIds: String?
        public var bankAccount: String?
        /// Comma-separated account labels (legacy escape hatch next to account_ids); blank entries are
        /// dropped and the list is capped at 50 entries.
        public var bankAccounts: String?
        /// Comma-separated category ids. Every element must be a plain base-10 integer in
        /// 1..2147483647; a malformed element returns 400 VALIDATION_ERROR.
        public var categoryIds: String?
        /// Comma-separated tag slugs — OR filter
        public var tags: String?
        /// Restrict the export to one transaction id (the list filter of the same name).
        public var transactionId: TransactionID?
        public var recipientId: RecipientID?
        public var categoryId: CategoryID?
        /// Free-text search, as on the list endpoint (truncated to 200 characters).
        public var search: String?
        /// income or expense; any other value is ignored.
        public var transactionType: String?
        public var amountMin: Decimal?
        public var amountMax: Decimal?
        /// Compare amount_min/amount_max against the signed amount instead of its absolute value.
        public var amountSigned: Bool?

        public init(startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, accountId: AccountID? = nil, accountIds: String? = nil, bankAccount: String? = nil, bankAccounts: String? = nil, categoryIds: String? = nil, tags: String? = nil, transactionId: TransactionID? = nil, recipientId: RecipientID? = nil, categoryId: CategoryID? = nil, search: String? = nil, transactionType: String? = nil, amountMin: Decimal? = nil, amountMax: Decimal? = nil, amountSigned: Bool? = nil) {
            self.startDate = startDate
            self.endDate = endDate
            self.accountId = accountId
            self.accountIds = accountIds
            self.bankAccount = bankAccount
            self.bankAccounts = bankAccounts
            self.categoryIds = categoryIds
            self.tags = tags
            self.transactionId = transactionId
            self.recipientId = recipientId
            self.categoryId = categoryId
            self.search = search
            self.transactionType = transactionType
            self.amountMin = amountMin
            self.amountMax = amountMax
            self.amountSigned = amountSigned
        }

        public var path: String { "/api/transactions/export/json" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let accountId { items.append(URLQueryItem(name: "account_id", value: APIQuery.value(accountId))) }
            if let accountIds { items.append(URLQueryItem(name: "account_ids", value: APIQuery.value(accountIds))) }
            if let bankAccount { items.append(URLQueryItem(name: "bank_account", value: APIQuery.value(bankAccount))) }
            if let bankAccounts { items.append(URLQueryItem(name: "bank_accounts", value: APIQuery.value(bankAccounts))) }
            if let categoryIds { items.append(URLQueryItem(name: "category_ids", value: APIQuery.value(categoryIds))) }
            if let tags { items.append(URLQueryItem(name: "tags", value: APIQuery.value(tags))) }
            if let transactionId { items.append(URLQueryItem(name: "transaction_id", value: APIQuery.value(transactionId))) }
            if let recipientId { items.append(URLQueryItem(name: "recipient_id", value: APIQuery.value(recipientId))) }
            if let categoryId { items.append(URLQueryItem(name: "category_id", value: APIQuery.value(categoryId))) }
            if let search { items.append(URLQueryItem(name: "search", value: APIQuery.value(search))) }
            if let transactionType { items.append(URLQueryItem(name: "transaction_type", value: APIQuery.value(transactionType))) }
            if let amountMin { items.append(URLQueryItem(name: "amount_min", value: APIQuery.value(amountMin))) }
            if let amountMax { items.append(URLQueryItem(name: "amount_max", value: APIQuery.value(amountMax))) }
            if let amountSigned { items.append(URLQueryItem(name: "amount_signed", value: APIQuery.value(amountSigned))) }
            return items
        }
    }

    /// GET /api/transactions/{id}: Get transaction
    public struct GetTransaction: APIOperation {
        public typealias Response = OpenAPI.Transaction
        public static let operationId = "getTransaction"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/transactions/{id}"

        public var id: TransactionID

        public init(id: TransactionID) {
            self.id = id
        }

        public var path: String { "/api/transactions/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/transactions: Create transaction
    public struct CreateTransaction: APIOperation {
        public typealias Response = OpenAPI.Transaction
        public static let operationId = "createTransaction"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/transactions"

        public var body: OpenAPI.TransactionCreate

        public init(body: OpenAPI.TransactionCreate) {
            self.body = body
        }

        public var path: String { "/api/transactions" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// PATCH /api/transactions/{id}: Update transaction
    public struct UpdateTransaction: APIOperation {
        public typealias Response = OpenAPI.Transaction
        public static let operationId = "updateTransaction"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/transactions/{id}"

        public var id: TransactionID
        public var body: OpenAPI.TransactionUpdate

        public init(id: TransactionID, body: OpenAPI.TransactionUpdate) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/transactions/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// DELETE /api/transactions/{id}: Delete transaction
    public struct DeleteTransaction: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteTransaction"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/transactions/{id}"

        public var id: TransactionID

        public init(id: TransactionID) {
            self.id = id
        }

        public var path: String { "/api/transactions/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/transactions/bulk-update: Apply a shared field update to transactions selected by ids
    /// or filter
    public struct BulkUpdateTransactions: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "bulkUpdateTransactions"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/transactions/bulk-update"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/transactions/bulk-update" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let updated: Int
            public let requested: Int
            public let matched: Int

            public init(updated: Int, requested: Int, matched: Int) {
                self.updated = updated
                self.requested = requested
                self.matched = matched
            }

            enum CodingKeys: String, CodingKey {
                case updated = "updated"
                case requested = "requested"
                case matched = "matched"
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            /// At least one of the updatable properties
            public let fields: Fields

            public init(fields: Fields) {
                self.fields = fields
            }

            enum CodingKeys: String, CodingKey {
                case fields = "fields"
            }

            public struct Fields: Codable, Equatable, Sendable {
                public let categoryId: CategoryID?
                public let recipientId: RecipientID?
                public let isActive: Bool?

                public init(categoryId: CategoryID? = nil, recipientId: RecipientID? = nil, isActive: Bool? = nil) {
                    self.categoryId = categoryId
                    self.recipientId = recipientId
                    self.isActive = isActive
                }

                enum CodingKeys: String, CodingKey {
                    case categoryId = "category_id"
                    case recipientId = "recipient_id"
                    case isActive = "is_active"
                }
            }
        }
    }

    /// GET /api/attachments/transaction/{id}: List attachments for a transaction
    public struct GetTransactionAttachments: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getTransactionAttachments"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/attachments/transaction/{id}"

        public var id: TransactionID
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(id: TransactionID, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/attachments/transaction/\(APIPath.segment(APIQuery.value(id)))" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int?
            public let offset: Int?
            public let items: [OpenAPI.Attachment]

            public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.Attachment]) {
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
    }

    /// GET /api/attachments/{id}/download: Download attachment file
    public struct DownloadAttachment: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "downloadAttachment"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/attachments/{id}/download"

        public var id: AttachmentID

        public init(id: AttachmentID) {
            self.id = id
        }

        public var path: String { "/api/attachments/\(APIPath.segment(APIQuery.value(id)))/download" }
    }

    /// DELETE /api/attachments/{id}: Delete attachment
    public struct DeleteAttachment: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteAttachment"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/attachments/{id}"

        public var id: AttachmentID

        public init(id: AttachmentID) {
            self.id = id
        }

        public var path: String { "/api/attachments/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/transactions/bulk-delete: Bulk-delete transactions selected by ids or filter
    public struct BulkDeleteTransactions: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "bulkDeleteTransactions"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/transactions/bulk-delete"

        public var body: OpenAPI.BulkSelection

        public init(body: OpenAPI.BulkSelection) {
            self.body = body
        }

        public var path: String { "/api/transactions/bulk-delete" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let deleted: Int
            public let requested: Int
            public let matched: Int

            public init(deleted: Int, requested: Int, matched: Int) {
                self.deleted = deleted
                self.requested = requested
                self.matched = matched
            }

            enum CodingKeys: String, CodingKey {
                case deleted = "deleted"
                case requested = "requested"
                case matched = "matched"
            }
        }
    }

    /// POST /api/transactions/bulk-export: Export transactions selected by ids or filter (CSV or NDJSON
    /// stream)
    public struct BulkExportTransactions: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "bulkExportTransactions"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/transactions/bulk-export"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/transactions/bulk-export" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let format: Format?
            public let includeBalance: Bool?

            public init(format: Format? = nil, includeBalance: Bool? = nil) {
                self.format = format
                self.includeBalance = includeBalance
            }

            enum CodingKeys: String, CodingKey {
                case format = "format"
                case includeBalance = "include_balance"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Format: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case csv
                case json
                case unknown(String)

                public static var allKnownCases: [Format] {
                    [.csv, .json]
                }

                public static var allCases: [Format] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "csv": self = .csv
                    case "json": self = .json
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .csv: return "csv"
                    case .json: return "json"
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

    /// POST /api/transactions/bulk-tag: Bulk add/remove tags across multiple transactions
    public struct BulkTagTransactions: APIOperation {
        public typealias Response = OpenAPI.BulkTagResult
        public static let operationId = "bulkTagTransactions"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/transactions/bulk-tag"

        public var body: OpenAPI.BulkTagRequest

        public init(body: OpenAPI.BulkTagRequest) {
            self.body = body
        }

        public var path: String { "/api/transactions/bulk-tag" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// POST /api/transactions/transfers: Manually confirm an internal-transfer pair (ADR-083)
    public struct MarkTransfer: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "markTransfer"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/transactions/transfers"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/transactions/transfers" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let aId: TransactionID
            public let bId: TransactionID

            public init(aId: TransactionID, bId: TransactionID) {
                self.aId = aId
                self.bId = bId
            }

            enum CodingKeys: String, CodingKey {
                case aId = "aId"
                case bId = "bId"
            }
        }
    }

    /// POST /api/recipients: Create or get existing recipient
    public struct CreateRecipient: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "createRecipient"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/recipients"

        public var body: OpenAPI.RecipientCreate

        public init(body: OpenAPI.RecipientCreate) {
            self.body = body
        }

        public var path: String { "/api/recipients" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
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
            public let created: Bool

            public init(id: RecipientID, name: String, primaryBankAccount: String? = nil, defaultCategoryId: CategoryID? = nil, defaultCategoryName: String? = nil, primaryRecipientId: RecipientID? = nil, primaryRecipientName: String? = nil, aliasCount: Int? = nil, notes: String? = nil, isActive: Bool, createdAt: Instant? = nil, updatedAt: Instant? = nil, links: [OpenAPI.Link], created: Bool) {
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
                self.created = created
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
                case created = "created"
            }
        }
    }

    /// GET /api/splits/transaction/{id}: Get splits for a transaction
    public struct GetSplitsByTransaction: APIOperation {
        public typealias Response = OpenAPI.SplitList
        public static let operationId = "getSplitsByTransaction"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/splits/transaction/{id}"

        public var id: TransactionID
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(id: TransactionID, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/splits/transaction/\(APIPath.segment(APIQuery.value(id)))" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/splits: Create a split
    public struct CreateSplit: APIOperation {
        public typealias Response = OpenAPI.Split
        public static let operationId = "createSplit"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/splits"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/splits" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let transactionId: TransactionID
            public let recipientId: RecipientID
            public let amount: Decimal
            public let note: String?

            public init(transactionId: TransactionID, recipientId: RecipientID, amount: Decimal, note: String? = nil) {
                self.transactionId = transactionId
                self.recipientId = recipientId
                self.amount = amount
                self.note = note
            }

            enum CodingKeys: String, CodingKey {
                case transactionId = "transaction_id"
                case recipientId = "recipient_id"
                case amount = "amount"
                case note = "note"
            }
        }
    }

    /// POST /api/splits/batch: Create multiple splits in one request
    public struct CreateSplitBatch: APIOperation {
        public typealias Response = OpenAPI.SplitList
        public static let operationId = "createSplitBatch"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/splits/batch"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/splits/batch" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let transactionId: TransactionID
            public let splits: [SplitsItem]

            public init(transactionId: TransactionID, splits: [SplitsItem]) {
                self.transactionId = transactionId
                self.splits = splits
            }

            enum CodingKeys: String, CodingKey {
                case transactionId = "transaction_id"
                case splits = "splits"
            }

            public struct SplitsItem: Codable, Equatable, Sendable {
                public let recipientId: RecipientID
                public let amount: Decimal
                public let note: String?

                public init(recipientId: RecipientID, amount: Decimal, note: String? = nil) {
                    self.recipientId = recipientId
                    self.amount = amount
                    self.note = note
                }

                enum CodingKeys: String, CodingKey {
                    case recipientId = "recipient_id"
                    case amount = "amount"
                    case note = "note"
                }
            }
        }
    }

    /// POST /api/splits/bulk: Give one payee a preset share of many transactions (bulk split)
    public struct CreateBulkSplits: APIOperation {
        public typealias Response = OpenAPI.BulkSplitResult
        public static let operationId = "createBulkSplits"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/splits/bulk"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/splits/bulk" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let transactionIds: [TransactionID]
            public let recipientId: RecipientID
            /// `equal` — the payee owes half of each transaction (50/50). `full` — the payee owes the whole
            /// amount (0/100).
            public let mode: Mode
            public let note: String?

            public init(transactionIds: [TransactionID], recipientId: RecipientID, mode: Mode, note: String? = nil) {
                self.transactionIds = transactionIds
                self.recipientId = recipientId
                self.mode = mode
                self.note = note
            }

            enum CodingKeys: String, CodingKey {
                case transactionIds = "transaction_ids"
                case recipientId = "recipient_id"
                case mode = "mode"
                case note = "note"
            }

            /// `equal` — the payee owes half of each transaction (50/50). `full` — the payee owes the whole
            /// amount (0/100).
            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Mode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case equal
                case full
                case unknown(String)

                public static var allKnownCases: [Mode] {
                    [.equal, .full]
                }

                public static var allCases: [Mode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "equal": self = .equal
                    case "full": self = .full
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .equal: return "equal"
                    case .full: return "full"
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

    /// GET /api/splits/owed: List split amounts owed per recipient
    public struct GetSplitsOwed: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getSplitsOwed"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/splits/owed"

        /// Currency of the converted figures.
        public var currency: CurrencyCode?
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(currency: CurrencyCode? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.currency = currency
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/splits/owed" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int?
            public let offset: Int?
            public let items: [OpenAPI.SplitOwed]
            public let summary: OpenAPI.OwedTotals

            public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.SplitOwed], summary: OpenAPI.OwedTotals) {
                self.total = total
                self.limit = limit
                self.offset = offset
                self.items = items
                self.summary = summary
            }

            enum CodingKeys: String, CodingKey {
                case total = "total"
                case limit = "limit"
                case offset = "offset"
                case items = "items"
                case summary = "summary"
            }
        }
    }

    /// GET /api/splits/owed/{id}: Get owed detail for recipient
    public struct GetSplitOwedByRecipient: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getSplitOwedByRecipient"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/splits/owed/{id}"

        public var id: RecipientID
        /// Currency of `summary`; split rows stay in their transaction currency.
        public var currency: CurrencyCode?
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(id: RecipientID, currency: CurrencyCode? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.currency = currency
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/splits/owed/\(APIPath.segment(APIQuery.value(id)))" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int?
            public let offset: Int?
            public let items: [OpenAPI.SplitOwedDetail]
            public let summary: OpenAPI.OwedTotals

            public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.SplitOwedDetail], summary: OpenAPI.OwedTotals) {
                self.total = total
                self.limit = limit
                self.offset = offset
                self.items = items
                self.summary = summary
            }

            enum CodingKeys: String, CodingKey {
                case total = "total"
                case limit = "limit"
                case offset = "offset"
                case items = "items"
                case summary = "summary"
            }
        }
    }

    /// GET /api/splits/owed/{id}/export/csv: Export owed splits as CSV
    public struct ExportSplitsOwedCsv: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "exportSplitsOwedCsv"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/splits/owed/{id}/export/csv"

        public var id: RecipientID

        public init(id: RecipientID) {
            self.id = id
        }

        public var path: String { "/api/splits/owed/\(APIPath.segment(APIQuery.value(id)))/export/csv" }
    }

    /// POST /api/splits/{id}/pay: Record a payment against a split share
    public struct PaySplit: APIOperation {
        public typealias Response = OpenAPI.SplitPayment
        public static let operationId = "paySplit"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/splits/{id}/pay"

        public var id: SplitID
        public var body: Body

        public init(id: SplitID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/splits/\(APIPath.segment(APIQuery.value(id)))/pay" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let amount: Decimal
            public let paymentDate: CalendarDay?

            public init(amount: Decimal, paymentDate: CalendarDay? = nil) {
                self.amount = amount
                self.paymentDate = paymentDate
            }

            enum CodingKeys: String, CodingKey {
                case amount = "amount"
                case paymentDate = "payment_date"
            }
        }
    }

    /// GET /api/splits/{id}/payments: List payments for a split
    public struct GetSplitPayments: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getSplitPayments"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/splits/{id}/payments"

        public var id: SplitID
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(id: SplitID, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/splits/\(APIPath.segment(APIQuery.value(id)))/payments" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int?
            public let offset: Int?
            public let items: [OpenAPI.SplitPayment]

            public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.SplitPayment]) {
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
    }

    /// POST /api/splits/{id}/settle: Mark split as fully settled
    public struct SettleSplit: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "settleSplit"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/splits/{id}/settle"

        public var id: SplitID

        public init(id: SplitID) {
            self.id = id
        }

        public var path: String { "/api/splits/\(APIPath.segment(APIQuery.value(id)))/settle" }
    }

    /// POST /api/splits/owed/{id}/settle-all: Settle all open splits for a recipient
    public struct SettleAllSplitsForRecipient: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "settleAllSplitsForRecipient"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/splits/owed/{id}/settle-all"

        public var id: RecipientID

        public init(id: RecipientID) {
            self.id = id
        }

        public var path: String { "/api/splits/owed/\(APIPath.segment(APIQuery.value(id)))/settle-all" }
    }

    /// DELETE /api/splits/{id}: Delete split
    public struct DeleteSplit: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteSplit"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/splits/{id}"

        public var id: SplitID

        public init(id: SplitID) {
            self.id = id
        }

        public var path: String { "/api/splits/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/accounts: Create account
    public struct CreateAccount: APIOperation {
        public typealias Response = OpenAPI.Account
        public static let operationId = "createAccount"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/accounts"

        public var body: OpenAPI.AccountCreate

        public init(body: OpenAPI.AccountCreate) {
            self.body = body
        }

        public var path: String { "/api/accounts" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// PATCH /api/accounts/{id}: Update account
    public struct UpdateAccount: APIOperation {
        public typealias Response = OpenAPI.Account
        public static let operationId = "updateAccount"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/accounts/{id}"

        public var id: AccountID
        public var body: OpenAPI.AccountUpdate

        public init(id: AccountID, body: OpenAPI.AccountUpdate) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// DELETE /api/accounts/{id}: Delete account (409 if still referenced — archive instead)
    public struct DeleteAccount: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteAccount"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/accounts/{id}"

        public var id: AccountID

        public init(id: AccountID) {
            self.id = id
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/accounts/{id}/portfolio-lot-retag-preview: Preview portfolio lot rows assigned to an
    /// account
    public struct PreviewAccountPortfolioLots: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "previewAccountPortfolioLots"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/accounts/{id}/portfolio-lot-retag-preview"

        public var id: AccountID

        public init(id: AccountID) {
            self.id = id
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/portfolio-lot-retag-preview" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let accountId: AccountID
            public let eligibleCount: Int
            public let transactionIds: [TransactionID]
            public let limit: Int

            public init(accountId: AccountID, eligibleCount: Int, transactionIds: [TransactionID], limit: Int) {
                self.accountId = accountId
                self.eligibleCount = eligibleCount
                self.transactionIds = transactionIds
                self.limit = limit
            }

            enum CodingKeys: String, CodingKey {
                case accountId = "account_id"
                case eligibleCount = "eligible_count"
                case transactionIds = "transaction_ids"
                case limit = "limit"
            }
        }
    }

    /// POST /api/accounts/{id}/close: Close an account, optionally zeroing each currency partition
    public struct CloseAccount: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "closeAccount"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/accounts/{id}/close"

        public var id: AccountID
        public var body: Body

        public init(id: AccountID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/close" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let balanceHandling: BalanceHandling

            public init(balanceHandling: BalanceHandling) {
                self.balanceHandling = balanceHandling
            }

            enum CodingKeys: String, CodingKey {
                case balanceHandling = "balance_handling"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum BalanceHandling: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case preserve
                case adjustment
                case unknown(String)

                public static var allKnownCases: [BalanceHandling] {
                    [.preserve, .adjustment]
                }

                public static var allCases: [BalanceHandling] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "preserve": self = .preserve
                    case "adjustment": self = .adjustment
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .preserve: return "preserve"
                    case .adjustment: return "adjustment"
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

    /// POST /api/accounts/{id}/merge: Merge source accounts into this (survivor) account
    public struct MergeAccounts: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "mergeAccounts"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/accounts/{id}/merge"

        /// Survivor account id (sources merge into this one)
        public var id: AccountID
        public var body: Body

        public init(id: AccountID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/merge" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Account ids to merge into this account and delete; must not include the survivor id
            public let sourceIds: [AccountID]

            public init(sourceIds: [AccountID]) {
                self.sourceIds = sourceIds
            }

            enum CodingKeys: String, CodingKey {
                case sourceIds = "source_ids"
            }
        }
    }

    /// GET /api/accounts/{id}/merge-preview: Preview merging this account into another (read-only)
    public struct PreviewAccountMerge: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "previewAccountMerge"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/accounts/{id}/merge-preview"

        /// Source account id (the account that would be merged away)
        public var id: AccountID
        /// Survivor account id (the account {id} would merge into)
        public var into: Int

        public init(id: AccountID, into: Int) {
            self.id = id
            self.into = into
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/merge-preview" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "into", value: APIQuery.value(into)))
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            /// Survivor account id
            public let into: Int?
            /// Source account id
            public let source: Int?
            /// Row counts that would move to the survivor
            public let reassigned: Reassigned?
            /// Post-merge computed balance — anchor+delta evaluated per currency over the union of both
            /// accounts' active rows, each currency partition converted at the latest stored rate into the
            /// survivor's currency (a partition without one is excluded and listed in
            /// unconvertedCurrencies)
            public let projectedBalance: Decimal?
            /// The survivor's native currency (ISO-4217)
            public let projectedBalanceCurrency: CurrencyCode?
            /// Native per-currency balances in the projected merged ledger
            public let balanceParts: [BalancePartsItem]?
            /// Whether projectedBalance excludes at least one partition because a conversion rate is
            /// unavailable
            public let projectedBalanceIncomplete: Bool?
            /// Currency codes excluded from projectedBalance because a conversion rate is unavailable
            public let unconvertedCurrencies: [CurrencyCode]?
            /// Whether both accounts carry stamped balance histories with overlapping date ranges (the
            /// merge would clear the survivor's statement anchor)
            public let stampsInterleaved: Bool?
            /// Whether both accounts hold an opening balance in the same currency (only one is allowed per
            /// account and currency, so POST /merge would refuse with a 400 until one is removed)
            public let openingAnchorCollision: Bool?
            /// Imported custody history that references the source account; POST /merge refuses
            /// while either count is above zero
            public let custodyHistory: CustodyHistory?

            public init(into: Int? = nil, source: Int? = nil, reassigned: Reassigned? = nil, projectedBalance: Decimal? = nil, projectedBalanceCurrency: CurrencyCode? = nil, balanceParts: [BalancePartsItem]? = nil, projectedBalanceIncomplete: Bool? = nil, unconvertedCurrencies: [CurrencyCode]? = nil, stampsInterleaved: Bool? = nil, openingAnchorCollision: Bool? = nil, custodyHistory: CustodyHistory? = nil) {
                self.into = into
                self.source = source
                self.reassigned = reassigned
                self.projectedBalance = projectedBalance
                self.projectedBalanceCurrency = projectedBalanceCurrency
                self.balanceParts = balanceParts
                self.projectedBalanceIncomplete = projectedBalanceIncomplete
                self.unconvertedCurrencies = unconvertedCurrencies
                self.stampsInterleaved = stampsInterleaved
                self.openingAnchorCollision = openingAnchorCollision
                self.custodyHistory = custodyHistory
            }

            enum CodingKeys: String, CodingKey {
                case into = "into"
                case source = "source"
                case reassigned = "reassigned"
                case projectedBalance = "projectedBalance"
                case projectedBalanceCurrency = "projectedBalanceCurrency"
                case balanceParts = "balanceParts"
                case projectedBalanceIncomplete = "projectedBalanceIncomplete"
                case unconvertedCurrencies = "unconvertedCurrencies"
                case stampsInterleaved = "stampsInterleaved"
                case openingAnchorCollision = "openingAnchorCollision"
                case custodyHistory = "custodyHistory"
            }

            public struct CustodyHistory: Codable, Equatable, Sendable {
                /// Asset adjustments on the source account
                public let adjustments: Int
                /// Asset transfers from or to the source account
                public let transfers: Int
                /// The blocking records, newest first, at most 50 (the counts cover them all)
                public let records: [RecordsItem]

                public init(adjustments: Int, transfers: Int, records: [RecordsItem]) {
                    self.adjustments = adjustments
                    self.transfers = transfers
                    self.records = records
                }

                public struct RecordsItem: Codable, Equatable, Sendable {
                    public enum Kind: String, Codable, Equatable, Sendable {
                        case adjustment
                        case transfer
                    }

                    public enum Direction: String, Codable, Equatable, Sendable {
                        /// The units leave the source account.
                        case outgoing = "out"
                        /// The units reach the source account.
                        case incoming = "in"
                    }

                    public let kind: Kind
                    public let id: Int
                    public let date: CalendarDay
                    /// Units as decimal text
                    public let units: String
                    public let investmentId: Int
                    public let investmentName: String?
                    public let investmentSymbol: String?
                    /// For a transfer, which way the units move
                    public let direction: Direction?
                    /// For a transfer, the account on the other side
                    public let otherAccountId: AccountID?
                    /// The portfolio import that created the record
                    public let importBatchId: Int
                    /// The file name of that import, when it was recorded
                    public let importFilename: String?

                    public init(kind: Kind, id: Int, date: CalendarDay, units: String, investmentId: Int, investmentName: String? = nil, investmentSymbol: String? = nil, direction: Direction? = nil, otherAccountId: AccountID? = nil, importBatchId: Int, importFilename: String? = nil) {
                        self.kind = kind
                        self.id = id
                        self.date = date
                        self.units = units
                        self.investmentId = investmentId
                        self.investmentName = investmentName
                        self.investmentSymbol = investmentSymbol
                        self.direction = direction
                        self.otherAccountId = otherAccountId
                        self.importBatchId = importBatchId
                        self.importFilename = importFilename
                    }
                }
            }

            public struct Reassigned: Codable, Equatable, Sendable {
                public let transactions: Int?
                public let planned: Int?
                public let portfolio: Int?
                public let funding: Int?

                public init(transactions: Int? = nil, planned: Int? = nil, portfolio: Int? = nil, funding: Int? = nil) {
                    self.transactions = transactions
                    self.planned = planned
                    self.portfolio = portfolio
                    self.funding = funding
                }

                enum CodingKeys: String, CodingKey {
                    case transactions = "transactions"
                    case planned = "planned"
                    case portfolio = "portfolio"
                    case funding = "funding"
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
    }

    /// POST /api/accounts/{id}/opening-balance: Set the opening-balance anchor for an account
    public struct SetAccountOpeningBalance: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "setAccountOpeningBalance"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/accounts/{id}/opening-balance"

        /// Account to anchor
        public var id: AccountID
        public var body: Body

        public init(id: AccountID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/opening-balance" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// The opening balance to stamp
            public let balance: Decimal
            /// As-of date; expected to precede the account's activity
            public let date: CalendarDay
            /// 3-letter ISO code; defaults to the account currency
            public let currency: CurrencyCode?

            public init(balance: Decimal, date: CalendarDay, currency: CurrencyCode? = nil) {
                self.balance = balance
                self.date = date
                self.currency = currency
            }

            enum CodingKeys: String, CodingKey {
                case balance = "balance"
                case date = "date"
                case currency = "currency"
            }
        }
    }

    /// POST /api/accounts/{id}/reconcile: Reconcile an account's drift
    public struct ReconcileAccount: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "reconcileAccount"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/accounts/{id}/reconcile"

        /// Account to reconcile
        public var id: AccountID
        public var body: Body

        public init(id: AccountID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/reconcile" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let mode: Mode
            public let drift: Decimal
            public let currency: CurrencyCode
            public let statementBalance: Decimal
            public let computedBalance: Decimal
            /// The adjustment row (mode `adjustment`), else null.
            public let transaction: Transaction?
            public let links: [JSONValue]

            public init(mode: Mode, drift: Decimal, currency: CurrencyCode, statementBalance: Decimal, computedBalance: Decimal, transaction: Transaction? = nil, links: [JSONValue]) {
                self.mode = mode
                self.drift = drift
                self.currency = currency
                self.statementBalance = statementBalance
                self.computedBalance = computedBalance
                self.transaction = transaction
                self.links = links
            }

            enum CodingKeys: String, CodingKey {
                case mode = "mode"
                case drift = "drift"
                case currency = "currency"
                case statementBalance = "statement_balance"
                case computedBalance = "computed_balance"
                case transaction = "transaction"
                case links = "links"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Mode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case accept
                case adjustment
                case unknown(String)

                public static var allKnownCases: [Mode] {
                    [.accept, .adjustment]
                }

                public static var allCases: [Mode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "accept": self = .accept
                    case "adjustment": self = .adjustment
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .accept: return "accept"
                    case .adjustment: return "adjustment"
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

            public struct Transaction: Codable, Equatable, Sendable {
                public let id: TransactionID
                public let amount: Decimal
                public let transferSource: String

                public init(id: TransactionID, amount: Decimal, transferSource: String) {
                    self.id = id
                    self.amount = amount
                    self.transferSource = transferSource
                }

                enum CodingKeys: String, CodingKey {
                    case id = "id"
                    case amount = "amount"
                    case transferSource = "transfer_source"
                }
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            /// How to resolve the drift
            public let mode: Mode
            /// Native currency partition to reconcile; defaults to the account currency.
            public let currency: CurrencyCode?

            public init(mode: Mode, currency: CurrencyCode? = nil) {
                self.mode = mode
                self.currency = currency
            }

            enum CodingKeys: String, CodingKey {
                case mode = "mode"
                case currency = "currency"
            }

            /// How to resolve the drift
            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Mode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case accept
                case adjustment
                case unknown(String)

                public static var allKnownCases: [Mode] {
                    [.accept, .adjustment]
                }

                public static var allCases: [Mode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "accept": self = .accept
                    case "adjustment": self = .adjustment
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .accept: return "accept"
                    case .adjustment: return "adjustment"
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

    /// PUT /api/accounts/{id}/statement-balances/{currency}: Set a per-currency statement reading
    public struct SetAccountStatementBalance: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "setAccountStatementBalance"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/accounts/{id}/statement-balances/{currency}"

        public var id: AccountID
        public var currency: CurrencyCode
        public var body: Body

        public init(id: AccountID, currency: CurrencyCode, body: Body) {
            self.id = id
            self.currency = currency
            self.body = body
        }

        public var path: String { "/api/accounts/\(APIPath.segment(APIQuery.value(id)))/statement-balances/\(APIPath.segment(APIQuery.value(currency)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let accountId: AccountID
            public let currency: CurrencyCode
            public let balance: Decimal
            public let balanceDate: CalendarDay
            public let links: [JSONValue]

            public init(accountId: AccountID, currency: CurrencyCode, balance: Decimal, balanceDate: CalendarDay, links: [JSONValue]) {
                self.accountId = accountId
                self.currency = currency
                self.balance = balance
                self.balanceDate = balanceDate
                self.links = links
            }

            enum CodingKeys: String, CodingKey {
                case accountId = "account_id"
                case currency = "currency"
                case balance = "balance"
                case balanceDate = "balance_date"
                case links = "links"
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let balance: Decimal
            public let date: CalendarDay

            public init(balance: Decimal, date: CalendarDay) {
                self.balance = balance
                self.date = date
            }

            enum CodingKeys: String, CodingKey {
                case balance = "balance"
                case date = "date"
            }
        }
    }

    /// PUT /api/investments/transactions/broker: Atomically re-tag reviewed portfolio transactions to a
    /// broker
    public struct BulkRetagPortfolioTransactions: APIOperation {
        public typealias Response = OpenAPI.PortfolioBrokerRetagReceipt
        public static let operationId = "bulkRetagPortfolioTransactions"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/investments/transactions/broker"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/investments/transactions/broker" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let transactionIds: [TransactionID]
            public let fromAccountId: AccountID?
            public let toAccountId: AccountID?
            public let idempotencyKey: String

            public init(transactionIds: [TransactionID], fromAccountId: AccountID? = nil, toAccountId: AccountID? = nil, idempotencyKey: String) {
                self.transactionIds = transactionIds
                self.fromAccountId = fromAccountId
                self.toAccountId = toAccountId
                self.idempotencyKey = idempotencyKey
            }

            enum CodingKeys: String, CodingKey {
                case transactionIds = "transaction_ids"
                case fromAccountId = "from_account_id"
                case toAccountId = "to_account_id"
                case idempotencyKey = "idempotency_key"
            }
        }
    }

    /// GET /api/info/portfolio-summary: Get portfolio summary per investment
    public struct GetPortfolioSummary: APIOperation {
        public typealias Response = OpenAPI.PortfolioSummaryEnvelope
        public static let operationId = "getPortfolioSummary"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/portfolio-summary"

        /// Target currency (3-letter code; `target_currency` is an alias). A malformed code falls back
        /// to EUR. A repeated key returns 400.
        public var currency: CurrencyCode?
        /// Optional scope. true (default) retains active-only summaries/totals and the existing cache.
        /// false includes all holdings canonically plus an inactive-only archivedPresentation matching
        /// the existing web archive. Only literal true/false accepted; repeated keys return 400. Scope
        /// and currency have separate cache entries.
        public var active: Bool?

        public init(currency: CurrencyCode? = nil, active: Bool? = nil) {
            self.currency = currency
            self.active = active
        }

        public var path: String { "/api/info/portfolio-summary" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            return items
        }
    }

    /// POST /api/categories/tree: Create a category at any depth
    public struct CreateCategoryNode: APIOperation {
        public typealias Response = OpenAPI.CategoryNodeEnvelope
        public static let operationId = "createCategoryNode"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/categories/tree"

        public var body: OpenAPI.CategoryNodeCreate

        public init(body: OpenAPI.CategoryNodeCreate) {
            self.body = body
        }

        public var path: String { "/api/categories/tree" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// PATCH /api/categories/tree/{id}: Rename, move, describe, or activate a category node
    public struct UpdateCategoryNode: APIOperation {
        public typealias Response = OpenAPI.CategoryNodeEnvelope
        public static let operationId = "updateCategoryNode"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/categories/tree/{id}"

        public var id: CategoryID
        public var body: OpenAPI.CategoryNodeUpdate

        public init(id: CategoryID, body: OpenAPI.CategoryNodeUpdate) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/categories/tree/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// DELETE /api/categories/tree/{id}: Delete a childless category node
    public struct DeleteCategoryNode: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteCategoryNode"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/categories/tree/{id}"

        public var id: CategoryID

        public init(id: CategoryID) {
            self.id = id
        }

        public var path: String { "/api/categories/tree/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/categories/tree/{id}/merge: Merge a category and its children into another active
    /// category
    public struct MergeCategoryNode: APIOperation {
        public typealias Response = OpenAPI.CategoryNodeEnvelope
        public static let operationId = "mergeCategoryNode"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/categories/tree/{id}/merge"

        public var id: CategoryID
        public var body: Body

        public init(id: CategoryID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/categories/tree/\(APIPath.segment(APIQuery.value(id)))/merge" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let targetId: CategoryID

            public init(targetId: CategoryID) {
                self.targetId = targetId
            }

            enum CodingKeys: String, CodingKey {
                case targetId = "targetId"
            }
        }
    }

    /// DELETE /api/recipients/{id}: Delete recipient
    public struct DeleteRecipient: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteRecipient"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/recipients/{id}"

        public var id: RecipientID

        public init(id: RecipientID) {
            self.id = id
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/recipients/{id}/merge: Merge aliases into the primary recipient identified by id
    public struct MergeRecipient: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "mergeRecipient"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/recipients/{id}/merge"

        public var id: RecipientID
        public var body: Body

        public init(id: RecipientID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/merge" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Each id is an integer or a digit string.
            public let aliasIds: [RecipientID]

            public init(aliasIds: [RecipientID]) {
                self.aliasIds = aliasIds
            }

            enum CodingKeys: String, CodingKey {
                case aliasIds = "alias_ids"
            }
        }
    }

    /// POST /api/recipients/{id}/unmerge: Unmerge recipient
    public struct UnmergeRecipient: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "unmergeRecipient"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/recipients/{id}/unmerge"

        public var id: RecipientID

        public init(id: RecipientID) {
            self.id = id
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/unmerge" }
    }

    /// GET /api/recipients/{id}/patterns: List auto-assign patterns for recipient
    public struct GetRecipientPatterns: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getRecipientPatterns"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/recipients/{id}/patterns"

        public var id: RecipientID

        public init(id: RecipientID) {
            self.id = id
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/patterns" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [OpenAPI.RecipientPattern]
            public let total: Int

            public init(items: [OpenAPI.RecipientPattern], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }
        }
    }

    /// POST /api/recipients/{id}/patterns: Create auto-assign pattern
    public struct CreateRecipientPattern: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "createRecipientPattern"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/recipients/{id}/patterns"

        public var id: RecipientID
        public var body: Body

        public init(id: RecipientID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/patterns" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let id: RecipientPatternID

            public init(id: RecipientPatternID) {
                self.id = id
            }

            enum CodingKeys: String, CodingKey {
                case id = "id"
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let pattern: String
            public let patternKind: PatternKind?
            public let caseSensitive: Bool?
            public let priority: Int?
            public let notes: String?

            public init(pattern: String, patternKind: PatternKind? = nil, caseSensitive: Bool? = nil, priority: Int? = nil, notes: String? = nil) {
                self.pattern = pattern
                self.patternKind = patternKind
                self.caseSensitive = caseSensitive
                self.priority = priority
                self.notes = notes
            }

            enum CodingKeys: String, CodingKey {
                case pattern = "pattern"
                case patternKind = "pattern_kind"
                case caseSensitive = "case_sensitive"
                case priority = "priority"
                case notes = "notes"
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
        }
    }

    /// POST /api/recipients/{id}/patterns/preview: Preview pattern match count
    public struct PreviewRecipientPattern: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "previewRecipientPattern"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/recipients/{id}/patterns/preview"

        public var id: RecipientID
        public var body: Body

        public init(id: RecipientID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/patterns/preview" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let matchCount: Int
            public let recipientIds: [RecipientID]
            /// Only on a `regex` preview.
            public let truncated: Bool?

            public init(matchCount: Int, recipientIds: [RecipientID], truncated: Bool? = nil) {
                self.matchCount = matchCount
                self.recipientIds = recipientIds
                self.truncated = truncated
            }

            enum CodingKeys: String, CodingKey {
                case matchCount = "matchCount"
                case recipientIds = "recipientIds"
                case truncated = "truncated"
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let pattern: String
            public let patternKind: PatternKind?
            public let caseSensitive: Bool?

            public init(pattern: String, patternKind: PatternKind? = nil, caseSensitive: Bool? = nil) {
                self.pattern = pattern
                self.patternKind = patternKind
                self.caseSensitive = caseSensitive
            }

            enum CodingKeys: String, CodingKey {
                case pattern = "pattern"
                case patternKind = "pattern_kind"
                case caseSensitive = "case_sensitive"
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
        }
    }

    /// PATCH /api/recipients/{id}/patterns/{patternId}: Update pattern
    public struct UpdateRecipientPattern: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "updateRecipientPattern"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/recipients/{id}/patterns/{patternId}"

        public var id: RecipientID
        public var patternId: RecipientPatternID
        public var body: Body

        public init(id: RecipientID, patternId: RecipientPatternID, body: Body) {
            self.id = id
            self.patternId = patternId
            self.body = body
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/patterns/\(APIPath.segment(APIQuery.value(patternId)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let pattern: String?
            public let patternKind: PatternKind?
            public let caseSensitive: Bool?
            public let priority: Int?
            public let notes: Nullable<String>
            public let isActive: Bool?

            public init(pattern: String? = nil, patternKind: PatternKind? = nil, caseSensitive: Bool? = nil, priority: Int? = nil, notes: Nullable<String> = .absent, isActive: Bool? = nil) {
                self.pattern = pattern
                self.patternKind = patternKind
                self.caseSensitive = caseSensitive
                self.priority = priority
                self.notes = notes
                self.isActive = isActive
            }

            enum CodingKeys: String, CodingKey {
                case pattern = "pattern"
                case patternKind = "pattern_kind"
                case caseSensitive = "case_sensitive"
                case priority = "priority"
                case notes = "notes"
                case isActive = "is_active"
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.pattern = try container.decodeIfPresent(String.self, forKey: .pattern)
                self.patternKind = try container.decodeIfPresent(PatternKind.self, forKey: .patternKind)
                self.caseSensitive = try container.decodeIfPresent(Bool.self, forKey: .caseSensitive)
                self.priority = try container.decodeIfPresent(Int.self, forKey: .priority)
                self.notes = try container.decodeNullable(String.self, forKey: .notes)
                self.isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(pattern, forKey: .pattern)
                try container.encodeIfPresent(patternKind, forKey: .patternKind)
                try container.encodeIfPresent(caseSensitive, forKey: .caseSensitive)
                try container.encodeIfPresent(priority, forKey: .priority)
                try container.encodeNullable(notes, forKey: .notes)
                try container.encodeIfPresent(isActive, forKey: .isActive)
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
        }
    }

    /// DELETE /api/recipients/{id}/patterns/{patternId}: Delete pattern
    public struct DeleteRecipientPattern: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteRecipientPattern"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/recipients/{id}/patterns/{patternId}"

        public var id: RecipientID
        public var patternId: RecipientPatternID

        public init(id: RecipientID, patternId: RecipientPatternID) {
            self.id = id
            self.patternId = patternId
        }

        public var path: String { "/api/recipients/\(APIPath.segment(APIQuery.value(id)))/patterns/\(APIPath.segment(APIQuery.value(patternId)))" }
    }

    /// GET /api/aggregations/monthly-summary: Monthly income/expense summary
    public struct GetMonthlySummary: APIOperation {
        public typealias Response = OpenAPI.AggregationUnconverted
        public static let operationId = "getMonthlySummary"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/monthly-summary"

        public var currency: CurrencyCode?
        /// Inclusive lower transaction-date bound. Ignored when all_time=true.
        public var startDate: CalendarDay?
        /// Inclusive upper transaction-date bound. Ignored when all_time=true.
        public var endDate: CalendarDay?
        /// Return the complete history and ignore explicit date bounds.
        public var allTime: Bool?
        public var excludedCategoryIds: [CategoryID]?
        public var excludedRecipientIds: [RecipientID]?

        public init(currency: CurrencyCode? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, allTime: Bool? = nil, excludedCategoryIds: [CategoryID]? = nil, excludedRecipientIds: [RecipientID]? = nil) {
            self.currency = currency
            self.startDate = startDate
            self.endDate = endDate
            self.allTime = allTime
            self.excludedCategoryIds = excludedCategoryIds
            self.excludedRecipientIds = excludedRecipientIds
        }

        public var path: String { "/api/aggregations/monthly-summary" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let allTime { items.append(URLQueryItem(name: "all_time", value: APIQuery.value(allTime))) }
            if let excludedCategoryIds { for value in excludedCategoryIds { items.append(URLQueryItem(name: "excluded_category_ids", value: APIQuery.value(value))) } }
            if let excludedRecipientIds { for value in excludedRecipientIds { items.append(URLQueryItem(name: "excluded_recipient_ids", value: APIQuery.value(value))) } }
            return items
        }
    }

    /// GET /api/aggregations/average-vs-current: Current month vs historical average
    public struct GetAverageVsCurrent: APIOperation {
        public typealias Response = OpenAPI.AggregationUnconverted
        public static let operationId = "getAverageVsCurrent"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/average-vs-current"

        public var currency: CurrencyCode?

        public init(currency: CurrencyCode? = nil) {
            self.currency = currency
        }

        public var path: String { "/api/aggregations/average-vs-current" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/aggregations/bank-balances: Current balance per bank account
    public struct GetBankBalances: APIOperation {
        public typealias Response = OpenAPI.AggregationUnconverted
        public static let operationId = "getBankBalances"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/bank-balances"

        public init() {}

        public var path: String { "/api/aggregations/bank-balances" }
    }

    /// GET /api/info/net-worth: Get net worth summary
    public struct GetNetWorth: APIOperation {
        public typealias Response = OpenAPI.NetWorthResponse
        public static let operationId = "getNetWorth"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/net-worth"

        /// Target currency (3-letter code; `target_currency` is an alias). A malformed code falls back
        /// to EUR. A repeated key returns 400.
        public var currency: CurrencyCode?
        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(currency: CurrencyCode? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.currency = currency
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/info/net-worth" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// GET /api/aggregations/cashflow-forecast-methods: List available cashflow forecast methods
    public struct GetCashflowForecastMethods: APIOperation {
        public typealias Response = OpenAPI.AggregationForecast
        public static let operationId = "getCashflowForecastMethods"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/cashflow-forecast-methods"

        public init() {}

        public var path: String { "/api/aggregations/cashflow-forecast-methods" }
    }

    /// GET /api/aggregations/cashflow-forecast-rolling: Rolling-window cashflow forecast
    public struct GetCashflowForecastRolling: APIOperation {
        public typealias Response = OpenAPI.AggregationForecast
        public static let operationId = "getCashflowForecastRolling"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/cashflow-forecast-rolling"

        public var months: Int?
        public var currency: CurrencyCode?

        public init(months: Int? = nil, currency: CurrencyCode? = nil) {
            self.months = months
            self.currency = currency
        }

        public var path: String { "/api/aggregations/cashflow-forecast-rolling" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let months { items.append(URLQueryItem(name: "months", value: APIQuery.value(months))) }
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/aggregations/cashflow-forecast-accuracy: Forecast accuracy metrics vs actuals
    public struct GetCashflowForecastAccuracy: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getCashflowForecastAccuracy"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/cashflow-forecast-accuracy"

        public init() {}

        public var path: String { "/api/aggregations/cashflow-forecast-accuracy" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let data: Data
            public let meta: Meta

            public init(data: Data, meta: Meta) {
                self.data = data
                self.meta = meta
            }

            enum CodingKeys: String, CodingKey {
                case data = "data"
                case meta = "meta"
            }

            public struct Data: Codable, Equatable, Sendable {
                public let methods: [JSONValue]
                public let limitMonths: Int

                public init(methods: [JSONValue], limitMonths: Int) {
                    self.methods = methods
                    self.limitMonths = limitMonths
                }

                enum CodingKeys: String, CodingKey {
                    case methods = "methods"
                    case limitMonths = "limit_months"
                }
            }

            public struct Meta: Codable, Equatable, Sendable {
                public let source: String

                public init(source: String) {
                    self.source = source
                }

                enum CodingKeys: String, CodingKey {
                    case source = "source"
                }
            }
        }
    }

    /// GET /api/info/transaction-count: Get transaction count
    public struct GetTransactionCount: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getTransactionCount"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/transaction-count"

        /// Preferred account filter (exact FK match, ADR-088); bank_account remains a substring escape
        /// hatch
        public var accountId: AccountID?
        public var bankAccount: String?

        public init(accountId: AccountID? = nil, bankAccount: String? = nil) {
            self.accountId = accountId
            self.bankAccount = bankAccount
        }

        public var path: String { "/api/info/transaction-count" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let accountId { items.append(URLQueryItem(name: "account_id", value: APIQuery.value(accountId))) }
            if let bankAccount { items.append(URLQueryItem(name: "bank_account", value: APIQuery.value(bankAccount))) }
            return items
        }
    }

    /// GET /api/categories: List categories
    public struct GetCategories: APIOperation {
        public typealias Response = OpenAPI.CategoryList
        public static let operationId = "getCategories"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/categories"

        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?
        public var search: String?
        public var isActive: Bool?

        public init(limit: Int? = nil, offset: Int? = nil, search: String? = nil, isActive: Bool? = nil) {
            self.limit = limit
            self.offset = offset
            self.search = search
            self.isActive = isActive
        }

        public var path: String { "/api/categories" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            if let search { items.append(URLQueryItem(name: "search", value: APIQuery.value(search))) }
            if let isActive { items.append(URLQueryItem(name: "is_active", value: APIQuery.value(isActive))) }
            return items
        }
    }

    /// GET /api/aggregations/category-pivot: Category spending pivot (months × categories)
    public struct GetCategoryPivot: APIOperation {
        public typealias Response = OpenAPI.AggregationCategoryPivot
        public static let operationId = "getCategoryPivot"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/category-pivot"

        public var currency: CurrencyCode?
        /// Inclusive lower transaction-date bound.
        public var startDate: CalendarDay?
        /// Inclusive upper transaction-date bound.
        public var endDate: CalendarDay?
        public var excludedCategoryIds: [CategoryID]?
        public var excludedRecipientIds: [RecipientID]?

        public init(currency: CurrencyCode? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, excludedCategoryIds: [CategoryID]? = nil, excludedRecipientIds: [RecipientID]? = nil) {
            self.currency = currency
            self.startDate = startDate
            self.endDate = endDate
            self.excludedCategoryIds = excludedCategoryIds
            self.excludedRecipientIds = excludedRecipientIds
        }

        public var path: String { "/api/aggregations/category-pivot" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let excludedCategoryIds { for value in excludedCategoryIds { items.append(URLQueryItem(name: "excluded_category_ids", value: APIQuery.value(value))) } }
            if let excludedRecipientIds { for value in excludedRecipientIds { items.append(URLQueryItem(name: "excluded_recipient_ids", value: APIQuery.value(value))) } }
            return items
        }
    }

    /// GET /api/aggregations/recipient-insights: Spending insights by recipient
    public struct GetRecipientInsights: APIOperation {
        public typealias Response = OpenAPI.AggregationUnconverted
        public static let operationId = "getRecipientInsights"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/recipient-insights"

        public var currency: CurrencyCode?
        /// Inclusive lower transaction-date bound.
        public var startDate: CalendarDay?
        /// Inclusive upper transaction-date bound.
        public var endDate: CalendarDay?

        public init(currency: CurrencyCode? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil) {
            self.currency = currency
            self.startDate = startDate
            self.endDate = endDate
        }

        public var path: String { "/api/aggregations/recipient-insights" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            return items
        }
    }

    /// GET /api/aggregations/recipient-by-year: Recipient spending grouped by year
    public struct GetRecipientByYear: APIOperation {
        public typealias Response = OpenAPI.AggregationUnconverted
        public static let operationId = "getRecipientByYear"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/recipient-by-year"

        public var currency: CurrencyCode?
        /// Inclusive lower transaction-date bound.
        public var startDate: CalendarDay?
        /// Inclusive upper transaction-date bound.
        public var endDate: CalendarDay?
        public var excludedCategoryIds: [CategoryID]?
        public var excludedRecipientIds: [RecipientID]?

        public init(currency: CurrencyCode? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, excludedCategoryIds: [CategoryID]? = nil, excludedRecipientIds: [RecipientID]? = nil) {
            self.currency = currency
            self.startDate = startDate
            self.endDate = endDate
            self.excludedCategoryIds = excludedCategoryIds
            self.excludedRecipientIds = excludedRecipientIds
        }

        public var path: String { "/api/aggregations/recipient-by-year" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let excludedCategoryIds { for value in excludedCategoryIds { items.append(URLQueryItem(name: "excluded_category_ids", value: APIQuery.value(value))) } }
            if let excludedRecipientIds { for value in excludedRecipientIds { items.append(URLQueryItem(name: "excluded_recipient_ids", value: APIQuery.value(value))) } }
            return items
        }
    }

    /// GET /api/aggregations/sankey: Balanced Sankey flow data (income/funding gap → spending →
    /// category)
    public struct GetSankey: APIOperation {
        public typealias Response = OpenAPI.AggregationUnconverted
        public static let operationId = "getSankey"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/sankey"

        public var year: Int?
        public var excludedCategoryIds: [CategoryID]?
        public var excludedRecipientIds: [RecipientID]?
        public var currency: CurrencyCode?

        public init(year: Int? = nil, excludedCategoryIds: [CategoryID]? = nil, excludedRecipientIds: [RecipientID]? = nil, currency: CurrencyCode? = nil) {
            self.year = year
            self.excludedCategoryIds = excludedCategoryIds
            self.excludedRecipientIds = excludedRecipientIds
            self.currency = currency
        }

        public var path: String { "/api/aggregations/sankey" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let year { items.append(URLQueryItem(name: "year", value: APIQuery.value(year))) }
            if let excludedCategoryIds { for value in excludedCategoryIds { items.append(URLQueryItem(name: "excluded_category_ids", value: APIQuery.value(value))) } }
            if let excludedRecipientIds { for value in excludedRecipientIds { items.append(URLQueryItem(name: "excluded_recipient_ids", value: APIQuery.value(value))) } }
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/info/insights-digest: Get deterministic Smart Insights findings
    public struct GetInsightsDigest: APIOperation {
        public typealias Response = OpenAPI.InsightsDigestEnvelope
        public static let operationId = "getInsightsDigest"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/insights-digest"

        public init() {}

        public var path: String { "/api/info/insights-digest" }
    }

    /// PUT /api/info/insight-dismissals: Persist an insight dismissal
    public struct DismissInsight: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "dismissInsight"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/info/insight-dismissals"

        public var body: OpenAPI.InsightDismissalRequest

        public init(body: OpenAPI.InsightDismissalRequest) {
            self.body = body
        }

        public var path: String { "/api/info/insight-dismissals" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// GET /api/saved-charts: List saved charts
    public struct GetSavedCharts: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getSavedCharts"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/saved-charts"

        /// Page size. Omit (together with offset) to receive the whole collection. Values above the
        /// endpoint's cap are clamped.
        public var limit: Int?
        /// Rows to skip. Omit (together with limit) to receive the whole collection.
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/saved-charts" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int?
            public let offset: Int?
            public let items: [OpenAPI.SavedChart]

            public init(total: Int, limit: Int? = nil, offset: Int? = nil, items: [OpenAPI.SavedChart]) {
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
    }

    /// POST /api/saved-charts: Create saved chart
    public struct CreateSavedChart: APIOperation {
        public typealias Response = OpenAPI.SavedChart
        public static let operationId = "createSavedChart"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/saved-charts"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/saved-charts" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Chart name (non-empty, max 500 chars)
            public let name: String
            public let chartType: ChartType?
            /// ranked only valid with chartType=bar
            public let chartVariant: ChartVariant?
            /// Ignored when chartVariant=ranked
            public let timeBucket: TimeBucket?
            public let categoryIds: [CategoryID]?
            public let recipientIds: [RecipientID]?
            public let tagIds: [TagID]?
            public let allCategories: Bool?
            public let allRecipients: Bool?
            public let allTags: Bool?
            public let dateRangeStart: CalendarDay?
            public let dateRangeEnd: CalendarDay?

            public init(name: String, chartType: ChartType? = nil, chartVariant: ChartVariant? = nil, timeBucket: TimeBucket? = nil, categoryIds: [CategoryID]? = nil, recipientIds: [RecipientID]? = nil, tagIds: [TagID]? = nil, allCategories: Bool? = nil, allRecipients: Bool? = nil, allTags: Bool? = nil, dateRangeStart: CalendarDay? = nil, dateRangeEnd: CalendarDay? = nil) {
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
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case chartType = "chartType"
                case chartVariant = "chartVariant"
                case timeBucket = "timeBucket"
                case categoryIds = "categoryIds"
                case recipientIds = "recipientIds"
                case tagIds = "tagIds"
                case allCategories = "allCategories"
                case allRecipients = "allRecipients"
                case allTags = "allTags"
                case dateRangeStart = "dateRangeStart"
                case dateRangeEnd = "dateRangeEnd"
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

            /// ranked only valid with chartType=bar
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

            /// Ignored when chartVariant=ranked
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
    }

    /// PATCH /api/saved-charts/{id}: Update saved chart
    public struct UpdateSavedChart: APIOperation {
        public typealias Response = OpenAPI.SavedChart
        public static let operationId = "updateSavedChart"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/saved-charts/{id}"

        public var id: SavedChartID
        public var body: Body

        public init(id: SavedChartID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/saved-charts/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String?
            public let chartType: ChartType?
            /// ranked only valid with chartType=bar
            public let chartVariant: ChartVariant?
            public let timeBucket: TimeBucket?
            public let categoryIds: [CategoryID]?
            public let recipientIds: [RecipientID]?
            public let tagIds: [TagID]?
            public let allCategories: Bool?
            public let allRecipients: Bool?
            public let allTags: Bool?
            public let dateRangeStart: Nullable<CalendarDay>
            public let dateRangeEnd: Nullable<CalendarDay>

            public init(name: String? = nil, chartType: ChartType? = nil, chartVariant: ChartVariant? = nil, timeBucket: TimeBucket? = nil, categoryIds: [CategoryID]? = nil, recipientIds: [RecipientID]? = nil, tagIds: [TagID]? = nil, allCategories: Bool? = nil, allRecipients: Bool? = nil, allTags: Bool? = nil, dateRangeStart: Nullable<CalendarDay> = .absent, dateRangeEnd: Nullable<CalendarDay> = .absent) {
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
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case chartType = "chartType"
                case chartVariant = "chartVariant"
                case timeBucket = "timeBucket"
                case categoryIds = "categoryIds"
                case recipientIds = "recipientIds"
                case tagIds = "tagIds"
                case allCategories = "allCategories"
                case allRecipients = "allRecipients"
                case allTags = "allTags"
                case dateRangeStart = "dateRangeStart"
                case dateRangeEnd = "dateRangeEnd"
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.name = try container.decodeIfPresent(String.self, forKey: .name)
                self.chartType = try container.decodeIfPresent(ChartType.self, forKey: .chartType)
                self.chartVariant = try container.decodeIfPresent(ChartVariant.self, forKey: .chartVariant)
                self.timeBucket = try container.decodeIfPresent(TimeBucket.self, forKey: .timeBucket)
                self.categoryIds = try container.decodeIfPresent([CategoryID].self, forKey: .categoryIds)
                self.recipientIds = try container.decodeIfPresent([RecipientID].self, forKey: .recipientIds)
                self.tagIds = try container.decodeIfPresent([TagID].self, forKey: .tagIds)
                self.allCategories = try container.decodeIfPresent(Bool.self, forKey: .allCategories)
                self.allRecipients = try container.decodeIfPresent(Bool.self, forKey: .allRecipients)
                self.allTags = try container.decodeIfPresent(Bool.self, forKey: .allTags)
                self.dateRangeStart = try container.decodeNullable(CalendarDay.self, forKey: .dateRangeStart)
                self.dateRangeEnd = try container.decodeNullable(CalendarDay.self, forKey: .dateRangeEnd)
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(name, forKey: .name)
                try container.encodeIfPresent(chartType, forKey: .chartType)
                try container.encodeIfPresent(chartVariant, forKey: .chartVariant)
                try container.encodeIfPresent(timeBucket, forKey: .timeBucket)
                try container.encodeIfPresent(categoryIds, forKey: .categoryIds)
                try container.encodeIfPresent(recipientIds, forKey: .recipientIds)
                try container.encodeIfPresent(tagIds, forKey: .tagIds)
                try container.encodeIfPresent(allCategories, forKey: .allCategories)
                try container.encodeIfPresent(allRecipients, forKey: .allRecipients)
                try container.encodeIfPresent(allTags, forKey: .allTags)
                try container.encodeNullable(dateRangeStart, forKey: .dateRangeStart)
                try container.encodeNullable(dateRangeEnd, forKey: .dateRangeEnd)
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

            /// ranked only valid with chartType=bar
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
    }

    /// DELETE /api/saved-charts/{id}: Delete saved chart
    public struct DeleteSavedChart: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteSavedChart"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/saved-charts/{id}"

        public var id: SavedChartID

        public init(id: SavedChartID) {
            self.id = id
        }

        public var path: String { "/api/saved-charts/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/aggregations/recipient-pivot: Top-recipient spending pivot (months × recipients)
    public struct GetRecipientPivot: APIOperation {
        public typealias Response = OpenAPI.AggregationPeriodPivot
        public static let operationId = "getRecipientPivot"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/recipient-pivot"

        /// Recipient ids to include as series (repeatable). A primary or alias selects its full
        /// cluster.
        public var recipientIds: [RecipientID]?
        /// Canonical recipient cluster ids to exclude (repeatable).
        public var excludedRecipientIds: [RecipientID]?
        public var bucket: String?
        /// Inclusive start date.
        public var startDate: CalendarDay?
        /// Inclusive end date.
        public var endDate: CalendarDay?
        public var currency: CurrencyCode?

        public init(recipientIds: [RecipientID]? = nil, excludedRecipientIds: [RecipientID]? = nil, bucket: String? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, currency: CurrencyCode? = nil) {
            self.recipientIds = recipientIds
            self.excludedRecipientIds = excludedRecipientIds
            self.bucket = bucket
            self.startDate = startDate
            self.endDate = endDate
            self.currency = currency
        }

        public var path: String { "/api/aggregations/recipient-pivot" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let recipientIds { for value in recipientIds { items.append(URLQueryItem(name: "recipient_ids", value: APIQuery.value(value))) } }
            if let excludedRecipientIds { for value in excludedRecipientIds { items.append(URLQueryItem(name: "excluded_recipient_ids", value: APIQuery.value(value))) } }
            if let bucket { items.append(URLQueryItem(name: "bucket", value: APIQuery.value(bucket))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/aggregations/tag-pivot: Per-tag spending pivot (periods × tags) for custom charts
    public struct GetTagPivot: APIOperation {
        public typealias Response = OpenAPI.AggregationPeriodPivot
        public static let operationId = "getTagPivot"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/aggregations/tag-pivot"

        /// Tag ids to include as series (repeatable). Ignored when all=true.
        public var tagIds: [TagID]?
        /// When true, returns all active tags; tag_ids is ignored.
        public var all: Bool?
        public var bucket: String?
        /// Inclusive start date.
        public var startDate: CalendarDay?
        /// Inclusive end date.
        public var endDate: CalendarDay?
        public var currency: CurrencyCode?

        public init(tagIds: [TagID]? = nil, all: Bool? = nil, bucket: String? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, currency: CurrencyCode? = nil) {
            self.tagIds = tagIds
            self.all = all
            self.bucket = bucket
            self.startDate = startDate
            self.endDate = endDate
            self.currency = currency
        }

        public var path: String { "/api/aggregations/tag-pivot" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let tagIds { for value in tagIds { items.append(URLQueryItem(name: "tag_ids", value: APIQuery.value(value))) } }
            if let all { items.append(URLQueryItem(name: "all", value: APIQuery.value(all))) }
            if let bucket { items.append(URLQueryItem(name: "bucket", value: APIQuery.value(bucket))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// POST /api/belgian-tax/compute: Compute Belgian household tax without saving the profile
    public struct ComputeBelgianTax: APIOperation {
        public typealias Response = OpenAPI.BelgianTaxComputation
        public static let operationId = "computeBelgianTax"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/belgian-tax/compute"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/belgian-tax/compute" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let household: OpenAPI.BelgianTaxHouseholdInput

            public init(household: OpenAPI.BelgianTaxHouseholdInput) {
                self.household = household
            }

            enum CodingKeys: String, CodingKey {
                case household = "household"
            }
        }
    }

    /// GET /api/belgian-tax/overview: Read live or historical Belgian tax overview with frozen-result
    /// precedence
    public struct GetBelgianTaxOverview: APIOperation {
        public typealias Response = OpenAPI.BelgianTaxOverview
        public static let operationId = "getBelgianTaxOverview"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/belgian-tax/overview"

        /// Four-digit income year, 0000 through 9999. Omit to select the live household year. A missing
        /// historical snapshot, including any year outside the storable 1900–2200 range, uses a
        /// year-pinned live estimate without creating a snapshot.
        public var year: Int?

        public init(year: Int? = nil) {
            self.year = year
        }

        public var path: String { "/api/belgian-tax/overview" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let year { items.append(URLQueryItem(name: "year", value: APIQuery.value(year))) }
            return items
        }
    }

    /// PUT /api/settings: Atomically replace settings with persisted baselines
    public struct SaveSettings: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "saveSettings"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/settings"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/settings" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let saved: Int?

            public init(saved: Int? = nil) {
                self.saved = saved
            }

            enum CodingKeys: String, CodingKey {
                case saved = "saved"
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let settings: JSONValue
            public let expected: [String: OpenAPI.SettingBaseline]

            public init(settings: JSONValue, expected: [String: OpenAPI.SettingBaseline]) {
                self.settings = settings
                self.expected = expected
            }

            enum CodingKeys: String, CodingKey {
                case settings = "settings"
                case expected = "expected"
            }
        }
    }

    /// GET /api/belgian-tax/dashboard: Read server-computed tax charts, recorded income, and tax widget
    /// presentation
    public struct GetBelgianTaxDashboard: APIOperation {
        public typealias Response = OpenAPI.BelgianTaxDashboard
        public static let operationId = "getBelgianTaxDashboard"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/belgian-tax/dashboard"

        /// Omit to use the live household year.
        public var year: Int?
        public var currency: CurrencyCode?
        /// Defaults to the first day 23 calendar months before today.
        public var startDate: CalendarDay?
        /// Defaults to today in the application timezone.
        public var endDate: CalendarDay?
        public var excludedCategoryIds: [CategoryID]?
        public var excludedRecipientIds: [RecipientID]?

        public init(year: Int? = nil, currency: CurrencyCode? = nil, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, excludedCategoryIds: [CategoryID]? = nil, excludedRecipientIds: [RecipientID]? = nil) {
            self.year = year
            self.currency = currency
            self.startDate = startDate
            self.endDate = endDate
            self.excludedCategoryIds = excludedCategoryIds
            self.excludedRecipientIds = excludedRecipientIds
        }

        public var path: String { "/api/belgian-tax/dashboard" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let year { items.append(URLQueryItem(name: "year", value: APIQuery.value(year))) }
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let excludedCategoryIds { for value in excludedCategoryIds { items.append(URLQueryItem(name: "excluded_category_ids", value: APIQuery.value(value))) } }
            if let excludedRecipientIds { for value in excludedRecipientIds { items.append(URLQueryItem(name: "excluded_recipient_ids", value: APIQuery.value(value))) } }
            return items
        }
    }

    /// GET /api/info/deduction-candidates: Transaction-derived Belgian deduction candidates for one
    /// year
    public struct GetDeductionCandidates: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getDeductionCandidates"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/deduction-candidates"

        /// Calendar year (1970-3000); defaults to the current year.
        public var year: Int?

        public init(year: Int? = nil) {
            self.year = year
        }

        public var path: String { "/api/info/deduction-candidates" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let year { items.append(URLQueryItem(name: "year", value: APIQuery.value(year))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let year: Int
            public let from: CalendarDay
            public let to: CalendarDay
            public let currency: CurrencyCode
            public let byDeductionType: [ByDeductionTypeItem]

            public init(year: Int, from: CalendarDay, to: CalendarDay, currency: CurrencyCode, byDeductionType: [ByDeductionTypeItem]) {
                self.year = year
                self.from = from
                self.to = to
                self.currency = currency
                self.byDeductionType = byDeductionType
            }

            enum CodingKeys: String, CodingKey {
                case year = "year"
                case from = "from"
                case to = "to"
                case currency = "currency"
                case byDeductionType = "byDeductionType"
            }

            public struct ByDeductionTypeItem: Codable, Equatable, Sendable {
                public let deductionType: String
                public let total: Decimal
                /// The total split by account owner; the three values add up to `total`.
                public let byOwner: ByOwner?
                /// Server-side partner attribution assuming two partners; a single-person caller uses the
                /// complete total for A.
                public let partnerShares: PartnerShares?
                public let categoryCount: Int
                public let categories: [CategoriesItem]

                public init(deductionType: String, total: Decimal, byOwner: ByOwner? = nil, partnerShares: PartnerShares? = nil, categoryCount: Int, categories: [CategoriesItem]) {
                    self.deductionType = deductionType
                    self.total = total
                    self.byOwner = byOwner
                    self.partnerShares = partnerShares
                    self.categoryCount = categoryCount
                    self.categories = categories
                }

                enum CodingKeys: String, CodingKey {
                    case deductionType = "deductionType"
                    case total = "total"
                    case byOwner = "byOwner"
                    case partnerShares = "partnerShares"
                    case categoryCount = "categoryCount"
                    case categories = "categories"
                }

                public struct ByOwner: Codable, Equatable, Sendable {
                    public let me: Decimal
                    public let partner: Decimal
                    public let joint: Decimal

                    public init(me: Decimal, partner: Decimal, joint: Decimal) {
                        self.me = me
                        self.partner = partner
                        self.joint = joint
                    }

                    enum CodingKeys: String, CodingKey {
                        case me = "me"
                        case partner = "partner"
                        case joint = "joint"
                    }
                }

                public struct PartnerShares: Codable, Equatable, Sendable {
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

                public struct CategoriesItem: Codable, Equatable, Sendable {
                    public let category: String
                    public let total: Decimal
                    public let count: Int

                    public init(category: String, total: Decimal, count: Int) {
                        self.category = category
                        self.total = total
                        self.count = count
                    }

                    enum CodingKeys: String, CodingKey {
                        case category = "category"
                        case total = "total"
                        case count = "count"
                    }
                }
            }
        }
    }

    /// GET /api/investments: List investments
    public struct GetInvestments: APIOperation {
        public typealias Response = OpenAPI.InvestmentList
        public static let operationId = "getInvestments"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments"

        /// Filter one exact asset class.
        public var assetClass: String?
        /// true restricts to active investments; false returns active and inactive investments.
        public var active: Bool?
        /// Lenient pagination parser defaults invalid limits and clamps at 1000.
        public var limit: Int?
        public var offset: Int?

        public init(assetClass: String? = nil, active: Bool? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.assetClass = assetClass
            self.active = active
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/investments" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let assetClass { items.append(URLQueryItem(name: "asset_class", value: APIQuery.value(assetClass))) }
            if let active { items.append(URLQueryItem(name: "active", value: APIQuery.value(active))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/investments: Create an investment
    public struct CreateInvestment: APIOperation {
        public typealias Response = OpenAPI.Investment
        public static let operationId = "createInvestment"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/investments"

        public var body: OpenAPI.InvestmentCreateRequest

        public init(body: OpenAPI.InvestmentCreateRequest) {
            self.body = body
        }

        public var path: String { "/api/investments" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// PATCH /api/investments/{id}: Update investment
    public struct UpdateInvestment: APIOperation {
        public typealias Response = OpenAPI.Investment
        public static let operationId = "updateInvestment"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/investments/{id}"

        public var id: InvestmentID
        public var body: OpenAPI.InvestmentUpdateRequest

        public init(id: InvestmentID, body: OpenAPI.InvestmentUpdateRequest) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// DELETE /api/investments/{id}: Delete investment
    public struct DeleteInvestment: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteInvestment"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/investments/{id}"

        public var id: InvestmentID

        public init(id: InvestmentID) {
            self.id = id
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/investments/{id}: Get investment
    public struct GetInvestment: APIOperation {
        public typealias Response = OpenAPI.Investment
        public static let operationId = "getInvestment"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/{id}"

        public var id: InvestmentID

        public init(id: InvestmentID) {
            self.id = id
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/investments/{id}/transactions: List transactions for investment
    public struct GetInvestmentTransactions: APIOperation {
        public typealias Response = OpenAPI.PortfolioTransactionList
        public static let operationId = "getInvestmentTransactions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/{id}/transactions"

        public var id: InvestmentID
        public var limit: Int?
        public var offset: Int?

        public init(id: InvestmentID, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))/transactions" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/investments/{id}/transactions: Create transaction for investment
    public struct CreateInvestmentTransaction: APIOperation {
        public typealias Response = OpenAPI.PortfolioTransaction
        public static let operationId = "createInvestmentTransaction"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/investments/{id}/transactions"

        public var id: InvestmentID
        public var body: Body

        public init(id: InvestmentID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))/transactions" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let type: OpenAPI.PortfolioTxnType
            public let date: CalendarDay
            public let amount: Decimal?
            public let units: Decimal?
            public let pricePerUnit: Decimal?
            public let fees: Decimal?
            public let taxes: Decimal?
            /// Only meaningful for dividend transactions
            public let dividendAmountConvention: DividendAmountConvention?
            public let currency: CurrencyCode?
            public let note: String?
            public let isRecurring: Bool?
            public let recurrenceInterval: OpenAPI.RecurrenceInterval?
            public let recurrenceEndDate: CalendarDay?
            /// Explicit EUR conversion rate; absent/null is resolved automatically
            public let fxRateToEur: Decimal?
            /// Owning account for the lot (ADR-091); absent or null leaves it unassigned. Accepted and
            /// applied by this operation all along — it was simply undocumented.
            public let accountId: AccountID?

            public init(type: OpenAPI.PortfolioTxnType, date: CalendarDay, amount: Decimal? = nil, units: Decimal? = nil, pricePerUnit: Decimal? = nil, fees: Decimal? = nil, taxes: Decimal? = nil, dividendAmountConvention: DividendAmountConvention? = nil, currency: CurrencyCode? = nil, note: String? = nil, isRecurring: Bool? = nil, recurrenceInterval: OpenAPI.RecurrenceInterval? = nil, recurrenceEndDate: CalendarDay? = nil, fxRateToEur: Decimal? = nil, accountId: AccountID? = nil) {
                self.type = type
                self.date = date
                self.amount = amount
                self.units = units
                self.pricePerUnit = pricePerUnit
                self.fees = fees
                self.taxes = taxes
                self.dividendAmountConvention = dividendAmountConvention
                self.currency = currency
                self.note = note
                self.isRecurring = isRecurring
                self.recurrenceInterval = recurrenceInterval
                self.recurrenceEndDate = recurrenceEndDate
                self.fxRateToEur = fxRateToEur
                self.accountId = accountId
            }

            enum CodingKeys: String, CodingKey {
                case type = "type"
                case date = "date"
                case amount = "amount"
                case units = "units"
                case pricePerUnit = "price_per_unit"
                case fees = "fees"
                case taxes = "taxes"
                case dividendAmountConvention = "dividend_amount_convention"
                case currency = "currency"
                case note = "note"
                case isRecurring = "is_recurring"
                case recurrenceInterval = "recurrence_interval"
                case recurrenceEndDate = "recurrence_end_date"
                case fxRateToEur = "fx_rate_to_eur"
                case accountId = "account_id"
            }

            /// Only meaningful for dividend transactions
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
        }
    }

    /// PATCH /api/investments/transactions/{txnId}: Update portfolio transaction
    public struct UpdatePortfolioTransaction: APIOperation {
        public typealias Response = OpenAPI.PortfolioTransaction
        public static let operationId = "updatePortfolioTransaction"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/investments/transactions/{txnId}"

        public var txnId: PortfolioTransactionID
        public var body: Body

        public init(txnId: PortfolioTransactionID, body: Body) {
            self.txnId = txnId
            self.body = body
        }

        public var path: String { "/api/investments/transactions/\(APIPath.segment(APIQuery.value(txnId)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let type: OpenAPI.PortfolioTxnType?
            public let date: CalendarDay?
            public let amount: Decimal?
            public let units: Decimal?
            public let pricePerUnit: Decimal?
            public let fees: Decimal?
            public let taxes: Decimal?
            /// Only meaningful for dividend transactions
            public let dividendAmountConvention: DividendAmountConvention?
            public let currency: CurrencyCode?
            /// Explicit EUR conversion rate; null clears it
            public let fxRateToEur: Nullable<Decimal>
            /// Owning account for the lot (ADR-091); null = unassigned
            public let accountId: Nullable<AccountID>
            /// Free-text note; null clears it
            public let note: Nullable<String>
            public let isRecurring: Bool?
            public let recurrenceInterval: OpenAPI.RecurrenceInterval?
            public let recurrenceEndDate: Nullable<CalendarDay>

            public init(type: OpenAPI.PortfolioTxnType? = nil, date: CalendarDay? = nil, amount: Decimal? = nil, units: Decimal? = nil, pricePerUnit: Decimal? = nil, fees: Decimal? = nil, taxes: Decimal? = nil, dividendAmountConvention: DividendAmountConvention? = nil, currency: CurrencyCode? = nil, fxRateToEur: Nullable<Decimal> = .absent, accountId: Nullable<AccountID> = .absent, note: Nullable<String> = .absent, isRecurring: Bool? = nil, recurrenceInterval: OpenAPI.RecurrenceInterval? = nil, recurrenceEndDate: Nullable<CalendarDay> = .absent) {
                self.type = type
                self.date = date
                self.amount = amount
                self.units = units
                self.pricePerUnit = pricePerUnit
                self.fees = fees
                self.taxes = taxes
                self.dividendAmountConvention = dividendAmountConvention
                self.currency = currency
                self.fxRateToEur = fxRateToEur
                self.accountId = accountId
                self.note = note
                self.isRecurring = isRecurring
                self.recurrenceInterval = recurrenceInterval
                self.recurrenceEndDate = recurrenceEndDate
            }

            enum CodingKeys: String, CodingKey {
                case type = "type"
                case date = "date"
                case amount = "amount"
                case units = "units"
                case pricePerUnit = "price_per_unit"
                case fees = "fees"
                case taxes = "taxes"
                case dividendAmountConvention = "dividend_amount_convention"
                case currency = "currency"
                case fxRateToEur = "fx_rate_to_eur"
                case accountId = "account_id"
                case note = "note"
                case isRecurring = "is_recurring"
                case recurrenceInterval = "recurrence_interval"
                case recurrenceEndDate = "recurrence_end_date"
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.type = try container.decodeIfPresent(OpenAPI.PortfolioTxnType.self, forKey: .type)
                self.date = try container.decodeIfPresent(CalendarDay.self, forKey: .date)
                self.amount = try container.decodeIfPresent(Decimal.self, forKey: .amount)
                self.units = try container.decodeIfPresent(Decimal.self, forKey: .units)
                self.pricePerUnit = try container.decodeIfPresent(Decimal.self, forKey: .pricePerUnit)
                self.fees = try container.decodeIfPresent(Decimal.self, forKey: .fees)
                self.taxes = try container.decodeIfPresent(Decimal.self, forKey: .taxes)
                self.dividendAmountConvention = try container.decodeIfPresent(DividendAmountConvention.self, forKey: .dividendAmountConvention)
                self.currency = try container.decodeIfPresent(CurrencyCode.self, forKey: .currency)
                self.fxRateToEur = try container.decodeNullable(Decimal.self, forKey: .fxRateToEur)
                self.accountId = try container.decodeNullable(AccountID.self, forKey: .accountId)
                self.note = try container.decodeNullable(String.self, forKey: .note)
                self.isRecurring = try container.decodeIfPresent(Bool.self, forKey: .isRecurring)
                self.recurrenceInterval = try container.decodeIfPresent(OpenAPI.RecurrenceInterval.self, forKey: .recurrenceInterval)
                self.recurrenceEndDate = try container.decodeNullable(CalendarDay.self, forKey: .recurrenceEndDate)
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(type, forKey: .type)
                try container.encodeIfPresent(date, forKey: .date)
                try container.encodeIfPresent(amount, forKey: .amount)
                try container.encodeIfPresent(units, forKey: .units)
                try container.encodeIfPresent(pricePerUnit, forKey: .pricePerUnit)
                try container.encodeIfPresent(fees, forKey: .fees)
                try container.encodeIfPresent(taxes, forKey: .taxes)
                try container.encodeIfPresent(dividendAmountConvention, forKey: .dividendAmountConvention)
                try container.encodeIfPresent(currency, forKey: .currency)
                try container.encodeNullable(fxRateToEur, forKey: .fxRateToEur)
                try container.encodeNullable(accountId, forKey: .accountId)
                try container.encodeNullable(note, forKey: .note)
                try container.encodeIfPresent(isRecurring, forKey: .isRecurring)
                try container.encodeIfPresent(recurrenceInterval, forKey: .recurrenceInterval)
                try container.encodeNullable(recurrenceEndDate, forKey: .recurrenceEndDate)
            }

            /// Only meaningful for dividend transactions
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
        }
    }

    /// DELETE /api/investments/transactions/{txnId}: Delete portfolio transaction
    public struct DeletePortfolioTransaction: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deletePortfolioTransaction"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/investments/transactions/{txnId}"

        public var txnId: PortfolioTransactionID

        public init(txnId: PortfolioTransactionID) {
            self.txnId = txnId
        }

        public var path: String { "/api/investments/transactions/\(APIPath.segment(APIQuery.value(txnId)))" }
    }

    /// GET /api/info/portfolio-performance: Get portfolio performance snapshots
    public struct GetPortfolioPerformance: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getPortfolioPerformance"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/portfolio-performance"

        /// Target currency (3-letter code; `target_currency` is an alias). A malformed code falls back
        /// to EUR. A repeated key returns 400.
        public var currency: CurrencyCode?
        /// Chart window. Absent or empty means `all`. An unknown value or a repeated key returns 400.
        public var period: String?

        public init(currency: CurrencyCode? = nil, period: String? = nil) {
            self.currency = currency
            self.period = period
        }

        public var path: String { "/api/info/portfolio-performance" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let period { items.append(URLQueryItem(name: "period", value: APIQuery.value(period))) }
            return items
        }
    }

    /// GET /api/info/portfolio-performance/by-broker: Get forward-only per-broker portfolio snapshots
    public struct GetPortfolioPerformanceByBroker: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getPortfolioPerformanceByBroker"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/portfolio-performance/by-broker"

        /// Target currency (3-letter code; `target_currency` is an alias). A malformed code falls back
        /// to EUR. A repeated key returns 400.
        public var currency: CurrencyCode?
        /// Calendar date; defaults to 2000-01-01 when absent or empty. Any other non-date value returns
        /// 400.
        public var from: CalendarDay?
        /// Calendar date; defaults to today when absent or empty. Any other non-date value returns 400.
        public var to: CalendarDay?

        public init(currency: CurrencyCode? = nil, from: CalendarDay? = nil, to: CalendarDay? = nil) {
            self.currency = currency
            self.from = from
            self.to = to
        }

        public var path: String { "/api/info/portfolio-performance/by-broker" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            if let from { items.append(URLQueryItem(name: "from", value: APIQuery.value(from))) }
            if let to { items.append(URLQueryItem(name: "to", value: APIQuery.value(to))) }
            return items
        }
    }

    /// GET /api/investments/exposure: Aggregate direct and supported fund holdings by issuer, sector,
    /// and issuer country
    public struct GetPortfolioExposure: APIOperation {
        public typealias Response = OpenAPI.PortfolioExposure
        public static let operationId = "getPortfolioExposure"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/exposure"

        public var currency: CurrencyCode?

        public init(currency: CurrencyCode? = nil) {
            self.currency = currency
        }

        public var path: String { "/api/investments/exposure" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// PUT /api/investments/exposure/sources: Add or update explicit portfolio classifications and
    /// fund-holdings documents
    public struct UpsertPortfolioExposureSources: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "upsertPortfolioExposureSources"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/investments/exposure/sources"

        public var body: OpenAPI.PortfolioExposureBundle

        public init(body: OpenAPI.PortfolioExposureBundle) {
            self.body = body
        }

        public var path: String { "/api/investments/exposure/sources" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// GET /api/investments/exposure/classifications: List holdings with their direct classification
    /// for editing by hand
    public struct GetPortfolioExposureClassifications: APIOperation {
        public typealias Response = OpenAPI.PortfolioExposureClassifications
        public static let operationId = "getPortfolioExposureClassifications"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/exposure/classifications"

        public init() {}

        public var path: String { "/api/investments/exposure/classifications" }
    }

    /// PUT /api/investments/exposure/classifications: Set or clear holding classifications by hand
    public struct SavePortfolioExposureClassifications: APIOperation {
        public typealias Response = OpenAPI.PortfolioExposureClassifications
        public static let operationId = "savePortfolioExposureClassifications"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/investments/exposure/classifications"

        public var body: OpenAPI.PortfolioManualClassificationChanges

        public init(body: OpenAPI.PortfolioManualClassificationChanges) {
            self.body = body
        }

        public var path: String { "/api/investments/exposure/classifications" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// POST /api/investments/refresh-prices: Refresh current prices for all investments
    public struct RefreshInvestmentPrices: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "refreshInvestmentPrices"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/investments/refresh-prices"

        public init() {}

        public var path: String { "/api/investments/refresh-prices" }
    }

    /// GET /api/investments/providers: List supported price providers
    public struct ListInvestmentProviders: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "listInvestmentProviders"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/providers"

        public init() {}

        public var path: String { "/api/investments/providers" }
    }

    /// GET /api/investments/{id}/price-history: Get price history for investment
    public struct GetInvestmentPriceHistory: APIOperation {
        public typealias Response = OpenAPI.InvestmentPriceHistoryData
        public static let operationId = "getInvestmentPriceHistory"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/{id}/price-history"

        public var id: InvestmentID
        /// Accepted but ignored; use from_ms.
        public var startDate: CalendarDay?
        /// Accepted but ignored; use to_ms.
        public var endDate: CalendarDay?
        /// Inclusive epoch milliseconds. Missing or non-finite parsed values leave this bound absent.
        public var fromMs: Decimal?
        /// Inclusive epoch milliseconds. Missing or non-finite parsed values leave this bound absent.
        public var toMs: Decimal?
        /// Defaults true; false allows the existing provider fetch/cache behavior. Lenient boolean
        /// parsing is retained.
        public var dbOnly: Bool?

        public init(id: InvestmentID, startDate: CalendarDay? = nil, endDate: CalendarDay? = nil, fromMs: Decimal? = nil, toMs: Decimal? = nil, dbOnly: Bool? = nil) {
            self.id = id
            self.startDate = startDate
            self.endDate = endDate
            self.fromMs = fromMs
            self.toMs = toMs
            self.dbOnly = dbOnly
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))/price-history" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let startDate { items.append(URLQueryItem(name: "start_date", value: APIQuery.value(startDate))) }
            if let endDate { items.append(URLQueryItem(name: "end_date", value: APIQuery.value(endDate))) }
            if let fromMs { items.append(URLQueryItem(name: "from_ms", value: APIQuery.value(fromMs))) }
            if let toMs { items.append(URLQueryItem(name: "to_ms", value: APIQuery.value(toMs))) }
            if let dbOnly { items.append(URLQueryItem(name: "db_only", value: APIQuery.value(dbOnly))) }
            return items
        }
    }

    /// GET /api/investments/{id}/summary: Get investment summary (current value, P&L, units)
    public struct GetInvestmentSummary: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getInvestmentSummary"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/{id}/summary"

        public var id: InvestmentID
        public var currency: CurrencyCode?

        public init(id: InvestmentID, currency: CurrencyCode? = nil) {
            self.id = id
            self.currency = currency
        }

        public var path: String { "/api/investments/\(APIPath.segment(APIQuery.value(id)))/summary" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/market/quote: Get real-time quotes for one or more symbols
    public struct MarketQuote: APIOperation {
        public typealias Response = OpenAPI.MarketQuoteData
        public static let operationId = "marketQuote"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/market/quote"

        /// Comma-separated list of symbols (e.g. `AAPL,MSFT`). A repeated key is joined with commas.
        public var symbols: String
        /// `basic` returns price fields only; any other single value (default full) also fetches
        /// fundamentals/analyst data. A repeated key returns 400.
        public var detail: String?

        public init(symbols: String, detail: String? = nil) {
            self.symbols = symbols
            self.detail = detail
        }

        public var path: String { "/api/market/quote" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "symbols", value: APIQuery.value(symbols)))
            if let detail { items.append(URLQueryItem(name: "detail", value: APIQuery.value(detail))) }
            return items
        }
    }

    /// GET /api/market/news: Get news for symbol
    public struct MarketNews: APIOperation {
        public typealias Response = OpenAPI.MarketNewsData
        public static let operationId = "marketNews"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/market/news"

        /// Comma-separated symbols; the first 10 are used. Defaults to `SPY,QQQ,DIA`. A repeated key is
        /// joined with commas.
        public var symbols: String?
        /// Articles per symbol (max 50). A non-numeric value falls back to 20. A repeated key returns
        /// 400.
        public var count: Int?

        public init(symbols: String? = nil, count: Int? = nil) {
            self.symbols = symbols
            self.count = count
        }

        public var path: String { "/api/market/news" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let symbols { items.append(URLQueryItem(name: "symbols", value: APIQuery.value(symbols))) }
            if let count { items.append(URLQueryItem(name: "count", value: APIQuery.value(count))) }
            return items
        }
    }

    /// GET /api/market/chart: Get historical chart data for symbol
    public struct MarketChart: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "marketChart"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/market/chart"

        public var symbol: String
        /// Lookback window. An unknown value falls back to `1mo`.
        public var range: String?
        public var interval: String?

        public init(symbol: String, range: String? = nil, interval: String? = nil) {
            self.symbol = symbol
            self.range = range
            self.interval = interval
        }

        public var path: String { "/api/market/chart" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "symbol", value: APIQuery.value(symbol)))
            if let range { items.append(URLQueryItem(name: "range", value: APIQuery.value(range))) }
            if let interval { items.append(URLQueryItem(name: "interval", value: APIQuery.value(interval))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let symbol: String?
            public let currency: CurrencyCode?
            public let items: [ItemsItem]
            public let total: Int

            public init(symbol: String? = nil, currency: CurrencyCode? = nil, items: [ItemsItem], total: Int) {
                self.symbol = symbol
                self.currency = currency
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case symbol = "symbol"
                case currency = "currency"
                case items = "items"
                case total = "total"
            }

            public struct ItemsItem: Codable, Equatable, Sendable {
                public let time: Decimal?
                public let close: Decimal?
                public let high: Decimal?
                public let low: Decimal?
                public let volume: Decimal?

                public init(time: Decimal? = nil, close: Decimal? = nil, high: Decimal? = nil, low: Decimal? = nil, volume: Decimal? = nil) {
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
        }
    }

    /// POST /api/cross-workspace/rebalance: Cash-aware rebalancing plan (ADR-098)
    public struct ComputeRebalance: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "computeRebalance"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/cross-workspace/rebalance"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/cross-workspace/rebalance" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let currency: CurrencyCode?
            public let model: Model?
            public let targetWeights: [String: Decimal]?
            /// Optional cash cap. A non-numeric value is ignored.
            public let availableCash: Decimal?

            public init(currency: CurrencyCode? = nil, model: Model? = nil, targetWeights: [String: Decimal]? = nil, availableCash: Decimal? = nil) {
                self.currency = currency
                self.model = model
                self.targetWeights = targetWeights
                self.availableCash = availableCash
            }

            enum CodingKeys: String, CodingKey {
                case currency = "currency"
                case model = "model"
                case targetWeights = "targetWeights"
                case availableCash = "availableCash"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Model: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case sixtyForty
                case allWeather
                case threeFund
                case awesome
                case unknown(String)

                public static var allKnownCases: [Model] {
                    [.sixtyForty, .allWeather, .threeFund, .awesome]
                }

                public static var allCases: [Model] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "sixty_forty": self = .sixtyForty
                    case "all_weather": self = .allWeather
                    case "three_fund": self = .threeFund
                    case "awesome": self = .awesome
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .sixtyForty: return "sixty_forty"
                    case .allWeather: return "all_weather"
                    case .threeFund: return "three_fund"
                    case .awesome: return "awesome"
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

    /// POST /api/cross-workspace/commitment-aware-cash: Estimate a 90-day candidate cash cap after
    /// planned commitments
    public struct ComputeCommitmentAwareCash: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "computeCommitmentAwareCash"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/cross-workspace/commitment-aware-cash"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/cross-workspace/commitment-aware-cash" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let currency: CurrencyCode
            public let today: CalendarDay
            public let horizonEnd: CalendarDay
            public let horizonDays: Int
            public let currentCash: Decimal
            public let reserveFloor: Decimal
            public let minimumProjectedBalance: Decimal
            public let minimumDate: CalendarDay
            public let candidateCashCap: Decimal
            public let occurrenceCount: Int
            public let assumptions: Assumptions

            public init(currency: CurrencyCode, today: CalendarDay, horizonEnd: CalendarDay, horizonDays: Int, currentCash: Decimal, reserveFloor: Decimal, minimumProjectedBalance: Decimal, minimumDate: CalendarDay, candidateCashCap: Decimal, occurrenceCount: Int, assumptions: Assumptions) {
                self.currency = currency
                self.today = today
                self.horizonEnd = horizonEnd
                self.horizonDays = horizonDays
                self.currentCash = currentCash
                self.reserveFloor = reserveFloor
                self.minimumProjectedBalance = minimumProjectedBalance
                self.minimumDate = minimumDate
                self.candidateCashCap = candidateCashCap
                self.occurrenceCount = occurrenceCount
                self.assumptions = assumptions
            }

            enum CodingKeys: String, CodingKey {
                case currency = "currency"
                case today = "today"
                case horizonEnd = "horizonEnd"
                case horizonDays = "horizonDays"
                case currentCash = "currentCash"
                case reserveFloor = "reserveFloor"
                case minimumProjectedBalance = "minimumProjectedBalance"
                case minimumDate = "minimumDate"
                case candidateCashCap = "candidateCashCap"
                case occurrenceCount = "occurrenceCount"
                case assumptions = "assumptions"
            }

            public struct Assumptions: Codable, Equatable, Sendable {
                public let plannedOnly: Bool
                public let excludesStatisticalForecast: Bool
                public let excludesFutureIncome: Bool
                public let excludesUnplannedExpenses: Bool
                public let currencyConversionAtRecentRates: Bool

                public init(plannedOnly: Bool, excludesStatisticalForecast: Bool, excludesFutureIncome: Bool, excludesUnplannedExpenses: Bool, currencyConversionAtRecentRates: Bool) {
                    self.plannedOnly = plannedOnly
                    self.excludesStatisticalForecast = excludesStatisticalForecast
                    self.excludesFutureIncome = excludesFutureIncome
                    self.excludesUnplannedExpenses = excludesUnplannedExpenses
                    self.currencyConversionAtRecentRates = currencyConversionAtRecentRates
                }

                enum CodingKeys: String, CodingKey {
                    case plannedOnly = "plannedOnly"
                    case excludesStatisticalForecast = "excludesStatisticalForecast"
                    case excludesFutureIncome = "excludesFutureIncome"
                    case excludesUnplannedExpenses = "excludesUnplannedExpenses"
                    case currencyConversionAtRecentRates = "currencyConversionAtRecentRates"
                }
            }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let currency: CurrencyCode?
            public let reserveFloor: Decimal?

            public init(currency: CurrencyCode? = nil, reserveFloor: Decimal? = nil) {
                self.currency = currency
                self.reserveFloor = reserveFloor
            }

            enum CodingKeys: String, CodingKey {
                case currency = "currency"
                case reserveFloor = "reserveFloor"
            }
        }
    }

    /// GET /api/investments/transactions: List portfolio transactions across all investments
    public struct GetBulkPortfolioTransactions: APIOperation {
        public typealias Response = OpenAPI.PortfolioTransactionList
        public static let operationId = "getBulkPortfolioTransactions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/investments/transactions"

        /// Comma-separated investment ids (`1,2,3`), the shape the frontend's `ids.join(',')` builder
        /// emits. Every element must be a positive int32; one malformed element rejects the whole
        /// request. Repeated occurrences are also accepted by the route; generated clients use the
        /// comma-joined string.
        public var investmentIds: String
        /// Optional exact ordinary transaction type filter.
        public var type: String?
        /// Maximum newest rows per investment. Defaults invalid/non-positive values to 1000 and clamps
        /// values over 5000; native editing uses 1000, matching the web bulk loader.
        public var perInvestmentLimit: Int?
        /// Optional global cap after per-investment ranking. Omit or leave empty for no global cap.
        /// Invalid/non-positive explicit values default to 1; positive values clamp at 200000.
        public var limit: Int?
        /// Global offset after ranking and descending date/id order. Invalid/negative values fall back
        /// to zero.
        public var offset: Int?

        public init(investmentIds: String, type: String? = nil, perInvestmentLimit: Int? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.investmentIds = investmentIds
            self.type = type
            self.perInvestmentLimit = perInvestmentLimit
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/investments/transactions" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "investment_ids", value: APIQuery.value(investmentIds)))
            if let type { items.append(URLQueryItem(name: "type", value: APIQuery.value(type))) }
            if let perInvestmentLimit { items.append(URLQueryItem(name: "per_investment_limit", value: APIQuery.value(perInvestmentLimit))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// GET /api/portfolio/import/parsers: List saved portfolio parser configs (kind=portfolio)
    public struct GetPortfolioParsers: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getPortfolioParsers"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/portfolio/import/parsers"

        public init() {}

        public var path: String { "/api/portfolio/import/parsers" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [OpenAPI.PortfolioParserConfig]
            public let total: Int

            public init(items: [OpenAPI.PortfolioParserConfig], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }
        }
    }

    /// POST /api/portfolio/import/parsers: Create a saved portfolio parser config; 409 on duplicate
    /// name
    public struct CreatePortfolioParser: APIOperation {
        public typealias Response = OpenAPI.PortfolioParserConfig
        public static let operationId = "createPortfolioParser"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/portfolio/import/parsers"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/portfolio/import/parsers" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String
            public let config: Config

            public init(name: String, config: Config) {
                self.name = name
                self.config = config
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case config = "config"
            }

            public struct Config: Codable, Equatable, Sendable {
                public let numberFormat: OpenAPI.CsvNumberFormat?

                public init(numberFormat: OpenAPI.CsvNumberFormat? = nil) {
                    self.numberFormat = numberFormat
                }

                enum CodingKeys: String, CodingKey {
                    case numberFormat = "number_format"
                }
            }
        }
    }

    /// PATCH /api/portfolio/import/parsers/{id}: Update a saved portfolio parser config
    public struct UpdatePortfolioParser: APIOperation {
        public typealias Response = OpenAPI.PortfolioParserConfig
        public static let operationId = "updatePortfolioParser"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/portfolio/import/parsers/{id}"

        public var id: PortfolioParserConfigID
        public var body: Body

        public init(id: PortfolioParserConfigID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/portfolio/import/parsers/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String?
            public let config: Config?

            public init(name: String? = nil, config: Config? = nil) {
                self.name = name
                self.config = config
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case config = "config"
            }

            public struct Config: Codable, Equatable, Sendable {
                public let numberFormat: OpenAPI.CsvNumberFormat?

                public init(numberFormat: OpenAPI.CsvNumberFormat? = nil) {
                    self.numberFormat = numberFormat
                }

                enum CodingKeys: String, CodingKey {
                    case numberFormat = "number_format"
                }
            }
        }
    }

    /// DELETE /api/portfolio/import/parsers/{id}: Delete a saved portfolio parser config
    public struct DeletePortfolioParser: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deletePortfolioParser"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/portfolio/import/parsers/{id}"

        public var id: PortfolioParserConfigID

        public init(id: PortfolioParserConfigID) {
            self.id = id
        }

        public var path: String { "/api/portfolio/import/parsers/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/portfolio/import/batches: List portfolio import batches
    public struct GetPortfolioImportBatches: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getPortfolioImportBatches"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/portfolio/import/batches"

        public var limit: Int?
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/portfolio/import/batches" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let total: Int
            public let limit: Int
            public let offset: Int
            public let items: [OpenAPI.PortfolioImportBatch]

            public init(total: Int, limit: Int, offset: Int, items: [OpenAPI.PortfolioImportBatch]) {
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
    }

    /// GET /api/portfolio/import/batches/{id}: Get portfolio import batch
    public struct GetPortfolioImportBatch: APIOperation {
        public typealias Response = OpenAPI.PortfolioImportBatch
        public static let operationId = "getPortfolioImportBatch"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/portfolio/import/batches/{id}"

        public var id: PortfolioImportBatchID

        public init(id: PortfolioImportBatchID) {
            self.id = id
        }

        public var path: String { "/api/portfolio/import/batches/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// DELETE /api/portfolio/import/batches/{id}: Rollback portfolio import batch (deletes committed
    /// portfolio_transactions, marks batch aborted)
    public struct DeletePortfolioImportBatch: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "deletePortfolioImportBatch"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/portfolio/import/batches/{id}"

        public var id: PortfolioImportBatchID

        public init(id: PortfolioImportBatchID) {
            self.id = id
        }

        public var path: String { "/api/portfolio/import/batches/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/portfolio/import/batches/{id}/preview: Preview portfolio import batch rows grouped by
    /// investment
    public struct PreviewPortfolioImportBatch: APIOperation {
        public typealias Response = OpenAPI.PortfolioImportPreviewEnvelope
        public static let operationId = "previewPortfolioImportBatch"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/portfolio/import/batches/{id}/preview"

        public var id: PortfolioImportBatchID

        public init(id: PortfolioImportBatchID) {
            self.id = id
        }

        public var path: String { "/api/portfolio/import/batches/\(APIPath.segment(APIQuery.value(id)))/preview" }
    }

    /// POST /api/portfolio/import/batches/{id}/rows/{rowId}/investment-override: Resolve an unmatched
    /// non-cash portfolio import row to an existing investment or request a new one be created
    public struct PortfolioImportRowInvestmentOverride: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "portfolioImportRowInvestmentOverride"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/portfolio/import/batches/{id}/rows/{rowId}/investment-override"

        public var id: PortfolioImportBatchID
        public var rowId: PortfolioImportRowID
        public var body: Body

        public init(id: PortfolioImportBatchID, rowId: PortfolioImportRowID, body: Body) {
            self.id = id
            self.rowId = rowId
            self.body = body
        }

        public var path: String { "/api/portfolio/import/batches/\(APIPath.segment(APIQuery.value(id)))/rows/\(APIPath.segment(APIQuery.value(rowId)))/investment-override" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Existing investment to link this row to. `null` — or an absent field — clears the override.
            /// A present value must be a positive integer; a malformed one is rejected rather than coerced,
            /// because a coerced id names a different instrument and the committed lot records it.
            public let investmentId: InvestmentID?
            /// When true, a new investment record is created from the row's symbol/name/asset_class and
            /// linked
            public let createNew: Bool?

            public init(investmentId: InvestmentID? = nil, createNew: Bool? = nil) {
                self.investmentId = investmentId
                self.createNew = createNew
            }

            enum CodingKeys: String, CodingKey {
                case investmentId = "investment_id"
                case createNew = "create_new"
            }
        }
    }

    /// POST /api/portfolio/import/batches/{id}/rows/investment-override: Atomically resolve a portfolio
    /// import review group to one investment
    public struct PortfolioImportRowsInvestmentOverride: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "portfolioImportRowsInvestmentOverride"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/portfolio/import/batches/{id}/rows/investment-override"

        public var id: PortfolioImportBatchID
        public var body: JSONValue

        public init(id: PortfolioImportBatchID, body: JSONValue) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/portfolio/import/batches/\(APIPath.segment(APIQuery.value(id)))/rows/investment-override" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// POST /api/portfolio/import/reconciliation/preview: Preview reconciliation across a complete
    /// portfolio statement scope
    public struct PreviewPortfolioImportReconciliation: APIOperation {
        public typealias Response = OpenAPI.PortfolioImportReconciliationPlan
        public static let operationId = "previewPortfolioImportReconciliation"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/portfolio/import/reconciliation/preview"

        public var body: OpenAPI.PortfolioImportReconciliationRequest

        public init(body: OpenAPI.PortfolioImportReconciliationRequest) {
            self.body = body
        }

        public var path: String { "/api/portfolio/import/reconciliation/preview" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// POST /api/portfolio/import/reconciliation/commit: Atomically commit a reviewed portfolio
    /// statement scope
    public struct CommitReviewedPortfolioImports: APIOperation {
        public typealias Response = OpenAPI.PortfolioImportReconciliationCommitResult
        public static let operationId = "commitReviewedPortfolioImports"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/portfolio/import/reconciliation/commit"

        public var body: OpenAPI.PortfolioImportReconciliationRequest

        public init(body: OpenAPI.PortfolioImportReconciliationRequest) {
            self.body = body
        }

        public var path: String { "/api/portfolio/import/reconciliation/commit" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// POST /api/portfolio/import/batches/{id}/commit: Commit a reviewed portfolio import batch
    public struct CommitPortfolioImportBatch: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "commitPortfolioImportBatch"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/portfolio/import/batches/{id}/commit"

        public var id: PortfolioImportBatchID
        public var body: Body?

        public init(id: PortfolioImportBatchID, body: Body? = nil) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/portfolio/import/batches/\(APIPath.segment(APIQuery.value(id)))/commit" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Brokerage sleeve account (ADR-095) stamped on the batch, so every lot it commits inherits
            /// it. `null` — or an absent field — preserves the existing batch account. A present value must
            /// be a positive integer naming an existing account; a malformed one is rejected rather than
            /// coerced, since a coerced id names a different account and passes the existence check. On
            /// recommit, a present account also resets cash rows that failed solely because the batch
            /// account was missing.
            public let accountId: AccountID?

            public init(accountId: AccountID? = nil) {
                self.accountId = accountId
            }

            enum CodingKeys: String, CodingKey {
                case accountId = "account_id"
            }
        }
    }

    /// GET /api/belgian-tax/portfolio-dashboard: Read authoritative Portfolio Tax costs, estimates, and
    /// editable setting baselines
    public struct GetBelgianPortfolioTaxDashboard: APIOperation {
        public typealias Response = OpenAPI.BelgianPortfolioTaxDashboard
        public static let operationId = "getBelgianPortfolioTaxDashboard"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/belgian-tax/portfolio-dashboard"

        /// Omit to use the live household year. Historical years use their snapshot or a year-pinned
        /// live estimate.
        public var year: Int?
        /// Response display currency, normalized uppercase. Ordinary recorded costs use the latest
        /// stored rates; an amount without one is left out and flagged in unconvertedCurrencies and
        /// incompleteFigures.
        public var currency: CurrencyCode?

        public init(year: Int? = nil, currency: CurrencyCode? = nil) {
            self.year = year
            self.currency = currency
        }

        public var path: String { "/api/belgian-tax/portfolio-dashboard" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let year { items.append(URLQueryItem(name: "year", value: APIQuery.value(year))) }
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/analysis/catalog: List approved analysis datasets, fields, measures, and joins
    public struct GetAnalysisCatalog: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getAnalysisCatalog"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/catalog"

        public init() {}

        public var path: String { "/api/analysis/catalog" }
    }

    /// POST /api/analysis/execute: Execute a bounded visual or custom-SQL analysis
    public struct ExecuteAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "executeAnalysis"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/execute"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/analysis/execute" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        /// `mode: visual` requires `plan`. An omitted `mode` or `mode: sql` requires `sql`. Any other
        /// `mode` returns 400.
        /// Tells its branches apart by which of `plan`, `sql` is present.
        public enum Body: Codable, Equatable, Sendable {
            case plan(PlanVariant)
            case sql(SqlVariant)

            private enum ProbeKey: String, CodingKey {
                case plan = "plan"
                case sql = "sql"
            }

            public init(from decoder: any Decoder) throws {
                let probe = try decoder.container(keyedBy: ProbeKey.self)
                if probe.contains(.plan) {
                    self = .plan(try PlanVariant(from: decoder))
                    return
                }
                if probe.contains(.sql) {
                    self = .sql(try SqlVariant(from: decoder))
                    return
                }
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "No variant of Body matches (needs plan or sql)."))
            }

            public func encode(to encoder: any Encoder) throws {
                switch self {
                case .plan(let value): try value.encode(to: encoder)
                case .sql(let value): try value.encode(to: encoder)
                }
            }

            public struct PlanVariant: Codable, Equatable, Sendable {
                public let mode: Mode
                public let plan: OpenAPI.AnalysisVisualPlan
                public let requestId: String?
                public let limit: Decimal?
                public let offset: Decimal?
                public let workbench: OpenAPI.AnalysisWorkbenchInput?
                public let scenarioModel: ScenarioModel?
                public let formulaModel: FormulaModel?

                public init(mode: Mode, plan: OpenAPI.AnalysisVisualPlan, requestId: String? = nil, limit: Decimal? = nil, offset: Decimal? = nil, workbench: OpenAPI.AnalysisWorkbenchInput? = nil, scenarioModel: ScenarioModel? = nil, formulaModel: FormulaModel? = nil) {
                    self.mode = mode
                    self.plan = plan
                    self.requestId = requestId
                    self.limit = limit
                    self.offset = offset
                    self.workbench = workbench
                    self.scenarioModel = scenarioModel
                    self.formulaModel = formulaModel
                }

                enum CodingKeys: String, CodingKey {
                    case mode = "mode"
                    case plan = "plan"
                    case requestId = "requestId"
                    case limit = "limit"
                    case offset = "offset"
                    case workbench = "workbench"
                    case scenarioModel = "scenarioModel"
                    case formulaModel = "formulaModel"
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

                public struct ScenarioModel: Codable, Equatable, Sendable {
                    public let attachments: [JSONValue]?
                    public let joins: [JSONValue]?

                    public init(attachments: [JSONValue]? = nil, joins: [JSONValue]? = nil) {
                        self.attachments = attachments
                        self.joins = joins
                    }

                    enum CodingKeys: String, CodingKey {
                        case attachments = "attachments"
                        case joins = "joins"
                    }
                }

                public struct FormulaModel: Codable, Equatable, Sendable {
                    public let formulas: [JSONValue]?
                    public let assumptions: [JSONValue]?
                    public let assumptionValues: JSONValue?

                    public init(formulas: [JSONValue]? = nil, assumptions: [JSONValue]? = nil, assumptionValues: JSONValue? = nil) {
                        self.formulas = formulas
                        self.assumptions = assumptions
                        self.assumptionValues = assumptionValues
                    }

                    enum CodingKeys: String, CodingKey {
                        case formulas = "formulas"
                        case assumptions = "assumptions"
                        case assumptionValues = "assumptionValues"
                    }
                }
            }

            public struct SqlVariant: Codable, Equatable, Sendable {
                public let mode: Mode?
                public let sql: String
                public let values: [ValuesItem?]?
                public let datasetIds: [String]?
                public let columns: [ColumnsItem]?
                public let requestId: String?
                public let limit: Decimal?
                public let offset: Decimal?
                public let workbench: OpenAPI.AnalysisWorkbenchInput?
                public let scenarioModel: ScenarioModel?
                public let formulaModel: FormulaModel?

                public init(mode: Mode? = nil, sql: String, values: [ValuesItem?]? = nil, datasetIds: [String]? = nil, columns: [ColumnsItem]? = nil, requestId: String? = nil, limit: Decimal? = nil, offset: Decimal? = nil, workbench: OpenAPI.AnalysisWorkbenchInput? = nil, scenarioModel: ScenarioModel? = nil, formulaModel: FormulaModel? = nil) {
                    self.mode = mode
                    self.sql = sql
                    self.values = values
                    self.datasetIds = datasetIds
                    self.columns = columns
                    self.requestId = requestId
                    self.limit = limit
                    self.offset = offset
                    self.workbench = workbench
                    self.scenarioModel = scenarioModel
                    self.formulaModel = formulaModel
                }

                enum CodingKeys: String, CodingKey {
                    case mode = "mode"
                    case sql = "sql"
                    case values = "values"
                    case datasetIds = "datasetIds"
                    case columns = "columns"
                    case requestId = "requestId"
                    case limit = "limit"
                    case offset = "offset"
                    case workbench = "workbench"
                    case scenarioModel = "scenarioModel"
                    case formulaModel = "formulaModel"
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

                /// One of string, number, boolean; decoded by its JSON type.
                public enum ValuesItem: Codable, Equatable, Sendable {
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
                            ValuesItem.self,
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

                public struct ColumnsItem: Codable, Equatable, Sendable {
                    public let id: AnalysisColumnID
                    public let label: String?
                    public let type: String

                    public init(id: AnalysisColumnID, label: String? = nil, type: String) {
                        self.id = id
                        self.label = label
                        self.type = type
                    }

                    enum CodingKeys: String, CodingKey {
                        case id = "id"
                        case label = "label"
                        case type = "type"
                    }
                }

                public struct ScenarioModel: Codable, Equatable, Sendable {
                    public let attachments: [JSONValue]?
                    public let joins: [JSONValue]?

                    public init(attachments: [JSONValue]? = nil, joins: [JSONValue]? = nil) {
                        self.attachments = attachments
                        self.joins = joins
                    }

                    enum CodingKeys: String, CodingKey {
                        case attachments = "attachments"
                        case joins = "joins"
                    }
                }

                public struct FormulaModel: Codable, Equatable, Sendable {
                    public let formulas: [JSONValue]?
                    public let assumptions: [JSONValue]?
                    public let assumptionValues: JSONValue?

                    public init(formulas: [JSONValue]? = nil, assumptions: [JSONValue]? = nil, assumptionValues: JSONValue? = nil) {
                        self.formulas = formulas
                        self.assumptions = assumptions
                        self.assumptionValues = assumptionValues
                    }

                    enum CodingKeys: String, CodingKey {
                        case formulas = "formulas"
                        case assumptions = "assumptions"
                        case assumptionValues = "assumptionValues"
                    }
                }
            }
        }
    }

    /// POST /api/analysis/cancel/{requestId}: Cancel a running analysis query
    public struct CancelAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "cancelAnalysis"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/cancel/{requestId}"

        public var requestId: String

        public init(requestId: String) {
            self.requestId = requestId
        }

        public var path: String { "/api/analysis/cancel/\(APIPath.segment(APIQuery.value(requestId)))" }
    }

    /// POST /api/analysis/drill: Resolve a grouped visual result row to contributing records
    public struct DrillAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "drillAnalysis"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/drill"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/analysis/drill" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let plan: OpenAPI.AnalysisVisualPlan
            /// The grouped result row to resolve
            public let row: JSONValue?
            public let requestId: String?

            public init(plan: OpenAPI.AnalysisVisualPlan, row: JSONValue? = nil, requestId: String? = nil) {
                self.plan = plan
                self.row = row
                self.requestId = requestId
            }

            enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case row = "row"
                case requestId = "requestId"
            }
        }
    }

    /// POST /api/analysis/pivot: Aggregate complete-source pivot hierarchy with unit partitions
    public struct ExecuteAnalysisPivot: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "executeAnalysisPivot"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/pivot"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/analysis/pivot" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let plan: OpenAPI.AnalysisVisualPlan
            public let config: Config
            public let requestId: String

            public init(plan: OpenAPI.AnalysisVisualPlan, config: Config, requestId: String) {
                self.plan = plan
                self.config = config
                self.requestId = requestId
            }

            enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case config = "config"
                case requestId = "requestId"
            }

            public struct Config: Codable, Equatable, Sendable {
                public let rows: [String]
                public let columns: [String]
                public let values: [String]
                public let filters: [OpenAPI.AnalysisVisualFilter]?

                public init(rows: [String], columns: [String], values: [String], filters: [OpenAPI.AnalysisVisualFilter]? = nil) {
                    self.rows = rows
                    self.columns = columns
                    self.values = values
                    self.filters = filters
                }

                enum CodingKeys: String, CodingKey {
                    case rows = "rows"
                    case columns = "columns"
                    case values = "values"
                    case filters = "filters"
                }
            }
        }
    }

    /// POST /api/analysis/extensions/evaluate: Evaluate repeatable preparation, calendar comparisons
    /// and isolated scenarios
    public struct EvaluateAnalysisExtension: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "evaluateAnalysisExtension"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/extensions/evaluate"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/analysis/extensions/evaluate" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let operation: Operation
            public let rows: [JSONValue]
            public let columns: [OpenAPI.AnalysisColumnRef]?
            public let complete: Bool?
            public let inputComplete: Bool?
            public let window: JSONValue?
            public let coverage: JSONValue?
            public let workbench: OpenAPI.AnalysisWorkbenchInput?
            public let formulas: [JSONValue]?
            public let assumptions: JSONValue?
            public let assumptionUnits: JSONValue?
            public let dateColumn: String?
            public let valueColumns: [String]?
            public let outcomeId: AnalysisColumnID?
            public let variableId: AnalysisColumnID?
            public let target: Target?
            public let lower: Lower?
            public let upper: Upper?

            public init(operation: Operation, rows: [JSONValue], columns: [OpenAPI.AnalysisColumnRef]? = nil, complete: Bool? = nil, inputComplete: Bool? = nil, window: JSONValue? = nil, coverage: JSONValue? = nil, workbench: OpenAPI.AnalysisWorkbenchInput? = nil, formulas: [JSONValue]? = nil, assumptions: JSONValue? = nil, assumptionUnits: JSONValue? = nil, dateColumn: String? = nil, valueColumns: [String]? = nil, outcomeId: AnalysisColumnID? = nil, variableId: AnalysisColumnID? = nil, target: Target? = nil, lower: Lower? = nil, upper: Upper? = nil) {
                self.operation = operation
                self.rows = rows
                self.columns = columns
                self.complete = complete
                self.inputComplete = inputComplete
                self.window = window
                self.coverage = coverage
                self.workbench = workbench
                self.formulas = formulas
                self.assumptions = assumptions
                self.assumptionUnits = assumptionUnits
                self.dateColumn = dateColumn
                self.valueColumns = valueColumns
                self.outcomeId = outcomeId
                self.variableId = variableId
                self.target = target
                self.lower = lower
                self.upper = upper
            }

            enum CodingKeys: String, CodingKey {
                case operation = "operation"
                case rows = "rows"
                case columns = "columns"
                case complete = "complete"
                case inputComplete = "inputComplete"
                case window = "window"
                case coverage = "coverage"
                case workbench = "workbench"
                case formulas = "formulas"
                case assumptions = "assumptions"
                case assumptionUnits = "assumptionUnits"
                case dateColumn = "dateColumn"
                case valueColumns = "valueColumns"
                case outcomeId = "outcomeId"
                case variableId = "variableId"
                case target = "target"
                case lower = "lower"
                case upper = "upper"
            }

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum Operation: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case prepare
                case time
                case scenarios
                case sensitivity
                case goal
                case formulas
                case unknown(String)

                public static var allKnownCases: [Operation] {
                    [.prepare, .time, .scenarios, .sensitivity, .goal, .formulas]
                }

                public static var allCases: [Operation] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "prepare": self = .prepare
                    case "time": self = .time
                    case "scenarios": self = .scenarios
                    case "sensitivity": self = .sensitivity
                    case "goal": self = .goal
                    case "formulas": self = .formulas
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .prepare: return "prepare"
                    case .time: return "time"
                    case .scenarios: return "scenarios"
                    case .sensitivity: return "sensitivity"
                    case .goal: return "goal"
                    case .formulas: return "formulas"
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

            /// One of string, number; decoded by its JSON type.
            public enum Target: Codable, Equatable, Sendable {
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
                        Target.self,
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

            /// One of string, number; decoded by its JSON type.
            public enum Lower: Codable, Equatable, Sendable {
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
                        Lower.self,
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

            /// One of string, number; decoded by its JSON type.
            public enum Upper: Codable, Equatable, Sendable {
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
                        Upper.self,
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
    }

    /// GET /api/analysis/saved: List saved analyses, optionally by workspace
    public struct ListSavedAnalyses: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "listSavedAnalyses"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/saved"

        /// An empty value lists every workspace. Any other value outside the enum, or a repeated key,
        /// returns 400.
        public var workspace: String?

        public init(workspace: String? = nil) {
            self.workspace = workspace
        }

        public var path: String { "/api/analysis/saved" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let workspace { items.append(URLQueryItem(name: "workspace", value: APIQuery.value(workspace))) }
            return items
        }
    }

    /// GET /api/analysis/saved/{id}: Get the current definition and last usable result
    public struct GetSavedAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getSavedAnalysis"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/saved/{id}"

        public var id: SavedAnalysisID

        public init(id: SavedAnalysisID) {
            self.id = id
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/analysis/saved: Save the first immutable definition version of an analysis
    public struct CreateSavedAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "createSavedAnalysis"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/saved"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/analysis/saved" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String
            public let workspace: Workspace
            public let querySpec: OpenAPI.AnalysisQuerySpec
            public let parameters: JSONValue?
            public let charts: [JSONValue]?
            public let sourceReferences: [JSONValue]?
            public let refreshMode: RefreshMode?
            public let formulas: [JSONValue]?
            public let assumptions: [JSONValue]?
            public let assumptionValues: JSONValue?

            public init(name: String, workspace: Workspace, querySpec: OpenAPI.AnalysisQuerySpec, parameters: JSONValue? = nil, charts: [JSONValue]? = nil, sourceReferences: [JSONValue]? = nil, refreshMode: RefreshMode? = nil, formulas: [JSONValue]? = nil, assumptions: [JSONValue]? = nil, assumptionValues: JSONValue? = nil) {
                self.name = name
                self.workspace = workspace
                self.querySpec = querySpec
                self.parameters = parameters
                self.charts = charts
                self.sourceReferences = sourceReferences
                self.refreshMode = refreshMode
                self.formulas = formulas
                self.assumptions = assumptions
                self.assumptionValues = assumptionValues
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case workspace = "workspace"
                case querySpec = "querySpec"
                case parameters = "parameters"
                case charts = "charts"
                case sourceReferences = "sourceReferences"
                case refreshMode = "refreshMode"
                case formulas = "formulas"
                case assumptions = "assumptions"
                case assumptionValues = "assumptionValues"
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

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum RefreshMode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case live
                case frozen
                case unknown(String)

                public static var allKnownCases: [RefreshMode] {
                    [.live, .frozen]
                }

                public static var allCases: [RefreshMode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "live": self = .live
                    case "frozen": self = .frozen
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .live: return "live"
                    case .frozen: return "frozen"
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

    /// PUT /api/analysis/saved/{id}: Append a new immutable analysis definition version
    public struct UpdateSavedAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "updateSavedAnalysis"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/analysis/saved/{id}"

        public var id: SavedAnalysisID
        public var body: Body

        public init(id: SavedAnalysisID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String?
            public let workspace: Workspace?
            public let querySpec: OpenAPI.AnalysisQuerySpec
            public let parameters: JSONValue?
            public let charts: [JSONValue]?
            public let sourceReferences: [JSONValue]?
            public let refreshMode: RefreshMode?
            public let formulas: [JSONValue]?
            public let assumptions: [JSONValue]?
            public let assumptionValues: JSONValue?
            public let expectedVersion: ExpectedVersion?

            public init(name: String? = nil, workspace: Workspace? = nil, querySpec: OpenAPI.AnalysisQuerySpec, parameters: JSONValue? = nil, charts: [JSONValue]? = nil, sourceReferences: [JSONValue]? = nil, refreshMode: RefreshMode? = nil, formulas: [JSONValue]? = nil, assumptions: [JSONValue]? = nil, assumptionValues: JSONValue? = nil, expectedVersion: ExpectedVersion? = nil) {
                self.name = name
                self.workspace = workspace
                self.querySpec = querySpec
                self.parameters = parameters
                self.charts = charts
                self.sourceReferences = sourceReferences
                self.refreshMode = refreshMode
                self.formulas = formulas
                self.assumptions = assumptions
                self.assumptionValues = assumptionValues
                self.expectedVersion = expectedVersion
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case workspace = "workspace"
                case querySpec = "querySpec"
                case parameters = "parameters"
                case charts = "charts"
                case sourceReferences = "sourceReferences"
                case refreshMode = "refreshMode"
                case formulas = "formulas"
                case assumptions = "assumptions"
                case assumptionValues = "assumptionValues"
                case expectedVersion = "expectedVersion"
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

            /// A value this client does not know decodes to `.unknown` and encodes back unchanged.
            public enum RefreshMode: Codable, Hashable, Sendable, CaseIterable, RawRepresentable {
                case live
                case frozen
                case unknown(String)

                public static var allKnownCases: [RefreshMode] {
                    [.live, .frozen]
                }

                public static var allCases: [RefreshMode] { allKnownCases }

                public init(rawValue: String) {
                    switch rawValue {
                    case "live": self = .live
                    case "frozen": self = .frozen
                    default: self = .unknown(rawValue)
                    }
                }

                public var rawValue: String {
                    switch self {
                    case .live: return "live"
                    case .frozen: return "frozen"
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

            /// One of integer, string; decoded by its JSON type.
            public enum ExpectedVersion: Codable, Equatable, Sendable {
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
                        ExpectedVersion.self,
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
        }
    }

    /// DELETE /api/analysis/saved/{id}: Delete a saved analysis and its private versions and runs
    public struct DeleteSavedAnalysis: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteSavedAnalysis"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/analysis/saved/{id}"

        public var id: SavedAnalysisID

        public init(id: SavedAnalysisID) {
            self.id = id
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/analysis/saved/{id}/run: Refresh a saved analysis and record success or failure
    public struct RunSavedAnalysis: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "runSavedAnalysis"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/saved/{id}/run"

        public var id: SavedAnalysisID

        public init(id: SavedAnalysisID) {
            self.id = id
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))/run" }
    }

    /// GET /api/analysis/saved/{id}/versions: List immutable definition and scenario versions
    public struct ListSavedAnalysisVersions: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "listSavedAnalysisVersions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/saved/{id}/versions"

        public var id: SavedAnalysisID

        public init(id: SavedAnalysisID) {
            self.id = id
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))/versions" }
    }

    /// POST /api/analysis/saved/{id}/restore: Restore an earlier definition and scenario as a new
    /// version
    public struct RestoreSavedAnalysisVersion: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "restoreSavedAnalysisVersion"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/saved/{id}/restore"

        public var id: SavedAnalysisID
        public var body: Body

        public init(id: SavedAnalysisID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))/restore" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let version: Int
            public let expectedVersion: Int

            public init(version: Int, expectedVersion: Int) {
                self.version = version
                self.expectedVersion = expectedVersion
            }

            enum CodingKeys: String, CodingKey {
                case version = "version"
                case expectedVersion = "expectedVersion"
            }
        }
    }

    /// POST /api/analysis/saved/{id}/ai-proposal: Ask the configured local model for a typed
    /// inspectable edit proposal
    public struct GenerateAnalysisProposal: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "generateAnalysisProposal"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/saved/{id}/ai-proposal"

        public var id: SavedAnalysisID
        public var body: Body

        public init(id: SavedAnalysisID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/analysis/saved/\(APIPath.segment(APIQuery.value(id)))/ai-proposal" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            /// Trimmed before the length check.
            public let instruction: String
            public let model: String?

            public init(instruction: String, model: String? = nil) {
                self.instruction = instruction
                self.model = model
            }

            enum CodingKeys: String, CodingKey {
                case instruction = "instruction"
                case model = "model"
            }
        }
    }

    /// POST /api/analysis/ai-proposals/preview: Validate and preview a typed AI edit without changing
    /// the analysis
    public struct PreviewAnalysisProposal: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "previewAnalysisProposal"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/ai-proposals/preview"

        public var body: OpenAPI.AiAnalysisEditProposal

        public init(body: OpenAPI.AiAnalysisEditProposal) {
            self.body = body
        }

        public var path: String { "/api/analysis/ai-proposals/preview" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// POST /api/analysis/ai-proposals/apply: Apply a previously inspected typed edit as a new version
    public struct ApplyAnalysisProposal: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "applyAnalysisProposal"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/ai-proposals/apply"

        public var body: OpenAPI.AiAnalysisEditProposal

        public init(body: OpenAPI.AiAnalysisEditProposal) {
            self.body = body
        }

        public var path: String { "/api/analysis/ai-proposals/apply" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// GET /api/analysis/monitors: List bounded monitor rules with their latest observation
    public struct ListAnalysisMonitors: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorListEnvelope
        public static let operationId = "listAnalysisMonitors"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/monitors"

        public var limit: Int?
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/analysis/monitors" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/analysis/monitors: Create a local threshold or dossier evidence monitor
    public struct CreateAnalysisMonitor: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorEnvelope
        public static let operationId = "createAnalysisMonitor"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/monitors"

        public var body: OpenAPI.AnalysisMonitorCreate

        public init(body: OpenAPI.AnalysisMonitorCreate) {
            self.body = body
        }

        public var path: String { "/api/analysis/monitors" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// PATCH /api/analysis/monitors/{id}: Edit a monitor rule without changing its target
    public struct PatchAnalysisMonitor: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorEnvelope
        public static let operationId = "patchAnalysisMonitor"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/analysis/monitors/{id}"

        public var id: AnalysisMonitorID
        public var body: OpenAPI.AnalysisMonitorUpdate

        public init(id: AnalysisMonitorID, body: OpenAPI.AnalysisMonitorUpdate) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/analysis/monitors/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// DELETE /api/analysis/monitors/{id}: Delete one monitor, its observations, and inbox
    /// notifications
    public struct DeleteAnalysisMonitor: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteAnalysisMonitor"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/analysis/monitors/{id}"

        public var id: AnalysisMonitorID

        public init(id: AnalysisMonitorID) {
            self.id = id
        }

        public var path: String { "/api/analysis/monitors/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/analysis/monitors/{id}/check: Run one local monitor check and persist its observation
    public struct CheckAnalysisMonitor: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorObservationEnvelope
        public static let operationId = "checkAnalysisMonitor"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/monitors/{id}/check"

        public var id: AnalysisMonitorID

        public init(id: AnalysisMonitorID) {
            self.id = id
        }

        public var path: String { "/api/analysis/monitors/\(APIPath.segment(APIQuery.value(id)))/check" }
    }

    /// GET /api/analysis/monitors/{id}/observations: List durable monitor observations newest first
    public struct ListAnalysisMonitorObservations: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorObservationListEnvelope
        public static let operationId = "listAnalysisMonitorObservations"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/monitors/{id}/observations"

        public var id: AnalysisMonitorID
        public var limit: Int?
        public var offset: Int?

        public init(id: AnalysisMonitorID, limit: Int? = nil, offset: Int? = nil) {
            self.id = id
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/analysis/monitors/\(APIPath.segment(APIQuery.value(id)))/observations" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// GET /api/analysis/monitors/notifications: List durable in-app monitor notifications and unread
    /// count
    public struct ListAnalysisMonitorNotifications: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorNotificationListEnvelope
        public static let operationId = "listAnalysisMonitorNotifications"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/analysis/monitors/notifications"

        public var limit: Int?
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/analysis/monitors/notifications" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/analysis/monitors/notifications/{id}/read: Mark one monitor notification read
    public struct ReadAnalysisMonitorNotification: APIOperation {
        public typealias Response = OpenAPI.AnalysisMonitorNotificationEnvelope
        public static let operationId = "readAnalysisMonitorNotification"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/analysis/monitors/notifications/{id}/read"

        public var id: AnalysisMonitorNotificationID

        public init(id: AnalysisMonitorNotificationID) {
            self.id = id
        }

        public var path: String { "/api/analysis/monitors/notifications/\(APIPath.segment(APIQuery.value(id)))/read" }
    }

    /// GET /api/research-dossiers: List bounded local research dossier summaries in latest-update order
    public struct ListResearchDossiers: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierListEnvelope
        public static let operationId = "listResearchDossiers"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research-dossiers"

        public var limit: Int?
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/research-dossiers" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// GET /api/research/search: Search tickers / securities across research providers
    public struct ResearchSearch: APIOperation {
        public typealias Response = OpenAPI.ResearchSearchEnvelope
        public static let operationId = "researchSearch"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/search"

        /// Search query (ticker or company name)
        public var q: String

        public init(q: String) {
            self.q = q
        }

        public var path: String { "/api/research/search" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "q", value: APIQuery.value(q)))
            return items
        }
    }

    /// GET /api/research/chart: Historical chart points for a symbol
    public struct ResearchChart: APIOperation {
        public typealias Response = OpenAPI.ResearchChartEnvelope
        public static let operationId = "researchChart"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/chart"

        public var symbol: String
        public var assetClass: String?
        /// Time range: 1d, 5d, 1mo, 3mo, 6mo, 1y, 2y, 5y, max
        public var range: String?
        /// Optional preferred provider (pinned to front of the capability chain; still falls through if
        /// unkeyed/failing). ADR-081
        public var provider: String?

        public init(symbol: String, assetClass: String? = nil, range: String? = nil, provider: String? = nil) {
            self.symbol = symbol
            self.assetClass = assetClass
            self.range = range
            self.provider = provider
        }

        public var path: String { "/api/research/chart" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "symbol", value: APIQuery.value(symbol)))
            if let assetClass { items.append(URLQueryItem(name: "asset_class", value: APIQuery.value(assetClass))) }
            if let range { items.append(URLQueryItem(name: "range", value: APIQuery.value(range))) }
            if let provider { items.append(URLQueryItem(name: "provider", value: APIQuery.value(provider))) }
            return items
        }
    }

    /// GET /api/research/scorecard: Fundamentals heuristic scorecard (health score + flags) for a
    /// symbol
    public struct ResearchScorecard: APIOperation {
        public typealias Response = OpenAPI.ResearchScorecardEnvelope
        public static let operationId = "researchScorecard"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/scorecard"

        public var symbol: String
        public var assetClass: String?

        public init(symbol: String, assetClass: String? = nil) {
            self.symbol = symbol
            self.assetClass = assetClass
        }

        public var path: String { "/api/research/scorecard" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "symbol", value: APIQuery.value(symbol)))
            if let assetClass { items.append(URLQueryItem(name: "asset_class", value: APIQuery.value(assetClass))) }
            return items
        }
    }

    /// GET /api/research/analyst: Analyst consensus, price targets, and recent actions for a symbol
    public struct ResearchAnalyst: APIOperation {
        public typealias Response = OpenAPI.ResearchAnalystEnvelope
        public static let operationId = "researchAnalyst"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/analyst"

        public var symbol: String
        public var assetClass: String?

        public init(symbol: String, assetClass: String? = nil) {
            self.symbol = symbol
            self.assetClass = assetClass
        }

        public var path: String { "/api/research/analyst" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "symbol", value: APIQuery.value(symbol)))
            if let assetClass { items.append(URLQueryItem(name: "asset_class", value: APIQuery.value(assetClass))) }
            return items
        }
    }

    /// GET /api/research/news: News articles for a symbol
    public struct ResearchNews: APIOperation {
        public typealias Response = OpenAPI.ResearchNewsEnvelope
        public static let operationId = "researchNews"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/news"

        public var symbol: String

        public init(symbol: String) {
            self.symbol = symbol
        }

        public var path: String { "/api/research/news" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "symbol", value: APIQuery.value(symbol)))
            return items
        }
    }

    /// GET /api/market/search: Search for market symbols
    public struct MarketSearch: APIOperation {
        public typealias Response = OpenAPI.MarketSearchData
        public static let operationId = "marketSearch"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/market/search"

        /// Search text. Missing or empty returns an empty `items` list. A repeated key returns 400.
        public var q: String?

        public init(q: String? = nil) {
            self.q = q
        }

        public var path: String { "/api/market/search" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let q { items.append(URLQueryItem(name: "q", value: APIQuery.value(q))) }
            return items
        }
    }

    /// GET /api/watchlist: List watchlist items
    public struct GetWatchlist: APIOperation {
        public typealias Response = OpenAPI.WatchlistData
        public static let operationId = "getWatchlist"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/watchlist"

        /// Optional exact asset-class filter; repeated keys return 400.
        public var assetClass: String?
        /// Lenient integer parsing; clamped to 1..5000; malformed values use 50.
        public var limit: Int?
        /// Lenient integer parsing; negative values clamp to zero.
        public var offset: Int?

        public init(assetClass: String? = nil, limit: Int? = nil, offset: Int? = nil) {
            self.assetClass = assetClass
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/watchlist" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let assetClass { items.append(URLQueryItem(name: "asset_class", value: APIQuery.value(assetClass))) }
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }
    }

    /// POST /api/watchlist: Add symbol to watchlist
    public struct AddToWatchlist: APIOperation {
        public typealias Response = OpenAPI.WatchlistItem
        public static let operationId = "addToWatchlist"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/watchlist"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/watchlist" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let symbol: String?
            public let name: String
            public let assetClass: AssetClass
            public let targetPrice: Decimal
            /// Three-letter ISO currency code; trimmed and normalized to uppercase. Omit to default to EUR.
            public let currency: CurrencyCode?
            public let notes: String?
            public let priceProviderId: String?
            public let addedPrice: Decimal?

            public init(symbol: String? = nil, name: String, assetClass: AssetClass, targetPrice: Decimal, currency: CurrencyCode? = nil, notes: String? = nil, priceProviderId: String? = nil, addedPrice: Decimal? = nil) {
                self.symbol = symbol
                self.name = name
                self.assetClass = assetClass
                self.targetPrice = targetPrice
                self.currency = currency
                self.notes = notes
                self.priceProviderId = priceProviderId
                self.addedPrice = addedPrice
            }

            enum CodingKeys: String, CodingKey {
                case symbol = "symbol"
                case name = "name"
                case assetClass = "asset_class"
                case targetPrice = "target_price"
                case currency = "currency"
                case notes = "notes"
                case priceProviderId = "price_provider_id"
                case addedPrice = "added_price"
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

    /// PATCH /api/watchlist/{id}: Update watchlist item
    public struct UpdateWatchlistItem: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "updateWatchlistItem"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/watchlist/{id}"

        public var id: WatchlistItemID
        public var body: Body

        public init(id: WatchlistItemID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/watchlist/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let name: String?
            public let symbol: String?
            public let assetClass: AssetClass?
            public let targetPrice: Decimal?
            /// Three-letter ISO currency code; normalized to uppercase and cannot be cleared.
            public let currency: CurrencyCode?
            public let notes: String?
            public let priceProviderId: String?

            public init(name: String? = nil, symbol: String? = nil, assetClass: AssetClass? = nil, targetPrice: Decimal? = nil, currency: CurrencyCode? = nil, notes: String? = nil, priceProviderId: String? = nil) {
                self.name = name
                self.symbol = symbol
                self.assetClass = assetClass
                self.targetPrice = targetPrice
                self.currency = currency
                self.notes = notes
                self.priceProviderId = priceProviderId
            }

            enum CodingKeys: String, CodingKey {
                case name = "name"
                case symbol = "symbol"
                case assetClass = "asset_class"
                case targetPrice = "target_price"
                case currency = "currency"
                case notes = "notes"
                case priceProviderId = "price_provider_id"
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

    /// DELETE /api/watchlist/{id}: Remove from watchlist
    public struct DeleteWatchlistItem: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteWatchlistItem"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/watchlist/{id}"

        public var id: WatchlistItemID

        public init(id: WatchlistItemID) {
            self.id = id
        }

        public var path: String { "/api/watchlist/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/research/mappings: List stored cross-provider symbol mappings for an instrument
    public struct ResearchListMappings: APIOperation {
        public typealias Response = OpenAPI.ResearchMappingsEnvelope
        public static let operationId = "researchListMappings"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/mappings"

        public var instrumentKey: String
        public var keyType: String?

        public init(instrumentKey: String, keyType: String? = nil) {
            self.instrumentKey = instrumentKey
            self.keyType = keyType
        }

        public var path: String { "/api/research/mappings" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "instrument_key", value: APIQuery.value(instrumentKey)))
            if let keyType { items.append(URLQueryItem(name: "key_type", value: APIQuery.value(keyType))) }
            return items
        }
    }

    /// POST /api/research/mappings/resolve: Auto-propose per-provider symbols for an instrument (does
    /// not persist)
    public struct ResearchResolveMappings: APIOperation {
        public typealias Response = OpenAPI.ResearchMappingResolveEnvelope
        public static let operationId = "researchResolveMappings"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/research/mappings/resolve"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/research/mappings/resolve" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let instrumentKey: String
            public let keyType: KeyType?
            public let assetClass: String?
            public let query: String
            /// Optional held-investment id. When set, that holding's already-configured provider
            /// (price_provider + price_provider_id) is pre-seeded as a confirmed proposal (fromHolding) and
            /// its live search is skipped.
            public let investmentId: InvestmentID?

            public init(instrumentKey: String, keyType: KeyType? = nil, assetClass: String? = nil, query: String, investmentId: InvestmentID? = nil) {
                self.instrumentKey = instrumentKey
                self.keyType = keyType
                self.assetClass = assetClass
                self.query = query
                self.investmentId = investmentId
            }

            enum CodingKeys: String, CodingKey {
                case instrumentKey = "instrument_key"
                case keyType = "key_type"
                case assetClass = "asset_class"
                case query = "query"
                case investmentId = "investment_id"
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
    }

    /// POST /api/research/mappings: Persist user-confirmed cross-provider mappings (upsert per
    /// provider)
    public struct ResearchSaveMappings: APIOperation {
        public typealias Response = OpenAPI.ResearchMappingsEnvelope
        public static let operationId = "researchSaveMappings"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/research/mappings"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/research/mappings" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let instrumentKey: String
            public let keyType: KeyType?
            public let mappings: [MappingsItem]

            public init(instrumentKey: String, keyType: KeyType? = nil, mappings: [MappingsItem]) {
                self.instrumentKey = instrumentKey
                self.keyType = keyType
                self.mappings = mappings
            }

            enum CodingKeys: String, CodingKey {
                case instrumentKey = "instrument_key"
                case keyType = "key_type"
                case mappings = "mappings"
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

            public struct MappingsItem: Codable, Equatable, Sendable {
                public let provider: String
                public let providerSymbol: String?
                public let provider_symbol: String?
                public let resolvedName: String?
                public let resolved_name: String?
                public let exchange: String?
                public let currency: CurrencyCode?
                public let status: String?

                public init(provider: String, providerSymbol: String? = nil, provider_symbol: String? = nil, resolvedName: String? = nil, resolved_name: String? = nil, exchange: String? = nil, currency: CurrencyCode? = nil, status: String? = nil) {
                    self.provider = provider
                    self.providerSymbol = providerSymbol
                    self.provider_symbol = provider_symbol
                    self.resolvedName = resolvedName
                    self.resolved_name = resolved_name
                    self.exchange = exchange
                    self.currency = currency
                    self.status = status
                }

                enum CodingKeys: String, CodingKey {
                    case provider = "provider"
                    case providerSymbol = "providerSymbol"
                    case provider_symbol = "provider_symbol"
                    case resolvedName = "resolvedName"
                    case resolved_name = "resolved_name"
                    case exchange = "exchange"
                    case currency = "currency"
                    case status = "status"
                }
            }
        }
    }

    /// DELETE /api/research/mappings/{id}: Delete a stored mapping by id
    public struct ResearchDeleteMapping: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "researchDeleteMapping"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/research/mappings/{id}"

        public var id: InstrumentProviderMappingID

        public init(id: InstrumentProviderMappingID) {
            self.id = id
        }

        public var path: String { "/api/research/mappings/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/research/mappings/audit: Cross-provider self-audit of an instrument's mappings
    /// (currency/price agreement)
    public struct ResearchAuditMappings: APIOperation {
        public typealias Response = OpenAPI.ResearchMappingAuditEnvelope
        public static let operationId = "researchAuditMappings"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/research/mappings/audit"

        public var body: Body

        public init(body: Body) {
            self.body = body
        }

        public var path: String { "/api/research/mappings/audit" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let instrumentKey: String
            public let keyType: KeyType?

            public init(instrumentKey: String, keyType: KeyType? = nil) {
                self.instrumentKey = instrumentKey
                self.keyType = keyType
            }

            enum CodingKeys: String, CodingKey {
                case instrumentKey = "instrument_key"
                case keyType = "key_type"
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
    }

    /// POST /api/research/portfolio-forecast: Monte-Carlo projection of portfolio value (on-demand, not
    /// persisted)
    public struct ResearchPortfolioForecast: APIOperation {
        public typealias Response = OpenAPI.ResearchPortfolioForecastEnvelope
        public static let operationId = "researchPortfolioForecast"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/research/portfolio-forecast"

        public var body: Body?

        public init(body: Body? = nil) {
            self.body = body
        }

        public var path: String { "/api/research/portfolio-forecast" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let horizonMonths: Int?
            public let monthlyContribution: Decimal?
            /// Per-month contributions; omitted trailing months use monthly_contribution
            public let monthlyContributionSchedule: [Decimal]?
            public let paths: Int?
            /// 0 = historical drift, 1 = forward
            public let forwardBlend: Decimal?
            public let method: Method?
            public let targetValue: Decimal?
            /// Must not exceed horizon_months and requires target_value
            public let goalMonth: Int?
            public let currency: CurrencyCode?
            public let seed: String?

            public init(horizonMonths: Int? = nil, monthlyContribution: Decimal? = nil, monthlyContributionSchedule: [Decimal]? = nil, paths: Int? = nil, forwardBlend: Decimal? = nil, method: Method? = nil, targetValue: Decimal? = nil, goalMonth: Int? = nil, currency: CurrencyCode? = nil, seed: String? = nil) {
                self.horizonMonths = horizonMonths
                self.monthlyContribution = monthlyContribution
                self.monthlyContributionSchedule = monthlyContributionSchedule
                self.paths = paths
                self.forwardBlend = forwardBlend
                self.method = method
                self.targetValue = targetValue
                self.goalMonth = goalMonth
                self.currency = currency
                self.seed = seed
            }

            enum CodingKeys: String, CodingKey {
                case horizonMonths = "horizon_months"
                case monthlyContribution = "monthly_contribution"
                case monthlyContributionSchedule = "monthly_contribution_schedule"
                case paths = "paths"
                case forwardBlend = "forward_blend"
                case method = "method"
                case targetValue = "target_value"
                case goalMonth = "goal_month"
                case currency = "currency"
                case seed = "seed"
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
    }

    /// GET /api/research/macro/search: Search macroeconomic series (CPI, rates, unemployment, …) across
    /// macro providers
    public struct ResearchMacroSearch: APIOperation {
        public typealias Response = OpenAPI.ResearchMacroSearchEnvelope
        public static let operationId = "researchMacroSearch"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/macro/search"

        public var q: String

        public init(q: String) {
            self.q = q
        }

        public var path: String { "/api/research/macro/search" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "q", value: APIQuery.value(q)))
            return items
        }
    }

    /// GET /api/research/macro/series: Observations for one provider-pinned macro series (value→close
    /// chart points)
    public struct ResearchMacroSeries: APIOperation {
        public typealias Response = OpenAPI.ResearchMacroSeriesEnvelope
        public static let operationId = "researchMacroSeries"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research/macro/series"

        public var provider: String
        /// Provider-native id (FRED CPIAUCSL; Eurostat `<dataset>?<dims>`; DBnomics
        /// `provider/dataset/series`)
        public var seriesId: String
        public var range: String?

        public init(provider: String, seriesId: String, range: String? = nil) {
            self.provider = provider
            self.seriesId = seriesId
            self.range = range
        }

        public var path: String { "/api/research/macro/series" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            items.append(URLQueryItem(name: "provider", value: APIQuery.value(provider)))
            items.append(URLQueryItem(name: "series_id", value: APIQuery.value(seriesId)))
            if let range { items.append(URLQueryItem(name: "range", value: APIQuery.value(range))) }
            return items
        }
    }

    /// POST /api/research-dossiers: Create a local research dossier and version one
    public struct CreateResearchDossier: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierEnvelope
        public static let operationId = "createResearchDossier"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/research-dossiers"

        public var body: OpenAPI.ResearchDossierContent

        public init(body: OpenAPI.ResearchDossierContent) {
            self.body = body
        }

        public var path: String { "/api/research-dossiers" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// GET /api/research-dossiers/{id}: Read a current research dossier with live and deleted link
    /// details
    public struct GetResearchDossier: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierEnvelope
        public static let operationId = "getResearchDossier"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research-dossiers/{id}"

        public var id: ResearchDossierID

        public init(id: ResearchDossierID) {
            self.id = id
        }

        public var path: String { "/api/research-dossiers/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// PUT /api/research-dossiers/{id}: Append an immutable version if expectedVersion still matches
    public struct UpdateResearchDossier: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierEnvelope
        public static let operationId = "updateResearchDossier"
        public static let method = HTTPMethod.put
        public static let pathTemplate = "/api/research-dossiers/{id}"

        public var id: ResearchDossierID
        public var body: Body

        public init(id: ResearchDossierID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/research-dossiers/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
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
            public let expectedVersion: Int

            public init(title: String, workspace: Workspace, question: String, userThesis: String? = nil, assumptions: [String]? = nil, openQuestions: [String]? = nil, conclusion: String? = nil, reviewDate: CalendarDay? = nil, evidence: [OpenAPI.ResearchDossierEvidence]? = nil, links: OpenAPI.ResearchDossierLinks? = nil, expectedVersion: Int) {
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
                self.expectedVersion = expectedVersion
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
                case expectedVersion = "expectedVersion"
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
    }

    /// DELETE /api/research-dossiers/{id}: Delete a dossier and all its versions
    public struct DeleteResearchDossier: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteResearchDossier"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/research-dossiers/{id}"

        public var id: ResearchDossierID

        public init(id: ResearchDossierID) {
            self.id = id
        }

        public var path: String { "/api/research-dossiers/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/research-dossiers/{id}/versions: List immutable dossier content snapshots, newest first
    public struct ListResearchDossierVersions: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierVersionsEnvelope
        public static let operationId = "listResearchDossierVersions"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research-dossiers/{id}/versions"

        public var id: ResearchDossierID

        public init(id: ResearchDossierID) {
            self.id = id
        }

        public var path: String { "/api/research-dossiers/\(APIPath.segment(APIQuery.value(id)))/versions" }
    }

    /// POST /api/research-dossiers/{id}/restore: Copy a historical snapshot into a new current version
    public struct RestoreResearchDossier: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierEnvelope
        public static let operationId = "restoreResearchDossier"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/research-dossiers/{id}/restore"

        public var id: ResearchDossierID
        public var body: Body

        public init(id: ResearchDossierID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/research-dossiers/\(APIPath.segment(APIQuery.value(id)))/restore" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let version: Int
            public let expectedVersion: Int

            public init(version: Int, expectedVersion: Int) {
                self.version = version
                self.expectedVersion = expectedVersion
            }

            enum CodingKeys: String, CodingKey {
                case version = "version"
                case expectedVersion = "expectedVersion"
            }
        }
    }

    /// GET /api/research-dossiers/export: Export all current dossiers with every version as JSON
    public struct ExportResearchDossiers: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierExportEnvelope
        public static let operationId = "exportResearchDossiers"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research-dossiers/export"

        public init() {}

        public var path: String { "/api/research-dossiers/export" }
    }

    /// GET /api/research-dossiers/{id}/export: Export one current dossier with every version as JSON
    public struct ExportResearchDossier: APIOperation {
        public typealias Response = OpenAPI.ResearchDossierExportEnvelope
        public static let operationId = "exportResearchDossier"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/research-dossiers/{id}/export"

        public var id: ResearchDossierID

        public init(id: ResearchDossierID) {
            self.id = id
        }

        public var path: String { "/api/research-dossiers/\(APIPath.segment(APIQuery.value(id)))/export" }
    }

    /// GET /api/ai-research/documents: List locally indexed user-selected research documents
    public struct ListAiResearchDocuments: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "listAiResearchDocuments"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai-research/documents"

        public init() {}

        public var path: String { "/api/ai-research/documents" }
    }

    /// GET /api/ai/status: Get AI chat service status
    public struct GetAiStatus: APIOperation {
        public typealias Response = OpenAPI.OllamaStatus
        public static let operationId = "getAiStatus"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai/status"

        public init() {}

        public var path: String { "/api/ai/status" }
    }

    /// GET /api/ai/models: List available AI models
    public struct GetAiModels: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getAiModels"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai/models"

        public init() {}

        public var path: String { "/api/ai/models" }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [OpenAPI.OllamaModel]
            public let total: Int

            public init(items: [OpenAPI.OllamaModel], total: Int) {
                self.items = items
                self.total = total
            }

            enum CodingKeys: String, CodingKey {
                case items = "items"
                case total = "total"
            }
        }
    }

    /// GET /api/ai/model/fit: Memory advisor facts for one model
    public struct GetAiModelFit: APIOperation {
        public typealias Response = OpenAPI.AiModelFit
        public static let operationId = "getAiModelFit"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai/model/fit"

        /// Defaults to the configured default model.
        public var model: String?

        public init(model: String? = nil) {
            self.model = model
        }

        public var path: String { "/api/ai/model/fit" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let model { items.append(URLQueryItem(name: "model", value: APIQuery.value(model))) }
            return items
        }
    }

    /// POST /api/ai/model/warm: Load the chat model and keep it resident
    public struct WarmAiModel: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "warmAiModel"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/ai/model/warm"

        public var body: OpenAPI.AiModelResidencyRequest?

        public init(body: OpenAPI.AiModelResidencyRequest? = nil) {
            self.body = body
        }

        public var path: String { "/api/ai/model/warm" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }
    }

    /// POST /api/ai/model/release: Let the chat model unload
    public struct ReleaseAiModel: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "releaseAiModel"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/ai/model/release"

        public var body: OpenAPI.AiModelResidencyRequest?

        public init(body: OpenAPI.AiModelResidencyRequest? = nil) {
            self.body = body
        }

        public var path: String { "/api/ai/model/release" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }
    }

    /// GET /api/ai/conversations: List AI conversations
    public struct GetAiConversations: APIOperation {
        public typealias Response = ResponseData
        public static let operationId = "getAiConversations"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai/conversations"

        /// Page size. Missing or invalid values use 50; values above 200 are capped.
        public var limit: Int?
        /// Zero-based row offset. Missing or invalid values use 0.
        public var offset: Int?

        public init(limit: Int? = nil, offset: Int? = nil) {
            self.limit = limit
            self.offset = offset
        }

        public var path: String { "/api/ai/conversations" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let limit { items.append(URLQueryItem(name: "limit", value: APIQuery.value(limit))) }
            if let offset { items.append(URLQueryItem(name: "offset", value: APIQuery.value(offset))) }
            return items
        }

        public struct ResponseData: Codable, Equatable, Sendable {
            public let items: [OpenAPI.AiConversation]
            public let total: Int
            public let limit: Int
            public let offset: Int

            public init(items: [OpenAPI.AiConversation], total: Int, limit: Int, offset: Int) {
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

    /// POST /api/ai/conversations: Create AI conversation
    public struct CreateAiConversation: APIOperation {
        public typealias Response = OpenAPI.AiConversationDetail
        public static let operationId = "createAiConversation"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/ai/conversations"

        public var body: Body?

        public init(body: Body? = nil) {
            self.body = body
        }

        public var path: String { "/api/ai/conversations" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let title: String?
            /// Optional non-blank Ollama model identifier.
            public let model: String?

            public init(title: String? = nil, model: String? = nil) {
                self.title = title
                self.model = model
            }

            enum CodingKeys: String, CodingKey {
                case title = "title"
                case model = "model"
            }
        }
    }

    /// GET /api/ai/conversations/{id}: Get conversation with message history
    public struct GetAiConversation: APIOperation {
        public typealias Response = OpenAPI.AiConversationDetail
        public static let operationId = "getAiConversation"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai/conversations/{id}"

        public var id: AiConversationID

        public init(id: AiConversationID) {
            self.id = id
        }

        public var path: String { "/api/ai/conversations/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// PATCH /api/ai/conversations/{id}: Update conversation title
    public struct UpdateAiConversation: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "updateAiConversation"
        public static let method = HTTPMethod.patch
        public static let pathTemplate = "/api/ai/conversations/{id}"

        public var id: AiConversationID
        public var body: Body

        public init(id: AiConversationID, body: Body) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/ai/conversations/\(APIPath.segment(APIQuery.value(id)))" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }

        public struct Body: Codable, Equatable, Sendable {
            public let title: String

            public init(title: String) {
                self.title = title
            }

            enum CodingKeys: String, CodingKey {
                case title = "title"
            }
        }
    }

    /// DELETE /api/ai/conversations/{id}: Delete conversation
    public struct DeleteAiConversation: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteAiConversation"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/ai/conversations/{id}"

        public var id: AiConversationID

        public init(id: AiConversationID) {
            self.id = id
        }

        public var path: String { "/api/ai/conversations/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/ai-research/investigations: Start a bounded evidence-backed investigation
    public struct CreateAiInvestigation: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "createAiInvestigation"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/ai-research/investigations"

        public var body: OpenAPI.AiInvestigationRequest

        public init(body: OpenAPI.AiInvestigationRequest) {
            self.body = body
        }

        public var path: String { "/api/ai-research/investigations" }

        public func encodedBody() throws -> Data? {
            try APIBody.encode(body)
        }
    }

    /// GET /api/ai-research/investigations/{id}: Get a job, checkpoints, partial evidence, and answer
    public struct GetAiInvestigation: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "getAiInvestigation"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/ai-research/investigations/{id}"

        public var id: AiInvestigationID

        public init(id: AiInvestigationID) {
            self.id = id
        }

        public var path: String { "/api/ai-research/investigations/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// DELETE /api/ai-research/investigations/{id}: Delete a local investigation and its checkpoints
    public struct DeleteAiInvestigation: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteAiInvestigation"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/ai-research/investigations/{id}"

        public var id: AiInvestigationID

        public init(id: AiInvestigationID) {
            self.id = id
        }

        public var path: String { "/api/ai-research/investigations/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// POST /api/ai-research/investigations/{id}/resume: Resume a recoverable job while reusing
    /// completed steps
    public struct ResumeAiInvestigation: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "resumeAiInvestigation"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/ai-research/investigations/{id}/resume"

        public var id: AiInvestigationID
        public var body: Body?

        public init(id: AiInvestigationID, body: Body? = nil) {
            self.id = id
            self.body = body
        }

        public var path: String { "/api/ai-research/investigations/\(APIPath.segment(APIQuery.value(id)))/resume" }

        public func encodedBody() throws -> Data? {
            try body.map { try APIBody.encode($0) }
        }

        public struct Body: Codable, Equatable, Sendable {
            public let clarification: String?
            public let scope: Scope?

            public init(clarification: String? = nil, scope: Scope? = nil) {
                self.clarification = clarification
                self.scope = scope
            }

            enum CodingKeys: String, CodingKey {
                case clarification = "clarification"
                case scope = "scope"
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
    }

    /// POST /api/ai-research/investigations/{id}/cancel: Request cancellation and abort an active
    /// provider call
    public struct CancelAiInvestigation: APIOperation {
        public typealias Response = JSONValue
        public static let operationId = "cancelAiInvestigation"
        public static let method = HTTPMethod.post
        public static let pathTemplate = "/api/ai-research/investigations/{id}/cancel"

        public var id: AiInvestigationID

        public init(id: AiInvestigationID) {
            self.id = id
        }

        public var path: String { "/api/ai-research/investigations/\(APIPath.segment(APIQuery.value(id)))/cancel" }
    }

    /// DELETE /api/ai-research/documents/{id}: Delete a document and all derived passages and
    /// embeddings
    public struct DeleteAiResearchDocument: APIOperation {
        public typealias Response = APIEmpty
        public static let operationId = "deleteAiResearchDocument"
        public static let method = HTTPMethod.delete
        public static let pathTemplate = "/api/ai-research/documents/{id}"

        public var id: ResearchDocumentID

        public init(id: ResearchDocumentID) {
            self.id = id
        }

        public var path: String { "/api/ai-research/documents/\(APIPath.segment(APIQuery.value(id)))" }
    }

    /// GET /api/info/insights-count: Read the persisted undismissed insight count
    public struct GetInsightsCount: APIOperation {
        public typealias Response = OpenAPI.InsightsCountEnvelope
        public static let operationId = "getInsightsCount"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/insights-count"

        public init() {}

        public var path: String { "/api/info/insights-count" }
    }

    /// GET /api/accounts/totals: Accounts hub totals in one display currency
    public struct GetAccountTotals: APIOperation {
        public typealias Response = OpenAPI.AccountTotals
        public static let operationId = "getAccountTotals"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/accounts/totals"

        public var currency: CurrencyCode?

        public init(currency: CurrencyCode? = nil) {
            self.currency = currency
        }

        public var path: String { "/api/accounts/totals" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/info/net-worth/by-account: Get current net worth by account
    public struct GetNetWorthByAccount: APIOperation {
        public typealias Response = OpenAPI.NetWorthByAccountResponse
        public static let operationId = "getNetWorthByAccount"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/info/net-worth/by-account"

        /// Target currency (3-letter code; `target_currency` is an alias). A malformed code falls back
        /// to EUR. A repeated key returns 400.
        public var currency: CurrencyCode?

        public init(currency: CurrencyCode? = nil) {
            self.currency = currency
        }

        public var path: String { "/api/info/net-worth/by-account" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }

    /// GET /api/planned-transactions/totals: Planned totals in one display currency
    public struct GetPlannedTotals: APIOperation {
        public typealias Response = OpenAPI.PlannedTotals
        public static let operationId = "getPlannedTotals"
        public static let method = HTTPMethod.get
        public static let pathTemplate = "/api/planned-transactions/totals"

        public var currency: CurrencyCode?

        public init(currency: CurrencyCode? = nil) {
            self.currency = currency
        }

        public var path: String { "/api/planned-transactions/totals" }

        public var queryItems: [URLQueryItem] {
            var items: [URLQueryItem] = []
            if let currency { items.append(URLQueryItem(name: "currency", value: APIQuery.value(currency))) }
            return items
        }
    }
}

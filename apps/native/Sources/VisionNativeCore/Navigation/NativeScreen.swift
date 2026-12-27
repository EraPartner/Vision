/// The screens of the app, without their state (`Destination.screen`).
public enum NativeScreen: Equatable, Hashable, Sendable {
    /// `/`, Home (phase 3g).
    case home
    /// `/statistics`, Insights (phase 3g).
    case statistics
    /// `/tax`, Belgian tax (phase 3h).
    case tax
    case portfolio
    case portfolioHoldings(PortfolioHoldingsPage)
    case rebalance
    case netWorth
    case portfolioTax
    case portfolioImport
    case portfolioImportReview(batchId: PortfolioImportBatchID)
    case analysis
    case analysisMonitors
    case researchHome
    case researchMarkets
    case researchMarketLookup
    case researchWatchlist
    case researchCompare
    case researchForecast
    case researchChartBuilder
    case researchDossiers
    case aiChat
    case adminOverview
    case databaseMaintenance
    /// `/admin/db/:table`, with the decoded table name.
    case tableEditor(table: String)
    case providerHealth
    case endpointLiveness
    case exchangeRates
    /// `/planned`, the first screen outside the admin section (phase 3c).
    case plannedPayments
    /// `/import`, Import & export (phase 3d).
    case importExport
    /// `/import/:batchId/review`, Review import (phase 3d part B; `ImportRoutes.reviewIsNative`).
    case importReview(batchId: ImportBatchNumericID)
    /// `/transactions` (phase 3e).
    case transactions
    /// `/owes`, Who owes you.
    case owes
    /// `/accounts`, the accounts hub (phase 3f).
    case accounts
    /// `/accounts/:id`, one account's ledger; `0` for an id that is not a positive whole number.
    case accountDetail(id: AccountID)
    /// `/categories`, the category tree (phase 3f part B).
    case categories
    /// `/recipients`, the payees table (phase 3f part B).
    case recipients

    /// The screens at a fixed path.
    public static let fixedScreens: [NativeScreen] = [
        .home,
        .statistics,
        .tax,
        .portfolio, .portfolioHoldings(.stocks), .portfolioHoldings(.crypto),
        .portfolioHoldings(.metals), .portfolioHoldings(.realEstate),
        .portfolioHoldings(.savings), .rebalance, .netWorth, .portfolioTax, .portfolioImport,
        .analysis, .analysisMonitors,
        .researchHome, .researchMarkets, .researchMarketLookup, .researchWatchlist, .researchCompare,
        .researchForecast, .researchChartBuilder,
        .researchDossiers, .aiChat,
        .adminOverview, .databaseMaintenance, .providerHealth, .endpointLiveness, .exchangeRates, .plannedPayments,
        .importExport, .transactions, .accounts, .categories, .recipients,
    ]

    /// Its canonical link path.
    public var path: String {
        switch self {
        case .home: return InsightsRoutes.home
        case .statistics: return InsightsRoutes.statistics
        case .tax: return "/tax"
        case .portfolio: return "/portfolio"
        case .portfolioHoldings(let page): return page.path
        case .rebalance: return "/portfolio/rebalance"
        case .netWorth: return "/portfolio/net-worth"
        case .portfolioTax: return "/portfolio/tax"
        case .portfolioImport: return "/portfolio/import"
        case .portfolioImportReview(let batchId): return "/portfolio/import/\(batchId.rawValue)/review"
        case .analysis: return "/analysis"
        case .analysisMonitors: return "/analysis/monitors"
        case .researchHome: return "/research"
        case .researchMarkets: return "/research/markets"
        case .researchMarketLookup: return "/research/market"
        case .researchWatchlist: return "/research/watchlist"
        case .researchCompare: return "/research/compare"
        case .researchForecast: return "/research/forecast"
        case .researchChartBuilder: return "/research/charts"
        case .researchDossiers: return "/research/dossiers"
        case .aiChat: return "/ai-chat"
        case .adminOverview: return "/admin"
        case .databaseMaintenance: return TableEditorRoute.maintenancePath
        case .tableEditor(let table): return TableEditorRoute.path(for: table)
        case .providerHealth: return "/admin/providers"
        case .endpointLiveness: return "/admin/endpoints"
        case .exchangeRates: return "/admin/exchange-rates"
        case .plannedPayments: return PlannedPaymentsRoute.path
        case .importExport: return ImportRoutes.path
        case .importReview(let batchId): return ImportRoutes.reviewPath(batchId)
        case .transactions: return TransactionsScreen.path
        case .owes: return TransactionsScreen.owesPath
        case .accounts: return AccountsHub.path
        case .accountDetail(let id): return AccountsHub.detailPath(id)
        case .categories: return CategoriesScreen.path
        case .recipients: return RecipientsScreen.path
        }
    }

    /// `/portfolio` and every screen below it.
    public var isPortfolioSection: Bool {
        switch self {
        case .portfolio, .portfolioHoldings, .rebalance, .netWorth, .portfolioTax, .portfolioImport,
            .portfolioImportReview:
            return true
        case .home, .statistics, .tax, .analysis, .analysisMonitors, .researchHome, .researchMarkets,
            .researchMarketLookup, .researchWatchlist, .researchCompare, .researchForecast, .researchChartBuilder,
            .researchDossiers, .aiChat, .adminOverview, .databaseMaintenance, .tableEditor, .providerHealth,
            .endpointLiveness, .exchangeRates, .plannedPayments, .importExport, .importReview, .transactions, .owes,
            .accounts, .accountDetail, .categories, .recipients:
            return false
        }
    }

    /// Behind `RequireAdmin` in apps/frontend/src/App.tsx.
    public var requiresAdmin: Bool {
        path == Self.adminOverview.path || path.hasPrefix(Self.adminOverview.path + "/")
    }

    public static func screen(forPath path: String) -> NativeScreen? {
        if let screen = fixedScreens.first(where: { $0.path == path }) { return screen }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        // lint:allow string-literal-compare the fixed parts of a review link
        if components.count == 5, components[0].isEmpty, components[1] == "portfolio",
            // lint:allow string-literal-compare the fixed parts of a review link
            components[2] == "import", components[4] == "review", !components[3].isEmpty
        {
            return .portfolioImportReview(batchId: PortfolioImportBatchID(String(components[3])))
        }
        if TransactionsScreen.owesIsNative && path == TransactionsScreen.owesPath { return .owes }
        if let id = AccountsHub.detailId(forPath: path) { return .accountDetail(id: id) }
        if ImportRoutes.reviewIsNative, let batchId = ImportRoutes.reviewBatchId(forPath: path) {
            return .importReview(batchId: batchId)
        }
        return TableEditorRoute.table(forPath: path).map { NativeScreen.tableEditor(table: $0) }
    }
}

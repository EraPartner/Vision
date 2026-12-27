// Hand-maintained Swift source (ADR-280). It was once generated from apps/frontend/src/lib/navigation.ts;
// that generator is gone and this file is now the source of truth: edit it directly.

import Foundation

/// `NAV_SECTIONS`, `ADMIN_SECTION` and `FOOTER_NAV_ITEMS` of apps/frontend/src/lib/navigation.ts.
public enum NavigationRegistry: Sendable {
    /// The always-shown sections, top to bottom. Admin is appended in admin mode.
    public static let sections: [NavSection] = [
        NavSection(
            id: .top, labelKey: nil, collapsible: false,
            defaultHidden: false,
            items: [
                NavItem(titleKey: "nav.home", url: "/", symbol: "square.grid.2x2", shortcutKey: "h", badge: nil, exact: true),
                NavItem(titleKey: "nav.transactions", url: "/transactions", symbol: "list.bullet.rectangle.portrait", shortcutKey: "t", badge: .needsCategory, exact: false),
                NavItem(titleKey: "nav.accounts", url: "/accounts", symbol: "creditcard", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.plannedPayments", url: "/planned", symbol: "calendar.badge.clock", shortcutKey: nil, badge: .plannedDue, exact: false)
            ]),
        NavSection(
            id: .money, labelKey: "nav.money", collapsible: true,
            defaultHidden: false,
            items: [
                NavItem(titleKey: "nav.categories", url: "/categories", symbol: "tag", shortcutKey: "c", badge: nil, exact: false),
                NavItem(titleKey: "nav.recipients", url: "/recipients", symbol: "person.2", shortcutKey: "y", badge: nil, exact: false),
                NavItem(titleKey: "nav.statistics", url: "/statistics", symbol: "chart.bar", shortcutKey: "i", badge: .insights, exact: false),
                NavItem(titleKey: "nav.whoOwesYou", url: "/owes", symbol: "dollarsign.circle", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.taxes", url: "/tax", symbol: "building.columns", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.importExport", url: "/import", symbol: "square.and.arrow.down", shortcutKey: "e", badge: nil, exact: false)
            ]),
        NavSection(
            id: .wealth, labelKey: "nav.wealth", collapsible: true,
            defaultHidden: false,
            items: [
                NavItem(titleKey: "nav.portfolio", url: "/portfolio", symbol: "chart.pie", shortcutKey: "p", badge: nil, exact: true),
                NavItem(titleKey: "nav.netWorth", url: "/portfolio/net-worth", symbol: "wallet.pass", shortcutKey: "n", badge: nil, exact: false),
                NavItem(titleKey: "nav.stocksEtfs", url: "/portfolio/stocks", symbol: "chart.line.uptrend.xyaxis", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.crypto", url: "/portfolio/crypto", symbol: "bitcoinsign.circle", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.metals", url: "/portfolio/metals", symbol: "vision.goldbar", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.realEstate", url: "/portfolio/real-estate", symbol: "building", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.savingsBonds", url: "/portfolio/savings", symbol: "banknote", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.rebalance", url: "/portfolio/rebalance", symbol: "scalemass", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.portfolioTaxes", url: "/portfolio/tax", symbol: "building.columns", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.portfolioImport", url: "/portfolio/import", symbol: "briefcase", shortcutKey: nil, badge: nil, exact: false)
            ]),
        NavSection(
            id: .research, labelKey: "nav.research", collapsible: true,
            defaultHidden: true,
            items: [
                NavItem(titleKey: "nav.researchHome", url: "/research", symbol: "binoculars", shortcutKey: nil, badge: nil, exact: true),
                NavItem(titleKey: "nav.markets", url: "/research/markets", symbol: "globe", shortcutKey: "m", badge: nil, exact: false),
                NavItem(titleKey: "nav.marketLookup", url: "/research/market", symbol: "chart.xyaxis.line", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.compare", url: "/research/compare", symbol: "arrow.triangle.swap", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.chartBuilder", url: "/research/charts", symbol: "chart.bar.xaxis", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.forecast", url: "/research/forecast", symbol: "chart.line.flattrend.xyaxis", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.watchlist", url: "/research/watchlist", symbol: "scope", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.dossiers", url: "/research/dossiers", symbol: "book", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.analysisWorkspace", url: "/analysis", symbol: "chart.bar", shortcutKey: nil, badge: nil, exact: true),
                NavItem(titleKey: "nav.analysisMonitors", url: "/analysis/monitors", symbol: "bell.badge", shortcutKey: nil, badge: .monitors, exact: false)
            ])
    ]

    /// Shown only when `appSettings.adminMode` is on.
    public static let adminSection =
        NavSection(
            id: .admin, labelKey: "nav.admin", collapsible: true,
            defaultHidden: false,
            items: [
                NavItem(titleKey: "nav.adminOverview", url: "/admin", symbol: "checkmark.shield", shortcutKey: nil, badge: nil, exact: true),
                NavItem(titleKey: "nav.dbMaintenance", url: "/admin/db", symbol: "cylinder.split.1x2", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.adminProviders", url: "/admin/providers", symbol: "server.rack", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.adminEndpoints", url: "/admin/endpoints", symbol: "waveform.path.ecg", shortcutKey: nil, badge: nil, exact: false),
                NavItem(titleKey: "nav.exchangeRates", url: "/admin/exchange-rates", symbol: "arrow.left.arrow.right", shortcutKey: nil, badge: nil, exact: false)
            ])

    /// The footer: the assistant. Settings follows it (`settingsItem`).
    public static let footerItems: [NavItem] = [
        NavItem(titleKey: "nav.aiChat", url: "/ai-chat", symbol: "sparkles", shortcutKey: "a", badge: nil, exact: false)
    ]

    /// The Settings footer button; it opens the `?settings=` dialog of the web app.
    public static let settingsTitleKey = "layout.settings"
    public static let settingsSymbol = "gearshape"
}

extension NavigationRegistry {
    /// Every page of the sidebar registry, by its path.
    public enum Page: String, CaseIterable, Sendable {
        case home = "/"
        case transactions = "/transactions"
        case accounts = "/accounts"
        case plannedPayments = "/planned"
        case categories = "/categories"
        case recipients = "/recipients"
        case statistics = "/statistics"
        case whoOwesYou = "/owes"
        case taxes = "/tax"
        case importExport = "/import"
        case portfolio = "/portfolio"
        case netWorth = "/portfolio/net-worth"
        case stocksEtfs = "/portfolio/stocks"
        case crypto = "/portfolio/crypto"
        case metals = "/portfolio/metals"
        case realEstate = "/portfolio/real-estate"
        case savingsBonds = "/portfolio/savings"
        case rebalance = "/portfolio/rebalance"
        case portfolioTaxes = "/portfolio/tax"
        case portfolioImport = "/portfolio/import"
        case researchHome = "/research"
        case markets = "/research/markets"
        case marketLookup = "/research/market"
        case compare = "/research/compare"
        case chartBuilder = "/research/charts"
        case forecast = "/research/forecast"
        case watchlist = "/research/watchlist"
        case dossiers = "/research/dossiers"
        case analysisWorkspace = "/analysis"
        case analysisMonitors = "/analysis/monitors"
        case adminOverview = "/admin"
        case dbMaintenance = "/admin/db"
        case adminProviders = "/admin/providers"
        case adminEndpoints = "/admin/endpoints"
        case exchangeRates = "/admin/exchange-rates"
        case aiChat = "/ai-chat"
    }
}

public import Foundation

/// The one `Destination ↔ URL` codec (ADR-278): `vision://open` links, Chart Builder share links
/// and the saved last destination. It decodes every form the app has written: legacy redirects,
/// case-insensitive paths, trailing slashes, `+` as a space, malformed escapes, repeated
/// parameters (the first wins). It writes one canonical spelling. Nothing else knows paths or
/// query names.
public enum DestinationURL: Sendable {
    /// Links above this size are refused.
    public static let maximumLength = 2048
    /// Chart Builder shares allow a 20,000-character payload plus the path and other values.
    public static let chartBuilderMaximumLength = 32_768
    /// The sections of the Settings window, in its order.
    public static let settingsSections = [
        "general", "appearance", "statistics", "behavior", "ai", "privacy", "backup", "about",
    ]
    /// The `vision://open<link>` host.
    public static let linkHost = "open"

    /// A decoded link: where it goes and the shell overlays it opens there. Settings can open over
    /// an open report, so the two are independent (older links spelled both in the query).
    public struct Link: Equatable, Sendable {
        public var destination: Destination
        /// The section the link opens the Settings window on, one of `settingsSections`; `nil` when
        /// it does not. The shell takes it out of the link before the visit is recorded.
        public var settingsSection: String?
        /// The print report, for a destination that `hasReport`.
        public var showsReport: Bool

        /// An unknown section closes Settings, and a destination without a report shows none.
        public init(_ destination: Destination, settingsSection: String? = nil, showsReport: Bool = false) {
            self.destination = destination
            self.settingsSection = settingsSection.flatMap { DestinationURL.settingsSections.contains($0) ? $0 : nil }
            self.showsReport = showsReport && destination.hasReport
        }

        /// The same overlays over another destination.
        public func replacing(_ destination: Destination) -> Link {
            Link(destination, settingsSection: settingsSection, showsReport: showsReport)
        }
    }

    // MARK: - Decoding

    /// An app-relative link (`/path?query`); `nil` when it is malformed, too long, or names no
    /// screen.
    public static func decode(_ raw: String) -> Link? {
        guard isWellFormed(raw) else { return nil }
        let parts = raw.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let query = Query(parts.count > 1 ? parts[1] : "")
        guard let destination = destination(path: String(parts[0]), query: query) else { return nil }
        return Link(destination, settingsSection: query.first("settings"), showsReport: query.isValue("export", "pdf"))
    }

    /// A `vision://open<link>` URL; `nil` for another scheme or host, credentials, a port, a
    /// fragment, or a link `decode` refuses.
    public static func decode(url: URL, scheme: String) -> Link? {
        guard url.scheme?.lowercased() == scheme.lowercased(), url.host?.lowercased() == linkHost,
            url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        return decode(components.percentEncodedQuery.map { "\(path)?\($0)" } ?? path)
    }

    /// One leading `/` (not `//`), within the length budget, and no fragment, backslash or
    /// control character.
    static func isWellFormed(_ raw: String) -> Bool {
        let chartBuilder = raw.lowercased().hasPrefix("/research/charts")
        let limit = chartBuilder ? chartBuilderMaximumLength : maximumLength
        guard raw.hasPrefix("/"), !raw.hasPrefix("//"), raw.utf8.count <= limit else { return false }
        return !raw.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F || forbiddenScalars.contains(scalar)
        }
    }

    private static let forbiddenScalars: Set<Unicode.Scalar> = ["\\", "#"]

    /// The paths without a parameter, lower-cased, with the state each reads from the query.
    private static let fixedPaths: [String: @Sendable (Query) -> Destination] = [
        "/": { .home(forecast($0)) },
        "/transactions": { .transactions(transactions($0)) },
        "/owes": { _ in .owes },
        "/accounts": { _ in .accounts },
        "/planned": { query in
            .plannedPayments(
                showAll: query.isTrue("show_all"),
                focus: Destination.PlannedFocus(
                    direction: query.first("direction").flatMap(Destination.PlannedFocus.Direction.init(rawValue:)),
                    from: query.first("from").flatMap { CalendarDay($0) },
                    through: query.first("through").flatMap { CalendarDay($0) }))
        },
        "/categories": { .categories(categories($0)) },
        "/recipients": { .recipients(recipients($0)) },
        "/statistics": { query in
            .statistics(
                tab: StatisticsTab(rawValue: query.first("tab") ?? "") ?? .overview,
                window: StatisticsWindow(routeValue: query.first("window")))
        },
        "/tax": { .tax(year: year($0)) },
        "/import": { _ in .importExport },
        "/portfolio": { portfolio($0) },
        // The retired performance page redirects to the portfolio with its query.
        "/portfolio/performance": { portfolio($0) },
        "/portfolio/net-worth": { .netWorth(period: NetWorthPeriod(rawValue: $0.first("period") ?? "") ?? .year) },
        "/portfolio/rebalance": { .rebalance(rebalance($0)) },
        "/portfolio/tax": { .portfolioTax(year: year($0)) },
        "/portfolio/import": { _ in .portfolioImport },
        "/analysis": { .analysis(savedAnalysis: $0.first("savedAnalysis").map { SavedAnalysisID($0) }) },
        "/analysis/monitors": { _ in .analysisMonitors },
        "/research": { _ in .researchHome },
        "/research/markets": { _ in .researchMarkets },
        "/research/market": { query in
            .researchMarketLookup(
                Destination.MarketLookup(
                    symbol: query.first("symbol"), investmentText: query.first("investmentId"),
                    range: query.first("range") ?? Destination.MarketLookup.defaultRange,
                    tab: query.first("tab").flatMap(ResearchLookupTab.init(rawValue:)) ?? .fundamentals))
        },
        "/research/watchlist": { _ in .researchWatchlist },
        "/research/compare": { query in
            .researchCompare(
                Destination.Compare(
                    symbols: query.all("symbol"), range: query.first("range") ?? Destination.Compare.defaultRange,
                    tab: query.first("tab").flatMap(ResearchCompareTab.init(rawValue:)) ?? .performance,
                    sort: query.first("sort")))
        },
        "/research/forecast": { _ in .researchForecast },
        "/research/charts": { .researchChartBuilder(sharedChart: $0.first("chart")) },
        "/research/dossiers": { _ in .researchDossiers },
        "/ai-chat": { query in
            .aiChat(
                conversation: query.first("c").map { AiConversationID($0) },
                mode: query.first("mode").flatMap(AIChatMode.init(rawValue:)) == .investigation ? .investigation : .chat)
        },
        "/admin": { _ in .adminOverview },
        "/admin/db": { _ in .databaseMaintenance },
        "/admin/providers": { _ in .providerHealth },
        "/admin/endpoints": { _ in .endpointLiveness },
        "/admin/exchange-rates": { _ in .exchangeRates },
    ]

    /// The id in a path segment: digits only, from 1 to `maximum`.
    private static func wholeNumber(_ text: String, upTo maximum: Int) -> Int? {
        guard text.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let number = Int(text) else { return nil }
        return (1...maximum).contains(number) ? number : nil
    }

    private static func portfolio(_ query: Query) -> Destination {
        .portfolio(period: portfolioPeriod(query), fxNeutral: query.isTrue("fx_neutral"))
    }

    private static func portfolioPeriod(_ query: Query) -> PortfolioPeriod {
        PortfolioPeriod(rawValue: query.first("period") ?? "") ?? .all
    }

    /// The path, matched case-insensitively with optional trailing slashes. Segments are
    /// percent-decoded all or nothing; a decoded `/` stays inside its segment.
    private static func destination(path: String, query: Query) -> Destination? {
        let original = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let decoded = original.map { $0.removingPercentEncoding?.replacingOccurrences(of: "/", with: "%2F") }
        var parts = decoded.allSatisfy({ $0 != nil }) ? decoded.compactMap { $0 } : original
        while parts.count > 1, parts.last?.isEmpty == true { parts.removeLast() }
        let lower = parts.map { $0.lowercased() }
        func parameter(_ index: Int) -> String { parts[index].replacingOccurrences(of: "%2F", with: "/") }

        if let fixed = fixedPaths[lower.count == 1 ? "/" : lower.joined(separator: "/")] { return fixed(query) }
        if let page = holdingsPage(lower) {
            return .portfolioHoldings(page, period: portfolioPeriod(query), fxNeutral: query.isTrue("fx_neutral"))
        }
        if let at = parameterIndex(lower, ["accounts", nil]) {
            let id = wholeNumber(parameter(at), upTo: Int(Int32.max)) ?? 0
            let since = query.first("since").flatMap { AccountDates.isYmd($0) ? $0 : nil }
            return .accountDetail(AccountID(rawValue: id), since: since)
        }
        if let at = parameterIndex(lower, ["admin", "db", nil]) { return .tableEditor(table: parameter(at)) }
        if let at = parameterIndex(lower, ["import", nil, "review"]) {
            return wholeNumber(parameter(at), upTo: 9_007_199_254_740_991)
                .map { Destination.importReview(ImportBatchNumericID(rawValue: $0)) }
        }
        if let at = parameterIndex(lower, ["portfolio", "import", nil, "review"]) {
            return .portfolioImportReview(PortfolioImportBatchID(parameter(at)))
        }
        return nil
    }

    /// The index of the one parameter (`nil`) of `pattern` when the path's segments after the
    /// root match it; the parameter must not be empty.
    private static func parameterIndex(_ lower: [String], _ pattern: [String?]) -> Int? {
        guard lower.count == pattern.count + 1 else { return nil }
        var index: Int?
        for (offset, expected) in pattern.enumerated() {
            let segment = lower[offset + 1]
            if let expected {
                guard segment.elementsEqual(expected) else { return nil }
            } else {
                guard !segment.isEmpty else { return nil }
                index = offset + 1
            }
        }
        return index
    }

    private static func holdingsPage(_ lower: [String]) -> PortfolioHoldingsPage? {
        guard lower.count == 3, lower[1].elementsEqual("portfolio") else { return nil }
        return PortfolioHoldingsPage(rawValue: lower[2])
    }

    /// The tax pages adopt four ASCII digits; the screen checks the year against the profile.
    private static func year(_ query: Query) -> Int? {
        guard let raw = query.first("year"), raw.utf8.count == 4, raw.utf8.allSatisfy({ (48...57).contains($0) })
        else { return nil }
        return Int(raw)
    }

    private static func forecast(_ query: Query) -> Destination.Forecast {
        Destination.Forecast(
            mode: query.first("forecastMode").flatMap(InsightForecastOptions.Mode.init(rawValue:)) ?? .month,
            rollingDays: Int(query.first("rollingDays") ?? "") ?? 90)
    }

    private static func transactions(_ query: Query) -> Destination.Transactions {
        var sort: LocalTableSort?
        if let direction = query.first("sort_dir").flatMap(SortDirection.init(rawValue:)),
            let key = query.first("sort_key"), !key.isEmpty
        {
            sort = LocalTableSort(key: key, ascending: direction == .asc)
        }
        return Destination.Transactions(
            filters: filters(query), search: query.first("search") ?? "", sort: sort,
            selection: query.first("id").flatMap { TransactionFilters.parseId($0) },
            opensNewTransaction: query.isValue("new", "1"))
    }

    /// `sort_dir`.
    private enum SortDirection: String {
        case asc, desc

        init(_ sort: LocalTableSort) { self = sort.ascending ? .asc : .desc }
    }

    /// The transaction filter parameters; an empty value is no filter.
    static func filters(_ query: Query) -> TransactionFilters {
        func text(_ name: String) -> String? {
            guard let value = query.first(name), !value.isEmpty else { return nil }
            return value
        }
        var filters = TransactionFilters()
        filters.transactionId = text("transaction_id").flatMap { TransactionFilters.parseId($0) }
        filters.recipientId = text("recipient_id").flatMap { TransactionFilters.parseId($0) }
        filters.categoryId = text("category_id").flatMap { TransactionFilters.parseId($0) }
        let ids: [CategoryID] =
            text("category_ids")?.split(separator: ",").compactMap { TransactionFilters.parseId(String($0)) } ?? []
        filters.categoryIds = ids.isEmpty ? nil : ids
        filters.uncategorised = query.isTrue("uncategorised")
        filters.filterLabel = text("filter_label")
        filters.startDate = text("start_date").flatMap { CalendarDay($0) }
        filters.endDate = text("end_date").flatMap { CalendarDay($0) }
        filters.accountId = text("account_id").flatMap { TransactionFilters.parseId($0) }
        filters.bankAccount = text("bank_account")
        filters.transactionType = query.first("transaction_type").flatMap(TransactionTypeFilter.init(rawValue:))
        filters.amountMin = text("amount_min").flatMap(JSInteger.number)
        filters.amountMax = text("amount_max").flatMap(JSInteger.number)
        filters.amountSigned = query.isTrue("amount_signed")
        let slugs = text("tags")?.split(separator: ",").map(String.init).filter { !$0.isEmpty } ?? []
        filters.tags = slugs.isEmpty ? nil : slugs
        return filters
    }

    private static func categories(_ query: Query) -> Destination.Categories {
        var ids: [CategoryID] = []
        for value in query.all("expanded") {
            guard let number = Int(value.trimmingCharacters(in: .whitespaces)),
                case let id = CategoryID(rawValue: number), !ids.contains(id)
            else { continue }
            ids.append(id)
        }
        return Destination.Categories(showAll: query.isTrue("show_all"), expanded: ids)
    }

    private static func recipients(_ query: Query) -> Destination.Recipients {
        var sort: LocalTableSort?
        if let key = query.first("sort_key"), RecipientsScreen.sortKeys.contains(key),
            let direction = query.first("sort_dir").flatMap(SortDirection.init(rawValue:))
        {
            sort = LocalTableSort(key: key, ascending: direction == .asc)
        }
        return Destination.Recipients(
            showAll: query.isTrue("show_all"), uncategorized: query.isTrue("uncategorized"),
            search: query.first("search") ?? "", sort: sort)
    }

    private static func rebalance(_ query: Query) -> RebalanceDraft {
        let rows = query.all("target").prefix(8).compactMap { text -> RebalanceDraftRow? in
            guard let separator = text.firstIndex(of: ":") else { return nil }
            let sleeve = String(text[..<separator])
            guard sleeve.isEmpty || RebalanceDraft.sleeves.contains(sleeve) else { return nil }
            return RebalanceDraftRow(sleeve: sleeve, pct: prefix(String(text[text.index(after: separator)...]), 32))
        }
        return RebalanceDraft(
            source: rebalanceSource(query.first("source")),
            rows: rows.isEmpty ? RebalanceDraft.defaults.rows : Array(rows),
            name: prefix(query.first("name") ?? "", 80), capEnabled: query.has("cap"),
            cap: prefix(query.first("cap") ?? "", 32))
    }

    private static func rebalanceSource(_ input: String?) -> String {
        guard let input else { return RebalanceDraft.defaults.source }
        if rebalanceSources.contains(input)
            || (input.hasPrefix("plan:") && input.utf16.count > 5 && input.utf16.count <= 133)
        {
            return input
        }
        return RebalanceDraft.defaults.source
    }

    /// `custom` and every model preset; a saved plan is `plan:<id>`.
    private static let rebalanceSources: Set<String> = Set(
        ["custom"] + RebalancePreset.allCases.map { "model:\($0.rawValue)" })

    /// The first `count` UTF-16 code units; an isolated surrogate becomes U+FFFD.
    private static func prefix(_ value: String, _ count: Int) -> String {
        String(decoding: value.utf16.prefix(count), as: UTF16.self)
    }

    // MARK: - Encoding

    /// The canonical link: its path, then the destination's non-default state in a fixed
    /// parameter order, then the open overlays.
    public static func encode(_ link: Link) -> String {
        var items = query(of: link.destination)
        if let section = link.settingsSection { items.append(("settings", section)) }
        if link.showsReport { items.append(("export", "pdf")) }
        let path = path(of: link.destination)
        guard !items.isEmpty else { return path }
        return path + "?" + items.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&")
    }

    /// The canonical link of a destination with no overlay open.
    public static func encode(_ destination: Destination) -> String {
        encode(Link(destination))
    }

    /// The `vision://open` prefix a share link appends its link to.
    public static func linkOrigin(scheme: String) -> String {
        "\(scheme)://\(linkHost)"
    }

    /// `vision://open<link>`.
    public static func url(_ link: Link, scheme: String) -> URL? {
        URL(string: linkOrigin(scheme: scheme) + encode(link))
    }

    /// The canonical path, without state.
    public static func path(of destination: Destination) -> String {
        switch destination {
        case .home: return "/"
        case .transactions: return "/transactions"
        case .owes: return "/owes"
        case .accounts: return "/accounts"
        case .accountDetail(let id, _): return "/accounts/\(id.rawValue)"
        case .plannedPayments: return "/planned"
        case .categories: return "/categories"
        case .recipients: return "/recipients"
        case .statistics: return "/statistics"
        case .tax: return "/tax"
        case .importExport: return "/import"
        case .importReview(let batchId): return "/import/\(batchId.rawValue)/review"
        case .portfolio: return "/portfolio"
        case .portfolioHoldings(let page, _, _): return "/portfolio/" + page.rawValue
        case .rebalance: return "/portfolio/rebalance"
        case .netWorth: return "/portfolio/net-worth"
        case .portfolioTax: return "/portfolio/tax"
        case .portfolioImport: return "/portfolio/import"
        case .portfolioImportReview(let batchId): return "/portfolio/import/\(component(batchId.rawValue))/review"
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
        case .databaseMaintenance: return "/admin/db"
        case .tableEditor(let table): return "/admin/db/" + component(table)
        case .providerHealth: return "/admin/providers"
        case .endpointLiveness: return "/admin/endpoints"
        case .exchangeRates: return "/admin/exchange-rates"
        }
    }

    private static func query(of destination: Destination) -> [(String, String)] {
        switch destination {
        case .home(let forecast):
            var items: [(String, String)] = []
            if forecast.mode == .rolling { items.append(("forecastMode", "rolling")) }
            if forecast.rollingDays != 90 { items.append(("rollingDays", String(forecast.rollingDays))) }
            return items
        case .transactions(let state):
            var items = filterItems(state.filters)
            if !state.search.isEmpty { items.append(("search", state.search)) }
            if let sort = state.sort { items += [("sort_key", sort.key), ("sort_dir", SortDirection(sort).rawValue)] }
            if let selection = state.selection { items.append(("id", String(selection.rawValue))) }
            if state.opensNewTransaction { items.append(("new", "1")) }
            return items
        case .accountDetail(_, let since):
            return since.map { [("since", $0)] } ?? []
        case .plannedPayments(let showAll, let focus):
            var items: [(String, String)] = showAll ? [("show_all", "true")] : []
            if let direction = focus?.direction { items.append(("direction", direction.rawValue)) }
            if let from = focus?.from { items.append(("from", from.description)) }
            if let through = focus?.through { items.append(("through", through.description)) }
            return items
        case .categories(let state):
            return (state.showAll ? [("show_all", "true")] : []) + state.expanded.map { ("expanded", String($0.rawValue)) }
        case .recipients(let state):
            var items: [(String, String)] = []
            if state.showAll { items.append(("show_all", "true")) }
            if state.uncategorized { items.append(("uncategorized", "true")) }
            if !state.search.isEmpty { items.append(("search", state.search)) }
            if let sort = state.sort, RecipientsScreen.sortKeys.contains(sort.key) {
                items += [("sort_key", sort.key), ("sort_dir", SortDirection(sort).rawValue)]
            }
            return items
        case .statistics(let tab, let window):
            var items: [(String, String)] = []
            if tab != .overview { items.append(("tab", tab.rawValue)) }
            if let value = window.routeValue { items.append(("window", value)) }
            return items
        case .tax(let year), .portfolioTax(let year):
            return year.map { [("year", String($0))] } ?? []
        case .portfolio(let period, let fxNeutral), .portfolioHoldings(_, let period, let fxNeutral):
            return (period == .all ? [] : [("period", period.rawValue)]) + (fxNeutral ? [("fx_neutral", "true")] : [])
        case .netWorth(let period):
            return period == .year ? [] : [("period", period.rawValue)]
        case .rebalance(let draft):
            var items: [(String, String)] = []
            if draft.source != RebalanceDraft.defaults.source {
                items.append(("source", rebalanceSource(draft.source)))
            }
            if !draft.source.hasPrefix("model:") {
                items += draft.rows.prefix(8).map { ("target", "\($0.sleeve):\(prefix($0.pct, 32))") }
                if !draft.name.isEmpty { items.append(("name", prefix(draft.name, 80))) }
                if draft.capEnabled { items.append(("cap", prefix(draft.cap, 32))) }
            }
            return items
        case .analysis(let saved):
            return saved.map { [("savedAnalysis", $0.rawValue)] } ?? []
        case .researchMarketLookup(let state):
            var items: [(String, String)] = []
            if let symbol = state.symbol { items.append(("symbol", symbol)) }
            if let investment = state.investmentText { items.append(("investmentId", investment)) }
            if state.range != Destination.MarketLookup.defaultRange { items.append(("range", state.range)) }
            if state.tab != .fundamentals { items.append(("tab", state.tab.rawValue)) }
            return items
        case .researchCompare(let state):
            var items = state.symbols.map { ("symbol", $0) }
            if state.range != Destination.Compare.defaultRange { items.append(("range", state.range)) }
            if state.tab != .performance { items.append(("tab", state.tab.rawValue)) }
            if let sort = state.sort { items.append(("sort", sort)) }
            return items
        case .researchChartBuilder(let shared):
            return shared.map { [("chart", $0)] } ?? []
        case .aiChat(let conversation, let mode):
            return (conversation.map { [("c", $0.rawValue)] } ?? []) + (mode == .investigation ? [("mode", mode.rawValue)] : [])
        case .owes, .accounts, .importExport, .importReview, .portfolioImport,
            .portfolioImportReview, .analysisMonitors, .researchHome, .researchMarkets, .researchWatchlist,
            .researchForecast, .researchDossiers, .adminOverview, .databaseMaintenance, .tableEditor, .providerHealth,
            .endpointLiveness, .exchangeRates:
            return []
        }
    }

    /// The filter parameters in their link order: the scope (ids, category, dates, account), then
    /// the banner label, then the type, amount and tag refinements.
    static func filterItems(_ filters: TransactionFilters) -> [(String, String)] {
        var items: [(String, String)] = []
        if let id = filters.transactionId { items.append(("transaction_id", String(id.rawValue))) }
        if let id = filters.recipientId { items.append(("recipient_id", String(id.rawValue))) }
        if let id = filters.categoryId { items.append(("category_id", String(id.rawValue))) }
        if let ids = filters.categoryIds, !ids.isEmpty {
            items.append(("category_ids", ids.map { String($0.rawValue) }.joined(separator: ",")))
        }
        if filters.uncategorised { items.append(("uncategorised", "true")) }
        if let day = filters.startDate { items.append(("start_date", day.description)) }
        if let day = filters.endDate { items.append(("end_date", day.description)) }
        if let id = filters.accountId { items.append(("account_id", String(id.rawValue))) }
        if let account = filters.bankAccount, !account.isEmpty { items.append(("bank_account", account)) }
        if let label = filters.filterLabel, !label.isEmpty { items.append(("filter_label", label)) }
        if let type = filters.transactionType { items.append(("transaction_type", type.rawValue)) }
        if let amount = filters.amountMin { items.append(("amount_min", "\(amount)")) }
        if let amount = filters.amountMax { items.append(("amount_max", "\(amount)")) }
        if filters.amountSigned { items.append(("amount_signed", "true")) }
        if let tags = filters.tags, !tags.isEmpty { items.append(("tags", tags.joined(separator: ","))) }
        return items
    }

    /// A search suggestion's patch, by the filter parameter names it was written with: a value
    /// sets its parameter, an empty value removes it.
    public static func applying(_ patch: [QuickFilterParameter], to filters: TransactionFilters) -> TransactionFilters {
        var items = filterItems(filters)
        for parameter in patch {
            items.removeAll { $0.0 == parameter.name }
            if let value = parameter.value, !value.isEmpty { items.append((parameter.name, value)) }
        }
        return Self.filters(Query(items))
    }

    // MARK: - Text

    /// Form encoding: a space is `+`; letters, digits and `*-._` stay; every other byte is escaped.
    static func escape(_ value: String) -> String {
        value.utf8.map { byte in
            switch byte {
            case 0x20: return "+"
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2A, 0x2D, 0x2E, 0x5F:
                return String(UnicodeScalar(byte))
            default: return String(format: "%%%02X", byte)
            }
        }.joined()
    }

    /// A path segment, escaped as `encodeURIComponent` does.
    static func component(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: componentCharacters) ?? value
    }

    private static let componentCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")

    /// A link's query: `&` pairs split on the first `=`, `+` as a space, valid escapes decoded,
    /// malformed ones kept as written, invalid UTF-8 replaced.
    struct Query {
        private let items: [(String, String)]

        init(_ items: [(String, String)]) { self.items = items }

        init(_ search: Substring) {
            items = search.split(separator: "&", omittingEmptySubsequences: true).map { pair in
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return (Self.decode(parts[0]), parts.count > 1 ? Self.decode(parts[1]) : "")
            }
        }

        func first(_ name: String) -> String? { items.first { $0.0 == name }?.1 }
        func all(_ name: String) -> [String] { items.filter { $0.0 == name }.map(\.1) }
        func has(_ name: String) -> Bool { items.contains { $0.0 == name } }
        func isValue(_ name: String, _ value: String) -> Bool { first(name) == value }
        func isTrue(_ name: String) -> Bool { isValue(name, "true") }

        private static func decode(_ value: Substring) -> String {
            let bytes = Array(value.utf8)
            var decoded: [UInt8] = []
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte == 0x25, index + 2 < bytes.count, let high = hex(bytes[index + 1]), let low = hex(bytes[index + 2]) {
                    decoded.append(high * 16 + low)
                    index += 3
                } else {
                    decoded.append(byte == 0x2B ? 0x20 : byte)
                    index += 1
                }
            }
            return String(decoding: decoded, as: UTF8.self)
        }

        private static func hex(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 0x30...0x39: return byte - 0x30
            case 0x41...0x46: return byte - 0x41 + 10
            case 0x61...0x66: return byte - 0x61 + 10
            default: return nil
            }
        }
    }
}

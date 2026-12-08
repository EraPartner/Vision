import Foundation
import Testing

@testable import VisionNativeCore

/// The `Destination ↔ URL` codec of ADR-278: the link forms the app has written keep opening the
/// same screen with the same state, and encoding writes one canonical spelling.
@Suite struct DestinationURLTests {
    private func destination(_ raw: String) -> Destination? { DestinationURL.decode(raw)?.destination }

    @Test func everyFixedPathDecodesToItsScreen() {
        #expect(destination("/") == .home(.init()))
        #expect(destination("/transactions") == .transactions(.init()))
        #expect(destination("/owes") == .owes)
        #expect(destination("/accounts") == .accounts)
        #expect(destination("/planned") == .plannedPayments(showAll: false))
        #expect(destination("/statistics") == .statistics(tab: .overview, window: .all))
        #expect(destination("/tax") == .tax(year: nil))
        #expect(destination("/import") == .importExport)
        #expect(destination("/portfolio") == .portfolio(period: .all, fxNeutral: false))
        #expect(destination("/portfolio/real-estate") == .portfolioHoldings(.realEstate, period: .all, fxNeutral: false))
        #expect(
            destination("/portfolio/stocks?period=1y&fx_neutral=true")
                == .portfolioHoldings(.stocks, period: .oneYear, fxNeutral: true))
        #expect(destination("/portfolio/net-worth") == .netWorth(period: .year))
        #expect(destination("/portfolio/rebalance") == .rebalance(.defaults))
        #expect(destination("/research/charts") == .researchChartBuilder(sharedChart: nil))
        #expect(destination("/ai-chat") == .aiChat(conversation: nil, mode: .chat))
        #expect(destination("/admin/exchange-rates") == .exchangeRates)
        #expect(destination("/nowhere") == nil)
        #expect(destination("/portfolio/bonds") == nil)
    }

    /// Paths match case-insensitively with trailing slashes, as the web router matched them.
    @Test func legacyPathSpellingsStillOpen() {
        #expect(destination("/Transactions/") == .transactions(.init()))
        #expect(destination("/PORTFOLIO/Stocks//") == .portfolioHoldings(.stocks, period: .all, fxNeutral: false))
        #expect(destination("/research%2Fmarkets") == nil)
        #expect(destination("/Accounts/7") == .accountDetail(AccountID(rawValue: 7), since: nil))
        #expect(destination("/IMPORT/12/Review") == .importReview(ImportBatchNumericID(rawValue: 12)))
    }

    /// Path segments decode all or nothing, as the web router's decodePath did: encoded static
    /// segments match, an encoded slash stays inside its segment, and one malformed escape leaves
    /// the whole path undecoded.
    @Test func encodedPathSegmentsMatchAsTheRouterMatchedThem() {
        #expect(destination("/tr%61nsactions/?q=a+b&x=%2f&flag") == .transactions(.init()))
        #expect(destination("/acc%6Funts/42/") == .accountDetail(AccountID(rawValue: 42), since: nil))
        #expect(destination("/im%70ort/123/rev%69ew/") == .importReview(ImportBatchNumericID(rawValue: 123)))
        #expect(destination("/%61dmin/d%62/Transactions%2fArchive/") == .tableEditor(table: "Transactions/Archive"))
        #expect(destination("/p%6Frtfolio/perf%6Frmance?period=1y&flag") == .portfolio(period: .oneYear, fxNeutral: false))
        #expect(
            destination("/portf%6Flio/im%70ort/AbC%2fDeF/rev%69ew/")
                == .portfolioImportReview(PortfolioImportBatchID("AbC/DeF")))
        #expect(destination("/ADMIN/DB/Transactions/") == .tableEditor(table: "Transactions"))
        #expect(destination("/OWES/") == .owes)
        for raw in ["/admin%2Fdb/Transactions", "/%74ransactions%2f", "/transactions/%2f", "/%2561dmin"] {
            #expect(destination(raw) == nil)
        }
        for raw in ["/%61dmin/db/%zz", "/%61dmin/db/%C3%28", "/%61dmin/db/%ED%A0%80", "/%61dmin/db/%"] {
            #expect(destination(raw) == nil)
        }
        // The same malformed parameter still matches when the static segments need no decoding.
        #expect(destination("/admin/db/%zz") == .tableEditor(table: "%zz"))
        #expect(destination("/admin/unknown?x=keep") == nil)
        #expect(destination("/administer") == nil)
    }

    /// The retired performance page opens the portfolio with the link's query.
    @Test func thePerformanceRedirectKeepsItsQuery() {
        #expect(destination("/portfolio/performance?period=1y") == .portfolio(period: .oneYear, fxNeutral: false))
    }

    @Test func parameterizedPathsDecodeTheirIdentifiers() {
        #expect(destination("/accounts/abc") == .accountDetail(AccountID(rawValue: 0), since: nil))
        #expect(
            destination("/accounts/3?since=2026-01-31")
                == .accountDetail(AccountID(rawValue: 3), since: "2026-01-31"))
        #expect(destination("/accounts/3?since=31-01-2026") == .accountDetail(AccountID(rawValue: 3), since: nil))
        #expect(destination("/admin/db/a%2Fb") == .tableEditor(table: "a/b"))
        #expect(destination("/admin/db/My%20Table") == .tableEditor(table: "My Table"))
        #expect(destination("/import/x/review") == nil)
        #expect(destination("/import/0/review") == nil)
        #expect(destination("/portfolio/import/b-9/review") == .portfolioImportReview(PortfolioImportBatchID("b-9")))
    }

    /// `+` is a space, a malformed escape stays as written, and the first repeat wins.
    @Test func queryTextDecodesAsFormsDid() {
        let filtered = destination("/transactions?filter_label=Food+%26+drink&filter_label=Other")
        #expect(filtered == .transactions(.init(filters: Self.filters { $0.filterLabel = "Food & drink" })))
        let malformed = destination("/transactions?search=50%25+off%zz")
        #expect(malformed == .transactions(.init(search: "50% off%zz")))
        #expect(destination("/transactions?search=[1]") == .transactions(.init(search: "[1]")))
        #expect(destination("/transactions?search=b=c") == .transactions(.init(search: "b=c")))
        #expect(destination("/transactions?search=live&") == .transactions(.init(search: "live")))
        #expect(destination("/transactions?search") == .transactions(.init(search: "")))
    }

    @Test func transactionStateDecodesEveryFilter() {
        let raw =
            "/transactions?transaction_id=4&recipient_id=5&category_ids=1,x,2&uncategorised=true"
            + "&start_date=2026-01-01&end_date=2026-01-31&account_id=9&bank_account=BE00&transaction_type=expense"
            + "&amount_min=1e3&amount_max=-2.5&amount_signed=true&tags=a,,b&search=rent&sort_key=date"
            + "&sort_dir=asc&id=11&new=1"
        let expected = Destination.Transactions(
            filters: Self.filters { filters in
                filters.transactionId = TransactionID(rawValue: 4)
                filters.recipientId = RecipientID(rawValue: 5)
                filters.categoryIds = [CategoryID(rawValue: 1), CategoryID(rawValue: 2)]
                filters.uncategorised = true
                filters.startDate = CalendarDay("2026-01-01")
                filters.endDate = CalendarDay("2026-01-31")
                filters.accountId = AccountID(rawValue: 9)
                filters.bankAccount = "BE00"
                filters.transactionType = .expense
                filters.amountMin = Decimal(1000)
                filters.amountMax = Decimal(string: "-2.5")
                filters.amountSigned = true
                filters.tags = ["a", "b"]
            },
            search: "rent", sort: LocalTableSort(key: "date", ascending: true),
            selection: TransactionID(rawValue: 11), opensNewTransaction: true)
        #expect(destination(raw) == .transactions(expected))
        // A half-set sort pair is no sort.
        #expect(destination("/transactions?sort_key=date") == .transactions(.init()))
    }

    @Test func screenStateDecodesWithItsDefaults() {
        #expect(destination("/?forecastMode=rolling&rollingDays=45") == .home(.init(mode: .rolling, rollingDays: 90)))
        #expect(destination("/?forecastMode=rolling&rollingDays=180") == .home(.init(mode: .rolling, rollingDays: 180)))
        #expect(destination("/statistics?tab=nope&window=all") == .statistics(tab: .overview, window: .all))
        #expect(destination("/statistics?window=24m") == .statistics(tab: .overview, window: .rolling24))
        #expect(destination("/tax?year=2024") == .tax(year: 2024))
        #expect(destination("/tax?year=24") == .tax(year: nil))
        #expect(destination("/portfolio/tax?year=２０２４") == .portfolioTax(year: nil))
        #expect(destination("/portfolio?period=3m&fx_neutral=true") == .portfolio(period: .threeMonths, fxNeutral: true))
        #expect(destination("/portfolio/net-worth?period=bogus") == .netWorth(period: .year))
        #expect(destination("/planned?show_all=true") == .plannedPayments(showAll: true))
        #expect(destination("/planned?show_all=1") == .plannedPayments(showAll: false))
        #expect(
            destination("/categories?expanded=3&expanded=x&expanded=3&expanded=1&show_all=true")
                == .categories(.init(showAll: true, expanded: [CategoryID(rawValue: 3), CategoryID(rawValue: 1)])))
        #expect(
            destination("/recipients?sort_key=notes&sort_dir=desc&search=ab&uncategorized=true")
                == .recipients(
                    .init(uncategorized: true, search: "ab", sort: LocalTableSort(key: "notes", ascending: false))))
        #expect(destination("/recipients?sort_key=bogus&sort_dir=asc") == .recipients(.init()))
        #expect(
            destination("/ai-chat?c=abc&mode=investigation")
                == .aiChat(conversation: AiConversationID("abc"), mode: .investigation))
        #expect(destination("/analysis?savedAnalysis=s1") == .analysis(savedAnalysis: SavedAnalysisID("s1")))
    }

    @Test func researchStateDecodesAndNormalizes() {
        #expect(
            destination("/research/market?symbol=%20aapl%20&range=bogus&tab=news&investmentId=12")
                == .researchMarketLookup(.init(symbol: "AAPL", investmentText: "12", range: "1mo", tab: .news)))
        #expect(
            destination("/research/compare?symbol=msft&symbol=MSFT&symbol=$bad&symbol=goog&range=5y&sort=pe")
                == .researchCompare(.init(symbols: ["MSFT", "GOOG"], range: "5y", sort: "pe")))
        #expect(destination("/research/compare?sort=bogus") == .researchCompare(.init()))
        #expect(destination("/research/charts?chart=abc") == .researchChartBuilder(sharedChart: "abc"))
    }

    @Test func rebalanceDraftsDecodeAsTheyWereWritten() {
        let custom = destination("/portfolio/rebalance?source=custom&target=stocks:70&target=bogus:5&target=bonds:30&name=Mine&cap=5")
        #expect(
            custom
                == .rebalance(
                    RebalanceURLDraft(
                        source: "custom",
                        rows: [.init(sleeve: "stocks", pct: "70"), .init(sleeve: "bonds", pct: "30")],
                        name: "Mine", capEnabled: true, cap: "5")))
        #expect(destination("/portfolio/rebalance?source=evil") == .rebalance(.defaults))
    }

    /// Settings and the print report were query parameters; they decode to overlays.
    @Test func overlaysDecodeFromTheirOldParameters() {
        #expect(DestinationURL.decode("/tax?settings=backup")?.settingsSection == "backup")
        #expect(DestinationURL.decode("/tax?settings=bogus")?.settingsSection == nil)
        #expect(DestinationURL.decode("/statistics?export=pdf")?.showsReport == true)
        #expect(DestinationURL.decode("/?export=pdf")?.showsReport == false)
        #expect(DestinationURL.decode("/portfolio/stocks?export=pdf")?.showsReport == true)
        #expect(DestinationURL.decode("/portfolio/net-worth?export=pdf")?.showsReport == true)
        #expect(DestinationURL.decode("/portfolio/rebalance?export=pdf")?.showsReport == false)
        // Settings opened over an open report keeps both.
        let both = DestinationURL.decode("/tax?year=2024&settings=backup&export=pdf")
        #expect(both?.settingsSection == "backup" && both?.showsReport == true)
    }

    @Test func malformedOrOversizedLinksAreRefused() {
        #expect(DestinationURL.decode("transactions") == nil)
        for raw in ["", "admin", "//evil.example/x", "https://evil.example/", "/a#b", "/a\\b", "/a\nb"] {
            #expect(DestinationURL.decode(raw) == nil, "\(raw)")
        }
        #expect(DestinationURL.decode("//evil") == nil)
        #expect(DestinationURL.decode("/transactions#x") == nil)
        #expect(DestinationURL.decode("/transactions?search=a\\b") == nil)
        #expect(DestinationURL.decode("/transactions?search=a\u{7}") == nil)
        let long = "/transactions?search=" + String(repeating: "a", count: DestinationURL.maximumLength)
        #expect(DestinationURL.decode(long) == nil)
        let share = "/research/charts?chart=" + String(repeating: "a", count: 20_000)
        #expect(destination(share) == .researchChartBuilder(sharedChart: String(repeating: "a", count: 20_000)))
    }

    @Test func visionLinksDecodeOnlyFromTheOpenHost() {
        let link = URL(string: "vision://open/research/charts?chart=abc")!
        #expect(DestinationURL.decode(url: link, scheme: "vision")?.destination == .researchChartBuilder(sharedChart: "abc"))
        #expect(DestinationURL.decode(url: URL(string: "vision://other/research/charts")!, scheme: "vision") == nil)
        #expect(DestinationURL.decode(url: URL(string: "https://open/research/charts")!, scheme: "vision") == nil)
        #expect(DestinationURL.decode(url: URL(string: "vision://u@open/")!, scheme: "vision") == nil)
        #expect(DestinationURL.url(.init(.researchChartBuilder(sharedChart: "a b")), scheme: "vision")?.absoluteString
            == "vision://open/research/charts?chart=a+b")
    }

    /// The canonical spelling: path, then non-default state in a fixed order, form-encoded.
    @Test func encodingWritesOneCanonicalSpelling() {
        let label = Destination.transactions(.init(filters: Self.filters { $0.filterLabel = "Food & drink" }))
        #expect(DestinationURL.encode(label) == "/transactions?filter_label=Food+%26+drink")
        #expect(DestinationURL.encode(.home(.init())) == "/")
        #expect(
            DestinationURL.encode(DestinationURL.Link(.statistics(tab: .overview, window: .all), showsReport: true))
                == "/statistics?export=pdf")
        #expect(DestinationURL.encode(DestinationURL.Link(.home(.init()), showsReport: true)) == "/")
        #expect(
            DestinationURL.encode(DestinationURL.Link(.tax(year: 2025), settingsSection: "ai", showsReport: true))
                == "/tax?year=2025&settings=ai&export=pdf")
        #expect(DestinationURL.encode(.tableEditor(table: "a/b c")) == "/admin/db/a%2Fb%20c")
        #expect(DestinationURL.encode(.portfolio(period: .all, fxNeutral: false)) == "/portfolio")
        #expect(DestinationURL.decode("/Portfolio/Performance/?period=all").map { DestinationURL.encode($0.destination) } == "/portfolio")
    }

    /// Every destination survives an encode and decode unchanged.
    @Test func canonicalLinksRoundTrip() {
        let destinations: [Destination] = [
            .home(.init(mode: .rolling, rollingDays: 30)),
            .transactions(
                .init(
                    filters: Self.filters { filters in
                        filters.categoryIds = [CategoryID(rawValue: 2), CategoryID(rawValue: 3)]
                        filters.amountMin = Decimal(string: "12.5")
                        filters.tags = ["x", "y z"]
                        filters.startDate = CalendarDay("2025-02-01")
                    }, search: "a+b & c", sort: LocalTableSort(key: "amount", ascending: false))),
            .accountDetail(AccountID(rawValue: 4), since: "2025-01-01"),
            .plannedPayments(showAll: true),
            .categories(.init(showAll: true, expanded: [CategoryID(rawValue: 9)])),
            .recipients(.init(showAll: true, search: "café", sort: LocalTableSort(key: "name", ascending: true))),
            .statistics(tab: StatisticsTab.allCases.last ?? .overview, window: .rolling24),
            .tax(year: 2023), .portfolioTax(year: 2022),
            .importReview(ImportBatchNumericID(rawValue: 77)),
            .portfolio(period: .sixMonths, fxNeutral: true),
            .portfolioHoldings(.savings, period: .oneYear, fxNeutral: true),
            .netWorth(period: .all),
            .rebalance(
                RebalanceURLDraft(
                    source: "custom", rows: [.init(sleeve: "gold", pct: "100")], name: "Gold", capEnabled: true, cap: "")),
            .portfolioImportReview(PortfolioImportBatchID("a b/c")),
            .analysis(savedAnalysis: SavedAnalysisID("q-1")),
            .researchMarketLookup(.init(symbol: "VWCE.DE", range: "5y", tab: .analyst)),
            .researchCompare(.init(symbols: ["A", "B"], range: "3mo", tab: .fundamentals, sort: "eps")),
            .researchChartBuilder(sharedChart: "eyJ4IjoxfQ=="),
            .aiChat(conversation: AiConversationID("c-1"), mode: .investigation),
            .tableEditor(table: "transactions"),
        ]
        for value in destinations {
            let link = DestinationURL.encode(value)
            #expect(DestinationURL.decode(link)?.destination == value, "\(link)")
        }
    }

    @Test func searchSuggestionsPatchFiltersByParameterName() {
        let start = Self.filters { filters in
            filters.accountId = AccountID(rawValue: 1)
            filters.filterLabel = "Main"
        }
        let next = DestinationURL.applying(
            [QuickFilterParameter("account_id", nil), QuickFilterParameter("transaction_type", "income")], to: start)
        #expect(next == Self.filters { filters in
            filters.filterLabel = "Main"
            filters.transactionType = .income
        })
    }

    @Test func drilldownsBelongToTheirSections() {
        #expect(Destination.accountDetail(AccountID(rawValue: 1), since: nil).sectionRoot == .accounts)
        #expect(Destination.importReview(ImportBatchNumericID(rawValue: 1)).sectionRoot == .importExport)
        #expect(Destination.tableEditor(table: "t").drilldown == .tableEditor(table: "t"))
        #expect(Destination.accounts.drilldown == nil)
        #expect(Destination.tableEditor(table: "t").requiresAdmin && !Destination.accounts.requiresAdmin)
    }

    private static func filters(_ edit: (inout TransactionFilters) -> Void) -> TransactionFilters {
        var filters = TransactionFilters()
        edit(&filters)
        return filters
    }
}

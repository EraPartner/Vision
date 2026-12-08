import Foundation
import Testing

@testable import VisionNativeCore

/// Link path parameters decode as the web router matched them, so old links keep opening the same
/// account, import review or table (ADR-278).
@Suite("Link parameter matching")
struct NativeNavigationParameterTests {
    private func destination(_ raw: String) -> Destination? { DestinationURL.decode(raw)?.destination }
    private static let maximumBatch = 9_007_199_254_740_991

    /// The batch number the review screens load, when the parameter is a supported one.
    private func supportedBatchId(_ raw: String) -> Int? {
        NativeNavigationIdentifier(raw).positiveInteger(upTo: Self.maximumBatch)
    }

    @Test func parametersMatchInstalledReactRouterEightPointThreeOracle() {
        // Values from installed react-router 8.3.0 matchRoutes, including its
        // case-sensitive final %2F replacement after all-or-nothing decodePath.
        let cases = [
            ("%31", "1"), ("%2531", "%31"), ("01", "01"), ("1e2", "1e2"),
            ("%201%20", " 1 "), ("+1", "+1"), ("%2F", "/"), ("%2f", "/"),
            ("%252F", "/"), ("%252f", "%2f"), ("%25252F", "%252F"),
            ("one%2Ftwo%zz", "one/two%zz"), ("one%2ftwo%zz", "one%2ftwo%zz"),
            ("%ED%A0%80", "%ED%A0%80"), ("%C3%A9", "é"), ("%25", "%"),
            ("one%2Ftwo%3Fq%23fragment", "one/two?q#fragment"),
        ]
        for (raw, expected) in cases {
            let query = "?q=a+b&flag&x=%2f"
            let account = NativeNavigationIdentifier(expected).positiveInteger(upTo: Int(Int32.max)) ?? 0
            #expect(destination("/accounts/\(raw)" + query) == .accountDetail(AccountID(rawValue: account), since: nil))
            #expect(
                destination("/import/\(raw)/review" + query)
                    == supportedBatchId(expected).map { Destination.importReview(ImportBatchNumericID(rawValue: $0)) })
            #expect(
                destination("/portfolio/import/\(raw)/review" + query)
                    == .portfolioImportReview(PortfolioImportBatchID(expected)))
            #expect(destination("/admin/db/\(raw)" + query) == .tableEditor(table: expected))
        }
    }

    @Test func malformedSegmentRetiresDecodingForTheWholePathBeforeMatching() {
        for raw in ["/%61dmin/db/%zz", "/acc%6Funts/%C3%28", "/im%70ort/%ED%A0%80/review"] {
            #expect(destination(raw) == nil)
        }
        #expect(destination("/admin/db/one%2Ftwo%zz") == .tableEditor(table: "one/two%zz"))
    }

    @Test func encodedStaticSegmentsAndTrailingSlashesDoNotRewriteDynamicData() {
        let raw = "/PORTF%6FLIO/IM%70ORT/AbC%252FDeF/REV%69EW///?q=a+b&flag&x=%2f"
        #expect(destination(raw) == .portfolioImportReview(PortfolioImportBatchID("AbC/DeF")))
        #expect(destination("/im%70ort/%31/rev%69ew///?flag") == .importReview(ImportBatchNumericID(rawValue: 1)))
    }

    @Test func decodedSlashesStayInsideParametersAndCannotBecomeStaticRouteBoundaries() {
        for raw in ["/admin%2Fdb/table", "/accounts/one/two", "/accounts//1", "/portfolio/import//review"] {
            #expect(destination(raw) == nil)
        }
        #expect(destination("/admin/db/%2F") == .tableEditor(table: "/"))
        #expect(destination("/transactions///") == .transactions(.init()))
        #expect(destination("/") == .home(.init()))
    }

    @Test func routeAndScreenPathDecodingKeepTheirPolicies() throws {
        let raw = "/portfolio/import/%31/review?q=%C3%28%zz"
        let route = try #require(DestinationURL.Link(raw: raw))
        #expect(route.path == "/portfolio/import/%31/review")
        #expect(NativeScreen.screen(forPath: route.path) == .portfolioImportReview(batchId: "%31"))
        #expect(route.value("q") == "%C3%28%zz")
        #expect(NativeScreen.screen(forPath: "/admin/db/%252F") == .tableEditor(table: "%2F"))
        #expect(NativeScreen.screen(forPath: "/import/%31/review") == nil)
        #expect(destination(raw)?.screen == .portfolioImportReview(batchId: "1"))
    }

    @Test func supportedNumericAliasesReachMatchedAccountAndImportConsumerInputs() {
        for (value, expected) in [
            ("01", 1), ("1e2", 100), ("+1", 1), ("%201%20", 1), ("0x10", 16),
            ("0b11", 3), ("0o17", 15), ("1.", 1), (".1e1", 1), ("%EF%BB%BF1%EF%BB%BF", 1),
        ] {
            #expect(
                destination("/accounts/\(value)?q=a+b&flag")
                    == .accountDetail(AccountID(rawValue: expected), since: nil))
            #expect(
                destination("/import/\(value)/review?flag") == .importReview(ImportBatchNumericID(rawValue: expected)))
            guard case .portfolioImportReview(let batchId)? = destination("/portfolio/import/\(value)/review?flag")
            else {
                Issue.record("no portfolio review for \(value)")
                continue
            }
            #expect(supportedBatchId(batchId.rawValue) == expected)
        }
    }

    @Test func matchedIdentifiersApplyBackendBoundsAfterSourceNumberRounding() {
        for (value, expected) in [("2147483648", 2_147_483_648), ("9007199254740991.1", 9_007_199_254_740_991)] {
            #expect(destination("/accounts/\(value)") == .accountDetail(AccountID(rawValue: 0), since: nil))
            #expect(destination("/import/\(value)/review") == .importReview(ImportBatchNumericID(rawValue: expected)))
            guard case .portfolioImportReview(let batchId)? = destination("/portfolio/import/\(value)/review") else {
                Issue.record("no portfolio review for \(value)")
                continue
            }
            #expect(supportedBatchId(batchId.rawValue) == expected)
        }
    }

    @Test func invalidReviewIdentifiersRemainAnExplicitActivationGate() {
        for value in ["0", "-1", "1.5", "Infinity", "not-a-number", "9007199254740992", "%2F"] {
            #expect(destination("/import/\(value)/review") == nil)
            guard case .portfolioImportReview(let batchId)? = destination("/portfolio/import/\(value)/review") else {
                Issue.record("no portfolio review for \(value)")
                continue
            }
            #expect(supportedBatchId(batchId.rawValue) == nil)
        }
    }

    @Test @MainActor func pathAndBatchParsersKeepTheirPolicies() {
        for value in ["01", "1e2", "+1", " 1 ", "0x10"] {
            #expect(PortfolioImportReviewModel.parseBatchId(value) == nil)
        }
        #expect(NativeScreen.screen(forPath: "/accounts/1e2") == .accountDetail(id: 0))
        #expect(NativeScreen.screen(forPath: "/import/1e2/review") == nil)
    }
}

@MainActor @Suite("Native matched parameters reach shell consumers")
struct NativeNavigationParameterShellTests {
    private func makeShell(initial: String) -> NativeShellModel {
        let settings = NativeAppSettings(adminMode: true)
        let client = APIClient(baseURL: { nil })
        let shell = NativeShellModel(
            strings: DictionaryStrings(language: .en, table: [:]), theme: ThemeSelection(appearance: .light),
            notices: NativeNoticeCenter(now: { PlannedFixture.today }, automaticExpiry: false),
            exchangeRates: ExchangeRatesModel(service: FakeExchangeRatesService()), admin: AdminFixture.screens(),
            planned: PlannedFixture.idleModel(), imports: ImportFixture.idleModel(),
            transactions: TransactionsFixture.idleModel(), accounts: AccountsFixture.idleModel(),
            categories: CategoriesFixture.idleModel(), recipients: RecipientsFixture.idleModel(),
            portfolio: PortfolioScreens(client: client),
            portfolioImports: PortfolioImportScreens(service: PortfolioImportClientService(client: client)),
            nativeNavigation: NativeNavigationHistory(initial: DestinationURL.decode(initial)!),
            loadSettings: { settings })
        shell.setNativeDocumentState(.ready)
        shell.apply(settings: settings)
        return shell
    }

    @Test func tableMatchReachesTheEditorWithoutASecondDecode() async {
        let raw = "/admin/db/%252F?q=a+b&flag"
        let shell = makeShell(initial: raw)
        #expect(shell.detail == .native(.tableEditor(table: "/")))
        #expect(shell.admin.database.editor?.table == "/")
        #expect(shell.link == DestinationURL.decode(raw))
        await shell.settingsSettled()
    }

    @Test func portfolioMatchPublishesTheDecodedBatch() async {
        let raw = "/portfolio/import/%31/review?flag"
        let shell = makeShell(initial: raw)
        #expect(shell.detail == .native(.portfolioImportReview(batchId: "1")))
        #expect(shell.link == DestinationURL.decode(raw))
        await shell.settingsSettled()
    }

    @Test func numericAliasesSelectTheExistingTypedScreens() async {
        for (raw, expected) in [
            ("/accounts/1e2", NativeScreen.accountDetail(id: 100)),
            ("/import/0x10/review", NativeScreen.importReview(batchId: 16)),
        ] {
            let shell = makeShell(initial: raw)
            #expect(shell.detail == .native(expected))
            #expect(shell.link == DestinationURL.decode(raw))
            await shell.settingsSettled()
        }
    }
}

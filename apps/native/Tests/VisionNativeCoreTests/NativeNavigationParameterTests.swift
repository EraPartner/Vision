import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

/// Link path parameters open the account, import review or table they name (ADR-278).
@MainActor @Suite("Link parameter matching")
struct NativeNavigationParameterTests {
    private func destination(_ raw: String) -> Destination? { DestinationURL.decode(raw)?.destination }

    /// The batch number the portfolio review screen loads, when the parameter is a supported one.
    private func portfolioBatch(_ value: String) -> Int? {
        guard case .portfolioImportReview(let batch)? = destination("/portfolio/import/\(value)/review") else {
            Issue.record("no portfolio review for \(value)")
            return nil
        }
        return PortfolioImportReviewModel.parseBatchId(batch.rawValue)?.rawValue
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
        // ADR-278: a link is decoded by the codec (the raw route string type is gone); the
        // screen matcher still reads a path as written.
        #expect(NativeScreen.screen(forPath: "/portfolio/import/%31/review") == .portfolioImportReview(batchId: "%31"))
        #expect(NativeScreen.screen(forPath: "/admin/db/%252F") == .tableEditor(table: "%2F"))
        #expect(NativeScreen.screen(forPath: "/import/%31/review") == nil)
        #expect(destination(raw)?.screen == .portfolioImportReview(batchId: "1"))
    }

    @Test func identifiersAreWholeNumbersWithinTheirBounds() {
        #expect(destination("/accounts/12") == .accountDetail(AccountID(rawValue: 12), since: nil))
        #expect(destination("/accounts/2147483648") == .accountDetail(AccountID(rawValue: 0), since: nil))
        for number in [12, 9_007_199_254_740_991] {
            #expect(destination("/import/\(number)/review") == .importReview(ImportBatchNumericID(rawValue: number)))
            #expect(portfolioBatch("\(number)") == number)
        }
        for value in ["0", "-1", "1.5", "1e2", "0x10", "not-a-number", "9007199254740992", "%2F"] {
            #expect(destination("/accounts/\(value)") == .accountDetail(AccountID(rawValue: 0), since: nil))
            #expect(destination("/import/\(value)/review") == nil)
            #expect(portfolioBatch(value) == nil)
        }
    }

    @Test func pathAndBatchParsersKeepTheirPolicies() {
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
            initialLink: DestinationURL.decode(initial)!,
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
}

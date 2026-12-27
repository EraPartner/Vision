import Foundation
import Synchronization
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

/// The database says what changed and the screens that showed it are read again (ADR-296).
@Suite(.timeLimit(hangGuard(minutes: 3))) @MainActor struct DataChangesTests {
    /// No waiting: a burst ends as soon as the main actor comes to it.
    private static let atOnce = ShellDataFollower.Timing(quiet: .zero, maxWait: .zero, spacing: .zero)

    /// Waits for work the shell started itself. The time limit of the suite ends a wait for nothing.
    private func until(_ predicate: () async -> Bool) async {
        while await !predicate(), !Task.isCancelled { await Task.yield() }
    }

    private func behindTheScreen(_ changes: DataChanges, _ areas: Set<DataArea>) {
        DataChanges.$behindTheScreen.withValue(true) { changes.record(areas) }
    }

    // MARK: - The value

    @Test func changesAddUpUntilTheyAreTaken() {
        let changes = DataChanges()
        let calls = Counter()
        changes.observe { calls.add() }
        changes.record([])
        #expect(calls.value == 0)
        changes.record([.ledger])
        behindTheScreen(changes, [.portfolio])
        #expect(calls.value == 1)
        let taken = changes.take()
        #expect(taken.areas == [.ledger, .portfolio])
        #expect(taken.behindTheScreen == [.portfolio])
        #expect(changes.take().isEmpty)
        changes.record([.accounts])
        #expect(calls.value == 2)
    }

    // MARK: - The next visit

    /// The hub kept its totals for two minutes: a new transaction did not reach them.
    @Test func theAccountsTotalsFollowTheLedger() async throws {
        let service = FakeAccountsService(list: [AccountsFixture.account(1, "Current")])
        let (accounts, shell) = try await AccountsFixture.opened(service)
        let changes = DataChanges()
        shell.follow(changes, timing: Self.atOnce)
        func totalReads() async -> Int { await service.log.filter { $0.hasPrefix("totals") }.count }
        #expect(await totalReads() == 1)

        shell.show("/transactions")
        shell.show("/accounts")
        await accounts.appear(.hub)
        #expect(await totalReads() == 1)

        shell.show("/transactions")
        changes.record([.ledger])
        shell.show("/accounts")
        await accounts.appear(.hub)
        #expect(await totalReads() == 2)

        // Rates of inflation are not on this screen.
        shell.show("/transactions")
        changes.record([.inflation])
        shell.show("/accounts")
        await accounts.appear(.hub)
        #expect(await totalReads() == 2)
    }

    // MARK: - The screen in front

    @Test func aChangeBehindTheScreenIsReadOnIt() async throws {
        let service = FakeAccountsService(list: [AccountsFixture.account(1, "Current")])
        let (accounts, shell) = try await AccountsFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        let changes = DataChanges()
        shell.follow(changes, timing: Self.atOnce)
        await service.set(list: [AccountsFixture.account(1, "Current"), AccountsFixture.account(2, "Savings")])
        behindTheScreen(changes, [.accounts])
        await until { accounts.accounts?.count == 2 }
        #expect(accounts.accounts?.count == 2)
    }

    /// A screen reads its own write back itself, so only what others wrote comes again.
    @Test func theScreensOwnWritesAskForNothing() async {
        let changes = DataChanges()
        var changed: [Set<DataArea>] = []
        var refreshed: [Set<DataArea>] = []
        var refreshIsBehindTheScreen: Bool?
        let follower = ShellDataFollower(
            changes, timing: Self.atOnce, changed: { changed.append($0) },
            refresh: {
                refreshed.append($0)
                refreshIsBehindTheScreen = DataChanges.behindTheScreen
            })
        changes.record([.accounts])
        await until { changed.count == 1 }
        behindTheScreen(changes, [.ledger])
        await until { !refreshed.isEmpty }
        #expect(refreshed == [[.ledger]])
        // Or a read that stores something would ask for the next refresh.
        #expect(refreshIsBehindTheScreen == false)
        #expect(follower.endVisit() == [.accounts, .ledger])
        #expect(follower.endVisit().isEmpty)
    }

    @Test func aBurstOfChangesIsOneRefresh() async {
        let changes = DataChanges()
        let quiet = Counter()
        var changed = 0
        var refreshed: [Set<DataArea>] = []
        let follower = ShellDataFollower(
            changes, changed: { _ in changed += 1 }, refresh: { refreshed.append($0) },
            sleep: { _ in try await quiet.waitUntilRaised() })
        defer { withExtendedLifetime(follower) {} }
        let burst: [DataArea] = [.portfolio, .priceHistory, .exchangeRates]
        for (index, area) in burst.enumerated() {
            behindTheScreen(changes, [area])
            await until { changed == index + 1 }
        }
        #expect(refreshed.isEmpty)
        quiet.add()
        await until { !refreshed.isEmpty }
        #expect(refreshed == [Set(burst)])
    }

    /// Leaving the screen ends its refresh: the next one reads everything when it opens.
    @Test func aRefreshEndsWithTheVisit() async {
        let changes = DataChanges()
        let quiet = Counter()
        var refreshed: [Set<DataArea>] = []
        let follower = ShellDataFollower(
            changes, changed: { _ in }, refresh: { refreshed.append($0) },
            sleep: { _ in try await quiet.waitUntilRaised() })
        behindTheScreen(changes, [.portfolio])
        #expect(follower.endVisit() == [.portfolio])
        behindTheScreen(changes, [.ledger])
        quiet.add()
        await until { !refreshed.isEmpty }
        #expect(refreshed == [[.ledger]])
    }

    // MARK: - Around the screen

    /// The pickers of the dialogs that open over any screen, and the banner above all of them.
    @Test func theSharedListsAndTheBannerFollowAtOnce() async throws {
        let banner = BannerService()
        let notifications = NativeShellNotificationsModel(service: banner)
        let shell = NativeShellModel(
            strings: AccountsFixture.strings, theme: ThemeSelection(appearance: .light),
            exchangeRates: ExchangeRatesModel(service: FakeExchangeRatesService(rates: [])),
            admin: AdminFixture.screens(), planned: PlannedFixture.idleModel(), imports: ImportFixture.idleModel(),
            transactions: TransactionsFixture.idleModel(), accounts: AccountsFixture.idleModel(),
            categories: CategoriesFixture.idleModel(), recipients: RecipientsFixture.idleModel(),
            shellNotifications: notifications, loadSettings: { NativeAppSettings() })
        await shell.settingsSettled()
        let changes = DataChanges()
        shell.follow(changes, timing: Self.atOnce)
        await shell.transactions.pickers.load()
        await notifications.upcoming.load()
        let reads = await banner.windows.count
        changes.record([.planned])
        await until { await banner.windows.count > reads }
        #expect(await banner.windows.count == reads + 1)
        #expect(shell.transactions.pickers.isLoaded)
        changes.record([.categories])
        await until { !shell.transactions.pickers.isLoaded }
        #expect(!shell.transactions.pickers.isLoaded)
        #expect(await banner.windows.count == reads + 1)
    }
}

/// A count that a `@Sendable` closure may raise.
private final class Counter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
    func waitUntilRaised() async throws { _ = await becomesTrue(within: .seconds(600)) { value > 0 } }
}

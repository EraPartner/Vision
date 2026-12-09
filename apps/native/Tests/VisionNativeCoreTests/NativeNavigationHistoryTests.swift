import Foundation
import Testing

@testable import VisionNativeCore

/// The typed section history (ADR-278): Back, Forward and branching, the leave guard, the admin
/// gate and the Settings overlay's entry. Link decoding is `DestinationURLTests`'s.
@Suite("Typed section history")
struct NativeNavigationHistoryTests {
    private func link(_ raw: String) -> DestinationURL.Link { DestinationURL.decode(raw)! }
    private let home = NativeNavigationHistory.home

    @Test func pushReplaceBackForwardAndBranchingHaveBrowserSemantics() {
        var history = NativeNavigationHistory()
        let first = link("/transactions?account_id=1")
        let second = link("/accounts/2")
        #expect(history.request(.push(first), adminMode: true, hasUnsavedChanges: false) == .committed(first))
        history.request(.push(second), adminMode: true, hasUnsavedChanges: false)
        #expect(history.count == 3 && history.index == 2 && history.canGoBack && !history.canGoForward)
        history.request(.traverse(-1), adminMode: true, hasUnsavedChanges: false)
        #expect(history.link == first && history.canGoForward)
        history.request(.traverse(1), adminMode: true, hasUnsavedChanges: false)
        #expect(history.link == second)
        let replacement = link("/accounts/2?since=2026-01-31")
        history.request(.replace(replacement), adminMode: true, hasUnsavedChanges: false)
        #expect(history.count == 3 && history.link == replacement)
        history.request(.traverse(-1), adminMode: true, hasUnsavedChanges: false)
        history.request(.push(link("/planned")), adminMode: true, hasUnsavedChanges: false)
        #expect(history.count == 3 && !history.canGoForward)
        #expect(history.request(.traverse(Int.max), adminMode: true, hasUnsavedChanges: false) == .unchanged)
        #expect(history.request(.traverse(Int.min), adminMode: true, hasUnsavedChanges: false) == .unchanged)
        #expect(history.request(.traverse(0), adminMode: true, hasUnsavedChanges: false) == .unchanged)
    }

    @Test func repeatedAndStateOnlyPushesRemainDistinctVisitsWithoutDiscardingDrafts() {
        let first = link("/transactions?search=a+b")
        let second = link("/transactions?search=c")
        var history = NativeNavigationHistory(initial: first)
        #expect(history.request(.push(second), adminMode: true, hasUnsavedChanges: true) == .committed(second))
        history.request(.push(second), adminMode: true, hasUnsavedChanges: true)
        #expect(history.count == 3 && history.pending == nil)
        history.request(.traverse(-2), adminMode: true, hasUnsavedChanges: true)
        #expect(history.link == first)
    }

    @Test func allScreenChangingOperationsWaitWithoutMutatingHistory() {
        for replace in [false, true] {
            let initial = link("/transactions?search=keep")
            var history = NativeNavigationHistory(initial: initial)
            let next = link("/accounts/1")
            let intent: NativeNavigationHistory.Intent = replace ? .replace(next) : .push(next)
            #expect(history.request(intent, adminMode: true, hasUnsavedChanges: true) == .blocked(next))
            #expect(history.link == initial && history.count == 1)
            history.cancelPending()
            #expect(history.pending == nil && history.link == initial)
            history.request(intent, adminMode: true, hasUnsavedChanges: true)
            #expect(history.confirmPending(adminMode: true) == .committed(next))
            #expect(history.count == (replace ? 1 : 2))
        }
        // Another account is another screen.
        var accounts = NativeNavigationHistory(initial: link("/accounts/1"))
        #expect(
            accounts.request(.push(link("/accounts/2")), adminMode: true, hasUnsavedChanges: true)
                == .blocked(link("/accounts/2")))
    }

    @Test func confirmingBackAndForwardRetainsTheTraversalOperation() {
        var history = NativeNavigationHistory(initial: link("/transactions"))
        history.request(.push(link("/accounts")), adminMode: true, hasUnsavedChanges: false)
        #expect(
            history.request(.traverse(-1), adminMode: true, hasUnsavedChanges: true)
                == .blocked(link("/transactions")))
        #expect(history.index == 1 && history.count == 2)
        history.confirmPending(adminMode: true)
        #expect(history.index == 0 && history.count == 2 && history.canGoForward)
        #expect(
            history.request(.traverse(1), adminMode: true, hasUnsavedChanges: true) == .blocked(link("/accounts")))
        history.confirmPending(adminMode: true)
        #expect(history.index == 1 && history.count == 2)
    }

    @Test func legacyRedirectIsOneVisit() {
        var history = NativeNavigationHistory()
        let legacy = link("/PORTFOLIO/PERFORMANCE/?period=1y&q=a+b&x=%2f&flag")
        let expected = link("/portfolio?period=1y&q=a+b&x=%2f&flag")
        #expect(history.request(.push(legacy), adminMode: true, hasUnsavedChanges: false) == .committed(expected))
        #expect(history.count == 2)
        history.request(.traverse(-1), adminMode: true, hasUnsavedChanges: false)
        #expect(history.link == home)
        history.request(.traverse(1), adminMode: true, hasUnsavedChanges: false)
        #expect(history.link == expected)
    }

    @Test func adminWaitsForHydrationThenReplacesWithHomeWithoutOverlay() {
        var history = NativeNavigationHistory(initial: link("/transactions"))
        #expect(
            history.request(.push(link("/admin/db?settings=general")), adminMode: nil, hasUnsavedChanges: true)
                == .waitingForSettings)
        #expect(history.count == 1 && history.destination == .transactions(.init()))
        #expect(history.settingsDidLoad(adminMode: false, hasUnsavedChanges: true) == .blocked(home))
        #expect(history.count == 1)
        history.confirmPending(adminMode: false)
        #expect(history.link == home && history.count == 2)
        var direct = NativeNavigationHistory(initial: link("/admin/providers?keep=discard"))
        #expect(direct.settingsDidLoad(adminMode: false, hasUnsavedChanges: false) == .committed(home))
        #expect(direct.count == 1)
    }

    @Test func adminModeChangeAndTraversalRecheckTheGate() {
        var history = NativeNavigationHistory(initial: link("/admin/db"))
        history.request(.push(link("/planned")), adminMode: true, hasUnsavedChanges: false)
        history.request(.traverse(-1), adminMode: false, hasUnsavedChanges: false)
        #expect(history.link == home && history.count == 2 && history.index == 0)
        // A malformed table name is still an admin page.
        #expect(NativeNavigationHistory.resolve(link("/admin/db/%zz"), adminMode: false) == home)
        #expect(NativeNavigationHistory.resolve(link("/admin/db/%zz"), adminMode: nil) == nil)
        #expect(NativeNavigationHistory.resolve(link("/planned"), adminMode: nil) == link("/planned"))
    }

    @Test func settingsOpenDeferredForHydrationStillOwnsItsPushedEntry() {
        let initial = link("/admin/db")
        var history = NativeNavigationHistory(initial: initial)
        #expect(history.openSettings(section: "backup", adminMode: nil) == .waitingForSettings)
        #expect(history.link == initial && history.count == 1)
        #expect(
            history.settingsDidLoad(adminMode: true, hasUnsavedChanges: false)
                == .committed(link("/admin/db?settings=backup")))
        #expect(history.count == 2 && history.index == 1)
        history.closeSettings(adminMode: true)
        #expect(history.link == initial && history.count == 2 && history.index == 0)
    }

    @Test func deferredSettingsOwnershipSurvivesLeaveConfirmationButNotCancellationOrRedirect() {
        var guarded = NativeNavigationHistory(initial: link("/ADMIN/DB?keep=1"))
        #expect(guarded.openSettings(adminMode: nil, hasUnsavedChanges: true) == .waitingForSettings)
        // ADR-278: `/ADMIN/DB` is the database screen itself, so opening its settings no longer
        // leaves it and the leave guard has nothing to confirm; the pushed entry stays owned.
        #expect(
            guarded.settingsDidLoad(adminMode: true, hasUnsavedChanges: true)
                == .committed(link("/admin/db?keep=1&settings=general")))
        guarded.confirmPending(adminMode: true)
        #expect(guarded.count == 2 && guarded.index == 1)
        guarded.closeSettings(adminMode: true)
        #expect(guarded.index == 0 && guarded.link == link("/admin/db?keep=1"))

        var cancelled = NativeNavigationHistory(initial: link("/admin/db"))
        cancelled.openSettings(adminMode: nil)
        cancelled.cancelPending()
        cancelled.request(.push(link("/planned?settings=about")), adminMode: true, hasUnsavedChanges: false)
        cancelled.closeSettings(adminMode: true)
        #expect(cancelled.index == 1 && cancelled.link == link("/planned") && cancelled.count == 2)

        var redirected = NativeNavigationHistory(initial: link("/admin/db"))
        redirected.openSettings(adminMode: nil)
        redirected.settingsDidLoad(adminMode: false, hasUnsavedChanges: false)
        #expect(redirected.link == home && redirected.count == 2)
        redirected.request(.push(link("/planned?settings=about")), adminMode: false, hasUnsavedChanges: false)
        redirected.closeSettings(adminMode: false)
        #expect(redirected.index == 2 && redirected.link == link("/planned") && redirected.count == 3)
    }

    @Test func settingsFirstOpenPushesSectionChangesReplaceAndCloseReturnsExactly() {
        let initial = link("/transactions?search=a+b")
        var history = NativeNavigationHistory(initial: initial)
        history.openSettings(adminMode: true, hasUnsavedChanges: true)
        #expect(history.count == 2 && history.link.settingsSection == "general")
        history.openSettings(section: "backup", adminMode: true)
        #expect(history.count == 2 && history.link.settingsSection == "backup")
        history.openSettings(section: "bogus", adminMode: true)
        #expect(history.count == 2 && history.link.settingsSection == "general")
        history.closeSettings(adminMode: true)
        #expect(history.count == 2 && history.index == 0 && history.link == initial)
        // Returning with Forward is a direct-link-style close after the original window closed.
        history.request(.traverse(1), adminMode: true, hasUnsavedChanges: true)
        history.closeSettings(adminMode: true)
        #expect(history.index == 1 && history.count == 2 && history.link.settingsSection == nil)
    }

    @Test func settingsDirectLinkClosesByReplacementAndKeepsTheReport() {
        var history = NativeNavigationHistory(
            initial: link("/tax?year=2024&settings=backup&settings=about&export=pdf&q=a+b"))
        history.openSettings(section: "about", adminMode: true)
        #expect(history.count == 1)
        history.closeSettings(adminMode: true)
        #expect(history.count == 1 && history.link == link("/tax?year=2024&export=pdf&q=a+b"))
        #expect(history.link.showsReport)
    }

    @Test func reportAndSettingsChangesDoNotConsumeAnotherEntryOrDropDrafts() {
        let initial = link("/tax?year=2024")
        var history = NativeNavigationHistory(initial: initial)
        history.openSettings(adminMode: true)
        var report = history.link
        report.showsReport = true
        #expect(history.request(.replace(report), adminMode: true, hasUnsavedChanges: true) == .committed(report))
        var closed = history.link
        closed.showsReport = false
        history.request(.replace(closed), adminMode: true, hasUnsavedChanges: true)
        #expect(history.count == 2 && history.destination == .tax(year: 2024))
        history.closeSettings(adminMode: true)
        #expect(history.index == 0 && history.link == initial)
    }

    @Test func entriesKeepTheirIdentityAndOnlyTraversalCountsAsBackOrForward() {
        var history = NativeNavigationHistory(initial: link("/transactions?search=a"))
        let first = history.entryID
        history.request(.replace(link("/transactions?search=b")), adminMode: false, hasUnsavedChanges: false)
        #expect(history.entryID == first && !history.lastCommitWasTraversal)
        history.request(.push(link("/planned")), adminMode: false, hasUnsavedChanges: false)
        #expect(history.entryID != first && !history.lastCommitWasTraversal)
        #expect(history.previousDestination == .transactions(.init(search: "b")))
        history.request(.traverse(-1), adminMode: false, hasUnsavedChanges: false)
        #expect(history.entryID == first && history.lastCommitWasTraversal)
        #expect(history.previousDestination == nil)
        history.request(.push(link("/accounts")), adminMode: false, hasUnsavedChanges: false)
        #expect(!history.lastCommitWasTraversal)
    }
}

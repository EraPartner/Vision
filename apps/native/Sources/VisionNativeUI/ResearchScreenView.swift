import SwiftUI
import VisionNativeCore

/// One route owner handles connectivity and visits; the child screens own their polling cadence.
struct ResearchScreenView: View {
    let screens: ResearchScreens
    let shell: NativeShellModel
    let screen: NativeScreen
    @State private var connectivity = PortfolioConnectivity()
    @State private var visible = false

    private var visitKey: String {
        DestinationURL.encode(shell.destination) + "|" + String(shell.settingsRevision) + "|" + String(screens.isOnline)
    }

    var body: some View {
        content
            .task(id: visitKey) {
                let destination = shell.destination
                guard destination.screen == screen else { return }
                screens.configure(settings: shell.settings)
                await screens.didAppear(destination)
            }
            .onAppear {
                visible = true
                connectivity.start { if visible { screens.isOnline = $0 } }
                if screen == .researchMarketLookup {
                    shell.setLeaveGuard(
                        NativeLeaveGuard(
                            id: screen.path, hasUnsavedChanges: { screens.lookup.action.isDirty },
                            discard: { screens.lookup.action.discardDrafts() }))
                }
            }
            .onDisappear {
                visible = false
                connectivity.stop()
                guard !shell.isTemporarilyCovered(screen.path) else { return }
                screens.didDisappear(screen: screen)
                if screen == .researchMarketLookup { shell.removeLeaveGuard(id: screen.path) }
            }
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .researchHome:
            ResearchHomeView(model: screens.home, shell: shell)
        case .researchMarkets:
            ResearchMarketsView(model: screens.markets, shell: shell)
        case .researchMarketLookup:
            ResearchMarketLookupView(model: screens.lookup, watchlistAdd: screens.watchlistAdd, shell: shell)
        case .researchWatchlist:
            ResearchWatchlistView(model: screens.watchlist, shell: shell)
        case .researchCompare:
            ResearchCompareView(model: screens.compare, shell: shell)
        default:  // lint:allow switch-default this view is only made for the five research screens above
            EmptyView()
        }
    }
}

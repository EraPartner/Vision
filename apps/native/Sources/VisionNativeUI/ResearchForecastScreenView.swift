import SwiftUI
import VisionNativeCore

struct ResearchForecastScreenView: View {
    let screens: ResearchForecastScreens
    let shell: NativeShellModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    private let path = "/research/forecast"

    private var visitKey: String {
        DestinationURL.encode(shell.destination) + "|" + String(shell.settingsRevision)
    }

    var body: some View {
        ResearchForecastView(model: screens.model, shell: shell)
            .task(id: visitKey) {
                guard shell.destination.screen == .researchForecast else { return }
                screens.configure(settings: shell.settings)
                await screens.didAppear()
            }
            .onAppear { visible = true }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, visible, shell.destination.screen == .researchForecast else { return }
                EventTask.start {
                    guard visible, shell.destination.screen == .researchForecast else { return }
                    screens.configure(settings: shell.settings)
                    await screens.load()
                }
            }
            .onDisappear {
                visible = false
                if !shell.isTemporarilyCovered(path) { screens.didDisappear() }
            }
    }
}

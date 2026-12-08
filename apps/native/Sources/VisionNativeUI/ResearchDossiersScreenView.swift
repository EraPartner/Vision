import SwiftUI
import VisionNativeCore

struct ResearchDossiersScreenView: View {
    let model: ResearchDossiersModel
    let shell: NativeShellModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var connectivity = PortfolioConnectivity()
    @State private var visible = false
    private let path = "/research/dossiers"

    private var visitKey: String {
        DestinationURL.encode(shell.destination) + "|" + String(shell.settingsRevision) + "|" + String(model.isOnline)
    }

    var body: some View {
        ResearchDossiersView(model: model, shell: shell)
            .task(id: visitKey) {
                guard shell.destination.screen == .researchDossiers else { return }
                model.configure(settings: shell.settings)
                await model.didAppear()
            }
            .onAppear {
                visible = true
                connectivity.start { if visible { model.isOnline = $0 } }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, visible, shell.destination.screen == .researchDossiers else { return }
                Task {
                    guard visible, shell.destination.screen == .researchDossiers else { return }
                    model.configure(settings: shell.settings)
                    await model.load()
                }
            }
            .onDisappear {
                visible = false
                connectivity.stop()
                if !shell.isTemporarilyCovered(path) { model.didDisappear() }
            }
    }
}

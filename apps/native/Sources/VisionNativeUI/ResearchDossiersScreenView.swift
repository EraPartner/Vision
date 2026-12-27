import SwiftUI
import VisionNativeCore

struct ResearchDossiersScreenView: View {
    let model: ResearchDossiersModel
    let shell: NativeShellModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    private let path = "/research/dossiers"

    private var visitKey: String {
        DestinationURL.encode(shell.destination) + "|" + String(shell.settingsRevision)
    }

    var body: some View {
        ResearchDossiersView(model: model, shell: shell)
            .task(id: visitKey) {
                guard shell.destination.screen == .researchDossiers else { return }
                model.configure(settings: shell.settings)
                await model.didAppear()
            }
            .onAppear { visible = true }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, visible, shell.destination.screen == .researchDossiers else { return }
                EventTask.start {
                    guard visible, shell.destination.screen == .researchDossiers else { return }
                    model.configure(settings: shell.settings)
                    await model.load()
                }
            }
            .onDisappear {
                visible = false
                if !shell.isTemporarilyCovered(path) { model.didDisappear() }
            }
    }
}

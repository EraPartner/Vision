import SwiftUI
import VisionNativeCore

struct ResearchChartBuilderScreenView: View {
    let model: ResearchChartBuilderModel
    let shell: NativeShellModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var connectivity = PortfolioConnectivity()
    @State private var visible = false
    private let path = NativeScreen.researchChartBuilder.path

    private var visitKey: String { DestinationURL.encode(shell.destination) + "|" + String(model.isOnline) }

    /// The share link the destination carries, while the builder shows.
    private var shown: (isShown: Bool, sharedChart: String?) {
        guard case .researchChartBuilder(let shared) = shell.destination else { return (false, nil) }
        return (true, shared)
    }

    var body: some View {
        ResearchChartBuilderView(model: model, shell: shell)
            .task(id: visitKey) {
                let current = shown
                guard current.isShown else { return }
                await model.load(sharedChart: current.sharedChart)
            }
            .onAppear {
                visible = true
                connectivity.start { if visible { model.isOnline = $0 } }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, visible, shown.isShown else { return }
                EventTask.start {
                    guard visible, shown.isShown else { return }
                    await model.load(sharedChart: shown.sharedChart)
                }
            }
            .onDisappear {
                visible = false
                connectivity.stop()
                if !shell.isTemporarilyCovered(path) { model.didDisappear() }
            }
    }
}

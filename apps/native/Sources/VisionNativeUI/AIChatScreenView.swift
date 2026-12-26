import SwiftUI
import VisionNativeCore

struct AIChatScreenView: View {
    let screens: AIChatScreens
    let shell: NativeShellModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var connectivity = PortfolioConnectivity()
    @State private var visible = false
    private let path = AIChatScreens.path

    private var visitKey: String {
        DestinationURL.encode(shell.destination) + "|" + String(shell.settingsRevision) + "|" + String(screens.isOnline)
            + "|" + shell.strings.language.rawValue
    }
    private var currentSettings: NativeAppSettings {
        var settings = shell.settings
        // The source Investigation uses useLanguage, including an immediate language change
        // before the debounced app_settings save is acknowledged.
        settings.language = AppLanguage(rawValue: shell.strings.language.rawValue)
        return settings
    }
    private var pollKey: String {
        String(visible) + "|" + String(describing: scenePhase) + "|" + String(screens.chat.statusPollInterval ?? -1)
    }
    private var canPoll: Bool {
        visible && scenePhase == .active && isShown && !UserPresence.shared.isAway
    }

    /// The shell shows the chat page.
    private var isShown: Bool {
        guard case .aiChat = shell.destination else { return false }
        return true
    }

    var body: some View {
        AIChatView(model: screens.chat, investigation: screens.investigation, shell: shell)
            .task(id: visitKey) {
                let destination = shell.destination
                guard case .aiChat = destination else { return }
                screens.configure(settings: currentSettings)
                await screens.didAppear(destination)
            }
            .task(id: pollKey) {
                while canPoll, let seconds = screens.chat.statusPollInterval {
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    guard canPoll, !Task.isCancelled else { return }
                    await screens.chat.pollStatus()
                }
            }
            // `document.visibilityState` of useModelResidency's re-warm tick.
            .onChange(of: scenePhase, initial: true) { _, phase in screens.chat.isForeground = phase == .active }
            .onAppear {
                visible = true
                shell.setLeaveGuard(screens.leaveGuard)
                connectivity.start { online in
                    guard visible else { return }
                    let reconnecting = !screens.isOnline && online
                    screens.isOnline = online
                    if reconnecting {
                        Task {
                            guard visible, isShown else { return }
                            await screens.refresh(shell.destination)
                        }
                    }
                }
            }
            .onDisappear {
                visible = false
                connectivity.stop()
                shell.removeLeaveGuard(id: path)
                if !shell.isTemporarilyCovered(path) { screens.didDisappear() }
            }
    }
}

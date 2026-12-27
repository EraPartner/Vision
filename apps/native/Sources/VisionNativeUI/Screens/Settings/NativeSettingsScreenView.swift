import SwiftUI
import VisionNativeCore

/// Section mounts retain app-lifetime preference writers while retiring only the
/// section's transient reads. The shell keeps the section shown.
struct NativeSettingsScreenView: View {
    let shell: NativeShellModel
    let model: NativeSettingsModel
    let ai: NativeSettingsAIModel
    let backup: NativeSettingsBackupModel
    let about: NativeSettingsAboutModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    /// The last section the shell reported: the window closes after the shell has cleared it, and
    /// the pane must not jump to General (or reload) meanwhile.
    @State private var lastSection = "general"
    /// The sections that read something when they open.
    private enum LoadedSection: String { case statistics, behavior, ai, backup }
    private var section: String { shell.settingsSection ?? lastSection }
    private var pollKey: String {
        section + "|" + String(visible) + "|"
            + String(describing: scenePhase) + "|" + String(ai.statusPollInterval ?? -1) + "|"
            + String(UserPresence.shared.isAway)
    }

    init(
        shell: NativeShellModel, model: NativeSettingsModel, ai: NativeSettingsAIModel,
        backup: NativeSettingsBackupModel, about: NativeSettingsAboutModel
    ) {
        self.shell = shell
        self.model = model
        self.ai = ai
        self.backup = backup
        self.about = about
    }

    var body: some View {
        NativeSettingsWindow(
            model: model, shell: shell, ai: ai, backup: backup, about: about, section: section,
            onSelectSection: shell.selectSettingsSection, onClose: shell.closeSettings,
            restartOnboarding: { await about.restartOnboarding() },
            resetPreferences: { await model.resetPreferences() }
        )
        .disabled(model.isSuspendedForRestore)
        .environment(\.nativeNoticeCenter, shell.notices)
        .overlay(alignment: .bottom) {
            if shell.isSettingsFrontmost { NativeNoticeHost(center: shell.notices, strings: shell.strings) }
        }
        .task(id: section) {
            await model.load()
            guard !Task.isCancelled else { return }
            switch LoadedSection(rawValue: section) {
            case .statistics: await model.loadOptions()
            case .behavior: await model.loadCategories()
            case .ai:
                ai.configure(appRaw: model.appRaw)
                await ai.load()
            case .backup: await backup.load()
            case nil: break
            }
        }
        .task(id: pollKey) {
            while visible, section == LoadedSection.ai.rawValue, scenePhase == .active, !UserPresence.shared.isAway,
                let seconds = ai.statusPollInterval
            {
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard !Task.isCancelled, visible, section == LoadedSection.ai.rawValue, scenePhase == .active,
                    !UserPresence.shared.isAway
                else { return }
                await ai.pollStatus()
            }
        }
        .onAppear {
            visible = true
            ai.isForeground = scenePhase == .active
        }
        .onChange(of: shell.settingsSection, initial: true) { _, next in if let next { lastSection = next } }
        .onChange(of: section) { old, new in
            let (left, entered) = (LoadedSection(rawValue: old), LoadedSection(rawValue: new))
            if left == .ai, entered != .ai { ai.didDisappear { model.setAppValue("analysisBenchmark", $0) } }
            if left == .backup, entered != .backup { backup.didDisappear() }
        }
        .onChange(of: model.appRaw) { _, raw in ai.configure(appRaw: raw) }
        .onChange(of: scenePhase) { _, phase in ai.isForeground = phase == .active }
        .onDisappear {
            visible = false
            ai.didDisappear { model.setAppValue("analysisBenchmark", $0) }
            backup.didDisappear()
        }
    }
}

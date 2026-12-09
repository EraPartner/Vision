import SwiftUI
import VisionNativeCore

struct NativeSettingsBackupView: View {
    @Bindable var model: NativeSettingsBackupModel
    let shell: NativeShellModel
    @State private var confirmingRestore = false
    @Environment(\.visionTheme) private var theme
    init(model: NativeSettingsBackupModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    var body: some View {
        NativeSettingsSection(title: strings.t(.settingsTabBackup)) {
            if !model.isAvailable {
                NativeSettingsGroup {
                    VStack(spacing: 4) {
                        Text(strings.t(.settingsBackupElectronOnly))
                        Text(strings.t(.settingsBackupDescription)).font(.caption).foregroundStyle(
                            theme.secondaryLabel)
                    }.frame(maxWidth: .infinity).padding(24)
                }
            } else {
                backupGroup
                passphraseGroup
                restoreGroup
            }
        }
        // The web `useConfirmDialog` AlertDialog: description plus the file name in mono.
        .sheet(isPresented: $confirmingRestore) {
            NativeSettingsConfirmSheet(
                title: strings.t(.settingsRestoreConfirmTitle),
                message: strings.t(.settingsRestoreConfirmDesc),
                detail: model.pendingConfirmationFile.map { URL(fileURLWithPath: $0).lastPathComponent },
                confirmLabel: strings.t(.settingsRestoreConfirmButton),
                cancelLabel: strings.t(.settingsRestoreCancelButton),
                onConfirm: {
                    confirmingRestore = false
                    Task { await model.confirmRestore() }
                },
                onCancel: {
                    confirmingRestore = false
                    model.cancelRestoreConfirmation()
                })
        }
        .sheet(
            isPresented: Binding(
                get: { model.restorePassphrasePresented }, set: { if !$0 { model.cancelRestorePassphrase() } })
        ) {
            NativeSettingsBackupPassphraseSheet(model: model, shell: shell)
        }
        .overlay(alignment: .bottom) {
            if !model.usesExternalNotices {
                NativeSettingsBackupNotices(notices: model.notices, strings: strings, clear: model.clearNotice)
            }
        }
    }
    private var backupGroup: some View {
        NativeSettingsGroup(
            title: strings.t(.settingsBackupTitle), description: strings.t(.settingsBackupDescription)
        ) {
            NativeSettingsRow(
                title: strings.t(.settingsBackupDirectory), description: strings.t(.settingsBackupDirectoryHint),
                stacked: true
            ) {
                HStack {
                    Text(model.backupDir.isEmpty ? strings.t(.settingsBackupNotConfigured) : model.backupDir)
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading).help(model.backupDir)
                        .padding(.horizontal, 10).frame(minHeight: 30)
                        .background(
                            Color(token: theme.palette.background, opacity: 0.8),
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                                .strokeBorder(Color(token: theme.palette.input, opacity: 0.7), lineWidth: 1))
                    Button {
                        Task { await model.browseDirectory() }
                    } label: {
                        Label(
                            strings.t(model.backupDir.isEmpty ? "settings.backup.browse" : "settings.backup.change"),
                            systemImage: "folder")
                    }.buttonStyle(.visionOutline).disabled(model.backupLoading)
                }
            }
            Divider()
            NativeSettingsRow(
                title: strings.t(.settingsBackupBackupOnQuit),
                description: strings.t(.settingsBackupBackupOnQuitHint)
            ) {
                Toggle(
                    strings.t(.settingsBackupBackupOnQuit),
                    isOn: Binding(get: { model.backupOnQuit }, set: { value in model.setBackupOnQuit(value) })
                )
                .labelsHidden().toggleStyle(.visionSwitchLabelless).disabled(model.backupDir.isEmpty)
            }
            Divider()
            NativeSettingsRow(
                title: strings.t(.settingsBackupRunNow), description: strings.t(.settingsBackupFormatNote)
            ) {
                Button {
                    Task { await model.runBackup() }
                } label: {
                    HStack {
                        if model.backupRunning { ProgressView().controlSize(.small) }
                        Text(strings.t(model.backupRunning ? "settings.backup.running" : "settings.backup.runNow"))
                    }
                }.buttonStyle(.visionOutline).disabled(model.backupRunning || model.backupDir.isEmpty)
            }
        }
    }
    private var passphraseGroup: some View {
        NativeSettingsGroup(
            title: strings.t(.settingsBackupPassphraseTitle),
            description: strings.t(.settingsBackupPassphraseDescription)
        ) {
            NativeSettingsRow(
                title: strings.t(.settingsBackupPassphraseLabel), description: strings.t(model.passphraseStatusKey),
                stacked: true
            ) {
                HStack {
                    SecureField(strings.t(.settingsBackupPassphrasePlaceholder), text: $model.backupPassphrase)
                        .textFieldStyle(.vision)
                        .accessibilityLabel(strings.t(.settingsBackupPassphraseLabel))
                    Button {
                        Task { await model.savePassphrase() }
                    } label: {
                        HStack {
                            if model.savingBackupPassphrase { ProgressView().controlSize(.small) }
                            Text(strings.t(.settingsBackupPassphraseSave))
                        }
                    }.buttonStyle(.visionOutline)
                    Button(strings.t(.settingsBackupPassphraseClear)) { Task { await model.clearPassphrase() } }
                        .buttonStyle(NativeSettingsGhostButtonStyle())
                }.disabled(model.passphraseControlsDisabled)
                if model.encryptionStatus?.secureStorageAvailable != true {
                    Text(strings.t(.settingsBackupPassphraseUnavailable)).font(.caption).foregroundStyle(
                        theme.destructive)
                }
            }
            if model.showsReminder {
                Divider()
                NativeSettingsRow(
                    title: strings.t(.settingsBackupPassphraseReminderTitle),
                    description: strings.t(.settingsBackupPassphraseReminderDesc)
                ) {
                    Button(strings.t(.settingsBackupPassphraseBannerDismiss)) {
                        Task { await model.dismissReminder() }
                    }.buttonStyle(NativeSettingsGhostButtonStyle())
                }
            }
        }
    }
    private var restoreGroup: some View {
        NativeSettingsGroup(
            title: strings.t(.settingsRestoreTitle), description: strings.t(.settingsRestoreDescription)
        ) {
            NativeSettingsRow(title: strings.t(.settingsRestoreSelectFile), stacked: true) {
                HStack {
                    Text(
                        model.restoreFile.isEmpty
                            ? strings.t(.settingsRestoreNoFile)
                            : URL(fileURLWithPath: model.restoreFile).lastPathComponent
                    )
                    .font(.system(.callout, design: .monospaced)).lineLimit(1).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).help(model.restoreFile)
                    .padding(.horizontal, 10).frame(minHeight: 30)
                    .background(
                        Color(token: theme.palette.background, opacity: 0.8),
                        in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                            .strokeBorder(Color(token: theme.palette.input, opacity: 0.7), lineWidth: 1))
                    Button {
                        Task { await model.selectRestoreFile() }
                    } label: {
                        Label(strings.t(.settingsRestoreSelectFile), systemImage: "folder")
                    }
                    .buttonStyle(.visionOutline).disabled(model.restoreRunning)
                }
            }
            Divider()
            NativeSettingsRow(
                title: strings.t(.settingsRestoreRunNow), description: strings.t(.settingsRestoreWarning),
                destructive: true
            ) {
                Button(role: .destructive) {
                    model.requestRestoreConfirmation()
                    confirmingRestore = model.pendingConfirmationFile != nil
                } label: {
                    HStack {
                        if model.restoreRunning { ProgressView().controlSize(.small) }
                        Text(strings.t(model.restoreRunning ? "settings.restore.running" : "settings.restore.runNow"))
                    }
                }.buttonStyle(.visionPrimary).disabled(model.restoreRunning || model.restoreFile.isEmpty)
            }
        }
    }
}

struct NativeSettingsBackupNotices: View {
    let notices: [ScreenNotice]
    let strings: any Localizing
    let clear: (Int) -> Void
    var body: some View {
        VStack(spacing: 8) {
            ForEach(notices) { notice in
                NoticeBanner(
                    notice: .init(
                        id: notice.id, kind: notice.kind, key: notice.key, variables: notice.variables,
                        detail: NativeSettingsBackupNotice.detail(notice, strings: strings)), strings: strings,
                    clear: { _ in }
                )
                .task(id: notice.id) {
                    do {
                        try await Task.sleep(for: NativeSettingsBackupNotice.duration(notice))
                        clear(notice.id)
                    } catch {}
                }
            }
        }
    }
}

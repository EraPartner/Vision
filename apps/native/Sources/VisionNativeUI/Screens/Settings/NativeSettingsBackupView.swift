import SwiftUI
import VisionNativeCore

struct NativeSettingsBackupView: View {
    @Bindable var model: NativeSettingsBackupModel
    let shell: NativeShellModel
    @State private var confirmingRestore = false
    @State private var verifyRequest: UUID?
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
                        Text(strings.t(.settingsBackupDescription)).font(.visionCaption).foregroundStyle(
                            theme.secondaryLabel)
                    }.frame(maxWidth: .infinity).padding(24)
                }
            } else {
                backupGroup
                passphraseGroup
                restoreGroup
            }
        }
        .visionConfirmationDialog(
            title: strings.t(.settingsRestoreConfirmTitle),
            message: VisionAlertContent.message(
                strings.t(.settingsRestoreConfirmDesc), file: model.pendingConfirmationFile),
            isPresented: $confirmingRestore
        ) {
            VisionDialogAction(strings.t(.settingsRestoreCancelButton), role: .cancel) {
                model.cancelRestoreConfirmation()
            }
            VisionDialogAction(strings.t(.settingsRestoreConfirmButton), role: .destructive) {
                EventTask.start { await model.confirmRestore() }
            }
        }
        .visionConfirmationDialog(
            title: strings.t(.settingsBackupPassphraseClearConfirmTitle),
            message: strings.t(.settingsBackupPassphraseClearConfirmDescription),
            isPresented: $model.isClearPassphrasePresented
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.isClearPassphrasePresented = false }
            VisionDialogAction(strings.t(.settingsBackupPassphraseClear), role: .destructive) {
                model.isClearPassphrasePresented = false
                Task { await model.clearPassphrase() }  // lint:allow fire-and-forget-task the model posts the result
            }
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
                    if model.backupDir.isEmpty {
                        Text(strings.t(.settingsBackupNotConfigured)).foregroundStyle(theme.secondaryLabel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        DisclosureGroup {
                            Text(verbatim: model.backupDir).font(.visionCaption.monospaced()).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Label(URL(fileURLWithPath: model.backupDir).lastPathComponent, systemImage: "folder")
                                .lineLimit(2).truncationMode(.middle)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        EventTask.start { await model.browseDirectory() }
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
                title: strings.t(.settingsBackupBackupDaily),
                description: strings.t(.settingsBackupBackupDailyHint)
            ) {
                Toggle(
                    strings.t(.settingsBackupBackupDaily),
                    isOn: Binding(get: { model.backupDaily }, set: { value in model.setBackupDaily(value) })
                )
                .labelsHidden().toggleStyle(.visionSwitchLabelless).disabled(model.backupDir.isEmpty)
            }
            Divider()
            NativeSettingsRow(
                title: strings.t(.settingsBackupRunNow), description: strings.t(.settingsBackupFormatNote)
            ) {
                Button {
                    EventTask.start { await model.runBackup() }
                } label: {
                    HStack {
                        if model.backupRunning { ProgressView().controlSize(.small) }
                        Text(strings.t(model.backupRunning ? "settings.backup.running" : "settings.backup.runNow"))
                    }
                }.buttonStyle(.visionOutline).disabled(model.backupRunning || model.backupDir.isEmpty)
            }
            if let history = model.history {
                backupHistory(history)
            } else {
                if let failure = model.lastManualFailure {
                    Label(strings.t(.settingsBackupSessionFailure, ["time": backupTime(failure)]),
                        systemImage: "exclamationmark.triangle")
                        .font(.visionCallout).foregroundStyle(theme.destructive)
                }
                if let success = model.lastManualSuccess {
                    Label(strings.t(.settingsBackupSessionSuccess, ["time": backupTime(success)]),
                        systemImage: "clock")
                        .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }

    private func backupHistory(_ history: BackupHistory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if history.unsaved {
                Label(strings.t(.settingsBackupHistoryUnsaved), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(theme.destructive)
            }
            if let failure = history.failure {
                Label(strings.t(.settingsBackupHistoryFailure, ["time": backupTime(failure)]),
                    systemImage: "exclamationmark.triangle").foregroundStyle(theme.destructive)
            }
            if let file = history.file {
                Text(strings.t(.settingsBackupHistorySuccess, ["time": backupTime(file.completed)]))
                    .foregroundStyle(theme.foreground)
                Text(verbatim: file.name).textSelection(.enabled).font(.visionCaption.monospaced())
                HStack {
                    Label(
                        file.encrypted ? strings.t(.settingsBackupHistoryEncrypted) : strings.t(.settingsBackupHistoryPlain),
                        systemImage: file.encrypted ? "lock" : "lock.open")
                    if let bytes = file.bytes {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file))
                    }
                }
                switch history.verification {
                case .matched(let date):
                    Label(strings.t(.settingsBackupHistoryVerified, ["time": backupTime(date)]),
                        systemImage: "checkmark.circle")
                case .changed:
                    Text(strings.t(.settingsBackupHistoryChanged)).foregroundStyle(theme.destructive)
                case .unavailable:
                    Text(strings.t(.settingsBackupHistoryUnavailable)).foregroundStyle(theme.destructive)
                case nil:
                    Text(strings.t(.settingsBackupHistoryPending))
                }
                if file.bytes != nil {
                    Button { verifyRequest = UUID() } label: {
                        HStack {
                            if model.checkingFile { ProgressView().controlSize(.small) }
                            Text(strings.t(.settingsBackupHistoryVerify))
                        }
                    }
                    .buttonStyle(.visionOutline)
                    .disabled(model.checkingFile || model.backupRunning)
                    .task(id: verifyRequest) {
                        guard verifyRequest != nil else { return }
                        let request = verifyRequest
                        await model.refreshHistory(verify: true)
                        if verifyRequest == request { verifyRequest = nil }
                    }
                }
            } else if history.failure == nil {
                Text(strings.t(.settingsBackupHistoryEmpty))
            }
        }
        .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
        .fixedSize(horizontal: false, vertical: true)
    }
    private func backupTime(_ date: Date) -> String {
        VisionFormat.appDate(date, format: shell.settings.dateFormat) + " "
            + VisionFormat.time(date, locale: shell.settings.numberFormat.locale, timeZone: .current)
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
                        EventTask.start { await model.savePassphrase() }
                    } label: {
                        HStack {
                            if model.savingBackupPassphrase { ProgressView().controlSize(.small) }
                            Text(strings.t(.settingsBackupPassphraseSave))
                        }
                    }.buttonStyle(.visionOutline)
                    Button(strings.t(.settingsBackupPassphraseClear)) { model.requestClearPassphrase() }
                        .buttonStyle(NativeSettingsGhostButtonStyle())
                        .disabled(!model.canClearPassphrase)
                }.disabled(model.passphraseControlsDisabled)
                if model.encryptionStatus?.secureStorageAvailable != true {
                    Text(strings.t(.settingsBackupPassphraseUnavailable)).font(.visionCaption).foregroundStyle(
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
                        EventTask.start { await model.dismissReminder() }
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
                    .font(.visionCallout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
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
                        EventTask.start { await model.selectRestoreFile() }
                    } label: {
                        Label(strings.t(.settingsRestoreSelectFile), systemImage: "folder")
                    }
                    .buttonStyle(.visionOutline).disabled(model.restoreRunning)
                }
            }
            Divider()
            Label(strings.t(.settingsRestoreWarning), systemImage: "exclamationmark.triangle")
                .foregroundStyle(theme.warning).font(.visionCallout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            NativeSettingsRow(
                title: strings.t(.settingsRestoreRunNow), description: nil,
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
                    } catch {}  // lint:allow discarded-error the banner went away before its time was up
                }
            }
        }
    }
}

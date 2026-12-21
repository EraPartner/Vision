import SwiftUI
import VisionNativeCore

struct NativeSettingsAboutView: View {
    let model: NativeSettingsAboutModel
    let shell: NativeShellModel
    @Binding var adminMode: Bool
    let preferencesLoaded: Bool
    let restartOnboarding: @MainActor () async -> Void
    let resetPreferences: @MainActor () async -> Void
    @State private var confirmingReset = false
    @Environment(\.visionTheme) private var theme
    init(
        model: NativeSettingsAboutModel, shell: NativeShellModel, adminMode: Binding<Bool>,
        preferencesLoaded: Bool = true, restartOnboarding: @escaping @MainActor () async -> Void,
        resetPreferences: @escaping @MainActor () async -> Void
    ) {
        self.model = model
        self.shell = shell
        _adminMode = adminMode
        self.preferencesLoaded = preferencesLoaded
        self.restartOnboarding = restartOnboarding
        self.resetPreferences = resetPreferences
    }
    private var strings: any Localizing { shell.strings }

    /// The web AboutSection "Updates" group: the status row, then Check for updates with the
    /// install button while a newer release exists.
    private func updatesGroup(_ updates: NativeUpdateModel) -> some View {
        NativeSettingsGroup(
            title: strings.t(.settingsAppUpdates), description: strings.t(.settingsAppUpdatesHintElectron)
        ) {
            if let status = updates.status {
                updateStatusRow(status)
                Divider()
            }
            NativeSettingsRow(title: strings.t(.settingsAppCheckForUpdates), description: applyPhaseText(updates)) {
                HStack(spacing: 8) {
                    Button {
                        Task { await updates.checkNow() }
                    } label: {
                        HStack(spacing: 6) {
                            if updates.isChecking { ProgressView().controlSize(.small) }
                            Text(strings.t(.settingsAppCheckForUpdates))
                        }
                    }
                    .buttonStyle(.visionOutline).disabled(updates.isChecking || updates.isApplying)
                    if let status = updates.status, !status.upToDate {
                        Button {
                            Task { await updates.apply() }
                        } label: {
                            HStack(spacing: 6) {
                                if updates.isApplying { ProgressView().controlSize(.small) }
                                Text(installLabel(updates))
                            }
                        }
                        .buttonStyle(.visionPrimary).disabled(updates.isApplying || updates.isChecking)
                    }
                }
            }
        }
    }

    private func updateStatusRow(_ status: NativeUpdateStatus) -> some View {
        let current = status.currentVersion.isEmpty ? nil : status.currentVersion
        let title =
            status.upToDate
            ? strings.t(.settingsAppRunningLatest) + (current.map { " (\($0))" } ?? "") + "."
            : strings.t(.settingsAppVersionAvailable, ["version": status.latestVersion ?? ""])
                + (current.map { " (\(strings.t(.settingsAppCurrent)) \($0))" } ?? "") + "."
        let summary = status.releaseSummary
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.visionBody).foregroundStyle(status.upToDate ? theme.success : theme.warning)
                if !status.upToDate, let published = status.publishedAt, !published.isEmpty {
                    Text(
                        strings.t(.settingsAppReleased) + " "
                            + VisionFormat.appDate(published, format: shell.settings.dateFormat)
                    )
                    .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
                if !status.upToDate, !summary.isEmpty {
                    Text(summary).font(.visionFootnote).foregroundStyle(theme.secondaryLabel).lineLimit(2)
                }
                if let error = status.error, !error.isEmpty {
                    Text(error).font(.visionFootnote).foregroundStyle(theme.destructive)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Gated on the resolved URL, like the web's `safeHref`.
            if let url = status.releaseNotesURL {
                Button {
                    shell.updates?.openURL?(url)
                } label: {
                    Label(strings.t(.updateReleaseNotes), systemImage: "arrow.up.right")
                }
                .buttonStyle(.visionGhost)
                .accessibilityLabel(strings.t(.ariaOpenReleaseNotes))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
    }

    private func applyPhaseText(_ updates: NativeUpdateModel) -> String? {
        guard updates.isApplying else { return nil }
        switch updates.applyPhase {
        case .backingUp: return strings.t(.updateBackingUp)
        case .downloading: return strings.t(.updateDownloading)
        default: return strings.t(.settingsAppRestarting)
        }
    }

    private func installLabel(_ updates: NativeUpdateModel) -> String {
        if updates.applyPhase == .restarting { return strings.t(.settingsAppRestarting2) }
        return updates.isApplying ? strings.t(.updateInstalling) : strings.t(.settingsAppInstallUpdate)
    }
    var body: some View {
        NativeSettingsSection(title: strings.t(.settingsSectionAbout)) {
            NativeSettingsGroup {
                HStack(spacing: 16) {
                    // `VisionMark` (`h-8 w-8`) on the `bg-primary` 56 pt tile.
                    VisionBrandMark().fill(theme.primaryForeground).frame(width: 32, height: 32)
                        .frame(width: 56, height: 56).background(
                            theme.primary,
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                        ).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        // `APP_NAME` (lib/appIdentity.ts): the product name, not the bundle variant.
                        Text(verbatim: "Vision").font(.visionTitle1).accessibilityAddTraits(.isHeader)
                        Text(strings.t(.settingsAppVersion, ["version": model.version ?? "—"])).font(.visionBody)
                            .foregroundStyle(theme.secondaryLabel)
                        Text(strings.t(.settingsAppLicense, ["license": model.license])).font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        // The label, then the `ExternalLink` icon.
                        Link(destination: NativeSettingsAboutModel.repositoryURL) {
                            HStack(spacing: 6) {
                                Text(strings.t(.settingsAppSourceCode))
                                Image(systemName: "arrow.up.forward.square").imageScale(.small).accessibilityHidden(true)
                            }
                        }
                        Link(destination: NativeSettingsAboutModel.documentationURL) {
                            HStack(spacing: 6) {
                                Text(strings.t(.settingsAppDocumentation))
                                Image(systemName: "arrow.up.forward.square").imageScale(.small).accessibilityHidden(true)
                            }
                        }
                    }.buttonStyle(.visionOutline)
                }.padding(24)
            }
            if let updates = shell.updates { updatesGroup(updates) }
            NativeSettingsGroup {
                NativeSettingsRow(
                    title: strings.t(.settingsAppOnboardingWizard),
                    description: strings.t(.settingsAppOnboardingWizardHint)
                ) {
                    Button(strings.t(.settingsAppRestart)) { Task { await restartOnboarding() } }
                        .buttonStyle(.visionOutline).disabled(model.restartingOnboarding)
                }
            }
            NativeSettingsGroup {
                NativeSettingsRow(
                    title: strings.t(.settingsAppAdminMode), description: strings.t(.settingsAppAdminModeHint)
                ) {
                    Toggle(strings.t(.settingsAppAdminMode), isOn: $adminMode)
                        .labelsHidden().toggleStyle(.visionSwitchLabelless)
                        .disabled(!preferencesLoaded)
                }
            }
            NativeSettingsGroup(title: strings.t(.settingsAppReset)) {
                NativeSettingsRow(
                    title: strings.t(.settingsAppResetAll), description: strings.t(.settingsAppResetAllHint),
                    destructive: true
                ) {
                    // Web: `variant="outline"` with destructive text.
                    Button(strings.t(.settingsAppReset), role: .destructive) { confirmingReset = true }
                        .buttonStyle(.visionOutline).disabled(!preferencesLoaded)
                }
            }
        }
        // The web `useConfirmDialog` AlertDialog rather than a system alert.
        .sheet(isPresented: $confirmingReset) {
            NativeSettingsConfirmSheet(
                title: strings.t(.settingsAppResetAllConfirmTitle),
                message: strings.t(.settingsAppResetAllConfirmDesc),
                confirmLabel: strings.t(.settingsAppResetAllConfirmAction),
                cancelLabel: strings.t(.commonCancel),
                onConfirm: {
                    confirmingReset = false
                    Task { await resetPreferences() }
                },
                onCancel: { confirmingReset = false })
        }
        .overlay(alignment: .bottom) {
            if !model.usesExternalNotices {
                NativeSettingsBackupNotices(notices: model.notices, strings: strings, clear: model.clearNotice)
            }
        }
    }
}

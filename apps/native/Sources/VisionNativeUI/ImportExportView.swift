public import SwiftUI
public import VisionNativeCore

/// `/import` (apps/frontend/src/pages/ImportPage.tsx) in SwiftUI: the page header, the commit
/// receipt, the bank import card with its dropzone, bank source, custom CSV setup, detected
/// columns and progress, and Import history. Delete parser? and Roll back import? ask in
/// alerts; the screen's unsaved-work guard covers a chosen file and an unsaved parser edit.
/// The sidebar holds the export card and Setup and reference; below the wide breakpoint
/// (the web's `xl`) it moves under the main column.
public struct ImportExportView: View, Sendable {
    /// The width from which the sidebar sits beside the main column.
    nonisolated static let sidebarBreakpoint: CGFloat = 960
    nonisolated static let sidebarWidth: CGFloat = 360

    private let model: ImportsModel
    private let shell: NativeShellModel
    @State private var isWide = true
    @Environment(\.visionTheme) private var theme

    public init(model: ImportsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    public var body: some View {
        // ImportPage's `max-w-7xl mx-auto`.
        AdminPage(maxWidth: 1280) {
            VisionPageHeader(title: strings.t(.importPageTitle), subtitle: strings.t(.importPageSubtitle), symbol: symbol)
            if let receipt = model.commitReceipt {
                ImportCommitReceiptCard(receipt: receipt, strings: strings) {
                    shell.navigate(to: receipt.transactionsDestination(filterLabel: strings.t(.importPageImportedFilterLabel)))
                } dismiss: {
                    model.dismissCommitReceipt()
                }
            }
            if isWide {
                HStack(alignment: .top, spacing: 24) {
                    mainColumn
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    sidebar
                        .frame(width: Self.sidebarWidth, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    mainColumn
                    sidebar
                }
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= Self.sidebarBreakpoint
        } action: { wide in
            isWide = wide
        }
        .task { await model.appear() }
        .onAppear { shell.setLeaveGuard(model.leaveGuard) }
        .onDisappear {
            shell.removeLeaveGuard(id: ImportRoutes.path)
            model.disappear()
        }
        .onChange(of: model.navigationRequest) { _, url in
            guard let url else { return }
            shell.navigate(to: url)
            model.didHandleNavigation()
        }
        .overlay(alignment: .bottom) {
            ImportNoticeStack(center: model.importNotices, strings: strings) { route in shell.navigate(to: route) }
        }
        // `useConfirmDialog`, destructive. The buttons decide; the binding only reads.
        .visionAlert(
            title: strings.t(.importPageCustomParserDeleteTitle),
            message: strings.t(
                "importPage.customParser.deleteConfirm", ["name": model.pendingParserDelete?.name ?? ""]),
            isPresented: Binding(get: { model.pendingParserDelete != nil }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelParserDelete() }
            VisionDialogAction(strings.t(.importPageCustomParserDelete), role: .destructive) {
                EventTask.start { await model.confirmParserDelete() }
            }
        }
        .visionAlert(
            title: strings.t(.importHistoryRollbackTitle),
            message: model.pendingRollback.map { batch in
                strings.t(
                    "importHistory.rollbackDesc",
                    ["n": String(batch.transactionsRemaining), "file": batch.title(strings)])
            },
            isPresented: Binding(get: { model.pendingRollback != nil }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelRollback() }
            VisionDialogAction(strings.t(.importHistoryRollbackConfirm), role: .destructive) {
                EventTask.start { await model.confirmRollback(strings: strings) }
            }
        }
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 24) {
            ImportBankCard(model: model, strings: strings)
            ImportHistoryCard(model: model, strings: strings) { batchId in
                shell.navigate(to: ImportRoutes.reviewPath(batchId))
            }
        }
    }

    /// The `aside`: the export card, then Setup and reference.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 24) {
            ImportExportCard(model: model.export, settings: shell.settings, strings: strings)
            ImportSetupReferenceCard(model: model, strings: strings)
        }
    }

    private var symbol: String {
        NavigationRegistry.matchItem(path: ImportRoutes.path)?.symbol ?? "square.and.arrow.down"
    }
}

/// The commit receipt (`role="status"`): Import complete, the imported count, duplicates and
/// errors, Show imported transactions and the dismiss button.
struct ImportCommitReceiptCard: View {
    let receipt: ImportCommitReceipt
    let strings: any Localizing
    let showImported: () -> Void
    let dismiss: () -> Void
    @Environment(\.visionTheme) var theme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(theme.success)
                .symbolEffect(.bounce, value: receipt)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(strings.t(.importPageCommitReceiptTitle))
                    .font(Font.visionTitle3)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    RollingNumber(value: String(receipt.imported))
                        .fontWeight(.semibold)
                        .foregroundStyle(theme.foreground)
                    Text(strings.tc("importPage.commitReceiptImported", receipt.imported))
                        .foregroundStyle(theme.secondaryLabel)
                }
                Text(
                    verbatim: strings.tc("importPage.commitReceiptDuplicates", receipt.duplicates) + " · "
                        + strings.tc("importPage.commitReceiptErrors", receipt.errors)
                )
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                if receipt.imported > 0 {
                    Button(action: showImported) {
                        Label(strings.tc("importPage.showImported", receipt.imported), systemImage: "arrow.right")
                            .labelStyle(TrailingIconLabelStyle())
                    }
                    .buttonStyle(.visionOutline)
                    .controlSize(.small)
                    .padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.vision(.ghost, size: .iconSm))
            .accessibilityLabel(strings.t(.importPageDismissCommitReceipt))
            .help(strings.t(.importPageDismissCommitReceipt))
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous).fill(theme.success.opacity(0.05))
        )
        .visionCardBackground()
        .accessibilityElement(children: .contain)
    }
}

/// A label with its icon after the title, like the web's trailing arrow.
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

/// `TransactionImportCard`: the file, then the bank, then (for a custom or saved setup) the
/// column mapping; the footer names what is still missing and holds Import and Cancel.
struct ImportBankCard: View {
    let model: ImportsModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    var body: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(strings.t(.importPageCsvImport))
                        .font(.visionCardTitle)
                        .accessibilityAddTraits(.isHeader)
                    Text(strings.t(.importPageCsvImportDesc))
                        .font(.visionBody)
                        .foregroundStyle(theme.secondaryLabel)
                }
                CSVDropzone(
                    file: model.file, label: strings.t(.importPageCsvFile), strings: strings,
                    choose: { model.chooseFile($0) }, unreadable: { model.fileUnreadable($0) },
                    remove: { model.removeFile() })
                bankSource
                if model.isCustomLike {
                    ImportCustomSetup(model: model, strings: strings)
                }
                ImportHeadersPanel(model: model, strings: strings)
                progressPanel
                footer
            }
        }
    }

    // MARK: Bank source

    /// Sentinel tags of the disabled Loading and No banks items.
    private static let loadingTag = ImportSource.adapter("\u{0}loading")
    private static let noneTag = ImportSource.adapter("\u{0}none")

    /// The Select items: Detect automatically, banks, saved parsers, then Other (custom), with the
    /// disabled Loading and No banks rows.
    private var bankSourceEntries: [VisionSelectEntry<ImportSource>] {
        var entries: [VisionSelectEntry<ImportSource>] = [
            .option(VisionSelectOption(value: .auto, title: strings.t(.importPageAutoDetect)))
        ]
        if model.isLoadingAdapters {
            entries.append(
                .option(VisionSelectOption(value: Self.loadingTag, title: strings.t(.importPageLoading), isDisabled: true)))
        } else if let adapters = model.adapters, !adapters.isEmpty {
            for adapter in adapters {
                entries.append(.option(VisionSelectOption(value: .adapter(adapter.key), title: adapter.name)))
            }
        } else {
            entries.append(
                .option(VisionSelectOption(value: Self.noneTag, title: strings.t(.importPageNoParsers), isDisabled: true)))
        }
        if let parsers = model.savedParsers, !parsers.isEmpty {
            entries.append(.separator)
            for parser in parsers {
                entries.append(.option(VisionSelectOption(value: .saved(parser.id), title: parser.name)))
            }
        }
        entries.append(.separator)
        entries.append(.option(VisionSelectOption(value: .custom, title: strings.t(.importPageCustomOther))))
        return entries
    }

    private var bankSource: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(.importPageBankSource))
                .font(.visionBody.weight(.medium))
            VisionSelect(
                selection: Binding(get: { model.selection }, set: { model.selectSource($0) }),
                entries: bankSourceEntries, placeholder: strings.t(.importPageBankSourcePlaceholder),
                accessibilityLabel: strings.t(.importPageBankSource), expands: true
            )
            if let status = model.detectionStatus(strings) {
                Text(status)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Text(strings.t(.importPageBankHint))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
        }
    }

    // MARK: Progress

    @ViewBuilder
    private var progressPanel: some View {
        if let progress = model.progress {
            if model.isImporting {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(progress.labelKey.map { strings.t($0) } ?? "")
                            .font(.visionBody.weight(.medium))
                            .foregroundStyle(theme.secondaryLabel)
                        Spacer()
                        Text(verbatim: "\(progress.percent)%")
                            .font(.visionBody.weight(.medium).monospacedDigit())
                    }
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(theme.primary)
                        .accessibilityLabel(progress.labelKey.map { strings.t($0) } ?? "")
                    if progress.showsCounts {
                        HStack(spacing: 16) {
                            Text(
                                strings.t(
                                    "importPage.rows", ["current": String(progress.current), "total": String(progress.total)])
                            )
                            .monospacedDigit()
                            .foregroundStyle(theme.secondaryLabel)
                            Text(strings.t(.importPageImported, ["n": String(progress.imported)]))
                                .foregroundStyle(theme.success)
                            Text(strings.t(.importPageDuplicates, ["n": String(progress.duplicates)]))
                                .foregroundStyle(theme.warning)
                            if progress.errors > 0 {
                                Text(strings.t(.importPageErrors, ["n": String(progress.errors)]))
                                    .foregroundStyle(theme.destructive)
                            }
                        }
                        .font(.visionFootnote)
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.foreground.opacity(0.04)))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else if progress.phase == .complete {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .symbolEffect(.bounce, value: progress)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.t(.importPageComplete)).font(.visionBody.weight(.medium))
                        Text(
                            strings.t(
                                "importPage.progressSummary",
                                [
                                    "imported": String(progress.imported), "duplicates": String(progress.duplicates),
                                    "errors": String(progress.errors),
                                ])
                        )
                        .font(.visionFootnote)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.success)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.success.opacity(0.1)))
                .accessibilityElement(children: .combine)
            } else if progress.phase == .error {
                HStack(spacing: 12) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .accessibilityHidden(true)
                    Text(strings.t(.importPageFailed)).font(.visionBody.weight(.medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.destructive)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.destructive.opacity(0.05)))
                .accessibilityElement(children: .combine)
                // `role="alert"`.
                .task(id: progress) { AccessibilityNotification.Announcement(strings.t(.importPageFailed)).post() }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 12) {
            Divider()
            HStack(spacing: 12) {
                Text(strings.t(model.hintKey ?? "importPage.hint.ready"))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.isImporting {
                    Button(strings.t(.importPageCancelBtn)) { model.cancelImport() }
                        .buttonStyle(.vision(.ghost, size: .default))
                        .disabled(model.isCancelling)
                }
                Button {
                    EventTask.start { await model.startImport() }
                } label: {
                    if model.isImporting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(strings.t(.importPageImportingBtn))
                        }
                    } else {
                        Label(strings.t(.importPageImportBtn), systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(.visionPrimary)
                .disabled(!model.canImport)
            }
        }
    }
}

public import SwiftUI
public import VisionNativeCore

public struct ResearchDossiersView: View, Sendable {
    @State private var confirmingCancel = false
    let model: ResearchDossiersModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    public init(model: ResearchDossiersModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var showsList: Bool {
        !model.items.isEmpty || model.selectedId != nil || model.listLoading
            || model.listError != nil
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.dossiersTitle), subtitle: strings.t(.dossiersSubtitle),
                    symbol: VisionPageSymbol.of("/research/dossiers", fallback: "book")
                ) {
                    Menu {
                        Button(strings.t(.dossiersExportAll), systemImage: "arrow.down.doc") {
                            EventTask.start { await model.exportAll() }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .visionMoreActionsMenu()
                    .accessibilityLabel(strings.t(.dossiersMenu))
                    if model.draft == nil || model.selectedId != nil {
                        Button(strings.t(.dossiersNew), systemImage: "plus") { model.requestNew() }
                            .buttonStyle(.visionPrimary)
                    } else {
                        Button(strings.t(.commonCancel)) {
                            if model.hasUnsavedChanges { confirmingCancel = true }
                            else { model.discardNewDraft() }
                        }
                        .buttonStyle(.visionOutline).disabled(model.busy)
                        .confirmationDialog(
                            strings.t(.dossiersDiscardChangesTitle), isPresented: $confirmingCancel, titleVisibility: .visible
                        ) {
                            Button(strings.t(.dossiersDiscardDraft), role: .destructive) { model.discardNewDraft() }
                        }
                    }
                }
                if let error = model.error {
                    ResearchDossierMessage(text: strings.t(error), kind: .error) {
                        if model.conflict && model.selectedId != nil {
                            Button(strings.t(.dossiersReloadLatest)) { model.requestReloadLatest() }
                                .buttonStyle(.vision(.outline, size: .sm))
                        }
                    }
                }
                if let notice = model.notice {
                    ResearchDossierMessage(
                        text: notice.detail ?? strings.t(notice.key, notice.variables), kind: notice.kind
                    ) {}
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        if showsList { list.frame(width: 260) }
                        editor.frame(minWidth: 470, maxWidth: .infinity)
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        if showsList { list }
                        editor
                    }
                }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        // An `AlertDialog`: the scrim does not dismiss it, the Cancel button answers Escape.
        .visionDialog(
            item: Binding(get: { model.pendingReview }, set: { if $0 == nil { model.cancelPendingReview() } }),
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0), dismissDisabled: true
        ) { review in
            ResearchDossierConfirmationView(model: model, review: review, shell: shell)
        }
    }
    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings.t(.dossiersList)).font(.headline).foregroundStyle(theme.secondaryLabel)
                .accessibilityAddTraits(.isHeader)
            if model.listLoading {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel(strings.t(.commonLoading))
            }
            if let error = model.listError {
                ResearchDossierMessage(text: strings.t(error), kind: .error) {
                    Button(strings.t(.commonRetry)) { EventTask.start { await model.retryList() } }
                        .buttonStyle(.vision(.outline, size: .sm))
                }
            }
            if !model.listLoading && model.listError == nil && model.items.isEmpty {
                ResearchCard {
                    // `EmptyState size="compact"` with the screen icon (`PAGE_ICONS["/research/dossiers"]`).
                    VisionEmptyState(
                        symbol: VisionPageSymbol.of("/research/dossiers", fallback: "book"),
                        title: strings.t(.dossiersEmpty), compact: true
                    ) {}
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(model.items) { item in
                    Button {
                        EventTask.start { await model.select(item.id) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).font(.visionBody.weight(model.selectedId == item.id ? .medium : .regular))
                            Text(
                                strings.t(.dossiersWorkspace, of: item.workspace.rawValue) + " · "
                                    + strings.t(.dossiersVersion, ["version": String(item.version)])
                            )
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(model.selectedId == item.id ? theme.primary.opacity(0.1) : Color.clear)
                    }.buttonStyle(.plain).accessibilityAddTraits(model.selectedId == item.id ? [.isSelected] : [])
                    Divider()
                }
            }.clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                .visionCardBackground()
            if model.total > 500 {
                HStack {
                    Button(strings.t(.dossiersPrevious)) { EventTask.start { await model.previousPage() } }
                        .buttonStyle(.vision(.outline, size: .sm)).disabled(
                        model.listOffset == 0)
                    Text(
                        strings.t(
                            .dossiersPageRange, [
                                "first": String(model.listOffset + 1),
                                "last": String(min(model.listOffset + 500, model.total)), "total": String(model.total),
                            ])
                    )
                    .font(.visionCaption).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                    Button(strings.t(.dossiersNext)) { EventTask.start { await model.nextPage() } }
                        .buttonStyle(.vision(.outline, size: .sm)).disabled(
                        model.listOffset + 500 >= model.total)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(strings.t(.dossiersList))
    }
    @ViewBuilder private var editor: some View {
        VStack(alignment: .leading, spacing: 24) {
            if model.selectedId != nil && model.detailLoading {
                ResearchCard {
                    ProgressView().frame(maxWidth: .infinity).accessibilityLabel(strings.t(.commonLoading))
                }
            }
            if model.selectedId != nil, let error = model.detailError {
                ResearchDossierMessage(text: strings.t(error), kind: .error) {
                    Button(strings.t(.commonRetry)) { EventTask.start { await model.retryDetail() } }
                        .buttonStyle(.vision(.outline, size: .sm))
                }
            }
            if model.draft != nil {
                ResearchDossierEditorView(model: model, shell: shell)
                ResearchDossierEvidenceListView(model: model, shell: shell)
                ResearchDossierLinksView(model: model, shell: shell)
                if model.selectedId != nil { ResearchDossierHistoryView(model: model, shell: shell) }
            } else if model.selectedId == nil && !model.listLoading && model.listError == nil {
                ResearchCard {
                    VisionEmptyState(
                        symbol: VisionPageSymbol.of("/research/dossiers", fallback: "book"),
                        title: strings.t(model.items.isEmpty ? "dossiers.empty" : "dossiers.select"),
                        description: model.items.isEmpty ? strings.t(.dossiersEmptyHint) : nil
                    ) {}
                }
            }
        }.onSubmit { EventTask.start { await model.save() } }
    }
}

struct ResearchDossierMessage<Actions: View>: View {
    let text: String
    let kind: ScreenNotice.Kind
    @ViewBuilder var actions: () -> Actions
    @Environment(\.visionTheme) private var theme
    private var color: Color { kind == .error ? theme.destructive : kind == .success ? theme.success : theme.warning }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind == .success ? "checkmark.circle" : "exclamationmark.triangle").accessibilityHidden(
                true)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).textSelection(.enabled)
                actions()
            }
        }.font(.visionCallout).foregroundStyle(color).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .accessibilityElement(children: .contain)
            .task(id: text) { AccessibilityNotification.Announcement(text).post() }
    }
}

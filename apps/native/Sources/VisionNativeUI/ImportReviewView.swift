public import SwiftUI
public import VisionNativeCore

/// `/import/:batchId/review` (apps/frontend/src/pages/ImportReviewPage.tsx) in SwiftUI: the
/// badge legend, the accounts the batch writes to, one disclosure per payee group with its
/// payee and category pickers and staged rows, and Discard (an alert) or Import {n} rows.
public struct ImportReviewView: View, Sendable {
    /// `max-w-3xl`.
    static let maxContentWidth: CGFloat = 768

    private let model: ImportReviewModel
    private let importNotices: ImportNoticeCenter
    private let batchId: ImportBatchNumericID
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: ImportReviewModel, importNotices: ImportNoticeCenter, batchId: ImportBatchNumericID, shell: NativeShellModel) {
        self.model = model
        self.importNotices = importNotices
        self.batchId = batchId
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                content
            }
            // The shared page insets and rhythm (#1, #7), at the review's reading width (#12).
            .visionPageContent(maxWidth: Self.maxContentWidth)
        }
        .foregroundStyle(theme.foreground)
        .task(id: batchId) { await model.appear(batchId: batchId) }
        .onDisappear { model.disappear() }
        .onChange(of: model.navigationRequest) { _, request in
            guard let request else { return }
            switch request {
            case .push(let url): shell.navigate(to: url)
            case .replace(let url): shell.replace(with: url)
            }
            model.didHandleNavigation()
        }
        .overlay(alignment: .bottom) {
            ImportNoticeStack(center: importNotices, strings: strings) { route in shell.navigate(to: route) }
        }
        // `useConfirmDialog`, destructive. The buttons decide; the binding only reads.
        .visionAlert(
            title: strings.t(.importReviewDiscardTitle),
            message: strings.t(.importReviewDiscardDesc, ["n": String(model.totalRows)]),
            isPresented: Binding(get: { model.isDiscardConfirmationPresented }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelDiscard() }
            VisionDialogAction(strings.t(.importReviewDiscardConfirm), role: .destructive) {
                EventTask.start { await model.confirmDiscard() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.batchId != ImportBatchID(numeric: batchId) || model.isLoading {
            ProgressView()
                .controlSize(.regular)
                .frame(maxWidth: .infinity, minHeight: 240)
        } else if let error = model.error {
            backButton
            errorState(error)
        } else if let preview = model.preview {
            loaded(preview)
        }
    }

    private var backButton: some View {
        Button {
            model.goBack()
        } label: {
            Label(strings.t(.importReviewBack), systemImage: "chevron.left")
        }
        .buttonStyle(.vision(.ghost, size: .sm))
    }

    /// `PageError`: `common.error`, the message and Retry.
    private func errorState(_ error: DomainError) -> some View {
        let message = error.localizedDescription
        return VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title)
                .foregroundStyle(theme.destructive)
                .accessibilityHidden(true)
            Text(strings.t(.commonError))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
                .multilineTextAlignment(.center)
            Button(strings.t(.commonRetry)) {
                EventTask.start { await model.retry() }
            }
            .buttonStyle(.visionOutline)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .accessibilityElement(children: .contain)
        .task(id: message) {
            AccessibilityNotification.Announcement("\(strings.t(.commonError)). \(message)").post()
        }
    }

    @ViewBuilder
    private func loaded(_ preview: ImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            backButton
            VisionPageHeader(
                title: strings.t(.importReviewTitle),
                subtitle: strings.t(.importReviewSubtitle, ["n": String(preview.totalRows)]),
                symbol: NavigationRegistry.matchItem(path: ImportRoutes.path)?.symbol ?? "square.and.arrow.down")
        }
        let rows = preview.rows
        let keys = Set(model.accountDisclosure.filter { !$0.isUnspecified }.map(\.key))
        let institutions = (model.accounts ?? []).filter { account in
            keys.contains(ImportAccountDisclosure.normalize(account.name))
        }.compactMap(\.institution)
        AdminCard {
            ImportReviewFacts(
                shell: shell, dates: rows.map(\.txDate), institutions: institutions,
                duplicates: preview.alreadyImported,
                needsReview: rows.filter { row in
                    guard row.alreadyImported != true, row.userOverrideRecipientId == nil else { return false }
                    let source = ImportMatchKind(source: row.matchSource)
                    return source == .unresolved || source == .fuzzy
                }.count)
        }
        legend(preview)
        accounts
        groups(preview)
        footer(preview)
    }

    // MARK: Legend

    private func legend(_ preview: ImportPreview) -> some View {
        AdminCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(strings.t(.importReviewLegendTitle))
                    .font(Font.visionTitle3)
                    .accessibilityAddTraits(.isHeader)
                    .padding(24)
                ForEach(ImportMatchKind.allCases) { kind in
                    Divider().opacity(0.5)
                    HStack(spacing: 12) {
                        ImportMatchBadge(kind: kind, similarity: nil, settings: settings, strings: strings)
                            .frame(width: 160, alignment: .leading)
                        Text(strings.t(kind.legendKey))
                            .foregroundStyle(theme.secondaryLabel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: preview.totals[kind.rawValue].map { String($0) } ?? "")
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
                // `importReview.alreadyImported.summary`: a status line under the list.
                if preview.alreadyImportedCount > 0 {
                    Divider().opacity(0.5)
                    Text(strings.t(.importReviewAlreadyImportedSummary, ["n": String(preview.alreadyImportedCount)]))
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.importReviewLegendTitle))
    }

    // MARK: Accounts

    @ViewBuilder
    private var accounts: some View {
        let entries = model.accountDisclosure
        if !entries.isEmpty {
            AdminCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(strings.t(.importReviewAccountsTitle))
                            .font(Font.visionTitle3)
                            .accessibilityAddTraits(.isHeader)
                        Text(strings.t(.importReviewAccountsDesc))
                            .font(.visionBody)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    .padding(24)
                    ForEach(entries) { entry in
                        Divider().opacity(0.5)
                        FlowLayout(spacing: 8) {
                            Text(strings.t(.importReviewAccountsLine, ["n": String(entry.count)]))
                                .foregroundStyle(theme.secondaryLabel)
                            if entry.isUnspecified {
                                Text(strings.t(.importReviewAccountsUnspecified))
                                    .italic()
                                    .foregroundStyle(theme.secondaryLabel)
                            } else {
                                Text(verbatim: entry.label)
                                    .fontWeight(.medium)
                            }
                            if entry.isNew {
                                VisionBadge(text: strings.t(.importReviewAccountsNewBadge), tone: .success)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .frame(minHeight: 44, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    // MARK: Payee groups

    private enum ReviewItem: Identifiable {
        case header(ImportPreviewGroup)
        case controls(ImportPreviewGroup)
        case row(ImportPreviewGroup, ImportStagingRow)

        var id: String {
            switch self {
            case .header(let group): return "header:\(group.key)"
            case .controls(let group): return "controls:\(group.key)"
            case .row(_, let row): return "row:\(row.id)"
            }
        }
    }

    private func reviewItems(_ preview: ImportPreview) -> [ReviewItem] {
        preview.groups.flatMap { group in
            var items: [ReviewItem] = [.header(group)]
            if model.isExpanded(group) {
                items.append(.controls(group))
                items.append(contentsOf: group.rows.map { .row(group, $0) })
            }
            return items
        }
    }

    private func groups(_ preview: ImportPreview) -> some View {
        AdminCard(padding: 0) {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t(.importReviewGroupsTitle))
                        .font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                    Text(strings.t(.importReviewGroupsDesc))
                        .font(.visionBody)
                        .foregroundStyle(theme.secondaryLabel)
                }
                .padding(24)
                ForEach(reviewItems(preview)) { item in
                    switch item {
                    case .header(let group):
                        ImportReviewGroupView(model: model, group: group, settings: settings, strings: strings)
                            .overlay(alignment: .top) { Divider().opacity(0.5) }
                    case .controls(let group):
                        ImportReviewGroupView(model: model, group: group, settings: settings, strings: strings)
                            .details(model.state(for: group))
                            .padding(.horizontal, 24)
                            .padding(.bottom, 12)
                    case .row(let group, let row):
                        ImportReviewGroupView(model: model, group: group, settings: settings, strings: strings)
                            .rowView(row)
                            .overlay(alignment: .bottom) { Divider().opacity(0.4) }
                            .padding(.horizontal, 24)
                    }
                }
            }
        }
    }

    // MARK: Footer

    private func footer(_ preview: ImportPreview) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.importReviewReadyHint))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                if model.isSavingEdits {
                    Text(strings.t(.importReviewSavingEdits)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
                if model.hasEditErrors {
                    HStack(spacing: 8) {
                        Text(strings.t(.importReviewEditsFailed)).font(.visionFootnote).foregroundStyle(theme.destructive)
                        Button(strings.t(.importReviewReviewSavedEdits)) {
                            EventTask.start { await model.reviewSavedEdits() }
                        }
                        .buttonStyle(.visionOutline).controlSize(.small).disabled(model.isBusy)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(strings.t(model.isDiscarding ? "importReview.discarding" : "importReview.discard")) {
                model.requestDiscard()
            }
            .buttonStyle(.visionOutline)
            .disabled(model.isBusy)
            Button {
                EventTask.start { await model.commit(strings: strings) }
            } label: {
                if model.isCommitting {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(strings.t(.importReviewCommitting))
                    }
                } else {
                    Text(strings.t(.importReviewApprove, ["n": String(preview.approvableRows)]))
                }
            }
            .buttonStyle(.visionPrimary)
            .disabled(model.isBusy || model.hasEditErrors)
        }
        .padding(.bottom, 32)
    }
}

/// `MatchBadge`: exact secondary, fuzzy warning with its similarity, pattern an info outline,
/// new success, unresolved destructive.
struct ImportMatchBadge: View {
    let kind: ImportMatchKind
    let similarity: Double?
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    private var text: String {
        let label = strings.t(kind.labelKey)
        guard kind == .fuzzy, let similarity, similarity.isFinite else { return label }
        return "\(label) \(VisionFormat.percent(Decimal(similarity * 100), digits: 0, locale: settings.numberFormat.locale))"
    }

    var body: some View {
        switch kind {
        case .exact:
            VisionBadge(text: text, tone: .secondary)
        case .fuzzy:
            VisionBadge(text: text, tone: .warning)
        case .pattern:
            Text(text)
                .font(.visionCaption.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .foregroundStyle(theme.info)
                .overlay(Capsule().strokeBorder(theme.info.opacity(0.5), lineWidth: 1))
        case .new:
            VisionBadge(text: text, tone: .success)
        case .unresolved:
            VisionBadge(text: text, tone: .destructive)
        }
    }
}

/// One accordion item: the trigger (badge, name, row count) with the payee picker beside it,
/// and when open the matched rule, the category controls and the staged rows.
struct ImportReviewGroupView: View {
    let model: ImportReviewModel
    let group: ImportPreviewGroup
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = model.state(for: group)
        let heading = model.heading(for: group, strings: strings)
        let expanded = model.isExpanded(group)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { model.setExpanded(group, !expanded) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .foregroundStyle(theme.secondaryLabel)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .accessibilityHidden(true)
                        ImportMatchBadge(kind: group.dominantKind, similarity: nil, settings: settings, strings: strings)
                        Text(verbatim: heading)
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(strings.t(.importReviewRowCount, ["n": String(group.rowCount)]))
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(
                    Text(verbatim: [
                        strings.t(.importReviewRowCount, ["n": String(group.rowCount)]),
                        VisionDisclosureState.spoken(expanded: expanded, strings: strings),
                    ].joined(separator: ", ")))
                if state.isSaving {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityHidden(true)
                }
                ImportReviewPayeePicker(
                    pickers: model.pickers, value: state.recipientId, fallbackLabel: state.recipientName,
                    accessibilityName: strings.t(.importReviewRecipientPickerLabel, ["name": heading]),
                    disabled: state.recipientSaving, strings: strings
                ) { id, name in
                    EventTask.start { await model.setRecipient(id, name: name, for: group) }
                }
                .frame(maxWidth: 200)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    func details(_ state: ImportReviewGroupState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pattern = group.matchedPatternText, !pattern.isEmpty {
                HStack(spacing: 4) {
                    Text(verbatim: "\(strings.t(.importReviewPattern)):")
                    Text(verbatim: pattern).font(.visionFootnote.monospaced())
                }
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
                .truncationMode(.tail)
            }
            FlowLayout(spacing: 12) {
                Text(strings.t(.importReviewCategory))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                // A group whose rows resolve to different categories shows none, as the web does.
                let mixed =
                    !state.categorySaving
                    && Set(group.rows.map { $0.overrideCategoryId ?? group.recipientDefaultCategoryId }).count > 1
                CategoryPicker(
                    pickers: model.pickers, value: mixed ? nil : state.categoryId,
                    disabled: model.isBusy || state.categorySaving || state.recipientId == nil,
                    noneTitle: strings.t(.importReviewCategoryFromPayee), strings: strings
                ) { id in
                    let label = model.pickers.categoryLabel(id)
                    EventTask.start { await model.setCategory(id, label: label, for: group) }
                }
                .frame(width: 260)
                .accessibilityLabel(strings.t(.importReviewCategory))
                if mixed {
                    Text(strings.t(.importReviewMixedCategories)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
                if state.recipientId != nil {
                    Toggle(
                        strings.t(.importReviewPersistDefault),
                        isOn: Binding(
                            get: { model.state(for: group).persistAsDefault },
                            set: { model.setPersistDefault($0, for: group) })
                    )
                    .toggleStyle(.visionCheckbox)
                    .font(.visionFootnote)
                    .disabled(model.isBusy || state.categorySaving)
                }
            }
            Divider().opacity(0.5)
        }
    }

    func rowView(_ row: ImportStagingRow) -> some View {
        HStack(spacing: 12) {
            ImportMatchBadge(kind: row.matchKind, similarity: row.matchSimilarity, settings: settings, strings: strings)
                .fixedSize()
            Text(verbatim: dateText(row.txDate))
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize()
            Text(verbatim: row.recipientRaw ?? "")
                .lineLimit(1)
                .truncationMode(.tail)
            if let memo = row.memo, !memo.isEmpty {
                Text(verbatim: memo)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(theme.tertiaryLabel)
                    .layoutPriority(-1)
            }
            if row.isAlreadyImported {
                VisionBadge(text: strings.t(.importReviewAlreadyImportedBadge), tone: .secondary)
                    .fixedSize()
            }
            Spacer(minLength: 8)
            MoneyText(amount: row.amountValue, currency: row.currencyCode, settings: settings)
                .fontWeight(.medium)
                .fixedSize()
        }
        .font(.visionFootnote)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// `formatDateStringWithAppSettings(row.tx_date, format)`.
    private func dateText(_ text: String?) -> String {
        guard let text, let day = PlannedDay(ymd: text, calendar: PlannedDates.local) else { return text ?? "" }
        return day.text(format: settings.dateFormat)
    }
}

/// `DeferredRecipientCombobox` for a review group: No payee and the include-inactive payees
/// (the first page, or a debounced server search). The typed search stays when the popover
/// opens again; this picker never creates a payee.
struct ImportReviewPayeePicker: View {
    let pickers: PickerDataModel
    let value: RecipientID?
    /// The group's payee name while the lists do not have it.
    let fallbackLabel: String?
    let accessibilityName: String
    var disabled = false
    let strings: any Localizing
    let onSelect: (RecipientID?, String?) -> Void
    @State private var isOpen = false
    @State private var search = ""

    var body: some View {
        PickerButton(
            label: value == nil ? nil : (pickers.recipientName(value) ?? fallbackLabel),
            placeholder: strings.t(.comboboxRecipientPlaceholder), disabled: disabled, isOpen: $isOpen
        ) {
            PickerList(
                search: $search, searchPlaceholder: strings.t(.comboboxRecipientSearch),
                emptyText: strings.t(.comboboxRecipientEmpty), options: options
            )
            .task(id: search) {
                try? await Task.sleep(for: PickerDataModel.searchDebounce)
                guard !Task.isCancelled else { return }
                await pickers.searchRecipients(search)
            }
        }
        .font(.visionFootnote)
        .accessibilityLabel(accessibilityName)
    }

    private var options: [PickerOption] {
        var options = [
            PickerOption(
                id: "none", title: strings.t(value == nil ? .comboboxRecipientNone : .importReviewPayeeFromImport),
                isSelected: value == nil, isNone: true
            ) {
                pick(nil, nil)
            }
        ]
        for recipient in pickers.recipients(matching: search) {
            options.append(
                PickerOption(id: String(recipient.id.rawValue), title: recipient.name, isSelected: recipient.id == value) {
                    pick(recipient.id, recipient.name)
                })
        }
        return options
    }

    private func pick(_ id: RecipientID?, _ name: String?) {
        onSelect(id, name)
        isOpen = false
    }
}

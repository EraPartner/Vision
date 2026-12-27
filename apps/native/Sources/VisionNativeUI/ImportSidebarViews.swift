import SwiftUI
import VisionNativeCore

/// The Import & export notices (one notice stack for `/import` and its review page): up to
/// three stacked, newest at the bottom; a notice with an action opens its route.
struct ImportNoticeStack: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let center: ImportNoticeCenter
    let strings: any Localizing
    let open: (String) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ForEach(center.notices) { notice in
                let action = center.action(for: notice.id)
                ActionNotice(
                    notice: notice, strings: strings, actionTitle: action.map { strings.t($0.titleKey) },
                    duration: center.duration(of: notice),
                    action: {
                        guard let action else { return }
                        center.clear(notice.id)
                        open(action.route)
                    },
                    clear: { center.clear($0) }, bindsUndoShortcut: false, bottomPadding: 0)
            }
        }
        .padding(.bottom, 20)
        .animation(reduceMotion ? nil : .snappy, value: center.notices)
    }
}

/// One item of a multi-select popover.
struct MultiSelectOption: Identifiable {
    let id: String
    let title: String
    let isSelected: Bool
    let toggle: () -> Void
}

/// `MultiCombobox`: the face shows "All" or "{n} selected"; the popover has a search field
/// and a list where a click (or Return on the first match) toggles an item with a check
/// mark. It stays open while picking.
struct MultiSelectPicker: View {
    let label: String
    let accessibilityName: String
    let searchPlaceholder: String
    let emptyText: String
    let options: @MainActor (String) -> [MultiSelectOption]
    @State private var isOpen = false
    @State private var search = ""

    var body: some View {
        PickerButton(label: label, placeholder: label, isOpen: $isOpen) {
            PickerList(
                search: $search, searchPlaceholder: searchPlaceholder, emptyText: emptyText,
                options: options(search).map { option in
                    PickerOption(id: option.id, title: option.title, isSelected: option.isSelected, pick: option.toggle)
                })
        }
        .accessibilityLabel(accessibilityName)
        .onChange(of: isOpen) { _, open in
            if !open { search = "" }
        }
    }
}

/// `ExportCard`: Export filters (Show / Hide filters, start and end date, bank accounts,
/// categories, the note) and Export CSV / Export JSON, which fetch the file and then ask
/// where to save it.
struct ImportExportCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: TransactionExportModel
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    private static let columns = [
        GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top),
    ]

    var body: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(strings.t(.importPageCsvExport))
                    } icon: {
                        Image(systemName: "square.and.arrow.down")
                            .foregroundStyle(Color(token: theme.palette.accent))
                    }
                    .font(.visionCardTitle)
                    .accessibilityAddTraits(.isHeader)
                    Text(strings.t(.importPageCsvExportDesc))
                        .font(.visionBody)
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(strings.t(.importPageExportFilters))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button(strings.t(model.showsFilters ? "importPage.hideFilters" : "importPage.showFilters")) {
                            Task { await model.toggleFilters() }
                        }
                        .buttonStyle(.visionOutline)
                        .controlSize(.small)
                    }
                    // The filters slide down from under the heading inside their own clipped
                    // slot, so the motion never draws them over the heading and description.
                    VStack(alignment: .leading, spacing: 0) {
                        if model.showsFilters {
                            filters
                                .padding(.top, 16)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .clipped()
                }
                HStack(spacing: 8) {
                    ForEach(ExportFormat.allCases) { format in
                        Button {
                            Task { await model.export(format, strings: strings) }
                        } label: {
                            Group {
                                if model.exportingFormat == format {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.small)
                                        Text(strings.t(.importPageExporting))
                                    }
                                } else {
                                    // `<Download className="mr-2 h-4 w-4" />` and the full label.
                                    HStack(spacing: 8) {
                                        Image(systemName: "arrow.down.to.line").accessibilityHidden(true)
                                        Text(strings.t(format.labelKey)).minimumScaleFactor(0.85)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.visionOutline)
                        .controlSize(.large)
                        .disabled(model.isExporting)
                    }
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: model.showsFilters)
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 16) {
                ImportField(label: strings.t(.importPageStartDate)) {
                    VisionDateField(
                        day: model.filters.startDate, placeholder: strings.t(.plannedPageLinkPickDate),
                        allowClear: true, clearLabel: strings.t(.commonClear),
                        accessibilityName: strings.t(.importPageStartDate), settings: settings, strings: strings,
                        calendar: PlannedDates.local, onChange: { model.filters.startDate = $0 })
                }
                ImportField(label: strings.t(.importPageEndDate)) {
                    VisionDateField(
                        day: model.filters.endDate, placeholder: strings.t(.plannedPageLinkPickDate),
                        allowClear: true, clearLabel: strings.t(.commonClear),
                        accessibilityName: strings.t(.importPageEndDate), settings: settings, strings: strings,
                        calendar: PlannedDates.local, onChange: { model.filters.endDate = $0 })
                }
                ImportField(label: strings.t(.importPageBankAccounts)) {
                    MultiSelectPicker(
                        label: model.bankAccountsLabel(strings), accessibilityName: strings.t(.importPageBankAccounts),
                        searchPlaceholder: strings.t(.comboboxBankAccountSearch),
                        emptyText: strings.t(.comboboxBankAccountEmpty), options: { bankAccountOptions($0) })
                }
                ImportField(label: strings.t(.importPageCategories)) {
                    MultiSelectPicker(
                        label: model.categoriesLabel(strings), accessibilityName: strings.t(.importPageCategories),
                        searchPlaceholder: strings.t(.comboboxCategoryMultiSearch),
                        emptyText: strings.t(.comboboxCategoryMultiEmpty), options: { categoryOptions($0) })
                }
            }
            Text(strings.t(.importPageExportNote))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.foreground.opacity(0.04)))
    }

    private func bankAccountOptions(_ search: String) -> [MultiSelectOption] {
        let picked = model.filters.bankAccounts
        return MultiSelection.ordered(
            model.bankAccounts, selection: picked, value: { $0 }, searchText: { $0 }, search: search
        ).map { label in
            MultiSelectOption(id: label, title: label, isSelected: picked.contains(label)) {
                model.toggleBankAccount(label)
            }
        }
    }

    private func categoryOptions(_ search: String) -> [MultiSelectOption] {
        let picked = model.filters.categoryIds
        return MultiSelection.ordered(
            model.activeCategories, selection: picked, value: { $0.id }, searchText: { PickerDataModel.label($0) },
            search: search
        ).map { node in
            MultiSelectOption(
                id: String(node.id.rawValue), title: PickerDataModel.label(node), isSelected: picked.contains(node.id)
            ) {
                model.toggleCategory(node.id)
            }
        }
    }
}

/// The collapsible Setup and reference card: Payees from CSV, Categories from CSV and
/// Supported banks behind the chevron.
struct ImportSetupReferenceCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: ImportsModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    var body: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(strings.t(.importPageSetupReference))
                            .font(Font.visionTitle3)
                            .accessibilityAddTraits(.isHeader)
                        Text(strings.t(.importPageSetupReferenceDesc))
                            .font(.visionBody)
                            .foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) { model.toggleSetupReference() }
                    } label: {
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(model.isSetupReferenceExpanded ? 180 : 0))
                    }
                    .buttonStyle(.visionOutline)
                    .accessibilityLabel(strings.t(.importPageToggleSetupReference))
                    .visionTooltip(strings.t(.importPageToggleSetupReference))
                }
                if model.isSetupReferenceExpanded {
                    VStack(alignment: .leading, spacing: 16) {
                        SimpleCSVImportCard(model: model.recipientsCSV, strings: strings)
                        SimpleCSVImportCard(model: model.categoriesCSV, strings: strings)
                        SupportedBanksCard(model: model, strings: strings)
                    }
                    .transition(.opacity)
                }
            }
        }
    }
}

/// `SimpleImportCard`: the separator (and for payees the encoding), the compact dropzone,
/// the result line and the import button.
struct SimpleCSVImportCard: View {
    let model: SimpleCSVImportModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    private static let columns = [
        GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top),
    ]

    fileprivate var symbol: String {
        switch model.kind {
        case .recipients: return "person.2"
        case .categories: return "tag"
        }
    }

    var body: some View {
        AdminCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label {
                        Text(strings.t(model.kind.titleKey))
                    } icon: {
                        Image(systemName: symbol).foregroundStyle(theme.primary)
                    }
                    .font(.visionCardTitle)
                    .accessibilityAddTraits(.isHeader)
                    Text(strings.t(model.kind.descriptionKey))
                        .font(.visionBody)
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                    ImportField(label: strings.t(.importPageSeparator)) {
                        VisionSelect(
                            selection: Binding(get: { model.separator }, set: { model.separator = $0 }),
                            options: CSVSeparator.candidates.map { separator in
                                VisionSelectOption(
                                    value: separator,
                                    title: CSVSeparator.labelKey(separator).map { strings.t($0) } ?? separator)
                            },
                            accessibilityLabel: strings.t(.importPageSeparator), expands: true)
                    }
                    if model.kind.showsEncoding {
                        ImportField(label: strings.t(.importPageEncoding)) {
                            VisionSelect(
                                selection: Binding(
                                    get: { CSVFormatOptions.selectedEncoding(model.encoding) },
                                    set: { model.encoding = $0 }),
                                options: CSVFormatOptions.encodings.map { option in
                                    VisionSelectOption(value: option.value, title: option.label)
                                },
                                accessibilityLabel: strings.t(.importPageEncoding), expands: true)
                        }
                    }
                }
                CSVDropzone(
                    file: model.file, compact: true, strings: strings, choose: { model.chooseFile($0) },
                    unreadable: { model.fileUnreadable($0) }, remove: { model.removeFile() })
                if let result = model.result, !model.isImporting {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        Text(
                            strings.t(
                                "importPage.resultSummary",
                                [
                                    "imported": String(result.imported), "skipped": String(result.skipped),
                                    "errors": String(result.errors),
                                ]))
                    }
                    .font(.visionCallout)
                    .foregroundStyle(theme.success)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.success.opacity(0.1)))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.card).strokeBorder(
                            theme.success.opacity(0.3), lineWidth: 1))
                    .accessibilityElement(children: .combine)
                    if result.bankAccountErrors > 0 {
                        Label(
                            strings.t(.importPageBankAccountErrors, ["n": String(result.bankAccountErrors)]),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.visionCallout)
                        .foregroundStyle(theme.warning)
                    }
                }
                // The transaction import's footer pattern: the hint on the left and a trailing
                // button of the default size, not a full-width one (#56). In the narrow side
                // column the hint moves above the button, which keeps its whole label.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        importHint.frame(maxWidth: .infinity, alignment: .leading)
                        importButton
                    }
                    VStack(alignment: .trailing, spacing: 8) {
                        importHint.frame(maxWidth: .infinity, alignment: .leading)
                        importButton
                    }
                }
            }
        }
    }
}

extension SimpleCSVImportCard {
    @ViewBuilder fileprivate var importHint: some View {
        if !model.canImport && !model.isImporting {
            Text(strings.t(.importPageHintFile))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    fileprivate var importButton: some View {
        Button {
            Task { await model.startImport(strings: strings) }
        } label: {
            if model.isImporting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(strings.t(model.kind.importingKey))
                }
            } else {
                Label(strings.t(model.kind.importKey), systemImage: symbol)
            }
        }
        .buttonStyle(.visionPrimary)
        .fixedSize()
        .disabled(!model.canImport)
    }
}

/// `SupportedBanksCard`: a loading badge, one badge per built-in bank (or the empty text),
/// and the Custom hint.
struct SupportedBanksCard: View {
    let model: ImportsModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    var body: some View {
        AdminCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(strings.t(.importPageSupportedBanks))
                    .font(Font.visionTitle3)
                    .accessibilityAddTraits(.isHeader)
                if model.isLoadingAdapters {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(strings.t(.importPageSupportedLoading))
                    }
                    .font(.visionCaption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(theme.foreground.opacity(0.06)))
                    .accessibilityElement(children: .combine)
                } else if let adapters = model.adapters, !adapters.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(adapters, id: \.key) { adapter in
                            VisionBadge(text: adapter.name, tone: .primary)
                        }
                    }
                } else {
                    Text(strings.t(.importPageNoSupportedParsers))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                Text(strings.t(.importPageNoSupportedBank))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
            }
        }
    }
}

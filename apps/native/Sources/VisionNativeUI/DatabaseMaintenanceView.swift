public import SwiftUI
public import VisionNativeCore

/// `/admin/db` (apps/frontend/src/pages/DbMaintenancePage.tsx) in SwiftUI: the header with
/// More actions and Vacuum all tables, the two summary cards and the table statistics.
public struct DatabaseMaintenanceView: View, Sendable {
    private let model: DatabaseMaintenanceModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: DatabaseMaintenanceModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    public var body: some View {
        AdminPage {
            AdminPageHeader(title: strings.t(.dbMaintenanceTitle), subtitle: strings.t(.dbMaintenanceSubtitle)) {
                HStack(spacing: 8) {
                    moreActions
                    Button {
                        EventTask.start { await model.vacuum(table: nil, strings: strings) }
                    } label: {
                        Label(
                            model.isVacuumingAll ? strings.t(.dbMaintenanceVacuuming) : strings.t(.dbMaintenanceVacuumAll),
                            systemImage: "bolt")
                    }
                    .buttonStyle(.visionPrimary)
                    .disabled(model.isVacuuming)
                }
            }
            summaryCards
            if let error = model.errorState(strings: strings) {
                AdminErrorBanner(state: error, strings: strings)
            }
            AdminCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(strings.t(.dbMaintenanceTableStats))
                        .font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                        .padding(24)
                    table
                        .padding(.horizontal, 16)
                    Text(strings.t(.dbMaintenanceStatsNote))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                }
            }
        }
        .task { await model.appear() }
        .overlay(alignment: .bottom) {
            NoticeBanner(notice: model.notice, strings: strings) { model.clearNotice($0) }
        }
    }

    /// `admin.moreActions`: Refresh, disabled while loading.
    private var moreActions: some View {
        Menu {
            Button {
                EventTask.start { await model.refresh() }
            } label: {
                Label(strings.t(.dbMaintenanceRefresh), systemImage: "arrow.clockwise")
            }
            .disabled(model.isLoading)
        } label: {
            Image(systemName: model.isLoading ? "arrow.clockwise" : "ellipsis")
                .symbolEffect(.rotate, options: .repeat(.continuous), isActive: model.isLoading)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(strings.t(.adminMoreActions))
        .help(strings.t(.adminMoreActions))
    }

    // MARK: Summary cards

    private var summaryCards: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
            summaryCard(strings.t(.dbMaintenanceTotalSize), value: model.totalSize, symbol: "internaldrive")
            summaryCard(
                strings.t(.dbMaintenanceTableCount), value: String(model.tableCount), symbol: "cylinder.split.1x2")
        }
    }

    private func summaryCard(_ label: String, value: String, symbol: String) -> some View {
        AdminCard(padding: 24) {
            HStack(spacing: 16) {
                AdminIconBadge(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.visionCallout)
                        .foregroundStyle(theme.secondaryLabel)
                    if model.isLoading {
                        SkeletonBar(width: 80, height: 24)
                    } else {
                        Text(value)
                            .font(.visionCardTitle)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Table

    private struct Header: Identifiable {
        let key: String
        let trailing: Bool
        var id: String { key }
    }

    private var headers: [Header] {
        [
            Header(key: "dbMaintenance.col.table", trailing: false),
            Header(key: "dbMaintenance.col.liveRows", trailing: true),
            Header(key: "dbMaintenance.col.lastVacuum", trailing: false),
            Header(key: "dbMaintenance.col.lastAnalyze", trailing: false),
            Header(key: "dbMaintenance.col.size", trailing: true),
        ]
    }

    @ViewBuilder
    private var table: some View {
        // `<Table>`: full width; the actions column keeps its button's width.
        VisionTable(columns: headers.map { $0.trailing ? .trailing : .leading } + [.trailing], fixedColumns: [5]) {
            ForEach(headers) { header in
                Text(strings.t(header.key))
                    .font(.visionCaption.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
                    .padding(.vertical, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            // `sr-only`: read by VoiceOver, not drawn; zero-size, so it cannot wrap into a tall row.
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel(strings.t(.dbMaintenanceColActions))
                .accessibilityAddTraits(.isHeader)
            if model.isLoading {
                ForEach(0..<5, id: \.self) { _ in
                    VisionTableDivider()
                    ForEach(0..<6, id: \.self) { _ in SkeletonBar(width: 72, height: 14).padding(.vertical, 10) }
                }
            } else {
                ForEach(model.rows(settings: shell.settings)) { row in
                    VisionTableDivider()
                    tableRow(row)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(model.isLoading ? .updatesFrequently : [])
        if model.showsEmptyState {
            VisionEmptyState(symbol: "cylinder", title: strings.t(.dbMaintenanceNoTables)) {
                Button(strings.t(.dbMaintenanceRefresh)) {
                    EventTask.start { await model.refresh() }
                }
                .buttonStyle(.visionOutline)
            }
            .padding(.vertical, 24)
        }
    }

    private func tableRow(_ row: DatabaseTableRow) -> some View {
        Group {
            Button {
                shell.navigate(to: row.editorRoute)
            } label: {
                Text(row.table)
                    .font(.visionFootnote.monospaced())
                    .underline()
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.primary)
            .accessibilityAddTraits(.isLink)
            // `TableCell` `py-3`: the row height of the web table.
            .padding(.vertical, 12)
            Text(row.liveRows).monospacedDigit()
            Text(row.lastVacuum)
                .font(.visionFootnote)
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
                .fixedSize()
            Text(row.lastAnalyze)
                .font(.visionFootnote)
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
                .fixedSize()
            Text(row.size)
                .fontWeight(.medium)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            rowMenu(row)
        }
        .contextMenu { rowActions(row) }
    }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func rowActions(_ row: DatabaseTableRow) -> some View {
        Button {
            shell.navigate(to: row.editorRoute)
        } label: {
            Label(strings.t(.dbMaintenanceOpenTable), systemImage: "tablecells")
        }
        Button {
            EventTask.start { await model.vacuum(table: row.table, strings: strings) }
        } label: {
            Label(strings.t(.dbMaintenanceVacuumTable), systemImage: "bolt")
        }
        .disabled(model.isVacuuming)
    }

    /// `dbMaintenance.rowMenu`: Browse rows and Run vacuum (disabled while any vacuum runs).
    private func rowMenu(_ row: DatabaseTableRow) -> some View {
        Menu {
            rowActions(row)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.vision(.ghost, size: .iconSm))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(strings.t(.dbMaintenanceRowMenu, ["table": row.table]))
        .help(strings.t(.dbMaintenanceRowMenu, ["table": row.table]))
    }
}

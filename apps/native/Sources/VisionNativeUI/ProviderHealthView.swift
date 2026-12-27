public import SwiftUI
public import VisionNativeCore

/// `/admin/providers` (apps/frontend/src/pages/admin/ProviderHealthPage.tsx) in SwiftUI.
public struct ProviderHealthView: View, Sendable {
    private let model: ProviderHealthModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: ProviderHealthModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    public var body: some View {
        AdminPage {
            AdminPageHeader(title: strings.t(.adminProvidersTitle), subtitle: strings.t(.adminProvidersDescription))
            if let error = model.errorState(strings: strings) {
                AdminErrorBanner(state: error, strings: strings)
            }
            AdminCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(strings.t(.adminProvidersTableTitle))
                        .font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                        .padding(24)
                    table
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
        }
        .task { await model.appear() }
        .overlay(alignment: .bottom) {
            NoticeBanner(notice: model.notice, strings: strings) { model.clearNotice($0) }
        }
    }

    private func tone(_ tone: ProviderHealthRow.Tone) -> Color {
        switch tone {
        case .success: return theme.success
        case .warning: return theme.warning
        case .destructive: return theme.destructive
        }
    }

    private func badgeTone(_ tone: ProviderHealthRow.Tone) -> BadgeTone {
        switch tone {
        case .success: return .success
        case .warning: return .warning
        case .destructive: return .destructive
        }
    }

    private var table: some View {
        // `<Table>`: full width; the Check now column keeps its button's width.
        VisionTable(columns: [.leading, .leading, .leading, .leading, .leading, .trailing], fixedColumns: [5]) {
            header(strings.t(.adminProvidersColProvider))
            header(strings.t(.adminProvidersColKind))
            header(strings.t(.adminProvidersColLastSuccess))
            header(strings.t(.adminProvidersColFailures))
            header(strings.t(.adminProvidersColLastError))
            // `sr-only`: read by VoiceOver, not drawn. A zero-size element: a hidden text in a
            // 1 pt column wrapped one letter per line and made the header row several lines tall.
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel(strings.t(.dbMaintenanceColActions))
                .accessibilityAddTraits(.isHeader)
            if model.providers.isLoading {
                ForEach(0..<7, id: \.self) { _ in
                    VisionTableDivider()
                    ForEach(0..<6, id: \.self) { _ in SkeletonBar(width: 72, height: 14).padding(.vertical, 10) }
                }
            } else {
                ForEach(model.rows(settings: shell.settings, strings: strings)) { row in
                    VisionTableDivider()
                    providerRow(row)
                    if model.isExpanded(row.provider), let error = row.lastError {
                        errorRow(error, at: row.lastErrorAt)
                    }
                }
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.visionCaption.weight(.medium))
            .foregroundStyle(theme.secondaryLabel)
            // `TableHead` `h-10`.
            .padding(.vertical, 12)
            .accessibilityAddTraits(.isHeader)
    }

    private func providerRow(_ row: ProviderHealthRow) -> some View {
        Group {
            HStack(spacing: 8) {
                Image(systemName: row.tone.symbol)
                    .foregroundStyle(tone(row.tone))
                    .accessibilityHidden(true)
                Text(row.label).fontWeight(.medium)
            }
            // `TableCell` `py-3`: the row's height comes from its tallest cell.
            .padding(.vertical, 12)
            VisionBadge(text: row.kind, tone: .muted, small: true)
            Text(row.lastSuccess)
                .foregroundStyle(theme.secondaryLabel)
            VisionBadge(text: row.failures, tone: badgeTone(row.tone), small: true)
                .monospacedDigit()
            if let error = row.lastError {
                Button {
                    model.toggleExpanded(row.provider)
                } label: {
                    Text(strings.authored(error))
                        .font(.visionFootnote)
                        .underline()
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 200, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.destructive)
                // `aria-expanded` without an English-only value: VoiceOver reads the toggle
                // state in the system language.
                .accessibilityAddTraits(model.isExpanded(row.provider) ? [.isToggle, .isSelected] : [.isToggle])
            } else {
                Text(verbatim: "—")
                    .font(.visionFootnote)
                    .foregroundStyle(theme.tertiaryLabel)
            }
            Button {
                EventTask.start { await model.probe(row.provider) }
            } label: {
                Label {
                    Text(strings.t(.adminProvidersCheckNow))
                } icon: {
                    Image(systemName: model.isProbing(row.provider) ? "arrow.clockwise" : "waveform.path.ecg")
                        .symbolEffect(
                            .rotate, options: .repeat(.continuous), isActive: model.isProbing(row.provider))
                }
            }
            .buttonStyle(.visionOutline)
            .controlSize(.small)
            .disabled(model.isProbing(row.provider))
        }
    }

    private func errorRow(_ error: String, at timestamp: String?) -> some View {
        Group {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(error)
                    .foregroundStyle(theme.destructive)
                if let timestamp {
                    Text(verbatim: "(\(timestamp))")
                        .foregroundStyle(theme.secondaryLabel)
                }
                Spacer(minLength: 0)
            }
            .font(.visionFootnote.monospaced())
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.destructive.opacity(0.05))
            .visionTableSpan()
        }
    }
}

public import SwiftUI
public import VisionNativeCore

/// `/admin/exchange-rates` (apps/frontend/src/pages/admin/ExchangeRatesPage.tsx) in
/// SwiftUI, with the parity rows of docs/reference/native-parity/admin.md.
public struct ExchangeRatesView: View, Sendable {
    private let model: ExchangeRatesModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: ExchangeRatesModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                header
                content
            }
            .padding(VisionPageLayout.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(theme.foreground)
        .task { await model.appear() }
        .overlay(alignment: .bottom) { noticeView }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(strings.t(.exchangeRatesTitle))
                    .font(.visionLargeTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(strings.t(.exchangeRatesSubtitle))
                    .font(.visionBody)
                    .foregroundStyle(theme.secondaryLabel)
            }
            Spacer(minLength: 0)
            refreshButton(disabled: model.isRefreshDisabled)
        }
    }

    /// The header and empty-state Refresh: a spinning icon while refreshing.
    private func refreshButton(disabled: Bool) -> some View {
        Button {
            EventTask.start { await model.refresh() }
        } label: {
            Label {
                Text(strings.t(.exchangeRatesRefresh))
            } icon: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeat(.continuous), isActive: model.isRefreshing)
            }
        }
        .buttonStyle(.visionOutline)
        .controlSize(.large)
        .disabled(disabled)
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            loadingView
        case .failed:
            errorView
        case .loaded(let data):
            loadedView(
                ExchangeRatesPresentation(
                    data: data, settings: shell.settings, strings: strings))
        }
    }

    private var loadingView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                ForEach(0..<2, id: \.self) { _ in
                    card {
                        VStack(alignment: .leading, spacing: 10) {
                            placeholder(width: 112, height: 14)
                            placeholder(width: 80, height: 26)
                            placeholder(width: 144, height: 12)
                        }
                    }
                }
            }
            placeholder(width: 224, height: 34)
            placeholder(width: nil, height: 288)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(strings.t(.exchangeRatesTitle)))
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func placeholder(width: CGFloat?, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.chip)
            .fill(Color(token: theme.palette.muted))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    /// `PageError`.
    private var errorView: some View {
        card {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(theme.destructive)
                    .accessibilityHidden(true)
                Text(strings.t(.commonError))
                    .font(.headline)
                Text(strings.t(.exchangeRatesFailedToLoad))
                    .foregroundStyle(theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                Button(strings.t(.commonRetry)) {
                    EventTask.start { await model.retry() }
                }
                .buttonStyle(.visionOutline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }

    private func loadedView(_ presentation: ExchangeRatesPresentation) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 16) {
                ForEach(presentation.cards) { summary in
                    summaryCard(summary)
                }
            }
            switch presentation.content {
            case .empty(let title, let message):
                emptyState(title: title, message: message)
            case .table(let table):
                ratesTable(table, columns: presentation.columns)
            }
        }
    }

    private func summaryCard(_ summary: ExchangeRatesPresentation.SummaryCard) -> some View {
        card(padding: 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(summary.title)
                        .font(.visionBody.weight(.medium))
                        .foregroundStyle(theme.secondaryLabel)
                    Spacer(minLength: 8)
                    Image(systemName: summary.symbol)
                        .foregroundStyle(theme.tertiaryLabel)
                        .accessibilityHidden(true)
                }
                Text(summary.value)
                    .font(Font.visionTitle1)
                    .monospacedDigit()
                Text(summary.subtext)
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func emptyState(title: String, message: String) -> some View {
        card {
            VStack(spacing: 10) {
                Image(systemName: "cylinder.split.1x2")
                    .font(.title2)
                    .foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Text(message)
                    .foregroundStyle(theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                // The empty state's button is disabled only while refreshing.
                refreshButton(disabled: model.isRefreshing)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
    }

    private func ratesTable(_ table: ExchangeRatesPresentation.Table, columns: [String]) -> some View {
        card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(table.title).font(Font.visionTitle3)
                    Text(table.description)
                        .foregroundStyle(theme.secondaryLabel)
                }
                .padding(VisionPageLayout.padding)
                VisionTable(columns: [.leading] + Array(repeating: .trailing, count: max(0, columns.count - 1))) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                        Text(column)
                            .font(.visionCaption.weight(.medium))
                            .foregroundStyle(theme.secondaryLabel)
                            .padding(.vertical, 8)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(table.rows) { row in
                        VisionTableDivider()
                        HStack(spacing: 8) {
                            cell(row.currency.rawValue, font: .visionBody.monospaced().weight(.medium))
                            // The rate is older than the date the page names.
                            if let date = row.olderRateDate {
                                Text(date)
                                    .font(.visionFootnote)
                                    .monospacedDigit()
                                    .foregroundStyle(theme.secondaryLabel)
                            }
                        }
                        cell(row.rate, font: .visionBody.monospaced())
                        cell(row.inverse, font: .visionBody.monospaced())
                        cell(row.hundredInEuro, font: .visionBody)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
    }

    private func cell(_ text: String, font: Font) -> some View {
        Text(text)
            .font(font)
            .monospacedDigit()
            .padding(.vertical, 8)
    }

    private func card<Content: View>(padding: CGFloat = 16, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .visionCardBackground()
    }

    // MARK: Notice

    @ViewBuilder
    private var noticeView: some View {
        if let notice = model.notice {
            Label(
                strings.t(notice.key),
                systemImage: notice.kind == .success ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .visionFloatingGlass(cornerRadius: DesignTokens.Radius.card)
            .foregroundStyle(notice.kind == .success ? theme.foreground : theme.destructive)
            .padding(.bottom, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityAddTraits(.isStaticText)
            .task(id: notice.id) {
                AccessibilityNotification.Announcement(strings.t(notice.key)).post()
                try? await Task.sleep(for: .seconds(4))
                model.clearNotice(notice.id)
            }
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

struct PortfolioExposureView: View {
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    private enum Dimension: String, CaseIterable { case issuer, sector, issuerCountry }
    @State private var dimension = Dimension.issuer
    @State private var importing = false
    @State private var importError: String?
    @Environment(\.visionTheme) private var theme
    private var data: PortfolioExposureData? {
        guard model.exposure?.currency == shell.settings.portfolioCurrency else { return nil }
        return model.exposure
    }
    private var selected: PortfolioExposureDimension? {
        guard let data else { return nil }
        return switch dimension {
        case .issuer: data.issuer
        case .sector: data.sector
        case .issuerCountry: data.issuerCountry
        }
    }

    var body: some View {
        PortfolioCard(
            title: shell.strings.t(.portfolioExposureTitle),
            description: shell.strings.t(.portfolioExposureDescription), large: true
        ) {
            HStack(alignment: .center, spacing: 12) {
                VisionSegmentedControl(
                    selection: $dimension, values: Dimension.allCases,
                    title: { shell.strings.t("portfolio.exposure." + $0.rawValue) }
                )
                .accessibilityElement(children: .contain)
                .accessibilityLabel(shell.strings.t(.portfolioExposureDimensionLabel))
                .frame(maxWidth: 600)
                Spacer(minLength: 0)
                // ADR-267: classify holdings by hand.
                Button(shell.strings.t(.portfolioClassifyOpen), systemImage: "tag") {
                    Task { await editing.classification.open() }
                }
                .buttonStyle(.vision(.outline, size: .sm))
            }
            if let error = importError ?? model.errors["exposure"] {
                Text(error).foregroundStyle(theme.destructive)
                Button(shell.strings.t(.commonRetry)) { Task { await model.loadExposure(force: true) } }
                    .buttonStyle(.visionOutline).disabled(model.isExposureLoading)
            }
            if let data, let selected {
                coveragePanel(data, selected)
                if !data.warnings.isEmpty {
                    Label(
                        shell.strings.t(.portfolioExposureWarnings, ["count": String(data.warnings.count)]),
                        systemImage: "exclamationmark.triangle"
                    ).font(.visionFootnote).foregroundStyle(theme.warning)
                }
                let stale = data.fundSources.filter(\.stale)
                if !stale.isEmpty {
                    Text(
                        shell.strings.t(.portfolioExposureStale) + ": "
                            + stale.map(\.investmentName).joined(separator: ", ")
                    )
                    .font(.visionFootnote).foregroundStyle(theme.warning)
                }
                exposureRows(selected, data)
                Text(shell.strings.t(.portfolioExposureFxBoundary)).font(.visionCaption).foregroundStyle(
                    theme.secondaryLabel)
            } else if model.errors["exposure"] == nil {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            }
            sourcesDisclosure
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            Task {
                do {
                    let url = try result.get()
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 1_000_000 else {
                        throw DomainError.validation(shell.strings.t(.portfolioExposureInvalidSource))
                    }
                    let bytes = try Data(contentsOf: url)
                    guard bytes.count <= 1_000_000 else {
                        throw DomainError.validation(shell.strings.t(.portfolioExposureInvalidSource))
                    }
                    _ = try JSONSerialization.jsonObject(with: bytes)
                    importError = nil
                    if await editing.importExposure(data: bytes) {
                        await model.loadExposure(force: true)
                    } else {
                        importError = editing.error
                    }
                } catch {
                    if (error as? CocoaError)?.code != .userCancelled { importError = error.localizedDescription }
                }
            }
        }
    }

    /// The web coverage block: `rounded-card bg-foreground/[0.04] p-4` with the heading, the
    /// partial-coverage hint (only while something is unclassified or uncovered), the stacked
    /// bar and the four coverage figures.
    private func coveragePanel(_ data: PortfolioExposureData, _ selected: PortfolioExposureDimension) -> some View {
        let segments = coverage(data, selected)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(shell.strings.t(.portfolioExposureCoverage)).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if selected.unclassifiedValue > 0 || data.uncoveredValue > 0 {
                    Text(shell.strings.t(.portfolioExposurePartialCoverageHint))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
            }
            if data.totalValue > 0 && segments.allSatisfy({ (0...100).contains($0.percent) })
                && abs(segments.reduce(0) { $0 + $1.percent } - 100) <= Decimal(5) / 100
            {
                coverageBar(segments)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 180), spacing: 16, alignment: .topLeading)],
                alignment: .leading, spacing: 16
            ) {
                ForEach(segments, id: \.key) { item in
                    coverageFigure(item, currency: data.currency)
                }
            }
        }
        .visionInsetPanel()
    }
    private func coverageBar(_ segments: [Coverage]) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(segments, id: \.key) { item in
                    Rectangle().fill(item.color)
                        .frame(
                            width: geometry.size.width
                                * CGFloat(NSDecimalNumber(decimal: item.percent / 100).doubleValue))
                }
            }
        }
        .frame(height: 12).background(theme.foreground.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous))
        .accessibilityHidden(true)
    }
    private func coverageFigure(_ item: Coverage, currency: CurrencyCode) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(item.color).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(shell.strings.t("portfolio.exposure." + item.key))
            }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MoneyText(
                    amount: item.amount, currency: currency, settings: shell.settings, signed: false,
                    colored: false, display: .title3)
                Text(percent(item.percent)).font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
            }
            Text(shell.strings.t("portfolio.exposure." + item.key + "Hint"))
                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The row group inside the card: control radius and a tint, no second outline (#13, #15).
    private func exposureRows(_ selected: PortfolioExposureDimension, _ data: PortfolioExposureData) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
        return VStack(spacing: 0) {
            ForEach(Array(selected.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(theme.border.opacity(0.6)).frame(height: 1) }
                exposureRow(row, data)
            }
            if selected.rows.isEmpty {
                Text(shell.strings.t(.portfolioExposureNoneClassified)).font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(theme.foreground.opacity(0.025), in: shape)
        .clipShape(shape)
    }
    private func exposureRow(_ row: PortfolioExposureRow, _ data: PortfolioExposureData) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(row.contributions.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                (item.sourceType == .direct
                                    ? shell.strings.t(.portfolioExposureDirect)
                                    : shell.strings.t(
                                        "portfolio.exposure.fundContribution",
                                        ["fund": item.sourceFundName ?? "—"]))
                                    + ": " + item.investmentName)
                            if let date = item.sourceAsOfDate {
                                Text(shell.strings.t(.portfolioExposureSourceAsOf, ["date": date]))
                                    .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                            }
                            if item.stale {
                                Text(shell.strings.t(.portfolioExposureStale)).font(.visionCaption)
                                    .foregroundStyle(theme.warning)
                            }
                        }
                        Spacer()
                        MoneyText(
                            amount: item.amount, currency: data.currency, settings: shell.settings,
                            signed: false, colored: false)
                    }.font(.visionFootnote)
                }
            }.padding(.vertical, 10)
        } label: {
            HStack {
                Text(row.label)
                Spacer()
                MoneyText(
                    amount: row.amount, currency: data.currency, settings: shell.settings, signed: false,
                    colored: false)
                Text(percent(row.weightPercent)).font(.visionCaption).monospacedDigit().foregroundStyle(
                    theme.secondaryLabel)
            }
        }.padding(12)
    }
    private var sourcesDisclosure: some View {
        DisclosureGroup(shell.strings.t(.portfolioExposureSourcesAndImport)) {
            VStack(alignment: .leading, spacing: 12) {
                Text(shell.strings.t(.portfolioExposureSourceBoundary)).font(.visionFootnote).foregroundStyle(
                    theme.secondaryLabel)
                ForEach(data?.fundSources ?? [], id: \.investmentId) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.investmentName).font(.visionCallout.weight(.medium))
                        Text(
                            shell.strings.t(
                                "portfolio.exposure.sourceStatus",
                                [
                                    "date": source.asOfDate,
                                    "age": String(source.ageDays), "maximum": String(source.maximumAgeDays),
                                ])
                        )
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        Text(
                            shell.strings.t(source.stale ? "portfolio.exposure.stale" : "portfolio.exposure.fresh")
                        )
                        .font(.visionCaption).foregroundStyle(source.stale ? theme.warning : theme.secondaryLabel)
                    }
                }
                Button(shell.strings.t(.portfolioExposureImportSources), systemImage: "square.and.arrow.up") {
                    importing = true
                }
                .buttonStyle(.visionOutline).disabled(editing.isMutating)
                Text(shell.strings.t(.portfolioExposureImportHint)).font(.visionCaption).foregroundStyle(
                    theme.secondaryLabel)
            }.padding(.top, 12)
        }
    }
    private struct Coverage {
        let key: String
        let amount: Decimal
        let percent: Decimal
        let color: Color
    }
    private func coverage(_ data: PortfolioExposureData, _ selected: PortfolioExposureDimension) -> [Coverage] {
        [
            Coverage(
                key: "classified", amount: selected.classifiedValue, percent: selected.classifiedWeightPercent,
                color: theme.primary),
            Coverage(
                key: "unclassified", amount: selected.unclassifiedValue, percent: selected.unclassifiedWeightPercent,
                color: theme.tertiaryLabel),
            Coverage(
                key: "uncovered", amount: data.uncoveredValue, percent: data.uncoveredWeightPercent,
                color: theme.warning),
            Coverage(
                key: "cash", amount: data.coveredCashValue, percent: data.coveredCashWeightPercent, color: theme.info),
        ]
    }
    private func percent(_ value: Decimal) -> String {
        VisionFormat.percent(value, digits: 2, locale: shell.settings.numberFormat.locale)
    }
}

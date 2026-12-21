import SwiftUI
import VisionNativeCore

/// Choosing a symbol uses the same path as a search result.
struct ResearchInstrumentShortcuts: View {
    let shell: NativeShellModel
    let choose: (String) -> Void
    @Environment(\.visionTheme) private var theme
    @State private var holdings: [PortfolioHolding] = []

    var body: some View {
        let recent = shell.nativeNavigation.recentMarketSymbols
        let positions = portfolioSymbols(excluding: recent)
        VStack(alignment: .leading, spacing: 10) {
            if !recent.isEmpty { shortcuts(shell.strings.t(.commandPaletteRecent), symbols: recent) }
            if !positions.isEmpty { shortcuts(shell.strings.t(.navPortfolio), symbols: positions) }
        }
        .task(id: shell.portfolio.map { ObjectIdentifier($0.model) }) {
            holdings = []
            guard let portfolio = shell.portfolio?.model, portfolio.summary == nil,
                let rows = try? await portfolio.shortcutHoldings(), !Task.isCancelled else { return }
            holdings = rows
        }
    }

    private func portfolioSymbols(excluding recent: [String]) -> [String] {
        var symbols: [String] = []
        for holding in shell.portfolio?.model.summary?.summaries ?? holdings where holding.isActive {
            guard let raw = holding.symbol, let symbol = ResearchCompareSymbols.normalize(raw),
                !recent.contains(symbol), !symbols.contains(symbol)
            else { continue }
            symbols.append(symbol)
            if symbols.count == 6 { break }
        }
        return symbols
    }

    private func shortcuts(_ label: String, symbols: [String]) -> some View {
        // The label above its chips, not as the first chip: inline, it sat on the top line of a
        // wrapped row and the next line started under it.
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.visionFootnote.weight(.medium)).foregroundStyle(theme.secondaryLabel)
            FlowLayout(spacing: 8) {
                ForEach(symbols, id: \.self) { symbol in
                    Button(symbol, systemImage: "plus") { choose(symbol) }
                        .buttonStyle(.vision(.outline, size: .sm))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

import SwiftUI
import VisionNativeCore

struct ResearchChartBuilderSearchView: View {
    @Bindable var model: ResearchChartBuilderModel
    let shell: NativeShellModel
    @State private var selected = -1
    /// True while the pointer made the last selection change, so hover never scrolls the list.
    @State private var selectedByPointer = false
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    private var count: Int { model.tickerResults.count + model.macroResults.count }
    private var strings: any Localizing { shell.strings }
    var body: some View {
        TextField(strings.t(.researchBuilderAddSeries), text: $model.searchText).textFieldStyle(.vision)
            .focused($focused)
            .accessibilityLabel(strings.t(.researchBuilderAddSeries))
            .onKeyPress(.downArrow) { move(1) }.onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.return) {
                guard model.isSearchOpen, count > 0, selected >= 0 else { return .ignored }
                select(selected)
                return .handled
            }
            .onKeyPress(.escape) {
                guard model.isSearchOpen else { return .ignored }
                model.searchText = ""
                return .handled
            }
            .overlay(alignment: .topLeading) { if model.isSearchOpen && focused { popup.offset(y: 34) } }
            .frame(maxWidth: 760, alignment: .leading).zIndex(model.isSearchOpen ? 20 : 0)
            .onChange(of: model.searchText) { _, _ in selected = -1 }
            .onChange(of: count) { _, value in if selected >= value { selected = -1 } }
    }
    private var popup: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if count == 0 && !model.isTickerSearching && !model.isMacroSearching {
                        Text(
                            strings.t(
                                model.searchError != nil || model.searchMeta?.isUnavailable == true
                                    ? "research.searchFailed" : "research.noResults")
                        ).font(.visionCallout).foregroundStyle(theme.secondaryLabel).padding(12)
                    }
                    if !model.tickerResults.isEmpty && !model.macroResults.isEmpty {
                        group("research.builder.groupMarkets")
                    }
                    ForEach(Array(model.tickerResults.enumerated()), id: \.offset) { index, item in
                        Button {
                            select(index)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "plus").foregroundStyle(theme.secondaryLabel).accessibilityHidden(
                                    true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.symbol ?? "").font(.visionCallout.monospaced())
                                    if let name = item.name {
                                        Text(name).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                    }
                                }
                                Spacer()
                                if let type = item.type {
                                    Text(type).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                                if let exchange = item.exchange {
                                    Text(exchange).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                            }.padding(10).background(selected == index ? theme.primary.opacity(0.08) : .clear)
                        }.buttonStyle(.plain).id(index).onHover { if $0 { point(at: index) } }.accessibilityAddTraits(
                            selected == index ? .isSelected : [])
                    }
                    if !model.macroResults.isEmpty { group("research.builder.groupEconomic") }
                    ForEach(Array(model.macroResults.enumerated()), id: \.offset) { index, item in
                        let row = model.tickerResults.count + index
                        Button {
                            select(row)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "plus").foregroundStyle(theme.secondaryLabel).accessibilityHidden(
                                    true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(strings.authored(item.title)).font(.visionCallout)
                                    HStack {
                                        if let region = item.region { Text(region) }
                                        if let units = item.units { Text(strings.authored(units)) }
                                    }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                                Spacer()
                                if let source = item.source {
                                    Text(source).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                            }.padding(10).background(selected == row ? theme.primary.opacity(0.08) : .clear)
                        }.buttonStyle(.plain).id(row).onHover { if $0 { point(at: row) } }.accessibilityAddTraits(
                            selected == row ? .isSelected : [])
                    }
                }
            }.frame(
                height: min(
                    384,
                    CGFloat(max(1, count)) * 58
                        + CGFloat(model.macroResults.isEmpty ? 12 : model.tickerResults.isEmpty ? 38 : 64))
            )
            .onChange(of: selected) { _, value in
                // Arrow keys reveal the row with the least scroll, unanimated, as the web's
                // `scrollIntoView({ block: "nearest" })` does.
                defer { selectedByPointer = false }
                if value >= 0, !selectedByPointer { proxy.scrollTo(value) }
            }
        }.background(theme.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md)).overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.md).stroke(theme.border)
        ).visionElevation(DesignTokens.Elevation.level3)
    }
    private func group(_ key: String) -> some View {
        Text(strings.t(key)).font(.visionCaption).foregroundStyle(theme.tertiaryLabel).padding(.horizontal, 12).padding(
            .top, 9
        ).padding(.bottom, 4)
    }
    private func point(at row: Int) {
        guard selected != row else { return }
        selectedByPointer = true
        selected = row
    }
    private func move(_ delta: Int) -> KeyPress.Result {
        guard model.isSearchOpen, count > 0 else { return .ignored }
        selected = selected < 0 ? (delta > 0 ? 0 : count - 1) : (selected + delta + count) % count
        return .handled
    }
    private func select(_ index: Int) {
        guard index >= 0, index < count else { return }
        if index < model.tickerResults.count {
            if let symbol = model.tickerResults[index].symbol { model.addSeries(symbol: symbol) }
        } else {
            model.addMacro(item: model.macroResults[index - model.tickerResults.count])
        }
    }
}

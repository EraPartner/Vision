import SwiftUI
import VisionNativeCore

struct StatisticsFlowView: View {
    let flow: StatisticsFlow
    let settings: NativeAppSettings
    let currency: CurrencyCode
    let strings: any Localizing
    @State private var hoveredNode: String?
    private let onHoverChange: (String?, String?) -> Void
    @State private var hoveredLink: String?
    @State private var geometryCache = FlowGeometryCache()
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        flow: StatisticsFlow, settings: NativeAppSettings, currency: CurrencyCode, strings: any Localizing,
        initialNode: String? = nil, initialLink: String? = nil,
        onHoverChange: @escaping (String?, String?) -> Void = { _, _ in }
    ) {
        self.flow = flow
        self.settings = settings
        self.currency = currency
        self.strings = strings
        _hoveredNode = State(initialValue: initialNode)
        _hoveredLink = State(initialValue: initialLink)
        self.onHoverChange = onHoverChange
    }
    var body: some View { diagram.chartImageActions(title: strings.t(.statsPageSankeyTitle)) }

    private var diagram: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // Same layout as the web chart (ADR-245): d3-sankey positions inside 16 pt margins.
            let prepared = geometryCache.prepare(flow: flow, size: size)
            let layout = prepared.layout
            let margin = CGFloat(StatisticsFlowLayout.margin)
            let fade: Animation? =
                reduceMotion ? nil : .visionCurve(DesignTokens.Ease.glide, duration: DesignTokens.Duration.fast)
            ZStack(alignment: .topLeading) {
                // Links as shapes, not a canvas, so the highlight fades (`transition: stroke-opacity`).
                ForEach(layout.links) { link in
                    let isHovered =
                        hoveredLink == link.id || hoveredNode == link.link.source || hoveredNode == link.link.target
                    // Boost thin paths without overstating their share of the total.
                    let target = prepared.nodes[link.link.target]
                    // The band as its stroked outline: the same path the hover test below uses.
                    (prepared.bands[link.id] ?? Path())
                        .fill(target.map { color($0.node) } ?? theme.mutedForeground)
                        .opacity(isHovered ? 0.75 : link.width < 3 ? 0.5 : 0.25)
                        .animation(fade, value: isHovered)
                        .allowsHitTesting(false)
                }
                .accessibilityHidden(true)
                ForEach(layout.nodes) { node in
                    let bounds = Self.rect(node, margin: margin)
                    let isHovered = hoveredNode == node.id
                    // Labels sit off the node edge at its vertical middle. Nodes in
                    // the right half carry theirs on the left (end-anchored), all others on the right.
                    let leading = node.labelsLeading
                    let anchorX = leading ? bounds.minX - 10 : bounds.maxX + 10
                    RoundedRectangle(cornerRadius: 3).fill(color(node.node))
                        .opacity(isHovered ? 1 : 0.85)
                        .animation(fade, value: isHovered)
                        .frame(width: bounds.width, height: bounds.height)
                        .allowsHitTesting(false)
                        .position(x: bounds.midX, y: bounds.midY)
                        .accessibilityLabel(label(node.node))
                        // The bands are hidden; each node also says where its money goes.
                        .accessibilityValue(
                            Self.spokenValue(
                                node: node.node, flow: flow, label: label,
                                amount: { MoneyText.text($0, currency: currency, settings: settings, signed: false) },
                                flowsTo: { amount, name in strings.t(.statsPageSankeyFlowsTo, ["amount": amount, "name": name]) })
                        )
                    // A quiet backing keeps labels readable where they cross a band.
                    Text(label(node.node)).font(.visionCaption.weight(.medium))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 4)
                        .background(theme.card.opacity(0.90), in: RoundedRectangle(cornerRadius: 4))
                        .frame(width: 0, height: 0, alignment: leading ? .trailing : .leading)
                        .position(x: anchorX, y: bounds.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    // The value, 14 pt under the label, while the node is hovered.
                    if isHovered {
                        MoneyText(
                            amount: node.value, currency: currency, settings: settings, signed: false, colored: false
                        )
                        .font(.visionCaption).foregroundStyle(theme.foreground)
                        .padding(.horizontal, 4)
                        .background(theme.card, in: RoundedRectangle(cornerRadius: 4))
                        .lineLimit(1).fixedSize()
                        .frame(width: 0, height: 0, alignment: leading ? .trailing : .leading)
                        .position(x: anchorX, y: bounds.midY + 14)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            // SwiftUI's `onHover` tracks a view's whole frame, not its shape, so per-band trackers
            // all covered the chart and the topmost band won everywhere. One tracker hit-tests the
            // SVG way instead: the topmost painted shape under the pointer, node bars (drawn over
            // the bands) by their exact rectangles, then bands by their stroked outlines, last
            // drawn first. Empty space hovers nothing.
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let hit = prepared.hit(at: point)
                    if hoveredNode != hit.node { hoveredNode = hit.node }
                    if hoveredLink != hit.link { hoveredLink = hit.link }
                case .ended:
                    if hoveredNode != nil { hoveredNode = nil }
                    if hoveredLink != nil { hoveredLink = nil }
                }
            }
        }.frame(minHeight: 380)
            .onChange(of: hoveredNode) { _, _ in onHoverChange(hoveredNode, hoveredLink) }
            .onChange(of: hoveredLink) { _, _ in onHoverChange(hoveredNode, hoveredLink) }
    }


    /// The node or band painted topmost at `point`, as SVG `onMouseEnter` targets resolve.
    static func hit(
        at point: CGPoint, layout: StatisticsFlowLayout, margin: CGFloat
    ) -> (node: String?, link: String?) {
        FlowGeometry(layout: layout, margin: margin).hit(at: point)
    }

    private struct FlowGeometry {
        let layout: StatisticsFlowLayout
        let nodes: [String: StatisticsFlowNodeLayout]
        let nodeBounds: [(id: String, bounds: CGRect)]
        let bands: [String: Path]
        let bandBounds: [(id: String, bounds: CGRect)]

        init(layout: StatisticsFlowLayout, margin: CGFloat) {
            self.layout = layout
            nodes = Dictionary(layout.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            nodeBounds = layout.nodes.map { ($0.id, StatisticsFlowView.rect($0, margin: margin)) }
            var paths: [String: Path] = [:]
            var bounds: [(id: String, bounds: CGRect)] = []
            for link in layout.links {
                let band = StatisticsFlowView.curve(link, margin: margin)
                    .strokedPath(StrokeStyle(lineWidth: max(1, CGFloat(link.width))))
                paths[link.id] = band
                bounds.append((link.id, band.boundingRect))
            }
            bands = paths
            bandBounds = bounds
        }

        func hit(at point: CGPoint) -> (node: String?, link: String?) {
            for node in nodeBounds.reversed() where node.bounds.contains(point) { return (node.id, nil) }
            for link in bandBounds.reversed() where link.bounds.contains(point) {
                if bands[link.id]?.contains(point) == true { return (nil, link.id) }
            }
            return (nil, nil)
        }
    }

    @MainActor
    private final class FlowGeometryCache {
        private var source: StatisticsFlow?
        private var size: CGSize?
        private var value: FlowGeometry?

        func prepare(flow: StatisticsFlow, size: CGSize) -> FlowGeometry {
            if source == flow, self.size == size, let value { return value }
            let interval = NativePerformance.begin("Sankey.layout")
            defer { NativePerformance.end("Sankey.layout", interval) }
            let layout = StatisticsFlowLayout(flow: flow, width: size.width, height: size.height)
            let next = FlowGeometry(layout: layout, margin: CGFloat(StatisticsFlowLayout.margin))
            source = flow
            self.size = size
            value = next
            return next
        }
    }

    /// The node's rectangle in view coordinates; at least 1 pt tall, as on the web.
    private nonisolated static func rect(_ node: StatisticsFlowNodeLayout, margin: CGFloat) -> CGRect {
        CGRect(
            x: margin + CGFloat(node.x0), y: margin + CGFloat(node.y0),
            width: CGFloat(node.x1 - node.x0), height: max(1, CGFloat(node.y1 - node.y0)))
    }
    /// The link's centre line: the web `sankeyLinkPath` curve, M sx,y0 C mx,y0 mx,y1 tx,y1.
    private nonisolated static func curve(_ link: StatisticsFlowLinkLayout, margin: CGFloat) -> Path {
        let sx = margin + CGFloat(link.sourceX)
        let tx = margin + CGFloat(link.targetX)
        let mx = (sx + tx) / 2
        let sy = margin + CGFloat(link.sourceY)
        let ty = margin + CGFloat(link.targetY)
        var path = Path()
        path.move(to: CGPoint(x: sx, y: sy))
        path.addCurve(to: CGPoint(x: tx, y: ty), control1: CGPoint(x: mx, y: sy), control2: CGPoint(x: mx, y: ty))
        return path
    }
    /// A node's spoken value: its total, then each outgoing band ("€400 to Groceries").
    static func spokenValue(
        node: StatisticsFlow.Node, flow: StatisticsFlow, label: (StatisticsFlow.Node) -> String,
        amount: (Decimal) -> String, flowsTo: (String, String) -> String
    ) -> String {
        let names = Dictionary(flow.nodes.map { ($0.id, label($0)) }, uniquingKeysWith: { first, _ in first })
        let outgoing = flow.links.filter { $0.source == node.id }.map { link in
            flowsTo(amount(link.value), names[link.target] ?? link.target)
        }
        return ([amount(node.value)] + outgoing).joined(separator: "; ")
    }

    private func label(_ node: StatisticsFlow.Node) -> String {
        Self.label(node, strings: strings)
    }

    /// A node's name: the localized income, spending and remainder nodes, and categories as
    /// "Housing › Mortgage" like the other pages (UI audit #34).
    static func label(_ node: StatisticsFlow.Node, strings: any Localizing) -> String {
        let keys = [
            "__income__": "income", "__spending__": "spending", "__funding_gap__": "fundingGap",
            "__uncategorised__": "uncategorised", "__other__": "other", "__savings__": "savings",
        ]
        return keys[node.id].map { strings.t("statsPage.sankey.\($0)") } ?? CategoryPathText.display(node.label)
    }
    private func color(_ node: StatisticsFlow.Node) -> Color {
        let key = node.id.hasPrefix("cat:") ? node.label : node.id
        let root =
            key.split(separator: ":", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces)
            .uppercased() ?? ""
        var hash: Int32 = 0
        for character in root.utf16 { hash = hash &* 31 &+ Int32(character) }
        let p = theme.palette
        return Color(
            token: [p.chart1, p.chart2, p.chart3, p.chart4, p.chart5, p.chart6, p.chart7, p.chart8][
                Int(abs(Int64(hash)) % 8)])
    }
}

/// The flow as a list of links under the chart: the accessible, readable form of the diagram
/// (UI audit #249). Separate from the chart so the chart's fixed height does not clip it.
struct StatisticsFlowTable: View {
    let flow: StatisticsFlow
    let settings: NativeAppSettings
    let currency: CurrencyCode
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme

    var body: some View {
        if !theme.isPrintReport && !flow.links.isEmpty {
            DisclosureGroup(strings.t(.statsPageTabFlow) + " · " + String(flow.links.count)) {
                let names = Dictionary(flow.nodes.map { ($0.id, StatisticsFlowView.label($0, strings: strings)) }, uniquingKeysWith: { first, _ in first })
                VStack(spacing: 8) {
                    ForEach(Array(flow.links.enumerated()), id: \.offset) { _, link in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(names[link.source] ?? link.source)
                            Image(systemName: "arrow.right").foregroundStyle(theme.secondaryLabel)
                            Text(names[link.target] ?? link.target)
                            Spacer()
                            MoneyText(amount: link.value, currency: currency, settings: settings, signed: false, colored: false)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(names[link.source] ?? link.source)
                        .accessibilityValue(strings.t(.statsPageSankeyFlowsTo, [
                            "amount": MoneyText.text(link.value, currency: currency, settings: settings, signed: false),
                            "name": names[link.target] ?? link.target
                        ]))
                    }
                }.font(.visionCallout).padding(.top, 10)
            }
        }
    }
}

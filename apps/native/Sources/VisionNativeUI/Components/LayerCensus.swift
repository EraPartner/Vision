public import AppKit
public import QuartzCore

/// The layers of a tree that Core Animation cannot draw straight into the window: each one makes
/// the render server draw a part of the picture into a texture of its own first (an offscreen
/// pass) or sample what lies behind it. While anything under or in such a layer moves, that work is
/// done again for every frame, so a screen should have few of them and none by accident.
///
/// The perf run writes a census of every page it visits, and the tests use one to keep the cheap
/// form of a view cheap. Hidden and fully transparent layers cost nothing and are left out.
public struct LayerCensus: Sendable {
    public enum Cost: String, CaseIterable, Sendable {
        /// `CALayer.mask`: the layer and its mask are drawn apart and combined.
        case mask
        /// A filter on the layer (a blur, a shadow of drawn content).
        case filter
        /// A material: it samples and blurs what is behind it.
        case backdrop
        /// Several things faded as one (`opacity` over a subtree).
        case groupOpacity
        /// A shadow without a `shadowPath` is worked out from the drawn pixels, except that of one plain shape.
        case shadowWithoutPath
        /// Content clipped to rounded corners.
        case roundedClip
    }

    public struct Entry: Sendable {
        public let cost: Cost
        /// The layer's class and, for a view's layer, the view's class.
        public let layer: String
        /// What the cost depends on: the opacity, the filters, the shadow.
        public let detail: String
        public let size: CGSize
    }

    public private(set) var layers = 0
    public private(set) var entries: [Entry] = []

    public init(of root: CALayer) { visit(root) }

    public func count(_ cost: Cost) -> Int { entries.count { $0.cost == cost } }

    private mutating func visit(_ layer: CALayer) {
        guard !layer.isHidden, layer.opacity > 0 else { return }
        layers += 1
        if layer.mask != nil { add(.mask, layer, "") }
        let filters = (layer.filters ?? []).map { String(describing: $0) }
        if !filters.isEmpty { add(.filter, layer, filters.joined(separator: ", ")) }
        if String(describing: type(of: layer)).contains("Backdrop") { add(.backdrop, layer, "") }
        if layer.opacity < 1, layer.allowsGroupOpacity, Self.drawn(in: layer) > 1 {
            add(.groupOpacity, layer, "opacity \(layer.opacity)")
        }
        if layer.shadowOpacity > 0, layer.shadowPath == nil, layer.shadowColor != nil,
            layer.contents != nil || layer.sublayers?.isEmpty == false
        {
            add(
                .shadowWithoutPath, layer,
                "radius \(layer.shadowRadius), alpha \(Double(layer.shadowOpacity) * Double(layer.shadowColor?.alpha ?? 0))")
        }
        if layer.masksToBounds, layer.cornerRadius > 0, layer.sublayers?.isEmpty == false {
            add(.roundedClip, layer, "radius \(layer.cornerRadius)")
        }
        for sublayer in layer.sublayers ?? [] { visit(sublayer) }
    }

    private mutating func add(_ cost: Cost, _ layer: CALayer, _ detail: String) {
        var name = String(describing: type(of: layer))
        if let view = layer.delegate as? NSView { name += " of \(type(of: view))" }
        entries.append(Entry(cost: cost, layer: name, detail: detail, size: layer.bounds.size))
    }

    /// How many things a layer and its sublayers draw, counted up to 2: one thing can be faded as
    /// it is drawn, several have to be drawn together first.
    private static func drawn(in layer: CALayer) -> Int {
        guard !layer.isHidden, layer.opacity > 0 else { return 0 }
        var count = 0
        if layer.contents != nil || layer.backgroundColor != nil || layer.borderWidth > 0 { count += 1 }
        if layer is CAGradientLayer || layer is CAShapeLayer || layer is CAMetalLayer { count += 1 }
        for sublayer in layer.sublayers ?? [] where count < 2 { count += drawn(in: sublayer) }
        if let replicator = layer as? CAReplicatorLayer { count *= replicator.instanceCount }
        return min(count, 2)
    }
}

/// The views of the shell's background that the perf run looks at one by one.
public enum AtmosphereView: Sendable {
    case background, material

    public init?(_ view: NSView) {
        switch view {
        case is AuroraBlobLayerView, is AuroraGrainLayerView: self = .background
        case is NSVisualEffectView: self = .material
        default: return nil
        }
    }
}

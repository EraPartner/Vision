import AppKit
import SwiftUI
import VisionNativeCore

/// A glass card surface as Core Animation layers: the material gradient, the embossed inset
/// edge, the frame and the outer and lift shadows. SwiftUI drew the gradient fill and the
/// gradient edge stroke into CPU bitmaps, re-rendered tile by tile while a tall card (the ledger)
/// scrolled; the render server draws these layers on the GPU, as the browser compositor draws the
/// CSS card. The look is `VisionCardBackground`'s; see there for the web sources.
struct VisionCardLayers: NSViewRepresentable {
    let style: VisionCardLayerStyle

    func makeNSView(context: Context) -> VisionCardLayerView { VisionCardLayerView() }

    func updateNSView(_ view: VisionCardLayerView, context: Context) { view.apply(style) }
}

/// One outer `box-shadow` layer: SwiftUI-style radius (half the CSS blur), offset and spread.
struct VisionCardShadow: Equatable {
    let color: CGColor
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
    var spread: CGFloat = 0
}

struct VisionCardLayerStyle: Equatable {
    let cornerRadius: CGFloat
    /// The material's `linear-gradient(angle, stops…)`.
    let fillColors: [CGColor]
    let fillLocations: [Double]
    /// CSS degrees: 180 runs top to bottom, 135 from the top-left to the bottom-right corner.
    let fillAngle: Double
    /// The inset edge: the top highlight and the bottom hairline.
    let edgeTop: CGColor
    let edgeBottom: CGColor
    let frame: CGColor
    /// The outer shadows, painted only outside the card.
    let shadows: [VisionCardShadow]
    /// The interactive card's hover lift; `nil` on a static card.
    let lift: VisionCardShadow?
    /// The hover transition in seconds, or `nil` to change at once.
    let transitionDuration: Double?
    let transitionCurve: BezierCurve
}

/// Hosts the card layers. The view takes no clicks, so the card's content stays interactive.
@MainActor final class VisionCardLayerView: NSView {
    private let host = CALayer()
    private let fillLayer = CAGradientLayer()
    private let frameLayer = CALayer()
    /// The pre-rendered chrome (`VisionCardChrome`): the outer shadows with the card cut out (a CSS `box-shadow` is not
    /// painted under its box, so the translucent surface does not darken over its own shadow), the hover lift and the inset
    /// edge. Each is one stretchable image shared by every card of the same style. As layers with a mask, they cost two
    /// passes of the window server per card in every frame.
    private let shadowLayer = CALayer()
    private let liftLayer = CALayer()
    private let edgeLayer = CALayer()
    /// The images last set on the three chrome layers, so an unchanged style sets nothing.
    private var chromeImages: [CGImage?] = [nil, nil, nil]
    private var style: VisionCardLayerStyle?
    private struct GeometryKey: Equatable {
        let bounds: CGRect
        let radius: CGFloat
        let angle: Double
    }
    private var geometryKey: GeometryKey?

    init() {
        super.init(frame: .zero)
        // Layer-hosting: the origin is bottom-left, so "top" is y = 1 in unit coordinates.
        layer = host
        wantsLayer = true
        host.masksToBounds = false
        fillLayer.cornerCurve = .continuous
        fillLayer.masksToBounds = true
        frameLayer.cornerCurve = .continuous
        frameLayer.borderWidth = 1
        for layer in [shadowLayer, liftLayer, fillLayer, edgeLayer, frameLayer] { host.addSublayer(layer) }
    }

    @available(*, unavailable)
    // lint:allow fatal-error required init(coder:) is never used, no storyboard decoding
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for layer in [host, fillLayer, frameLayer] { layer.contentsScale = scale }
        updateChrome()
    }

    func apply(_ style: VisionCardLayerStyle) {
        guard style != self.style else { return }
        let previous = self.style
        let duration = previous == nil ? nil : style.transitionDuration
        self.style = style
        CATransaction.begin()
        if let duration {
            CATransaction.setAnimationDuration(duration)
            let curve = style.transitionCurve
            CATransaction.setAnimationTimingFunction(
                CAMediaTimingFunction(
                    controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2)))
        } else {
            CATransaction.setDisableActions(true)
        }
        let fill = Self.premultipliedStops(colors: style.fillColors, locations: style.fillLocations)
        fillLayer.colors = fill.colors
        fillLayer.locations = fill.locations.map { NSNumber(value: $0) }
        frameLayer.borderColor = style.frame
        updateChrome()
        CATransaction.commit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let style else { return }
        // Hover changes colours, not geometry. Keep the gradient's coordinates until the size or the recipe changes.
        let key = GeometryKey(bounds: bounds, radius: style.cornerRadius, angle: style.fillAngle)
        guard key != geometryKey else { return }
        geometryKey = key
        let interval = NativePerformance.begin("Cards.geometry")
        defer { NativePerformance.end("Cards.geometry", interval) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = bounds
        frameLayer.frame = bounds
        let (start, end) = Self.gradientPoints(angle: style.fillAngle, size: bounds.size)
        fillLayer.startPoint = start
        fillLayer.endPoint = end
        fillLayer.cornerRadius = style.cornerRadius
        frameLayer.cornerRadius = style.cornerRadius
        updateChrome()
        CATransaction.commit()
    }

    /// Runs inside the caller's transaction, so a hover change cross-fades the images over the card's transition.
    private func updateChrome() {
        guard let style, !bounds.isEmpty else { return }
        let scale = window?.backingScaleFactor ?? 2
        let slices = VisionCardChrome.slices(for: style, size: bounds.size, scale: scale)
        for (index, (layer, slice)) in [
            (shadowLayer, slices.shadows), (liftLayer, slices.lift), (edgeLayer, slices.edge),
        ].enumerated() {
            let actions = CATransaction.disableActions()
            CATransaction.setDisableActions(true)
            layer.frame = bounds.insetBy(dx: -slice.margin, dy: -slice.margin)
            layer.contentsScale = scale
            layer.contentsCenter = slice.center
            CATransaction.setDisableActions(actions)
            // Contents keep the caller's actions: a hover change cross-fades the images.
            if chromeImages[index] !== slice.image {
                chromeImages[index] = slice.image
                layer.contents = slice.image
            }
        }
    }

    /// Sub-stops per gradient segment for `premultipliedStops`.
    private nonisolated static let premultipliedSteps = 12

    /// CSS interpolates gradient stops in premultiplied alpha; `CAGradientLayer` mixes the raw
    /// components. Between the glass highlight (near white at 0.04) and the surface (dark at
    /// 0.78) the raw mix runs through a bright, half-opaque grey: a diagonal sheen across the
    /// top-left of every Full effects card that the web card does not have. Each segment is
    /// split into sub-stops whose colours are the premultiplied mix, un-premultiplied again, so
    /// the layer's linear steps between them stay within a few levels of the CSS curve.
    nonisolated static func premultipliedStops(colors: [CGColor], locations: [Double]) -> (colors: [CGColor], locations: [Double]) {
        guard colors.count == locations.count, colors.count > 1,
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return (colors, locations) }
        let rgba: [[CGFloat]] = colors.compactMap { color in
            guard let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
                let parts = converted.components, parts.count == 4
            else { return nil }
            return parts
        }
        guard rgba.count == colors.count else { return (colors, locations) }
        // Nothing to correct when every stop has the same alpha.
        guard rgba.contains(where: { abs($0[3] - rgba[0][3]) > 0.001 }) else { return (colors, locations) }
        var outColors: [CGColor] = []
        var outLocations: [Double] = []
        for index in 0..<(rgba.count - 1) {
            let from = rgba[index]
            let to = rgba[index + 1]
            let steps = index == rgba.count - 2 ? premultipliedSteps + 1 : premultipliedSteps
            for step in 0..<steps {
                let t = CGFloat(step) / CGFloat(premultipliedSteps)
                let alpha = from[3] + (to[3] - from[3]) * t
                let channel = { (i: Int) -> CGFloat in
                    let premultiplied = from[i] * from[3] + (to[i] * to[3] - from[i] * from[3]) * t
                    return alpha > 0 ? min(1, max(0, premultiplied / alpha)) : 0
                }
                outColors.append(CGColor(colorSpace: space, components: [channel(0), channel(1), channel(2), alpha]) ?? colors[index])
                outLocations.append(locations[index] + (locations[index + 1] - locations[index]) * Double(t))
            }
        }
        return (outColors, outLocations)
    }

    /// The CSS gradient line of `angle` for a box of `size`, as unit points of a bottom-up layer:
    /// through the centre, long enough that the perpendiculars through the corners mark 0 % and
    /// 100 % (`|w sin a| + |h cos a|`). A unit-square diagonal would tilt the stripes on a wide card.
    static func gradientPoints(angle: Double, size: CGSize) -> (CGPoint, CGPoint) {
        let radians = angle * Double.pi / 180
        let dx = sin(radians)
        let dy = cos(radians)
        let width = max(1, Double(size.width))
        let height = max(1, Double(size.height))
        let half = (abs(width * dx) + abs(height * dy)) / 2
        // Offsets from the centre in points, y upwards (CSS 0 degrees points up).
        let ox = dx * half / width
        let oy = dy * half / height
        return (CGPoint(x: 0.5 - ox, y: 0.5 - oy), CGPoint(x: 0.5 + ox, y: 0.5 + oy))
    }
}

/// One stretchable image: a card of `size` in a picture with `margin` points of room on every side. Stretching its centre
/// point to a card draws the same pixels as an image of the whole card: within `VisionCardChrome`'s core of a corner nothing
/// is stretched, and beyond it every row and column is the same. A side that is shorter than two cores has its own length.
struct VisionCardChromeSlice {
    let image: CGImage?
    let margin: CGFloat
    let size: CGSize

    /// The one-point centre, in unit coordinates of the image.
    var center: CGRect {
        let (width, height) = (size.width + 2 * margin, size.height + 2 * margin)
        return CGRect(
            x: (width / 2).rounded(.down) / width, y: (height / 2).rounded(.down) / height, width: 1 / width,
            height: 1 / height)
    }
}

struct VisionCardChromeSlices {
    let shadows: VisionCardChromeSlice
    let lift: VisionCardChromeSlice
    let edge: VisionCardChromeSlice
}

/// Renders and caches card chrome slices per style, scale and, for a low or narrow card, size.
@MainActor enum VisionCardChrome {
    private static var cache: [VisionCardChromeKey: VisionCardChromeSlices] = [:]
    /// More than the app shows at once; past it the cache starts over.
    private static let capacity = 64
    /// Shadows are not painted further out than this.
    private static let reach: CGFloat = 96

    static func slices(for style: VisionCardLayerStyle, size: CGSize, scale: CGFloat) -> VisionCardChromeSlices {
        let radius = style.cornerRadius
        let farthest = (style.shadows + [style.lift].compactMap(\.self)).map(extent).max() ?? 0
        let size = drawn(size, core: cornerSpan(radius) + max(farthest, edgeInset))
        let key = VisionCardChromeKey(style, size: size, scale: scale)
        if let cached = cache[key] { return cached }
        let made = VisionCardChromeSlices(
            shadows: slice(shadows: style.shadows, radius: radius, size: size, scale: scale),
            lift: slice(shadows: [style.lift].compactMap(\.self), radius: radius, size: size, scale: scale),
            edge: edgeSlice(style, size: size, scale: scale))
        if cache.count >= capacity { cache.removeAll() }
        cache[key] = made
        return made
    }

    /// How far along each edge a continuous corner curves: about 1.53 times its radius, not the
    /// radius itself, so the unstretched caps must cover that much.
    private static func cornerSpan(_ radius: CGFloat) -> CGFloat { (1.6 * radius).rounded(.up) }

    /// The inset edge ends this far inside the card.
    private static let edgeInset: CGFloat = 2

    /// The size to draw for a card of `size`: no side longer than two cores and the point between them.
    private static func drawn(_ size: CGSize, core: CGFloat) -> CGSize {
        CGSize(width: min(size.width, 2 * core + 1), height: min(size.height, 2 * core + 1))
    }

    /// How far a shadow reaches past the card: its offset, spread and three blur radii.
    private static func extent(_ shadow: VisionCardShadow) -> CGFloat {
        guard shadow.color.alpha > 0 else { return 0 }
        return (abs(shadow.x) + abs(shadow.y) + max(0, shadow.spread) + 3 * shadow.radius).rounded(.up)
    }

    private static func slice(
        shadows: [VisionCardShadow], radius: CGFloat, size: CGSize, scale: CGFloat
    ) -> VisionCardChromeSlice {
        let extent = shadows.map(extent).max() ?? 0
        let margin = min(reach, extent)
        let size = drawn(size, core: cornerSpan(radius) + extent)
        let full = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
        guard extent > 0, let context = bitmap(size: full, scale: scale) else {
            return VisionCardChromeSlice(image: nil, margin: margin, size: size)
        }
        let card = CGRect(origin: CGPoint(x: margin, y: margin), size: size)
        // Each shape is filled far off the image and casts its shadow back onto it, so only the
        // shadow lands (a spread shape would otherwise paint a ring around the card).
        let away = full.width + 64
        for shadow in shadows where shadow.color.alpha > 0 {
            let shape = card.insetBy(dx: -shadow.spread, dy: -shadow.spread).offsetBy(dx: away, dy: 0)
            context.saveGState()
            // Shadow offset and blur are in device pixels, outside the scale transform. A layer's
            // `shadowRadius` is half the blur Core Graphics takes; y is already upwards here.
            context.setShadow(
                offset: CGSize(width: (shadow.x - away) * scale, height: -shadow.y * scale),
                blur: 2 * shadow.radius * scale, color: shadow.color)
            context.addPath(path(shape, radius: max(0, radius + shadow.spread)))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fillPath()
            context.restoreGState()
        }
        // A CSS `box-shadow` is not painted under its box.
        context.setBlendMode(.clear)
        context.addPath(path(card, radius: radius))
        context.fillPath()
        return VisionCardChromeSlice(image: context.makeImage(), margin: margin, size: size)
    }

    /// The inset edge: a 1 pt line 1 pt inside the card, the top highlight fading out within one
    /// corner radius of the top and the bottom hairline within one of the bottom (`0 1px 0 … inset` lights the curve of the
    /// corners, not the sides).
    private static func edgeSlice(_ style: VisionCardLayerStyle, size: CGSize, scale: CGFloat) -> VisionCardChromeSlice {
        let radius = style.cornerRadius
        let size = drawn(size, core: cornerSpan(radius) + edgeInset)
        guard style.edgeTop.alpha > 0 || style.edgeBottom.alpha > 0, min(size.width, size.height) > 2 * edgeInset,
            let context = bitmap(size: size, scale: scale), let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return VisionCardChromeSlice(image: nil, margin: 0, size: size) }
        let card = CGRect(origin: .zero, size: size)
        let line = path(card.insetBy(dx: 1.5, dy: 1.5), radius: max(0, radius - 1.5))
            .copy(strokingWithWidth: 1, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
        context.addPath(line)
        context.clip()
        let reach = min(0.5, radius / size.height)
        // Fade each edge to its own colour at alpha 0, not to `clear` (black): a fade to black would darken the rim.
        let colors = [
            style.edgeTop, style.edgeTop.copy(alpha: 0) ?? CGColor.clear,
            style.edgeBottom.copy(alpha: 0) ?? CGColor.clear, style.edgeBottom,
        ]
        guard
            let gradient = CGGradient(
                colorsSpace: space, colors: colors as CFArray, locations: [0, reach, 1 - reach, 1])
        else { return VisionCardChromeSlice(image: nil, margin: 0, size: size) }
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: 0, y: 0), options: [])
        return VisionCardChromeSlice(image: context.makeImage(), margin: 0, size: size)
    }

    private static func bitmap(size: CGSize, scale: CGFloat) -> CGContext? {
        let (width, height) = (Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up)))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        return context
    }

    /// The continuous rounded rectangle SwiftUI's `RoundedRectangle(style: .continuous)` draws.
    private static func path(_ rect: CGRect, radius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
    }
}

/// What the chrome of a style depends on. Every card asks for its slices whenever it lays out or
/// changes style, so the key is plain numbers, not text (consolidated-95 #18).
struct VisionCardChromeKey: Hashable {
    /// A colour to four decimals per component, in its own colour space.
    private struct Tone: Hashable {
        let components: [Int]
        let space: String?

        init(_ color: CGColor) {
            components = (color.components ?? []).map { Int(($0 * 10_000).rounded()) }
            space = color.colorSpace?.name as String?
        }
    }

    private struct Shadow: Hashable {
        let tone: Tone
        let measures: [CGFloat]

        init(_ shadow: VisionCardShadow) {
            tone = Tone(shadow.color)
            measures = [shadow.radius, shadow.x, shadow.y, shadow.spread]
        }
    }

    /// The scale, the corner radius and the size.
    private let measures: [CGFloat]
    private let shadows: [Shadow]
    private let lift: Shadow?
    private let edgeTop: Tone
    private let edgeBottom: Tone

    init(_ style: VisionCardLayerStyle, size: CGSize, scale: CGFloat) {
        measures = [scale, style.cornerRadius, size.width, size.height]
        shadows = style.shadows.map(Shadow.init)
        lift = style.lift.map(Shadow.init)
        edgeTop = Tone(style.edgeTop)
        edgeBottom = Tone(style.edgeBottom)
    }
}

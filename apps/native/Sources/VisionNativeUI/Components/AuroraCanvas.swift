import AppKit
import Metal
import QuartzCore
import SwiftUI
import Synchronization
import VisionNativeCore

private struct VisionCanvasTintKey: EnvironmentKey {
    static let defaultValue = false
}

private struct VisionStaticAtmosphereKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// `data-tint="wealth"` under `/portfolio`: the CSS blobs swap their hues.
    var visionWealthCanvasTint: Bool {
        get { self[VisionCanvasTintKey.self] }
        set { self[VisionCanvasTintKey.self] = newValue }
    }

    /// `fx-static-atmosphere`: a large display holds the atmosphere still.
    var visionStaticAtmosphere: Bool {
        get { self[VisionStaticAtmosphereKey.self] }
        set { self[VisionStaticAtmosphereKey.self] = newValue }
    }
}

/// `.liquid-canvas` (index.css) and `ShaderAurora` (ADR-071, ADR-075): the radial wash, the
/// two drifting colour blobs, the grain and, on the Enhanced tier, the WebGL fbm aurora as a
/// Metal shader. Hidden on Reduced, with Reduce Transparency or Increase Contrast.
struct AuroraCanvas: View {
    @Environment(\.visionTheme) private var theme
    @Environment(\.visionVisualEffects) private var visualEffects
    @Environment(\.visionFullEffects) private var fullEffects
    @Environment(\.visionWealthCanvasTint) private var wealth
    @Environment(\.visionStaticAtmosphere) private var staticAtmosphere
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    /// Key, on screen and the app shown: the aurora pauses on its last frame otherwise, as the
    /// web pauses when `document.hidden || !document.hasFocus()` (`fx-idle-atmosphere`).
    @State private var windowLive = true
    /// The shader program is compiled and drawing (`fx-webgl-live`): it draws the blobs itself.
    @State private var shaderLive = false

    /// tokens.css `--aurora-*-alpha` and `--grain-alpha` (light, dark): `DesignTokens.Atmosphere`.
    private var alphas: (primary: Double, accent: Double, wash: Double, grain: Double) {
        let dark = theme.isDark
        return (
            DesignTokens.Atmosphere.primaryAlpha.value(isDark: dark),
            DesignTokens.Atmosphere.accentAlpha.value(isDark: dark),
            DesignTokens.Atmosphere.washAlpha.value(isDark: dark),
            DesignTokens.Atmosphere.grainAlpha.value(isDark: dark)
        )
    }

    var body: some View {
        if visualEffects == .reduced || reduceTransparency || contrast == .increased {
            EmptyView()
        } else {
            let enhanced = visualEffects == .enhanced
            // `fx-modal-open` holds the drift and the shader as `fx-idle-atmosphere` does.
            let live = UserPresence.shared.permitsDecorativeMotion(
                windowIsLive: windowLive, modalIsOpen: VisionModalRegistry.shared.isOpen)
            // Enhanced without Full effects keeps the blobs at rest (21775a26); static
            // atmosphere and reduced motion hold.
            let drift = (!enhanced || fullEffects) && !staticAtmosphere && !reduceMotion
            // One animator (ADR-255): while the shader draws the blobs, the layers step aside.
            let shaderBlobs = enhanced && shaderLive
            // Thermal `.fair` halves the shader's rate (`.serious` and Low Power Mode hold it).
            let rateDivisor = UserPresence.shared.throttlesDecoration ? 2 : 1
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    // The wash is the blob host's bottom layer; it stays when the shader draws the blobs. The grain is
                    // the top one, except over the shader.
                    AuroraBlobs(
                        size: proxy.size, page: Color(token: theme.glass.detailTint), wash: theme.primary.opacity(alphas.wash),
                        first: wealth ? theme.accent : theme.primary,
                        second: wealth ? theme.primary : theme.accent,
                        firstAlpha: alphas.primary, secondAlpha: alphas.accent, grain: enhanced ? nil : alphas.grain,
                        blobsHidden: shaderBlobs,
                        animated: drift && !shaderBlobs, running: live && !shaderBlobs
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    if enhanced {
                        AuroraShaderView(
                            primary: theme.palette.primary, accent: theme.palette.accent,
                            blobs: AuroraShaderBlobs(
                                first: wealth ? theme.palette.accent : theme.palette.primary,
                                second: wealth ? theme.palette.primary : theme.palette.accent,
                                firstAlpha: alphas.primary, secondAlpha: alphas.accent, drift: drift),
                            noiseAlpha: theme.isDark ? 0.5 : 0.6,
                            animated: !staticAtmosphere && !reduceMotion, live: live,
                            framesPerSecond: AuroraShaderClock.framesPerSecond / rateDivisor,
                            onLive: { shaderLive = $0 }
                        )
                        .onDisappear { shaderLive = false }
                        AuroraGrain(size: proxy.size, opacity: alphas.grain)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
            .background { WindowLivenessProbe { windowLive = $0 } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// `::before` / `::after`: radial blobs drifting with `aurora-drift-a` (64 s) and
/// `aurora-drift-b` (76 s), infinite alternate on `--ease-in-out-quart`, in steps too small to see
/// (`AuroraBlobDrift.steps`): every step makes the render server put the whole window together
/// again, with every glass surface over the blobs. The caller turns `animated` off for static atmosphere,
/// Reduce Motion, Enhanced without Full effects and while the shader draws the blobs. Core
/// Animation plays the drift in the render server, as the browser compositor plays the CSS keyframes, so the app
/// does no per-frame work for it.
private struct AuroraBlobs: NSViewRepresentable {
    let size: CGSize
    /// The colour of the page under the blobs.
    let page: Color
    /// The wash colour at its token alpha.
    let wash: Color
    let first: Color
    let second: Color
    let firstAlpha: Double
    let secondAlpha: Double
    /// The opacity of the grain over the blobs, or `nil` where something else lies between.
    let grain: Double?
    /// The shader draws the blobs; the wash stays.
    let blobsHidden: Bool
    let animated: Bool
    /// The window is live; the drift holds its position while it is not.
    let running: Bool

    func makeNSView(context: Context) -> AuroraBlobLayerView { AuroraBlobLayerView() }

    static func dismantleNSView(_ view: AuroraBlobLayerView, coordinator: ()) { view.stop() }

    func updateNSView(_ view: AuroraBlobLayerView, context: Context) {
        view.apply(
            AuroraBlobLayerView.State(
                size: size, page: NSColor(page).cgColor, wash: NSColor(wash).cgColor, first: NSColor(first.opacity(firstAlpha)).cgColor,
                second: NSColor(second.opacity(secondAlpha)).cgColor, grain: grain, blobsHidden: blobsHidden, animated: animated,
                running: running))
    }
}

/// The wash and two radial blob layers with their drift animations. The drift clock counts only the time
/// the drift ran, so a pause holds the blobs where they are and a resume, or a new canvas size,
/// continues from there (`animation-play-state: paused`).
@MainActor final class AuroraBlobLayerView: NSView {
    struct State: Equatable {
        let size: CGSize
        let page: CGColor
        let wash: CGColor
        let first: CGColor
        let second: CGColor
        let grain: Double?
        let blobsHidden: Bool
        let animated: Bool
        let running: Bool
    }

    private static let driftKey = "aurora-drift"
    private let host = CALayer()
    private let washLayer = CAGradientLayer()
    private let firstBlob = CAGradientLayer()
    private let secondBlob = CAGradientLayer()
    private let grain = AuroraGrainTiles()
    private var clock = AuroraDriftClock()
    private var state: State?

    override init(frame: NSRect) {
        super.init(frame: frame)
        host.masksToBounds = true
        // The render server keeps the page colour, the wash, the blobs and the grain as one picture until a blob takes its
        // next step. Everything that moves on a page is drawn over them, and each frame put them together anew. The
        // gradients are soft and the grain has one pixel for each point, so the picture needs no more.
        host.shouldRasterize = true
        host.rasterizationScale = 1
        // `radial-gradient(120rem 60rem at 70% -20%, primary / wash, transparent 60%)`: an ellipse
        // of 1920 by 960 pt radii, clear from 60 % of them. A radial `CAGradientLayer` reaches its
        // bounds' edges at `endPoint` (1, 1), so the layer is the ellipse's 3840 by 1920 pt box.
        // The render server fills it; no window-sized backing store is drawn for it.
        washLayer.type = .radial
        washLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        washLayer.endPoint = CGPoint(x: 1, y: 1)
        washLayer.locations = [0, 0.6]
        washLayer.contentsScale = 1
        washLayer.bounds = CGRect(x: 0, y: 0, width: 1920 * 2, height: 960 * 2)
        host.addSublayer(washLayer)
        for blob in [firstBlob, secondBlob] {
            // `radial-gradient(closest-side, colour / alpha, transparent 72%)`; a soft gradient
            // gains nothing from a Retina backing store.
            blob.type = .radial
            blob.startPoint = CGPoint(x: 0.5, y: 0.5)
            blob.endPoint = CGPoint(x: 1, y: 1)
            blob.locations = [0, 0.72]
            blob.contentsScale = 1
            host.addSublayer(blob)
        }
        host.addSublayer(grain.layer)
        // Layer-hosting: the host layer's sublayers use bottom-left coordinates.
        layer = host
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func stop() {
        clock.setRunning(false, now: CACurrentMediaTime())
        firstBlob.removeAllAnimations()
        secondBlob.removeAllAnimations()
        state = nil
    }

    func apply(_ next: State) {
        guard next != state else { return }
        let previous = state
        state = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // A gradient that ends in the same colour at alpha 0 matches the premultiplied CSS
        // interpolation towards `transparent`.
        host.backgroundColor = next.page
        washLayer.colors = [next.wash, next.wash.copy(alpha: 0) ?? next.wash]
        // Centred at 70 % across and 20 % above the top edge; the host layer runs bottom-up.
        washLayer.position = CGPoint(x: next.size.width * 0.7, y: next.size.height * 1.2)
        firstBlob.colors = [next.first, next.first.copy(alpha: 0) ?? next.first]
        secondBlob.colors = [next.second, next.second.copy(alpha: 0) ?? next.second]
        grain.layer.isHidden = next.grain == nil
        if let opacity = next.grain { grain.apply(size: next.size, opacity: Float(opacity)) }
        firstBlob.isHidden = next.blobsHidden
        secondBlob.isHidden = next.blobsHidden
        if let previous, previous.size == next.size, previous.animated == next.animated, previous.running == next.running {
            return
        }
        let now = CACurrentMediaTime()
        let moving = next.animated && next.running
        clock.setRunning(moving, now: now)
        let elapsed = next.animated ? clock.elapsed(at: now) : 0
        let width = Double(next.size.width)
        let height = Double(next.size.height)
        let first = AuroraBlobDrift.first(width: width, height: height)
        let second = AuroraBlobDrift.second(width: width, height: height)
        install(firstBlob, first, height, elapsed, moving, now, next.animated)
        install(secondBlob, second, height, elapsed, moving, now, next.animated)
    }

    private func install(
        _ blob: CAGradientLayer, _ drift: AuroraBlobDrift, _ height: Double, _ elapsed: Double, _ moving: Bool,
        _ now: CFTimeInterval, _ animated: Bool
    ) {
        let curve = DesignTokens.Ease.inOutQuart
        blob.removeAnimation(forKey: Self.driftKey)
        blob.bounds = CGRect(x: 0, y: 0, width: drift.diameter, height: drift.diameter)
        // Canvas positions run top-down; the host layer's run bottom-up.
        blob.position = CGPoint(x: drift.centerX, y: height - drift.centerY)
        // `animation: none` at rest: no transform at all, not the first keyframe's scale.
        guard animated else {
            blob.transform = CATransform3DIdentity
            return
        }
        let progress = AuroraDriftClock.progress(elapsed: elapsed, duration: drift.duration, curve: curve)
        blob.transform = Self.transform(drift.pose(at: progress))
        guard moving else { return }
        // Each place is held until the next. A smooth animation is worked out again for every frame that anything
        // else on the page asks for, so a scroll would also redraw the blobs and all the glass over them.
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.calculationMode = .discrete
        let steps = drift.steps(curve: curve)
        animation.values = steps.places.map { NSValue(caTransform3D: Self.transform($0)) }
        animation.keyTimes = steps.times.map { NSNumber(value: $0) }
        animation.duration = drift.duration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        // Started `elapsed` seconds ago, so the drift continues where the clock stands.
        animation.beginTime = blob.convertTime(now, from: nil) - elapsed
        animation.isRemovedOnCompletion = false
        blob.add(animation, forKey: Self.driftKey)
    }

    /// Scaled about the blob's centre, then offset (SwiftUI `scaleEffect` then `offset`); the
    /// offset's y is flipped for the bottom-up host layer.
    private static func transform(_ pose: (scale: Double, x: Double, y: Double)) -> CATransform3D {
        CATransform3DScale(CATransform3DMakeTranslation(pose.x, -pose.y, 0), pose.scale, pose.scale, 1)
    }
}

/// `.liquid-canvas-grain`: a tiled 160 by 160 film grain. The web tile is an SVG
/// `feTurbulence` (`fractalNoise`, base frequency 0.8, three octaves): at that frequency a noise
/// cell is about one pixel, so the tile reads as fine per-pixel grain with every channel,
/// alpha included, noisy around its middle value. Three octaves of white noise, weighted like
/// the turbulence sum, give the same grain; the pixels are premultiplied.
///
/// The tile is one 160 px image drawn over 160 pt; two replicator layers repeat it across the
/// canvas, so the render server draws one shared texture instead of a window-sized paint.
private struct AuroraGrain: NSViewRepresentable {
    let size: CGSize
    let opacity: Double

    func makeNSView(context: Context) -> AuroraGrainLayerView { AuroraGrainLayerView() }

    func updateNSView(_ view: AuroraGrainLayerView, context: Context) {
        view.apply(size: size, opacity: Float(opacity))
    }
}

@MainActor final class AuroraGrainLayerView: NSView {
    private let tiles = AuroraGrainTiles()

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Layer-hosting: the host layer's sublayers use bottom-left coordinates.
        let host = CALayer()
        host.addSublayer(tiles.layer)
        layer = host
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(size: CGSize, opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        tiles.apply(size: size, opacity: opacity)
    }
}

/// The grain's layers, for a host layer that runs bottom-up.
@MainActor final class AuroraGrainTiles {
    private static let side: CGFloat = 160
    private static let tile: CGImage? = {
        let side = 160
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 33) / Double(UInt64(1) << 31)
        }
        /// One channel: 0.5 plus the octave sum (amplitudes 1, 1/2, 1/4), halved as `fractalNoise` does.
        func channel() -> Double {
            let sum = (next() - 0.5) + (next() - 0.5) / 2 + (next() - 0.5) / 4
            return max(0, min(1, 0.5 + sum / 2))
        }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for index in 0..<(side * side) {
            let alpha = channel()
            for offset in 0..<3 { pixels[index * 4 + offset] = UInt8((channel() * alpha * 255).rounded()) }
            pixels[index * 4 + 3] = UInt8((alpha * 255).rounded())
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    /// The rows of tiles.
    let layer = CAReplicatorLayer()
    private let columns = CAReplicatorLayer()
    private let tileLayer = CALayer()
    private var size: CGSize?

    init() {
        let side = Self.side
        tileLayer.contents = Self.tile
        tileLayer.contentsGravity = .resize
        tileLayer.contentsScale = 1
        tileLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        tileLayer.anchorPoint = .zero
        columns.addSublayer(tileLayer)
        columns.instanceTransform = CATransform3DMakeTranslation(side, 0, 0)
        layer.addSublayer(columns)
        // Rows run down from the top edge, as the paint tiles from the top-left corner.
        layer.instanceTransform = CATransform3DMakeTranslation(0, -side, 0)
    }

    func apply(size next: CGSize, opacity: Float) {
        // On the tile, not on the canvas-wide host: the tiles do not overlap, so the picture is the same,
        // and the render server does not have to draw all of them apart first to fade them as one.
        if tileLayer.opacity != opacity { tileLayer.opacity = opacity }
        guard next != size else { return }
        size = next
        let side = Self.side
        columns.instanceCount = max(1, Int((next.width / side).rounded(.up)))
        layer.instanceCount = max(1, Int((next.height / side).rounded(.up)))
        tileLayer.position = CGPoint(x: 0, y: next.height - side)
    }
}

/// What the shader draws of the two blobs (auroraBlobs.ts): colours (swapped under the wealth
/// tint), token alphas and whether they drift.
nonisolated struct AuroraShaderBlobs: Equatable, Sendable {
    let first: HSLColor
    let second: HSLColor
    let firstAlpha: Double
    let secondAlpha: Double
    let drift: Bool
}

/// ShaderAurora: the same fbm fragment shader as the WebGL layer, optionally precompiled by Xcode,
/// drawn at a quarter resolution (at most 640 px wide) and about 20 fps (`FRAME_MIN_MS`); held on its
/// first frame for reduced motion or a large display, and paused while the window is
/// not key, occluded, minimised or its app hidden (`document.hidden || !hasFocus`).
struct AuroraShaderView: NSViewRepresentable {
    let primary: HSLColor
    let accent: HSLColor
    let blobs: AuroraShaderBlobs
    /// The noise layer's opacity (0.6, dark 0.5); the blobs keep their token alphas.
    let noiseAlpha: Double
    let animated: Bool
    /// The window is key, on screen and its app shown; the loop pauses on the last frame otherwise.
    let live: Bool
    /// About 20 fps (`FRAME_MIN_MS`), halved under thermal `.fair`.
    let framesPerSecond: Int
    /// The program compiled and draws, or failed and the layer blobs stay the fallback.
    let onLive: @MainActor (Bool) -> Void

    func makeCoordinator() -> AuroraPlayer { AuroraPlayer() }

    func makeNSView(context: Context) -> NSView {
        guard let device = MTLCreateSystemDefaultDevice() else { return NSView() }
        let view = AuroraMetalView(device: device)
        let player = context.coordinator
        view.onDrawableSize = { [weak player] in player?.sizeChanged() }
        view.onVisible = { [weak player] in player?.becameVisible() }
        player.attach(view)
        update(player)
        player.beginPreparation(device: device)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { update(context.coordinator) }

    static func dismantleNSView(_ view: NSView, coordinator: AuroraPlayer) {
        coordinator.stop()
        guard let view = view as? AuroraMetalView else { return }
        view.onDrawableSize = nil
        view.onVisible = nil
    }

    private func update(_ player: AuroraPlayer) {
        player.onLive = onLive
        player.show(
            AuroraFrame(
                colors: [Self.rgb(primary), Self.rgb(accent)], blobColors: [Self.rgb(blobs.first), Self.rgb(blobs.second)],
                blobs: blobs, noiseAlpha: Float(noiseAlpha), animated: animated, live: live,
                framesPerSecond: framesPerSecond))
    }

    private static func rgb(_ color: HSLColor) -> SIMD4<Float> {
        let rgb = color.rgb
        return SIMD4(Float(rgb.red), Float(rgb.green), Float(rgb.blue), 1)
    }
}

/// What a frame is drawn from, apart from the clock of a running loop. The main actor writes it
/// and the renderer reads it for each frame.
nonisolated struct AuroraFrame: Equatable, Sendable {
    /// The noise's primary and accent.
    var colors: [SIMD4<Float>]
    var blobColors: [SIMD4<Float>]
    var blobs: AuroraShaderBlobs
    var noiseAlpha: Float
    var animated: Bool
    var live: Bool
    var framesPerSecond: Int
    /// The canvas in points.
    var size: CGSize = .zero
    /// The picture in pixels, which the layer scales up to the canvas.
    var drawableSize: CGSize = .zero
}

/// The view of the shader: a Metal layer that the renderer draws into from its own queue.
final class AuroraMetalView: NSView {
    /// Set up here; from the first frame on only the renderer uses it.
    let metalLayer = CAMetalLayer()
    private(set) var drawableSize: CGSize = .zero
    var onDrawableSize: (@MainActor () -> Void)?
    /// The window came on screen again (it was minimised, covered, hidden or on another Space).
    var onVisible: (@MainActor () -> Void)?
    private var occlusionObserver: (any NSObjectProtocol)?

    init(device: any MTLDevice) {
        super.init(frame: .zero)
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        // Two drawables, not the default three: a 20 fps quarter-resolution loop never has more
        // than one frame in flight, so the third only held memory.
        metalLayer.maximumDrawableCount = 2
        // Layer-hosting: AppKit never draws into it.
        layer = metalLayer
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        guard let window else { return }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportVisibility() }  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
        }
        reportVisibility()
    }

    private func reportVisibility() {
        if window?.occlusionState.contains(.visible) == true { onVisible?() }
    }

    override func layout() {
        super.layout()
        // RESOLUTION_SCALE 0.25, capped at MAX_CANVAS_WIDTH 640; the layer upscales it.
        let width = max(1, bounds.width)
        let scale = min(0.25, 640 / width)
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        // Layout also runs when nothing moved; a new drawable size reallocates the drawables.
        guard size != drawableSize else { return }
        drawableSize = size
        onDrawableSize?()
    }
}

/// The aurora's noise grid on the GPU: filled by the `auroraLattice` kernel, and again only when
/// the drift or a new size reaches past it.
nonisolated final class AuroraLatticeBuffer {
    private let pipeline: any MTLComputePipelineState
    private var lattice: AuroraLattice?
    private var values: (any MTLBuffer)?

    init(pipeline: any MTLComputePipelineState) { self.pipeline = pipeline }

    /// Before the frame's render pass: fills the grid in `buffer` when the frame needs it. False
    /// when the GPU gives no memory or encoder.
    func prepare(_ buffer: any MTLCommandBuffer, width: Float, height: Float, time: Float) -> Bool {
        if let lattice, lattice.covers(width: width, height: height, time: time) { return true }
        let next = AuroraLattice(width: width, height: height, time: time)
        let length = next.count * MemoryLayout<Float>.stride
        lattice = nil
        if (values?.length ?? 0) < length {
            values = pipeline.device.makeBuffer(length: length, options: .storageModePrivate)
        }
        guard let values, let encoder = buffer.makeComputeCommandEncoder() else { return false }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(values, offset: 0, index: 1)
        for var layer in next.layers {
            encoder.setBytes(&layer, length: MemoryLayout<AuroraLattice.Layer>.stride, index: 0)
            encoder.dispatchThreadgroups(
                MTLSize(width: (Int(layer.size.x) + 7) / 8, height: (Int(layer.size.y) + 7) / 8, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        encoder.endEncoding()
        lattice = next
        return true
    }

    /// The grid for the fragment function of the frame.
    func bind(_ encoder: any MTLRenderCommandEncoder) {
        guard let lattice, let values else { return }
        encoder.setFragmentBytes(
            lattice.layers, length: MemoryLayout<AuroraLattice.Layer>.stride * lattice.layers.count, index: 1)
        encoder.setFragmentBuffer(values, offset: 0, index: 2)
    }
}

/// Draws the aurora's frames on a queue of its own, so that a busy main thread does not hold up
/// the aurora and the aurora takes no time from scrolling.
actor AuroraRenderer {
    nonisolated struct Uniforms {
        var resolution: SIMD2<Float>
        var time: Float
        var noiseAlpha: Float
        var first: SIMD4<Float>
        var second: SIMD4<Float>
        /// Centre x, centre y (drawable pixels, bottom-up), fade-out radius and alpha.
        var blobA: SIMD4<Float>
        var blobB: SIMD4<Float>
        var blobAColor: SIMD4<Float>
        var blobBColor: SIMD4<Float>
    }

    /// Waiting for a drawable blocks, which the shared pool's threads must not do.
    private let thread = DispatchSerialQueue(label: "vision.aurora", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { thread.asUnownedSerialExecutor() }

    /// What to draw now. The main actor writes it; every frame reads the latest.
    nonisolated let frame: Mutex<AuroraFrame>
    private let layer: CAMetalLayer
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let lattice: AuroraLatticeBuffer
    private var clock = AuroraShaderClock()
    private var drawn: AuroraFrame?

    init(
        frame: AuroraFrame, layer: CAMetalLayer, queue: any MTLCommandQueue,
        pipeline: any MTLRenderPipelineState, lattice: any MTLComputePipelineState
    ) {
        self.frame = Mutex(frame)
        self.layer = layer
        self.queue = queue
        self.pipeline = pipeline
        self.lattice = AuroraLatticeBuffer(pipeline: lattice)
    }

    /// Draws at the frame rate until the calling task is cancelled.
    func play() async {
        defer { clock.stop() }
        var next = ContinuousClock.now
        while !Task.isCancelled {
            draw(frame.withLock { $0 })
            next += Duration.seconds(1) / max(1, frame.withLock { $0.framesPerSecond })
            // A late frame is dropped, not made up for.
            next = max(next, .now)
            do { try await Task.sleep(until: next, tolerance: .milliseconds(4), clock: .continuous) } catch { return }
        }
    }

    /// One frame of a canvas at rest. A held frame is drawn once, and again when what it shows
    /// changed: an update of the surrounding view alone leaves it (consolidated-95 #20). A paused
    /// loop keeps its last frame, or draws its first.
    func rest(redraw: Bool) {
        let next = frame.withLock { $0 }
        guard redraw || drawn == nil || (!next.animated && next != drawn) else { return }
        draw(next)
    }

    private func draw(_ frame: AuroraFrame) {
        guard frame.size.width > 0, frame.size.height > 0, frame.drawableSize.width > 0 else { return }
        autoreleasepool { encode(frame) }
    }

    private func encode(_ frame: AuroraFrame) {
        if layer.drawableSize != frame.drawableSize { layer.drawableSize = frame.drawableSize }
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let texture = drawable.texture
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let time = frame.animated ? (frame.live ? clock.frame(at: CACurrentMediaTime()) : clock.seconds) : 0
        guard
            lattice.prepare(buffer, width: Float(texture.width), height: Float(texture.height), time: Float(time)),
            let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        // The blobs drift on the shader's clock and rest on a held frame (auroraBlobs.ts).
        let width = Double(frame.size.width)
        let height = Double(frame.size.height)
        let scale = Double(texture.width) / width
        let curve = DesignTokens.Ease.inOutQuart
        func circle(_ drift: AuroraBlobDrift, alpha: Double) -> SIMD4<Float> {
            let progress =
                frame.blobs.drift && frame.animated
                ? AuroraDriftClock.progress(elapsed: time, duration: drift.duration, curve: curve) : nil
            let blob = drift.circle(progress: progress)
            return SIMD4(
                Float(blob.x * scale), Float(Double(texture.height) - blob.y * scale), Float(blob.radius * scale),
                Float(alpha))
        }
        var uniforms = Uniforms(
            resolution: SIMD2(Float(texture.width), Float(texture.height)), time: Float(time),
            noiseAlpha: frame.noiseAlpha, first: frame.colors[0], second: frame.colors[1],
            blobA: circle(AuroraBlobDrift.first(width: width, height: height), alpha: frame.blobs.firstAlpha),
            blobB: circle(AuroraBlobDrift.second(width: width, height: height), alpha: frame.blobs.secondAlpha),
            blobAColor: frame.blobColors[0], blobBColor: frame.blobColors[1])
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        lattice.bind(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if drawn == nil { NativePerformance.event("AuroraFirstFrameEncoded") }
        drawn = frame
        buffer.present(drawable)
        buffer.commit()
    }
}

/// Prepares the shader and tells the renderer when to play, hold or pause.
@MainActor final class AuroraPlayer {
    var onLive: @MainActor (Bool) -> Void = { _ in }
    private var frame: AuroraFrame?
    private var renderer: AuroraRenderer?
    private weak var view: AuroraMetalView?
    private var preparation: Task<Void, Never>?
    private var playing: Task<Void, Never>?
    private final class PreparedPipeline {
        let value: any MTLRenderPipelineState
        let lattice: any MTLComputePipelineState
        init(_ value: any MTLRenderPipelineState, lattice: any MTLComputePipelineState) {
            self.value = value
            self.lattice = lattice
        }
    }
    /// Disposable, device-specific GPU objects. A cleared cache only adds preparation latency.
    private static let pipelines: NSCache<NSNumber, PreparedPipeline> = {
        let cache = NSCache<NSNumber, PreparedPipeline>()
        cache.countLimit = 2
        return cache
    }()

    func attach(_ view: AuroraMetalView) { self.view = view }

    func show(_ next: AuroraFrame) {
        frame = next
        refresh(redraw: false)
    }

    /// The drawables have a new size, so the frame at rest is drawn for it.
    func sizeChanged() { refresh(redraw: true) }

    /// A frame asked for while the window was covered may have got no drawable.
    func becameVisible() { refresh(redraw: false) }

    func beginPreparation(device: any MTLDevice) {
        preparation?.cancel()
        preparation = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard !Task.isCancelled, let self, self.view != nil else { return }
            let prepared = await self.prepare(device: device)
            guard !Task.isCancelled, let view = self.view else { return }
            if let prepared, let frame = self.frame, let queue = device.makeCommandQueue() {
                nonisolated(unsafe) let layer = view.metalLayer  // lint:allow nonisolated-unsafe a Metal layer may be drawn from any thread; only the renderer uses it from here on
                self.renderer = AuroraRenderer(
                    frame: frame, layer: layer, queue: queue, pipeline: prepared.value,
                    lattice: prepared.lattice)
                self.refresh(redraw: false)
                self.onLive(true)
            } else {
                view.isHidden = true
                self.onLive(false)
            }
            self.preparation = nil
        }
    }

    func stop() {
        preparation?.cancel()
        preparation = nil
        playing?.cancel()
        playing = nil
        renderer = nil
        view = nil
        onLive = { _ in }
    }

    /// `shaderAuroraMode`: loop, a held static frame, or paused on the last frame. The window
    /// state comes from the canvas (`WindowLivenessProbe`), so one observer serves every layer.
    private func refresh(redraw: Bool) {
        guard let view, let renderer, var next = frame else { return }
        next.size = view.bounds.size
        next.drawableSize = view.drawableSize
        renderer.frame.withLock { $0 = next }
        if AuroraPlayback.resolve(motionAllowed: next.animated, windowIsLive: next.live) == .loop {
            if playing == nil { playing = Task { await renderer.play() } }
        } else {
            playing?.cancel()
            playing = nil
            EventTask.start { await renderer.rest(redraw: redraw) }
        }
    }

    private func prepare(device: any MTLDevice) async -> PreparedPipeline? {
        let interval = NativePerformance.begin("AuroraPreparation")
        defer { NativePerformance.end("AuroraPreparation", interval) }
        do {
            let key = NSNumber(value: device.registryID)
            if let cached = Self.pipelines.object(forKey: key) { return cached }
            // Metal's asynchronous compiler does not block the main actor while compiling.
            let library: any MTLLibrary
            if let bundled = try? device.makeDefaultLibrary(bundle: .module) {
                library = bundled
            } else {
                // Builds without the optional Metal Toolchain copy the source resource.
                guard let sourceURL = Bundle.module.url(forResource: "Aurora", withExtension: "metal") else {
                    return nil
                }
                let source = try String(contentsOf: sourceURL, encoding: .utf8)
                library = try await device.makeLibrary(source: source, options: nil)
            }
            try Task.checkCancellation()
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "auroraVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "auroraFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            guard let fill = library.makeFunction(name: "auroraLattice") else { return nil }
            let filling = try await device.makeComputePipelineState(function: fill)
            let value = try await device.makeRenderPipelineState(descriptor: descriptor)
            let prepared = PreparedPipeline(value, lattice: filling)
            Self.pipelines.setObject(prepared, forKey: key)
            return prepared
        } catch {
            // As a lost WebGL context: no shader, the CSS atmosphere remains.
            return nil
        }
    }
}

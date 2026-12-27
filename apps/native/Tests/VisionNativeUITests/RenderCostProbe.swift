import AppKit
import Charts
import Metal
import Observation
import QuartzCore
import SwiftUI
import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// TEMPORARY: prints what the views cost the render server. Every case fails on purpose, because
/// the job prints only failures. Removed before the pull request is ready.
@MainActor @Suite("Render cost probe", .serialized)
struct RenderCostProbe {
    init() throws { try NativeAppKitTestApplication.prepare() }

    private struct OldEntrance: ViewModifier {
        func body(content: Content) -> some View {
            content.chartPlotStyle { plot in
                plot.mask {
                    GeometryReader { geometry in
                        Rectangle().frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
            }
        }
    }

    private struct ClipEntrance: ViewModifier {
        func body(content: Content) -> some View {
            content.chartPlotStyle { plot in plot.clipShape(Rectangle()) }
        }
    }

    private var chart: some View {
        Chart(0..<30, id: \.self) { index in
            LineMark(x: .value("x", index), y: .value("y", index * index % 17))
        }
        .frame(width: 400, height: 200)
    }

    private var texts: some View {
        VStack {
            Text("One line of text").font(.title)
            Text("Another line of text")
        }
    }

    private struct Blurred: View {
        let model: BlurModel
        var body: some View {
            VStack {
                Text("One line of text")
                Text("Another line of text")
            }
            .frame(width: 300, height: 100)
            .background(.red)
            .blur(radius: model.radius)
        }
    }

    @Observable final class BlurModel { var radius: CGFloat = 0 }

    @Test func swiftUIForms() throws {
        try report("chart plain", chart)
        try report("chart mask", chart.modifier(OldEntrance()))
        try report("chart clipShape", chart.modifier(ClipEntrance()))
        try report("chart clipped", chart.chartPlotStyle { $0.clipped() })
        try report("texts plain", texts)
        try report("texts blur 0", texts.blur(radius: 0))
        try report("texts blur 0 three times", texts.blur(radius: 0).blur(radius: 0).blur(radius: 0))
        try report("texts shadow", texts.shadow(color: .black.opacity(0.5), radius: 4, y: 1))
        try report(
            "texts two shadows",
            texts.shadow(color: .black.opacity(0.5), radius: 4, y: 1).shadow(color: .black.opacity(0.3), radius: 12))
        try report("texts shadow alpha 0", texts.shadow(color: .black.opacity(0), radius: 4, y: 1))
        try report("one text shadow", Text("One line").shadow(color: .black.opacity(0.5), radius: 4, y: 1))
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        try report("shape shadow", shape.fill(.red).shadow(color: .black.opacity(0.2), radius: 4, y: 1).frame(width: 90, height: 30))
        try report("shape shadow style", shape.fill(Color.red.shadow(.drop(color: .black.opacity(0.2), radius: 4, y: 1))).frame(width: 90, height: 30))
        try report("shape shadow alpha 0", shape.fill(.red).shadow(color: .black.opacity(0), radius: 4, y: 1).frame(width: 90, height: 30))
        try report("material", Rectangle().fill(.ultraThinMaterial).frame(width: 300, height: 56))
        try report(
            "material shadow",
            Rectangle().fill(.ultraThinMaterial).shadow(color: .black.opacity(0.2), radius: 14, y: 12)
                .frame(width: 300, height: 56))
        try report("group opacity", texts.opacity(0.8))
        try report("glass surface", VisionGlassSurface(material: .thick).frame(width: 300, height: 100))
        let theme = VisionTheme(selection: ThemeSelection(appearance: .dark))
        for full in [true, false] {
            try report(
                "page header halo, full effects \(full)",
                texts.visionCanvasTextHalo().environment(\.visionTheme, theme).environment(\.visionFullEffects, full))
        }
    }

    @Test func blurAfterADialog() throws {
        let model = BlurModel()
        let window = LayerTestWindow(Blurred(model: model))
        defer { window.close() }
        for (name, radius) in [("start", CGFloat(0)), ("open", 6), ("closed again", 0)] {
            model.radius = radius
            window.settle()
            try record("blur \(name)", window)
        }
    }

    @Test(arguments: ["/transactions", "/accounts", "/planned?show_all=true"], [ThemeAppearance.light, .dark])
    func shell(_ path: String, _ appearance: ThemeAppearance) async throws {
        let shell = NativeScreenStructureTests().makeShell(
            language: .en, appearance: appearance, planned: StaticPlannedService(rows: StaticPlannedService.sample))
        let window = LayerTestWindow(ShellRootView(model: shell), size: CGSize(width: 1280, height: 832))
        defer { window.close() }
        shell.show(path)
        await shell.settingsSettled()
        for _ in 0..<20 {
            window.settle()
            await Task.yield()
        }
        try record("\(path) \(appearance.rawValue)", window)
        if path == "/accounts" { tree("\(path) \(appearance.rawValue)", window) }
    }

    @Test func grain() throws {
        func layer(_ size: CGSize, old: Bool) throws -> (view: AuroraGrainLayerView, layer: CALayer) {
            let view = AuroraGrainLayerView()
            view.frame = CGRect(origin: .zero, size: size)
            view.apply(size: size, opacity: 0.06)
            let host = try #require(view.layer)
            if old {
                var leaf = host
                while let next = leaf.sublayers?.first { leaf = next }
                leaf.opacity = 1
                host.opacity = 0.06
            }
            return (view, host)
        }
        let small = CGSize(width: 500, height: 330)
        let renderer = try LayerRenderer(size: small, scale: 2)
        let oldSmall = try layer(small, old: true)
        let newSmall = try layer(small, old: false)
        let before = try renderer.pixels(of: oldSmall.layer)
        let after = try renderer.pixels(of: newSmall.layer)
        let largest = zip(before, after).map { abs(Int($0) - Int($1)) }.max() ?? 255
        var lines = ["grain: largest difference \(largest) of 255, \(Set(before).count) values"]
        lines.append("grain census old \(LayerCensus(of: oldSmall.layer).entries)")
        lines.append("grain census new \(LayerCensus(of: newSmall.layer).entries)")
        let size = CGSize(width: 1440, height: 900)
        let large = try LayerRenderer(size: size, scale: 2)
        for round in 0..<3 {
            let old = try layer(size, old: true)
            let oldTime = try large.milliseconds(of: old.layer)
            let new = try layer(size, old: false)
            let newTime = try large.milliseconds(of: new.layer)
            lines.append("grain round \(round): old \(oldTime) ms, new \(newTime) ms a frame")
        }
        Issue.record(Comment(rawValue: lines.joined(separator: "\n")))
    }

    // MARK: Output

    private func report(_ name: String, _ view: some View) throws {
        let window = LayerTestWindow(view.padding(20))
        defer { window.close() }
        window.settle()
        try record(name, window)
    }

    private func record(_ name: String, _ window: LayerTestWindow<some View>) throws {
        let census = LayerCensus(of: try #require(window.host.layer))
        var counts: [String: Int] = [:]
        for entry in census.entries {
            counts["\(entry.cost.rawValue) | \(entry.layer) | \(entry.detail) | \(Int(entry.size.width))x\(Int(entry.size.height))", default: 0] += 1
        }
        let lines = counts.sorted { $0.key < $1.key }.prefix(34).map { "[\(name)] \($0.value) x \($0.key)" }
        Issue.record(Comment(rawValue: (["[\(name)] \(census.layers) layers"] + lines).joined(separator: "\n")))
    }

    /// The large layers of the window, from the back to the front.
    private func tree(_ name: String, _ window: LayerTestWindow<some View>) {
        var lines: [String] = []
        func visit(_ layer: CALayer, _ depth: Int) {
            guard !layer.isHidden, layer.opacity > 0, layer.bounds.width * layer.bounds.height > 30_000, depth < 26 else { return }
            var line = "\(name) \(String(repeating: ".", count: depth))\(type(of: layer))"
            if let view = layer.delegate as? NSView { line += " of \(type(of: view))" }
            line += " \(Int(layer.bounds.width))x\(Int(layer.bounds.height))"
            if layer.opacity < 1 { line += " opacity \(layer.opacity)" }
            if layer.contents != nil { line += " contents" }
            if layer.masksToBounds { line += " clips" }
            lines.append(line)
            for sublayer in layer.sublayers ?? [] { visit(sublayer, depth + 1) }
        }
        if let root = window.host.layer { visit(root, 0) }
        for start in stride(from: 0, to: lines.count, by: 36) {
            Issue.record(Comment(rawValue: "tree \(start)\n" + lines[start..<min(start + 36, lines.count)].joined(separator: "\n")))
        }
    }
}

/// Hosts a view in an ordinary window that never takes the key state from another test.
@MainActor final class LayerTestWindow<Content: View> {
    private final class NonKeyWindow: NSWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let window: NSWindow
    let host: NSHostingView<Content>

    init(_ content: Content, size: CGSize = CGSize(width: 640, height: 420)) {
        host = NSHostingView(rootView: content)
        window = NonKeyWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
    }

    func settle() {
        for _ in 0..<20 {
            NativeAppKitTestApplication.pumpEvents(until: Date(timeIntervalSinceNow: 0.01))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        CATransaction.flush()
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}

/// Draws a layer tree with Core Animation's own renderer into a texture, as the window server does.
@MainActor final class LayerRenderer {
    private let queue: any MTLCommandQueue
    private let texture: any MTLTexture
    private let renderer: CARenderer
    private let root = CALayer()

    init(size: CGSize, scale: CGFloat) throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "This Mac has no Metal device")
        queue = try #require(device.makeCommandQueue())
        let format = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false)
        format.usage = [.renderTarget, .shaderRead]
        format.storageMode = .shared
        texture = try #require(device.makeTexture(descriptor: format))
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        root.anchorPoint = .zero
        root.bounds = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        root.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        root.backgroundColor = CGColor(gray: 0.5, alpha: 1)
        renderer.layer = root
        renderer.bounds = root.bounds
    }

    private func draw() {
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(root.bounds)
        renderer.render()
        renderer.endFrame()
    }

    private func show(_ layer: CALayer) {
        root.sublayers = nil
        layer.anchorPoint = .zero
        layer.position = .zero
        root.addSublayer(layer)
        CATransaction.flush()
    }

    private func finish() throws {
        let buffer = try #require(queue.makeCommandBuffer())
        buffer.commit()
        buffer.waitUntilCompleted()
    }

    func pixels(of layer: CALayer) throws -> [UInt8] {
        show(layer)
        draw()
        try finish()
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: texture.width * 4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }

    func milliseconds(of layer: CALayer, frames: Int = 200) throws -> Double {
        show(layer)
        for _ in 0..<10 { draw() }
        try finish()
        let start = CACurrentMediaTime()
        for _ in 0..<frames { draw() }
        try finish()
        return (CACurrentMediaTime() - start) * 1000 / Double(frames)
    }
}

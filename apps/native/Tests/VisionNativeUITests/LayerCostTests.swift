import AppKit
import Metal
import QuartzCore
import SwiftUI
import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// The cheap forms of the layers that are on every page: they ask the render server for no pass of
/// their own, and draw the picture of the form they replaced.
@MainActor @Suite("Layer costs", .serialized)
struct LayerCostTests {
    init() throws { try NativeAppKitTestApplication.prepare() }

    @Test func theCensusFindsWhatIsDrawnApart() {
        let root = CALayer()
        let masked = CALayer()
        masked.mask = CALayer()
        let faded = CALayer()
        faded.opacity = 0.5
        for _ in 0..<2 {
            let part = CALayer()
            part.backgroundColor = CGColor(gray: 0, alpha: 1)
            faded.addSublayer(part)
        }
        let shadow = CALayer()
        shadow.shadowOpacity = 1
        shadow.addSublayer(CALayer())
        // The shadow of one plain shape is known without drawing it.
        let shape = CALayer()
        shape.shadowOpacity = 1
        let hidden = CALayer()
        hidden.mask = CALayer()
        hidden.isHidden = true
        root.sublayers = [masked, faded, shadow, shape, hidden]
        let census = LayerCensus(of: root)
        #expect(census.count(.mask) == 1)
        #expect(census.count(.groupOpacity) == 1)
        #expect(census.count(.shadowWithoutPath) == 1)
        #expect(census.layers == 8)
        // One thing is faded as it is drawn, and a path says where the shadow falls.
        faded.sublayers?.last?.removeFromSuperlayer()
        shadow.shadowPath = CGPath(rect: CGRect(x: 0, y: 0, width: 9, height: 9), transform: nil)
        #expect(LayerCensus(of: root).entries.count == 1)
    }

    @Test func theGrainIsNotFadedAsOnePicture() throws {
        let size = CGSize(width: 420, height: 330)
        let view = AuroraGrainLayerView()
        view.frame = CGRect(origin: .zero, size: size)
        view.apply(size: size, opacity: 0.3)
        let host = try #require(view.layer)
        #expect(LayerCensus(of: host).entries.isEmpty)
        let renderer = try LayerRenderer(size: size)
        let picture = try renderer.pixels(of: host)
        var tile = host
        while let next = tile.sublayers?.first { tile = next }
        tile.opacity = 1
        host.opacity = 0.3
        #expect(LayerCensus(of: host).count(.groupOpacity) == 1)
        let faded = try renderer.pixels(of: host)
        #expect(Set(picture).count > 20)
        #expect(difference(picture, faded) <= 1)
    }

    /// What is on many pages casts its shadow without the window server drawing the part again to find it: a chat
    /// bubble, the halo of a title, the picked segment, the logo.
    @Test func noShadowIsWorkedOutFromTheDrawing() throws {
        let shell = NativeScreenStructureTests().makeShell(language: .en, appearance: .dark)
        let view = VStack {
            AIChatTextBubble(role: .user, content: "Two lines of text", streaming: false, shell: shell)
            AIChatTextBubble(role: .assistant, content: "Two lines of text", streaming: false, shell: shell)
            VisionPageHeader(title: "Net worth", subtitle: "All accounts", symbol: "chart.pie") { EmptyView() }
            VisionSegmentedControl(
                selection: .constant(1), options: [1, 2].map { VisionSegmentOption(value: $0, title: "Part \($0)") })
            SidebarBrandChip()
        }
        let host = NSHostingView(
            rootView: view.environment(\.visionTheme, VisionTheme(selection: shell.theme)).environment(\.visionFullEffects, true))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        for _ in 0..<10 {
            NativeAppKitTestApplication.pumpEvents(until: Date(timeIntervalSinceNow: 0.01))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        let census = LayerCensus(of: try #require(host.layer))
        #expect(census.layers > 10)
        #expect(census.count(.shadowWithoutPath) == 0, "\(census.entries)")
    }

    /// The page and the sidebar keep their blur while no dialog is open: with a radius of zero it
    /// adds no filter, also after a dialog has closed. Under a dialog it is one blur for all of them.
    @Test func aBlurIsOneForAllAndNothingWithoutADialog() throws {
        struct Page: View {
            var radius: CGFloat
            var body: some View {
                VStack { ForEach(0..<4) { Text("Row \($0)").background(.red) } }.compositingGroup().blur(radius: radius)
            }
        }
        let host = NSHostingView(rootView: Page(radius: 0))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        for radius in [0, 6, 0] as [CGFloat] {
            host.rootView = Page(radius: radius)
            for _ in 0..<10 {
                NativeAppKitTestApplication.pumpEvents(until: Date(timeIntervalSinceNow: 0.01))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            let census = LayerCensus(of: try #require(host.layer))
            #expect(census.entries.count == (radius == 0 ? 0 : 1), "radius \(radius), \(census.layers) layers: \(census.entries)")
        }
    }

    // MARK: Helpers

    private func difference(_ first: [UInt8], _ second: [UInt8]) -> Int {
        zip(first, second).map { abs(Int($0) - Int($1)) }.max() ?? 255
    }
}

/// Draws a layer tree with Core Animation's own renderer into a texture, two pixels to a point.
@MainActor private final class LayerRenderer {
    private let queue: any MTLCommandQueue
    private let texture: any MTLTexture
    private let renderer: CARenderer
    private let root = CALayer()

    init(size: CGSize) throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "This Mac has no Metal device")
        queue = try #require(device.makeCommandQueue())
        let format = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(size.width * 2), height: Int(size.height * 2), mipmapped: false)
        format.usage = [.renderTarget, .shaderRead]
        format.storageMode = .shared
        texture = try #require(device.makeTexture(descriptor: format))
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        root.anchorPoint = .zero
        root.bounds = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2)
        root.sublayerTransform = CATransform3DMakeScale(2, 2, 1)
        root.backgroundColor = CGColor(gray: 0.5, alpha: 1)
        renderer.layer = root
        renderer.bounds = root.bounds
    }

    func pixels(of layer: CALayer) throws -> [UInt8] {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.sublayers = nil
        layer.anchorPoint = .zero
        layer.position = .zero
        root.addSublayer(layer)
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(root.bounds)
        renderer.render()
        renderer.endFrame()
        let buffer = try #require(queue.makeCommandBuffer())
        buffer.commit()
        buffer.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: texture.width * 4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }
}

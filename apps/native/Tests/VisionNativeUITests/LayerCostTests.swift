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
        let hidden = CALayer()
        hidden.mask = CALayer()
        hidden.isHidden = true
        root.sublayers = [masked, faded, shadow, hidden]
        let census = LayerCensus(of: root)
        #expect(census.count(.mask) == 1)
        #expect(census.count(.groupOpacity) == 1)
        #expect(census.count(.shadowWithoutPath) == 1)
        #expect(census.layers == 6)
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

    /// A row of 80 pt is too low for the shadow's image, but not for the edge's.
    @Test func aLowCardMasksNoEdge() throws {
        let size = CGSize(width: 400, height: 80)
        let low = try card(size)
        #expect(LayerCensus(of: low.layer).entries.filter { $0.layer.contains("CAGradientLayer") && $0.cost == .mask }.isEmpty)
        #expect(LayerCensus(of: try card(CGSize(width: 400, height: 300)).layer).count(.mask) == 0)

        // The straight lines are the masked layer's. In the corners the two smooth a curve differently,
        // no more on a low card than on a tall one, which has long drawn its edge from the image.
        let lowEdge = try edgeDifference(size)
        let tallEdge = try edgeDifference(CGSize(width: 400, height: 300))
        #expect(lowEdge.straight <= 4 && tallEdge.straight <= 4)
        #expect(lowEdge.corners <= tallEdge.corners + 2)
    }

    /// The largest difference between a card's edge from the image and from the masked layer.
    private func edgeDifference(_ size: CGSize) throws -> (straight: Int, corners: Int) {
        let layer = try card(size).layer
        let renderer = try LayerRenderer(size: size)
        let picture = try renderer.pixels(of: layer)
        let masked = try #require(layer.sublayers?.first { $0 is CAGradientLayer && $0.mask != nil })
        let above = try #require(layer.sublayers?.firstIndex(of: masked)) + 1
        let image = try #require(layer.sublayers?[above])
        #expect(masked.isHidden && image.contents != nil && !image.isHidden)
        image.isHidden = true
        let bare = try renderer.pixels(of: layer)
        masked.isHidden = false
        // The view sets the scale of its layers when it enters a window, which this one never does.
        for layer in [masked, masked.mask].compactMap(\.self) { layer.contentsScale = 2 }
        let before = try renderer.pixels(of: layer)
        #expect(difference(bare, before) > 8)

        let width = Int(size.width * 2)
        let height = Int(size.height * 2)
        // A continuous corner of 16 pt curves for about 26 pt.
        let corner = 56
        var straight = 0
        var corners = 0
        for index in picture.indices {
            let (y, x) = (index / 4).quotientAndRemainder(dividingBy: width)
            let change = abs(Int(picture[index]) - Int(before[index]))
            if min(x, width - 1 - x) < corner, min(y, height - 1 - y) < corner {
                corners = max(corners, change)
            } else {
                straight = max(straight, change)
            }
        }
        return (straight, corners)
    }

    /// Only the reader's own bubble has a shadow; an answer's text was drawn through an unseen one.
    @Test func anAnswerCastsNoShadow() throws {
        let shell = NativeScreenStructureTests().makeShell(language: .en, appearance: .light)
        for (role, shadows) in [(OpenAPI.AiMessage.Role.user, 1), (.assistant, 0)] {
            let host = NSHostingView(
                rootView: AIChatTextBubble(role: role, content: "Two lines of text", streaming: false, shell: shell))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 120), styleMask: .borderless, backing: .buffered,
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
            #expect(census.layers > 2)
            #expect(census.count(.shadowWithoutPath) == shadows, "\(role): \(census.entries)")
        }
    }

    // MARK: Helpers

    private func card(_ size: CGSize) throws -> (view: VisionCardLayerView, layer: CALayer) {
        let view = VisionCardLayerView()
        view.frame = CGRect(origin: .zero, size: size)
        let surface = CGColor(srgbRed: 0.1, green: 0.13, blue: 0.15, alpha: 0.78)
        view.apply(
            VisionCardLayerStyle(
                cornerRadius: 16, fillColors: [surface, surface], fillLocations: [0, 1], fillAngle: 135,
                edgeTop: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.6),
                edgeBottom: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6),
                frame: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08),
                shadows: [VisionCardShadow(color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.2), radius: 8, x: 0, y: 5)],
                lift: nil, transitionDuration: nil, transitionCurve: DesignTokens.Ease.glide))
        view.layoutSubtreeIfNeeded()
        return (view, try #require(view.layer))
    }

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

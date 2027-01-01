import AppKit
import Testing
import VisionNativeCore

@testable import VisionNativeUI

@Suite("Card gradient")
struct CardGradientTests {
    /// The dark `glass-regular` fill (`highlight/0.04 0%, surface/0.78 42%`): CSS mixes the stops
    /// in premultiplied alpha, so a tenth of the way in the faint highlight adds almost no light.
    /// A raw component mix reached a half-opaque light grey there (the Full effects sheen).
    @Test func fillStopsFollowPremultipliedInterpolation() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let highlight = try #require(CGColor(colorSpace: space, components: [0.96, 0.94, 0.9, 0.04]))
        let surface = try #require(CGColor(colorSpace: space, components: [0.094, 0.13, 0.145, 0.78]))
        let stops = VisionCardLayerView.premultipliedStops(colors: [highlight, surface], locations: [0, 0.42])
        #expect(stops.colors.count == stops.locations.count)
        #expect(stops.locations.first == 0 && stops.locations.last == 0.42)
        // The sub-stop nearest a quarter of the segment.
        let index = try #require(stops.locations.firstIndex { $0 >= 0.42 / 4 })
        let parts = try #require(stops.colors[index].components)
        let t = 0.25
        let alpha = 0.04 + (0.78 - 0.04) * t
        let red = (0.96 * 0.04 + (0.094 * 0.78 - 0.96 * 0.04) * t) / alpha
        #expect(abs(Double(parts[3]) - alpha) < 0.001)
        #expect(abs(Double(parts[0]) - red) < 0.001)
        // The raw mix would be 0.74 red here; the premultiplied colour stays dark.
        #expect(parts[0] < 0.3)
    }

    /// Equal alphas need no correction: the stops pass through unchanged.
    @Test func equalAlphaStopsAreUnchanged() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let card = try #require(CGColor(colorSpace: space, components: [0.1, 0.12, 0.13, 1]))
        let stops = VisionCardLayerView.premultipliedStops(colors: [card, card], locations: [0, 1])
        #expect(stops.colors.count == 2)
    }

    /// A mask or a shadow on a layer is a pass of the window server for that card in every frame. Low cards had two.
    @MainActor @Test(arguments: [CGSize(width: 600, height: 400), CGSize(width: 600, height: 49), CGSize(width: 40, height: 30)])
    func aCardOfAnySizeNeedsNoPassOfItsOwn(size: CGSize) throws {
        let ink = CGColor(gray: 0, alpha: 0.2)
        let style = VisionCardLayerStyle(
            cornerRadius: 12, fillColors: [ink, ink], fillLocations: [0, 1], fillAngle: 135, edgeTop: ink, edgeBottom: ink, frame: ink,
            shadows: [VisionCardShadow(color: ink, radius: 8, x: 0, y: 5)], lift: VisionCardShadow(color: ink, radius: 20, x: 0, y: 18),
            transitionDuration: nil, transitionCurve: DesignTokens.Ease.glide)
        let card = VisionCardLayerView()
        card.frame = CGRect(origin: .zero, size: size)
        card.apply(style)
        card.layoutSubtreeIfNeeded()
        let layers = try #require(card.layer?.sublayers)
        #expect(layers.allSatisfy { $0.mask == nil && $0.shadowOpacity == 0 })
        #expect(layers.count { $0.contents != nil } == 3)
        // The picture of a low card is as high as the card, so its corners are not squeezed.
        let shadow = VisionCardChrome.slices(for: style, size: size, scale: 2).shadows
        #expect(shadow.size.height <= size.height && shadow.size.width <= size.width)
        #expect(shadow.image.map(\.height) == Int((shadow.size.height + 2 * shadow.margin) * 2))
    }
}

import Foundation

/// The noise grid of the aurora shader (consolidated-95 #19). The shader mixes random values that
/// belong to whole grid points, and thousands of pixels share each point. The grid points a
/// frame can reach, with room for the drift, are worked out once by the GPU and read back until
/// the drift leaves them, a good twenty seconds later.
public struct AuroraLattice: Equatable, Sendable {
    /// The grid of one octave of one noise field, as the shader reads it (`AuroraLatticeLayer`).
    public struct Layer: Equatable, Sendable {
        /// The first grid point.
        public var origin: SIMD2<Int32>
        public var size: SIMD2<Int32>
        /// Where its values start in the shared buffer.
        public var offset: UInt32
    }

    public static let octaves = 4
    /// Grid points kept beyond the ones a frame needs, on each side.
    static let margin: Int32 = 8

    /// The four octaves of the first noise field, then those of the second.
    public let layers: [Layer]
    public var count: Int { layers.reduce(0) { $0 + Int($1.size.x) * Int($1.size.y) } }

    /// The grid for a frame of `width` by `height` pixels at `time` seconds on the shader clock.
    public init(width: Float, height: Float, time: Float) {
        var offset: UInt32 = 0
        layers = Self.needed(width: width, height: height, time: time).map { low, high in
            let origin = low &- Self.margin
            let size = high &- low &+ 1 &+ 2 * Self.margin
            defer { offset += UInt32(size.x) * UInt32(size.y) }
            return Layer(origin: origin, size: size, offset: offset)
        }
    }

    /// Whether every grid point of the frame is in the grid.
    public func covers(width: Float, height: Float, time: Float) -> Bool {
        zip(layers, Self.needed(width: width, height: height, time: time)).allSatisfy { layer, range in
            let last = layer.origin &+ layer.size &- 1
            return layer.origin.x <= range.low.x && layer.origin.y <= range.low.y && last.x >= range.high.x
                && last.y >= range.high.y
        }
    }

    /// The first and last grid point each octave reads, one more on every side for rounding: the
    /// two `fbm` calls of Aurora.metal.
    private static func needed(
        width: Float, height: Float, time: Float
    ) -> [(low: SIMD2<Int32>, high: SIMD2<Int32>)] {
        let t = time * 0.045
        let canvas = SIMD2<Float>(max(width, 1) / max(height, 1), 1)
        let fields = [
            (scale: Float(1.3), shift: SIMD2<Float>(t, -t * 0.6)),
            (scale: Float(1.7), shift: SIMD2<Float>(3.7 - t * 0.7, 3.7 - t * 0.4)),
        ]
        return fields.flatMap { field in
            (0..<octaves).map { octave in
                let factor = Float(1 << octave)
                let low = (field.shift * factor).rounded(.down)
                let high = ((canvas * field.scale + field.shift) * factor).rounded(.down)
                return (SIMD2<Int32>(low) &- 1, SIMD2<Int32>(high) &+ 2)
            }
        }
    }
}

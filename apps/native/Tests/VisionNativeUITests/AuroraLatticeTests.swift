import Foundation
import Metal
import Testing

@testable import VisionNativeUI

/// Consolidated-95 #19: the aurora drawn from the prepared noise grid is the picture the shader
/// drew when every pixel worked out its own noise.
@MainActor @Suite("Aurora noise grid")
struct AuroraLatticeTests {
    /// The noise as it was written before, beside the shader's own functions.
    private static let direct = """
        static float directNoise(float2 p) {
            float2 i = floor(p);
            float2 f = fract(p);
            float2 u = f * f * (3.0 - 2.0 * f);
            return mix(
                mix(hash(i), hash(i + float2(1.0, 0.0)), u.x),
                mix(hash(i + float2(0.0, 1.0)), hash(i + float2(1.0, 1.0)), u.x), u.y);
        }
        static float directFbm(float2 p) {
            float v = 0.0;
            float a = 0.5;
            for (int i = 0; i < 4; i++) {
                v += a * directNoise(p);
                p *= 2.0;
                a *= 0.5;
            }
            return v;
        }
        fragment float4 directFragment(float4 position [[position]], constant AuroraUniforms &u [[buffer(0)]]) {
            float2 coord = float2(position.x, u.res.y - position.y);
            float2 uv = coord / u.res;
            float2 p = uv * float2(u.res.x / u.res.y, 1.0);
            float t = u.time * 0.045;
            float n1 = directFbm(p * 1.3 + float2(t, -t * 0.6));
            float n2 = directFbm(p * 1.7 - float2(t * 0.7, t * 0.4) + 3.7);
            float m1 = smoothstep(0.34, 0.68, n1);
            float m2 = smoothstep(0.38, 0.72, n2);
            float3 col = u.c1.rgb * m1 + u.c2.rgb * m2;
            float a = clamp(max(m1, m2), 0.0, 1.0) * 0.65 * u.noiseAlpha;
            return float4(col * a, a);
        }
        """

    private func finish(_ buffer: any MTLCommandBuffer) {
        buffer.commit()
        buffer.waitUntilCompleted()
    }

    @Test func thePictureIsTheSame() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "This Mac has no Metal device")
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/VisionNativeUI/Resources/Shaders/Aurora.metal")
        let source = try String(contentsOf: url, encoding: .utf8) + "\n" + Self.direct
        let library = try await device.makeLibrary(source: source, options: nil)
        let queue = try #require(device.makeCommandQueue())
        let fill = try #require(library.makeFunction(name: "auroraLattice"))
        let grid = AuroraLatticeBuffer(pipeline: try await device.makeComputePipelineState(function: fill))

        func draw(_ fragment: String, width: Int, height: Int, time: Float) async throws -> [UInt8] {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "auroraVertex")
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            let pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)
            let format = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            format.usage = .renderTarget
            format.storageMode = .shared
            let texture = try #require(device.makeTexture(descriptor: format))
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            let buffer = try #require(queue.makeCommandBuffer())
            #expect(grid.prepare(buffer, width: Float(width), height: Float(height), time: time))
            let encoder = try #require(buffer.makeRenderCommandEncoder(descriptor: pass))
            var uniforms = AuroraRenderer.Uniforms(
                resolution: SIMD2(Float(width), Float(height)), time: time, noiseAlpha: 0.6,
                first: SIMD4(0.18, 0.65, 0.45, 1), second: SIMD4(0.85, 0.7, 0.4, 1), blobA: SIMD4(0, 0, 1, 0),
                blobB: SIMD4(0, 0, 1, 0), blobAColor: .zero, blobBColor: .zero)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<AuroraRenderer.Uniforms>.stride, index: 0)
            grid.bind(encoder)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            finish(buffer)
            #expect(buffer.status == .completed)
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            texture.getBytes(
                &pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return pixels
        }

        for (width, height) in [(360, 225), (640, 180)] {
            // The later times leave the first grid, so it is filled again on the way.
            for time in [Float(0), 7.3, 19, 45, 300] {
                let before = try await draw("directFragment", width: width, height: height, time: time)
                let after = try await draw("auroraFragment", width: width, height: height, time: time)
                let largest = zip(before, after).map { abs(Int($0) - Int($1)) }.max() ?? 255
                #expect(largest <= 1, "\(width) by \(height) at \(time) s differs by \(largest) of 255")
                #expect(Set(before).count > 20)
            }
        }
    }
}

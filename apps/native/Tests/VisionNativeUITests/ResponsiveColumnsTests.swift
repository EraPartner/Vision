import CoreGraphics
import Testing

@testable import VisionNativeUI

@Suite("Responsive columns")
struct ResponsiveColumnsTests {
    /// The native grids reuse the Tailwind breakpoints the React pages use (`lg:grid-cols-*`).
    @Test func breakpointsMatchTailwind() {
        #expect(VisionBreakpoint.sm == 640)
        #expect(VisionBreakpoint.md == 768)
        #expect(VisionBreakpoint.lg == 1024)
        #expect(VisionBreakpoint.xl == 1280)
    }

    /// A page keeps the breakpoint it reached, not its width: a resize between two breakpoints
    /// writes the same value, and every comparison with a step answers as the width would.
    @Test func aWidthReducesToTheBreakpointItReaches() {
        let steps = [VisionBreakpoint.sm, VisionBreakpoint.md, VisionBreakpoint.lg]
        for width in stride(from: CGFloat(-1), through: 1400, by: 0.5) {
            let reached = VisionBreakpoint.reached(width, steps[0], steps[1], steps[2])
            for step in steps { #expect((reached >= step) == (width >= step)) }
        }
        #expect(VisionBreakpoint.reached(700, VisionBreakpoint.lg) == 0)
    }

    /// The portfolio grids collapse to one column below `lg` and split 2/3 + 1/3 above it.
    @Test func portfolioGridsUseTheLargeBreakpoint() {
        let holdingsAndAllocation = VisionResponsiveColumns(weights: [2, 1])
        #expect(holdingsAndAllocation.minimumPageWidth == VisionBreakpoint.lg)
        #expect(holdingsAndAllocation.weights.reduce(0, +) == 3)
        #expect(VisionResponsiveColumns(weights: [1, 1]).weights.count == 2)
    }
}

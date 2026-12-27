import Foundation
import Observation
import Testing

@testable import VisionNativeCore

/// Whether `change` runs a body again that reads what `read` reads.
@MainActor
func isObserved(reading read: () -> Void, when change: () -> Void) -> Bool {
    final class Changed: @unchecked Sendable { var fired = false }
    let changed = Changed()
    withObservationTracking {
        read()
    } onChange: {
        changed.fired = true
    }
    change()
    return changed.fired
}

@MainActor
@Suite("Highlighted chart points")
struct ChartPointsTests {
    /// The pointer over one chart must not run the bodies of what shows another chart.
    @Test func aHoveredPointIsSeenByItsOwnChartOnly() {
        let points = ChartPoints()
        #expect(isObserved(reading: { _ = points["a"].selection }, when: { points["a"].selection = "2026-01" }))
        #expect(!isObserved(reading: { _ = points["b"].selection }, when: { points["a"].selection = "2026-02" }))
        #expect(!isObserved(reading: { _ = points["a"].selection }, when: { points["a"].rangeStart = "2026-01" }))
        #expect(points["a"].selection == "2026-02")
    }
}

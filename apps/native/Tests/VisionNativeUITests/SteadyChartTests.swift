import AppKit
import Observation
import SwiftUI
import Testing

@testable import VisionNativeUI

@Suite("Steady charts")
@MainActor struct SteadyChartTests {
    @Observable final class Page {
        var hovered = 0
        var data = 0
        @ObservationIgnored var pageBuilds = 0
        @ObservationIgnored var chartBuilds = 0
    }

    private struct PageView: View {
        let page: Page
        var body: some View {
            let _ = page.pageBuilds += 1
            VStack {
                Text("\(page.hovered)")
                SteadyChart(key: page.data) {
                    let _ = page.chartBuilds += 1
                    Text("chart")
                }
                .equatable()
            }
        }
    }

    /// The hovered point runs the page's body, not the chart's marks; new data runs both.
    @Test func theMarksAreBuiltAgainForNewDataOnly() throws {
        try NativeAppKitTestApplication.prepare()
        let page = Page()
        let host = NSHostingView(rootView: PageView(page: page))
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        func settle() {
            for _ in 0..<5 {
                NativeAppKitTestApplication.pumpEvents(until: Date(timeIntervalSinceNow: 0.01))
                host.layoutSubtreeIfNeeded()
            }
        }
        settle()
        let first = (page: page.pageBuilds, chart: page.chartBuilds)
        #expect(first.chart > 0)
        page.hovered = 1
        settle()
        #expect(page.pageBuilds > first.page)
        #expect(page.chartBuilds == first.chart)
        page.data = 1
        settle()
        #expect(page.chartBuilds > first.chart)
    }
}

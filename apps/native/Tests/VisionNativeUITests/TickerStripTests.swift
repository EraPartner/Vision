import AppKit
import QuartzCore
import Testing

@testable import VisionNativeUI

/// List-74 #27: the ticker tape slides as a layer and holds where it stood.
@MainActor @Suite("Ticker strip")
struct TickerStripTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func motion(_ elapsed: TimeInterval, moving: Bool) -> TickerMotion {
        TickerMotion(width: 600, duration: 24, elapsed: elapsed, startedAt: moving ? start : nil)
    }

    @Test func theTapeMovesOneWidthPerDurationAndRepeats() {
        #expect(motion(6, moving: false).offset(at: start.addingTimeInterval(100)) == 150)
        #expect(motion(6, moving: true).offset(at: start.addingTimeInterval(6)) == 300)
        #expect(motion(0, moving: true).offset(at: start.addingTimeInterval(24 * 5 + 12)) == 300)
        #expect(TickerMotion(width: 600, duration: 0, elapsed: 3, startedAt: nil).offset(at: start) == 0)
    }

    @Test func aHoldLeavesTheTilesWhereTheAnimationShowedThem() throws {
        let tape = NSView()
        tape.widthAnchor.constraint(equalToConstant: 1200).isActive = true
        tape.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let strip = TickerStripView(content: tape)
        strip.frame = NSRect(x: 0, y: 0, width: 400, height: 42)
        strip.apply(motion(6, moving: true), now: start)
        let layer = try #require(tape.layer)
        let slide = try #require(layer.animation(forKey: TickerStripView.slideKey) as? CABasicAnimation)
        #expect(slide.fromValue as? CGFloat == 150 && slide.toValue as? CGFloat == -450)
        #expect( slide.duration == 24 && slide.repeatCount == .infinity)
        // 6 s into the pass already.
        #expect(abs(layer.convertTime(CACurrentMediaTime(), from: nil) - slide.beginTime - 6) < 1)
        strip.layoutSubtreeIfNeeded()
        #expect(tape.frame.minX == -150 && tape.frame.midY == 21)

        strip.apply(motion(12, moving: false), now: start)
        strip.layoutSubtreeIfNeeded()
        #expect(layer.animation(forKey: TickerStripView.slideKey) == nil)
        #expect(tape.frame.minX == -300)
        // The tile drawn under the pointer is the one that gets the click.
        #expect(strip.hitTest(NSPoint(x: 10, y: 21)) === tape)
    }
}

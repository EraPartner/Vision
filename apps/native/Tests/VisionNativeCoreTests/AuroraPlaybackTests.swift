import Testing

@testable import VisionNativeCore

@Suite struct AuroraPlaybackTests {
    @Test func staticAndReducedMotionHoldAFrameEvenWhenIdle() {
        #expect(AuroraPlayback.resolve(motionAllowed: false, windowIsLive: true) == .held)
        #expect(AuroraPlayback.resolve(motionAllowed: false, windowIsLive: false) == .held)
    }

    /// Consolidated-95 #19: every grid point a pixel reads is in the grid, whatever the time and size.
    @Test func theNoiseGridHoldsEveryPointAFrameReads() {
        for (width, height) in [(Float(360), Float(225)), (640, 180), (90, 400), (1, 1)] {
            for start in [Float(0), 31.7, 4_000] {
                let grid = AuroraLattice(width: width, height: height, time: start)
                #expect(grid.count < 40_000)
                #expect(grid.covers(width: width, height: height, time: start + 15))
                #expect(!grid.covers(width: width, height: height, time: start + 60))
                let t = (start + 15) * 0.045
                for corner in [SIMD2<Float>(0, 0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)] {
                    let p = corner * SIMD2(width / height, 1)
                    let points = [p * 1.3 + SIMD2(t, -t * 0.6), p * 1.7 - SIMD2(t * 0.7, t * 0.4) + 3.7]
                    for (field, point) in points.enumerated() {
                        for octave in 0..<AuroraLattice.octaves {
                            let layer = grid.layers[field * AuroraLattice.octaves + octave]
                            let cell = SIMD2<Int32>((point * Float(1 << octave)).rounded(.down)) &- layer.origin
                            #expect(cell.x >= 0 && cell.y >= 0 && cell.x + 1 < layer.size.x && cell.y + 1 < layer.size.y)
                        }
                    }
                }
            }
        }
        let layers = AuroraLattice(width: 360, height: 225, time: 0).layers
        for (one, next) in zip(layers, layers.dropFirst()) {
            #expect(next.offset == one.offset + UInt32(one.size.x) * UInt32(one.size.y))
        }
    }

    @Test func anIdleWindowPausesAndALiveOneLoops() {
        #expect(AuroraPlayback.resolve(motionAllowed: true, windowIsLive: false) == .paused)
        #expect(AuroraPlayback.resolve(motionAllowed: true, windowIsLive: true) == .loop)
    }

    @Test func aWindowIsLiveOnlyWhenKeyVisibleAndTheAppShown() {
        func live(_ key: Bool, _ onScreen: Bool, _ mini: Bool, _ hidden: Bool) -> Bool {
            AuroraPlayback.windowIsLive(isKey: key, isOnScreen: onScreen, isMiniaturized: mini, appIsHidden: hidden)
        }
        #expect(live(true, true, false, false))
        #expect(!live(false, true, false, false))
        #expect(!live(true, false, false, false))
        #expect(!live(true, true, true, false))
        #expect(!live(true, true, false, true))
    }

    @Test func theClockHoldsWhilePausedAndResumesFromWhereItStopped() {
        var clock = AuroraDriftClock()
        #expect(clock.elapsed(at: 100) == 0)
        clock.setRunning(true, now: 100)
        clock.setRunning(true, now: 105)
        #expect(clock.elapsed(at: 110) == 10)
        clock.setRunning(false, now: 110)
        #expect(clock.elapsed(at: 500) == 10)
        clock.setRunning(false, now: 600)
        clock.setRunning(true, now: 700)
        #expect(clock.elapsed(at: 705) == 15)
        #expect(clock.isRunning)
    }

    @Test func theDriftAlternatesBetweenZeroAndOneOnTheQuartCurve() {
        let curve = DesignTokens.Ease.inOutQuart
        func progress(_ elapsed: Double) -> Double {
            AuroraDriftClock.progress(elapsed: elapsed, duration: 64, curve: curve)
        }
        #expect(progress(0) == 0)
        #expect(abs(progress(64) - 1) < 1e-9)
        #expect(abs(progress(128)) < 1e-9)
        #expect(abs(progress(64 * 3) - 1) < 1e-9)
        // In-out: slow at the ends, quick in the middle, and monotonic on the way out.
        #expect(progress(6.4) < 0.1)
        #expect(progress(32) > 0.4 && progress(32) < 0.7)
        #expect(progress(20) < progress(30))
        // The way back mirrors the way out in time.
        #expect(abs(progress(64 + 16) - progress(64 - 16)) < 1e-9)
    }

    @Test func theBlobsKeepTheirCSSPlacementAndDriftEnds() {
        func close(_ value: Double, _ expected: Double) -> Bool { abs(value - expected) < 1e-9 }
        let first = AuroraBlobDrift.first(width: 1000, height: 800)
        #expect(close(first.diameter, 550))
        #expect(close(first.centerX, 155) && close(first.centerY, 131))
        #expect(first.duration == 64)
        let firstEnd = first.pose(at: 1)
        #expect(close(firstEnd.scale, 1.18) && close(firstEnd.x, 140) && close(firstEnd.y, 72))
        let second = AuroraBlobDrift.second(width: 1000, height: 800)
        #expect(close(second.diameter, 480))
        #expect(close(second.centerX, 860) && close(second.centerY, 736))
        #expect(second.duration == 76)
        let rest = second.pose(at: 0)
        #expect(close(rest.scale, 1.12) && close(rest.x, 0) && close(rest.y, 0))
        // A narrow window keeps the minimum diameters.
        #expect(close(AuroraBlobDrift.first(width: 600, height: 400).diameter, 544))
        #expect(close(AuroraBlobDrift.second(width: 600, height: 400).diameter, 480))
    }

    @Test func theDriftMovesOnlyWhenAPixelWouldChange() {
        let atmosphere = DesignTokens.Atmosphere.self
        for (drift, alpha) in [
            (AuroraBlobDrift.first(width: 1600, height: 900), atmosphere.primaryAlpha.value(isDark: true)),
            (AuroraBlobDrift.second(width: 1600, height: 900), atmosphere.accentAlpha.value(isDark: true)),
        ] {
            let (places, times) = drift.steps(curve: DesignTokens.Ease.inOutQuart)
            let radius = drift.diameter / 2 * AuroraBlobDrift.fadeEnd
            for (place, next) in zip(places, places.dropFirst()) {
                // The gradient falls from the blob's alpha to nothing along its radius.
                let (x, y) = (next.x - place.x, next.y - place.y)
                let moved = (x * x + y * y).squareRoot() + abs(next.scale - place.scale) * radius
                let levels = 255 * alpha * moved / (radius * min(place.scale, next.scale))
                #expect(levels < 1 && levels > 0.7)
            }
            // A leg starts where the drift rests, ends where the way back begins, and follows the curve between.
            #expect(places.first?.x == 0 && places.last?.x == drift.offsetX)
            #expect(times.count == places.count + 1 && times == times.sorted() && times.first == 0 && times.last == 1)
            for (place, until) in zip(places, times.dropFirst().dropLast()) {
                let progress = AuroraDriftClock.progress(
                    elapsed: until * drift.duration, duration: drift.duration, curve: DesignTokens.Ease.inOutQuart)
                #expect(abs(drift.offsetX * progress - place.x) < abs(drift.offsetX) * 0.6 / Double(places.count - 1))
            }
        }
    }

    @Test func theShaderClockOnlyRunsWhileLoopingAndCapsALongGap() {
        var clock = AuroraShaderClock()
        #expect(clock.frame(at: 10) == 0)
        #expect(abs(clock.frame(at: 10.05) - 0.05) < 1e-9)
        // A stalled main thread counts as one step.
        #expect(abs(clock.frame(at: 12) - 0.15) < 1e-9)
        clock.stop()
        // Resumes where it stopped after a pause.
        #expect(abs(clock.frame(at: 60) - 0.15) < 1e-9)
        #expect(abs(clock.frame(at: 60.05) - 0.2) < 1e-9)
    }

    @MainActor @Test func theModalRegistryCountsNestedModals() {
        let registry = VisionModalRegistry()
        registry.opened()
        registry.opened()
        registry.closed()
        #expect(registry.isOpen)
        registry.closed()
        registry.closed()
        #expect(!registry.isOpen && registry.openCount == 0)
    }

    @Test func theShaderBlobsRestUnscaledAndDriftAlongTheSameLeg() {
        let second = AuroraBlobDrift.second(width: 1000, height: 800)
        let rest = second.circle(progress: nil)
        #expect(abs(rest.radius - 240 * 0.72) < 1e-9)
        #expect(abs(rest.x - second.centerX) < 1e-9 && abs(rest.y - second.centerY) < 1e-9)
        let end = second.circle(progress: 1)
        #expect(abs(end.radius - 240 * 0.72 * 0.96) < 1e-9)
        #expect(abs(end.x - (second.centerX - 110)) < 1e-9 && abs(end.y - (second.centerY - 56)) < 1e-9)
    }
}

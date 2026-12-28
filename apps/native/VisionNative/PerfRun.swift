import AppKit
import QuartzCore
import VisionNativeCore
import VisionNativeUI

/// The in-app perf run: the Swift counterpart of scripts/mac-baseline.ts, started by the
/// `VisionPerfRun` default (an output directory) and otherwise absent. `startIfRequested` is one
/// `UserDefaults` read when it is off. The JSON it writes is documented in `PerfRunModel.swift`;
/// Launch arguments enable it directly; the Electron CDP harness cannot drive this app.
///
///     open -a "Vision Native Demo" --args -VisionPerfRun /tmp/vision-perf
///     defaults write com.vaultvoyager.vision-native-demo VisionPerfRun /tmp/vision-perf
///
/// The default is deleted when the run starts, so a crashed run never repeats on the next
/// launch, and the app quits when the run ends.
@MainActor
final class PerfRun {
    private static var active: PerfRun?

    static func startIfRequested(shell: ShellController) {
        let defaults = UserDefaults.standard
        guard let settings = PerfRunSettings(reading: { defaults.string(forKey: $0) }) else { return }
        defaults.removeObject(forKey: PerfRunSettings.directoryKey)
        let run = PerfRun(shell: shell, settings: settings)
        active = run
        EventTask.start { await run.run() }
    }

    private struct Failure: Error {
        let message: String
    }

    private struct PhaseDetail {
        var steps: [PerfStep] = []
        var scroll: PerfScrollDetail?
        var cycles: Int?
    }

    private let shell: ShellController
    private let settings: PerfRunSettings
    private let clock = PerfFrameClock()
    private let processStartEpochMs = PerfProbes.processStartEpochMs()
    private var machine: PerfMachineInfo?
    private var readyEpochMs: Double?
    private var afterLaunch: PerfProcessSnapshot?
    private var phases: [PerfPhaseResult] = []
    private var memorySamples: [PerfMemorySample] = []
    private var renders: [PerfRenderResult] = []
    private var censuses: [PerfPageCensus] = []
    private var tour: [PerfTourResult] = []

    private init(shell: ShellController, settings: PerfRunSettings) {
        self.shell = shell
        self.settings = settings
    }

    private func run() async {
        var failure: String?
        do {
            try await execute()
        } catch let error as Failure {
            failure = error.message
        } catch {
            failure = String(describing: error)
        }
        clock.stop()
        write(error: failure)
        try? FileManager.default.removeItem(
            at: URL(fileURLWithPath: settings.directory, isDirectory: true)
                .appendingPathComponent(PerfRunResults.phaseFileName))
        // From the run loop, as the menu does it. `terminate` waits for the quit's own tasks in a nested
        // run loop, and the main actor starts none of them before this task has returned.
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    private func execute() async throws {
        try await waitUntilReady()
        readyEpochMs = Self.nowMs()
        guard let window = shell.window, let content = window.contentView else {
            throw Failure(message: "The window is missing.")
        }
        // A terminal launch leaves the app behind other windows; hidden windows get no frames.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        machine = Self.machineInfo(window: window, content: content)
        clock.attach(to: content)

        // The harness settles 10 s after launch, then idles on Home.
        try await Task.sleep(for: .seconds(PerfRunScript.settleSeconds))
        afterLaunch = PerfProbes.snapshot()
        if !settings.tour.isEmpty { return try await takeTour(of: settings.tour, in: content) }
        _ = try await navigate(to: .home)
        try await Task.sleep(for: .seconds(3))

        try await measure(.idle, tracksFrames: false) {
            try await Task.sleep(for: .seconds(self.settings.idleSeconds))
            return PhaseDetail()
        }

        if settings.renderSeconds > 0 { try await measureRendering(in: content) }

        _ = try await navigate(to: .transactions)
        try await Task.sleep(for: .milliseconds(1500))
        try await measure(.scroll, tracksFrames: true) {
            var detail = PhaseDetail()
            detail.scroll = try await self.scrollLedger(legLimit: PerfScrollPlan.ledgerLeg)
            return detail
        }

        if let last = PerfRunScript.pages.last { _ = try await navigate(to: last) }
        try await measure(.pageSwitch, tracksFrames: true) {
            var detail = PhaseDetail()
            for _ in 0..<PerfRunScript.pageSwitchPasses {
                for page in PerfRunScript.pages {
                    detail.steps.append(try await self.navigate(to: page))
                }
            }
            return detail
        }

        if settings.sustainedSeconds > 0 {
            try await measure(.sustained, tracksFrames: true) { try await self.sustainedLoop() }
        }

        if settings.renderSeconds > 0 {
            for page in PerfRunScript.pages {
                _ = try await navigate(to: page)
                try await Task.sleep(for: .seconds(1))
                if let layer = content.layer { censuses.append(PerfProbes.census(path: page.rawValue, of: layer)) }
            }
        }
    }

    // MARK: Rendering

    /// Shows every `PerfRenderVariant` of Home for a while. The phase file names the variant, so the
    /// samples taken outside the app (`powermetrics`, `ioreg`) can be told apart.
    private func measureRendering(in content: NSView) async throws {
        for variant in PerfRenderVariant.allCases {
            let parts = PerfAtmosphere(content)
            let scroller = PerfScroller.largest(in: content)
            // The decoration holds after 30 s without input; nobody touches the Mac during a run.
            UserPresence.shared.update(idleSeconds: variant == .still ? UserPresence.decorativeIdleAfter : 0)
            let input = Task { @MainActor in
                while variant != .still, !Task.isCancelled {
                    UserPresence.shared.noteLocalInput()
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                }
            }
            defer { input.cancel() }
            switch variant {
            case .shipped, .shippedAgain, .still: break
            case .drift10: parts.setDriftRate(10)
            case .drift60: parts.setDriftRate(60)
            case .noGrain: parts.grain.forEach { $0.isHidden = true }
            case .noSidebarMaterial: parts.materials.forEach { $0.isHidden = true }
            case .scrolled: scroller?.setOffset(300)
            }
            try await Task.sleep(for: .seconds(2))
            markPhase(variant.rawValue)
            let started = Self.nowMs()
            let cpu = PerfProbes.snapshot().cpuSeconds
            try await Task.sleep(for: .seconds(settings.renderSeconds))
            renders.append(
                PerfRenderResult(
                    variant: variant, startEpochMs: started, endEpochMs: Self.nowMs(),
                    cpuSeconds: PerfProbes.snapshot().cpuSeconds - cpu))
            markPhase("between")
            (parts.grain + parts.materials).forEach { $0.isHidden = false }
            parts.setDriftRate(30)
            scroller?.setOffset(0)
        }
    }

    // MARK: Tour

    /// Opens every page and scrolls everything on it that scrolls down, with the main thread's work
    /// and the place on the page for each frame.
    private func takeTour(of pages: [NavigationRegistry.Page], in content: NSView) async throws {
        for page in pages {
            markPhase("tour \(page.rawValue)")
            clock.beginRecording()
            let step = try await navigate(to: page)
            try await Task.sleep(for: .seconds(2))
            let opened = clock.endRecordingFrames()
            tour.append(tourResult(page, .open, frames: opened, scroller: nil, distance: 0, step: step, in: content))
            if step.timedOut { continue }
            for scroller in PerfScroller.all(in: content) {
                for pass in PerfTourPass.scrolling {
                    let limit = pass.legLimit
                    guard let plan = PerfScrollPlan(maxOffset: scroller.maxOffset, legLimit: limit, speed: pass.speed)
                    else { continue }
                    clock.beginRecording()
                    try await scroll(scroller, by: plan)
                    let frames = clock.endRecordingFrames()
                    tour.append(tourResult(
                        page, pass, frames: frames, scroller: scroller, distance: plan.distance, step: step,
                        in: content))
                    try await Task.sleep(for: .milliseconds(300))
                }
            }
        }
    }

    private func tourResult(
        _ page: NavigationRegistry.Page, _ pass: PerfTourPass, frames: PerfFrameClock.Frames, scroller: PerfScroller?,
        distance: Double, step: PerfStep, in content: NSView
    ) -> PerfTourResult {
        let size = scroller?.scrollView.contentView.bounds.size ?? content.bounds.size
        return PerfTourResult(
            path: page.rawValue, pass: pass, width: Double(size.width), height: Double(size.height),
            distancePx: distance, frameStampsMs: frames.stampsMs, busyMs: frames.busyMs, offsets: frames.offsets,
            layers: content.layer.map { LayerCensus(of: $0).layers } ?? 0, views: PerfProbes.viewCount(content),
            settleMs: step.settleMs, timedOut: step.timedOut)
    }

    // MARK: Phases

    private func measure(
        _ name: PerfPhaseName, tracksFrames: Bool, body: () async throws -> PhaseDetail
    ) async throws {
        let interval = NativePerformance.begin("Harness.phase")
        defer { NativePerformance.end("Harness.phase", interval) }
        let startCpu = PerfProbes.cpuSeconds()
        let startFootprint = PerfProbes.footprintMb()
        let startEpoch = Self.nowMs()
        let startMonotonic = CACurrentMediaTime() * 1000
        memorySamples = [PerfMemorySample(elapsedMs: 0, footprintMb: startFootprint)]
        let sampler = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.memorySamples.append(PerfMemorySample(
                    elapsedMs: CACurrentMediaTime() * 1000 - startMonotonic,
                    footprintMb: PerfProbes.footprintMb()))
            }
        }
        defer { sampler.cancel() }
        markPhase(name.rawValue)
        if tracksFrames { clock.beginRecording() }
        let detail: PhaseDetail
        do {
            detail = try await body()
        } catch {
            _ = clock.endRecording()
            throw error
        }
        let stamps = tracksFrames ? clock.endRecording() : []
        let endEpoch = Self.nowMs()
        let endCpu = PerfProbes.cpuSeconds()
        let user = endCpu.user - startCpu.user
        let system = endCpu.system - startCpu.system
        memorySamples.append(PerfMemorySample(
            elapsedMs: CACurrentMediaTime() * 1000 - startMonotonic, footprintMb: PerfProbes.footprintMb()))
        let window = shell.window
        phases.append(
            PerfPhaseResult(
                name: name, startEpochMs: startEpoch, endEpochMs: endEpoch, wallMs: endEpoch - startEpoch,
                cpuSeconds: user + system, cpuUserSeconds: user, cpuSystemSeconds: system,
                footprintStartMb: startFootprint, footprintEndMb: PerfProbes.footprintMb(),
                framesTracked: tracksFrames, frameStampsMs: stamps.map { $0 - startMonotonic },
                steps: detail.steps, scroll: detail.scroll, cycles: detail.cycles,
                windowVisibleAtEnd: window?.occlusionState.contains(.visible) ?? false,
                appActiveAtEnd: NSApp.isActive, memorySamples: memorySamples))
    }

    private func sustainedLoop() async throws -> PhaseDetail {
        var detail = PhaseDetail()
        var cycles = 0
        let deadline = Date().addingTimeInterval(settings.sustainedSeconds)
        while Date() < deadline {
            detail.steps.append(try await navigate(to: .transactions))
            let scroll = try await scrollLedger(legLimit: PerfScrollPlan.sustainedLeg)
            if !scroll.found { try await Task.sleep(for: .seconds(2)) }
            for page in PerfRunScript.sustainedPages() {
                if Date() >= deadline { break }
                detail.steps.append(try await navigate(to: page))
            }
            cycles += 1
        }
        detail.cycles = cycles
        return detail
    }

    // MARK: Driving the shell

    private func waitUntilReady() async throws {
        let deadline = Date().addingTimeInterval(180)
        while !shell.perfShellIsReady {
            if Date() > deadline { throw Failure(message: "The shell was not ready within 180 s.") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// A Go-menu navigation, then the harness's dwell. `settleMs` is the time until the route changed.
    private func navigate(to destination: NavigationRegistry.Page) async throws -> PerfStep {
        let interval = NativePerformance.begin("Harness.routeTransition")
        defer { NativePerformance.end("Harness.routeTransition", interval) }
        let path = destination.rawValue
        let started = Date()
        var timedOut = false
        if shell.perfRoutePath != path {
            shell.perfNavigate(to: path)
            while shell.perfRoutePath != path || !shell.perfShellIsReady {
                if Date().timeIntervalSince(started) > 15 {
                    timedOut = true
                    break
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let settleMs = Date().timeIntervalSince(started) * 1000
        try await Task.sleep(for: .seconds(PerfRunScript.dwellSeconds))
        return PerfStep(path: path, settleMs: settleMs, timedOut: timedOut)
    }

    /// Scrolls the screen's largest scroll view down and back up at a steady speed, one step per
    /// display frame, like a held trackpad gesture.
    private func scrollLedger(legLimit: Double) async throws -> PerfScrollDetail {
        guard let root = shell.window?.contentView, let scroller = PerfScroller.largest(in: root),
            let plan = PerfScrollPlan(maxOffset: scroller.maxOffset, legLimit: legLimit)
        else { return PerfScrollDetail(found: false, distancePx: 0, durationMs: 0) }
        try await scroll(scroller, by: plan)
        return PerfScrollDetail(found: true, distancePx: plan.distance, durationMs: plan.duration * 1000)
    }

    private func scroll(_ scroller: PerfScroller, by plan: PerfScrollPlan) async throws {
        scroller.setOffset(0)
        var origin: Double?
        while true {
            guard let now = await clock.nextFrame() else {
                throw Failure(message: "No display frames arrived while scrolling (window hidden?).")
            }
            let start = origin ?? now
            origin = start
            let elapsed = now - start
            let offset = plan.offset(at: elapsed)
            scroller.setOffset(offset)
            clock.offset = offset
            if plan.isFinished(at: elapsed) { break }
        }
        scroller.setOffset(0)
        clock.offset = 0
    }

    // MARK: Output

    private static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

    private static func machineInfo(window: NSWindow, content: NSView) -> PerfMachineInfo {
        let scale = Double(window.backingScaleFactor)
        let info = ProcessInfo.processInfo
        return PerfMachineInfo(
            maximumFramesPerSecond: window.screen?.maximumFramesPerSecond ?? 0, backingScale: scale,
            windowPixelsWide: Double(content.bounds.width) * scale,
            windowPixelsHigh: Double(content.bounds.height) * scale,
            lowPowerMode: info.isLowPowerModeEnabled, thermalState: info.thermalState.rawValue)
    }

    private func markPhase(_ name: String) {
        let file = URL(fileURLWithPath: settings.directory, isDirectory: true)
            .appendingPathComponent(PerfRunResults.phaseFileName)
        // lint:allow discarded-error a measurement aid; the report shows a missing phase
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(name.utf8).write(to: file, options: .atomic)  // lint:allow discarded-error as above
    }

    private func write(error: String?) {
        let bundle = Bundle.main
        let results = PerfRunResults(
            app: PerfAppInfo(
                name: bundle.infoDictionary?["CFBundleName"] as? String ?? "Vision Native",
                bundleIdentifier: bundle.bundleIdentifier ?? "", variant: AppRuntime.variant.rawValue,
                version: bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                pid: Int(ProcessInfo.processInfo.processIdentifier)),
            machine: machine,
            options: PerfOptionsInfo(
                idleSeconds: settings.idleSeconds, sustainedSeconds: settings.sustainedSeconds,
                renderSeconds: settings.renderSeconds),
            processStartEpochMs: processStartEpochMs, readyEpochMs: readyEpochMs, afterLaunch: afterLaunch,
            phases: phases, renders: renders, censuses: censuses, tour: tour, error: error)
        do {
            let directory = URL(fileURLWithPath: settings.directory, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(PerfRunResults.fileName)
            try results.jsonData().write(to: file, options: .atomic)
            AppRuntime.logger.log("[perf] wrote \(file.path, privacy: .public)")
        } catch {
            AppRuntime.logger.error("[perf] could not write results: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Display-frame timestamps from a `CADisplayLink` on the window's content view. The link runs
/// only while recording, so the idle phase pays nothing for it.
@MainActor
final class PerfFrameClock: NSObject {
    struct Frames {
        let stampsMs: [Double]
        let busyMs: [Double]
        let offsets: [Double]
    }

    /// Where the page stands, noted with every frame.
    var offset = 0.0
    private var link: CADisplayLink?
    private let meter = PerfBusyMeter()
    private var stamps: [Double] = []
    private var busy: [Double] = []
    private var offsets: [Double] = []
    private var recording = false
    private var waiter: CheckedContinuation<Double?, Never>?
    private var lastTickAt = Date()
    private var watchdog: Task<Void, Never>?

    func attach(to view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func beginRecording() {
        stamps.removeAll(keepingCapacity: true)
        stamps.reserveCapacity(20_000)
        busy.removeAll(keepingCapacity: true)
        offsets.removeAll(keepingCapacity: true)
        meter.start()
        recording = true
        lastTickAt = Date()
        link?.isPaused = false
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.expireWaiterIfStalled()
            }
        }
    }

    /// The timestamps in milliseconds on the `CACurrentMediaTime` clock.
    func endRecording() -> [Double] {
        recording = false
        meter.stop()
        link?.isPaused = true
        watchdog?.cancel()
        watchdog = nil
        resumeWaiter(with: nil)
        return stamps
    }

    func endRecordingFrames() -> Frames {
        let stamps = endRecording()
        return Frames(stampsMs: stamps, busyMs: busy, offsets: offsets)
    }

    func stop() {
        link?.invalidate()
        link = nil
        watchdog?.cancel()
        resumeWaiter(with: nil)
    }

    /// The next frame's timestamp in seconds, or `nil` when no frame arrived for 3 s.
    func nextFrame() async -> Double? {
        guard recording else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    @objc private func tick(_ link: CADisplayLink) {
        lastTickAt = Date()
        if recording {
            stamps.append(link.timestamp * 1000)
            busy.append(meter.takeFrame() * 1000)
            offsets.append(offset)
        }
        resumeWaiter(with: link.timestamp)
    }

    private func resumeWaiter(with value: Double?) {
        guard let pending = waiter else { return }
        waiter = nil
        pending.resume(returning: value)
    }

    private func expireWaiterIfStalled() {
        if waiter != nil, Date().timeIntervalSince(lastTickAt) > 3 { resumeWaiter(with: nil) }
    }
}

/// How long the main thread worked: the time its run loop was awake, Core Animation's commit included.
@MainActor
final class PerfBusyMeter {
    private var observer: CFRunLoopObserver?
    private var awakeSince: Double?
    private var busy = 0.0

    func start() {
        stop()
        busy = 0
        awakeSince = CACurrentMediaTime()
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        // Last of all observers, so the commit that runs before the loop sleeps is counted.
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { [weak self] _, activity in
            MainActor.assumeIsolated {  // lint:allow assume-isolated an observer of the main run loop runs on the main thread
                self?.loopDid(activity)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    func stop() {
        if let observer { CFRunLoopObserverInvalidate(observer) }
        observer = nil
        awakeSince = nil
    }

    /// The work in seconds since the last call.
    func takeFrame() -> Double {
        let now = CACurrentMediaTime()
        if let awakeSince { busy += now - awakeSince }
        awakeSince = now
        defer { busy = 0 }
        return busy
    }

    private func loopDid(_ activity: CFRunLoopActivity) {
        let now = CACurrentMediaTime()
        if activity == .beforeWaiting {
            if let awakeSince { busy += now - awakeSince }
            awakeSince = nil
        } else if awakeSince == nil {
            awakeSince = now
        }
    }
}

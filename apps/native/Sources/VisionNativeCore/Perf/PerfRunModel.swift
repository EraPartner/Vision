public import Foundation

// The pure half of the in-app perf run (`VisionPerfRun`): settings, the scroll plan, frame
// statistics and the results.json shape. The AppKit driver is `apps/native/VisionNative/PerfRun.swift`.
//
// results.json (schemaVersion 1; times in epoch milliseconds unless the name says otherwise):
//
//     {
//       "schemaVersion": 1,
//       "app": { "name", "bundleIdentifier", "variant", "version", "pid" },
//       "machine": { "maximumFramesPerSecond", "backingScale", "windowPixelsWide", "windowPixelsHigh",
//                    "lowPowerMode", "thermalState" },
//       "options": { "idleSeconds", "sustainedSeconds", "renderSeconds" },
//       "processStartEpochMs", "readyEpochMs", "launchToReadyMs",   // launch is measured from process start
//       "afterLaunch": { "cpuSeconds", "footprintMb" },             // after the 10 s settle, process totals
//       "phases": [ {                                               // idle, scroll, pageSwitch, sustained
//           "name", "startEpochMs", "endEpochMs", "wallMs",
//           "cpuSeconds", "cpuUserSeconds", "cpuSystemSeconds",     // this process, over the phase
//           "footprintStartMb", "footprintEndMb",                   // phys_footprint (proc_pid_rusage)
//           "framesTracked",                                        // false for idle: no display link runs
//           "frameStampsMs",                                        // display-link timestamps, monotonic ms
//           "frames": { "frames", "refreshMs", "hitches", "maxIntervalMs" } | null,
//           "steps": [ { "path", "settleMs", "timedOut" } ],        // page switches, in order
//           "scroll": { "found", "distancePx", "durationMs" } | null,
//           "cycles": Int | null,                                   // sustained loop passes
//           "windowVisibleAtEnd", "appActiveAtEnd"
//       } ],
//       "renders": [ { "variant", "startEpochMs", "endEpochMs", "cpuSeconds" } ],   // Home, one part switched off at a time
//       "tour": [ { "path", "pass", "width", "height", "distancePx", "speed", "frameStampsMs", "busyMs",
//                   "offsets", "frames", "busy", "layers", "views", "settleMs", "timedOut" } ],   // every page, opened and scrolled
//       "censuses": [ { "path", "layers", "costs": [ { "cost", "layer", "detail", "count", "points" } ] } ],
//       "error": String | null
//     }
//
// `frameStampsMs` has the shape of the Electron harness's `RawFrames.stamps`, so
// `computeFrameStats` and `fpsBuckets` in scripts/lib/mac-baseline/frames.ts apply to it.

/// What a perf run reads from `UserDefaults`: `defaults write <bundle id> VisionPerfRun <dir>` or
/// the launch argument `-VisionPerfRun <dir>`.
public struct PerfRunSettings: Equatable, Sendable {
    public static let directoryKey = "VisionPerfRun"
    public static let idleSecondsKey = "VisionPerfIdleSeconds"
    public static let sustainedSecondsKey = "VisionPerfSustainedSeconds"
    public static let renderSecondsKey = "VisionPerfRenderSeconds"
    public static let tourKey = "VisionPerfTour"
    public static let defaultIdleSeconds = 30.0
    public static let defaultSustainedSeconds = 60.0

    public let directory: String
    public let idleSeconds: Double
    public let sustainedSeconds: Double
    /// How long each `PerfRenderVariant` shows; 0 (the default) leaves them and the layer census out.
    public let renderSeconds: Double
    /// The pages to open and scroll instead of the usual phases: `all`, or paths with commas between.
    public let tour: [NavigationRegistry.Page]

    public init(
        directory: String, idleSeconds: Double, sustainedSeconds: Double, renderSeconds: Double = 0,
        tour: [NavigationRegistry.Page] = []
    ) {
        self.directory = directory
        self.tour = tour
        self.idleSeconds = idleSeconds
        self.sustainedSeconds = sustainedSeconds
        self.renderSeconds = renderSeconds
    }

    /// `nil` unless the directory key holds an absolute path (after `~` expansion). A malformed
    /// duration falls back to its default instead of cancelling the run.
    public init?(reading read: (String) -> String?) {
        guard let raw = read(Self.directoryKey)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        let directory = (raw as NSString).expandingTildeInPath
        guard directory.hasPrefix("/") else { return nil }
        self.init(
            directory: directory,
            idleSeconds: Self.seconds(read(Self.idleSecondsKey), fallback: Self.defaultIdleSeconds),
            sustainedSeconds: Self.seconds(read(Self.sustainedSecondsKey), fallback: Self.defaultSustainedSeconds),
            renderSeconds: Self.seconds(read(Self.renderSecondsKey), fallback: 0),
            tour: Self.pages(read(Self.tourKey)))
    }

    private static func pages(_ raw: String?) -> [NavigationRegistry.Page] {
        guard let raw else { return [] }
        if raw == "all" { return NavigationRegistry.Page.allCases }  // lint:allow string-literal-compare a launch argument
        return raw.split(separator: ",").compactMap {
            NavigationRegistry.Page(rawValue: $0.trimmingCharacters(in: .whitespaces))
        }
    }

    private static func seconds(_ raw: String?, fallback: Double) -> Double {
        guard let raw, let value = Double(raw.trimmingCharacters(in: .whitespaces)), value.isFinite, value >= 0
        else { return fallback }
        return value
    }
}

/// The pages and dwell times of scripts/mac-baseline.ts (`DEFAULT_PAGES`).
public enum PerfRunScript: Sendable {
    public static let pages: [NavigationRegistry.Page] = [
        .home, .transactions, .accounts, .statistics, .plannedPayments, .portfolio,
    ]
    /// Passes over `pages` in the page-switch phase.
    public static let pageSwitchPasses = 2
    /// The wait after a page switch before the next step (the harness waits for 400 ms of quiet).
    public static let dwellSeconds = 0.45
    /// The harness settles 10 s after launch, then idles on Home.
    public static let settleSeconds = 10.0
    /// A sustained cycle visits the ledger, then at most this many of the other pages.
    public static let sustainedOtherPages = 3

    /// The pages a sustained cycle visits after the ledger scroll.
    public static func sustainedPages() -> [NavigationRegistry.Page] {
        Array(pages.filter { $0 != .transactions }.prefix(sustainedOtherPages))
    }
}

/// A steady scroll down and back up, like the harness's programmatic fallback (1500 px/s).
public struct PerfScrollPlan: Equatable, Sendable {
    public static let speed = 1500.0
    /// One leg of the ledger phase: 5 s down and 5 s up, about 10 s in all.
    public static let ledgerLeg = 7500.0
    /// One leg inside the sustained loop (the harness uses 6000 px).
    public static let sustainedLeg = 6000.0
    /// Shorter scrollers are not worth measuring.
    public static let minimumTravel = 50.0

    /// One way, in points.
    public let distance: Double
    public let speed: Double

    public init?(maxOffset: Double, legLimit: Double, speed: Double = Self.speed) {
        let leg = min(maxOffset, legLimit)
        guard leg.isFinite, leg >= Self.minimumTravel, speed > 0 else { return nil }
        distance = leg
        self.speed = speed
    }

    public var duration: Double { 2 * distance / speed }

    /// The distance from the top at `elapsed` seconds: down, then back; 0 outside the run.
    public func offset(at elapsed: Double) -> Double {
        guard elapsed > 0, elapsed < duration else { return 0 }
        let travelled = elapsed * speed
        return travelled <= distance ? travelled : 2 * distance - travelled
    }

    public func isFinished(at elapsed: Double) -> Bool { elapsed >= duration }
}

public struct PerfFrameStats: Codable, Equatable, Sendable {
    public var frames: Int
    /// The 10th percentile frame interval, like `computeFrameStats` in the Electron harness.
    public var refreshMs: Double
    /// Frames whose interval exceeds `PerfFrameAnalysis.hitchFactor` refresh intervals.
    public var hitches: Int
    public var maxIntervalMs: Double
}

public enum PerfFrameAnalysis: Sendable {
    public static let hitchFactor = 1.5

    public static func intervalsMs(_ stampsMs: [Double]) -> [Double] {
        guard stampsMs.count > 1 else { return [] }
        return zip(stampsMs.dropFirst(), stampsMs).map { $0 - $1 }
    }

    public static func percentile(_ sorted: [Double], _ percent: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let rank = Int((percent / 100 * Double(sorted.count)).rounded(.up)) - 1
        return sorted[min(sorted.count - 1, max(0, rank))]
    }

    /// `nil` when fewer than two frames were recorded.
    public static func stats(stampsMs: [Double]) -> PerfFrameStats? {
        let intervals = intervalsMs(stampsMs)
        guard let refresh = percentile(intervals.sorted(), 10) else { return nil }
        let limit = refresh * hitchFactor
        return PerfFrameStats(
            frames: stampsMs.count, refreshMs: refresh, hitches: intervals.filter { $0 > limit }.count,
            maxIntervalMs: intervals.max() ?? 0)
    }
}

public enum PerfPhaseName: String, Codable, Sendable {
    case idle, scroll, pageSwitch, sustained
}

public struct PerfStep: Codable, Equatable, Sendable {
    public var path: String
    public var settleMs: Double
    public var timedOut: Bool

    public init(path: String, settleMs: Double, timedOut: Bool) {
        self.path = path
        self.settleMs = settleMs
        self.timedOut = timedOut
    }
}

public struct PerfScrollDetail: Codable, Equatable, Sendable {
    public var found: Bool
    public var distancePx: Double
    public var durationMs: Double

    public init(found: Bool, distancePx: Double, durationMs: Double) {
        self.found = found
        self.distancePx = distancePx
        self.durationMs = durationMs
    }
}

/// A one-second sample, not an allocation high-water mark. Old result files omit this field.
public struct PerfMemorySample: Codable, Equatable, Sendable {
    public let elapsedMs: Double
    public let footprintMb: Double

    public init(elapsedMs: Double, footprintMb: Double) {
        self.elapsedMs = elapsedMs
        self.footprintMb = footprintMb
    }
}

public struct PerfPhaseResult: Codable, Equatable, Sendable {
    public var name: PerfPhaseName
    public var startEpochMs: Double
    public var endEpochMs: Double
    public var wallMs: Double
    public var cpuSeconds: Double
    public var cpuUserSeconds: Double
    public var cpuSystemSeconds: Double
    public var footprintStartMb: Double
    public var footprintEndMb: Double
    public var framesTracked: Bool
    public var frameStampsMs: [Double]
    public var frames: PerfFrameStats?
    public var steps: [PerfStep]
    public var scroll: PerfScrollDetail?
    public var cycles: Int?
    public var windowVisibleAtEnd: Bool
    public var appActiveAtEnd: Bool
    public var memorySamples: [PerfMemorySample]?

    public init(
        name: PerfPhaseName, startEpochMs: Double, endEpochMs: Double, wallMs: Double, cpuSeconds: Double,
        cpuUserSeconds: Double, cpuSystemSeconds: Double, footprintStartMb: Double, footprintEndMb: Double,
        framesTracked: Bool, frameStampsMs: [Double], steps: [PerfStep], scroll: PerfScrollDetail?, cycles: Int?,
        windowVisibleAtEnd: Bool, appActiveAtEnd: Bool, memorySamples: [PerfMemorySample]? = nil
    ) {
        self.name = name
        self.startEpochMs = startEpochMs
        self.endEpochMs = endEpochMs
        self.wallMs = wallMs
        self.cpuSeconds = cpuSeconds
        self.cpuUserSeconds = cpuUserSeconds
        self.cpuSystemSeconds = cpuSystemSeconds
        self.footprintStartMb = footprintStartMb
        self.footprintEndMb = footprintEndMb
        self.framesTracked = framesTracked
        self.frameStampsMs = frameStampsMs
        self.frames = PerfFrameAnalysis.stats(stampsMs: frameStampsMs)
        self.steps = steps
        self.scroll = scroll
        self.cycles = cycles
        self.windowVisibleAtEnd = windowVisibleAtEnd
        self.appActiveAtEnd = appActiveAtEnd
        self.memorySamples = memorySamples
    }
}

/// What Home shows while the GPU is sampled from outside the app (`powermetrics`): the difference
/// between two variants is what the part costs. The motion runs in all but `still`.
public enum PerfRenderVariant: String, Codable, CaseIterable, Sendable {
    /// Twice, first and last, so a drift of the machine shows.
    case shipped
    /// The decoration held on its frame, as after 30 s without input.
    case still
    case drift10, drift60
    case noGrain, noSidebarMaterial
    /// Scrolled, so the bar's material shows.
    case scrolled
    case shippedAgain
}

public struct PerfRenderResult: Codable, Equatable, Sendable {
    public var variant: PerfRenderVariant
    public var startEpochMs: Double
    public var endEpochMs: Double
    public var cpuSeconds: Double

    public init(variant: PerfRenderVariant, startEpochMs: Double, endEpochMs: Double, cpuSeconds: Double) {
        self.variant = variant
        self.startEpochMs = startEpochMs
        self.endEpochMs = endEpochMs
        self.cpuSeconds = cpuSeconds
    }
}

/// The costly layers of one page (`LayerCensus`), the same ones counted together.
public struct PerfPageCensus: Codable, Equatable, Sendable {
    public struct Cost: Codable, Equatable, Sendable {
        public var cost: String
        public var layer: String
        public var detail: String
        public var count: Int
        /// The area of all of them, in square points.
        public var points: Double

        public init(cost: String, layer: String, detail: String, count: Int, points: Double) {
            self.cost = cost
            self.layer = layer
            self.detail = detail
            self.count = count
            self.points = points
        }
    }

    public var path: String
    public var layers: Int
    public var costs: [Cost]

    public init(path: String, layers: Int, costs: [Cost]) {
        self.path = path
        self.layers = layers
        self.costs = costs
    }
}

/// The work the main thread did between two display frames. A frame that takes longer than the
/// display's interval is one the eye can see missing.
public struct PerfBusyStats: Codable, Equatable, Sendable {
    public var medianMs: Double
    public var p95Ms: Double
    public var p99Ms: Double
    public var maxMs: Double
    public var totalMs: Double
    /// Frames that miss a 120 Hz and a 60 Hz display.
    public var over8: Int
    public var over16: Int

    public init?(busyMs: [Double]) {
        let sorted = busyMs.sorted()
        guard let median = PerfFrameAnalysis.percentile(sorted, 50), let p95 = PerfFrameAnalysis.percentile(sorted, 95),
            let p99 = PerfFrameAnalysis.percentile(sorted, 99), let longest = sorted.last
        else { return nil }
        medianMs = median
        p95Ms = p95
        p99Ms = p99
        maxMs = longest
        totalMs = sorted.reduce(0, +)
        over8 = sorted.count { $0 > 8.3 }
        over16 = sorted.count { $0 > 16.6 }
    }
}

/// One pass of the page tour.
public enum PerfTourPass: String, Codable, Sendable, CaseIterable {
    /// The page opens and settles; nothing scrolls.
    case open
    /// Down and up at a reading speed, right after opening: what is built late shows here.
    case first
    /// The same again, with everything built once.
    case again
    /// A hard fling.
    case fast

    public static let scrolling: [PerfTourPass] = [.first, .again, .fast]

    public var speed: Double { self == .fast ? 6000 : PerfScrollPlan.speed }
    public var legLimit: Double { self == .fast ? 12_000 : 4500 }
}

public struct PerfTourResult: Codable, Equatable, Sendable {
    public var path: String
    public var pass: PerfTourPass
    /// The visible part of the scroll view.
    public var width: Double
    public var height: Double
    public var distancePx: Double
    public var frameStampsMs: [Double]
    /// The main thread's work before each of `frameStampsMs`, and where the page stood.
    public var busyMs: [Double]
    public var offsets: [Double]
    public var frames: PerfFrameStats?
    public var busy: PerfBusyStats?
    public var layers: Int
    public var views: Int
    public var settleMs: Double
    public var timedOut: Bool

    public init(
        path: String, pass: PerfTourPass, width: Double, height: Double, distancePx: Double, frameStampsMs: [Double],
        busyMs: [Double], offsets: [Double], layers: Int, views: Int, settleMs: Double, timedOut: Bool
    ) {
        self.path = path
        self.pass = pass
        self.width = width
        self.height = height
        self.distancePx = distancePx
        self.frameStampsMs = frameStampsMs
        self.busyMs = busyMs
        self.offsets = offsets
        frames = PerfFrameAnalysis.stats(stampsMs: frameStampsMs)
        busy = PerfBusyStats(busyMs: busyMs)
        self.layers = layers
        self.views = views
        self.settleMs = settleMs
        self.timedOut = timedOut
    }
}

public struct PerfAppInfo: Codable, Equatable, Sendable {
    public var name: String
    public var bundleIdentifier: String
    public var variant: String
    public var version: String
    public var pid: Int

    public init(name: String, bundleIdentifier: String, variant: String, version: String, pid: Int) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.variant = variant
        self.version = version
        self.pid = pid
    }
}

public struct PerfMachineInfo: Codable, Equatable, Sendable {
    public var maximumFramesPerSecond: Int
    public var backingScale: Double
    public var windowPixelsWide: Double
    public var windowPixelsHigh: Double
    public var lowPowerMode: Bool
    public var thermalState: Int

    public init(
        maximumFramesPerSecond: Int, backingScale: Double, windowPixelsWide: Double, windowPixelsHigh: Double,
        lowPowerMode: Bool, thermalState: Int
    ) {
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.backingScale = backingScale
        self.windowPixelsWide = windowPixelsWide
        self.windowPixelsHigh = windowPixelsHigh
        self.lowPowerMode = lowPowerMode
        self.thermalState = thermalState
    }
}

public struct PerfOptionsInfo: Codable, Equatable, Sendable {
    public var idleSeconds: Double
    public var sustainedSeconds: Double
    public var renderSeconds: Double?

    public init(idleSeconds: Double, sustainedSeconds: Double, renderSeconds: Double? = nil) {
        self.idleSeconds = idleSeconds
        self.sustainedSeconds = sustainedSeconds
        self.renderSeconds = renderSeconds
    }
}

public struct PerfProcessSnapshot: Codable, Equatable, Sendable {
    public var cpuSeconds: Double
    public var footprintMb: Double

    public init(cpuSeconds: Double, footprintMb: Double) {
        self.cpuSeconds = cpuSeconds
        self.footprintMb = footprintMb
    }
}

public struct PerfRunResults: Codable, Equatable, Sendable {
    public static let fileName = "results.json"
    /// The phase now running, rewritten as each starts: the harness's profiling pass samples the
    /// process while a phase runs.
    public static let phaseFileName = "phase.txt"

    public var schemaVersion = 1
    public var app: PerfAppInfo
    public var machine: PerfMachineInfo?
    public var options: PerfOptionsInfo
    public var processStartEpochMs: Double
    public var readyEpochMs: Double?
    public var launchToReadyMs: Double?
    public var afterLaunch: PerfProcessSnapshot?
    public var phases: [PerfPhaseResult]
    public var renders: [PerfRenderResult]?
    public var censuses: [PerfPageCensus]?
    public var tour: [PerfTourResult]?
    public var error: String?

    public init(
        app: PerfAppInfo, machine: PerfMachineInfo?, options: PerfOptionsInfo, processStartEpochMs: Double,
        readyEpochMs: Double?, afterLaunch: PerfProcessSnapshot?, phases: [PerfPhaseResult],
        renders: [PerfRenderResult]? = nil, censuses: [PerfPageCensus]? = nil, tour: [PerfTourResult]? = nil,
        error: String?
    ) {
        self.app = app
        self.machine = machine
        self.options = options
        self.processStartEpochMs = processStartEpochMs
        self.readyEpochMs = readyEpochMs
        self.launchToReadyMs = readyEpochMs.map { $0 - processStartEpochMs }
        self.afterLaunch = afterLaunch
        self.phases = phases
        self.renders = renders
        self.censuses = censuses
        self.tour = tour
        self.error = error
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

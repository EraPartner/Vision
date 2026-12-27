import AppKit
import Darwin
import QuartzCore
import VisionNativeCore
import VisionNativeUI

/// Process measurements for the perf run: start time, CPU time and physical footprint.
enum PerfProbes {
    /// The process start time in epoch milliseconds (`kinfo_proc.p_starttime`), so the launch
    /// is measured from exec, not from the first line of Swift.
    static func processStartEpochMs() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let status = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard status == 0 else { return Date().timeIntervalSince1970 * 1000 }
        let started = info.kp_proc.p_un.__p_starttime
        return Double(started.tv_sec) * 1000 + Double(started.tv_usec) / 1000
    }

    /// User and system CPU seconds of this process so far (all threads).
    static func cpuSeconds() -> (user: Double, system: Double) {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return (0, 0) }
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000 }
        return (seconds(usage.ru_utime), seconds(usage.ru_stime))
    }

    /// `ri_phys_footprint` (`proc_pid_rusage`): what Activity Monitor calls Memory, in MB. The
    /// same figure as `task_vm_info.phys_footprint`, without the Mach task port global.
    static func footprintMb() -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { raw in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, raw)
            }
        }
        guard status == 0 else { return 0 }
        return Double(info.ri_phys_footprint) / 1_048_576
    }

    static func snapshot() -> PerfProcessSnapshot {
        let cpu = cpuSeconds()
        return PerfProcessSnapshot(cpuSeconds: cpu.user + cpu.system, footprintMb: footprintMb())
    }

    @MainActor static func viewCount(_ root: NSView) -> Int {
        root.subviews.reduce(1) { $0 + viewCount($1) }
    }

    @MainActor static func census(path: String, of root: CALayer) -> PerfPageCensus {
        let census = LayerCensus(of: root)
        var costs: [String: PerfPageCensus.Cost] = [:]
        for entry in census.entries {
            let key = "\(entry.cost.rawValue) \(entry.layer) \(entry.detail)"
            var cost = costs[key] ?? PerfPageCensus.Cost(
                cost: entry.cost.rawValue, layer: entry.layer, detail: entry.detail, count: 0, points: 0)
            cost.count += 1
            cost.points += Double(entry.size.width * entry.size.height)
            costs[key] = cost
        }
        return PerfPageCensus(
            path: path, layers: census.layers, costs: costs.values.sorted { $0.points > $1.points })
    }
}

/// The moving background and the material over it, found by view class for the render variants.
@MainActor
struct PerfAtmosphere {
    private(set) var grain: [NSView] = []
    private(set) var materials: [NSView] = []
    private var blobs: [NSView] = []

    init(_ root: NSView) {
        var pending: [NSView] = [root]
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            switch AtmosphereView(view) {
            case .grain: grain.append(view)
            case .blobs: blobs.append(view)
            // The window's own effect view is hidden, and stays so.
            case .material: if !view.isHidden { materials.append(view) }
            case nil: break
            }
        }
    }

    /// Runs the drift at another rate from where it stands.
    func setDriftRate(_ rate: Float) {
        for layer in blobs.flatMap({ $0.layer?.sublayers ?? [] }) {
            for key in layer.animationKeys() ?? [] {
                guard let animation = layer.animation(forKey: key)?.copy() as? CAAnimation else { continue }
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
                layer.add(animation, forKey: key)
            }
        }
    }
}

/// The vertical scroll view the harness scrolls: SwiftUI's `ScrollView` is an `NSScrollView`, so
/// the screen's ledger is the visible one with the largest area that has room to scroll.
@MainActor
struct PerfScroller {
    let scrollView: NSScrollView

    /// Content points between the top and the bottom stop.
    var maxOffset: Double {
        guard let document = scrollView.documentView else { return 0 }
        let insets = scrollView.contentInsets
        let visible = scrollView.contentView.bounds.height
        return Double(document.frame.height - visible + insets.top + insets.bottom)
    }

    /// Scrolls to `offset` points below the top stop.
    func setOffset(_ offset: Double) {
        guard let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let insets = scrollView.contentInsets
        let travel = CGFloat(offset)
        let y: CGFloat
        if document.isFlipped {
            y = -insets.top + travel
        } else {
            y = document.frame.height - clip.bounds.height + insets.top - travel
        }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Everything that scrolls down on the page, the largest first; the sidebar and small lists are left out.
    static func all(in root: NSView) -> [PerfScroller] {
        candidates(in: root)
            .filter { $0.scroller.scrollView.contentView.bounds.width > 400 && $0.area > 100_000 }
            .sorted { $0.area > $1.area }
            .map(\.scroller)
    }

    static func largest(in root: NSView) -> PerfScroller? {
        candidates(in: root).max { $0.area < $1.area }?.scroller
    }

    private static func candidates(in root: NSView) -> [(scroller: PerfScroller, area: Double)] {
        var found: [(scroller: PerfScroller, area: Double)] = []
        var pending: [NSView] = [root]
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard let scrollView = view as? NSScrollView, !scrollView.isHiddenOrHasHiddenAncestor else { continue }
            let candidate = PerfScroller(scrollView: scrollView)
            guard candidate.maxOffset > PerfScrollPlan.minimumTravel else { continue }
            let size = scrollView.contentView.bounds.size
            found.append((candidate, Double(size.width * size.height)))
        }
        return found
    }
}

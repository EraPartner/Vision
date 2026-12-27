import Foundation

extension NativeData {
    static let usage =
        "usage: vision-native-data copy-real [--execute] | demo-reset [--execute] | "
        + "demo-sync --from seed|electron|native [--execute] | compare --real|--demo [--ignore <tables>]"

    private enum Command: String {
        case copyReal = "copy-real"
        case demoReset = "demo-reset"
        case demoSync = "demo-sync"
        case compare
    }
    private enum DemoSource: String { case seed, electron, native }

    /// The command line. `print` receives each stdout line; failures throw `ToolError`.
    /// Returns the exit code: 0, or 2 when `compare` finds differences.
    public static func run(
        _ arguments: [String], home: String, isRunning: (AppData) -> Bool = isAppRunning,
        print: (String) -> Void
    ) throws -> Int32 {
        guard let command = arguments.first else { throw ToolError(usage) }
        let rest = Array(arguments.dropFirst())
        let execute = rest.contains("--execute")
        func option(_ name: String) -> String? {
            guard let index = rest.firstIndex(of: name), index + 1 < rest.count else { return nil }
            return rest[index + 1]
        }

        switch Command(rawValue: command) {
        case .copyReal:
            let plan = CopyPlan(
                from: vision, to: native, source: dataPaths(vision, home: home),
                destination: dataPaths(native, home: home))
            print("Copy \(plan.source.root)\n  -> \(plan.destination.root)")
            guard execute else {
                print("Dry run. Add --execute to copy. Vision is only read; Vision Native's current data is kept.")
                return 0
            }
            report(try copyAppData(plan, isRunning: isRunning), to: plan.to, print: print)
            return 0

        case .demoReset:
            guard execute else {
                print("Dry run. Add --execute to make Vision Native Demo reset to its synthetic dataset on next launch.")
                return 0
            }
            try requestDemoReset(nativeDemo, dataPaths(nativeDemo, home: home))
            print("Requested. Quit and reopen Vision Native Demo to restore the canonical synthetic dataset.")
            return 0

        case .demoSync:
            let from = option("--from")
            let electron = dataPaths(visionDemo, home: home)
            let swift = dataPaths(nativeDemo, home: home)
            if from == DemoSource.seed.rawValue {
                guard execute else {
                    print("Dry run. Add --execute to make both Demos reset to their synthetic dataset on next launch.")
                    return 0
                }
                try requestDemoReset(visionDemo, electron)
                try requestDemoReset(nativeDemo, swift)
                print("Requested. Quit and reopen Vision Demo and Vision Native Demo.")
                return 0
            }
            let plan: CopyPlan
            switch from.flatMap(DemoSource.init) {
            case .electron: plan = CopyPlan(from: visionDemo, to: nativeDemo, source: electron, destination: swift)
            case .native: plan = CopyPlan(from: nativeDemo, to: visionDemo, source: swift, destination: electron)
            case .seed, nil: throw ToolError(usage)
            }
            print("Copy \(plan.source.root)\n  -> \(plan.destination.root)")
            guard execute else {
                print("Dry run. Add --execute to copy.")
                return 0
            }
            report(try copyAppData(plan, isRunning: isRunning), to: plan.to, print: print)
            return 0

        case .compare:
            let real = rest.contains("--real")
            let demo = rest.contains("--demo")
            guard real != demo else { throw ToolError(usage) }
            let ignore = Set((option("--ignore") ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty })
            let (left, right) = real ? (vision, native) : (visionDemo, nativeDemo)
            let comparison = try compareApps(dataPaths(left, home: home), dataPaths(right, home: home), ignore: ignore)
            print(formatComparison(comparison, leftName: left.name, rightName: right.name))
            return comparison.differences.isEmpty ? 0 : 2

        case nil:
            throw ToolError(usage)
        }
    }

    private static func report(_ result: CopyResult, to app: AppData, print: (String) -> Void) {
        print("Copied (schema version \(result.schemaVersion)).")
        if let previous = result.previousDatabase { print("  previous database kept at \(previous)") }
        if let previous = result.previousAttachments { print("  previous attachments kept at \(previous)") }
        if !result.attachmentsCopied { print("  the source has no attachments folder") }
        print("Open \(app.name): it verifies the copy and applies any pending migration on launch.")
    }

    /// `VISION_DATA_HOME`, else the home directory.
    public static func home(environment: [String: String]? = nil) -> String {
        let environment = environment ?? ProcessInfo.processInfo.environment
        if let home = environment["VISION_DATA_HOME"], !home.isEmpty { return home }
        return NSHomeDirectory()
    }
}

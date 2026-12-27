import AppKit
import OSLog
import VisionBackend
import VisionNativeCore

/// Process-wide runtime objects.
enum AppRuntime {
    /// Debug builds honour the payload override (`VISION_NATIVE_RUNTIME_DIR`); Release builds
    /// ignore it.
    #if DEBUG
        static let isDebugBuild = true
    #else
        static let isDebugBuild = false
    #endif
    /// Vision Native or Vision Native Demo, from the `VisionNativeVariant` Info.plist key
    /// the `VISION_NATIVE_VARIANT` build setting writes.
    static let variant = NativeVariant.fromInfoPlist(
        Bundle.main.object(forInfoDictionaryKey: NativeVariant.infoPlistKey))
    /// The backend's services, one set for the envelope routes, the native screen services and
    /// the background work (ADR-286).
    static let appBackend = InProcessBackend.AppDependencies(database: AppRuntime.backendDatabase)
    /// The envelope routes over those services, for the calls that still go through `APIClient`.
    static let routes = InProcessBackend.live(AppRuntime.appBackend)
    /// The warmup, the analysis monitors and the resumed AI investigations.
    static let backgroundWork = BackgroundWork(services: AppRuntime.appBackend)
    /// The in-process Swift backend's connection (ADR-270, ADR-272); the runtime suspends it
    /// while the database file is busy (migration, backup, restore) and resumes it afterwards.
    static let backendDatabase = BackendDatabase()
    /// Starts and stops Vision Native's backend, which opens the SQLite database in-process.
    static let supervisor = RuntimeSupervisor.live(
        allowPayloadOverride: AppRuntime.isDebugBuild, variant: AppRuntime.variant,
        databaseHolder: AppRuntime.backendDatabase,
        // The database tool's verify, snapshot and create, in-process (P29).
        databaseFiles: DatabaseFile.Operations(),
        // The launch waits only for the materialized views to settle.
        inProcessWarmup: { @Sendable in await AppRuntime.backgroundWork.start() })
    /// The Vision version the bundled runtime payload was prepared from (`appVersion` in its
    /// manifest), which Electron reports as `app.getVersion()`: the About section, the update
    /// check and backups use it rather than the app bundle's own version. `nil` without a payload.
    static let visionVersion: String? = {
        let fileSystem = LocalFileSystem()
        guard
            let payload = try? RuntimePayload.locate(
                environment: ProcessInfo.processInfo.environment, resourcesDirectory: Bundle.main.resourcePath,
                allowOverride: isDebugBuild, fileSystem: fileSystem)
        else { return nil }
        return RuntimePayload.appVersion(runtimeRoot: payload.runtimeDirectory, fileSystem: fileSystem)
    }()
    static let logger = Logger(subsystem: "com.vaultvoyager.vision-native", category: "runtime")
    static let shellLogger = Logger(subsystem: "com.vaultvoyager.vision-native", category: "shell")
    /// The `will-quit` hard timeout in `packaging/electron/main.ts`.
    static let shutdownTimeout: Duration = .seconds(45)
}

/// An AppKit entry point rather than a SwiftUI `App`, so the menu bar, dock menu and window
/// chrome follow Electron's shell instead of SwiftUI's defaults. SwiftUI draws the launch
/// state inside the window.
@main
@MainActor
enum VisionNativeMain {
    static let delegate = AppDelegate()

    static func main() {
        let application = NSApplication.shared
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let shell = ShellController()
    private var quit = QuitSequence()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // What the last launch, a crash or a forced quit left behind.
        HandedOutFiles.clear()
        shell.start()
        shell.readFocusFilter()
        // Off unless the VisionPerfRun default is set: one UserDefaults read.
        PerfRun.startIfRequested(shell: shell)
        // The app delegate lives as long as the app, so nothing removes this observer.
        NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main
        ) { _ in
            // lint:allow fire-and-forget-task a notification handler cannot wait
            Task { await AppRuntime.supervisor.systemTimeZoneDidChange() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        shell.activationDidChange(isActive: true)
    }

    /// Names added or changed while Vision was in front reach Spotlight when it goes to the back.
    func applicationDidResignActive(_ notification: Notification) {
        shell.activationDidChange(isActive: false)
        shell.updateSpotlight()
    }

    /// Electron's `activate`: a dock click shows the hidden window again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { shell.showWindow() }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        shell.dockMenu()
    }

    /// The red close button hides the window; only Quit ends the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Finder's CSV files go to the import card; a share link (`DestinationURL`) opens its destination.
    func application(_ application: NSApplication, open urls: [URL]) {
        shell.openFiles(urls.filter(\.isFileURL))
        for url in urls where !url.isFileURL {
            shell.openDeepLink(url)
        }
    }

    /// A Spotlight result, or the page another app linked to.
    func application(
        _ application: NSApplication, continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        shell.open(userActivity)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Asks first while a native screen has unsaved changes, then stops the supervised
    /// runtime before the app terminates.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch quit.request {
        case .terminateNow: return .terminateNow
        case .wait: return .terminateLater
        case .confirmAndBegin: break
        }
        guard shell.confirmQuitWithUnsavedChanges() else { return .terminateCancel }
        quit.begin()
        Task {
            // The frame save writes settings.json through the supervisor and the quit-time
            // backup needs the running services, so both finish before the shutdown.
            await shell.prepareForQuit()
            await AppRuntime.supervisor.shutdown()
            self.finishShutdown(sender)
        }
        Task {
            try? await Task.sleep(for: AppRuntime.shutdownTimeout)
            AppRuntime.logger.warning("Shutdown hard timeout reached; quitting without waiting for services.")
            self.finishShutdown(sender)
        }
        return .terminateLater
    }

    private func finishShutdown(_ sender: NSApplication) {
        guard quit.finish() else { return }
        sender.reply(toApplicationShouldTerminate: true)
    }
}

import Foundation

/// Asks macOS every few hours for a quiet moment, on power and with little else going on, to look
/// whether a backup is due (ADR-295). An app that stays open for days never reaches the backup at quit.
@MainActor
final class DailyBackupScheduler {
    private let activity = NSBackgroundActivityScheduler(
        identifier: (Bundle.main.bundleIdentifier ?? "com.vaultvoyager.vision-native") + ".daily-backup")

    func start(_ look: @escaping @MainActor () async -> Void) {
        activity.repeats = true
        activity.interval = 2 * 3600
        activity.tolerance = 3600
        activity.qualityOfService = .utility
        activity.schedule { completion in
            Task { @MainActor in await look() }  // lint:allow fire-and-forget-task the backup ends by itself and quit waits for it
            completion(.finished)
        }
    }
}

import AppKit
import VisionNativeCore

/// Tells the shell when "today" is another day: at midnight, on the first wake after it, and when
/// the clock or the time zone changes. A clock that only drifts back in step says nothing.
@MainActor
final class DayWatch {
    private struct Today: Equatable {
        let day: Date
        let timeZone: String

        static var current: Today {
            Today(
                day: PlannedDates.local.startOfDay(for: Date()),
                timeZone: TimeZone.autoupdatingCurrent.identifier)
        }
    }

    private var today = Today.current
    private var observers: [any NSObjectProtocol] = []

    func start(_ dayDidChange: @escaping @MainActor () -> Void) {
        guard observers.isEmpty else { return }
        let names: [Notification.Name] = [
            .NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // lint:allow fire-and-forget-task a notification handler cannot wait
                Task { @MainActor in
                    guard let self, case let now = Today.current, now != self.today else { return }
                    self.today = now
                    dayDidChange()
                }
            }
        }
    }
}

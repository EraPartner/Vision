import Foundation
import UserNotifications
import VisionNativeCore
import os

/// Vision's notifications: the result of a backup at quit, work that ended while another app was in
/// front (`FinishedWork`), and the payment reminders macOS shows by itself (`PaymentReminders`).
/// Permission is asked once, when there is a backup result or a reminder to show.
@MainActor
final class SystemNotifier: NSObject {
    private let appName: String
    private let logger: Logger
    private var authorization: Task<Bool, Never>?
    private var reminderWork: Task<Void, Never>?
    /// A reminder was clicked.
    var showPlannedPayments: (@MainActor () -> Void)?
    /// Opens the page of a notification about finished work.
    var open: (@MainActor (String) -> Void)?

    private nonisolated static let paymentCategory = "payment"
    private nonisolated static let snoozeAction = "snooze"
    private nonisolated static let laterBodyKey = "laterBody"
    private nonisolated static let linkKey = "link"
    private nonisolated static let snoozedPrefix = PaymentReminders.idPrefix + "snoozed."

    init(appName: String, logger: Logger) {
        self.appName = appName
        self.logger = logger
        super.init()
    }

    /// Before the app finishes launching, so a click that starts Vision is not lost.
    func start() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// `askIfNeeded: false` posts only when permission was already granted, so a quit never
    /// waits on the permission prompt.
    @discardableResult
    func post(_ body: String, askIfNeeded: Bool = true) async -> Bool {
        let allowed: Bool
        if askIfNeeded {
            allowed = await isAuthorized()
        } else {
            allowed = await Self.authorizationStatus() == .authorized
        }
        guard allowed else { return false }
        let content = UNMutableNotificationContent()
        content.title = appName
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            logger.warning("[notify] not delivered: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: - Finished work

    /// Says that work is done, when notifications are allowed already: an answer is no reason to ask.
    func announce(_ work: FinishedWork, text: String) {
        let content = UNMutableNotificationContent()
        content.title = appName
        content.body = text
        content.sound = .default
        content.userInfo = [Self.linkKey: DestinationURL.encode(work.destination)]
        let request = UNNotificationRequest(identifier: work.id, content: content, trigger: nil)
        // lint:allow fire-and-forget-task the work it reports is done, and a failure is logged
        Task { [logger] in
            guard await Self.authorizationStatus() == .authorized else { return }
            do { try await UNUserNotificationCenter.current().add(request) } catch {
                logger.warning("[notify] not delivered: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func clearFinishedWork() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: FinishedWork.ids)
    }

    // MARK: - Payment reminders

    /// Replaces the waiting reminders with these. Without any, nothing asks for permission.
    ///
    /// - Parameter keepsSnoozed: a reminder put off until tomorrow stays; `false` drops it too.
    func schedule(_ reminders: [PaymentReminder], strings: ShellStrings, keepsSnoozed: Bool) {
        let previous = reminderWork
        let show = strings.t(.remindersShow)
        let snooze = strings.t(.remindersSnooze)
        // lint:allow fire-and-forget-task held, and each run waits for the one before
        reminderWork = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if !reminders.isEmpty {
                guard await self.isAuthorized() else { return }
            }
            await Self.replace(with: reminders, show: show, snooze: snooze, keepsSnoozed: keepsSnoozed)
        }
    }

    @concurrent private nonisolated static func replace(
        with reminders: [PaymentReminder], show: String, snooze: String, keepsSnoozed: Bool
    ) async {
        let center = UNUserNotificationCenter.current()
        let ids = Set(reminders.map(\.id))
        let outdated = await center.pendingNotificationRequests().map(\.identifier).filter { id in
            id.hasPrefix(PaymentReminders.idPrefix) && !ids.contains(id)
                && !(keepsSnoozed && id.hasPrefix(snoozedPrefix))
        }
        center.removePendingNotificationRequests(withIdentifiers: outdated)
        guard !reminders.isEmpty else { return }
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: paymentCategory,
                actions: [
                    UNNotificationAction(
                        identifier: UNNotificationDefaultActionIdentifier + ".show", title: show,
                        options: .foreground),
                    UNNotificationAction(identifier: snoozeAction, title: snooze),
                ], intentIdentifiers: [])
        ])
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.categoryIdentifier = paymentCategory
            content.threadIdentifier = paymentCategory
            content.userInfo = [laterBodyKey: reminder.laterBody]
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.date, repeats: false)
            await DiagnosticLog.shared.attempt("schedule a payment reminder") {
                try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            }
        }
    }

    /// The same reminder tomorrow at nine.
    private nonisolated static func snooze(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = paymentCategory
        content.threadIdentifier = paymentCategory
        content.userInfo = [laterBodyKey: body]
        // lint:allow system-calendar the trigger reads the components in the same calendar
        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) else { return }
        var date = calendar.dateComponents([.year, .month, .day], from: tomorrow)
        date.hour = 9
        let plain = id.hasPrefix(snoozedPrefix) ? String(id.dropFirst(snoozedPrefix.count)) : id
        let request = UNNotificationRequest(
            identifier: snoozedPrefix + plain, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: false))
        await DiagnosticLog.shared.attempt("put off a payment reminder") {
            try await UNUserNotificationCenter.current().add(request)
        }
    }

    // MARK: - Permission

    nonisolated static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func isAuthorized() async -> Bool {
        if let authorization { return await authorization.value }
        let logger = logger
        let task = Task { () -> Bool in
            do {
                return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                logger.warning("[notify] unavailable: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        authorization = task
        return await task.value
    }
}

extension SystemNotifier: UNUserNotificationCenterDelegate {
    /// A reminder also shows while Vision is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        if let link = request.content.userInfo[Self.linkKey] as? String {
            await open?(link)
            return
        }
        guard request.identifier.hasPrefix(PaymentReminders.idPrefix) else { return }
        if response.actionIdentifier == Self.snoozeAction {
            await Self.snooze(
                id: request.identifier, title: request.content.title,
                body: request.content.userInfo[Self.laterBodyKey] as? String ?? request.content.body)
        } else {
            await showPlannedPayments?()
        }
    }
}

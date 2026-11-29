import Foundation
import UserNotifications
import DexBarCore

@MainActor
final class Notifier {
    static let thresholds = [80, 95]
    private static let ledgerKey = "notificationLedger.v1"
    private static let resetCreditLedgerKey = "resetCreditReminderLedger.v1"
    nonisolated static let resetCreditReminderPrefix = "reset-credit-expiry/"

    private let defaults: UserDefaults
    private var ledger: NotificationLedger
    private var resetCreditLedger: ResetCreditReminderLedger

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.ledgerKey),
           let saved = try? JSONDecoder().decode(NotificationLedger.self, from: data) {
            ledger = saved
        } else {
            ledger = NotificationLedger()
        }
        if let data = defaults.data(forKey: Self.resetCreditLedgerKey),
           let saved = try? JSONDecoder().decode(ResetCreditReminderLedger.self, from: data) {
            resetCreditLedger = saved
        } else {
            resetCreditLedger = ResetCreditReminderLedger()
        }
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @discardableResult
    func evaluate(snapshot: UsageSnapshot, projection: Projection?) -> [String] {
        guard Preferences.shared.notificationsEnabled else { return [] }
        let events = ledger.evaluate(
            snapshot: snapshot,
            projection: projection,
            thresholds: Self.thresholds
        )
        persistLedger()

        for event in events {
            switch event {
            case .threshold(let window, _):
                let prefix = window.bucketName == "General" ? "" : "\(window.bucketName) "
                post(
                    title: "\(prefix)\(window.title) at \(window.roundedPercent)%",
                    body: "Resets \(clockTime(window.resetsAt)) · in \(shortDuration(window.resetsAt.timeIntervalSinceNow))."
                )
            case .weeklyProjection(let projectedPercent):
                post(
                    title: "Weekly usage may run out",
                    body: "At the current pace, DexBar projects \(projectedPercent)% by reset."
                )
            }
        }
        return events.map(\.identifier)
    }

    func evaluateResetCreditReminders(snapshot: UsageSnapshot) async {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        let freshReadingAge: ClosedRange<TimeInterval> = 0 ... 5 * 60
        let checkedAt = Date()
        guard freshReadingAge.contains(checkedAt.timeIntervalSince(snapshot.fetchedAt)) else { return }
        if resetCreditLedger.reconcileIdentifiers(in: snapshot, now: checkedAt) {
            persistResetCreditLedger()
        }
        guard Preferences.shared.notificationsEnabled,
              !resetCreditLedger.dueExpirations(for: snapshot, now: checkedAt).isEmpty
        else { return }

        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard Preferences.shared.notificationsEnabled,
              status == .authorized || status == .provisional
        else { return }

        let now = Date()
        // Authorization can suspend across sleep or a clock change. Wait for the
        // next successful poll if this reading is no longer recent.
        guard freshReadingAge.contains(now.timeIntervalSince(snapshot.fetchedAt)) else { return }
        let expirations = resetCreditLedger.dueExpirations(for: snapshot, now: now)
        guard let nextExpiry = expirations.first?.expiresAt else { return }
        let date = Self.resetCreditExpiryDescription(nextExpiry)
        let content = UNMutableNotificationContent()
        if expirations.count == 1 {
            content.title = "Reset credit expires soon"
            content.body = "Use it before \(date)."
        } else {
            content.title = "\(expirations.count) reset credits expire soon"
            content.body = "The first expires \(date)."
        }
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: Self.resetCreditReminderPrefix + UUID().uuidString,
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            resetCreditLedger.recordDelivery(expirations, in: snapshot, now: now)
            persistResetCreditLedger()
        } catch {
            // A later successful reading can retry a reminder that couldn't be posted.
        }
    }

    nonisolated static func resetCreditExpiryDescription(
        _ expiration: Date,
        timeZone: TimeZone = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone)
            .weekday(.abbreviated).day().month(.abbreviated)
            .hour().minute(.twoDigits).second(.twoDigits).timeZone(.specificName(.short))
        return expiration.formatted(style)
    }

    func clearUsageNotifications() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let usageIdentifiers = notifications.map(\.request.identifier)
                .filter { !$0.hasPrefix(Self.resetCreditReminderPrefix) }
            UNUserNotificationCenter.current()
                .removeDeliveredNotifications(withIdentifiers: usageIdentifiers)
        }
    }

    private func persistLedger() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: Self.ledgerKey)
    }

    private func persistResetCreditLedger() {
        guard let data = try? JSONEncoder().encode(resetCreditLedger) else { return }
        defaults.set(data, forKey: Self.resetCreditLedgerKey)
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }
}

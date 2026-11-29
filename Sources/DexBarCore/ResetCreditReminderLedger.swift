import CryptoKit
import Foundation

/// Records which reset credits have already prompted a reminder across relaunches.
public struct ResetCreditReminderLedger: Codable, Sendable {
    private struct Reminder: Codable, Hashable, Sendable {
        let account: Data?
        let credit: Data?
        let expiration: Date

        init(account: Data?, expiry: ResetCreditExpiry) {
            self.init(account: account, expiration: expiry.expiresAt, credit: ResetCreditReminderLedger.identifierHash(expiry.creditID))
        }

        init(account: Data?, expiration: Date, credit: Data? = nil) {
            self.account = credit == nil ? account : nil
            self.expiration = expiration
            self.credit = credit
        }
    }

    private static let quietStart = 21
    private static let quietEnd = 8
    private static let eveningReminder = 18
    // Allow a five-minute poll, timer leeway, and the Codex read before quiet hours.
    private static let preQuietPollingBuffer: TimeInterval = 7 * 60
    private var sent: [Reminder: Int] = [:]
    // Account and expiry scope for sent IDs that might temporarily lose their identity.
    // Optional so existing ledgers containing only sent records still decode.
    private var availableIdentified: [Reminder: Set<Data>]?
    // Only anonymous deliveries observed with enough identity evidence can be
    // transferred. Older ledgers still count toward anonymous repeat suppression.
    private var transferableAnonymousDeliveries: [Reminder: Int]?

    public init() {}

    @discardableResult
    public mutating func reconcileIdentifiers(in snapshot: UsageSnapshot, now: Date) -> Bool {
        guard !sent.isEmpty, Self.hasCompleteDetails(snapshot)
        else { return false }

        let account = Self.identifierHash(snapshot.accountID)
        let reminders = snapshot.resetCreditExpirations.filter { $0.expiresAt > now }.map {
            Reminder(account: account, expiry: $0)
        }
        let byExpiry = Dictionary(grouping: reminders, by: \.expiration)
        let previousIdentified = availableIdentified ?? [:]
        var currentIdentified = previousIdentified.filter { $0.key.account != account && $0.key.expiration > now }
        let previousTransferable = transferableAnonymousDeliveries ?? [:]
        var currentTransferable = previousTransferable.filter { $0.key.account != account && $0.key.expiration > now }

        var changed = false
        for (expiration, credits) in byExpiry {
            let scope = Reminder(account: account, expiration: expiration)
            let anonymousCount = credits.filter { $0.credit == nil }.count
            let identified = Set(credits.filter { $0.credit != nil })
            let presentIdentifiers = Set(identified.compactMap(\.credit))
            let missingIdentifiers = previousIdentified[scope, default: []].subtracting(presentIdentifiers)
            var anonymousDeliveries = sent[scope, default: 0]
            var transferable = min(previousTransferable[scope, default: 0], anonymousDeliveries)
            if !missingIdentifiers.isEmpty {
                // The formerly named credits can now occupy anonymous rows too.
                transferable = 0
            }

            let newlyIdentified = identified.filter { sent[$0] == nil }
            // Available evidence must cover every candidate to avoid guessing which ID was alerted.
            if !newlyIdentified.isEmpty, transferable - anonymousCount >= newlyIdentified.count {
                for reminder in newlyIdentified {
                    sent[reminder] = 1
                }
                anonymousDeliveries -= newlyIdentified.count
                transferable -= newlyIdentified.count
                changed = true
            }

            // A shrinking count cannot tell us which anonymous rows disappeared.
            // Keep ambiguous deliveries first so they cannot enable a later transfer.
            let anonymousOnly = anonymousDeliveries - transferable
            transferable = min(transferable, max(0, anonymousCount - anonymousOnly))
            if transferable > 0 {
                currentTransferable[scope] = transferable
            }
            anonymousDeliveries = min(anonymousDeliveries, anonymousCount)
            if anonymousDeliveries != sent[scope, default: 0] {
                sent[scope] = anonymousDeliveries > 0 ? anonymousDeliveries : nil
                changed = true
            }

            let notifiedIdentifiers = identified.filter { sent[$0] != nil }.compactMap(\.credit)
            // A missing ID can cover an anonymous row without becoming an anonymous
            // delivery that could later be transferred to an unrelated known ID.
            let aliases = missingIdentifiers.sorted { $0.lexicographicallyPrecedes($1) }
                .prefix(anonymousCount - anonymousDeliveries)
            let stillAvailable = Set(notifiedIdentifiers).union(aliases)
            if !stillAvailable.isEmpty {
                currentIdentified[scope] = stillAvailable
            }
        }

        // A complete reading confirms that an omitted expiry has no available credits.
        for reminder in sent.keys where reminder.credit == nil && reminder.account == account && byExpiry[reminder.expiration] == nil {
            sent[reminder] = nil
            changed = true
        }
        if currentIdentified != previousIdentified {
            availableIdentified = currentIdentified.isEmpty ? nil : currentIdentified
            changed = true
        }
        if currentTransferable != previousTransferable {
            transferableAnonymousDeliveries = currentTransferable.isEmpty ? nil : currentTransferable
            changed = true
        }
        return changed
    }

    public func dueExpirations(
        for snapshot: UsageSnapshot,
        now: Date,
        calendar: Calendar = .current
    ) -> [ResetCreditExpiry] {
        let hour = calendar.component(.hour, from: now)
        guard snapshot.resetCreditsAvailable > 0,
              hour >= Self.quietEnd, hour < Self.quietStart else { return [] }

        let account = Self.identifierHash(snapshot.accountID)
        var remaining = sent
        if let availableIdentified, Self.hasCompleteDetails(snapshot) {
            let present = Set(snapshot.resetCreditExpirations.map { Reminder(account: account, expiry: $0) })
            for (scope, identifiers) in availableIdentified where scope.account == account {
                for credit in identifiers where !present.contains(Reminder(account: account, expiration: scope.expiration, credit: credit)) {
                    remaining[scope, default: 0] += 1
                }
            }
        }
        return snapshot.resetCreditExpirations.filter { expiry in
            guard expiry.expiresAt > now,
                  Self.reminderStart(for: expiry.expiresAt, calendar: calendar) <= now else { return false }
            let reminder = Reminder(account: account, expiry: expiry)
            let sentCount = remaining[reminder, default: 0]
            if reminder.credit != nil {
                // A repeated ID in a single response represents the same credit.
                remaining[reminder] = 1
            } else if sentCount > 0 {
                // Without IDs, use the number already reported at this expiry.
                remaining[reminder] = sentCount - 1
            }
            return sentCount == 0
        }
    }

    public mutating func recordDelivery(
        _ expirations: [ResetCreditExpiry],
        accountID: String?,
        now: Date
    ) {
        recordDelivery(expirations, accountID: accountID, snapshot: nil, now: now)
    }

    public mutating func recordDelivery(
        _ expirations: [ResetCreditExpiry],
        in snapshot: UsageSnapshot,
        now: Date
    ) {
        recordDelivery(expirations, accountID: snapshot.accountID, snapshot: snapshot, now: now)
    }

    private mutating func recordDelivery(
        _ expirations: [ResetCreditExpiry],
        accountID: String?,
        snapshot: UsageSnapshot?,
        now: Date
    ) {
        let account = Self.identifierHash(accountID)
        let hasCompleteDetails = snapshot.map(Self.hasCompleteDetails) ?? false
        let present = Set((snapshot?.resetCreditExpirations ?? []).map { Reminder(account: account, expiry: $0) })
        sent = sent.filter { $0.key.expiration > now }
        var identified = (availableIdentified ?? [:]).filter { $0.key.expiration > now }
        var transferable = (transferableAnonymousDeliveries ?? [:]).filter { $0.key.expiration > now }
        for expiry in expirations {
            let reminder = Reminder(account: account, expiry: expiry)
            if let credit = reminder.credit {
                let scope = Reminder(account: account, expiration: expiry.expiresAt)
                if !hasCompleteDetails, sent[reminder] == nil, let count = transferable[scope] {
                    // The partial response cannot show whether this ID was already alerted anonymously.
                    transferable[scope] = count > 1 ? count - 1 : nil
                }
                sent[reminder] = 1
                identified[scope, default: []].insert(credit)
            } else {
                sent[reminder, default: 0] += 1
                if hasCompleteDetails, identified[reminder, default: []].allSatisfy({
                    present.contains(Reminder(account: account, expiration: expiry.expiresAt, credit: $0))
                }) {
                    transferable[reminder, default: 0] += 1
                }
            }
        }
        availableIdentified = identified.isEmpty ? nil : identified
        transferableAnonymousDeliveries = transferable.isEmpty ? nil : transferable
    }

    private static func hasCompleteDetails(_ snapshot: UsageSnapshot) -> Bool {
        snapshot.resetCreditCountIsKnown
            && snapshot.resetCreditExpirations.count == snapshot.resetCreditsAvailable - snapshot.resetCreditsWithoutExpiration
    }

    private static func reminderStart(for expiration: Date, calendar: Calendar) -> Date {
        let nominal = expiration.addingTimeInterval(-12 * 3_600)
        let hour = calendar.component(.hour, from: nominal)
        if (quietEnd..<quietStart).contains(hour) {
            guard let quietBoundary = calendar.date(bySettingHour: quietStart, minute: 0, second: 0, of: nominal)
            else { return nominal }
            return min(nominal, quietBoundary.addingTimeInterval(-preQuietPollingBuffer))
        }
        guard let evening = calendar.date(
                  byAdding: .day, value: hour < quietEnd ? -1 : 0, to: calendar.startOfDay(for: nominal)
              ),
              let adjusted = calendar.date(bySettingHour: eveningReminder, minute: 0, second: 0, of: evening)
        else { return nominal }
        return adjusted
    }

    private static func identifierHash(_ identifier: String?) -> Data? {
        guard let identifier,
              !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Data(SHA256.hash(data: Data(identifier.utf8)))
    }
}

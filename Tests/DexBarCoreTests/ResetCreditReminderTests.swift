import Foundation
import XCTest
@testable import DexBarCore

final class ResetCreditReminderTests: XCTestCase {
    private var sydney: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        return calendar
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func snapshot(
        expirations: [ResetCreditExpiry],
        count: Int? = nil,
        account: String? = "fixture-account"
    ) -> UsageSnapshot {
        let now = date("2026-12-01T00:00:00Z")
        return UsageSnapshot(
            weekly: UsageWindow(
                id: "codex.primary", bucketID: "codex", bucketName: "General", usedPercent: 50,
                durationMinutes: 10_080, resetsAt: now.addingTimeInterval(86_400)
            ),
            supplementary: [], planType: "pro", credits: nil,
            resetCreditsAvailable: count ?? expirations.count, resetCreditExpirations: expirations,
            fetchedAt: now, accountID: account
        )
    }

    func testDaytimeReminderStartsTwelveHoursBeforeExpiry() {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-12-02T23:30:00+11:00"))
        let reading = snapshot(expirations: [expiry])
        let ledger = ResetCreditReminderLedger()

        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-02T11:29:59+11:00"), calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-02T11:30:00+11:00"), calendar: sydney), [expiry])
    }

    func testNighttimeTargetMovesToSixThePriorEvening() {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-12-02T09:23:47+11:00"))
        let reading = snapshot(expirations: [expiry])
        let ledger = ResetCreditReminderLedger()

        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T17:59:59+11:00"), calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T18:00:00+11:00"), calendar: sydney), [expiry])
    }

    func testReminderCanBeDeliveredByTheLastRegularPollBeforeQuietHours() {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-12-02T08:59:00+11:00"))
        let reading = snapshot(expirations: [expiry])
        let ledger = ResetCreditReminderLedger()

        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T20:52:59+11:00"), calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T20:53:00+11:00"), calendar: sydney), [expiry])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T20:58:00+11:00"), calendar: sydney), [expiry])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T21:03:00+11:00"), calendar: sydney), [])
    }

    func testEarlyMorningTargetMovesToPreviousLocalEveningAcrossDaylightSaving() {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-10-04T19:00:00+11:00"))
        let reading = snapshot(expirations: [expiry])
        let ledger = ResetCreditReminderLedger()
        let previousEvening = date("2026-10-03T18:00:00+10:00")

        XCTAssertEqual(ledger.dueExpirations(for: reading, now: previousEvening.addingTimeInterval(-1), calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: previousEvening, calendar: sydney), [expiry])

        var utc = sydney
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: previousEvening, calendar: utc), [])
    }

    func testMissedReminderCatchesUpInDaytimeOnlyWhileCreditRemainsValid() {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-12-02T09:23:47+11:00"))
        let reading = snapshot(expirations: [expiry])
        let ledger = ResetCreditReminderLedger()

        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-01T21:00:00+11:00"), calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-02T07:59:59+11:00"), calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: date("2026-12-02T08:00:00+11:00"), calendar: sydney), [expiry])
        XCTAssertEqual(ledger.dueExpirations(for: reading, now: expiry.expiresAt, calendar: sydney), [])
        let beforeExpiry = expiry.expiresAt.addingTimeInterval(-30)
        XCTAssertEqual(ledger.dueExpirations(for: snapshot(expirations: [], count: 1), now: beforeExpiry, calendar: sydney), [])
        XCTAssertEqual(ledger.dueExpirations(for: snapshot(expirations: [expiry], count: 0), now: beforeExpiry, calendar: sydney), [])
    }

    func testDeliverySurvivesRelaunchWithoutStoringIdentifiers() throws {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-12-02T09:23:47+11:00"), creditID: "fixture-credit")
        let now = date("2026-12-01T18:00:00+11:00")
        let reading = snapshot(expirations: [expiry])
        var ledger = ResetCreditReminderLedger()

        let due = ledger.dueExpirations(for: reading, now: now, calendar: sydney)
        XCTAssertEqual(due, [expiry])
        ledger.recordDelivery(due, accountID: reading.accountID, now: now)

        let saved = try JSONEncoder().encode(ledger)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("fixture-account"))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("fixture-credit"))
        let relaunched = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: saved)
        XCTAssertEqual(relaunched.dueExpirations(for: reading, now: now, calendar: sydney), [])
    }

    func testAnotherIdentifiedCreditAtSameExpiryStillPromptsAfterPartialResponse() {
        let expiration = date("2026-12-02T09:23:47+11:00")
        let first = ResetCreditExpiry(expiresAt: expiration, creditID: "first-credit")
        let second = ResetCreditExpiry(expiresAt: expiration, creditID: "second-credit")
        let now = date("2026-12-01T18:00:00+11:00")
        let reading = snapshot(expirations: [first], count: 2, account: nil)
        var ledger = ResetCreditReminderLedger()

        let initial = ledger.dueExpirations(for: reading, now: now, calendar: sydney)
        XCTAssertEqual(initial, [first])
        ledger.recordDelivery(initial, accountID: reading.accountID, now: now)

        let complete = snapshot(expirations: [first, second], account: "now-identified")
        XCTAssertEqual(ledger.dueExpirations(for: complete, now: now, calendar: sydney), [second])
    }

    func testAnotherAnonymousCreditAtSameExpiryStillPrompts() {
        let expiry = ResetCreditExpiry(expiresAt: date("2026-12-02T09:23:47+11:00"))
        let now = date("2026-12-01T18:00:00+11:00")
        let reading = snapshot(expirations: [expiry])
        let complete = snapshot(expirations: [expiry, expiry])
        var ledger = ResetCreditReminderLedger()

        XCTAssertEqual(ledger.dueExpirations(for: complete, now: now, calendar: sydney), [expiry, expiry])
        ledger.recordDelivery([expiry], accountID: reading.accountID, now: now)
        XCTAssertEqual(ledger.dueExpirations(for: complete, now: now, calendar: sydney), [expiry])
        ledger.recordDelivery([expiry], accountID: reading.accountID, now: now)
        XCTAssertEqual(ledger.dueExpirations(for: complete, now: now, calendar: sydney), [])
        let switched = snapshot(expirations: [expiry], account: "other-account")
        XCTAssertEqual(ledger.dueExpirations(for: switched, now: now, calendar: sydney), [expiry])
    }

    func testAnonymousDeliveryFollowsItsRestoredIDAcrossRelaunch() throws {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let identified = ResetCreditExpiry(expiresAt: expiry, creditID: "restored-credit")
        let another = ResetCreditExpiry(expiresAt: expiry, creditID: "different-credit")
        let first = snapshot(expirations: [anonymous])
        let restored = snapshot(expirations: [identified])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([anonymous], in: first, now: now)

        XCTAssertTrue(ledger.reconcileIdentifiers(in: restored, now: now))
        XCTAssertFalse(ledger.reconcileIdentifiers(in: restored, now: now))
        XCTAssertEqual(ledger.dueExpirations(for: restored, now: now, calendar: sydney), [])

        let relaunched = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: JSONEncoder().encode(ledger))
        let twoCredits = snapshot(expirations: [identified, another])
        XCTAssertEqual(relaunched.dueExpirations(for: twoCredits, now: now, calendar: sydney), [another])
    }

    func testNewIDKeepsItsReminderWhenTheAnonymousRowRemainsOrAccountChanges() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let another = ResetCreditExpiry(expiresAt: expiry, creditID: "different-credit")
        let original = snapshot(expirations: [anonymous])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([anonymous], in: original, now: now)

        let both = snapshot(expirations: [another, anonymous])
        XCTAssertFalse(ledger.reconcileIdentifiers(in: both, now: now))
        XCTAssertEqual(ledger.dueExpirations(for: both, now: now, calendar: sydney), [another])

        let switched = snapshot(expirations: [another], account: "other-account")
        XCTAssertFalse(ledger.reconcileIdentifiers(in: switched, now: now))
        XCTAssertEqual(ledger.dueExpirations(for: switched, now: now, calendar: sydney), [another])
    }

    func testPartialNamedDeliveryCannotClaimAnAnonymousReminderForAnotherCredit() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let identified = ResetCreditExpiry(expiresAt: expiry, creditID: "restored-credit")
        let another = ResetCreditExpiry(expiresAt: expiry, creditID: "different-credit")
        let original = snapshot(expirations: [anonymous])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([anonymous], in: original, now: now)

        let partial = snapshot(expirations: [another], count: 2)
        XCTAssertFalse(ledger.reconcileIdentifiers(in: partial, now: now))
        let due = ledger.dueExpirations(for: partial, now: now, calendar: sydney)
        XCTAssertEqual(due, [another])
        ledger.recordDelivery(due, in: partial, now: now)

        let complete = snapshot(expirations: [another, identified])
        XCTAssertTrue(ledger.reconcileIdentifiers(in: complete, now: now))
        XCTAssertEqual(ledger.dueExpirations(for: complete, now: now, calendar: sydney), [identified])
    }

    func testAnonymousDeliveryFromPartialReadingCannotSilenceANewKnownCredit() throws {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "original-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let newCredit = ResetCreditExpiry(expiresAt: expiry, creditID: "new-credit")
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([named], in: snapshot(expirations: [named]), now: now)

        let partial = snapshot(expirations: [anonymous], count: 2)
        XCTAssertFalse(ledger.reconcileIdentifiers(in: partial, now: now))
        let due = ledger.dueExpirations(for: partial, now: now, calendar: sydney)
        XCTAssertEqual(due, [anonymous])
        ledger.recordDelivery(due, in: partial, now: now)

        var relaunched = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertTrue(relaunched.dueExpirations(for: partial, now: now, calendar: sydney).isEmpty)

        let complete = snapshot(expirations: [named, newCredit])
        relaunched.reconcileIdentifiers(in: complete, now: now)
        XCTAssertEqual(relaunched.dueExpirations(for: complete, now: now, calendar: sydney), [newCredit])
    }

    func testAnonymousDeliveryAlongsideAMissingIDCannotSilenceANewKnownCredit() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "original-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let newCredit = ResetCreditExpiry(expiresAt: expiry, creditID: "new-credit")
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([named], in: snapshot(expirations: [named]), now: now)

        let twoAnonymous = snapshot(expirations: [anonymous, anonymous])
        ledger.reconcileIdentifiers(in: twoAnonymous, now: now)
        let due = ledger.dueExpirations(for: twoAnonymous, now: now, calendar: sydney)
        XCTAssertEqual(due, [anonymous])
        ledger.recordDelivery(due, in: twoAnonymous, now: now)

        let oneRemaining = snapshot(expirations: [anonymous])
        ledger.reconcileIdentifiers(in: oneRemaining, now: now)
        XCTAssertTrue(ledger.dueExpirations(for: oneRemaining, now: now, calendar: sydney).isEmpty)

        let restoredWithNewCredit = snapshot(expirations: [named, newCredit])
        ledger.reconcileIdentifiers(in: restoredWithNewCredit, now: now)
        XCTAssertEqual(ledger.dueExpirations(for: restoredWithNewCredit, now: now, calendar: sydney), [newCredit])
    }

    func testAnonymousDeliveryNoLongerTransfersAfterAnotherIDDisappearsAndCountShrinks() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "original-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let newCredit = ResetCreditExpiry(expiresAt: expiry, creditID: "new-credit")
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([named, anonymous], in: snapshot(expirations: [named, anonymous]), now: now)

        let twoAnonymous = snapshot(expirations: [anonymous, anonymous])
        ledger.reconcileIdentifiers(in: twoAnonymous, now: now)
        XCTAssertTrue(ledger.dueExpirations(for: twoAnonymous, now: now, calendar: sydney).isEmpty)

        let oneRemaining = snapshot(expirations: [anonymous])
        ledger.reconcileIdentifiers(in: oneRemaining, now: now)
        XCTAssertTrue(ledger.dueExpirations(for: oneRemaining, now: now, calendar: sydney).isEmpty)

        let restoredWithNewCredit = snapshot(expirations: [named, newCredit])
        ledger.reconcileIdentifiers(in: restoredWithNewCredit, now: now)
        XCTAssertEqual(ledger.dueExpirations(for: restoredWithNewCredit, now: now, calendar: sydney), [newCredit])
    }

    func testAnonymousDeliveryIsNotAssignedArbitrarilyAmongNewIDs() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let first = ResetCreditExpiry(expiresAt: expiry, creditID: "first-credit")
        let second = ResetCreditExpiry(expiresAt: expiry, creditID: "second-credit")
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([anonymous], in: snapshot(expirations: [anonymous]), now: now)

        let both = snapshot(expirations: [first, second])
        ledger.reconcileIdentifiers(in: both, now: now)
        XCTAssertEqual(ledger.dueExpirations(for: both, now: now, calendar: sydney), [first, second])
    }

    func testAnonymousDeliveryCanTransferWhenOtherKnownIDsArePresent() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "original-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let restored = ResetCreditExpiry(expiresAt: expiry, creditID: "restored-credit")
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([named], in: snapshot(expirations: [named]), now: now)

        let both = snapshot(expirations: [named, anonymous])
        ledger.reconcileIdentifiers(in: both, now: now)
        let due = ledger.dueExpirations(for: both, now: now, calendar: sydney)
        XCTAssertEqual(due, [anonymous])
        ledger.recordDelivery(due, in: both, now: now)

        let restoredReading = snapshot(expirations: [named, restored])
        XCTAssertTrue(ledger.reconcileIdentifiers(in: restoredReading, now: now))
        XCTAssertTrue(ledger.dueExpirations(for: restoredReading, now: now, calendar: sydney).isEmpty)
    }

    func testReplacementWithSameExpiryGetsReminderAfterConfirmedAvailabilityGap() throws {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let replacement = ResetCreditExpiry(expiresAt: expiry, creditID: "replacement-credit")
        let unrelated = ResetCreditExpiry(expiresAt: expiry.addingTimeInterval(86_400), creditID: "later-credit")
        let original = snapshot(expirations: [anonymous])

        for gap in [snapshot(expirations: []), snapshot(expirations: [unrelated])] {
            var ledger = ResetCreditReminderLedger()
            ledger.recordDelivery([anonymous], in: original, now: now)
            ledger.recordDelivery([anonymous], accountID: "other-account", now: now)

            XCTAssertTrue(ledger.reconcileIdentifiers(in: gap, now: now))
            var relaunched = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: JSONEncoder().encode(ledger))
            let replacementReading = snapshot(expirations: [replacement, unrelated])
            XCTAssertFalse(relaunched.reconcileIdentifiers(in: replacementReading, now: now))
            XCTAssertEqual(relaunched.dueExpirations(for: replacementReading, now: now, calendar: sydney), [replacement])
            XCTAssertEqual(relaunched.dueExpirations(
                for: snapshot(expirations: [anonymous], account: "other-account"), now: now, calendar: sydney
            ), [])
        }
    }

    func testShrinkingAnonymousCreditCountCannotSuppressANewKnownCredit() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let newCredit = ResetCreditExpiry(expiresAt: expiry, creditID: "new-credit")
        let oneRemaining = snapshot(expirations: [anonymous])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery(
            [anonymous, anonymous], in: snapshot(expirations: [anonymous, anonymous]), now: now
        )

        XCTAssertTrue(ledger.reconcileIdentifiers(in: oneRemaining, now: now))
        XCTAssertEqual(ledger.dueExpirations(for: oneRemaining, now: now, calendar: sydney), [])

        let withNewCredit = snapshot(expirations: [anonymous, newCredit])
        XCTAssertFalse(ledger.reconcileIdentifiers(in: withNewCredit, now: now))
        XCTAssertEqual(ledger.dueExpirations(for: withNewCredit, now: now, calendar: sydney), [newCredit])
    }

    func testNamedReminderSurvivesAMissingIDAndRelaunch() throws {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "original-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let newCredit = ResetCreditExpiry(expiresAt: expiry, creditID: "new-credit")
        let originallyNamed = snapshot(expirations: [named])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([named], accountID: originallyNamed.accountID, now: now)

        let missingID = snapshot(expirations: [anonymous])
        ledger.reconcileIdentifiers(in: missingID, now: now)
        XCTAssertEqual(ledger.dueExpirations(for: missingID, now: now, calendar: sydney), [])

        var relaunched = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: JSONEncoder().encode(ledger))
        let missingWithNewCredit = snapshot(expirations: [anonymous, newCredit])
        relaunched.reconcileIdentifiers(in: missingWithNewCredit, now: now)
        XCTAssertEqual(relaunched.dueExpirations(for: missingWithNewCredit, now: now, calendar: sydney), [newCredit])

        let restoredID = snapshot(expirations: [named, newCredit])
        relaunched.reconcileIdentifiers(in: restoredID, now: now)
        XCTAssertEqual(relaunched.dueExpirations(for: restoredID, now: now, calendar: sydney), [newCredit])
    }

    func testMissingIDDoesNotBorrowNamedDeliveryAcrossAccountScopes() {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "original-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)

        let accountChanges: [(String?, String?)] = [
            ("first-account", "second-account"), ("first-account", nil), (nil, "second-account"),
        ]
        for (firstAccount, secondAccount) in accountChanges {
            var ledger = ResetCreditReminderLedger()
            ledger.recordDelivery([named], accountID: firstAccount, now: now)

            let otherAccount = snapshot(expirations: [anonymous], account: secondAccount)
            XCTAssertFalse(ledger.reconcileIdentifiers(in: otherAccount, now: now))
            XCTAssertEqual(ledger.dueExpirations(for: otherAccount, now: now, calendar: sydney), [anonymous])
        }
    }

    func testExistingLedgerRecognizesNamedDeliveryAndLearnsItsAccountScope() throws {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "existing-credit")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let original = snapshot(expirations: [named])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([named], accountID: original.accountID, now: now)
        let encoded = try JSONEncoder().encode(ledger)
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let oldFormat = try JSONSerialization.data(withJSONObject: ["sent": try XCTUnwrap(fields["sent"])])

        var restored = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: oldFormat)
        XCTAssertEqual(restored.dueExpirations(for: original, now: now, calendar: sydney), [])
        XCTAssertTrue(restored.reconcileIdentifiers(in: original, now: now))
        let missingID = snapshot(expirations: [anonymous])
        restored.reconcileIdentifiers(in: missingID, now: now)
        XCTAssertEqual(restored.dueExpirations(for: missingID, now: now, calendar: sydney), [])
    }

    func testLegacyAnonymousDeliveryDoesNotProveANamedCreditWasAlerted() throws {
        let expiry = date("2026-12-02T09:23:47+11:00")
        let now = date("2026-12-01T18:00:00+11:00")
        let anonymous = ResetCreditExpiry(expiresAt: expiry)
        let named = ResetCreditExpiry(expiresAt: expiry, creditID: "named-credit")
        let original = snapshot(expirations: [anonymous])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([anonymous], accountID: original.accountID, now: now)

        var restored = try JSONDecoder().decode(ResetCreditReminderLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertTrue(restored.dueExpirations(for: original, now: now, calendar: sydney).isEmpty)

        let namedReading = snapshot(expirations: [named])
        restored.reconcileIdentifiers(in: namedReading, now: now)
        XCTAssertEqual(restored.dueExpirations(for: namedReading, now: now, calendar: sydney), [named])
    }
}

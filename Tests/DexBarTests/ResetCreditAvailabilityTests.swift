import AppKit
import XCTest
import DexBarCore
@testable import DexBar

final class ResetCreditAvailabilityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_163_827)

    func testExpiryRemovesOnlyElapsedCreditsFromTheLastReading() {
        let nextExpiry = now.addingTimeInterval(60)
        let snapshot = snapshot(
            count: 5,
            expirations: [nextExpiry, now, now.addingTimeInterval(-1), nextExpiry],
            withoutExpiry: 1
        )

        let resets = ResetCreditAvailability(snapshot: snapshot, now: now)

        XCTAssertEqual(resets.count, 3)
        XCTAssertEqual(resets.expirations, [nextExpiry, nextExpiry])
        XCTAssertEqual(resets.countWithoutExpiry, 1)
        XCTAssertEqual(resets.countWithUnknownExpiry, 0)

        let afterNextExpiry = ResetCreditAvailability(snapshot: snapshot, now: nextExpiry)
        XCTAssertEqual(afterNextExpiry.count, 1)
        XCTAssertTrue(afterNextExpiry.expirations.isEmpty)
    }

    func testCountOnlyCreditsKeepTheirUnknownExpiryAfterAKnownCreditExpires() {
        let snapshot = snapshot(count: 3, expirations: [now], withoutExpiry: 1)

        let resets = ResetCreditAvailability(snapshot: snapshot, now: now)

        XCTAssertEqual(resets.count, 2)
        XCTAssertTrue(resets.expirations.isEmpty)
        XCTAssertEqual(resets.countWithUnknownExpiry, 1)
        XCTAssertEqual(resets.countWithoutExpiry, 1)
    }

    func testNextExpiryShowsTheSameCountdownAsTheWeeklyWindow() {
        let expiry = now.addingTimeInterval(3 * 86_400 + 12 * 3_600)
        let creditReading = snapshot(count: 1, expirations: [expiry], withoutExpiry: 0)

        for (time, remaining) in [(now, "3d 12h"), (now.addingTimeInterval(3_600), "3d 11h")] {
            let resets = ResetCreditAvailability(snapshot: creditReading, now: time)
            let date = resetDescription(expiry, relativeTo: time)
            XCTAssertEqual(resets.expirySummary(relativeTo: time), "Next expiry \(date) · in \(remaining)")
        }
    }

    func testExpirySummaryDistinguishesKnownUnknownAndNonexpiringCredits() {
        let expiry = now.addingTimeInterval(900)
        let mixed = ResetCreditAvailability(
            snapshot: snapshot(count: 2, expirations: [expiry], withoutExpiry: 0), now: now
        )
        let unknown = ResetCreditAvailability(
            snapshot: snapshot(count: 1, expirations: [], withoutExpiry: 0), now: now
        )
        let nonexpiring = ResetCreditAvailability(
            snapshot: snapshot(count: 1, expirations: [], withoutExpiry: 1), now: now
        )

        XCTAssertEqual(
            mixed.expirySummary(relativeTo: now),
            "Next known expiry \(resetDescription(expiry, relativeTo: now)) · in 15m"
        )
        XCTAssertEqual(unknown.expirySummary(relativeTo: now), "Expiry unavailable")
        XCTAssertEqual(nonexpiring.expirySummary(relativeTo: now), "No expiry")
    }

    func testExactExpiryPadsMinutesAndSecondsInTheLocalTimeZone() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let style = ResetCreditDetails.expiryTimeStyle(in: sydney).locale(Locale(identifier: "en_AU"))
        let expiry = Date(timeIntervalSince1970: 1_796_162_701)

        XCTAssertTrue(expiry.formatted(style).contains("9:05:01"))
        XCTAssertEqual(style.timeZone, sydney)
    }

    @MainActor
    func testPopoverCloseCollapsesTheDisclosureInTheCachedView() {
        let disclosure = ResetCreditDisclosure(isExpanded: true)
        let delegate = AppDelegate(model: .preview(snapshot: nil), resetCreditDisclosure: disclosure)

        delegate.popoverDidClose(Notification(name: NSPopover.didCloseNotification))

        XCTAssertFalse(disclosure.isExpanded)
    }

    func testReminderIncludesTheTimeZoneForItsDisplayedExpiry() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let perth = try XCTUnwrap(TimeZone(identifier: "Australia/Perth"))
        let locale = Locale(identifier: "en_AU")

        let sydneyExpiry = Notifier.resetCreditExpiryDescription(now, timeZone: sydney, locale: locale)
        let perthExpiry = Notifier.resetCreditExpiryDescription(now, timeZone: perth, locale: locale)

        XCTAssertTrue(sydneyExpiry.contains("9:23"))
        XCTAssertTrue(sydneyExpiry.contains("AEDT"))
        XCTAssertTrue(perthExpiry.contains("6:23"))
        XCTAssertTrue(perthExpiry.contains("AWST"))
    }

    func testReminderShowsTheExactDeadlineWithinTheFinalMinute() throws {
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let expiry = now.addingTimeInterval(-40)

        let deadline = Notifier.resetCreditExpiryDescription(
            expiry,
            timeZone: sydney,
            locale: Locale(identifier: "en_AU")
        )

        XCTAssertTrue(deadline.contains("9:23:07"), deadline)
    }

    private func snapshot(count: Int, expirations: [Date], withoutExpiry: Int) -> UsageSnapshot {
        UsageSnapshot(
            weekly: UsageWindow(
                id: "weekly", bucketID: "codex", bucketName: "General", usedPercent: 40,
                durationMinutes: 10_080, resetsAt: now.addingTimeInterval(86_400)
            ),
            supplementary: [],
            planType: "pro",
            credits: nil,
            resetCreditsAvailable: count,
            resetCreditExpirations: expirations.map { ResetCreditExpiry(expiresAt: $0) },
            resetCreditsWithoutExpiration: withoutExpiry,
            fetchedAt: now.addingTimeInterval(-60)
        )
    }
}

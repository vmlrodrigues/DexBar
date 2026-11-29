import XCTest
@testable import DexBarCore

final class ResetCreditTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOnlyAvailableCreditsContributeExactExpiriesInChronologicalOrder() throws {
        let snapshot = try snapshot(resetCredits: [
            "availableCount": 5,
            "credits": [
                ["id": "credit-later", "status": "available", "expiresAt": 1_800_001_231],
                ["status": "redeemed", "expiresAt": 1_800_000_100],
                ["id": "credit-a", "status": "available", "expiresAt": 1_800_000_401],
                ["status": "redeeming", "expiresAt": 1_800_000_200],
                ["status": "unknown", "expiresAt": 1_800_000_300],
                ["id": "credit-b", "status": "available", "expiresAt": 1_800_000_401],
                ["status": "available", "expiresAt": NSNull()],
            ],
        ])

        XCTAssertEqual(snapshot.resetCreditsAvailable, 5)
        XCTAssertEqual(snapshot.resetCreditExpirations, [
            ResetCreditExpiry(expiresAt: Date(timeIntervalSince1970: 1_800_000_401), creditID: "credit-a"),
            ResetCreditExpiry(expiresAt: Date(timeIntervalSince1970: 1_800_000_401), creditID: "credit-b"),
            ResetCreditExpiry(expiresAt: Date(timeIntervalSince1970: 1_800_001_231), creditID: "credit-later"),
        ])
        XCTAssertEqual(snapshot.resetCreditsWithoutExpiration, 1)
    }

    func testCountOnlyAndOlderResponsesStillDecode() throws {
        for summary: Any? in [nil, NSNull(), false, ["availableCount": "invalid"], ["availableCount": -1]] {
            let snapshot = try snapshot(resetCredits: summary)
            XCTAssertEqual(snapshot.weekly.roundedPercent, 44)
            XCTAssertEqual(snapshot.resetCreditsAvailable, 0)
            XCTAssertFalse(snapshot.resetCreditCountIsKnown)
            XCTAssertTrue(snapshot.resetCreditExpirations.isEmpty)
            XCTAssertEqual(snapshot.resetCreditsWithoutExpiration, 0)
        }

        for details: Any? in [nil, NSNull(), [Any](), "invalid"] {
            var summary: [String: Any] = ["availableCount": 3]
            summary["credits"] = details
            let snapshot = try snapshot(resetCredits: summary)
            XCTAssertEqual(snapshot.resetCreditsAvailable, 3)
            XCTAssertTrue(snapshot.resetCreditCountIsKnown)
            XCTAssertTrue(snapshot.resetCreditExpirations.isEmpty)
            XCTAssertEqual(snapshot.resetCreditsWithoutExpiration, 0)
        }
    }

    func testUnavailableCreditSummaryDoesNotConfirmAZeroCreditGap() throws {
        let expiry = ResetCreditExpiry(expiresAt: now.addingTimeInterval(60 * 60))
        let reported = try snapshot(resetCredits: [
            "availableCount": 1,
            "credits": [["status": "available", "expiresAt": Int64(expiry.expiresAt.timeIntervalSince1970)]],
        ])
        var ledger = ResetCreditReminderLedger()
        ledger.recordDelivery([expiry], accountID: reported.accountID, now: now)

        XCTAssertFalse(ledger.reconcileIdentifiers(in: try snapshot(resetCredits: nil), now: now))
        XCTAssertFalse(ledger.reconcileIdentifiers(in: try snapshot(resetCredits: ["availableCount": "unknown"]), now: now))
        let contradictoryZero = try snapshot(resetCredits: [
            "availableCount": 0,
            "credits": [["status": "available", "expiresAt": Int64(expiry.expiresAt.timeIntervalSince1970)]],
        ])
        XCTAssertEqual(contradictoryZero.resetCreditsAvailable, 0)
        XCTAssertFalse(contradictoryZero.resetCreditCountIsKnown)
        XCTAssertFalse(ledger.reconcileIdentifiers(in: contradictoryZero, now: now))

        let empty = try snapshot(resetCredits: ["availableCount": 0, "credits": []])
        XCTAssertTrue(empty.resetCreditCountIsKnown)
        XCTAssertTrue(ledger.reconcileIdentifiers(in: empty, now: now))
    }

    func testMalformedDetailsDoNotHideValidDetailsOrBecomeNonExpiringCredits() throws {
        let details: [Any] = [
            NSNull(),
            ["expiresAt": 1_800_000_010],
            ["status": "available"],
            ["status": "available", "expiresAt": "invalid"],
            ["id": "  ", "status": "available", "expiresAt": 1_800_000_019],
        ]
        let snapshot = try snapshot(resetCredits: ["availableCount": 3, "credits": details])

        XCTAssertEqual(snapshot.weekly.roundedPercent, 44)
        XCTAssertEqual(snapshot.resetCreditsAvailable, 3)
        XCTAssertEqual(snapshot.resetCreditExpirations, [
            ResetCreditExpiry(expiresAt: Date(timeIntervalSince1970: 1_800_000_019)),
        ])
        XCTAssertEqual(snapshot.resetCreditsWithoutExpiration, 0)
    }

    func testContradictoryCreditDetailsDoNotProduceAnExpiry() throws {
        let details: [[String: Any]] = [
            ["status": "available", "expiresAt": 1_800_000_010],
            ["status": "available", "expiresAt": NSNull()],
        ]
        for count in [0, 1] {
            let snapshot = try snapshot(resetCredits: ["availableCount": count, "credits": details])
            XCTAssertEqual(snapshot.resetCreditsAvailable, count)
            XCTAssertTrue(snapshot.resetCreditExpirations.isEmpty)
            XCTAssertEqual(snapshot.resetCreditsWithoutExpiration, 0)
        }
    }

    func testDuplicateCreditIDIsCountedOnceAndAConflictingExpiryIsDiscarded() throws {
        let credit: [String: Any] = ["id": "one-credit", "status": "available", "expiresAt": 1_800_000_010]
        let consistent = try snapshot(resetCredits: ["availableCount": 1, "credits": [credit, credit]])
        XCTAssertEqual(consistent.resetCreditExpirations, [
            ResetCreditExpiry(expiresAt: Date(timeIntervalSince1970: 1_800_000_010), creditID: "one-credit"),
        ])

        var conflicting = credit
        conflicting["expiresAt"] = 1_800_000_020
        let inconsistent = try snapshot(resetCredits: ["availableCount": 1, "credits": [credit, conflicting]])
        XCTAssertEqual(inconsistent.resetCreditsAvailable, 1)
        XCTAssertTrue(inconsistent.resetCreditExpirations.isEmpty)
    }

    func testConflictingDuplicateExpiryPreservesIndependentCreditDetails() throws {
        let first: [String: Any] = ["id": "first", "status": "available", "expiresAt": 1_800_000_010]
        let second: [String: Any] = ["id": "second", "status": "available", "expiresAt": 1_800_000_030]

        for conflictingExpiry in [1_800_000_020, NSNull()] as [Any] {
            var conflict = first
            conflict["expiresAt"] = conflictingExpiry
            let snapshot = try snapshot(resetCredits: [
                "availableCount": 2,
                "credits": [first, second, first, conflict, first],
            ])

            XCTAssertEqual(snapshot.resetCreditsAvailable, 2)
            XCTAssertEqual(snapshot.resetCreditExpirations, [
                ResetCreditExpiry(expiresAt: Date(timeIntervalSince1970: 1_800_000_030), creditID: "second"),
            ])
            XCTAssertEqual(snapshot.resetCreditsWithoutExpiration, 0)
        }
    }

    private func snapshot(resetCredits: Any?) throws -> UsageSnapshot {
        var response: [String: Any] = [
            "rateLimits": [
                "limitId": "codex",
                "primary": [
                    "usedPercent": 44,
                    "windowDurationMins": 10_080,
                    "resetsAt": 1_800_300_000,
                ],
            ],
        ]
        response["rateLimitResetCredits"] = resetCredits
        let payload = try JSONDecoder().decode(
            AppServerRateLimitsPayload.self,
            from: JSONSerialization.data(withJSONObject: response)
        )
        return try UsageMapper.snapshot(from: payload, now: now)
    }
}

import XCTest
@testable import DexBarCore

final class GeneralLimitTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_788_220_800) // Midnight UTC
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private func poll(_ seconds: TimeInterval, _ allowed: Bool? = nil, weekly: Double = 100,
                      short: Double? = nil, reset: TimeInterval = 604_800, shortReset: TimeInterval = 86_400,
                      account: String? = "account-a", plan: String = "pro", balance: String? = nil,
                      reason: String? = nil) -> UsageSnapshot {
        func window(_ percent: Double, _ minutes: Int, _ end: TimeInterval) -> UsageWindow {
            UsageWindow(id: "codex.\(minutes)", bucketID: "codex", bucketName: "General",
                        usedPercent: percent, durationMinutes: minutes, resetsAt: start.addingTimeInterval(end),
                        rateLimitReachedType: reason, ordinaryUsageAllowed: allowed)
        }
        return UsageSnapshot(
            weekly: window(weekly, 10_080, reset),
            supplementary: short.map { [window($0, 300, shortReset)] } ?? [],
            planType: plan, credits: balance.map { UsageCredits(hasCredits: true, unlimited: false, balance: $0) },
            resetCreditsAvailable: 0, fetchedAt: start.addingTimeInterval(seconds), accountID: account
        )
    }

    func testWorkerRetainsConfirmationAcrossRelaunchButUsesOnlyCurrentBalance() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("forecast-scope.json"))
        }
        for (index, reading) in [
            poll(86_200, false, balance: "62123.45"),
            poll(86_300, reset: 604_820, balance: "61789.01"),
            poll(86_500)
        ].enumerated() {
            let worker = UsageHistoryWorker(store: UsageHistoryStore(url: url))
            let result = await worker.update(reading, projectionSamples: [], calendar: calendar)
            XCTAssertNil(result.persistenceError)
            XCTAssertEqual(result.snapshot.credits, reading.credits)
            XCTAssertEqual(result.snapshot.weekly.ordinaryUsageAllowed, reading.weekly.ordinaryUsageAllowed)
            XCTAssertEqual(result.snapshot.weekly.roundedPercent, 100)
            XCTAssertEqual(result.snapshot.generalLimitResetWindow?.id, reading.weekly.id)
            XCTAssertEqual(result.windows.first?.lastObservedDay?.endingPercent, 100)
            if index == 2 { XCTAssertEqual(result.windows.first?.lastObservedDay?.usedPercent, 0) }
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("account-a"))
        XCTAssertFalse(text.contains("62123.45"))
        XCTAssertFalse(text.contains("61789.01"))
    }

    func testMissingSignalsCannotCarryAcrossIdentityResetRecoveryOrClear() {
        for next in [poll(200, true), poll(200, weekly: 99), poll(200, account: nil),
                     poll(200, account: "account-b"), poll(200, plan: "plus"), poll(200, reset: 604_860)] {
            let store = UsageHistoryStore.inMemory()
            store.record(poll(100, false))
            XCTAssertNil(store.recordAndResolve(next).generalLimitResetWindow)
            XCTAssertNil(store.recordAndResolve(poll(300)).generalLimitResetWindow)
        }
        let store = UsageHistoryStore.inMemory()
        store.record(poll(100, false))
        XCTAssertNil(store.recordAndResolve(poll(90)).generalLimitResetWindow)
        XCTAssertNil(store.recordAndResolve(poll(100)).generalLimitResetWindow)
        XCTAssertEqual(store.recordAndResolve(poll(110)).weekly.roundedPercent, 100)
        store.clear()
        XCTAssertEqual(store.recordAndResolve(poll(120)).weekly.roundedPercent, 99)
        store.record(poll(130, false, account: nil))
        XCTAssertNil(store.recordAndResolve(poll(140, account: nil)).generalLimitResetWindow)
    }

    func testOriginalResetBoundsJitterAndExpiredCandidatesAreExcluded() {
        let store = UsageHistoryStore.inMemory()
        store.record(poll(100, reason: "rate_limit_reached"))
        XCTAssertEqual(store.recordAndResolve(poll(200, reset: 604_840)).weekly.roundedPercent, 100)
        XCTAssertEqual(store.recordAndResolve(poll(300, reset: 604_880)).weekly.roundedPercent, 99)
        store.record(poll(400, false))
        XCTAssertEqual(store.recordAndResolve(poll(604_800, reset: 604_820)).weekly.roundedPercent, 99)
        let expiredShort = poll(86_401, false, short: 100)
        XCTAssertEqual(expiredShort.generalLimitResetWindow?.id, expiredShort.weekly.id)
        XCTAssertEqual(expiredShort.weekly.roundedPercent, 100)
        XCTAssertFalse(expiredShort.isGeneralLimitAmbiguous)
    }

    func testPreviouslyIdentifiedWindowKeepsItsOwnResetWhenOtherWindowFills() {
        for shortBlocked in [true, false] {
            let store = UsageHistoryStore.inMemory()
            let first = poll(82_000, false, weekly: shortBlocked ? 99 : 100, short: shortBlocked ? 100 : 99)
            store.record(first)
            for reading in [poll(82_100, false, short: 100), poll(82_200, short: 100)] {
                let next = store.recordAndResolve(reading)
                XCTAssertFalse(next.isGeneralLimitAmbiguous)
                XCTAssertEqual(next.generalLimitResetWindow?.id, first.generalLimitResetWindow?.id)
                XCTAssertEqual(next.weekly.roundedPercent, shortBlocked ? 99 : 100)
                XCTAssertEqual(next.supplementary.first?.roundedPercent, shortBlocked ? 100 : 99)
            }
        }
    }

    func testAmbiguousBlockWaitsForWeeklyEvidenceBeforeCountingFinalPoint() throws {
        let store = UsageHistoryStore.inMemory(calendar: calendar)
        store.record(poll(0, true, weekly: 0))
        store.record(poll(82_000, true, short: 99))
        for reading in [poll(82_800, false, short: 100), poll(86_300, short: 100)] {
            let both = store.recordAndResolve(reading)
            XCTAssertTrue(both.isGeneralLimitAmbiguous)
            XCTAssertEqual(both.generalLimitResetWindow?.durationMinutes, 300)
            XCTAssertEqual(both.weekly.roundedPercent, 99)
            XCTAssertEqual(both.supplementary.first?.roundedPercent, 99)
        }
        let renewed = store.recordAndResolve(poll(86_410, short: 0, shortReset: 104_400))
        XCTAssertNil(renewed.generalLimitResetWindow)
        XCTAssertNil(store.recordAndResolve(poll(86_420, true)).generalLimitResetWindow)
        let blocked = store.recordAndResolve(poll(86_500, false, short: 12, shortReset: 104_400))
        XCTAssertEqual(blocked.generalLimitResetWindow?.id, blocked.weekly.id)
        let days = try XCTUnwrap(store.windows(for: blocked.weekly.id).first?.days)
        XCTAssertEqual(days.compactMap(\.usedPercent), [99, 1])
    }
}

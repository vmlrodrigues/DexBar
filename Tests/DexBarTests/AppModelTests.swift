import XCTest
import DexBarCore
@testable import DexBar

final class AppModelTests: XCTestCase {
    @MainActor
    func testOverlappingWakeRequestsQueueOneFreshRead() async throws {
        try await assertOverlappingRefresh(queueWake: true)
    }

    @MainActor
    func testWakeQueuesFreshReadAfterInFlightReadFails() async throws {
        try await assertOverlappingRefresh(queueWake: true, firstReadFails: true)
    }

    @MainActor
    func testOverlappingOrdinaryRequestsStillShareOneRead() async throws {
        try await assertOverlappingRefresh(queueWake: false)
    }

    @MainActor
    func testHistoryReplayBeforeFirstReadingDoesNotHideClearFailure() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DexBarHistoryClear-\(UUID().uuidString)", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        defer { try? FileManager.default.removeItem(at: directory) }

        let historyURL = directory.appendingPathComponent("usage-readings.json")
        let model = AppModel(
            client: CodexAppServerClient(executableURL: nil),
            projectionStore: .inMemory(),
            usageHistoryStore: UsageHistoryStore(url: historyURL)
        )
        var replayedHistory = false
        model.onChange = { [weak model] in
            guard let model else { return }
            model.onChange = nil
            replayedHistory = true
            model.refreshHistoryPresentation()
        }

        let cleared = await model.clearHistory()

        XCTAssertTrue(replayedHistory)
        XCTAssertFalse(cleared)
        XCTAssertNil(model.snapshot)
        XCTAssertFalse(model.isRefreshing)
        guard case .stale(let message) = model.state else {
            return XCTFail("Expected a history clear error, got \(model.state)")
        }
        XCTAssertTrue(message.hasPrefix("Could not clear usage history:"))
    }

    @MainActor
    private func assertOverlappingRefresh(queueWake: Bool, firstReadFails: Bool = false) async throws {
        let firstReadAt = Date(timeIntervalSince1970: 1_800_000_000)
        let wakeReadAt = firstReadAt.addingTimeInterval(3_600)
        let weekly = UsageWindow(
            id: "codex.weekly", bucketID: "codex", bucketName: "General", usedPercent: 42,
            durationMinutes: 10_080, resetsAt: firstReadAt.addingTimeInterval(604_800)
        )
        let firstReading = UsageSnapshot(
            weekly: weekly, supplementary: [], planType: "pro", credits: nil,
            resetCreditsAvailable: 0, fetchedAt: firstReadAt
        )
        let wakeReading = UsageSnapshot(
            weekly: weekly, supplementary: [], planType: "pro", credits: nil,
            resetCreditsAvailable: 0, fetchedAt: wakeReadAt
        )
        let firstReadStarted = expectation(description: "First read is in flight")
        let overlappingRequestsReturned = expectation(description: "Overlapping requests return promptly")
        var firstRead: CheckedContinuation<UsageSnapshot, Error>?
        var readCount = 0
        let suite = "DexBarWakeRefreshTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            fetchUsage: {
                try Task.checkCancellation()
                readCount += 1
                guard readCount == 1 else { return wakeReading }
                return try await withCheckedThrowingContinuation { continuation in
                    firstRead = continuation
                    firstReadStarted.fulfill()
                }
            },
            projectionStore: .inMemory(),
            usageHistoryStore: .inMemory(),
            notifier: Notifier(defaults: defaults)
        )

        let refresh = Task { await model.refresh() }
        await fulfillment(of: [firstReadStarted], timeout: 5)
        guard let firstRead else {
            refresh.cancel()
            return XCTFail("First read did not start")
        }

        let overlappingRequests = Task {
            await model.refresh()
            if queueWake {
                await model.refresh(queueIfBusy: true)
                await model.refresh(queueIfBusy: true)
            }
            overlappingRequestsReturned.fulfill()
        }
        await fulfillment(of: [overlappingRequestsReturned], timeout: 5)
        XCTAssertTrue(model.isRefreshing)
        XCTAssertEqual(readCount, 1, "The second read must wait for the first to finish")

        if firstReadFails {
            firstRead.resume(throwing: CodexClientError.timeout)
        } else {
            firstRead.resume(returning: firstReading)
        }
        await overlappingRequests.value
        await refresh.value

        XCTAssertEqual(readCount, queueWake ? 2 : 1)
        XCTAssertEqual(model.snapshot?.fetchedAt, queueWake ? wakeReadAt : firstReadAt)
        XCTAssertEqual(model.state, .ok)
        XCTAssertFalse(model.isRefreshing)
    }
}

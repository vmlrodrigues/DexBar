import Dispatch
import XCTest
@testable import DexBar

final class PollSchedulerTests: XCTestCase {
    @MainActor
    func testActivityDoesNotPostponeIdlePollPendingWithinLeeway() {
        let scheduler = PollScheduler {}
        defer { scheduler.suspend() }
        // Keep the real timer in the future so the test can drive the clock.
        let start = DispatchTime.now() + .seconds(3_600)

        scheduler.reschedule(now: start)
        XCTAssertEqual(scheduler.scheduledDeadline, start + .seconds(300))

        // The idle poll is already due, but may be delivered up to 75 seconds
        // late. Restarting at the active cadence would delay it by 126 seconds.
        scheduler.idleFor = { 0 }
        scheduler.reschedule(now: start + .seconds(366))
        XCTAssertEqual(scheduler.scheduledDeadline, start + .seconds(300))
    }

    @MainActor
    func testShorterCadenceCanAdvancePollAndSlowerCadenceKeepsIt() {
        let scheduler = PollScheduler {}
        defer { scheduler.suspend() }
        let start = DispatchTime.now() + .seconds(3_600)

        scheduler.reschedule(now: start)
        scheduler.idleFor = { 0 }
        scheduler.reschedule(now: start + .seconds(30))
        XCTAssertEqual(scheduler.scheduledDeadline, start + .seconds(90))

        scheduler.idleFor = { .infinity }
        scheduler.reschedule(now: start + .seconds(31))
        XCTAssertEqual(scheduler.scheduledDeadline, start + .seconds(90))
    }
}

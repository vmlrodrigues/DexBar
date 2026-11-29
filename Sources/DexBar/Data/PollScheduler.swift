import Foundation

@MainActor
final class PollScheduler {
    private var timer: DispatchSourceTimer?
    private(set) var scheduledDeadline: DispatchTime?
    private var timerGeneration = 0
    private var suspended = false
    private let poll: () async -> Void

    var idleFor: () -> TimeInterval = { .infinity }
    var worstPercent: () -> Int = { 0 }

    init(poll: @escaping () async -> Void) {
        self.poll = poll
    }

    static func interval(idleFor: TimeInterval, worstPercent: Int) -> TimeInterval {
        if worstPercent >= 80 { return 60 }
        if idleFor < 5 * 60 { return 60 }
        if idleFor < 30 * 60 { return 3 * 60 }
        return 5 * 60
    }

    func reschedule(now: DispatchTime = .now()) {
        guard !suspended else { return }
        let wanted = Self.interval(idleFor: idleFor(), worstPercent: worstPercent())
        let deadline = now + wanted

        // Keep an earlier timer even if its deadline has passed and it is still
        // pending within Dispatch's leeway. Only a shorter interval can replace
        // it with an earlier deadline, and that interval also has less leeway.
        if let scheduledDeadline, scheduledDeadline <= deadline { return }
        timer?.cancel()
        timerGeneration &+= 1
        let generation = timerGeneration

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(
            deadline: deadline,
            leeway: .seconds(max(5, Int(wanted / 4)))
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.timerGeneration == generation else { return }
                self.timer = nil
                self.scheduledDeadline = nil
                await self.poll()
                self.reschedule()
            }
        }
        timer = source
        scheduledDeadline = deadline
        source.resume()
    }

    func suspend() {
        suspended = true
        timerGeneration &+= 1
        timer?.cancel()
        timer = nil
        scheduledDeadline = nil
    }

    func resume() {
        suspended = false
        reschedule()
    }
}

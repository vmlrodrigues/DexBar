import AppKit
import Carbon.HIToolbox
import Darwin
import SwiftUI
import DexBarCore

enum Retainer {
    @MainActor static var delegate: AppDelegate?
}

@main
enum DexBarMain {
    static func main() {
        if CommandLine.arguments.contains("--version") {
            print(
                "DexBar \(bundleVersionString()) "
                    + "[\(CurrentBuild.channel.rawValue), \(CurrentBuild.sourceRevision)]"
            )
            return
        }
        if CommandLine.arguments.contains("--probe") {
            runProbe()
            return
        }
        if CommandLine.arguments.contains("--dates") {
            let now = Date()
            for offset in [7_200.0, 28_800, 50_400, 259_200, 518_400, 777_600] {
                let date = now.addingTimeInterval(offset)
                print("resets \(resetDescription(date, relativeTo: now)) · in \(shortDuration(offset))")
            }
            return
        }
        if CommandLine.arguments.contains("--hotkey-check") {
            requireUnbundledHeadlessAppKit()
            MainActor.assumeIsolated {
                prepareHeadlessRendering()
                let center = HotKeyCenter.shared
                center.setHandler {}
                let registered = center.register(
                    keyCode: Int(kVK_F12),
                    carbonModifiers: Int(controlKey | optionKey | shiftKey | cmdKey)
                )
                print("global shortcut registration: \(registered ? "ok" : "failed")")
                center.unregister()
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-popover") {
            requireUnbundledHeadlessAppKit()
            let path = argument(after: index, fallback: "/tmp/dexbar-popover.png")
            let state = argument(after: index + 1, fallback: "current")
            MainActor.assumeIsolated {
                prepareHeadlessRendering()
                renderPopover(path: path, state: state)
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-settings") {
            requireUnbundledHeadlessAppKit()
            let path = argument(after: index, fallback: "/tmp/dexbar-settings.png")
            MainActor.assumeIsolated {
                prepareHeadlessRendering()
                let model = AppModel.preview(snapshot: previewSnapshot(state: "current"))
                let pane: SettingsView.Pane
                if CommandLine.arguments.contains("--menu-bar") { pane = .menuBar }
                else if CommandLine.arguments.contains("--alerts") { pane = .alerts }
                else if CommandLine.arguments.contains("--privacy") { pane = .privacy }
                else if CommandLine.arguments.contains("--about") { pane = .about }
                else { pane = .general }
                render(
                    view: SettingsView(
                        model: model,
                        updater: UpdaterController(),
                        initialPane: pane,
                        openSignIn: {}
                    ),
                    path: path
                )
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-onboarding") {
            requireUnbundledHeadlessAppKit()
            let path = argument(after: index, fallback: "/tmp/dexbar-onboarding.png")
            MainActor.assumeIsolated {
                prepareHeadlessRendering()
                let model = AppModel.preview(snapshot: previewSnapshot(state: "current"))
                render(view: OnboardingView(model: model, continueAction: {}, openTerminal: {}), path: path)
            }
            return
        }

        // Finder and shell launches must both follow the Mac's system time zone.
        // A tool's TZ override must not pin the live app while the user travels.
        unsetenv("TZ")
        NSTimeZone.resetSystemTimeZone()
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            let delegate = AppDelegate(model: AppModel(), resetCreditDisclosure: ResetCreditDisclosure())
            Retainer.delegate = delegate
            application.delegate = delegate
        }
        application.run()
    }

    private static func argument(after index: Int, fallback: String) -> String {
        let valueIndex = index + 1
        return valueIndex < CommandLine.arguments.count ? CommandLine.arguments[valueIndex] : fallback
    }

    /// LaunchServices registers a packaged application before AppKit is available. Running
    /// that bundle executable directly from a shell aborts on current macOS; the SwiftPM
    /// product has the same rendering code without pretending to be an application launch.
    private static func requireUnbundledHeadlessAppKit() {
        if Bundle.main.bundleURL.pathExtension == "app" {
            FileHandle.standardError.write(Data(
                "Headless checks must use .build/release/DexBar, not the packaged app executable.\n".utf8
            ))
            exit(64)
        }
    }

    private static func runProbe() {
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            defer { semaphore.signal() }
            do {
                let snapshot = try await CodexAppServerClient().fetch()
                print("plan: \(displayPlan(snapshot.planType) ?? "unknown")")
                print("service mode: \(snapshot.serviceTier?.displayName ?? "unknown")")
                print("weekly: \(snapshot.weekly.usedPercent)% / \(snapshot.weekly.durationMinutes) min")
                print("weekly reset: \(Int(snapshot.weekly.resetsAt.timeIntervalSince1970))")
                print("visible supplementary windows: \(snapshot.supplementary.count)")
                for window in snapshot.supplementary {
                    print("- \(window.bucketName): \(window.usedPercent)% / \(window.durationMinutes) min")
                }
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            }
        }
        semaphore.wait()
    }

    @MainActor
    private static func renderPopover(path: String, state: String) {
        if state == "forecast-info" {
            render(view: ForecastInfo(), path: path)
            return
        }
        let snapshot = state == "auth" ? nil : previewSnapshot(state: state)
        let loadState: LoadState
        switch state {
        case "auth", "auth-retained": loadState = .needsAuthentication
        case "cli-retained": loadState = .cliUnavailable
        case "stale", "credits-stale": loadState = .stale("Offline — showing the last reading.")
        default: loadState = .ok
        }
        let projection: Projection?
        switch state {
        case "warning": projection = Projection(projectedPercent: 109, pointsPerDay: 5.0, lowerProjectedPercent: 85, upperProjectedPercent: 123, daysRemaining: 6.95, outlook: .mayRunOut, limitReachedAt: Date().addingTimeInterval(5.2 * 86_400))
        case "critical": projection = Projection(projectedPercent: 118, pointsPerDay: 3.2, lowerProjectedPercent: 104, upperProjectedPercent: 135, daysRemaining: 6.95, outlook: .likelyToRunOut, limitReachedAt: Date().addingTimeInterval(1.25 * 86_400))
        case "range-crosses-limit":
            projection = Projection(projectedPercent: 69, pointsPerDay: 8.66, longTermPointsPerDay: 14.88,
                recentPointsPerDay: 6.59, lowerProjectedPercent: 52, upperProjectedPercent: 110,
                daysRemaining: 5.684, outlook: .mayRunOut, limitReachedAt: nil)
        case "range-narrow":
            projection = Projection(projectedPercent: 84, pointsPerDay: 1.58,
                lowerProjectedPercent: 81, upperProjectedPercent: 88,
                daysRemaining: 5.684, outlook: .onTrack, limitReachedAt: nil)
        case "rollover", "rollover-warning":
            projection = snapshot.flatMap { previewRolloverProjection($0, warning: state == "rollover-warning") }
        case "current": projection = nil
        default:
            projection = Projection(projectedPercent: 74, pointsPerDay: 4.3,
                lowerProjectedPercent: 62, upperProjectedPercent: 87,
                daysRemaining: 6.95, outlook: .onTrack, limitReachedAt: nil)
        }
        let model = AppModel.preview(
            snapshot: snapshot,
            state: loadState,
            projection: projection,
            usageHistoryWindows: snapshot.map {
                previewHistory(
                    $0,
                    includesResetExample: state == "history-reset",
                    includesExtendedExample: state == "history-extended"
                )
            } ?? [],
            creditForecast: previewCreditForecast(state: state, snapshot: snapshot)
        )
        render(
            view: PopoverView(
                model: model,
                resetCreditDisclosure: ResetCreditDisclosure(isExpanded: state == "reset-credits-expanded"),
                openSettings: {},
                openSignIn: {},
                quit: {},
                initiallyShowsHistory: state.hasPrefix("history"),
                initialHistoryWindowIndex: state == "history-reset" ? 1 : 0
            ),
            path: path
        )
    }

    @MainActor
    private static func previewSnapshot(state: String) -> UsageSnapshot {
        let now = Date()
        let weeklyPercent: Double
        switch state {
        case "warning": weeklyPercent = 74
        case "critical": weeklyPercent = 96
        case "range-crosses-limit": weeklyPercent = 20
        case "range-narrow": weeklyPercent = 75
        case "stale": weeklyPercent = 58
        case "history", "history-reset": weeklyPercent = 4
        case "history-extended": weeklyPercent = 0
        case "rollover", "rollover-warning": weeklyPercent = 1
        default: weeklyPercent = state == "current" ? 1 : 44
        }
        let reset: Date
        if state.hasPrefix("range-") {
            reset = now.addingTimeInterval(5.684 * 86_400)
        } else if state == "history-extended" {
            reset = now.addingTimeInterval(7 * 86_400)
        } else if state == "history" || state == "history-reset" {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: now)
            let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
            let windowStart = yesterday.addingTimeInterval(20 * 3_600 + 40 * 60)
            reset = windowStart.addingTimeInterval(7 * 86_400)
        } else {
            reset = now.addingTimeInterval(6 * 86_400 + 23 * 3_600)
        }
        let weekly = UsageWindow(
            id: "codex.primary",
            bucketID: "codex",
            bucketName: "General",
            usedPercent: weeklyPercent,
            durationMinutes: 10_080,
            resetsAt: reset
        )
        let supplementary: [UsageWindow]
        if state == "active" {
            supplementary = [UsageWindow(
                id: "codex_bengalfox.primary",
                bucketID: "codex_bengalfox",
                bucketName: "GPT-5.3-Codex-Spark",
                usedPercent: 68,
                durationMinutes: 300,
                resetsAt: now.addingTimeInterval(5_520)
            )]
        } else {
            supplementary = []
        }
        let resetCreditExpirations = state.hasPrefix("reset-credits")
            ? [3.0, 14.0, 27.0].map { ResetCreditExpiry(expiresAt: now.addingTimeInterval($0 * 86_400)) }
            : []
        return UsageSnapshot(
            weekly: weekly,
            supplementary: supplementary,
            planType: state.hasPrefix("credits") ? "plus" : "pro",
            serviceTier: .fast,
            credits: state.hasPrefix("credits")
                ? UsageCredits(hasCredits: true, unlimited: state == "credits-unlimited", balance: state == "credits-empty" ? "0" : "62123.456789")
                : UsageCredits(hasCredits: !resetCreditExpirations.isEmpty, unlimited: false,
                    balance: resetCreditExpirations.isEmpty ? "0" : "1250"),
            resetCreditsAvailable: resetCreditExpirations.count,
            resetCreditExpirations: resetCreditExpirations,
            fetchedAt: state == "stale" || state == "credits-stale" ? now.addingTimeInterval(-720) : now,
            accountID: state.hasPrefix("rollover") ? "test-account" : nil
        )
    }

    /// Replay a previous allowance and an overnight pause through the real engine.
    /// All readings are synthetic and the in-memory store never opens live history.
    private static func previewRolloverProjection(_ current: UsageSnapshot, warning: Bool) -> Projection? {
        let store = UsageHistoryStore.inMemory()
        let day: TimeInterval = 86_400
        let currentStart = current.weekly.resetsAt.addingTimeInterval(-7 * day)
        let previousReset = currentStart.addingTimeInterval(-12 * 3_600)
        func reading(percent: Double, at: Date, reset: Date) -> UsageSnapshot {
            UsageSnapshot(
                weekly: UsageWindow(
                    id: current.weekly.id, bucketID: current.weekly.bucketID,
                    bucketName: current.weekly.bucketName, usedPercent: percent,
                    durationMinutes: current.weekly.durationMinutes, resetsAt: reset
                ),
                supplementary: [], planType: current.planType, credits: nil,
                resetCreditsAvailable: 0, fetchedAt: at, accountID: "test-account"
            )
        }
        for offset in 0...3 {
            store.record(reading(
                percent: Double(offset) * (warning ? 22 : 10),
                at: previousReset.addingTimeInterval(Double(offset - 4) * day),
                reset: previousReset
            ))
        }
        store.record(reading(
            percent: warning ? 96 : 42,
            at: previousReset.addingTimeInterval(-30 * 60), reset: previousReset
        ))
        store.record(reading(percent: 0, at: currentStart, reset: current.weekly.resetsAt))
        store.record(current)
        let projection = store.weeklyProjection(for: current)
        precondition(projection?.historicalPointsPerDay != nil, "Rollover preview must use historical pace")
        return projection
    }

    private static func previewCreditForecast(state: String, snapshot: UsageSnapshot?) -> CreditForecast {
        guard state.hasPrefix("credits"), let snapshot else { return .unavailable }
        if state == "credits-empty" { return .depleted }
        if state == "credits-unlimited" { return .unavailable }
        guard let balance = CreditBalance.parse(snapshot.credits?.balance) else { return .unavailable }
        let steps = state == "credits-new" ? 1 : (state == "credits-preliminary" ? 2 : 48)
        let samples = (0...steps).map { step in
            CreditSample(timestamp: snapshot.fetchedAt.addingTimeInterval(Double(step - steps) * 1800),
                         balance: balance + Decimal((steps - step) * 50))
        }
        return CreditForecastCalculator.calculate(samples: samples)
    }

    @MainActor
    private static func previewHistory(
        _ snapshot: UsageSnapshot,
        includesResetExample: Bool = false,
        includesExtendedExample: Bool = false
    ) -> [UsageHistoryWindow] {
        if includesExtendedExample {
            let store = UsageHistoryStore.inMemory()
            for offset in -9...0 {
                let at = snapshot.fetchedAt.addingTimeInterval(Double(offset) * 86_400)
                store.record(UsageSnapshot(
                    weekly: UsageWindow(
                        id: snapshot.weekly.id, bucketID: "codex", bucketName: "General",
                        usedPercent: 0, durationMinutes: 10_080,
                        resetsAt: at.addingTimeInterval(7 * 86_400)
                    ),
                    supplementary: [], planType: "pro", credits: nil,
                    resetCreditsAvailable: 0, fetchedAt: at
                ))
            }
            return store.windows(for: snapshot.weekly.id)
        }
        let calendar = Calendar.current
        let now = snapshot.fetchedAt
        let windowStart = snapshot.weekly.resetsAt.addingTimeInterval(
            -TimeInterval(snapshot.weekly.durationMinutes * 60)
        )
        let values = [1.0, 3]
        var cumulative = 0.0
        let days = values.enumerated().compactMap { index, value -> DailyUsageRecord? in
            guard let date = calendar.date(byAdding: .day, value: index, to: windowStart) else {
                return nil
            }
            let dayStart = calendar.startOfDay(for: date)
            let start = cumulative
            cumulative += value
            return DailyUsageRecord(
                windowID: snapshot.weekly.id,
                windowResetsAt: snapshot.weekly.resetsAt,
                windowDurationMinutes: snapshot.weekly.durationMinutes,
                dayStart: dayStart,
                timeZoneIdentifier: calendar.timeZone.identifier,
                startingPercent: start,
                endingPercent: cumulative,
                firstObservedAt: max(dayStart, windowStart),
                lastObservedAt: min(now, dayStart.addingTimeInterval(86_399)),
                coverage: .observed
            )
        }
        let current = UsageHistoryWindow(
            windowID: snapshot.weekly.id,
            resetsAt: snapshot.weekly.resetsAt,
            durationMinutes: snapshot.weekly.durationMinutes,
            days: days,
            startsAt: windowStart
        )
        guard includesResetExample else { return [current] }

        let shortenedStart = windowStart.addingTimeInterval(-24 * 3_600)
        let shortenedReset = shortenedStart.addingTimeInterval(7 * 86_400)
        let shortenedDayStart = calendar.startOfDay(for: shortenedStart)
        let shortenedDays = [
            DailyUsageRecord(
                windowID: snapshot.weekly.id,
                windowResetsAt: shortenedReset,
                windowDurationMinutes: snapshot.weekly.durationMinutes,
                dayStart: shortenedDayStart,
                timeZoneIdentifier: calendar.timeZone.identifier,
                startingPercent: 0,
                endingPercent: 6,
                firstObservedAt: shortenedStart,
                lastObservedAt: calendar.startOfDay(for: windowStart),
                coverage: .observed,
                windowStartedAt: shortenedStart
            ),
            DailyUsageRecord(
                windowID: snapshot.weekly.id,
                windowResetsAt: shortenedReset,
                windowDurationMinutes: snapshot.weekly.durationMinutes,
                dayStart: calendar.startOfDay(for: windowStart),
                timeZoneIdentifier: calendar.timeZone.identifier,
                startingPercent: 6,
                endingPercent: 7,
                firstObservedAt: calendar.startOfDay(for: windowStart),
                lastObservedAt: windowStart,
                coverage: .observed,
                windowStartedAt: shortenedStart
            ),
        ]
        let shortened = UsageHistoryWindow(
            windowID: snapshot.weekly.id,
            resetsAt: shortenedReset,
            durationMinutes: snapshot.weekly.durationMinutes,
            days: shortenedDays,
            startsAt: shortenedStart
        )
        return [current, shortened]
    }

    @MainActor
    private static func prepareHeadlessRendering() {
        NSApplication.shared.setActivationPolicy(.prohibited)
    }

    @MainActor
    private static func render<Content: View>(view: Content, path: String) {
        let dark = CommandLine.arguments.contains("--dark")
        let renderer = ImageRenderer(
            content: view
                .environment(\.colorScheme, dark ? .dark : .light)
                .background(dark ? Color.black : Color.white)
        )
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let representation = NSBitmapImageRep(data: tiff),
              let png = representation.representation(using: .png, properties: [:]) else {
            print("render failed")
            return
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("wrote \(path)")
        } catch {
            print("render failed: \(error.localizedDescription)")
        }
    }
}

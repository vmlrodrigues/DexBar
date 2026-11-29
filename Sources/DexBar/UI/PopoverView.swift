import SwiftUI
import Combine
import DexBarCore

struct PopoverView: View {
    private static let minimumHistoryContentHeight: CGFloat = 102

    @ObservedObject var model: AppModel
    @ObservedObject private var resetCreditDisclosure: ResetCreditDisclosure
    @ObservedObject private var prefs = Preferences.shared
    let openSettings: () -> Void
    let openSignIn: () -> Void
    let quit: () -> Void
    private let initialHistoryWindowIndex: Int

    @State private var now = Date()
    @State private var isShowingHistory: Bool
    @State private var mainContentHeight: CGFloat = 0
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init(
        model: AppModel,
        resetCreditDisclosure: ResetCreditDisclosure,
        openSettings: @escaping () -> Void,
        openSignIn: @escaping () -> Void,
        quit: @escaping () -> Void,
        initiallyShowsHistory: Bool = false,
        initialHistoryWindowIndex: Int = 0
    ) {
        self.model = model
        self.resetCreditDisclosure = resetCreditDisclosure
        self.openSettings = openSettings
        self.openSignIn = openSignIn
        self.quit = quit
        self.initialHistoryWindowIndex = initialHistoryWindowIndex
        _isShowingHistory = State(initialValue: initiallyShowsHistory)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 330)
        .onReceive(ticker) { now = $0 }
        .onDisappear { isShowingHistory = false }
        .onChange(of: model.snapshot?.weekly.id) { _, newValue in
            if newValue == nil { isShowingHistory = false }
        }
        .onChange(of: model.snapshot.map { ResetCreditAvailability(snapshot: $0, now: now).count } ?? 0) { _, count in
            if count == 0, resetCreditDisclosure.isExpanded {
                resetCreditDisclosure.isExpanded = false
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            AppMark(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("DexBar")
                        .font(.system(size: 14, weight: .semibold))
                        .fixedSize()
                    if let accountBadge {
                        Text(accountBadge)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.secondary.opacity(0.12), in: Capsule())
                            .help("ChatGPT plan and Codex default service mode reported by the local app server.")
                            .fixedSize()
                    }
                }
                Text("Codex usage").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await model.refresh() }
            } label: {
                Group {
                    if model.isRefreshing { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh usage")
            .accessibilityValue(model.isRefreshing ? "Refreshing" : "")
            .help("Refresh usage")
            .disabled(model.isRefreshing)
            .mouseOnlyPopoverControl()
        }
        .padding(14)
    }

    private var accountBadge: String? {
        let plan = displayPlan(model.snapshot?.planType)
        let speed = model.snapshot?.serviceTier?.displayName
        return [plan, speed].compactMap { $0 }.isEmpty
            ? nil
            : [plan, speed].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var content: some View {
        if isShowingHistory, let snapshot = model.snapshot {
            UsageHistoryView(
                windows: model.usageHistory(for: snapshot.weekly),
                now: now,
                dismiss: { withAnimation(.easeOut(duration: 0.12)) { isShowingHistory = false } },
                initialWindowIndex: initialHistoryWindowIndex
            )
            .frame(height: max(mainContentHeight, Self.minimumHistoryContentHeight))
        } else {
            mainContent
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: PopoverContentHeightKey.self,
                            value: geometry.size.height
                        )
                    }
                }
                .onPreferenceChange(PopoverContentHeightKey.self) { height in
                    if height > 0 { mainContentHeight = height }
                }
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        if let snapshot = model.snapshot {
            let weeklyProjection = model.weeklyProjection
            VStack(spacing: 0) {
                if case .needsAuthentication = model.state {
                    recoveryBanner(
                        "Codex needs you to sign in again.",
                        symbol: "person.crop.circle.badge.exclamationmark",
                        button: "Sign In",
                        action: openSignIn
                    )
                } else if case .cliUnavailable = model.state {
                    recoveryBanner(
                        "Codex CLI was not found. The last reading is shown below.",
                        symbol: "exclamationmark.triangle",
                        button: "Open Terminal",
                        action: openSignIn
                    )
                } else if case .stale(let message) = model.state {
                    stateBanner(message, symbol: "wifi.exclamationmark", color: .orange)
                }
                VStack(spacing: 14) {
                    Button {
                        withAnimation(.easeOut(duration: 0.12)) { isShowingHistory = true }
                    } label: {
                        UsageWindowRow(
                            window: snapshot.weekly,
                            projection: weeklyProjection,
                            showsForecastRange: prefs.showsForecastRange,
                            historyHint: true,
                            now: now
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help("Show daily usage history (Right Arrow)")
                    .accessibilityLabel("Weekly usage. Show daily history.")
                    .accessibilityValue(UsageMeter.accessibilityValue(
                        for: snapshot.weekly, projection: weeklyProjection,
                        showsForecastRange: prefs.showsForecastRange
                    ))
                    .mouseOnlyPopoverControl()
                    .forecastInfoControl()
                    ForEach(snapshot.supplementary) { window in
                        Divider()
                        UsageWindowRow(
                            window: window,
                            projection: model.projection(for: window),
                            showsForecastRange: prefs.showsForecastRange,
                            showContext: true,
                            now: now
                        )
                        .forecastInfoControl()
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity)

                creditsSection(snapshot)
            }
        } else {
            switch model.state {
            case .loading:
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Checking Codex usage…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(30)
            case .needsAuthentication:
                setupPanel(
                    title: "Sign in to Codex",
                    message: "DexBar uses the ChatGPT account already connected to the Codex CLI.",
                    button: "Open Terminal",
                    action: openSignIn
                )
            case .cliUnavailable:
                setupPanel(
                    title: "Codex CLI not found",
                    message: "Install Codex and sign in with ChatGPT, then refresh DexBar.",
                    button: "Open Terminal",
                    action: openSignIn
                )
            case .failed(let message), .stale(let message):
                setupPanel(title: "Couldn’t read usage", message: message, button: "Try Again") {
                    Task { await model.refresh() }
                }
            case .ok:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func creditsSection(_ snapshot: UsageSnapshot) -> some View {
        let usageCredits = snapshot.credits.flatMap { credits in
            credits.isWorthShowing || model.creditForecast == .depleted ? credits : nil
        }
        let resets = ResetCreditAvailability(snapshot: snapshot, now: now)
        if usageCredits != nil || resets.count > 0 {
            Divider()
            VStack(spacing: 0) {
                if let credits = usageCredits {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label("Usage credits", systemImage: "wallet.bifold")
                            Spacer()
                            Text(credits.displayBalance())
                                .fontWeight(.medium)
                                .monospacedDigit()
                        }
                        if !credits.unlimited, let label = creditForecastLabel {
                            Text(label)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .help("Starts after one hour of recorded spending and updates with each reading, blending overall spending with the last 24 hours as history grows. Preliminary until 24 hours of spending history. Assumes similar usage and no credit expiry. Top-ups, account or plan changes, and gaps over a day restart the estimate.")
                        }
                    }
                    .padding(.vertical, 10)
                }
                if resets.count > 0 {
                    if usageCredits != nil { Divider() }
                    resetCreditsRow(resets)
                    if resetCreditDisclosure.isExpanded {
                        ResetCreditDetails(resets: resets)
                            .padding(.leading, 20)
                            .padding(.bottom, 10)
                    }
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 14)
        }
    }

    private func resetCreditsRow(_ resets: ResetCreditAvailability) -> some View {
        let subtitle: String
        if let next = resets.expirations.first {
            let date = next.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            let time = next.formatted(.dateTime.hour().minute())
            subtitle = resets.countWithUnknownExpiry == 0
                ? "Next expiry \(date) · \(time)"
                : "Next known expiry \(date) · \(time)"
        } else {
            subtitle = resets.countWithUnknownExpiry == 0 ? "No expiry" : "Expiry unavailable"
        }
        let isExpanded = resetCreditDisclosure.isExpanded
        return Button {
            resetCreditDisclosure.isExpanded.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .foregroundStyle(resets.expirations.isEmpty ? Color.secondary : Color.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reset credits").fontWeight(.medium)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(resets.count, format: .number).monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: [])
        .accessibilityLabel("Reset credits, \(resets.count) available")
        .accessibilityValue(isExpanded ? "Expanded. \(subtitle)" : "Collapsed. \(subtitle)")
        .help(isExpanded ? "Hide reset credit expiries (R)" : "Show reset credit expiries (R)")
        .accessibilityHint(isExpanded ? "Hides expiry details. Shortcut: R." : "Shows expiry details below. Shortcut: R.")
        .mouseOnlyPopoverControl()
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(bundleVersionString())
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help("Version and build number. The build number is what Sparkle compares when checking for updates.")
                .fixedSize()
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(freshnessColor)
                    .frame(width: 5, height: 5)
                Text(freshnessText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Button(action: openSettings) { Image(systemName: "gearshape") }
                .buttonStyle(.plain)
                .help("Settings")
                .mouseOnlyPopoverControl()
            Button(action: quit) { Image(systemName: "power") }
                .buttonStyle(.plain)
                .help("Quit DexBar")
                .mouseOnlyPopoverControl()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var freshnessText: String {
        switch model.state {
        case .needsAuthentication: return "Sign-in needed"
        case .cliUnavailable: return "Codex not found"
        default: break
        }
        guard let fetched = model.snapshot?.fetchedAt else { return "Not connected" }
        let age = now.timeIntervalSince(fetched)
        return age < 60 ? "Updated just now" : "Updated \(shortDuration(age)) ago"
    }

    private var freshnessColor: Color {
        switch model.state {
        case .stale, .needsAuthentication, .cliUnavailable, .failed: return .orange
        default: break
        }
        return model.snapshot == nil ? .secondary : .green
    }

    private var creditForecastLabel: String? {
        let stale = model.state != .ok
        switch model.creditForecast {
        case .unavailable: return nil
        case .waitingForSpending: return stale ? "Last reading · no recent credit spending" : "Waiting for credit spending"
        case .collecting(let minutes):
            return stale ? "Last reading · collecting spending history"
                : "Collecting spending history · \(minutes) of 60 min"
        case .depleted: return stale ? "Last reading · credits depleted" : "Credits depleted"
        case .estimate(let estimate):
            let duration = estimate.secondsRemaining >= 365 * 86400 ? "Over a year"
                : (estimate.secondsRemaining < 60 ? "Less than a minute" : "~" + shortDuration(estimate.secondsRemaining))
            let prefix = stale ? "Last estimate · " : (estimate.preliminary ? "Preliminary · " : "")
            return prefix + duration + " remaining at this pace"
        }
    }

    private func stateBanner(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(color.opacity(0.10))
    }

    private func recoveryBanner(
        _ text: String,
        symbol: String,
        button: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Label(text, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action)
                .controlSize(.small)
                .mouseOnlyPopoverControl()
        }
        .font(.system(size: 11))
        .foregroundStyle(.orange)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.10))
    }

    private func setupPanel(title: String, message: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 25))
                .foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(button, action: action)
                .controlSize(.small)
                .mouseOnlyPopoverControl()
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

private struct PopoverContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension View {
    /// The popover is a pointer surface. Keep its icon buttons out of the Tab loop and
    /// suppress the keyboard focus plate while retaining their normal accessibility actions.
    func mouseOnlyPopoverControl() -> some View {
        focusable(false)
            .focusEffectDisabled()
    }
}

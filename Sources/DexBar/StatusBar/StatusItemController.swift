import AppKit
import DexBarCore

@MainActor
final class StatusItemController {
    private let model: AppModel
    private let item: NSStatusItem
    private var lastKey: String?
    var onClick: (() -> Void)?

    init(model: AppModel) {
        self.model = model
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
    }

    var button: NSStatusBarButton? { item.button }

    @objc private func clicked() { onClick?() }

    func forceRedraw() {
        lastKey = nil
        update()
    }

    func update(now: Date = Date()) {
        guard let button = item.button else { return }
        func developmentTooltip(_ tooltip: String?) -> String? {
            guard CurrentBuild.isDevelopment else { return tooltip }
            let marker = "DexBar Development — automatic updates disabled"
            guard let tooltip, !tooltip.isEmpty else { return marker }
            return "\(tooltip)\n\(marker)"
        }

        func display(_ text: String, health: UsageHealth, tooltip: String?, reading: MenuBarReading? = nil) {
            let symbol = reading?.symbol ?? StatusSymbolPolicy.symbolName(channel: CurrentBuild.channel, isWeekly: nil)
            let lines = [reading?.detail, tooltip].compactMap { $0 }
            let tooltip = developmentTooltip(lines.isEmpty ? nil : lines.joined(separator: "\n"))
            let key = "\(symbol ?? "")|\(text)|\(health.rawValue)|\(tooltip ?? "")"
            guard key != lastKey else { return }
            lastKey = key
            button.image = nil
            button.attributedTitle = attributedStatus(text, symbol: symbol, health: health)
            button.toolTip = tooltip
            var label = reading?.detail?.replacingOccurrences(of: "\n", with: ", ") ?? text
            if case .stale = model.state { label = "Stale reading, " + label }
            button.setAccessibilityLabel(
                "DexBar\(CurrentBuild.isDevelopment ? " development" : ""), \(label)"
            )
        }

        switch model.state {
        case .loading where model.snapshot == nil:
            display("…", health: .normal, tooltip: "Checking Codex usage")
        case .needsAuthentication:
            display("Sign in", health: .critical, tooltip: "Codex needs you to sign in again")
        case .cliUnavailable:
            display("No Codex", health: .warning, tooltip: "Codex CLI was not found")
        case .failed(let message) where model.snapshot == nil:
            display("—", health: .warning, tooltip: message)
        default:
            guard let snapshot = model.snapshot else {
                display("—", health: .warning, tooltip: nil)
                return
            }
            let reading = MenuBarReading(snapshot: snapshot, creditForecast: model.creditForecast,
                                         format: Preferences.shared.barFormat, now: now, channel: CurrentBuild.channel)
            var suffix = ""
            var tooltip = "Updated \(shortDuration(now.timeIntervalSince(snapshot.fetchedAt))) ago"
            if case .stale(let message) = model.state {
                suffix = " •"
                tooltip = "Stale: \(message)"
            }
            display(reading.text + suffix, health: reading.health, tooltip: tooltip, reading: reading)
        }
    }
}

import AppKit
import DexBarCore

extension UsageHealth {
    var nsColor: NSColor {
        switch self {
        case .normal: return .labelColor
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }
}

enum UsageCreditSymbol {
    // macOS 14 lacks the bifold wallet. Resolve once for both the menu and popover.
    static let name = NSImage(systemSymbolName: "wallet.bifold", accessibilityDescription: nil) == nil
        ? "creditcard" : "wallet.bifold"
}

struct MenuBarReading {
    let text: String
    let symbol: String?
    let health: UsageHealth
    let detail: String?

    init(snapshot: UsageSnapshot, creditForecast: CreditForecast, format: BarFormat,
         now: Date, channel: BuildChannel, locale: Locale = .current) {
        let window: UsageWindow
        let value: String
        let creditSymbol: String?
        if let reset = snapshot.generalLimitResetWindow {
            window = reset
            let balance = snapshot.credits.flatMap {
                Self.balance($0, depleted: creditForecast == .depleted, locale: locale)
            }
            value = balance?.text ?? "100%"
            health = balance?.health ?? .critical
            creditSymbol = balance == nil ? nil : UsageCreditSymbol.name
            let timing = resetTimingDescription(reset.resetsAt, relativeTo: now)
            if snapshot.isGeneralLimitAmbiguous {
                detail = "\(balance?.description ?? "Included usage limit reached")\nNext general reset \(timing)"
            } else {
                detail = balance.map { "\($0.description)\n\(reset.title) resets \(timing)" }
            }
        } else {
            window = snapshot.preferredMenuWindow
            value = "\(window.roundedPercent)%"
            health = window.health
            creditSymbol = nil
            detail = nil
        }
        symbol = StatusSymbolPolicy.symbolName(channel: channel, isWeekly: window.isWeekly,
                                               creditSymbol: creditSymbol)
        let time = shortDuration(window.resetsAt.timeIntervalSince(now))
        switch format {
        case .percentTime: text = "\(value) · \(time)"
        case .timePercent: text = "\(time) · \(value)"
        case .percent: text = value
        case .time: text = time
        }
    }

    private static func balance(_ credits: UsageCredits, depleted: Bool, locale: Locale)
        -> (text: String, description: String, health: UsageHealth)? {
        if credits.unlimited { return ("∞", "Unlimited usage credits", .normal) }
        guard let amount = CreditBalance.parse(credits.balance),
              amount > 0 || credits.hasCredits || depleted else { return nil }
        let compact = CreditBalance.compact(amount, locale: locale)
        let full = CreditBalance.formatted(amount, locale: locale)
        return (compact, "\(full) usage credits remaining", amount == 0 ? .critical : .warning)
    }
}

@MainActor
enum StatusSymbolCache {
    private static var cache: [String: NSImage] = [:]

    static func image(name: String, health: UsageHealth) -> NSImage? {
        let key = "\(name)|\(health.rawValue)"
        if let cached = cache[key] { return cached }
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return nil }
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            health.nsColor.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        cache[key] = image
        return image
    }

    static func invalidate() { cache.removeAll() }
}

@MainActor
func attributedStatus(_ text: String, symbol: String?, health: UsageHealth) -> NSAttributedString {
    let output = NSMutableAttributedString()
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    if let symbol, let image = StatusSymbolCache.image(name: symbol, health: health) {
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(x: 0, y: -2, width: image.size.width, height: image.size.height)
        output.append(NSAttributedString(attachment: attachment))
    }
    output.append(NSAttributedString(
        string: (output.length == 0 ? "" : " ") + text,
        attributes: [.font: font, .foregroundColor: health.nsColor]
    ))
    return output
}

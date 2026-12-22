import AppKit
import XCTest
@testable import DexBar
@testable import DexBarCore

final class MenuBarReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func snapshot(used: Int = 100, allowed: Bool = false, balance: String? = "62123.456789",
                          hasCredits: Bool = true, unlimited: Bool = false, short: Int? = nil,
                          model: Int? = nil) throws -> UsageSnapshot {
        func window(_ percent: Int, minutes: Int, hoursLeft: Int) -> [String: Int] {
            ["usedPercent": percent, "windowDurationMins": minutes,
             "resetsAt": Int(now.timeIntervalSince1970) + hoursLeft * 3600]
        }
        var general: [String: Any] = ["limitId": "codex", "primary": window(used, minutes: 10080, hoursLeft: 93)]
        if let balance {
            general["credits"] = ["balance": balance, "unlimited": unlimited, "hasCredits": hasCredits]
        }
        if let short { general["secondary"] = window(short, minutes: 300, hoursLeft: 2) }
        if !allowed { general["rateLimitReachedType"] = "rate_limit_reached" }
        var buckets = ["codex": general]
        if let model {
            buckets["model"] = ["limitId": "model", "primary": window(model, minutes: 300, hoursLeft: 1),
                                "rateLimitReachedType": "rate_limit_reached"]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "rateLimitsByLimitId": buckets, "ordinaryUsageAllowed": allowed, "rateLimits": general
        ] as [String: Any])
        let payload = try JSONDecoder().decode(AppServerRateLimitsPayload.self, from: data)
        return try UsageMapper.snapshot(from: payload, now: now)
    }

    private func reading(_ snapshot: UsageSnapshot, format: BarFormat = .percentTime,
                         forecast: CreditForecast = .unavailable, channel: BuildChannel = .release) -> MenuBarReading {
        MenuBarReading(snapshot: snapshot, creditForecast: forecast, format: format, now: now,
                       channel: channel, locale: Locale(identifier: "en_US"))
    }

    @MainActor
    func testConfirmationSwitchesToCreditsAndRenewalRestoresPercentage() throws {
        let pending = try snapshot(allowed: true)
        XCTAssertEqual(reading(pending).text, "99% · 3d 21h")
        XCTAssertEqual(reading(pending).symbol, "calendar")
        XCTAssertEqual(UsageMeter.accessibilityValue(for: pending.weekly, projection: nil), "99 percent used")

        let confirmed = try snapshot()
        let bar = reading(confirmed)
        XCTAssertEqual(bar.text, "62.1k · 3d 21h")
        let walletAvailable = NSImage(systemSymbolName: "wallet.bifold", accessibilityDescription: nil) != nil
        XCTAssertEqual(bar.symbol, walletAvailable ? "wallet.bifold" : "creditcard")
        XCTAssertNotNil(StatusSymbolCache.image(name: "creditcard", health: bar.health))
        XCTAssertNotNil(StatusSymbolCache.image(name: try XCTUnwrap(bar.symbol), health: bar.health))
        XCTAssertTrue(try XCTUnwrap(bar.detail).hasPrefix("62,123.46 usage credits remaining\nWeekly window resets "))
        XCTAssertEqual(UsageMeter.accessibilityValue(for: confirmed.weekly, projection: nil), "100 percent used")
        XCTAssertEqual(reading(confirmed, channel: .development).symbol, "hammer.fill")
        XCTAssertEqual(try reading(snapshot(balance: "61100")).text, "61.1k · 3d 21h")
        XCTAssertEqual(try reading(snapshot(used: 1, allowed: true)).text, "1% · 3d 21h")
    }

    func testBalanceRespectsMenuFormatAndUsesExhaustedGeneralReset() throws {
        let short = try snapshot(used: 44, short: 100)
        XCTAssertEqual(reading(short).text, "62.1k · 2h 0m")
        XCTAssertEqual(reading(short, format: .timePercent).text, "2h 0m · 62.1k")
        XCTAssertEqual(reading(short, format: .percent).text, "62.1k")
        XCTAssertEqual(reading(short, format: .time).text, "2h 0m")
        XCTAssertEqual(try reading(snapshot(used: 44, allowed: true, model: 100)).text, "100% · 1h 0m")
    }

    func testUnattributedBlockShowsNextGeneralResetWithoutPromisingRenewal() throws {
        let both = try snapshot(short: 100, model: 100)
        XCTAssertEqual(reading(both).text, "62.1k · 2h 0m")
        XCTAssertTrue(try XCTUnwrap(reading(both).detail).contains("\nNext general reset "))
        let missing = try reading(snapshot(balance: nil, short: 100))
        XCTAssertEqual(missing.text, "100% · 2h 0m")
        XCTAssertNotEqual(missing.symbol, UsageCreditSymbol.name)
        XCTAssertTrue(try XCTUnwrap(missing.detail).hasPrefix("Included usage limit reached\nNext general reset "))
    }

    @MainActor
    func testLargeBalancesStayWithinTwoDigitsOfTheRegularMenuWidth() throws {
        func width(_ item: MenuBarReading) -> CGFloat {
            attributedStatus(item.text, symbol: item.symbol, health: item.health).size().width
        }
        let regular = try width(reading(snapshot(balance: nil)))
        let digit = attributedStatus("0", symbol: nil, health: .normal).size().width
        for amount in ["62123.45", "1234567.89", "1234567890000", "9999999999999999999", "0.001"] {
            let credits = try width(reading(snapshot(balance: amount)))
            XCTAssertLessThanOrEqual(credits, regular + 2 * digit, amount)
        }
    }

    func testMissingBalanceKeepsPercentageAndDepletedCreditsRemainVisible() throws {
        for value in [nil, "invalid", "0"] {
            let unavailable = try snapshot(balance: value, hasCredits: false)
            XCTAssertEqual(reading(unavailable).text, "100% · 3d 21h")
            XCTAssertNil(reading(unavailable).detail)
        }
        let empty = try snapshot(balance: "0", hasCredits: false)
        XCTAssertEqual(reading(empty, forecast: .depleted).text, "0 · 3d 21h")
        XCTAssertEqual(try reading(snapshot(unlimited: true)).text, "∞ · 3d 21h")
    }

    func testSmallBalancesAgreeAcrossMenuTooltipAndPopover() throws {
        let en = Locale(identifier: "en_US")
        for (balance, compact, full) in [
            ("0.001", "<0.01", "<0.01"), ("0.009", "<0.01", "<0.01"),
            ("0.01", "0.01", "0.01"), ("0.019", "0.02", "0.02"),
            ("1.005", "1.01", "1.01"), ("1.999", "2", "2.00")
        ] {
            let sample = try snapshot(balance: balance)
            let bar = reading(sample)
            XCTAssertEqual(bar.text, "\(compact) · 3d 21h", balance)
            XCTAssertTrue(try XCTUnwrap(bar.detail).hasPrefix("\(full) usage credits remaining\n"), balance)
            XCTAssertEqual(sample.credits?.displayBalance(locale: en), full, balance)
        }
    }
}

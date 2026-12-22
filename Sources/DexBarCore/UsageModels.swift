import Foundation

public enum UsageHealth: Int, Codable, Sendable {
    case normal = 0
    case warning = 1
    case critical = 2

    public static func forPercent(_ percent: Double) -> UsageHealth {
        if percent >= 95 { return .critical }
        if percent >= 80 { return .warning }
        return .normal
    }
}

/// Only applies to general allowance readings that would display as full.
enum GeneralLimitStatus: String, Codable, Sendable {
    case unconfirmed
    case ambiguous
    case reached

    var displayPercent: Double { self == .reached ? 100 : 99 }
}

/// A single entry identifies the blocking window. Multiple entries mean the
/// service confirmed a general limit without saying which window hit it.
struct GeneralLimitWindow: Codable, Equatable, Sendable {
    let id: String
    let minutes: Int
    let reset: Date

    init(_ window: UsageWindow) {
        id = window.id
        minutes = window.durationMinutes
        reset = window.resetsAt
    }

    func matches(_ window: UsageWindow, at date: Date) -> Bool {
        // Allow reset timestamp jitter without moving the original deadline each poll.
        id == window.id && minutes == window.durationMinutes
            && date < min(reset, window.resetsAt) && abs(reset.timeIntervalSince(window.resetsAt)) < 60
    }
}

public struct UsageWindow: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let bucketID: String
    public let bucketName: String
    public let usedPercent: Double
    public let durationMinutes: Int
    public let resetsAt: Date
    public let rateLimitReachedType: String?
    public let ordinaryUsageAllowed: Bool?
    fileprivate var resolvedLimit: GeneralLimitStatus?

    public init(
        id: String,
        bucketID: String,
        bucketName: String,
        usedPercent: Double,
        durationMinutes: Int,
        resetsAt: Date,
        rateLimitReachedType: String? = nil,
        ordinaryUsageAllowed: Bool? = nil
    ) {
        self.id = id
        self.bucketID = bucketID
        self.bucketName = bucketName
        self.usedPercent = usedPercent
        self.durationMinutes = durationMinutes
        self.resetsAt = resetsAt
        self.rateLimitReachedType = rateLimitReachedType
        self.ordinaryUsageAllowed = bucketID == "codex" ? ordinaryUsageAllowed : nil
    }

    // Codex can report 100 while included usage is still available. Older
    // servers may only supply the bucket's explicit rate-limit reason.
    var generalLimitStatus: GeneralLimitStatus? {
        guard bucketID == "codex", usedPercent.rounded() >= 100 else { return nil }
        if let resolvedLimit { return resolvedLimit }
        guard usedPercent >= 100 else { return .unconfirmed }
        return reportsGeneralBlock ? .reached : .unconfirmed
    }

    fileprivate var reportsGeneralBlock: Bool {
        if let ordinaryUsageAllowed { return !ordinaryUsageAllowed }
        return rateLimitReachedType == "rate_limit_reached"
    }
    var displayPercent: Double { generalLimitStatus?.displayPercent ?? usedPercent }
    public var roundedPercent: Int { Int(displayPercent.rounded()) }
    public var utilization: Double { min(max(displayPercent / 100, 0), 1) }
    public var health: UsageHealth { .forPercent(usedPercent) }
    public var isActive: Bool { usedPercent > 0.000_1 || rateLimitReachedType != nil }
    public var isWeekly: Bool { durationMinutes >= 6 * 24 * 60 }

    public var title: String {
        switch durationMinutes {
        case 300: return "5-hour window"
        case 10_080: return "Weekly window"
        default:
            if durationMinutes.isMultiple(of: 1_440) {
                return "\(durationMinutes / 1_440)-day window"
            }
            if durationMinutes.isMultiple(of: 60) {
                return "\(durationMinutes / 60)-hour window"
            }
            return "\(durationMinutes)-minute window"
        }
    }
}

public struct UsageCredits: Equatable, Codable, Sendable {
    public let hasCredits: Bool
    public let unlimited: Bool
    public let balance: String?

    public init(hasCredits: Bool, unlimited: Bool, balance: String?) {
        self.hasCredits = hasCredits
        self.unlimited = unlimited
        self.balance = balance
    }

    public func displayBalance(locale: Locale = .current) -> String {
        if unlimited { return "Unlimited" }
        guard let amount = CreditBalance.parse(balance) else { return hasCredits ? "Available" : "Unavailable" }
        return CreditBalance.formatted(amount, locale: locale)
    }

    public var isWorthShowing: Bool {
        unlimited || hasCredits || (CreditBalance.parse(balance).map { $0 > 0 } ?? false)
    }
}

public enum UsageServiceTier: String, Codable, Equatable, Sendable {
    case standard
    case fast
    case ultrafast

    public init?(appServerValue: String?) {
        switch appServerValue?.lowercased() {
        case nil, "auto", "default", "standard": self = .standard
        case "fast", "priority": self = .fast
        case "ultrafast": self = .ultrafast
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .fast: return "Fast"
        case .ultrafast: return "Ultra Fast"
        }
    }
}

public struct ResetCreditExpiry: Equatable, Sendable {
    public let expiresAt: Date
    public let creditID: String?

    public init(expiresAt: Date, creditID: String? = nil) {
        self.expiresAt = expiresAt
        self.creditID = creditID
    }
}

public struct UsageSnapshot: Equatable, Sendable {
    public private(set) var weekly: UsageWindow
    public private(set) var supplementary: [UsageWindow]
    private(set) var generalLimitWindows: [GeneralLimitWindow] = []
    public let planType: String?
    public let serviceTier: UsageServiceTier?
    public let credits: UsageCredits?
    public let resetCreditsAvailable: Int
    public let resetCreditCountIsKnown: Bool
    public let resetCreditExpirations: [ResetCreditExpiry]
    public let resetCreditsWithoutExpiration: Int
    public let fetchedAt: Date
    public let accountID: String?
    // The account permission still applies when only model-specific windows are returned.
    let ordinaryUsageAllowed: Bool?

    public init(
        weekly: UsageWindow,
        supplementary: [UsageWindow],
        planType: String?,
        serviceTier: UsageServiceTier? = nil,
        credits: UsageCredits?,
        resetCreditsAvailable: Int,
        resetCreditCountIsKnown: Bool = true,
        resetCreditExpirations: [ResetCreditExpiry] = [],
        resetCreditsWithoutExpiration: Int = 0,
        fetchedAt: Date,
        accountID: String? = nil,
        ordinaryUsageAllowed: Bool? = nil
    ) {
        self.weekly = weekly
        self.supplementary = supplementary
        self.planType = planType
        self.serviceTier = serviceTier
        self.credits = credits
        let available = max(0, resetCreditsAvailable)
        let withoutExpiration = max(0, resetCreditsWithoutExpiration)
        self.resetCreditsAvailable = available
        self.resetCreditCountIsKnown = resetCreditCountIsKnown && resetCreditsAvailable >= 0
        if withoutExpiration <= available, resetCreditExpirations.count <= available - withoutExpiration {
            self.resetCreditExpirations = resetCreditExpirations.sorted { $0.expiresAt < $1.expiresAt }
            self.resetCreditsWithoutExpiration = withoutExpiration
        } else {
            self.resetCreditExpirations = []
            self.resetCreditsWithoutExpiration = 0
        }
        self.fetchedAt = fetchedAt
        self.accountID = accountID
        self.ordinaryUsageAllowed = ordinaryUsageAllowed ?? weekly.ordinaryUsageAllowed
            ?? supplementary.lazy.compactMap(\.ordinaryUsageAllowed).first
        resolveGeneralLimit(previous: [])
    }

    /// Permission and the reached reason belong to the whole Codex bucket.
    /// Only a sole candidate (or an already confirmed one) earns the last point.
    mutating func resolveGeneralLimit(previous: [GeneralLimitWindow]) {
        let full = ([weekly] + supplementary).filter {
            $0.bucketID == "codex" && $0.usedPercent >= 100 && $0.resetsAt > fetchedAt
        }
        generalLimitWindows = []
        if !full.isEmpty, !full.contains(where: { $0.ordinaryUsageAllowed == true }) {
            let matches = !previous.isEmpty && previous.allSatisfy { prior in
                full.contains { prior.matches($0, at: fetchedAt) }
            }
            if matches {
                generalLimitWindows = previous
            } else if full.contains(where: \.reportsGeneralBlock) {
                generalLimitWindows = full.map(GeneralLimitWindow.init)
            }
        }

        let blockers = generalLimitWindows
        func resolve(_ window: UsageWindow) -> UsageWindow {
            var result = window
            guard window.bucketID == "codex", window.usedPercent >= 100 else { return result }
            if blockers.contains(where: { $0.id == window.id }) {
                result.resolvedLimit = blockers.count == 1 ? .reached : .ambiguous
            } else {
                result.resolvedLimit = .unconfirmed
            }
            return result
        }
        weekly = resolve(weekly)
        supplementary = supplementary.map(resolve)
    }

    /// The menu bar stays weekly unless a live supplementary window is genuinely more
    /// urgent. Inactive zero-valued windows never enter `supplementary` in the first place.
    public var preferredMenuWindow: UsageWindow {
        supplementary.reduce(weekly) { current, candidate in
            if candidate.health.rawValue != current.health.rawValue {
                return candidate.health.rawValue > current.health.rawValue ? candidate : current
            }
            return candidate.displayPercent > current.displayPercent ? candidate : current
        }
    }

    public var isGeneralLimitAmbiguous: Bool { generalLimitWindows.count > 1 }

    /// For an ambiguous block, show the next reset without promising renewal.
    public var generalLimitResetWindow: UsageWindow? {
        ([weekly] + supplementary)
            .filter { $0.generalLimitStatus == .reached || $0.generalLimitStatus == .ambiguous }
            .min { $0.resetsAt < $1.resetsAt }
    }

    public var worstPercent: Int {
        ([weekly] + supplementary).map(\.roundedPercent).max() ?? weekly.roundedPercent
    }
}

struct AppServerRateLimitWindow: Decodable {
    let usedPercent: Double
    let windowDurationMins: Int
    let resetsAt: Int64
}

struct AppServerCredits: Decodable {
    let hasCredits: Bool
    let unlimited: Bool
    let balance: String?
}

struct AppServerRateLimitBucket: Decodable {
    let limitId: String
    let limitName: String?
    let primary: AppServerRateLimitWindow?
    let secondary: AppServerRateLimitWindow?
    let rateLimitReachedType: String?
    let planType: String?
    let credits: AppServerCredits?
}

struct AppServerResetCredits: Decodable {
    private enum CodingKeys: String, CodingKey {
        case availableCount
        case credits
    }

    private enum CreditKeys: String, CodingKey {
        case id
        case status
        case expiresAt
    }

    private enum Expiration: Equatable {
        case at(Int64)
        case never
        case unknown
    }

    private(set) var availableCount: Int?
    private(set) var expirations: [ResetCreditExpiry] = []
    private(set) var withoutExpiration = 0

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self),
              let count = try? container.decode(Int.self, forKey: .availableCount), count >= 0
        else { return }
        availableCount = count

        // Older servers can return a count without details. A malformed detail
        // can leave an expiry unknown without making weekly usage unavailable.
        guard var credits = try? container.nestedUnkeyedContainer(forKey: .credits) else { return }
        var decodedCredits: [(id: String?, expiration: Expiration)] = []
        var indicesByID: [String: Int] = [:]
        while !credits.isAtEnd {
            guard let entry = try? credits.superDecoder() else { break }
            guard let credit = try? entry.container(keyedBy: CreditKeys.self),
                  (try? credit.decode(String.self, forKey: .status)) == "available" else { continue }

            let expiration: Expiration
            if let timestamp = try? credit.decode(Int64.self, forKey: .expiresAt) {
                expiration = .at(timestamp)
            } else {
                expiration = (try? credit.decodeNil(forKey: .expiresAt)) == true ? .never : .unknown
            }

            let creditID = (try? credit.decode(String.self, forKey: .id)).flatMap {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
            }
            if let creditID {
                if let index = indicesByID[creditID] {
                    if decodedCredits[index].expiration != expiration {
                        decodedCredits[index].expiration = .unknown
                    }
                    continue
                }
                indicesByID[creditID] = decodedCredits.count
            }
            // The summary and details disagree, so no individual expiry is reliable.
            guard decodedCredits.count < count else {
                if count == 0 { availableCount = nil }
                return
            }
            decodedCredits.append((creditID, expiration))
        }

        for (creditID, expiration) in decodedCredits {
            switch expiration {
            case let .at(timestamp):
                expirations.append(ResetCreditExpiry(
                    expiresAt: Date(timeIntervalSince1970: TimeInterval(timestamp)),
                    creditID: creditID
                ))
            case .never:
                withoutExpiration += 1
            case .unknown:
                break
            }
        }
    }
}

struct AppServerRateLimitsPayload: Decodable {
    let accountId: String?
    let ordinaryUsageAllowed: Bool?
    let rateLimits: AppServerRateLimitBucket?
    let rateLimitsByLimitId: [String: AppServerRateLimitBucket]?
    let rateLimitResetCredits: AppServerResetCredits?
    let planType: String?
}

struct AppServerConfigReadPayload: Decodable {
    struct Config: Decodable {
        let serviceTier: String?

        private enum CodingKeys: String, CodingKey {
            case serviceTier = "service_tier"
        }
    }

    let config: Config
}

enum UsageMappingError: LocalizedError {
    case noRateLimits

    var errorDescription: String? {
        "Codex returned no usable rate-limit windows."
    }
}

enum UsageMapper {
    static func snapshot(
        from payload: AppServerRateLimitsPayload,
        serviceTier: UsageServiceTier? = nil,
        now: Date
    ) throws -> UsageSnapshot {
        var buckets = payload.rateLimitsByLimitId ?? [:]
        if let single = payload.rateLimits, buckets[single.limitId] == nil {
            buckets[single.limitId] = single
        }
        guard !buckets.isEmpty else { throw UsageMappingError.noRateLimits }

        let general: AppServerRateLimitBucket = buckets["codex"]
            ?? payload.rateLimits.flatMap { buckets[$0.limitId] }
            ?? buckets.sorted(by: { $0.key < $1.key }).first!.value

        let all = buckets.values.flatMap { windows($0, ordinaryUsageAllowed: payload.ordinaryUsageAllowed) }
        let generalWindows = all.filter { $0.bucketID == general.limitId }
        guard let weekly = generalWindows.max(by: { $0.durationMinutes < $1.durationMinutes })
                ?? all.max(by: { $0.durationMinutes < $1.durationMinutes }) else {
            throw UsageMappingError.noRateLimits
        }

        let supplementary = all
            .filter { $0.id != weekly.id }
            .filter { window in
                guard window.isActive else { return false }
                // Short active windows are relevant immediately. Peer long windows stay
                // quiet until warning territory, avoiding a stack of near-duplicate 0–5%
                // weekly meters while still surfacing a model-specific cap that matters.
                return window.durationMinutes < weekly.durationMinutes || window.usedPercent >= 80
            }
            .sorted {
                if $0.health.rawValue != $1.health.rawValue {
                    return $0.health.rawValue > $1.health.rawValue
                }
                if $0.durationMinutes != $1.durationMinutes {
                    return $0.durationMinutes < $1.durationMinutes
                }
                return $0.bucketName.localizedCaseInsensitiveCompare($1.bucketName) == .orderedAscending
            }

        let rawCredits = general.credits
        let credits = rawCredits.map {
            UsageCredits(hasCredits: $0.hasCredits, unlimited: $0.unlimited, balance: $0.balance)
        }

        return UsageSnapshot(
            weekly: weekly,
            supplementary: supplementary,
            planType: general.planType ?? payload.planType,
            serviceTier: serviceTier,
            credits: credits,
            resetCreditsAvailable: payload.rateLimitResetCredits?.availableCount ?? 0,
            resetCreditCountIsKnown: payload.rateLimitResetCredits?.availableCount != nil,
            resetCreditExpirations: payload.rateLimitResetCredits?.expirations ?? [],
            resetCreditsWithoutExpiration: payload.rateLimitResetCredits?.withoutExpiration ?? 0,
            fetchedAt: now,
            accountID: payload.accountId,
            ordinaryUsageAllowed: payload.ordinaryUsageAllowed
        )
    }

    private static func windows(_ bucket: AppServerRateLimitBucket, ordinaryUsageAllowed: Bool?) -> [UsageWindow] {
        let name = bucket.limitName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (name?.isEmpty == false ? name! : humanize(bucket.limitId))
        return [("primary", bucket.primary), ("secondary", bucket.secondary)].compactMap { position, raw in
            raw.map {
                UsageWindow(
                    id: "\(bucket.limitId).\(position)",
                    bucketID: bucket.limitId,
                    bucketName: displayName,
                    usedPercent: $0.usedPercent,
                    durationMinutes: $0.windowDurationMins,
                    resetsAt: Date(timeIntervalSince1970: TimeInterval($0.resetsAt)),
                    rateLimitReachedType: bucket.rateLimitReachedType,
                    ordinaryUsageAllowed: ordinaryUsageAllowed
                )
            }
        }
    }

    private static func humanize(_ id: String) -> String {
        if id == "codex" { return "General" }
        return id.replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

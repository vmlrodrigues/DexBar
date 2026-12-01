import SwiftUI
import DexBarCore

@MainActor
final class ResetCreditDisclosure: ObservableObject {
    @Published var isExpanded: Bool

    init(isExpanded: Bool = false) {
        self.isExpanded = isExpanded
    }
}

struct ResetCreditAvailability {
    let count: Int
    let expirations: [Date]
    let countWithoutExpiry: Int

    init(snapshot: UsageSnapshot, now: Date) {
        let reportedExpirations = snapshot.resetCreditExpirations.map(\.expiresAt)
        expirations = reportedExpirations.filter { $0 > now }
        let expired = reportedExpirations.count - expirations.count
        count = snapshot.resetCreditsAvailable - expired
        countWithoutExpiry = snapshot.resetCreditsWithoutExpiration
    }

    var countWithUnknownExpiry: Int {
        count - expirations.count - countWithoutExpiry
    }

    func expirySummary(relativeTo now: Date) -> String {
        guard let next = expirations.first else {
            return countWithUnknownExpiry == 0 ? "No expiry" : "Expiry unavailable"
        }
        let prefix = countWithUnknownExpiry == 0 ? "Next expiry" : "Next known expiry"
        return "\(prefix) \(resetTimingDescription(next, relativeTo: now))"
    }
}

struct ResetCreditDetails: View {
    let resets: ResetCreditAvailability

    var body: some View {
        ViewThatFits(in: .vertical) {
            expiryList.fixedSize(horizontal: false, vertical: true)
            ScrollView {
                expiryList
            }
        }
        .frame(maxHeight: 144, alignment: .top)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var expiryList: some View {
        let timeZone = TimeZone.autoupdatingCurrent
        var dateStyle = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()
        dateStyle.timeZone = timeZone
        let timeStyle = Self.expiryTimeStyle(in: timeZone)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(resets.expirations.indices, id: \.self) { index in
                let expiry = resets.expirations[index]
                if index > 0 { Divider() }
                HStack {
                    Text(expiry, format: dateStyle)
                    Spacer(minLength: 8)
                    Text(expiry, format: timeStyle)
                        .monospacedDigit()
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            if resets.countWithoutExpiry > 0 {
                if !resets.expirations.isEmpty { Divider() }
                Text("\(resets.countWithoutExpiry) with no expiry")
                    .foregroundStyle(.secondary)
            }
            if resets.countWithUnknownExpiry > 0 {
                if !resets.expirations.isEmpty || resets.countWithoutExpiry > 0 { Divider() }
                Text("Expiry unavailable for \(resets.countWithUnknownExpiry)")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    nonisolated static func expiryTimeStyle(in timeZone: TimeZone) -> Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.hour().minute(.twoDigits).second(.twoDigits)
            .timeZone(.specificName(.short))
        style.timeZone = timeZone
        return style
    }
}

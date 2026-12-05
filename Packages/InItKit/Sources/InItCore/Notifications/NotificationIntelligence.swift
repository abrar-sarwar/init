import Foundation

/// A suggestion about one notification. Advisory: `NotificationPolicy` decides, and only lets advice make things
/// quieter (later, folded, or left out), never louder, never earlier, never past the person's own switches.
public struct NotificationAdvice: Sendable, Hashable {
    public enum Action: Sendable, Hashable {
        case asIs
        case delay(until: Date)
        /// Fold into the next summary instead of interrupting now.
        case group
        case suppress
    }

    public var action: Action
    /// A short, plain reason for logs and the developer screen. Never shown as a notification.
    public var reason: String

    public init(action: Action, reason: String) {
        self.action = action
        self.reason = reason
    }

    public static let asIs = NotificationAdvice(action: .asIs, reason: "")
    public static let maximumDelay: TimeInterval = 12 * 3600
}

/// Derived, non-identifying signals the advisory layer may look at. Counts and hours only: no message text, no goal
/// titles, no health values, no location. This is all a provider (rules on the device today, a server-mediated model
/// later) ever receives.
public struct NotificationSignals: Sendable, Hashable, Codable {
    /// Per kind, in the last 30 days.
    public var delivered: [NotificationKind: Int]
    public var opened: [NotificationKind: Int]
    /// Local hours (0-23) at which the person usually logs progress, most common first.
    public var usualActiveHours: [Int]

    public init(delivered: [NotificationKind: Int] = [:], opened: [NotificationKind: Int] = [:], usualActiveHours: [Int] = []) {
        self.delivered = delivered
        self.opened = opened
        self.usualActiveHours = usualActiveHours
    }

    /// Built from what this device already knows about the account: deliveries, responses and the times progress was
    /// recorded (times only, never values).
    public static func from(book: NotificationBook, activityTimes: [Date], calendar: Calendar) -> NotificationSignals {
        var delivered: [NotificationKind: Int] = [:]
        var opened: [NotificationKind: Int] = [:]
        for record in book.deliveries {
            delivered[record.kind, default: 0] += 1
        }
        for record in book.engagement where record.response == .opened {
            opened[record.kind, default: 0] += 1
        }
        var hours: [Int: Int] = [:]
        for time in activityTimes {
            hours[calendar.component(.hour, from: time), default: 0] += 1
        }
        let usual = hours.filter { $0.value >= 3 }.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.map(\.key)
        return NotificationSignals(delivered: delivered, opened: opened, usualActiveHours: Array(usual.prefix(3)))
    }

    /// How often this kind gets opened, when there is enough history to say.
    public func openRate(_ kind: NotificationKind) -> Double? {
        let sent = delivered[kind] ?? 0
        guard sent >= NotificationSignals.minimumSample else { return nil }
        return Double(opened[kind] ?? 0) / Double(sent)
    }

    public static let minimumSample = 8
}

/// Personalises when and whether notifications that can wait are shown. Provider-independent: the on-device rules below
/// are the default, and a server-mediated model (Gemini today, anything later) can implement the same protocol behind an
/// Edge Function without the app or the rules changing. Whatever implements it is advisory and may fail; the policy is
/// what's applied.
public protocol NotificationIntelligenceProviding: Sendable {
    func advise(_ notification: InItNotification, signals: NotificationSignals, now: Date, calendar: Calendar) async
        -> NotificationAdvice
}

/// The default, on-device advisory rules.
///
/// - a kind that can wait and is almost never opened (under 10 % across at least eight) is folded into the next summary;
/// - a Milo or recommendation nudge arriving well outside the hours the person is usually active waits for the next one
///   of those hours (at most half a day).
public struct RuleBasedNotificationIntelligence: NotificationIntelligenceProviding {
    public init() {}

    public func advise(_ notification: InItNotification, signals: NotificationSignals, now: Date, calendar: Calendar) async
        -> NotificationAdvice {
        let kind = notification.kind
        guard !kind.isPersonRequested, !kind.awaitsAnswer else { return .asIs }
        if let rate = signals.openRate(kind), rate < 0.1 {
            return NotificationAdvice(action: .group, reason: "rarely opened")
        }
        if kind == .milo || kind == .sharedGoal || kind == .accountability, !signals.usualActiveHours.isEmpty {
            let hour = calendar.component(.hour, from: now)
            let near = signals.usualActiveHours.contains { abs($0 - hour) <= 1 }
            if !near, let next = nextHour(in: signals.usualActiveHours, after: now, calendar: calendar) {
                return NotificationAdvice(action: .delay(until: next), reason: "outside usual hours")
            }
        }
        return .asIs
    }

    private func nextHour(in hours: [Int], after now: Date, calendar: Calendar) -> Date? {
        let candidates = hours.compactMap { hour -> Date? in
            guard let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) else { return nil }
            return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)
        }
        return candidates.min()
    }
}

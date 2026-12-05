import Foundation

/// Why something was not shown.
public enum SuppressionReason: String, Sendable, Codable, Hashable {
    case categoryOff
    case duplicate
    case cooldown
    case dailyCap
    case advised
}

public enum DeliveryDecision: Sendable, Hashable {
    case deliver
    /// Not now. In the app: kept in the queue until the hold lifts. On the system: scheduled for `until`.
    case hold(until: Date?)
    /// Not shown at all. It still goes into the notification center's history unless it was a duplicate.
    case suppress(SuppressionReason)
}

/// What is going on that a notification shouldn't interrupt.
public struct DeliveryContext: Sendable, Hashable {
    public var isFocusing: Bool
    public var calendar: Calendar

    public init(isFocusing: Bool = false, calendar: Calendar = .current) {
        self.isFocusing = isFocusing
        self.calendar = calendar
    }
}

/// The deterministic rules every notification passes before it is shown, in the app or on the lock screen. Pure, so it
/// is testable, and the only place these rules live. Advice from the intelligence layer is applied here and can only
/// make things quieter.
///
/// In order:
/// 1. the person's own switch for the category;
/// 2. the same notification (dedupe key) is shown once;
/// 3. a burst about the same person or circle within the kind's cooldown is folded, not repeated;
/// 4. lock-screen deliveries that nobody scheduled stop at the daily cap of the reminder frequency;
/// 5. quiet hours hold lock-screen deliveries that can wait until they end;
/// 6. a focus session holds in-app banners (focus's own and confirmations excepted) until it ends;
/// 7. advice may hold or suppress something that can wait, never something the person asked for or someone is
///    waiting on.
public enum NotificationPolicy {
    /// How long a dedupe key is remembered.
    public static let dedupeWindow: TimeInterval = 7 * 86_400

    public static func decide(
        _ notification: InItNotification,
        channel: NotificationChannel,
        preferences: NotificationPreferences,
        deliveries: [DeliveryRecord],
        now: Date,
        context: DeliveryContext = DeliveryContext(),
        advice: NotificationAdvice = .asIs
    ) -> DeliveryDecision {
        let kind = notification.kind
        if kind == .confirmation {
            return .deliver
        }
        guard preferences.allows(kind.category) else { return .suppress(.categoryOff) }
        if isDuplicate(notification, channel: channel, deliveries: deliveries, now: now) {
            return .suppress(.duplicate)
        }
        if isCoolingDown(notification, channel: channel, deliveries: deliveries, now: now) {
            return .suppress(.cooldown)
        }
        if channel == .system, !kind.isPersonRequested {
            let sentToday = systemDeliveriesToday(deliveries, now: now, calendar: context.calendar)
            if sentToday >= preferences.reminderFrequency.dailySystemCap, !kind.awaitsAnswer {
                return .suppress(.dailyCap)
            }
            if preferences.quietHours.contains(now, calendar: context.calendar) {
                return .hold(until: preferences.quietHours.end(after: now, calendar: context.calendar))
            }
        }
        if channel == .inApp, context.isFocusing, kind != .focusComplete {
            return .hold(until: nil)
        }
        return apply(advice, to: kind, preferences: preferences, now: now)
    }

    static func isDuplicate(
        _ notification: InItNotification, channel: NotificationChannel, deliveries: [DeliveryRecord], now: Date
    ) -> Bool {
        deliveries.contains { (record: DeliveryRecord) -> Bool in
            record.dedupeKey == notification.dedupeKey && record.channel == channel
                && now.timeIntervalSince(record.at) < dedupeWindow
        }
    }

    static func isCoolingDown(
        _ notification: InItNotification, channel: NotificationChannel, deliveries: [DeliveryRecord], now: Date
    ) -> Bool {
        let cooldown = notification.kind.cooldown
        guard cooldown > 0 else { return false }
        return deliveries.contains { (record: DeliveryRecord) -> Bool in
            let age = now.timeIntervalSince(record.at)
            return record.groupKey == notification.groupKey && record.channel == channel && age >= 0 && age < cooldown
        }
    }

    static func systemDeliveriesToday(_ deliveries: [DeliveryRecord], now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        return deliveries.filter { (record: DeliveryRecord) -> Bool in
            record.channel == .system && !record.kind.isPersonRequested && record.at >= today && record.at <= now
        }.count
    }

    /// Advice only counts when the person turned on AI-powered suggestions, and only for kinds that can wait.
    static func apply(_ advice: NotificationAdvice, to kind: NotificationKind, preferences: NotificationPreferences, now: Date)
        -> DeliveryDecision {
        guard preferences.recommendations, !kind.isPersonRequested, !kind.awaitsAnswer else { return .deliver }
        switch advice.action {
        case .asIs, .group:
            return .deliver
        case let .delay(until):
            // A delay is bounded: later than now, and never more than half a day.
            guard until > now else { return .deliver }
            return .hold(until: min(until, now.addingTimeInterval(NotificationAdvice.maximumDelay)))
        case .suppress:
            return .suppress(.advised)
        }
    }
}

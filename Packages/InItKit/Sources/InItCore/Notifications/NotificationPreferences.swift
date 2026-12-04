import Foundation

/// A daily window in which nothing that can wait is delivered. Minutes after local midnight; wraps past midnight when
/// `start > end`. `start == end` means no quiet hours (that's how "off" is stored on the server too).
public struct QuietHours: Sendable, Codable, Hashable {
    public var startMinute: Int
    public var endMinute: Int

    public init(startMinute: Int = 22 * 60, endMinute: Int = 8 * 60) {
        self.startMinute = Self.clamp(startMinute)
        self.endMinute = Self.clamp(endMinute)
    }

    public static let off = QuietHours(startMinute: 0, endMinute: 0)

    public var isEnabled: Bool {
        startMinute != endMinute
    }

    public func contains(minuteOfDay minute: Int) -> Bool {
        guard isEnabled else { return false }
        return startMinute < endMinute
            ? minute >= startMinute && minute < endMinute
            : minute >= startMinute || minute < endMinute
    }

    public func contains(_ date: Date, calendar: Calendar) -> Bool {
        contains(minuteOfDay: Self.minuteOfDay(date, calendar: calendar))
    }

    /// The first moment at or after `date` that is outside quiet hours.
    public func end(after date: Date, calendar: Calendar) -> Date {
        guard contains(date, calendar: calendar) else { return date }
        let minute = Self.minuteOfDay(date, calendar: calendar)
        var day = calendar.startOfDay(for: date)
        if startMinute > endMinute, minute >= startMinute {
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        }
        return calendar.date(byAdding: .minute, value: endMinute, to: day) ?? date
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private static func clamp(_ minute: Int) -> Int {
        min(max(minute, 0), 1439)
    }
}

/// How often reminders and nudges may come.
public enum ReminderFrequency: String, Sendable, Codable, CaseIterable, Hashable, Identifiable {
    case off
    case gentle
    case standard

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .off: "Off"
        case .gentle: "Gentle"
        case .standard: "Standard"
        }
    }

    /// Most notifications the device itself puts on the lock screen in a day, outside what the person scheduled.
    public var dailySystemCap: Int {
        switch self {
        case .off: 0
        case .gentle: 4
        case .standard: 8
        }
    }
}

/// The person's notification choices. Defaults are quiet: AI suggestions, daily summaries, comparisons and sensitive
/// previews are off until turned on.
public struct NotificationPreferences: Sendable, Codable, Hashable {
    public var social = true
    public var circles = true
    public var goalReminders = true
    public var milo = true
    public var achievements = true
    /// Suggestions personalised by InIt AI. Opt-in.
    public var recommendations = false
    public var dailySummary = false
    public var weeklySummary = true
    /// Show what a message or a sensitive goal says on the lock screen. Off: a generic line instead.
    public var sensitivePreviews = false
    /// Comparisons ("someone's catching up to you"). Only for people who chose competitive experiences.
    public var competitive = false
    public var quietHours = QuietHours()
    public var reminderFrequency: ReminderFrequency = .standard

    public init() {}

    public static let `default` = NotificationPreferences()

    public func allows(_ category: NotificationCategory) -> Bool {
        switch category {
        case .social: social
        case .circles: circles
        case .goals: goalReminders && reminderFrequency != .off
        case .milo: milo
        case .achievements: achievements
        case .recommendations: recommendations
        case .summaries: dailySummary || weeklySummary
        case .focus, .system: true
        }
    }

    /// A preferences file written by an older build is missing newer keys: each falls back to its default.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationPreferences.default
        social = try c.decodeIfPresent(Bool.self, forKey: .social) ?? d.social
        circles = try c.decodeIfPresent(Bool.self, forKey: .circles) ?? d.circles
        goalReminders = try c.decodeIfPresent(Bool.self, forKey: .goalReminders) ?? d.goalReminders
        milo = try c.decodeIfPresent(Bool.self, forKey: .milo) ?? d.milo
        achievements = try c.decodeIfPresent(Bool.self, forKey: .achievements) ?? d.achievements
        recommendations = try c.decodeIfPresent(Bool.self, forKey: .recommendations) ?? d.recommendations
        dailySummary = try c.decodeIfPresent(Bool.self, forKey: .dailySummary) ?? d.dailySummary
        weeklySummary = try c.decodeIfPresent(Bool.self, forKey: .weeklySummary) ?? d.weeklySummary
        sensitivePreviews = try c.decodeIfPresent(Bool.self, forKey: .sensitivePreviews) ?? d.sensitivePreviews
        competitive = try c.decodeIfPresent(Bool.self, forKey: .competitive) ?? d.competitive
        quietHours = try c.decodeIfPresent(QuietHours.self, forKey: .quietHours) ?? d.quietHours
        reminderFrequency = try c.decodeIfPresent(ReminderFrequency.self, forKey: .reminderFrequency) ?? d.reminderFrequency
    }
}

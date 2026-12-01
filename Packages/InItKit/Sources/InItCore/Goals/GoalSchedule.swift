import Foundation

/// A time of day a reminder is wanted at, in the goal's own time zone.
public struct ReminderTime: Sendable, Codable, Hashable, Comparable, Identifiable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(23, max(0, hour))
        self.minute = min(59, max(0, minute))
    }

    public var id: Int {
        hour * 60 + minute
    }

    public static func < (lhs: ReminderTime, rhs: ReminderTime) -> Bool {
        lhs.id < rhs.id
    }
}

/// When a commitment applies, on top of how often its target resets (`GoalCadence`).
///
/// `GoalCadence` answers "per day, per week, per month or once". This answers the rest: which days
/// of the week, or every how-many days; when it stops; when to be reminded; and which time zone its
/// days are counted in. Everything is optional. A goal with no schedule is on every day, runs until
/// it is archived, follows the device's time zone and has no reminders, exactly as goals did before
/// schedules existed.
public struct GoalSchedule: Sendable, Codable, Hashable {
    /// Daily goals: the weekdays the commitment is on, in `Calendar`'s numbering (1 is Sunday).
    /// Empty means every day. The days left out are scheduled rest days: nothing is expected on
    /// them and nothing is missed.
    public var weekdays: Set<Int>
    /// Daily goals: on every n-th day counted from the start date, instead of by weekday.
    /// `nil` and 1 both mean every day. Ignored while `weekdays` is not empty.
    public var dayInterval: Int?
    /// The last day the commitment runs. `nil` means it is ongoing.
    public var endDate: Date?
    public var reminders: [ReminderTime]
    /// The time zone the goal's days, weeks and months are counted in. `nil` follows the device.
    /// A goal keeps its own zone so that travelling, or changing the device's zone, moves no
    /// boundary and opens no day twice.
    public var timeZoneIdentifier: String?

    public init(
        weekdays: Set<Int> = [],
        dayInterval: Int? = nil,
        endDate: Date? = nil,
        reminders: [ReminderTime] = [],
        timeZoneIdentifier: String? = nil
    ) {
        self.weekdays = weekdays.filter { (1 ... 7).contains($0) }
        self.dayInterval = dayInterval.flatMap { $0 > 1 ? min($0, GoalSchedule.maximumDayInterval) : nil }
        self.endDate = endDate
        self.reminders = Array(Set(reminders)).sorted().prefix(GoalSchedule.maximumReminders).map { $0 }
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    public static let maximumDayInterval = 30
    public static let maximumReminders = 4

    private enum CodingKeys: String, CodingKey {
        case weekdays
        case dayInterval
        case endDate
        case reminders
        case timeZoneIdentifier
    }

    /// Every field is optional on disk, so a schedule written by an older build still reads, and
    /// values are brought back into range rather than trusted.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            weekdays: c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? [],
            dayInterval: c.decodeIfPresent(Int.self, forKey: .dayInterval),
            endDate: c.decodeIfPresent(Date.self, forKey: .endDate),
            reminders: c.decodeIfPresent([ReminderTime].self, forKey: .reminders) ?? [],
            timeZoneIdentifier: c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        )
    }

    /// True when the commitment is on only some days of the week.
    public var hasRestDays: Bool {
        !weekdays.isEmpty && weekdays.count < 7
    }

    /// True when this says nothing a goal without a schedule doesn't already say.
    public var isDefault: Bool {
        !hasRestDays && dayInterval == nil && endDate == nil && reminders.isEmpty && timeZoneIdentifier == nil
    }

    public var timeZone: TimeZone? {
        timeZoneIdentifier.flatMap(TimeZone.init(identifier:))
    }
}

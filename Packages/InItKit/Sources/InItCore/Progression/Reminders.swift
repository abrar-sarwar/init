import Foundation

/// A reminder that should fire at one moment for one goal.
public struct PlannedReminder: Sendable, Hashable, Identifiable {
    /// Stable for the goal, the day and the time, so planning again replaces rather than adds.
    public let id: String
    public let goalID: GoalID
    public let fireDate: Date
    public let title: String
    public let body: String

    public init(id: String, goalID: GoalID, fireDate: Date, title: String, body: String) {
        self.id = id
        self.goalID = goalID
        self.fireDate = fireDate
        self.title = title
        self.body = body
    }
}

public enum ReminderAuthorization: Sendable, Hashable {
    case notDetermined
    case authorized
    case denied
    /// Reminders can't be delivered here (a build or platform without them).
    case unavailable

    public var canAsk: Bool {
        self == .notDetermined
    }
}

/// Delivers reminders on the device. Local notifications on iOS; nothing is sent to a server.
public protocol ReminderScheduling: Sendable {
    func authorization() async -> ReminderAuthorization
    /// Asks the system. Only ever called when the person adds a reminder to a goal.
    func requestAuthorization() async -> ReminderAuthorization
    /// Switches the active account and clears any reminders belonging to other accounts.
    func activate(for userID: UserID?) async
    /// Replaces every pending reminder for this goal. An empty list clears them.
    func replace(_ reminders: [PlannedReminder], for goalID: GoalID, ownerID: UserID) async
}

/// Works out which reminders a goal should have pending. Pure, so the rules are testable:
///
/// - a reminder fires only on a day the commitment is scheduled, at the time chosen, in the goal's
///   own time zone;
/// - today's reminders are dropped once the commitment is complete for the period, and so are the
///   rest of a week or month that is already complete;
/// - nothing is planned past the goal's end date, and never more than a couple of weeks ahead: the
///   plan is refreshed whenever the app is opened.
///
/// The wording asks; it never counts what was missed.
public enum ReminderPlanner {
    /// How far ahead reminders are planned.
    public static let horizonDays = 14
    /// The system keeps a limited number of pending notifications per app, shared by every goal.
    public static let maximumPerGoal = 16

    public static func plan(
        for goal: Goal,
        entries: [ProgressEntry],
        calendar commitments: CommitmentCalendar,
        now: Date
    ) -> [PlannedReminder] {
        guard !goal.isArchived, !goal.target.isLimit, let times = goal.schedule?.reminders, !times.isEmpty else { return [] }
        let own = commitments.ownCalendar(for: goal)
        var result: [PlannedReminder] = []
        var day = own.startOfDay(for: now)
        // Completed periods, so a finished week or month is left in peace.
        var complete: [String: Bool] = [:]
        for _ in 0 ..< horizonDays {
            defer { day = own.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400) }
            guard commitments.isScheduled(goal, on: day) else { continue }
            let period = commitments.period(for: goal, containing: day)
            if complete[period.key] == nil {
                let inPeriod = entries
                    .filter {
                        $0.goalID == goal.id && $0.recordedAt >= goal.startDate && $0.recordedAt <= now && period.contains($0.recordedAt)
                    }
                complete[period.key] = inPeriod.reduce(0) { $0 + $1.value } >= goal.target.value
            }
            guard complete[period.key] == false else { continue }
            for time in times {
                guard let fire = own.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day), fire > now else { continue }
                result.append(PlannedReminder(
                    id: "goal-reminder|\(goal.id)|\(CommitmentCalendar.dayKey(day, own))|\(time.id)",
                    goalID: goal.id,
                    fireDate: fire,
                    // A reminder can be read on a locked screen by anyone holding the phone, so a
                    // goal in a private area of life is not named there.
                    title: goal.category.isSensitiveByDefault ? "A commitment of yours" : goal.title,
                    body: body(for: goal, seed: "\(goal.id)|\(CommitmentCalendar.dayKey(day, own))|\(time.id)")
                ))
            }
        }
        return Array(result.sorted { $0.fireDate < $1.fireDate }.prefix(maximumPerGoal))
    }

    /// A line from the notification voice, the same for a given goal, day and time and different from one day to the
    /// next, then which period is still open.
    static func body(for goal: Goal, seed: String) -> String {
        let line = NotificationVoice.line(for: .goalReminder, seed: seed)
        return switch goal.target.cadence {
        case .daily: line
        case .weekly: "\(line) This week's is still open."
        case .monthly: "\(line) This month's is still open."
        case .total: line
        }
    }
}

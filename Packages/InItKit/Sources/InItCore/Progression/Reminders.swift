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
    /// Tells the person, now, that a commitment was completed without them in the app (an Apple Health
    /// import, a restore). Delivered only where notifications are allowed; the same announcement twice
    /// is one notification (its id names the goal and the period).
    func announce(_ announcement: CompletionAnnouncement, ownerID: UserID) async
}

public extension ReminderScheduling {
    func announce(_: CompletionAnnouncement, ownerID _: UserID) async {}
}

/// A completed commitment, said once. Built from the goal and its completion record, so the wording is
/// testable and the identifier is the completion's own: one per goal and period, on every device.
public struct CompletionAnnouncement: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let body: String

    /// How long after the moment it was reached a completion is still news.
    public static let freshness: TimeInterval = 12 * 3600

    public static func make(for goal: Goal, completion: PeriodCompletion, calendar: CommitmentCalendar) -> CompletionAnnouncement {
        let period = calendar.period(for: goal, containing: completion.completedAt)
        let when = switch period.kind {
        case .day: "today"
        case .week: "this week"
        case .month: "this month"
        case .whole: ""
        }
        let title: String
        // Sensitive goals are never named on a lock screen.
        if goal.category.isSensitiveByDefault {
            title = when.isEmpty ? "You reached a goal" : "You kept a commitment \(when)"
        } else {
            switch goal.target.metric {
            case let .count(unit), let .quantity(unit):
                let amount = goal.target.value.formatted(.number.precision(.fractionLength(0 ... 1)))
                title = "You hit \(amount) \(unit)\(when.isEmpty ? "" : " " + when)!"
            case .duration, .completion:
                title = "\(goal.title): done\(when.isEmpty ? "" : " " + when)!"
            }
        }
        return CompletionAnnouncement(
            id: completion.id, title: title,
            body: goal.trackingSource.map { TrackingSource.source($0)?.permission == .health } == true
                ? "Milo saw it come in from Apple Health. Nice work."
                : "Milo noticed. Nice work."
        )
    }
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
                    body: body(for: goal)
                ))
            }
        }
        return Array(result.sorted { $0.fireDate < $1.fireDate }.prefix(maximumPerGoal))
    }

    static func body(for goal: Goal) -> String {
        switch goal.target.cadence {
        case .daily: "Ready when you are. Today's is still open."
        case .weekly: "Ready when you are. This week's is still open."
        case .monthly: "Ready when you are. This month's is still open."
        case .total: "Ready when you are."
        }
    }
}

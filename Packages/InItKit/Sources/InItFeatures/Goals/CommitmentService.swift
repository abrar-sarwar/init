import Foundation
import InItCore

/// Where progress on a goal is written and where a period is recorded as complete.
///
/// Every screen that logs something goes through here, so the rules are the same on a goal row, in
/// the check-in sheet, after a focus session and after an automatic import:
///
/// - a yes/no commitment is answered once per period. Its entry's identifier comes from the goal and
///   the period (`CommitmentCalendar.checkOffID`), so a second press, a retry or another device
///   writes the same entry again instead of a second one, and an answered period refuses a new one;
/// - a measured goal takes every real entry, and is complete once its target is reached;
/// - a completed period is recorded once (`CompletionRepository`), separately from the entries, so
///   correcting the history later cannot complete the same period twice.
public struct CommitmentService: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var calendar: CommitmentCalendar {
        dependencies.engine.commitments
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    /// Where the commitment stands in the period `date` falls in, as known now. For an earlier date
    /// this is that whole period, not the period up to a time of day.
    public func status(for goal: Goal, entries: [ProgressEntry], on date: Date? = nil) -> CommitmentStatus {
        let now = now
        guard let date, date < now else { return calendar.status(for: goal, entries: entries, asOf: now) }
        let period = calendar.period(for: goal, containing: date)
        let end = period.end.map { $0.addingTimeInterval(-1) } ?? now
        return calendar.status(for: goal, entries: entries, asOf: min(now, max(date, end)))
    }

    public func status(for goal: Goal) async -> CommitmentStatus {
        await status(for: goal, entries: (try? dependencies.goals.entries(for: goal.id)) ?? [])
    }

    /// What a write did: the entry as stored, and the periods it completed just now. A period is
    /// in `completed` at most once ever, so it is what decides whether to celebrate.
    public struct Logged: Sendable {
        public let entry: ProgressEntry
        public let completed: [PeriodCompletion]

        public var completedAPeriod: Bool {
            !completed.isEmpty
        }
    }

    /// Checks off a yes/no goal for the period `date` falls in (now, unless an earlier day is being
    /// corrected). Refuses when the period is already answered, the day is a rest day, or the goal
    /// is outside its dates.
    @discardableResult
    public func checkOff(_ goal: Goal, on date: Date? = nil, note: String? = nil) async throws -> ProgressEntry {
        try await logCheckOff(goal, on: date, note: note).entry
    }

    private func logCheckOff(_ goal: Goal, on date: Date?, note: String?) async throws -> Logged {
        let moment = min(date ?? now, now)
        let entries = try await dependencies.goals.entries(for: goal.id)
        let status = status(for: goal, entries: entries, on: moment)
        switch status.state {
        case .notStarted: throw CommitmentError.notStarted(start: goal.startDate)
        case .ended: throw CommitmentError.ended
        case .restDay: throw CommitmentError.restDay(next: status.nextCommitment)
        case .complete: throw CommitmentError.alreadyComplete(next: status.nextCommitment)
        case .open, .partial: break
        }
        let entry = calendar.checkOff(for: goal, at: moment, note: note)
        try await dependencies.goals.record(entry)
        await AchievementEventPublisher(dependencies: dependencies).progressRecorded(entry, for: goal)
        let completed = await settle(goal)
        return Logged(entry: entry, completed: completed)
    }

    /// Records an entry. A yes/no goal is routed to `checkOff`, so it can only ever be answered
    /// once for the period; anything else is recorded as it is.
    @discardableResult
    public func record(_ entry: ProgressEntry, for goal: Goal) async throws -> ProgressEntry {
        try await log(entry, for: goal).entry
    }

    /// Records a person's own entry, following the goal's `TrackingPolicy`:
    /// - an automatically tracked goal with no manual fallback refuses it;
    /// - a day-counted goal takes one entry per day, under a stable identifier, and refuses a second;
    /// - a yes/no goal is answered once per period.
    /// Automatic imports don't come through here: they write their own entries and are settled.
    @discardableResult
    public func log(_ entry: ProgressEntry, for goal: Goal) async throws -> Logged {
        let policy = TrackingPolicy(for: goal)
        if entry.source == .manual, !policy.allowsManualCheckIn {
            throw CommitmentError.trackedAutomatically
        }
        if goal.target.metric == .completion {
            return try await logCheckOff(goal, on: entry.recordedAt, note: entry.note)
        }
        let known = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        var entry = entry
        if goal.target.countsOncePerDay, entry.source == .manual {
            let moment = min(entry.recordedAt, now)
            if calendar.dayAlreadyCounted(on: moment, for: goal, existing: known) {
                throw CommitmentError.alreadyCountedToday(next: calendar.nextCommitment(for: goal, after: moment))
            }
            entry = ProgressEntry(
                id: CommitmentCalendar.dayCheckInID(goal: goal.id, dayKey: calendar.dayKey(moment, for: goal)),
                goalID: goal.id, value: 1, recordedAt: moment, source: .manual, note: entry.note
            )
        }
        let before = status(for: goal, entries: known, on: entry.recordedAt)
        try await dependencies.goals.record(entry)
        let publisher = AchievementEventPublisher(dependencies: dependencies)
        await publisher.progressRecorded(entry, for: goal)
        let after = status(for: goal, entries: known.filter { $0.id != entry.id } + [entry], on: entry.recordedAt)
        if !after.isLimit, after.target > 0 {
            await publisher.progressMilestone(
                for: goal, periodKey: after.period.key,
                from: min(1, before.accumulated / before.target), to: min(1, after.accumulated / after.target)
            )
        }
        let completed = await settle(goal)
        return Logged(entry: entry, completed: completed)
    }

    /// Whether writing `entry` would answer a yes/no commitment that is already answered. Used by
    /// automatic imports before they record, so a workout from Apple Health and a check-off by hand
    /// are one completed day, not two.
    public func repeatsCompletion(_ entry: ProgressEntry, for goal: Goal, existing: [ProgressEntry]) -> Bool {
        calendar.repeatsCompletion(entry, for: goal, existing: existing)
    }

    /// Records every period of `goal` that has reached its target and is not recorded yet.
    /// Returns the periods that were new this time: asking again returns nothing.
    ///
    /// - Parameter announce: also notify the person (`ReminderScheduling.announce`). Callers that settle
    ///   what arrived without a tap (Today's load after an Apple Health sync, a restore) pass true. A check-in
    ///   the person made is settled by `log` first, so it is never announced: Milo celebrates it in place.
    @discardableResult
    public func settle(_ goal: Goal, entries: [ProgressEntry]? = nil, announce: Bool = false) async -> [PeriodCompletion] {
        let known: [ProgressEntry] = if let entries {
            entries
        } else {
            await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        let reached = calendar.completions(for: goal, entries: known, asOf: now)
        guard !reached.isEmpty else { return [] }
        let added = await dependencies.completions.record(reached)
        // Only periods that were new this time are announced; asking again publishes nothing.
        await AchievementEventPublisher(dependencies: dependencies).periodsCompleted(added, for: goal, entries: known)
        if announce, let scheduler = dependencies.reminders {
            let now = now
            for completion in added where now.timeIntervalSince(completion.completedAt) <= CompletionAnnouncement.freshness {
                await scheduler.announce(
                    CompletionAnnouncement.make(for: goal, completion: completion, calendar: calendar),
                    ownerID: goal.ownerID
                )
            }
        }
        // "All done for today" can only become true when a period was just completed. Settling runs for every goal on
        // each Today load, and the check reads every daily goal's entries, so it runs only then.
        if !added.isEmpty {
            await DailyCompletionNotifier(dependencies: dependencies).check()
        }
        return added
    }

    /// Settles every goal the person has. Cheap enough to run whenever Today loads, which is what
    /// catches progress that arrived without a screen being involved (an import, a restore).
    @discardableResult
    public func settleAll() async -> [PeriodCompletion] {
        let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        var added: [PeriodCompletion] = []
        for goal in goals {
            added += await settle(goal)
        }
        return added
    }
}

/// Keeps a goal's pending reminders in step with its schedule and its progress.
///
/// Reminders are local to the device and planned a couple of weeks ahead (`ReminderPlanner`), so
/// they are refreshed whenever a goal is saved and whenever Today loads. Where reminders can't be
/// delivered, or the person said no to notifications, this does nothing.
public struct GoalReminderService: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func refresh(_ goal: Goal, entries: [ProgressEntry]? = nil) async {
        guard let scheduler = dependencies.reminders else { return }
        let known: [ProgressEntry] = if let entries {
            entries
        } else {
            await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        let planned = ReminderPlanner.plan(
            for: goal,
            entries: known,
            calendar: dependencies.engine.commitments,
            now: dependencies.dateProvider.now()
        )
        let preferences = await dependencies.notificationBook.book(for: goal.ownerID).preferences
        await scheduler.replace(Self.applying(preferences, to: planned), for: goal.id, ownerID: goal.ownerID)
    }

    /// The person's notification settings over a goal's plan: "Goal reminders" off clears them, and "Gentle" keeps
    /// one a day (the earliest).
    static func applying(_ preferences: NotificationPreferences, to plan: [PlannedReminder]) -> [PlannedReminder] {
        guard preferences.allows(.goals) else { return [] }
        guard preferences.reminderFrequency == .gentle else { return plan }
        var seenDays = Set<String>()
        return plan.sorted { $0.fireDate < $1.fireDate }.filter { reminder in
            // Ids are "goal-reminder|<goal>|<day>|<time>": one per goal and day.
            let day = reminder.id.split(separator: "|").dropFirst(2).first.map(String.init) ?? reminder.id
            return seenDays.insert(day).inserted
        }
    }

    /// Refreshes the goals that have reminders. Goals without any are skipped without a system call.
    public func refresh(_ goals: [Goal], entries: [GoalID: [ProgressEntry]]) async {
        guard dependencies.reminders != nil else { return }
        for goal in goals where !(goal.schedule?.reminders.isEmpty ?? true) {
            await refresh(goal, entries: entries[goal.id])
        }
    }
}

/// Words for where a commitment stands. One place, so a row, the goal's page and the calendar agree.
public enum CommitmentFormatter {
    /// "today", "this week", "this month": the period in a sentence.
    public static func periodWord(_ period: CommitmentPeriod) -> String {
        switch period.kind {
        case .day: "today"
        case .week: "this week"
        case .month: "this month"
        case .whole: "overall"
        }
    }

    /// "Tuesday, December 1", "Week of Nov 29", "December 2026".
    public static func periodTitle(_ period: CommitmentPeriod, timeZone: TimeZone) -> String {
        var day = Date.FormatStyle(date: .complete, time: .omitted)
        day.timeZone = timeZone
        switch period.kind {
        case .day:
            return period.start.formatted(day.weekday(.wide).month(.wide).day().year(.omitted))
        case .week:
            return "Week of \(period.start.formatted(day.weekday(.omitted).month(.abbreviated).day().year(.omitted)))"
        case .month:
            return period.start.formatted(day.weekday(.omitted).day(.omitted).month(.wide).year())
        case .whole:
            return period.end.map { "By \($0.formatted(day.weekday(.omitted).month(.abbreviated).day().year(.omitted)))" } ?? "One-time target"
        }
    }

    /// "3 of 5 sessions this week", "1,200 of 10,000 steps today", "Done today". One sentence for
    /// where a period stands, used by rows and the goal's page.
    public static func progressLine(_ status: CommitmentStatus, metric: GoalMetric) -> String {
        let period = periodWord(status.period)
        if status.isBinary {
            return status.isComplete ? "Done \(period)" : "Not done \(period)"
        }
        let amount: (Double) -> String = { value in
            switch metric {
            case .duration: (value / 60).formatted(.number.precision(.fractionLength(0)))
            default: value.formatted(.number.precision(.fractionLength(0 ... 1)))
            }
        }
        return "\(amount(status.accumulated)) of \(amount(status.target)) \(metric.unitLabel) \(period)"
    }

    /// The one line a row shows instead of "Today" once there is something more exact to say.
    /// `nil` while the commitment is simply open.
    public static func headline(_ status: CommitmentStatus) -> String? {
        switch status.state {
        case .complete: status.period.kind == .whole ? "Target reached" : "Completed for \(periodWord(status.period))"
        case .restDay: "Rest day"
        case .notStarted: "Not started yet"
        case .ended: "Ended"
        case .open, .partial: nil
        }
    }

    /// "Next: tomorrow", "Next: Monday", "Next: Dec 14". `nil` when nothing further is scheduled.
    public static func next(_ status: CommitmentStatus, now: Date, calendar: Calendar) -> String? {
        guard let next = status.nextCommitment else { return nil }
        switch status.state {
        case .complete, .restDay, .notStarted: break
        case .open, .partial, .ended: return nil
        }
        return "Next: \(relativeDay(next, now: now, calendar: calendar))"
    }

    /// "tomorrow", "Monday" within a week, otherwise "Dec 14".
    public static func relativeDay(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = calendar.timeZone
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case 2 ... 6: return date.formatted(style.weekday(.wide).month(.omitted).day(.omitted).year(.omitted))
        default: return date.formatted(style.weekday(.omitted).month(.abbreviated).day().year(.omitted))
        }
    }

    /// Which days a goal is on: "Every day", "Mon, Wed, Fri", "Every 3 days", "Every week".
    public static func schedule(_ goal: Goal, calendar: Calendar) -> String {
        switch goal.target.cadence {
        case .daily:
            guard let schedule = goal.schedule else { return "Every day" }
            if schedule.hasRestDays {
                let symbols = calendar.shortWeekdaySymbols
                let ordered = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(schedule.weekdays.contains)
                return ordered.map { symbols[$0 - 1] }.joined(separator: ", ")
            }
            if let interval = schedule.dayInterval {
                return "Every \(interval) days"
            }
            return "Every day"
        case .weekly: return "Every week"
        case .monthly: return "Every month"
        case .total: return "One-time target"
        }
    }

    /// A day on the calendar in words, for the accessibility label and the legend. Plain facts, no blame.
    public static func dayState(_ state: CommitmentDay.State) -> String {
        switch state {
        case .completed: "Completed"
        case .partial: "Some progress"
        case .rest: "Rest day"
        case .missed: "Nothing logged"
        case .upcoming: "Coming up"
        case .open: "Open today"
        case .quiet: "Nothing logged"
        case .outside: "Not part of this goal"
        }
    }
}

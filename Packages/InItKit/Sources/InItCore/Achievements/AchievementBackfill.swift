import Foundation

/// Turns what is already stored (goals, entries, tracking observations, circles) into achievement
/// events. Used for the first run on a device, after a restore, and to catch anything a live code
/// path missed. Every event uses the same key the live publisher uses for the same fact, so replaying
/// history next to live events never counts anything twice.
public enum AchievementBackfill {
    /// Events from goals and their entries.
    public static func events(
        goals: [Goal],
        entries: [GoalID: [ProgressEntry]],
        calendar: Calendar,
        now: Date
    ) -> [AchievementEvent] {
        let commitments = CommitmentCalendar(calendar: calendar)
        var events: [AchievementEvent] = []
        for goal in goals {
            let own = commitments.ownCalendar(for: goal)
            events.append(.commitmentCreated(goalID: goal.id, at: goal.createdAt))
            let all = entries[goal.id] ?? []
            let valid = all.filter { $0.value > 0 && $0.recordedAt <= now }

            // One "progress" fact per calendar day (the earliest entry of the day).
            var firstOfDay: [DayKey: Date] = [:]
            for entry in valid {
                let day = DayKey(entry.recordedAt, calendar: own)
                firstOfDay[day] = min(firstOfDay[day] ?? entry.recordedAt, entry.recordedAt)
            }
            for (day, date) in firstOfDay {
                events.append(.progressUpdated(goalID: goal.id, at: date, dayKey: day))
            }

            // A focus session is at least a minute, as on the live path (`progressRecorded`).
            for entry in valid where entry.source == .timer && entry.value >= 60 {
                events.append(focusEvent(for: entry, calendar: own))
            }
            for entry in valid where isVerifiedWorkout(entry, in: goal) {
                events.append(.workoutCompleted(dayKey: DayKey(entry.recordedAt, calendar: own), verified: true, at: entry.recordedAt))
            }

            // A weight plan's weigh-ins are not a performance: they never count toward consistency.
            guard goal.healthKind?.isWeightManagement != true else { continue }
            let daily = isScheduledDaily(goal)
            // Worked out once: the milestones below are read from the same completions.
            let completions = commitments.completions(for: goal, entries: all, asOf: now)
            for completion in completions {
                events.append(completionEvent(completion, goal: goal, calendar: own, scheduledDaily: daily))
            }
            for milestone in ConsistencyStreak.milestones(for: goal, completions: completions, calendar: calendar, now: now) {
                events.append(.consistencyMilestone(
                    goalID: goal.id,
                    streakDays: milestone.streak,
                    at: milestone.completedAt,
                    dayKey: milestone.day
                ))
            }
        }
        return events
    }

    /// The event for one completed period. Shared with the live publisher.
    public static func completionEvent(
        _ completion: PeriodCompletion,
        goal: Goal,
        calendar: Calendar,
        scheduledDaily: Bool? = nil
    ) -> AchievementEvent {
        let own = CommitmentCalendar(calendar: calendar).ownCalendar(for: goal)
        return .commitmentCompleted(
            goalID: goal.id, periodKey: completion.periodKey, at: completion.completedAt,
            dayKey: DayKey(completion.completedAt, calendar: own), circleID: goal.sharedWith.first,
            scheduledDaily: scheduledDaily ?? isScheduledDaily(goal),
            beforeNineAM: own.component(.hour, from: completion.completedAt) < 9
        )
    }

    public static func focusEvent(for entry: ProgressEntry, calendar: Calendar) -> AchievementEvent {
        .focusSessionCompleted(
            sessionID: entry.id.description, minutes: Int((entry.value / 60).rounded(.down)),
            at: entry.recordedAt, dayKey: DayKey(entry.recordedAt, calendar: calendar)
        )
    }

    /// Daily goals on a plain every-day or chosen-weekdays schedule (not "every N days"): the ones a
    /// week away from means something.
    public static func isScheduledDaily(_ goal: Goal) -> Bool {
        guard goal.target.cadence == .daily else { return false }
        return (goal.schedule?.dayInterval ?? 1) <= 1
    }

    /// A workout that a device corroborated: a Health workout or a detected gym visit, on a
    /// movement goal. A manual check-off never counts here, however honest it is.
    public static func isVerifiedWorkout(_ entry: ProgressEntry, in goal: Goal) -> Bool {
        guard goal.category == .fitness || goal.category == .sports,
              entry.source == .healthKit || entry.source == .location else { return false }
        return entry.evidence == .deviceCorroborated || entry.evidence == .attendanceDetected
    }

    /// Events from device-local observations (Health day totals, workouts). Sample data is skipped.
    /// These stay on the device: `isServerShareable` is false for every one of them.
    ///
    /// A Health day total is dated with `TrackingEvent.dayStamp` (midday once midday has passed, else the
    /// start of the day), never the period end: that is the next midnight, which would put today's
    /// partial total in the future and the last day of a week or month into the next period. The
    /// total's identity stays its `dayKey`.
    public static func trackingEvents(from observations: [TrackingEvent], calendar: Calendar, now: Date) -> [AchievementEvent] {
        var events: [AchievementEvent] = []
        for observation in observations where !observation.isSample && observation.measurement > 0 {
            let day = DayKey(observation.periodStart, calendar: calendar)
            let at = TrackingEvent.dayStamp(observation.periodStart, now: now)
            switch observation.sourceID {
            case .healthSteps:
                events.append(.healthDayTotal(.steps, dayKey: day, value: observation.measurement, at: at))
            case .healthDistance:
                events.append(.healthDayTotal(.distanceMeters, dayKey: day, value: observation.measurement, at: at))
            case .healthFlightsClimbed:
                events.append(.healthDayTotal(.flightsClimbed, dayKey: day, value: observation.measurement, at: at))
            case .healthMindfulMinutes:
                events.append(.healthDayTotal(.mindfulMinutes, dayKey: day, value: observation.measurement / 60, at: at))
            case .healthWorkouts:
                let verified = observation.evidence == .deviceCorroborated || observation.evidence == .attendanceDetected
                events.append(.workoutCompleted(
                    dayKey: DayKey(observation.timestamp, calendar: calendar),
                    verified: verified,
                    at: observation.timestamp
                ))
            default:
                continue
            }
        }
        return events
    }
}

/// Consecutive-scheduled-day runs for a daily commitment.
///
/// Walks the goal's days in order. A scheduled day with the target met extends the run. A day the
/// goal is not scheduled on (a rest day, or between interval days) is skipped: it neither extends
/// nor breaks the run. A scheduled day that passed without the target resets it quietly. Today,
/// while it is still open, is never counted as a miss.
public enum ConsistencyStreak {
    public struct Milestone: Sendable, Hashable {
        public let day: DayKey
        public let completedAt: Date
        /// Length of the run on this day, counting it.
        public let streak: Int
    }

    /// Longest span walked, so a goal from years ago can't make this unbounded.
    static let maximumDays = 1500

    public static func milestones(for goal: Goal, entries: [ProgressEntry], calendar: Calendar, now: Date) -> [Milestone] {
        guard goal.target.cadence == .daily else { return [] }
        let completions = CommitmentCalendar(calendar: calendar).completions(for: goal, entries: entries, asOf: now)
        return milestones(for: goal, completions: completions, calendar: calendar, now: now)
    }

    /// The same, from the goal's completions (`CommitmentCalendar.completions`) when the caller already has them.
    public static func milestones(for goal: Goal, completions: [PeriodCompletion], calendar: Calendar, now: Date) -> [Milestone] {
        guard goal.target.cadence == .daily else { return [] }
        let commitments = CommitmentCalendar(calendar: calendar)
        let own = commitments.ownCalendar(for: goal)
        var completedAt: [DayKey: Date] = [:]
        for completion in completions {
            let day = DayKey(completion.completedAt, calendar: own)
            completedAt[day] = min(completedAt[day] ?? completion.completedAt, completion.completedAt)
        }
        guard !completedAt.isEmpty else { return [] }
        let today = DayKey(now, calendar: own)
        var cursor = own.startOfDay(for: goal.startDate)
        var run = 0
        var result: [Milestone] = []
        for _ in 0 ..< maximumDays {
            let day = DayKey(cursor, calendar: own)
            guard day <= today else { break }
            if commitments.isScheduled(goal, on: cursor) {
                if let done = completedAt[day] {
                    run += 1
                    result.append(Milestone(day: day, completedAt: done, streak: run))
                } else if day < today {
                    run = 0
                }
            }
            guard let next = own.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

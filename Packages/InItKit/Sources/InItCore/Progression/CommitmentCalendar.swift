import Foundation

/// One stretch of time a commitment is counted over: a day, a week, a month, or the whole of a
/// one-time goal.
public struct CommitmentPeriod: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Codable {
        case day
        case week
        case month
        case whole
    }

    public let kind: Kind
    /// The period's name in the goal's own calendar: `d:2026-12-01`, `w:2026-11-29` (the day the
    /// week starts), `m:2026-12`, or `whole`. It is a calendar date, not an instant, so the same
    /// day has the same key whatever the device's clock or time zone says when it is asked.
    public let key: String
    public let start: Date
    /// `nil` for a one-time goal with no deadline.
    public let end: Date?

    public init(kind: Kind, key: String, start: Date, end: Date?) {
        self.kind = kind
        self.key = key
        self.start = start
        self.end = end
    }

    public var id: String {
        key
    }

    /// Half-open: the start belongs to the period, the end to the next one.
    public func contains(_ date: Date) -> Bool {
        guard date >= start else { return false }
        guard let end else { return true }
        return date < end
    }
}

/// Where one commitment stands right now.
public struct CommitmentStatus: Sendable, Hashable {
    public enum State: String, Sendable {
        /// The goal's start date is still ahead.
        case notStarted
        /// Scheduled, nothing logged yet.
        case open
        /// Something logged, target not reached.
        case partial
        case complete
        /// A daily goal on a day it isn't scheduled. Nothing is expected and nothing is missed.
        case restDay
        /// Past the goal's end date or deadline.
        case ended
    }

    public let goalID: GoalID
    public let period: CommitmentPeriod
    public let state: State
    /// Logged in this period so far, in the metric's base unit.
    public let accumulated: Double
    public let target: Double
    /// True for yes/no goals, which are answered once per period.
    public let isBinary: Bool
    /// When the target was reached, taken from the entry that reached it.
    public let completedAt: Date?
    /// When the next commitment opens: the next scheduled day for a daily goal, the start of the
    /// next week or month otherwise. `nil` for one-time goals and when the goal ends first.
    public let nextCommitment: Date?
    /// True for an "at most" commitment: `target` is a ceiling, and it is judged when the period ends.
    public let isLimit: Bool

    public init(
        goalID: GoalID,
        period: CommitmentPeriod,
        state: State,
        accumulated: Double,
        target: Double,
        isBinary: Bool,
        completedAt: Date?,
        nextCommitment: Date?,
        isLimit: Bool = false
    ) {
        self.isLimit = isLimit
        self.goalID = goalID
        self.period = period
        self.state = state
        self.accumulated = accumulated
        self.target = target
        self.isBinary = isBinary
        self.completedAt = completedAt
        self.nextCommitment = nextCommitment
    }

    public var remaining: Double {
        max(0, target - accumulated)
    }

    /// A ceiling that has been passed this period. Stated as a fact, never as failure.
    public var isOverLimit: Bool {
        isLimit && accumulated > target
    }

    public var fraction: Double {
        target > 0 ? min(1, max(0, accumulated / target)) : 0
    }

    public var isComplete: Bool {
        state == .complete
    }

    /// Whether a yes/no commitment can be checked off now. False once it is answered for the
    /// period, on a rest day, and outside the goal's dates.
    public var acceptsCompletion: Bool {
        isBinary && state == .open
    }

    /// Whether an amount can be logged now. Measured goals keep taking real activity after the
    /// target is reached; it stays in the history and earns no second completion.
    public var acceptsProgress: Bool {
        switch state {
        case .notStarted, .ended: false
        case .open, .partial, .restDay: isBinary ? acceptsCompletion : true
        case .complete: !isBinary
        }
    }
}

/// One day on a goal's calendar.
public struct CommitmentDay: Sendable, Hashable, Identifiable {
    public enum State: String, Sendable {
        /// The day's target was met (daily goals), or what was logged that day reached the
        /// period's target (weekly, monthly and one-time goals).
        case completed
        /// Something was logged that day, short of the target.
        case partial
        /// A day the commitment isn't scheduled on.
        case rest
        /// A scheduled day in the past with nothing logged. A plain fact, shown without judgement.
        case missed
        /// A scheduled day still to come.
        case upcoming
        /// Today, scheduled, nothing logged yet.
        case open
        /// No daily commitment applies and nothing was logged: an ordinary day in a weekly,
        /// monthly or one-time goal.
        case quiet
        /// Before the goal started or after it ended.
        case outside
    }

    /// The start of the day in the goal's calendar.
    public let date: Date
    /// `2026-12-01`
    public let key: String
    public let state: State
    /// Logged on this day, in the metric's base unit.
    public let amount: Double
    public let isToday: Bool

    public init(date: Date, key: String, state: State, amount: Double, isToday: Bool) {
        self.date = date
        self.key = key
        self.state = state
        self.amount = amount
        self.isToday = isToday
    }

    public var id: String {
        key
    }
}

/// A whole period on a goal's history: a past week or month and how it went.
public struct CommitmentPeriodSummary: Sendable, Hashable, Identifiable {
    public enum State: String, Sendable {
        case completed
        case partial
        /// The period ended with nothing logged.
        case missed
        /// The period containing now, not yet complete.
        case open
        case upcoming
    }

    public let period: CommitmentPeriod
    public let state: State
    public let accumulated: Double
    public let target: Double

    public init(period: CommitmentPeriod, state: State, accumulated: Double, target: Double) {
        self.period = period
        self.state = state
        self.accumulated = accumulated
        self.target = target
    }

    public var id: String {
        period.key
    }
}

/// The calendar a goal lives on: its periods, the days it is scheduled, and where it stands.
///
/// Everything here is a pure function of the goal, its entries and a moment in time. Nothing is
/// counted down and nothing is stored, so there is no reset to miss: when the app has been closed,
/// offline or in another time zone, asking again with the current time gives the current period.
/// Boundaries are calendar boundaries in the goal's own time zone (`GoalSchedule.timeZoneIdentifier`),
/// so a day that is 23 or 25 hours long at a daylight-saving change is still exactly one day.
public struct CommitmentCalendar: Sendable {
    /// The device's calendar: the first weekday, and the time zone for goals that don't name one.
    public var calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    // MARK: The goal's own calendar

    /// The calendar a goal's days, weeks and months are counted in.
    public func ownCalendar(for goal: Goal) -> Calendar {
        guard let zone = goal.schedule?.timeZone else { return calendar }
        var own = calendar
        own.timeZone = zone
        return own
    }

    /// `2026-12-01`: the calendar date `date` falls on for this goal.
    public func dayKey(_ date: Date, for goal: Goal) -> String {
        Self.dayKey(date, ownCalendar(for: goal))
    }

    public static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func nextDay(_ day: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
    }

    // MARK: Periods

    public func period(for goal: Goal, containing date: Date) -> CommitmentPeriod {
        let own = ownCalendar(for: goal)
        switch goal.target.cadence {
        case .daily:
            let start = own.startOfDay(for: date)
            return CommitmentPeriod(kind: .day, key: "d:\(Self.dayKey(start, own))", start: start, end: Self.nextDay(start, own))
        case .weekly:
            let interval = own.dateInterval(of: .weekOfYear, for: date)
                ?? DateInterval(start: own.startOfDay(for: date), duration: 7 * 86_400)
            return CommitmentPeriod(kind: .week, key: "w:\(Self.dayKey(interval.start, own))", start: interval.start, end: interval.end)
        case .monthly:
            let interval = own.dateInterval(of: .month, for: date)
                ?? DateInterval(start: own.startOfDay(for: date), duration: 30 * 86_400)
            let key = String(Self.dayKey(interval.start, own).prefix(7))
            return CommitmentPeriod(kind: .month, key: "m:\(key)", start: interval.start, end: interval.end)
        case let .total(deadline):
            return CommitmentPeriod(kind: .whole, key: "whole", start: goal.startDate, end: deadline)
        }
    }

    /// The period before `period`, or `nil` for a one-time goal.
    public func period(before period: CommitmentPeriod, for goal: Goal) -> CommitmentPeriod? {
        guard period.kind != .whole else { return nil }
        // Any moment inside the previous period will do; one second before the start is always in it.
        return self.period(for: goal, containing: period.start.addingTimeInterval(-1))
    }

    public func period(after period: CommitmentPeriod, for goal: Goal) -> CommitmentPeriod? {
        guard period.kind != .whole, let end = period.end else { return nil }
        return self.period(for: goal, containing: end)
    }

    // MARK: Schedule

    /// Whether the goal runs at all on the day `date` falls on: on or after its start day, and not
    /// past its end date or deadline.
    public func isActive(_ goal: Goal, on date: Date) -> Bool {
        let own = ownCalendar(for: goal)
        let day = own.startOfDay(for: date)
        guard day >= own.startOfDay(for: goal.startDate) else { return false }
        if let end = goal.schedule?.endDate, day > own.startOfDay(for: end) {
            return false
        }
        if case let .total(deadline?) = goal.target.cadence, day >= deadline {
            return false
        }
        return true
    }

    /// Whether a commitment is expected on the day `date` falls on. For daily goals this follows
    /// the chosen weekdays or interval; other goals are on for the whole of every period they run.
    public func isScheduled(_ goal: Goal, on date: Date) -> Bool {
        guard isActive(goal, on: date) else { return false }
        guard goal.target.cadence == .daily, let schedule = goal.schedule else { return true }
        let own = ownCalendar(for: goal)
        let day = own.startOfDay(for: date)
        if !schedule.weekdays.isEmpty {
            return schedule.weekdays.contains(own.component(.weekday, from: day))
        }
        if let interval = schedule.dayInterval, interval > 1 {
            let elapsed = own.dateComponents([.day], from: own.startOfDay(for: goal.startDate), to: day).day ?? 0
            return elapsed % interval == 0
        }
        return true
    }

    /// A day inside the goal's dates that a daily goal is not scheduled on.
    public func isRestDay(_ goal: Goal, on date: Date) -> Bool {
        goal.target.cadence == .daily && isActive(goal, on: date) && !isScheduled(goal, on: date)
    }

    /// When the next commitment after the one containing `date` opens. `nil` when there is none:
    /// a one-time goal, or a goal that ends first.
    public func nextCommitment(for goal: Goal, after date: Date) -> Date? {
        let own = ownCalendar(for: goal)
        switch goal.target.cadence {
        case .daily:
            var day = Self.nextDay(own.startOfDay(for: date), own)
            let first = own.startOfDay(for: goal.startDate)
            if day < first {
                day = first
            }
            // An interval is at most 30 days and a week has 7, so a scheduled day is never far off.
            for _ in 0 ..< 62 {
                guard isActive(goal, on: day) else { return nil }
                if isScheduled(goal, on: day) {
                    return day
                }
                day = Self.nextDay(day, own)
            }
            return nil
        case .weekly, .monthly:
            guard let next = period(after: period(for: goal, containing: date), for: goal), isActive(goal, on: next.start) else {
                return nil
            }
            return next.start
        case .total:
            return nil
        }
    }

    // MARK: Status

    /// The qualifying activity of `goal` at `now`: the entries that count toward it.
    ///
    /// Four things are kept apart (ADR 0032):
    /// 1. **Recorded activity**: every `ProgressEntry`, as stored. Never rewritten; the activity log
    ///    and a goal's history show it.
    /// 2. **Qualifying activity**: this function. Its own entries, from its start, not in the future,
    ///    each identifier once (the later copy of a re-delivered entry wins), and for a goal that
    ///    counts once per day (`GoalTarget.countsOncePerDay`) one entry per day, counted as one.
    /// 3. **Goal progress**: `status`, `periods`, `days` and `ProgressionEngine.snapshot`, all
    ///    totals of (2).
    /// 4. **Completion events**: `completions` / `PeriodCompletion`, one per goal and period.
    ///
    /// Everything that turns a person's entries into progress (their own goals, circles, challenges,
    /// costume rewards, Wrapped, the activity log's "completed" lines) reads (2) from here, so five gym
    /// taps on Monday are one gym day everywhere.
    public func qualifying(_ entries: [ProgressEntry], for goal: Goal, asOf now: Date) -> [ProgressEntry] {
        // Newest copy first, so the later copy of a re-delivered entry is the one kept.
        var seen = Set<ProgressEntryID>()
        var sorted: [ProgressEntry] = []
        sorted.reserveCapacity(entries.count)
        for entry in entries.reversed()
            where entry.goalID == goal.id && entry.recordedAt >= goal.startDate && entry.recordedAt <= now {
            if seen.insert(entry.id).inserted {
                sorted.append(entry)
            }
        }
        // Dates first; the identifier only breaks a tie, so no text is built for most comparisons.
        sorted.sort { lhs, rhs in
            lhs.recordedAt != rhs.recordedAt ? lhs.recordedAt < rhs.recordedAt : lhs.id.description < rhs.id.description
        }
        let own = ownCalendar(for: goal)
        // A manual fallback on a goal counted from workouts or gym visits means "the device missed it".
        // On a day the device did record one, the fallback steps aside, so the same workout logged by
        // hand and then imported from Apple Health counts once (ADR 0031).
        if let source = goal.trackingSource, goal.tracking == .automaticWhenAuthorized,
           TrackingPolicy.occasionSources.contains(source) {
            let deviceDays = Set(sorted.filter { $0.source != .manual && $0.value > 0 }.map { Self.dayKey($0.recordedAt, own) })
            sorted.removeAll { $0.source == .manual && deviceDays.contains(Self.dayKey($0.recordedAt, own)) }
        }
        guard goal.target.countsOncePerDay else { return sorted }
        var days = Set<String>()
        return sorted.compactMap { entry in
            guard entry.value > 0, days.insert(Self.dayKey(entry.recordedAt, own)).inserted else { return nil }
            var day = entry
            day.value = 1
            return day
        }
    }

    private func counted(_ entries: [ProgressEntry], for goal: Goal, asOf now: Date) -> [ProgressEntry] {
        qualifying(entries, for: goal, asOf: now)
    }

    /// True when a day-counted goal already has its day: logging again on `date` would add nothing.
    public func dayAlreadyCounted(on date: Date, for goal: Goal, existing: [ProgressEntry]) -> Bool {
        guard goal.target.countsOncePerDay else { return false }
        let own = ownCalendar(for: goal)
        let key = Self.dayKey(date, own)
        return existing.contains { $0.goalID == goal.id && $0.value > 0 && Self.dayKey($0.recordedAt, own) == key }
    }

    /// The identifier of the one manual entry a day-counted goal can have for a day. Like
    /// `checkOffID`, a second tap, a retry or another device produce the same identifier.
    public static func dayCheckInID(goal: GoalID, dayKey: String) -> ProgressEntryID {
        ProgressEntryID(StableID.uuid("\(goal.rawValue.uuidString)|day|\(dayKey)"))
    }

    /// The moment a run of entries first reached `target`, if it did.
    private static func reached(_ target: Double, by entries: [ProgressEntry]) -> Date? {
        var running = 0.0
        for entry in entries {
            running += entry.value * entry.evidence.progressWeight
            if running >= target {
                return entry.recordedAt
            }
        }
        return nil
    }

    public func status(for goal: Goal, entries: [ProgressEntry], asOf now: Date) -> CommitmentStatus {
        let period = period(for: goal, containing: now)
        let own = counted(entries, for: goal, asOf: now).filter { period.contains($0.recordedAt) }
        let accumulated = own.reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
        let target = goal.target.value
        // A ceiling is never "reached" mid-period: it is judged when the period is over.
        let completedAt = target > 0 && !goal.target.isLimit ? Self.reached(target, by: own) : nil
        let state: CommitmentStatus.State
        let goalCalendar = ownCalendar(for: goal)
        if goalCalendar.startOfDay(for: now) < goalCalendar.startOfDay(for: goal.startDate) {
            state = .notStarted
        } else if completedAt != nil {
            // Reached is reached: a one-time goal met before its deadline stays complete afterwards.
            state = .complete
        } else if !isActive(goal, on: now) {
            state = .ended
        } else if isRestDay(goal, on: now) {
            state = .restDay
        } else {
            state = accumulated > 0 ? .partial : .open
        }
        return CommitmentStatus(
            goalID: goal.id,
            period: period,
            state: state,
            accumulated: accumulated,
            target: target,
            isBinary: goal.target.metric == .completion,
            completedAt: completedAt,
            nextCommitment: state == .ended ? nil : nextCommitment(for: goal, after: now),
            isLimit: goal.target.isLimit
        )
    }

    // MARK: History

    /// Each day in `interval` as the goal's calendar sees it. At most 400 days are returned.
    public func days(for goal: Goal, entries: [ProgressEntry], in interval: DateInterval, asOf now: Date) -> [CommitmentDay] {
        let own = ownCalendar(for: goal)
        let usable = counted(entries, for: goal, asOf: now)
        var perDay: [String: Double] = [:]
        for entry in usable {
            perDay[Self.dayKey(entry.recordedAt, own), default: 0] += entry.value * entry.evidence.progressWeight
        }
        let today = own.startOfDay(for: now)
        let target = goal.target.value
        let isDaily = goal.target.cadence == .daily
        var result: [CommitmentDay] = []
        var day = own.startOfDay(for: interval.start)
        while day < interval.end, result.count < 400 {
            let key = Self.dayKey(day, own)
            let amount = perDay[key] ?? 0
            let state: CommitmentDay.State
            if !isActive(goal, on: day) {
                state = .outside
            } else if isDaily {
                state = dailyState(goal, day: day, today: today, amount: amount, target: target)
            } else if goal.target.isLimit {
                // A ceiling is judged when its period is over, on what was recorded.
                let period = period(for: goal, containing: day)
                let periodOver = period.end.map { $0 <= now } ?? false
                let total = usable.filter { period.contains($0.recordedAt) }.reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
                state = amount > 0 ? (periodOver && total <= target ? .completed : .partial) : .quiet
            } else if amount > 0 {
                // What counts for a week, month or one-time goal is the period, so a day is
                // "completed" when the period's target had been reached by the end of it.
                let period = period(for: goal, containing: day)
                let dayEnd = Self.nextDay(day, own)
                let soFar = usable.filter { period.contains($0.recordedAt) && $0.recordedAt < dayEnd }
                    .reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
                state = soFar >= target ? .completed : .partial
            } else {
                state = day == today && !status(for: goal, entries: entries, asOf: now).isComplete ? .open : .quiet
            }
            result.append(CommitmentDay(date: day, key: key, state: state, amount: amount, isToday: day == today))
            day = Self.nextDay(day, own)
        }
        return result
    }

    /// The one day `date` falls on, as the goal's calendar sees it.
    public func day(for goal: Goal, entries: [ProgressEntry], on date: Date, asOf now: Date) -> CommitmentDay? {
        let own = ownCalendar(for: goal)
        let start = own.startOfDay(for: date)
        return days(for: goal, entries: entries, in: DateInterval(start: start, end: Self.nextDay(start, own)), asOf: now).first
    }

    private func dailyState(_ goal: Goal, day: Date, today: Date, amount: Double, target: Double) -> CommitmentDay.State {
        if goal.target.isLimit {
            // Within the limit on a finished day is a kept day; today is still open, and a day with
            // nothing recorded is simply "nothing logged", not a miss.
            if amount > 0 {
                return day < today && amount <= target ? .completed : .partial
            }
            guard isScheduled(goal, on: day) else { return .rest }
            return day > today ? .upcoming : (day == today ? .open : .quiet)
        }
        if target > 0, amount >= target {
            return .completed
        }
        if amount > 0 {
            return .partial
        }
        guard isScheduled(goal, on: day) else { return .rest }
        if day > today {
            return .upcoming
        }
        return day == today ? .open : .missed
    }

    /// The periods that overlap `interval`, oldest first, with how each went. At most 120.
    public func periods(for goal: Goal, entries: [ProgressEntry], in interval: DateInterval, asOf now: Date) -> [CommitmentPeriodSummary] {
        let usable = counted(entries, for: goal, asOf: now)
        let current = period(for: goal, containing: now)
        var result: [CommitmentPeriodSummary] = []
        var next: CommitmentPeriod? = period(for: goal, containing: max(interval.start, goal.startDate))
        while let period = next, period.start < interval.end, result.count < 120 {
            let accumulated = usable.filter { period.contains($0.recordedAt) }.reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
            let isOver = period.end.map { $0 <= now } ?? false
            let state: CommitmentPeriodSummary.State = if goal.target.isMet(
                                                              by: accumulated,
                                                              periodIsOver: isOver,
                                                              hasData: accumulated > 0
                                                          ),
                                                          goal.target.value > 0 {
                .completed
            } else if period.start > now {
                .upcoming
            } else if period.key == current.key {
                accumulated > 0 ? .partial : .open
            } else {
                accumulated > 0 ? .partial : .missed
            }
            // A daily goal's rest days are not periods anyone was asked to keep.
            if goal.target.cadence != .daily || isScheduled(goal, on: period.start) || accumulated > 0,
               isActive(goal, on: period.start) || accumulated > 0 {
                result.append(CommitmentPeriodSummary(period: period, state: state, accumulated: accumulated, target: goal.target.value))
            }
            next = self.period(after: period, for: goal)
        }
        return result
    }

    // MARK: Completions

    /// The identifier of the one check-off entry a yes/no goal can have for a period.
    ///
    /// It is made from the goal and the period's calendar key and nothing else. A second press, a
    /// retry after a failed save, another device, or the app starting again all produce this same
    /// identifier, and repositories replace by identifier, so the period holds one check-off however
    /// many times it is sent.
    public static func checkOffID(goal: GoalID, periodKey: String) -> ProgressEntryID {
        ProgressEntryID(StableID.uuid("\(goal.rawValue.uuidString)|check-off|\(periodKey)"))
    }

    /// The check-off for the period containing `now`. Only meaningful for yes/no goals.
    public func checkOff(for goal: Goal, at now: Date, note: String? = nil) -> ProgressEntry {
        let period = period(for: goal, containing: now)
        return ProgressEntry(
            id: Self.checkOffID(goal: goal.id, periodKey: period.key), goalID: goal.id, value: 1, recordedAt: now, source: .manual,
            note: note
        )
    }

    /// True when recording `entry` would answer a yes/no commitment a second time: the period it
    /// falls in is already complete through a different entry. Used on every path that writes
    /// progress (a press, a health import, a detected visit), so they cannot stack.
    public func repeatsCompletion(_ entry: ProgressEntry, for goal: Goal, existing: [ProgressEntry]) -> Bool {
        guard goal.target.metric == .completion, entry.goalID == goal.id else { return false }
        let period = period(for: goal, containing: entry.recordedAt)
        let others = existing.filter { $0.goalID == goal.id && $0.id != entry.id && period.contains($0.recordedAt) && $0.value > 0 }
        return others.reduce(0) { $0 + $1.value } >= goal.target.value
    }

    /// A completion record for every period in which the target was reached. Derived from the
    /// entries, so asking twice gives the same records.
    public func completions(for goal: Goal, entries: [ProgressEntry], asOf now: Date) -> [PeriodCompletion] {
        let target = goal.target.value
        guard target > 0 else { return [] }
        var byPeriod: [String: [ProgressEntry]] = [:]
        for entry in counted(entries, for: goal, asOf: now) where isActive(goal, on: entry.recordedAt) {
            let period = period(for: goal, containing: entry.recordedAt)
            // A period that was over before the target last changed is judged by the target it had then,
            // which this goal no longer knows: it is never completed after the fact.
            if let changed = goal.targetSince, let end = period.end, end <= changed {
                continue
            }
            byPeriod[period.key, default: []].append(entry)
        }
        if goal.target.isLimit {
            // A ceiling is kept once its period is over and what was recorded stayed within it.
            return byPeriod.compactMap { key, entries in
                guard let last = entries.last, let period = entries.first.map({ period(for: goal, containing: $0.recordedAt) }),
                      let end = period.end, end <= now,
                      entries.reduce(0, { $0 + $1.value * $1.evidence.progressWeight }) <= target else { return nil }
                return PeriodCompletion(goalID: goal.id, periodKey: key, completedAt: last.recordedAt, recordedAt: now)
            }
            .sorted { ($0.completedAt, $0.periodKey) < ($1.completedAt, $1.periodKey) }
        }
        return byPeriod.compactMap { key, entries in
            Self.reached(target, by: entries).map { PeriodCompletion(goalID: goal.id, periodKey: key, completedAt: $0, recordedAt: now) }
        }
        .sorted { ($0.completedAt, $0.periodKey) < ($1.completedAt, $1.periodKey) }
    }
}

import Foundation

/// Everything a Wrapped is counted from. Plain values read from the device: nothing here is fetched
/// by the builder, and nothing leaves it.
public struct WrappedInput: Sendable {
    public var goals: [Goal]
    public var entries: [GoalID: [ProgressEntry]]
    /// The achievement ledger's events: focus sessions, milestones, challenges, workouts, health day totals.
    public var events: [AchievementEvent]
    public var unlocks: [AchievementUnlock]
    public var rewardMilestones: [RewardMilestone]
    public var outfitsEarned: [CostumeEntitlement]
    /// Group commitments the person is part of, in any circle.
    public var groupCommitments: [GroupCommitment]
    public var mealsLogged: [Date]
    /// Average hours asleep over the period, when the person has Health sleep switched on.
    public var averageSleepHours: Double?
    /// Weight change over the period in kilograms, when the person records weight.
    public var weightChangeKg: Double?

    public init(
        goals: [Goal] = [],
        entries: [GoalID: [ProgressEntry]] = [:],
        events: [AchievementEvent] = [],
        unlocks: [AchievementUnlock] = [],
        rewardMilestones: [RewardMilestone] = [],
        outfitsEarned: [CostumeEntitlement] = [],
        groupCommitments: [GroupCommitment] = [],
        mealsLogged: [Date] = [],
        averageSleepHours: Double? = nil,
        weightChangeKg: Double? = nil
    ) {
        self.goals = goals
        self.entries = entries
        self.events = events
        self.unlocks = unlocks
        self.rewardMilestones = rewardMilestones
        self.outfitsEarned = outfitsEarned
        self.groupCommitments = groupCommitments
        self.mealsLogged = mealsLogged
        self.averageSleepHours = averageSleepHours
        self.weightChangeKg = weightChangeKg
    }
}

/// Where a commitment's numbers came from, which decides how far its stats may travel.
enum WrappedSource {
    case general
    case healthFed
    case personalOnly

    init(_ goal: Goal) {
        if let source = SharingPolicy.automaticSource(of: goal), TrackingRegistry.sharing(of: source) == .personalOnly {
            self = .personalOnly
        } else if CollectivePolicy.isHealthFed(goal) || goal.healthKind != nil {
            self = .healthFed
        } else {
            self = .general
        }
    }
}

/// Builds a `WrappedReport` from local data. Pure: the same input, period and clock give the same report.
///
/// - Rest days are neutral: they are not planned days, so they neither count for nor against, and
///   they do not end a run.
/// - Nothing is framed as a shortfall. A stat that would be zero is left out, and a period with
///   little in it becomes a quiet report instead of a table of zeros.
/// - Each commitment's source decides its stats' sensitivity: Health-fed commitments feed
///   `healthDerived` stats, `personalOnly` sources feed `privateOnly` stats, and neither is ever
///   added into a stat that can go on a card.
public struct WrappedBuilder: Sendable {
    public var engine: ProgressionEngine

    public init(engine: ProgressionEngine = ProgressionEngine()) {
        self.engine = engine
    }

    private struct Tally {
        var completed = 0
        var scheduled = 0
        var met = 0
        var longestRun = 0
        var comebacks = 0
        var activeDays = Set<String>()
        var perGoal: [GoalID: Int] = [:]
        /// Every entry recorded in the period (recorded activity, ADR 0032).
        var recorded = 0
        /// The entries that counted toward a goal (qualifying activity): fewer when a day-counted
        /// goal was logged more than once on a day, or an entry was delivered twice.
        var qualifying = 0
    }

    public func report(for period: WrappedPeriod, input: WrappedInput, now: Date) -> WrappedReport {
        let calendar = engine.calendar
        var tallies: [WrappedSource: Tally] = [.general: Tally(), .healthFed: Tally(), .personalOnly: Tally()]
        var sourceOf: [GoalID: WrappedSource] = [:]
        for goal in input.goals where !goal.isArchived || input.entries[goal.id]?.isEmpty == false {
            let source = WrappedSource(goal)
            sourceOf[goal.id] = source
            var tally = tallies[source] ?? Tally()
            count(goal, entries: input.entries[goal.id] ?? [], period: period, now: now, into: &tally)
            tallies[source] = tally
        }
        let general = tallies[.general] ?? Tally()
        let health = tallies[.healthFed] ?? Tally()
        let priv = tallies[.personalOnly] ?? Tally()

        // Events about a commitment that is Health-fed or personal-only are left out of the general stats.
        func isGeneral(goalID: String) -> Bool {
            UUID(uuidString: goalID).flatMap { sourceOf[GoalID($0)] }.map { $0 == .general } ?? true
        }
        // A Health day total belongs to the calendar day it measures (its `dayKey`), whatever instant an
        // older ledger dated it with (the day's end, i.e. the next midnight): the last day of a week or
        // month stays in that week or month.
        let firstDay = DayKey(period.interval.start, calendar: calendar)
        let lastDay = DayKey(period.interval.end.addingTimeInterval(-1), calendar: calendar)
        let events = input.events.filter { event in
            if case let .healthDayTotal(_, dayKey, _) = event.payload {
                return dayKey >= firstDay.rawValue && dayKey <= lastDay.rawValue
            }
            return period.contains(event.occurredAt)
        }

        var stats: [WrappedStat] = []
        stats += commitmentStats(general: general, health: health, priv: priv)
        stats += consistencyStats(general: general, health: health, priv: priv)
        stats += focusStats(events)
        stats += milestoneStats(events, rewards: input.rewardMilestones, period: period, isGeneral: isGeneral)
        stats += circleStats(input, events: events, period: period)
        stats += challengeStats(events)
        stats += achievementStats(input.unlocks.filter { period.contains($0.unlockedAt) })
        stats += miloStats(events, outfits: input.outfitsEarned.filter { period.contains($0.earnedAt) })
        stats += comebackStats(general.comebacks)
        stats += topCommitmentStats(general, goals: input.goals)
        stats += healthStats(input, events: events, period: period)

        let quiet = isQuiet(stats)
        return WrappedReport(
            period: period,
            periodLabel: period.label(calendar: calendar),
            headline: WrappedCopy.headline(kind: period.kind, isQuiet: quiet, isOver: period.isOver(at: now)),
            subhead: WrappedCopy.subhead(kind: period.kind, isQuiet: quiet),
            miloLine: WrappedCopy.miloLine(kind: period.kind, isQuiet: quiet),
            stats: stats,
            isQuiet: quiet
        )
    }

    /// Quiet means nothing the person can celebrate or share was recorded. Health and private
    /// stats alone don't make a period busy; they are shown on their own and the report stays warm.
    private func isQuiet(_ stats: [WrappedStat]) -> Bool {
        !stats.contains { $0.category != .health && $0.sensitivity != .privateOnly }
    }

    // MARK: Counting

    private func count(_ goal: Goal, entries: [ProgressEntry], period: WrappedPeriod, now: Date, into tally: inout Tally) {
        let commitments = engine.commitments
        let own = commitments.ownCalendar(for: goal)
        let usable = entries.filter { $0.recordedAt <= now }
        for entry in usable where period.contains(entry.recordedAt) {
            tally.activeDays.insert(CommitmentCalendar.dayKey(entry.recordedAt, own))
            tally.recorded += 1
        }
        tally.qualifying += commitments.qualifying(usable, for: goal, asOf: now).filter { period.contains($0.recordedAt) }.count
        let completions = commitments.completions(for: goal, entries: usable, asOf: now)
            .filter { period.contains($0.completedAt) }
        tally.completed += completions.count
        tally.perGoal[goal.id, default: 0] += completions.count

        switch goal.target.cadence {
        case .daily:
            // A look back a few weeks, so a comeback on the first day of the period has something to come back from.
            let lookbackStart = calendar.date(byAdding: .day, value: -28, to: period.interval.start) ?? period.interval.start
            let window = DateInterval(start: lookbackStart, end: min(period.interval.end, max(now, lookbackStart)))
            guard window.duration > 0 else { return }
            let days = commitments.days(for: goal, entries: usable, in: window, asOf: now)
            var run = 0
            var previousCompleted: Int? = nil
            var missedSince = 0
            for (index, day) in days.enumerated() {
                let inPeriod = period.contains(day.date)
                switch day.state {
                case .completed:
                    if inPeriod {
                        tally.met += 1
                        tally.scheduled += 1
                        run += 1
                        tally.longestRun = max(tally.longestRun, run)
                        if previousCompleted != nil, missedSince >= 2 {
                            tally.comebacks += 1
                        }
                    }
                    previousCompleted = index
                    missedSince = 0
                case .partial:
                    if inPeriod {
                        tally.scheduled += 1
                    }
                    run = 0
                    missedSince += 1
                case .missed:
                    if inPeriod {
                        tally.scheduled += 1
                    }
                    run = 0
                    missedSince += 1
                case .rest, .outside, .quiet, .open, .upcoming:
                    // Neutral: a rest day asks for nothing, so it neither adds to a run nor ends one.
                    break
                }
            }
        case .weekly, .monthly:
            let summaries = commitments.periods(for: goal, entries: usable, in: period.interval, asOf: now)
                .filter { period.contains($0.period.start) }
            var run = 0
            for summary in summaries {
                switch summary.state {
                case .completed:
                    tally.met += 1
                    tally.scheduled += 1
                    run += 1
                    tally.longestRun = max(tally.longestRun, run)
                case .partial, .missed:
                    tally.scheduled += 1
                    run = 0
                case .open, .upcoming:
                    break
                }
            }
        case .total:
            break
        }
    }

    private var calendar: Calendar {
        engine.calendar
    }

    // MARK: Stats

    private func commitmentStats(general: Tally, health: Tally, priv: Tally) -> [WrappedStat] {
        var stats: [WrappedStat] = []
        if general.completed > 0 {
            stats.append(WrappedStat(
                id: "commitments.completed", category: .commitments, sensitivity: .publicSafe,
                value: "\(general.completed)", label: general.completed == 1 ? "commitment met" : "commitments met",
                detail: general.perGoal.values.filter { $0 > 0 }
                    .count > 1 ? "across \(general.perGoal.values.filter { $0 > 0 }.count) commitments" : nil,
                symbolName: "checkmark.seal.fill"
            ))
        }
        if health.completed > 0 {
            stats.append(WrappedStat(
                id: "commitments.completed.health", category: .health, sensitivity: .healthDerived,
                value: "\(health.completed)", label: "Health-tracked commitments met", symbolName: "heart.fill"
            ))
        }
        if priv.completed > 0 {
            stats.append(WrappedStat(
                id: "commitments.completed.private", category: .health, sensitivity: .privateOnly,
                value: "\(priv.completed)", label: "private readings met",
                detail: "Stays on this device. Never put on a card.", symbolName: "lock.fill"
            ))
        }
        return stats
    }

    private func consistencyStats(general: Tally, health: Tally, priv: Tally) -> [WrappedStat] {
        var stats: [WrappedStat] = []
        if general.scheduled > 0, general.met > 0 {
            stats.append(WrappedStat(
                id: "consistency.rate", category: .consistency, sensitivity: .personal,
                value: "\(general.met) of \(general.scheduled)", label: "planned days kept",
                detail: "Rest days don't count either way.", symbolName: "calendar"
            ))
        }
        if general.longestRun > 1 {
            stats.append(WrappedStat(
                id: "consistency.longestRun", category: .consistency, sensitivity: .personal,
                value: "\(general.longestRun)", label: "in a row, your longest run", symbolName: "flame.fill"
            ))
        }
        if general.activeDays.count > 1 {
            stats.append(WrappedStat(
                id: "consistency.activeDays", category: .consistency, sensitivity: .publicSafe,
                value: "\(general.activeDays.count)", label: "days you showed up", symbolName: "sun.max.fill"
            ))
        }
        if general.qualifying > 0 {
            // Qualifying progress first; the raw count only when it says something different.
            stats.append(WrappedStat(
                id: "activity.counted", category: .consistency, sensitivity: .personal,
                value: "\(general.qualifying)",
                label: general.qualifying == 1 ? "check-in counted toward your goals" : "check-ins counted toward your goals",
                detail: general.recorded > general.qualifying ? "\(general.recorded) logged in all." : nil, symbolName: "checkmark.circle"
            ))
        }
        if health.met > 0 {
            stats.append(WrappedStat(
                id: "consistency.health", category: .health, sensitivity: .healthDerived,
                value: "\(health.met) of \(health.scheduled)", label: "Health-tracked days kept", symbolName: "heart.fill"
            ))
        }
        if priv.met > 0 {
            stats.append(WrappedStat(
                id: "consistency.private", category: .health, sensitivity: .privateOnly,
                value: "\(priv.met) of \(priv.scheduled)", label: "private-reading days kept", symbolName: "lock.fill"
            ))
        }
        return stats
    }

    private func focusStats(_ events: [AchievementEvent]) -> [WrappedStat] {
        var minutes = 0, sessions = 0
        for case let .focusSessionCompleted(_, value, _) in events.map(\.payload) {
            minutes += value
            sessions += 1
        }
        guard minutes > 0 else { return [] }
        return [WrappedStat(
            id: "focus.time", category: .focus, sensitivity: .publicSafe,
            value: WrappedCopy.duration(minutes: minutes), label: "of focus time",
            detail: sessions > 1 ? "\(sessions) sessions" : nil, symbolName: "timer"
        )]
    }

    private func milestoneStats(
        _ events: [AchievementEvent],
        rewards: [RewardMilestone],
        period: WrappedPeriod,
        isGeneral: (String) -> Bool
    ) -> [WrappedStat] {
        var runs: [Int] = []
        for case let .consistencyMilestoneReached(goalID, streakDays, _) in events.map(\.payload) where isGeneral(goalID) {
            runs.append(streakDays)
        }
        let reached = rewards.filter { period.contains($0.reachedAt) }
        let total = runs.count + reached.count
        guard total > 0 else { return [] }
        let best = runs.max()
        return [WrappedStat(
            id: "milestones.reached", category: .milestones, sensitivity: .publicSafe,
            value: "\(total)", label: total == 1 ? "milestone reached" : "milestones reached",
            detail: best.map { "including a \($0)-day run" }, symbolName: "flag.checkered"
        )]
    }

    private func circleStats(_ input: WrappedInput, events: [AchievementEvent], period: WrappedPeriod) -> [WrappedStat] {
        var stats: [WrappedStat] = []
        let done = input.groupCommitments.filter { $0.completedAt.map(period.contains) ?? false }
        if !done.isEmpty {
            stats.append(WrappedStat(
                id: "circles.groupCommitments", category: .circles, sensitivity: .publicSafe,
                value: "\(done.count)",
                label: done.count == 1 ? "group commitment finished together" : "group commitments finished together",
                symbolName: "person.3.fill"
            ))
        }
        let sent = events.filter {
            if case .encouragementSent = $0.payload {
                true
            } else {
                false
            }
        }.count
        if sent > 0 {
            stats.append(WrappedStat(
                id: "circles.encouragements", category: .circles, sensitivity: .publicSafe,
                value: "\(sent)", label: sent == 1 ? "word of encouragement sent" : "words of encouragement sent",
                symbolName: "heart.text.square.fill"
            ))
        }
        return stats
    }

    private func challengeStats(_ events: [AchievementEvent]) -> [WrappedStat] {
        var joined = 0, completed = 0
        for payload in events.map(\.payload) {
            switch payload {
            case .challengeJoined: joined += 1
            case .challengeCompleted: completed += 1
            default: break
            }
        }
        var stats: [WrappedStat] = []
        if completed > 0 {
            stats.append(WrappedStat(
                id: "challenges.completed", category: .challenges, sensitivity: .publicSafe,
                value: "\(completed)", label: completed == 1 ? "challenge completed" : "challenges completed",
                symbolName: "trophy.fill"
            ))
        }
        if joined > 0 {
            stats.append(WrappedStat(
                id: "challenges.joined", category: .challenges, sensitivity: .publicSafe,
                value: "\(joined)", label: joined == 1 ? "challenge joined" : "challenges joined", symbolName: "figure.walk"
            ))
        }
        return stats
    }

    private func achievementStats(_ unlocks: [AchievementUnlock]) -> [WrappedStat] {
        guard !unlocks.isEmpty else { return [] }
        struct Entry {
            let unlock: AchievementUnlock
            let definition: AchievementDefinition
        }
        let entries = unlocks.compactMap { unlock in
            AchievementCatalog.definition(unlock.achievementID).map { Entry(unlock: unlock, definition: $0) }
        }
        func item(_ entry: Entry) -> WrappedStat.Item {
            WrappedStat.Item(
                id: entry.definition.id.rawValue, title: entry.definition.title,
                artworkID: entry.definition.artworkID, rarity: entry.definition.rarity
            )
        }
        func best(_ list: [Entry]) -> [WrappedStat.Item] {
            list.sorted { ($0.definition.rarity, $1.unlock.unlockedAt) > ($1.definition.rarity, $0.unlock.unlockedAt) }
                .prefix(3).map(item)
        }
        let health = entries.filter(\.definition.healthDerived)
        let hidden = entries.filter { !$0.definition.healthDerived && $0.unlock.visibility == .privateOnly }
        let open = entries.filter { !$0.definition.healthDerived && $0.unlock.visibility != .privateOnly }
        var stats: [WrappedStat] = []
        if !open.isEmpty {
            stats.append(WrappedStat(
                id: "achievements.unlocked", category: .achievements, sensitivity: .publicSafe,
                value: "\(open.count)", label: open.count == 1 ? "achievement unlocked" : "achievements unlocked",
                symbolName: "rosette", items: best(open)
            ))
        }
        if !hidden.isEmpty {
            // The person kept these private in the gallery. They can bring them to a card, but they start off.
            stats.append(WrappedStat(
                id: "achievements.private", category: .achievements, sensitivity: .personal, defaultIncluded: false,
                value: "\(hidden.count)", label: "more kept private", symbolName: "eye.slash.fill", items: best(hidden)
            ))
        }
        if !health.isEmpty {
            stats.append(WrappedStat(
                id: "achievements.health", category: .health, sensitivity: .healthDerived,
                value: "\(health.count)", label: "Health-based achievements", symbolName: "heart.fill", items: best(health)
            ))
        }
        return stats
    }

    private func miloStats(_ events: [AchievementEvent], outfits: [CostumeEntitlement]) -> [WrappedStat] {
        var stats: [WrappedStat] = []
        if !outfits.isEmpty {
            stats.append(WrappedStat(
                id: "milo.outfits", category: .milo, sensitivity: .publicSafe,
                value: "\(outfits.count)", label: outfits.count == 1 ? "new outfit for Milo" : "new outfits for Milo",
                symbolName: "tshirt.fill"
            ))
        }
        let growth = events.filter {
            if case .miloMilestone = $0.payload {
                true
            } else {
                false
            }
        }.count
        if growth > 0 {
            stats.append(WrappedStat(
                id: "milo.growth", category: .milo, sensitivity: .publicSafe,
                value: "\(growth)", label: growth == 1 ? "new thing for Milo's wardrobe" : "new things for Milo's wardrobe",
                symbolName: "sparkles"
            ))
        }
        return stats
    }

    private func comebackStats(_ count: Int) -> [WrappedStat] {
        guard count > 0 else { return [] }
        return [WrappedStat(
            id: "comebacks.count", category: .comebacks, sensitivity: .personal,
            value: "\(count)", label: count == 1 ? "comeback" : "comebacks",
            detail: "Back at it after a pause. That's the hard part.", symbolName: "arrow.uturn.up.circle.fill"
        )]
    }

    private func topCommitmentStats(_ tally: Tally, goals: [Goal]) -> [WrappedStat] {
        let titles = Dictionary(uniqueKeysWithValues: goals.map { ($0.id, $0.title) })
        let top = tally.perGoal.filter { $0.value > 0 }
            .sorted { ($1.value, titles[$1.key] ?? "") < ($0.value, titles[$0.key] ?? "") }
            .prefix(3)
        guard !top.isEmpty else { return [] }
        return [WrappedStat(
            id: "commitments.top", category: .commitments, sensitivity: .personal,
            value: "\(top.count)", label: top.count == 1 ? "most consistent commitment" : "most consistent commitments",
            symbolName: "star.fill",
            items: top.map { WrappedStat.Item(id: $0.key.description, title: "\(titles[$0.key] ?? "A commitment") · \($0.value)×") },
            namesCommitments: true
        )]
    }

    private func healthStats(_ input: WrappedInput, events: [AchievementEvent], period: WrappedPeriod) -> [WrappedStat] {
        var steps = 0.0, distance = 0.0, mindful = 0.0, workouts = 0
        var seen = Set<String>()
        for event in events {
            switch event.payload {
            case let .healthDayTotal(metric, dayKey, value):
                // Each day counts once, at its highest value.
                let key = "\(metric.rawValue)|\(dayKey)"
                guard seen.insert(key).inserted else { continue }
                switch metric {
                case .steps: steps += value
                case .distanceMeters: distance += value
                case .mindfulMinutes: mindful += value
                case .flightsClimbed: break
                }
            case .workoutCompleted: workouts += 1
            default: break
            }
        }
        var stats: [WrappedStat] = []
        // Sleep is a personal-only source and body weight and nutrition stay on the device, so those three can
        // be read by their owner but never put on a card.
        func add(_ id: String, _ value: String, _ label: String, _ symbol: String, sensitivity: WrappedSensitivity = .healthDerived) {
            stats.append(WrappedStat(
                id: id,
                category: .health,
                sensitivity: sensitivity,
                value: value,
                label: label,
                symbolName: symbol
            ))
        }
        if steps > 0 {
            add("health.steps", Int(steps).formatted(), "steps", "figure.walk")
        }
        if distance > 0 {
            add("health.distance", String(format: "%.1f km", distance / 1000), "covered on foot", "map.fill")
        }
        if workouts > 0 {
            add("health.workouts", "\(workouts)", workouts == 1 ? "workout" : "workouts", "figure.run")
        }
        if mindful > 0 {
            add("health.mindful", WrappedCopy.duration(minutes: Int(mindful)), "of mindful time", "leaf.fill")
        }
        if let sleep = input.averageSleepHours, sleep > 0 {
            add("health.sleep", String(format: "%.1f h", sleep), "average sleep", "moon.zzz.fill", sensitivity: .privateOnly)
        }
        let meals = input.mealsLogged.filter(period.contains).count
        if meals > 0 {
            add("health.meals", "\(meals)", "meals logged", "fork.knife", sensitivity: .privateOnly)
        }
        if let change = input.weightChangeKg, change != 0 {
            add("health.weight", String(format: "%+.1f kg", change), "weight change", "scalemass.fill", sensitivity: .privateOnly)
        }
        return stats
    }
}

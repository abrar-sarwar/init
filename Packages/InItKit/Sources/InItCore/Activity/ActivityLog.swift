import Foundation

// A person's own activity, oldest facts first turned into newest lines first.
//
// Every line is built from a record that already exists: a progress entry, a focus session, a meal
// or an earned achievement. Nothing is invented to fill a gap, and a reading that updates in place
// (today's step count) is one line that changes, never a new line per sync.

public struct ActivityLogItem: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case manualCheckIn
        case customEntry
        case healthSync
        case workout
        case focusSession
        case goalCompletion
        case meal
        case milestone

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .manualCheckIn: "Check-ins"
            case .customEntry: "Measurements"
            case .healthSync: "Apple Health"
            case .workout: "Workouts"
            case .focusSession: "Focus sessions"
            case .goalCompletion: "Goals completed"
            case .meal: "Meals"
            case .milestone: "Milestones"
            }
        }

        public var symbolName: String {
            switch self {
            case .manualCheckIn: "checkmark.circle"
            case .customEntry: "pencil.and.list.clipboard"
            case .healthSync: "heart"
            case .workout: "figure.run"
            case .focusSession: "timer"
            case .goalCompletion: "flag.checkered"
            case .meal: "fork.knife"
            case .milestone: "star"
            }
        }
    }

    /// What a line points back to, so it can be opened or corrected.
    public enum Reference: Sendable, Hashable {
        case entry(ProgressEntryID, goal: GoalID)
        case meal(UUID)
        case achievement(AchievementID)
        case goal(GoalID)
    }

    public enum Measure: Sendable, Hashable {
        case count(Double, unit: String)
        case seconds(Double)
        case kilocalories(Double)
        case none
    }

    public let id: String
    public let kind: Kind
    public let timestamp: Date
    public let title: String
    public let measure: Measure
    /// Where the record came from, in plain words: "Checked in by you", "Apple Health", "Focus timer".
    public let provenance: String
    public let category: GoalCategory?
    public let reference: Reference
    /// The person can change or remove the underlying record here.
    public let canCorrect: Bool
}

public enum ActivityLogBuilder {
    public struct Input: Sendable {
        public var goals: [Goal]
        public var entries: [GoalID: [ProgressEntry]]
        public var meals: [NutritionEntry]
        public var achievements: [(achievement: Achievement, earnedAt: Date)]

        public init(
            goals: [Goal] = [],
            entries: [GoalID: [ProgressEntry]] = [:],
            meals: [NutritionEntry] = [],
            achievements: [(achievement: Achievement, earnedAt: Date)] = []
        ) {
            self.goals = goals
            self.entries = entries
            self.meals = meals
            self.achievements = achievements
        }
    }

    public static func items(from input: Input, engine: ProgressionEngine, now: Date) -> [ActivityLogItem] {
        var items: [ActivityLogItem] = []
        for goal in input.goals {
            // One line per record: the same id delivered twice is the same line.
            var unique: [ProgressEntryID: ProgressEntry] = [:]
            for entry in input.entries[goal.id] ?? [] where entry.goalID == goal.id && entry.recordedAt <= now {
                unique[entry.id] = entry
            }
            let entries = unique.values.sorted { $0.recordedAt < $1.recordedAt }
            items += entries.map { item(for: $0, goal: goal) }
            items += completions(of: goal, entries: entries, engine: engine)
        }
        items += input.meals.filter { $0.consumedAt <= now }.map(item(for:))
        items += input.achievements.filter { $0.earnedAt <= now }.map { earned in
            ActivityLogItem(
                id: "achievement|\(earned.achievement.id)",
                kind: .milestone,
                timestamp: earned.earnedAt,
                title: earned.achievement.title,
                measure: .none,
                provenance: "Milestone",
                category: nil,
                reference: .achievement(earned.achievement.id),
                canCorrect: false
            )
        }
        return items.sorted { ($0.timestamp, $0.id) > ($1.timestamp, $1.id) }
    }

    public static func filtered(
        _ items: [ActivityLogItem],
        kinds: Set<ActivityLogItem.Kind> = [],
        categories: Set<GoalCategory> = [],
        in interval: DateInterval? = nil
    ) -> [ActivityLogItem] {
        items.filter { item in
            (kinds.isEmpty || kinds.contains(item.kind))
                && (categories.isEmpty || item.category.map(categories.contains) == true)
                && (interval.map { item.timestamp >= $0.start && item.timestamp < $0.end } ?? true)
        }
    }

    static func item(for entry: ProgressEntry, goal: Goal) -> ActivityLogItem {
        let kind: ActivityLogItem.Kind
        let provenance: String
        switch entry.source {
        case .manual:
            if case .quantity = goal.target.metric {
                kind = .customEntry
            } else {
                kind = .manualCheckIn
            }
            provenance = "Checked in by you"
        case .timer:
            kind = .focusSession
            provenance = "Focus timer"
        case .healthKit:
            let workout = goal.trackingSource == .healthWorkouts || goal.trackingSource == .healthWorkoutMinutes
            kind = workout ? .workout : .healthSync
            provenance = entry.note == "Sample data (development)" ? "Sample data (development)" : "Apple Health"
        case .motion:
            kind = .healthSync
            provenance = "Motion on this device"
        case .location:
            kind = .workout
            provenance = "A visit to a place you saved"
        case let .integration(name):
            kind = .customEntry
            provenance = name
        }
        return ActivityLogItem(
            id: "entry|\(entry.id)",
            kind: kind,
            timestamp: entry.recordedAt,
            title: goal.title,
            measure: measure(entry.value, for: goal),
            provenance: provenance,
            category: goal.category,
            reference: .entry(entry.id, goal: goal.id),
            canCorrect: entry.source == .manual
        )
    }

    static func measure(_ value: Double, for goal: Goal) -> ActivityLogItem.Measure {
        switch goal.target.metric {
        case let .count(unit): .count(value, unit: unit)
        case let .quantity(unit): .count(value, unit: unit)
        case .duration: .seconds(value)
        case .completion: .none
        }
    }

    static func item(for meal: NutritionEntry) -> ActivityLogItem {
        ActivityLogItem(
            id: "meal|\(meal.id.uuidString)",
            kind: .meal,
            timestamp: meal.consumedAt,
            title: meal.name.isEmpty ? meal.meal.title : meal.name,
            measure: meal.energyKilocalories.map { .kilocalories($0) }
                ?? meal.waterMilliliters.map { .count($0, unit: "ml") }
                ?? meal.proteinGrams.map { .count($0, unit: "g protein") } ?? .none,
            provenance: meal.provenance.label,
            category: nil,
            reference: .meal(meal.id),
            canCorrect: meal.provenance.isManual
        )
    }

    /// The moment each period's target was first reached. A period reached once is one line,
    /// however much more is logged after it.
    static func completions(of goal: Goal, entries: [ProgressEntry], engine: ProgressionEngine) -> [ActivityLogItem] {
        let target = goal.target.value
        guard target > 0, !goal.target.isLimit else { return [] }
        var totals: [Date: Double] = [:]
        var reached: Set<Date> = []
        var result: [ActivityLogItem] = []
        for entry in entries where entry.recordedAt >= goal.startDate {
            let period = engine.currentPeriod(for: goal, asOf: entry.recordedAt)
            guard period.contains(entry.recordedAt) else { continue }
            totals[period.start, default: 0] += entry.value * entry.evidence.progressWeight
            guard totals[period.start, default: 0] >= target, reached.insert(period.start).inserted else { continue }
            result.append(ActivityLogItem(
                id: "completion|\(goal.id)|\(Int(period.start.timeIntervalSince1970))",
                kind: .goalCompletion,
                timestamp: entry.recordedAt,
                title: goal.title,
                measure: .none,
                provenance: goal.target.cadence.isRecurring ? "Target reached for the period" : "Goal reached",
                category: goal.category,
                reference: .goal(goal.id),
                canCorrect: false
            ))
        }
        return result
    }
}

import Foundation
import InItCore

/// Turns records the person already made into progress on the health goals they belong to, so
/// nothing has to be logged twice:
///
/// - a weight plan's weekly check-in is done by any weigh-in that week, typed or from Apple Health;
/// - "log what I eat" is done for a day by any meal logged that day;
/// - a hydration goal counts the water logged that day, a glass at a time.
///
/// Every entry it writes has an id derived from the goal and the day or week, so running it again
/// changes nothing, and a weigh-in every morning is still one check-in for the week.
public struct HealthGoalSync: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// How far back meals and water are read.
    static let window: TimeInterval = 60 * 86_400
    /// How far back weights are read from Apple Health.
    static let healthWindow: TimeInterval = 180 * 86_400

    private var me: UserID {
        dependencies.currentUserID
    }

    private var calendar: Calendar {
        dependencies.engine.calendar
    }

    public func sync() async {
        let goals = await ((try? dependencies.goals.goals(ownedBy: me)) ?? []).filter { $0.healthKind != nil }
        guard !goals.isEmpty else { return }
        let now = dependencies.dateProvider.now()
        if goals.contains(where: { $0.healthKind?.isWeightManagement == true }) {
            await importWeights(now: now)
        }
        var meals: [NutritionEntry]?
        for goal in goals {
            guard let kind = goal.healthKind else { continue }
            let desired: [ProgressEntry]
            let marker: String
            switch kind {
            case .loseWeight, .gainWeight, .maintainWeight:
                marker = Self.weighInNote
                desired = await weighIns(for: goal, now: now)
            case .improveNutrition:
                guard goal.target.metric == .completion, goal.target.cadence == .daily else { continue }
                marker = Self.mealNote
                if meals == nil {
                    meals = await recentMeals(now: now)
                }
                desired = mealDays(for: goal, meals: meals ?? [], now: now)
            case .stayHydrated:
                guard case let .quantity(unit) = goal.target.metric, unit == "glasses", goal.target.cadence == .daily else { continue }
                marker = Self.waterNote
                if meals == nil {
                    meals = await recentMeals(now: now)
                }
                desired = waterDays(for: goal, meals: meals ?? [], now: now)
            default:
                continue
            }
            await reconcile(desired, for: goal, marker: marker)
        }
    }

    static let weighInNote = "Weigh-in"
    static let mealNote = "Meal logged"
    static let waterNote = "Water logged"

    /// Reads weights from Apple Health when the person has already connected it. Never asks.
    @discardableResult
    public func importWeights(now: Date) async -> Int? {
        guard await dependencies.healthRecords.profile(for: me)?.importsBodyMeasurements == true,
              let reader = dependencies.bodyMeasurements, await reader.authorization().mayHaveAccess else { return nil }
        let interval = DateInterval(start: now.addingTimeInterval(-Self.healthWindow), end: now.addingTimeInterval(1))
        guard let weights = try? await reader.weights(for: me, in: interval, now: now) else { return nil }
        return await dependencies.healthRecords.importHealthMeasurements(weights, for: me, calendar: calendar, now: now)
    }

    // MARK: What should exist

    private func weekStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// One check-in per week that has a weigh-in, however many there were.
    private func weighIns(for goal: Goal, now: Date) async -> [ProgressEntry] {
        let since = calendar.startOfDay(for: goal.startDate)
        let readings = await dependencies.healthRecords.measurements(for: me).filter { $0.measuredAt >= since && $0.measuredAt <= now }
        let weeks = Dictionary(grouping: readings) { weekStart($0.measuredAt) }
        return weeks.map { week, inWeek in
            let first = inWeek.min { $0.measuredAt < $1.measuredAt }
            let typed = inWeek.contains { $0.provenance.isManual }
            return ProgressEntry(
                id: ProgressEntryID(StableID.uuid("\(goal.id.rawValue.uuidString)|weigh-in|\(Int(week.timeIntervalSince1970))")),
                goalID: goal.id,
                value: 1,
                recordedAt: max(first?.measuredAt ?? week, goal.startDate),
                source: typed ? .manual : .healthKit,
                note: Self.weighInNote
            )
        }
    }

    private func recentMeals(now: Date) async -> [NutritionEntry] {
        let interval = DateInterval(start: now.addingTimeInterval(-Self.window), end: now.addingTimeInterval(1))
        let settings = await dependencies.nutrition.settings(for: me)
        return await dependencies.nutrition.entries(for: me, in: interval)
            .filter { $0.consumedAt <= now && (settings.includesHealthRecords || $0.provenance.isManual) }
    }

    /// A day counts when something eaten was logged on it. A glass of water alone is not a meal.
    private func mealDays(for goal: Goal, meals: [NutritionEntry], now: Date) -> [ProgressEntry] {
        let since = calendar.startOfDay(for: goal.startDate)
        let food = meals.filter { $0.consumedAt >= since && $0.meal != .drink }
        return Dictionary(grouping: food) { calendar.startOfDay(for: $0.consumedAt) }.map { day, inDay in
            ProgressEntry(
                id: ProgressEntryID(StableID.uuid("\(goal.id.rawValue.uuidString)|meal-log|\(Int(day.timeIntervalSince1970))")),
                goalID: goal.id,
                value: 1,
                recordedAt: max(inDay.map(\.consumedAt).min() ?? day, goal.startDate),
                source: .manual,
                note: Self.mealNote
            )
        }
    }

    private func waterDays(for goal: Goal, meals: [NutritionEntry], now: Date) -> [ProgressEntry] {
        let since = calendar.startOfDay(for: goal.startDate)
        let drinks = meals.filter { $0.consumedAt >= since && ($0.waterMilliliters ?? 0) > 0 }
        return Dictionary(grouping: drinks) { calendar.startOfDay(for: $0.consumedAt) }.compactMap { day, inDay in
            let millilitres = inDay.reduce(0) { $0 + ($1.waterMilliliters ?? 0) }
            let glasses = (millilitres / HealthGoalKind.glassMilliliters * 10).rounded() / 10
            guard glasses > 0 else { return nil }
            return ProgressEntry(
                id: ProgressEntryID(StableID.uuid("\(goal.id.rawValue.uuidString)|water|\(Int(day.timeIntervalSince1970))")),
                goalID: goal.id,
                value: glasses,
                recordedAt: max(inDay.map(\.consumedAt).max() ?? day, goal.startDate),
                source: .manual,
                note: Self.waterNote
            )
        }
    }

    // MARK: Writing

    /// Records what is missing or changed, and takes back an entry this type wrote whose record is
    /// gone (a weigh-in or a meal that was deleted). Entries the person made themselves are never touched.
    private func reconcile(_ desired: [ProgressEntry], for goal: Goal, marker: String) async {
        let existing = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in desired where byID[entry.id] != entry {
            try? await dependencies.goals.record(entry)
        }
        guard let maintenance = dependencies.goalMaintenance else { return }
        let wanted = Set(desired.map(\.id))
        for stale in existing where stale.note == marker && !wanted.contains(stale.id) && Self.isDerived(stale, goal: goal) {
            await maintenance.deleteEntry(id: stale.id)
        }
    }

    /// Whether an entry is one this type wrote: its id is the stable one for its week or day.
    private static func isDerived(_ entry: ProgressEntry, goal: Goal) -> Bool {
        // Derived ids are version-5 style; a check-in the person tapped has a random (version 4) id.
        let bytes = entry.id.rawValue.uuid
        return bytes.6 >> 4 == 5
    }
}

import Foundation
import InItCore

/// What one dashboard module shows right now, worked out from the real stores.
///
/// A module never guesses. Where there is no reading it says so ("No reading yet today") rather
/// than showing a zero, and where its source isn't connected or isn't set up it says what to do.
public struct DashboardModuleState: Identifiable, Sendable, Hashable {
    public enum Status: Sendable, Hashable {
        /// A real value is on show.
        case value
        /// Connected and set up, but nothing has been recorded for the period.
        case noData
        /// Apple Health hasn't been connected for this reading.
        case needsConnection
        /// Something has to be chosen first (a target, a goal).
        case needsSetup
        /// This device or build can't supply it.
        case unavailable
    }

    /// Where a tap on the module leads.
    public enum Destination: Sendable, Hashable {
        case goal(GoalID)
        case nutrition
        case trackingSettings
        case activityLog
        case weight
        case none
    }

    public let module: DashboardModule
    public let title: String
    public let symbolName: String
    /// The big line: "6,412", "1,050", "No reading yet".
    public let headline: String
    /// What the headline counts: "steps", "kcal left". Empty when the headline is a sentence.
    public let unit: String
    /// The small line under it.
    public let detail: String
    /// 0...1 toward a target, when there is one.
    public let progress: Double?
    public let status: Status
    public let destination: Destination
    /// Labelled sample readings (development builds only).
    public let isSample: Bool

    public var id: String {
        module.id
    }
}

public struct DashboardService: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    private var calendar: Calendar {
        dependencies.engine.calendar
    }

    // MARK: Which modules

    public func context(goals: [Goal]) async -> DashboardContext {
        let interests = await (try? dependencies.profiles.profile(for: me))?.interests ?? []
        let mine = Set(goals.map(\.id))
        let sessions = await dependencies.tracking.store.focusSessions(goalID: nil)
        // Real Health access only: sample data in development doesn't count as the person connecting it.
        let steps = await TrackingCoordinator(dependencies: dependencies).status(for: .healthSteps)
        return await DashboardContext(
            goals: goals,
            interests: interests,
            usesNutrition: dependencies.nutrition.isInUse(by: me),
            hasFocusSessions: sessions.contains { $0.outcome == .logged && mine.contains($0.goalID) },
            readsDailySteps: steps.map { $0.isActive && !$0.usingSampleData } ?? false
        )
    }

    /// The modules to show: the person's own arrangement, or the ones their goals call for.
    public func modules(goals: [Goal]) async -> [DashboardModule] {
        await DashboardPlanner.resolved(dependencies.dashboards.configuration(for: me), context: context(goals: goals))
    }

    public func available(goals: [Goal]) async -> [DashboardModule] {
        await DashboardPlanner.available(for: context(goals: goals))
    }

    public func suggested(goals: [Goal]) async -> [DashboardModule] {
        await DashboardPlanner.suggested(for: context(goals: goals))
    }

    /// The account's saved arrangement, or the default one.
    public func configuration() async -> DashboardConfiguration {
        await dependencies.dashboards.configuration(for: me) ?? DashboardConfiguration()
    }

    /// Saves the tiles arranged in Edit Dashboard, keeping the rest of Today's layout. From here on
    /// the tiles are the person's own.
    public func save(_ modules: [DashboardModule]) async {
        var configuration = await configuration()
        configuration.modules = modules
        configuration.isCustomized = true
        await save(configuration)
    }

    /// Saves a whole layout: tiles, sections and goals put first.
    public func save(_ configuration: DashboardConfiguration) async {
        var configuration = configuration
        var unique: [DashboardModule] = []
        for module in configuration.modules where !unique.contains(module) {
            unique.append(module)
        }
        configuration.modules = configuration.isCustomized ? unique : []
        var goals: [GoalID] = []
        for goal in configuration.priorityGoals where !goals.contains(goal) {
            goals.append(goal)
        }
        configuration.priorityGoals = goals
        await dependencies.dashboards.save(configuration, for: me)
    }

    /// Back to the default layout: tiles that follow the person's goals, sections in their usual order.
    public func resetToSuggested() async {
        await dependencies.dashboards.save(DashboardConfiguration(), for: me)
    }

    // MARK: What they show

    public func states(for modules: [DashboardModule], items: [GoalProgressItem]) async -> [DashboardModuleState] {
        let now = dependencies.dateProvider.now()
        var result: [DashboardModuleState] = []
        var nutritionDay: NutritionDay?
        for module in modules {
            switch module.kind {
            case .steps, .workouts, .exerciseDuration, .walkingDistance, .sleep, .activeEnergy:
                await result.append(health(module, items: items, now: now))
            case .nutrition, .caloriesRemaining, .protein, .water:
                if nutritionDay == nil {
                    nutritionDay = await today(now)
                }
                if let nutritionDay {
                    result.append(nutrition(module, day: nutritionDay))
                }
            case .focusTime, .studySessions:
                await result.append(focus(module, items: items, now: now))
            case .reading:
                result.append(goals(module, items.filter { $0.goal.category == .reading }, empty: "Add a reading goal to follow it here."))
            case .projectMilestones:
                result.append(projects(module, items: items))
            case .weightTrend:
                await result.append(weight(module, now: now))
            case .customMeasurement:
                result.append(measurement(module, items: items))
            }
        }
        return result
    }

    private func state(
        _ module: DashboardModule,
        title: String? = nil,
        headline: String,
        unit: String = "",
        detail: String,
        progress: Double? = nil,
        status: DashboardModuleState.Status,
        destination: DashboardModuleState.Destination = .none,
        isSample: Bool = false
    ) -> DashboardModuleState {
        DashboardModuleState(
            module: module,
            title: title ?? module.kind.title,
            symbolName: module.kind.symbolName,
            headline: headline,
            unit: unit,
            detail: detail,
            progress: progress,
            status: status,
            destination: destination,
            isSample: isSample
        )
    }

    private func startOfDay(_ now: Date) -> DateInterval {
        let start = calendar.startOfDay(for: now)
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
    }

    // MARK: Apple Health

    private func health(_ module: DashboardModule, items: [GoalProgressItem], now: Date) async -> DashboardModuleState {
        guard let source = module.kind.healthSource else {
            return state(module, headline: "Unavailable", detail: "This reading isn't available.", status: .unavailable)
        }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        guard let status = await coordinator.status(for: source) else {
            return state(module, headline: "Unavailable", detail: "This reading isn't available in this build.", status: .unavailable)
        }
        if case let .unsupported(reason) = status.availability, !status.usingSampleData {
            return state(module, headline: "Unavailable", detail: reason, status: .unavailable)
        }
        guard status.isActive else {
            let detail = if case let .unavailable(reason) = status.authorization {
                reason
            } else {
                "Connect Apple Health to see this here."
            }
            return state(
                module, headline: "Not connected", detail: detail,
                status: status.authorization.canAsk || status.authorization == .denied ? .needsConnection : .unavailable,
                destination: .trackingSettings
            )
        }
        let day = startOfDay(now)
        let readings = await dependencies.tracking.store.events(source: source).filter { event in
            event.isSample == status.usingSampleData && event.healthOwnerID == me
                && event.timestamp >= day.start && event.timestamp < day.end && event.timestamp <= now
        }
        let linked = items.first { $0.goal.trackingSource == source }
        let destination: DashboardModuleState.Destination = linked.map { .goal($0.goal.id) } ?? .trackingSettings
        guard !readings.isEmpty else {
            // Connected, but Health has nothing for today. That is not the same as none.
            return state(
                module, headline: "No reading yet",
                detail: status.usingSampleData ? "Sample data (development)" : "Nothing from Apple Health for today so far.",
                status: .noData, destination: destination, isSample: status.usingSampleData
            )
        }
        let total = readings.reduce(0) { $0 + $1.measurement }
        let (headline, unit) = Self.format(total, for: module.kind)
        var detail = "Today, from Apple Health"
        if let linked {
            detail = "of \(ProgressFormatter.target(linked.goal))"
        }
        if status.usingSampleData {
            detail = "Sample data (development)"
        }
        return state(
            module, headline: headline, unit: unit, detail: detail,
            progress: linked.map { min(1, $0.snapshot.rawRatio) }, status: .value, destination: destination,
            isSample: status.usingSampleData
        )
    }

    static func format(_ value: Double, for kind: DashboardModuleKind) -> (String, String) {
        switch kind {
        case .steps: (value.formatted(.number.precision(.fractionLength(0))), "steps")
        case .workouts: (value.formatted(.number.precision(.fractionLength(0))), value == 1 ? "workout" : "workouts")
        case .exerciseDuration: (duration(value), "")
        case .walkingDistance: ((value / 1000).formatted(.number.precision(.fractionLength(1))), "km")
        case .sleep: (duration(value), "")
        case .activeEnergy: (value.formatted(.number.precision(.fractionLength(0))), "kcal")
        default: (value.formatted(.number.precision(.fractionLength(0 ... 1))), "")
        }
    }

    /// "7h 20m", "45m".
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    // MARK: Nutrition

    private func today(_ now: Date) async -> NutritionDay {
        let day = startOfDay(now)
        let entries = await dependencies.nutrition.entries(for: me, in: day)
        return await NutritionLedger.day(
            containing: now,
            entries: entries,
            target: dependencies.nutrition.target(for: me),
            calendar: calendar
        )
    }

    private func nutrition(_ module: DashboardModule, day: NutritionDay) -> DashboardModuleState {
        func whole(_ value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(0)))
        }
        switch module.kind {
        case .caloriesRemaining:
            guard let target = day.target?.energyKilocalories else {
                return state(
                    module,
                    headline: "Set a target",
                    detail: "Choose a daily calorie target to see what's left.",
                    status: .needsSetup,
                    destination: .nutrition
                )
            }
            guard let remaining = day.energyRemaining else {
                return state(
                    module, headline: "Nothing logged", detail: "Target \(whole(target)) kcal. Log a meal to see what's left.",
                    status: .noData,
                    destination: .nutrition
                )
            }
            let consumed = day.energyConsumed ?? 0
            return state(
                module, headline: whole(abs(remaining)), unit: remaining >= 0 ? "kcal left" : "kcal over",
                detail: "\(whole(consumed)) of \(whole(target)) kcal logged", progress: target > 0 ? min(1, consumed / target) : nil,
                status: .value,
                destination: .nutrition
            )
        case .protein, .water:
            let isProtein = module.kind == .protein
            let value = isProtein ? day.protein : day.water
            let target = isProtein ? day.target?.proteinGrams : day.target?.waterMilliliters
            let unit = isProtein ? "g" : "ml"
            guard let value else {
                return state(
                    module, headline: "Nothing logged",
                    detail: target.map { "Target \(whole($0)) \(unit)" } ?? "Log it with a meal or a drink.",
                    status: .noData, destination: .nutrition
                )
            }
            return state(
                module, headline: whole(value), unit: unit, detail: target.map { "of \(whole($0)) \(unit) today" } ?? "Today",
                progress: target.flatMap { $0 > 0 ? min(1, value / $0) : nil }, status: .value, destination: .nutrition
            )
        default:
            guard !day.entries.isEmpty else {
                return state(
                    module,
                    headline: "Nothing logged",
                    detail: "Log a meal when you have one.",
                    status: .noData,
                    destination: .nutrition
                )
            }
            let count = day.entries.count
            return state(
                module, headline: "\(count)", unit: count == 1 ? "record" : "records",
                detail: day.energyConsumed.map { "\(whole($0)) kcal logged today" } ?? "Today", status: .value, destination: .nutrition
            )
        }
    }

    // MARK: Focus and study

    private func focus(_ module: DashboardModule, items: [GoalProgressItem], now: Date) async -> DashboardModuleState {
        let goals = Dictionary(items.map { ($0.goal.id, $0.goal) }, uniquingKeysWith: { first, _ in first })
        let sessions = await dependencies.tracking.store.focusSessions(goalID: nil)
            .filter { $0.outcome == .logged && goals[$0.goalID] != nil && $0.endedAt <= now }
        if module.kind == .focusTime {
            let day = startOfDay(now)
            let today = sessions.filter { $0.endedAt >= day.start }
            guard !today.isEmpty else {
                return state(
                    module,
                    headline: "No focus time yet",
                    detail: "Start the timer from a goal measured in minutes.",
                    status: .noData,
                    destination: .activityLog
                )
            }
            let seconds = today.reduce(0) { $0 + $1.seconds }
            return state(
                module, headline: Self.duration(seconds), detail: "\(today.count) \(today.count == 1 ? "session" : "sessions") today",
                status: .value,
                destination: .activityLog
            )
        }
        let week = calendar.dateInterval(of: .weekOfYear, for: now) ?? startOfDay(now)
        let study = sessions.filter { session in
            session.endedAt >= week.start && goals[session.goalID].map { DashboardPlanner.learningCategories.contains($0.category) } == true
        }
        guard !study.isEmpty else {
            let hasGoal = goals.values.contains { DashboardPlanner.learningCategories.contains($0.category) }
            return state(
                module, headline: "None yet this week",
                detail: hasGoal ? "Run the focus timer on a learning goal." : "Add a learning goal to count sessions here.",
                status: hasGoal ? .noData : .needsSetup, destination: .activityLog
            )
        }
        return state(
            module, headline: "\(study.count)", unit: study.count == 1 ? "session" : "sessions",
            detail: "\(Self.duration(study.reduce(0) { $0 + $1.seconds })) this week", status: .value, destination: .activityLog
        )
    }

    // MARK: Weight

    /// The latest weight the person recorded and how it moved over the last 30 days. Neutral words:
    /// a change is a change, never praise or blame.
    private func weight(_ module: DashboardModule, now: Date) async -> DashboardModuleState {
        let readings = await dependencies.healthRecords.measurements(for: me)
            .filter { $0.measuredAt <= now }
            .sorted { $0.measuredAt < $1.measuredAt }
        guard let latest = readings.last else {
            return state(
                module,
                headline: "No weight yet",
                detail: "Record one to follow the trend here.",
                status: .noData,
                destination: .weight
            )
        }
        let unit = await (dependencies.healthRecords.profile(for: me) ?? HealthProfile()).weightUnit
        let since = calendar.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86_400)
        let detail: String
        if let first = readings.first(where: { $0.measuredAt >= since }), first.id != latest.id {
            let change = unit.value(fromKilograms: latest.kilograms) - unit.value(fromKilograms: first.kilograms)
            let amount = abs(change).formatted(.number.precision(.fractionLength(1)))
            detail = abs(change) < 0.05 ? "Steady over 30 days" : "\(change > 0 ? "Up" : "Down") \(amount) \(unit.symbol) in 30 days"
        } else {
            detail = "Last recorded \(latest.measuredAt.formatted(.dateTime.day().month(.abbreviated)))"
        }
        return state(
            module, headline: unit.number(kilograms: latest.kilograms),
            unit: unit.symbol, detail: detail, status: .value, destination: .weight
        )
    }

    // MARK: Goals

    private func goals(_ module: DashboardModule, _ matching: [GoalProgressItem], empty: String) -> DashboardModuleState {
        guard let first = matching.first else {
            return state(module, headline: "No goal yet", detail: empty, status: .needsSetup)
        }
        let done = matching.filter(\.snapshot.isComplete).count
        let detail = matching.count == 1 ? "\(first.goal.title) · \(ProgressFormatter.cadence(first.goal.target.cadence).lowercased())"
            : "\(done) of \(matching.count) reading goals done"
        return state(
            module, headline: ProgressFormatter.summary(first.snapshot, metric: first.goal.target.metric), detail: detail,
            progress: first.snapshot.completionFraction, status: first.snapshot.entryCount == 0 ? .noData : .value,
            destination: .goal(first.goal.id)
        )
    }

    private func projects(_ module: DashboardModule, items: [GoalProgressItem]) -> DashboardModuleState {
        let projects = items.filter { DashboardPlanner.projectCategories.contains($0.goal.category) && !$0.goal.target.cadence.isRecurring }
        guard let next = projects.first(where: { !$0.snapshot.isComplete }) ?? projects.first else {
            return state(
                module,
                headline: "No project yet",
                detail: "Add a one-time target for a project to follow it here.",
                status: .needsSetup
            )
        }
        let done = projects.filter(\.snapshot.isComplete).count
        return state(
            module, headline: "\(done) of \(projects.count)", unit: "reached",
            detail: "\(next.goal.title): \(Int((next.snapshot.completionFraction * 100).rounded()))%",
            progress: next.snapshot.completionFraction,
            status: .value, destination: .goal(next.goal.id)
        )
    }

    private func measurement(_ module: DashboardModule, items: [GoalProgressItem]) -> DashboardModuleState {
        guard let item = items.first(where: { $0.goal.id == module.goalID }) else {
            return state(module, headline: "Goal removed", detail: "Take this module off in Edit Dashboard.", status: .needsSetup)
        }
        return state(
            module, title: item.goal.title, headline: ProgressFormatter.summary(item.snapshot, metric: item.goal.target.metric),
            detail: ProgressFormatter.cadence(item.goal.target.cadence), progress: item.snapshot.completionFraction,
            status: item.snapshot.entryCount == 0 ? .noData : .value, destination: .goal(item.goal.id)
        )
    }
}

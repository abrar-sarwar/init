import Foundation

// The Today dashboard's modules: which exist, which a person has chosen, and which make sense to
// offer them. What each module *shows* is worked out in the feature layer from real repositories;
// this file only decides what belongs on the screen.

public enum DashboardModuleKind: String, Sendable, Codable, CaseIterable, Identifiable {
    case steps
    case workouts
    case exerciseDuration
    case walkingDistance
    case sleep
    case activeEnergy
    case nutrition
    case caloriesRemaining
    case protein
    case water
    case focusTime
    case studySessions
    case reading
    case projectMilestones
    /// One goal's own measurement. Carries the goal's id.
    case customMeasurement

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .steps: "Steps"
        case .workouts: "Workouts"
        case .exerciseDuration: "Exercise time"
        case .walkingDistance: "Walking distance"
        case .sleep: "Sleep"
        case .activeEnergy: "Active energy"
        case .nutrition: "Meals"
        case .caloriesRemaining: "Calories remaining"
        case .protein: "Protein"
        case .water: "Water"
        case .focusTime: "Focus time"
        case .studySessions: "Study sessions"
        case .reading: "Reading"
        case .projectMilestones: "Project milestones"
        case .customMeasurement: "Goal measurement"
        }
    }

    public var symbolName: String {
        switch self {
        case .steps: "figure.walk"
        case .workouts: "figure.run"
        case .exerciseDuration: "stopwatch"
        case .walkingDistance: "point.topleft.down.to.point.bottomright.curvepath"
        case .sleep: "bed.double"
        case .activeEnergy: "flame.fill"
        case .nutrition: "fork.knife"
        case .caloriesRemaining: "flame"
        case .protein: "bolt"
        case .water: "drop"
        case .focusTime: "timer"
        case .studySessions: "book"
        case .reading: "books.vertical"
        case .projectMilestones: "flag.checkered"
        case .customMeasurement: "chart.bar"
        }
    }

    /// What the module reads from, in words for the Edit Dashboard screen.
    public var sourceDescription: String {
        switch self {
        case .steps, .workouts, .exerciseDuration, .walkingDistance, .sleep, .activeEnergy:
            "From Apple Health, once you connect it."
        case .nutrition, .caloriesRemaining, .protein, .water:
            "From the meals and drinks you log."
        case .focusTime: "From the focus timer."
        case .studySessions: "Focus sessions on your learning goals."
        case .reading: "From your reading goals."
        case .projectMilestones: "From your project goals."
        case .customMeasurement: "From one of your goals."
        }
    }

    /// The Apple Health reading behind the module, if it has one.
    public var healthSource: TrackingSourceID? {
        switch self {
        case .steps: .healthSteps
        case .workouts: .healthWorkouts
        case .exerciseDuration: .healthWorkoutMinutes
        case .walkingDistance: .healthDistance
        case .sleep: .healthSleep
        case .activeEnergy: .healthActiveEnergy
        default: nil
        }
    }

    public var isNutrition: Bool {
        [.nutrition, .caloriesRemaining, .protein, .water].contains(self)
    }
}

public struct DashboardModule: Identifiable, Sendable, Codable, Hashable {
    public var kind: DashboardModuleKind
    /// Only for `.customMeasurement`.
    public var goalID: GoalID?

    public init(_ kind: DashboardModuleKind, goalID: GoalID? = nil) {
        self.kind = kind
        self.goalID = kind == .customMeasurement ? goalID : nil
    }

    public var id: String {
        goalID.map { "\(kind.rawValue)|\($0)" } ?? kind.rawValue
    }
}

public struct DashboardConfiguration: Sendable, Codable, Hashable {
    public var modules: [DashboardModule]
    /// False until the person edits the dashboard. Until then it follows their goals as they change.
    public var isCustomized: Bool

    public init(modules: [DashboardModule] = [], isCustomized: Bool = false) {
        self.modules = modules
        self.isCustomized = isCustomized
    }
}

/// What the planner needs to know about a person. Counts and flags only.
public struct DashboardContext: Sendable, Hashable {
    public var goals: [Goal]
    public var interests: [GoalCategory]
    /// The person has set a nutrition target or logged a meal.
    public var usesNutrition: Bool
    public var hasFocusSessions: Bool
    /// The person connected Apple Health and steps can be read: today's steps are shown without a goal.
    public var readsDailySteps: Bool

    public init(
        goals: [Goal], interests: [GoalCategory] = [], usesNutrition: Bool = false, hasFocusSessions: Bool = false,
        readsDailySteps: Bool = false
    ) {
        self.goals = goals
        self.interests = interests
        self.usesNutrition = usesNutrition
        self.hasFocusSessions = hasFocusSessions
        self.readsDailySteps = readsDailySteps
    }
}

public enum DashboardPlanner {
    /// Categories whose focus sessions count as study.
    public static let learningCategories: Set<GoalCategory> = [.education, .programming, .technology, .career]
    /// Categories whose one-time targets count as project milestones.
    public static let projectCategories: Set<GoalCategory> = [.personalProjects, .programming, .creative]
    static var learning: Set<GoalCategory> {
        learningCategories
    }

    static var projects: Set<GoalCategory> {
        projectCategories
    }

    /// The modules shown before the person has arranged anything: only ones their goals back, plus
    /// today's steps once they have connected Apple Health (connecting it is the asking). Nobody is
    /// shown any other health or nutrition tile they did not ask for.
    public static func suggested(for context: DashboardContext) -> [DashboardModule] {
        // The same goals always give the same dashboard, whatever order a store hands them over in.
        let goals = context.goals.filter { !$0.isArchived }.sorted { ($0.createdAt, $0.title) < ($1.createdAt, $1.title) }
        var result: [DashboardModule] = []
        func add(_ kind: DashboardModuleKind, goalID: GoalID? = nil) {
            let module = DashboardModule(kind, goalID: goalID)
            if !result.contains(module) {
                result.append(module)
            }
        }
        var covered: Set<GoalID> = []
        var healthKinds: Set<DashboardModuleKind> = []
        for goal in goals {
            guard goal.tracking == .automaticWhenAuthorized else { continue }
            let source = goal.trackingSource ?? (StepGoal.isTrackable(goal) ? .healthSteps : nil)
            guard let source, let kind = DashboardModuleKind.allCases.first(where: { $0.healthSource == source }) else { continue }
            healthKinds.insert(kind)
            covered.insert(goal.id)
        }
        if context.readsDailySteps {
            healthKinds.insert(.steps)
        }
        DashboardModuleKind.allCases.filter(healthKinds.contains).forEach { add($0) }
        if context.usesNutrition {
            add(.caloriesRemaining)
            add(.nutrition)
        }
        if context.hasFocusSessions || goals.contains(where: { $0.trackingSource == .focusTimer }) {
            add(.focusTime)
        }
        if goals.contains(where: { learning.contains($0.category) && $0.target.metric == .duration }) {
            add(.studySessions)
        }
        if goals.contains(where: { $0.category == .reading }) {
            add(.reading)
            goals.filter { $0.category == .reading }.forEach { covered.insert($0.id) }
        }
        if goals.contains(where: { projects.contains($0.category) && !$0.target.cadence.isRecurring }) {
            add(.projectMilestones)
            goals.filter { projects.contains($0.category) && !$0.target.cadence.isRecurring }.forEach { covered.insert($0.id) }
        }
        // A goal counted in its own unit gets its own tile, a few at most.
        for goal in goals where !covered.contains(goal.id) {
            guard case .quantity = goal.target.metric, result.filter({ $0.kind == .customMeasurement }).count < 2 else { continue }
            add(.customMeasurement, goalID: goal.id)
        }
        return result
    }

    /// Everything that can be added in Edit Dashboard, most relevant first. Health and nutrition
    /// modules are offered to anyone, but only ever shown once chosen.
    public static func available(for context: DashboardContext) -> [DashboardModule] {
        let suggested = suggested(for: context)
        var result = suggested
        let interests = Set(context.interests).union(context.goals.filter { !$0.isArchived }.map(\.category))
        func relevance(_ kind: DashboardModuleKind) -> Int {
            switch kind {
            case .steps, .workouts, .exerciseDuration, .walkingDistance, .activeEnergy:
                interests.isDisjoint(with: [.fitness, .sports]) ? 2 : 0
            case .sleep: interests.isDisjoint(with: [.sleep, .wellness, .recovery]) ? 2 : 0
            case .nutrition, .caloriesRemaining, .protein, .water:
                context.usesNutrition || !interests.isDisjoint(with: [.fitness, .sports, .wellness]) ? 1 : 2
            case .focusTime: 1
            case .studySessions: interests.isDisjoint(with: learning) ? 2 : 0
            case .reading: interests.contains(.reading) ? 0 : 2
            case .projectMilestones: interests.isDisjoint(with: projects) ? 2 : 0
            case .customMeasurement: 1
            }
        }
        let general = DashboardModuleKind.allCases.filter { $0 != .customMeasurement }
            .sorted { (relevance($0), $0.title) < (relevance($1), $1.title) }
            .map { DashboardModule($0) }
        for module in general where !result.contains(module) {
            result.append(module)
        }
        for goal in context.goals where !goal.isArchived {
            let module = DashboardModule(.customMeasurement, goalID: goal.id)
            if !result.contains(module) {
                result.append(module)
            }
        }
        return result
    }

    /// What to show now: the person's own arrangement once they have made one (minus tiles for goals
    /// that no longer exist), otherwise the suggestion.
    public static func resolved(_ configuration: DashboardConfiguration?, context: DashboardContext) -> [DashboardModule] {
        guard let configuration, configuration.isCustomized else { return suggested(for: context) }
        let live = Set(context.goals.filter { !$0.isArchived }.map(\.id))
        return configuration.modules.filter { module in
            module.kind != .customMeasurement || module.goalID.map(live.contains) == true
        }
    }
}

/// Dashboard arrangements, one per account.
public protocol DashboardStoring: Sendable {
    func configuration(for user: UserID) async -> DashboardConfiguration?
    func save(_ configuration: DashboardConfiguration, for user: UserID) async
}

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
    /// The person's recorded weight and how it has moved. Never suggested: only shown once chosen.
    case weightTrend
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
        case .weightTrend: "Weight trend"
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
        case .weightTrend: "scalemass"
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
        case .weightTrend: "From the weights you record. Shown only if you add it."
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

/// The parts of Today below Milo, the week and the quick actions, which a person may reorder and
/// (all but their own commitments) hide. The top of Today never moves, so it always opens the same way.
public enum TodaySection: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Today's commitments and what is done. Always shown.
    case commitments
    /// The tiles chosen in Edit Dashboard.
    case dashboard
    /// A friend working toward something like one of your goals.
    case friendMatches
    /// Challenges with friends. Invitations waiting for an answer stay even when this is hidden.
    case challenges
    /// Your part in your circles. Circle commitments waiting on you stay even when this is hidden.
    case circles
    /// The latest lines of your log.
    case recentActivity
    /// The link to the week's recap.
    case weeklyRecap
    /// The challenges you joined. Last, where Today has always had them.
    case yourChallenges

    public var id: String {
        rawValue
    }

    /// Top to bottom, for anyone who hasn't arranged Today.
    public static let defaultOrder: [TodaySection] = allCases

    /// Off until the person turns them on in Edit Today: both look back, and both are also on other screens.
    public static let defaultHidden: Set<TodaySection> = [.recentActivity, .weeklyRecap]

    public var title: String {
        switch self {
        case .commitments: "Today's commitments"
        case .dashboard: "Dashboard tiles"
        case .friendMatches: "Friends with similar goals"
        case .challenges: "Challenges with friends"
        case .circles: "Circle progress"
        case .recentActivity: "Recent activity"
        case .weeklyRecap: "Weekly recap"
        case .yourChallenges: "Your challenges"
        }
    }

    public var symbolName: String {
        switch self {
        case .commitments: "checklist"
        case .dashboard: "square.grid.2x2"
        case .friendMatches: "person.2"
        case .challenges: "flag.2.crossed"
        case .circles: "circle.hexagongrid"
        case .recentActivity: "clock.arrow.circlepath"
        case .weeklyRecap: "leaf"
        case .yourChallenges: "trophy"
        }
    }

    /// Whether the person may hide it. What they committed to today is the point of the screen.
    public var isHideable: Bool {
        self != .commitments
    }
}

public struct DashboardConfiguration: Sendable, Codable, Hashable {
    public var modules: [DashboardModule]
    /// False until the person edits the tiles. Until then they follow their goals as they change.
    public var isCustomized: Bool
    /// The order of Today's sections as the person left it. Read it through `sections`.
    public var sectionOrder: [TodaySection]
    public var hiddenSections: Set<TodaySection>
    /// Goals the person wants first on Today, ahead of the rest.
    public var priorityGoals: [GoalID]

    public init(
        modules: [DashboardModule] = [],
        isCustomized: Bool = false,
        sectionOrder: [TodaySection] = TodaySection.defaultOrder,
        hiddenSections: Set<TodaySection> = TodaySection.defaultHidden,
        priorityGoals: [GoalID] = []
    ) {
        self.modules = modules
        self.isCustomized = isCustomized
        self.sectionOrder = sectionOrder
        self.hiddenSections = hiddenSections.filter(\.isHideable)
        self.priorityGoals = priorityGoals
    }

    /// Every section once, in the person's order. One they have never placed (new in a later
    /// version) goes where the default puts it relative to the ones before it.
    public var sections: [TodaySection] {
        var result: [TodaySection] = []
        for section in sectionOrder where !result.contains(section) {
            result.append(section)
        }
        for (index, section) in TodaySection.defaultOrder.enumerated() where !result.contains(section) {
            let before = TodaySection.defaultOrder[..<index].last(where: result.contains)
            let position = before.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            result.insert(section, at: position)
        }
        return result
    }

    public func isVisible(_ section: TodaySection) -> Bool {
        !section.isHideable || !hiddenSections.contains(section)
    }

    /// Today's layout is the one everybody starts with: nothing moved, hidden or put first.
    public var hasDefaultLayout: Bool {
        sections == TodaySection.defaultOrder && hiddenSections == TodaySection.defaultHidden && priorityGoals.isEmpty
    }

    /// The same items with the person's chosen goals first, each group keeping its order.
    public func prioritized<Item>(_ items: [Item], goalID: (Item) -> GoalID) -> [Item] {
        guard !priorityGoals.isEmpty else { return items }
        let chosen = Set(priorityGoals)
        return items.filter { chosen.contains(goalID($0)) } + items.filter { !chosen.contains(goalID($0)) }
    }

    private enum CodingKeys: String, CodingKey {
        case modules
        case isCustomized
        case sectionOrder
        case hiddenSections
        case priorityGoals
    }

    /// Arrangements saved by earlier versions (tiles only) still load, and a tile, section or goal this
    /// version can't read is skipped rather than losing the whole arrangement. A field of the wrong
    /// shape falls back to its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func list<Value: Decodable>(_: Value.Type, _ key: CodingKeys) -> [Value]? {
            ((try? container.decodeIfPresent([Lossy<Value>].self, forKey: key)) ?? nil)?.compactMap(\.value)
        }
        self.init(
            modules: list(DashboardModule.self, .modules) ?? [],
            isCustomized: ((try? container.decodeIfPresent(Bool.self, forKey: .isCustomized)) ?? nil) ?? false,
            sectionOrder: list(TodaySection.self, .sectionOrder) ?? TodaySection.defaultOrder,
            hiddenSections: Set(list(TodaySection.self, .hiddenSections) ?? []),
            priorityGoals: list(GoalID.self, .priorityGoals) ?? []
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(modules, forKey: .modules)
        try container.encode(isCustomized, forKey: .isCustomized)
        try container.encode(sectionOrder, forKey: .sectionOrder)
        try container.encode(hiddenSections.sorted { $0.rawValue < $1.rawValue }, forKey: .hiddenSections)
        try container.encode(priorityGoals, forKey: .priorityGoals)
    }

    /// One element that may not decode.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) throws {
            value = try? decoder.singleValueContainer().decode(Value.self)
        }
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
            case .weightTrend: context.goals.contains { !$0.isArchived && $0.healthKind?.isWeightManagement == true } ? 1 : 2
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

    /// The list after a drag in Edit Dashboard: `List.onMove`'s offsets, without needing SwiftUI.
    public static func moving<Element: Equatable>(_ list: [Element], from source: IndexSet, to destination: Int) -> [Element] {
        let moving = source.sorted().compactMap { list.indices.contains($0) ? list[$0] : nil }
        guard !moving.isEmpty else { return list }
        let before = list[..<min(max(destination, 0), list.count)].filter { !moving.contains($0) }.count
        var result = list.filter { !moving.contains($0) }
        result.insert(contentsOf: moving, at: min(before, result.count))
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

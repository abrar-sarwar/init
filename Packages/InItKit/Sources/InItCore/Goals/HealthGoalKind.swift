import Foundation

/// A health or fitness ambition with its own setup, rather than the general goal form.
///
/// The kind decides which questions are asked, which commitments are offered and which of Milo's
/// outfits the goal counts toward. It never decides an outcome: no kind is "met" by a body
/// measurement, and none of them is ever a score.
public enum HealthGoalKind: String, Sendable, Codable, CaseIterable, Identifiable {
    case loseWeight
    case gainWeight
    case maintainWeight
    case buildMuscle
    case improveStrength
    case exerciseConsistently
    case increaseSteps
    case improveEndurance
    case improveSleep
    case improveNutrition
    case stayHydrated

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .loseWeight: "Lose weight"
        case .gainWeight: "Gain weight"
        case .maintainWeight: "Maintain weight"
        case .buildMuscle: "Build muscle"
        case .improveStrength: "Improve strength"
        case .exerciseConsistently: "Exercise consistently"
        case .increaseSteps: "Increase daily steps"
        case .improveEndurance: "Improve endurance"
        case .improveSleep: "Improve sleep"
        case .improveNutrition: "Improve nutrition"
        case .stayHydrated: "Stay hydrated"
        }
    }

    /// One line for the picker: what setting this up involves.
    public var blurb: String {
        switch self {
        case .loseWeight, .gainWeight: "A target you choose, gentle check-ins and habits that support it."
        case .maintainWeight: "Hold steady with light check-ins."
        case .buildMuscle: "Regular strength sessions, with protein tracking if you want it."
        case .improveStrength: "A lifting rhythm you can keep."
        case .exerciseConsistently: "A weekly number of sessions, rest days included."
        case .increaseSteps: "A daily step count, counted for you from Apple Health."
        case .improveEndurance: "Steady cardio, a few times a week."
        case .improveSleep: "A nightly amount of sleep to aim for."
        case .improveNutrition: "Notice what you eat. No calorie target needed."
        case .stayHydrated: "A daily number of glasses of water."
        }
    }

    public var symbolName: String {
        switch self {
        case .loseWeight: "arrow.down.forward"
        case .gainWeight: "arrow.up.forward"
        case .maintainWeight: "equal"
        case .buildMuscle: "figure.strengthtraining.traditional"
        case .improveStrength: "dumbbell"
        case .exerciseConsistently: "figure.mixed.cardio"
        case .increaseSteps: "figure.walk"
        case .improveEndurance: "figure.run"
        case .improveSleep: "moon.zzz"
        case .improveNutrition: "fork.knife"
        case .stayHydrated: "drop"
        }
    }

    /// The area the goal is filed under. Weight, nutrition and hydration goals sit in wellness,
    /// which is private by default and never eligible for leaderboards, challenges or clips.
    public var category: GoalCategory {
        switch self {
        case .loseWeight, .gainWeight, .maintainWeight, .improveNutrition, .stayHydrated: .wellness
        case .improveSleep: .sleep
        case .buildMuscle, .improveStrength, .exerciseConsistently, .increaseSteps, .improveEndurance: .fitness
        }
    }

    public var weightDirection: WeightDirection? {
        switch self {
        case .loseWeight: .lose
        case .gainWeight: .gain
        case .maintainWeight: .maintain
        default: nil
        }
    }

    public var isWeightManagement: Bool {
        weightDirection != nil
    }

    /// Kinds where logging meals is a natural companion. Always offered, never switched on silently.
    public var offersNutritionTracking: Bool {
        switch self {
        case .loseWeight, .gainWeight, .maintainWeight, .buildMuscle, .improveNutrition, .stayHydrated: true
        default: false
        }
    }

    /// The Apple Health reading that can fill this goal in, when the person connects it.
    public var healthSource: TrackingSourceID? {
        switch self {
        case .increaseSteps: .healthSteps
        case .improveSleep: .healthSleep
        case .buildMuscle, .improveStrength, .exerciseConsistently, .improveEndurance: .healthWorkouts
        case .loseWeight, .gainWeight, .maintainWeight, .improveNutrition, .stayHydrated: nil
        }
    }

    /// Where automatic progress comes from, in words for the setup screen.
    public var trackingNote: String {
        switch self {
        case .loseWeight, .gainWeight, .maintainWeight:
            "A weigh-in or a quick check-in each week counts. Apple Health weights can be imported if you connect it."
        case .buildMuscle, .improveStrength, .exerciseConsistently, .improveEndurance:
            "Workouts from Apple Health count on their own once connected. A manual check-in always works."
        case .increaseSteps: "Counted from Apple Health once connected. You can also type a day in."
        case .improveSleep: "Time asleep from Apple Health once connected. You can also check a night off yourself."
        case .improveNutrition: "Logging a meal counts for the day. No numbers required."
        case .stayHydrated: "Water you log counts toward the day, a glass at a time."
        }
    }

    /// The commitment this kind starts with. Deliberately small, always adjustable, never a deadline.
    public var commitment: GoalSuggestion {
        func sessions(_ title: String, _ suggested: Double) -> GoalSuggestion {
            GoalSuggestion(
                id: "health-\(rawValue)", title: title, category: category, metric: .count(unitLabel: "sessions"),
                cadence: .weekly, options: [1, 2, 3, 4, 5, 6], suggested: suggested
            )
        }
        switch self {
        case .loseWeight, .gainWeight, .maintainWeight:
            return GoalSuggestion(
                id: "health-\(rawValue)", title: title, category: category, metric: .completion, cadence: .weekly,
                options: [1], suggested: 1
            )
        case .buildMuscle: return sessions("Strength training", 3)
        case .improveStrength: return sessions("Lift", 3)
        case .exerciseConsistently: return sessions("Move", 3)
        case .improveEndurance: return sessions("Cardio", 3)
        case .increaseSteps:
            return GoalSuggestion(
                id: "health-\(rawValue)", title: "Walk more", category: category, metric: .quantity(unitLabel: "steps"),
                cadence: .daily, options: [3000, 4000, 5000, 6000, 7000, 8000, 10_000, 12_000], suggested: 6000
            )
        case .improveSleep:
            // Minutes, like every duration suggestion. Shown as hours by the setup screen.
            return GoalSuggestion(
                id: "health-\(rawValue)", title: "Sleep well", category: category, metric: .duration, cadence: .daily,
                options: [360, 390, 420, 450, 480, 510, 540], suggested: 420
            )
        case .improveNutrition:
            return GoalSuggestion(
                id: "health-\(rawValue)", title: "Log what I eat", category: category, metric: .completion, cadence: .daily,
                options: [1], suggested: 1
            )
        case .stayHydrated:
            return GoalSuggestion(
                id: "health-\(rawValue)", title: "Drink water", category: category, metric: .quantity(unitLabel: "glasses"),
                cadence: .daily, options: [4, 5, 6, 7, 8, 9, 10, 12], suggested: 8
            )
        }
    }

    /// Why the starting commitment is the size it is, in Milo's words.
    public var rationale: String {
        switch self {
        case .loseWeight, .gainWeight:
            "A steady plan with no deadline: a target you choose, a check-in once a week, and habits that support it."
        case .maintainWeight: "Holding steady is a goal too. A light check-in once a week keeps an eye on it."
        case .buildMuscle: "Three sessions a week leaves room to recover, which is when muscle is built."
        case .improveStrength: "A lifting rhythm you can keep beats a perfect programme you can't."
        case .exerciseConsistently: "Showing up matters more than how hard the session is. Rest days are part of the plan."
        case .increaseSteps: "A daily number a little above where you are now. Raise it once it feels easy."
        case .improveEndurance: "Easy, steady sessions build endurance without burning you out."
        case .improveSleep: "A steady amount of sleep does more than one perfect night."
        case .improveNutrition: "Noticing what you eat comes first. No calorie target needed."
        case .stayHydrated: "A glass at a time through the day."
        }
    }

    /// Millilitres counted as one glass when water logged with meals fills a hydration goal.
    public static let glassMilliliters = 250.0

    /// The kinds, grouped the way the picker shows them.
    public static let groups: [(title: String, kinds: [HealthGoalKind])] = [
        ("Weight", [.loseWeight, .gainWeight, .maintainWeight]),
        ("Training", [.buildMuscle, .improveStrength, .exerciseConsistently, .improveEndurance, .increaseSteps]),
        ("Everyday", [.improveSleep, .improveNutrition, .stayHydrated]),
    ]
}

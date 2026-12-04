import Foundation

/// A broad outcome someone names ("Lose weight", "Be more productive") as opposed to a commitment they can keep today.
///
/// Milo recognises a handful of them by their words and proposes a few small commitments that work toward each. This is
/// rule-based on purpose: it runs offline, costs nothing and says the same thing every time. Nothing here creates a goal;
/// the person picks which commitments, if any, to add.
public enum GoalObjective: String, Sendable, Codable, CaseIterable, Identifiable {
    case loseWeight
    case gainWeight
    case getHealthier
    case improveFitness
    case improveCardio
    case getStronger
    case beMoreProductive
    case improveSleep
    case quitNicotine

    public var id: String {
        rawValue
    }

    /// What Milo says when the person names this outcome.
    public var intro: String {
        switch self {
        case .quitNicotine: "One day at a time. A few small habits make it easier."
        case .beMoreProductive: "Let's turn that into a few things you can actually do each day."
        default: "Let's build a routine that helps you work toward that."
        }
    }

    /// The specialised health setup that suits this outcome, offered (never applied) alongside the commitments.
    public var healthKind: HealthGoalKind? {
        switch self {
        case .loseWeight: .loseWeight
        case .gainWeight: .gainWeight
        default: nil
        }
    }

    /// Recognises an outcome in a goal's name. A name that already states something measurable ("Run 5 km a week",
    /// "Sleep 8 hours") is a commitment, not an outcome, and returns `nil`.
    public static func recognize(_ title: String) -> GoalObjective? {
        let text = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, TypedGoalShape.infer(from: text) == nil else { return nil }
        return patterns.first { _, expressions in
            expressions.contains { text.range(of: $0, options: .regularExpression) != nil }
        }?.objective
    }

    /// In order of precedence: "lose weight and get stronger" is about weight first.
    private static let patterns: [(objective: GoalObjective, expressions: [String])] = [
        (.quitNicotine, [#"\b(quit|stop|give up|cut)\b.*\b(nicotine|smoking|vaping|vape|cigarettes|cigs)\b"#, #"\bnicotine[- ]free\b"#]),
        (.loseWeight, [
            #"\blos(e|ing)\b.*\b(weight|pounds|lbs|kg|kilos|fat)\b"#,
            #"\bweight loss\b"#,
            #"\b(drop|shed)\b.*\b(weight|pounds|lbs|kg)\b"#,
            #"\bslim down\b"#,
        ]),
        (.gainWeight, [#"\b(gain|put on)\b.*\bweight\b"#, #"\bbulk( up)?\b"#]),
        (.getStronger, [#"\b(get|be|become)\b.*\bstronger\b"#, #"\b(build|gain)\b.*\bmuscle\b"#]),
        // A bare word ("Cardio", "Fitness habit") names an activity; it takes a verb of improving to be an outcome.
        (.improveCardio, [#"\b(improve|better|build|boost|increase|work on)\b.*\b(cardio|endurance|stamina)\b"#]),
        (.improveFitness, [
            #"\b(get|be|become)\b.*\bfit(ter)?\b"#,
            #"\b(improve|better|boost|work on)\b.*\bfitness\b"#,
            #"\b(get|stay|be)\b.*\bin shape\b"#,
        ]),
        (.improveSleep, [#"\b(improve|fix|better)\b.*\bsleep\b"#, #"\bsleep better\b"#]),
        (.beMoreProductive, [#"\b(be|get|become|feel)\b.*\bproductive\b"#, #"\b(improve|boost|increase)\b.*\bproductivity\b"#]),
        (.getHealthier, [#"\b(get|be|become|feel|live)\b.*\bhealth(y|ier)\b"#]),
    ]

    /// The commitments Milo proposes, in the order shown. Small, adjustable and never more than a handful.
    public var commitments: [GoalSuggestion] {
        switch self {
        case .loseWeight:
            [Self.walk, Self.strength(2), Self.sleep, Self.balancedMeals]
        case .gainWeight:
            [Self.strength(3), Self.regularMeals, Self.sleep]
        case .getHealthier:
            [Self.walk, Self.move, Self.sleep, Self.water]
        case .improveFitness:
            [Self.walk, Self.strength(3), Self.sleep]
        case .improveCardio:
            [Self.cardio, Self.walk]
        case .getStronger:
            [Self.strength(3), Self.sleep]
        case .beMoreProductive:
            [Self.focus, Self.planTomorrow, Self.screenTime]
        case .improveSleep:
            [Self.sleep, Self.windDown]
        case .quitNicotine:
            [Self.nicotineFree, Self.move, Self.water]
        }
    }

    /// The commitments to show, each paired with an active goal that already covers it, so Milo can offer to link the
    /// existing one instead of creating a duplicate.
    public func recommendations(ownerID: UserID, existing goals: [Goal], now: Date) -> [ObjectiveRecommendation] {
        commitments.map { suggestion in
            let candidate = suggestion.makeGoal(ownerID: ownerID, now: now)
            return ObjectiveRecommendation(suggestion: suggestion, existing: GoalSimilarity.similar(to: candidate, among: goals).first)
        }
    }

    // MARK: Commitments

    private static func id(_ name: String) -> String {
        "objective-\(name)"
    }

    private static var walk: GoalSuggestion {
        var s = HealthGoalKind.increaseSteps.commitment
        s = GoalSuggestion(
            id: id("walk"), title: "Walk 6,000 steps", category: s.category, metric: s.metric, cadence: s.cadence,
            options: s.options, suggested: s.suggested
        )
        return s
    }

    private static func strength(_ sessions: Double) -> GoalSuggestion {
        GoalSuggestion(
            id: id("strength"), title: "Strength training", category: .fitness, metric: .count(unitLabel: "sessions"),
            cadence: .weekly, options: [1, 2, 3, 4, 5], suggested: sessions
        )
    }

    private static let cardio = GoalSuggestion(
        id: id("cardio"), title: "Cardio", category: .fitness, metric: .count(unitLabel: "sessions"), cadence: .weekly,
        options: [1, 2, 3, 4, 5], suggested: 3
    )

    private static let move = GoalSuggestion(
        id: id("move"), title: "Move every day", category: .fitness, metric: .duration, cadence: .daily,
        options: GoalSuggestion.minuteOptions, suggested: 20
    )

    private static var sleep: GoalSuggestion {
        let s = HealthGoalKind.improveSleep.commitment
        return GoalSuggestion(
            id: id("sleep"), title: "Sleep 7 hours", category: s.category, metric: s.metric, cadence: s.cadence, options: s.options,
            suggested: s.suggested
        )
    }

    private static var water: GoalSuggestion {
        let s = HealthGoalKind.stayHydrated.commitment
        return GoalSuggestion(
            id: id("water"), title: "Drink water", category: s.category, metric: s.metric, cadence: s.cadence, options: s.options,
            suggested: s.suggested
        )
    }

    /// A daily check-in, not a log: the person decides what a balanced day looks like. No calories, no meal entries.
    private static let balancedMeals = GoalSuggestion(
        id: id("balanced-meals"), title: "Eat balanced meals", category: .wellness, metric: .completion, cadence: .daily,
        options: [1], suggested: 1
    )

    private static let regularMeals = GoalSuggestion(
        id: id("regular-meals"), title: "Eat regular meals", category: .wellness, metric: .completion, cadence: .daily,
        options: [1], suggested: 1
    )

    private static let focus = GoalSuggestion(
        id: id("focus"), title: "Focus session", category: .personalProjects, metric: .duration, cadence: .daily,
        options: GoalSuggestion.minuteOptions, suggested: 25
    )

    private static let planTomorrow = GoalSuggestion(
        id: id("plan-tomorrow"), title: "Plan tomorrow", category: .career, metric: .completion, cadence: .daily,
        options: [1], suggested: 1
    )

    private static let windDown = GoalSuggestion(
        id: id("wind-down"), title: "Wind down without screens", category: .sleep, metric: .completion, cadence: .daily,
        options: [1], suggested: 1
    )

    private static var screenTime: GoalSuggestion {
        GoalSuggestionCatalog.all.first { $0.id == "screen-time" } ?? planTomorrow
    }

    private static var nicotineFree: GoalSuggestion {
        GoalSuggestionCatalog.all.first { $0.id == "nicotine-free" } ?? balancedMeals
    }
}

/// One commitment Milo proposes for an objective, and the person's existing goal that already covers it, if any.
public struct ObjectiveRecommendation: Identifiable, Sendable, Hashable {
    public let suggestion: GoalSuggestion
    /// An active goal that is effectively this commitment. Linking it is offered instead of making a second one.
    public let existing: Goal?

    public var id: String {
        suggestion.id
    }

    public init(suggestion: GoalSuggestion, existing: Goal?) {
        self.suggestion = suggestion
        self.existing = existing
    }
}

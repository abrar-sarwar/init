import Foundation

/// A ready-made starting point for a goal: a title and a deliberately small first commitment the
/// person can accept or change. Suggestions never create anything by themselves; `makeGoal` only
/// builds the value, and saving it is always an explicit action.
public struct GoalSuggestion: Identifiable, Sendable, Hashable {
    public let id: String
    public var title: String
    public let category: GoalCategory
    public let metric: GoalMetric
    public let cadence: GoalCadence
    /// Amounts the person can step through, in display units (minutes for duration).
    public let options: [Double]
    /// The amount Milo proposes first. Always one of `options`.
    public let suggested: Double

    public init(
        id: String,
        title: String,
        category: GoalCategory,
        metric: GoalMetric,
        cadence: GoalCadence,
        options: [Double],
        suggested: Double
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.metric = metric
        self.cadence = cadence
        let cleaned = Array(Set(options + [suggested]).filter { $0 > 0 }).sorted()
        self.options = cleaned.isEmpty ? [1] : cleaned
        self.suggested = suggested > 0 ? suggested : (cleaned.first ?? 1)
    }

    /// Whether there is an amount to choose. A done/not-done goal has nothing to adjust.
    public var isAdjustable: Bool {
        metric != .completion && options.count > 1
    }

    /// The next larger or smaller option, staying in range.
    public func stepped(from amount: Double, by direction: Int) -> Double {
        let index = options.firstIndex { $0 >= amount } ?? options.count - 1
        return options[min(max(index + direction, 0), options.count - 1)]
    }

    /// "15 minutes a day", "3 sessions a week", "once a day".
    public func summary(for amount: Double) -> String {
        let period = switch cadence {
        case .daily: "a day"
        case .weekly: "a week"
        case .monthly: "a month"
        case .total: "in total"
        }
        switch metric {
        case .completion:
            return cadence == .weekly ? "once a week" : (cadence == .monthly ? "once a month" : "once a day")
        case .duration:
            return "\(Self.number(amount)) \(amount == 1 ? "minute" : "minutes") \(period)"
        case let .count(unit), let .quantity(unit):
            return "\(Self.number(amount)) \(amount == 1 ? Self.singular(unit) : unit) \(period)"
        }
    }

    public func target(for amount: Double) -> GoalTarget {
        switch metric {
        case .completion: GoalTarget(metric: .completion, value: 1, cadence: cadence)
        case .duration: GoalTarget(metric: .duration, value: max(amount, 1) * 60, cadence: cadence)
        case .count, .quantity: GoalTarget(metric: metric, value: max(amount, 1), cadence: cadence)
        }
    }

    /// The goal this suggestion becomes. Visibility follows the product default (private).
    public func makeGoal(ownerID: UserID, amount: Double? = nil, now: Date) -> Goal {
        Goal(
            ownerID: ownerID,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category,
            target: target(for: amount ?? suggested),
            createdAt: now
        )
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.automatic).precision(.fractionLength(0 ... 1)))
    }

    static func singular(_ unit: String) -> String {
        unit.count > 2 && unit.hasSuffix("s") && !unit.hasSuffix("ss") ? String(unit.dropLast()) : unit
    }
}

public extension GoalSuggestion {
    /// A suggestion built from something Milo proposed (the offline rules today, a model later).
    init(proposal: GoalProposal) {
        let amount = proposal.target.metric == .duration ? proposal.target.value / 60 : proposal.target.value
        self.init(
            id: "proposal-\(proposal.id.uuidString)",
            title: proposal.title,
            category: proposal.category,
            metric: proposal.target.metric,
            cadence: proposal.target.cadence,
            options: Self.options(for: proposal.target.metric, around: amount),
            suggested: amount
        )
    }

    /// A suggestion for something the person typed themselves, when nothing more specific is known:
    /// fifteen minutes a day, which fits almost anything worth starting.
    static func custom(title: String, category: GoalCategory = .other) -> GoalSuggestion {
        GoalSuggestion(
            id: "custom",
            title: title,
            category: category,
            metric: .duration,
            cadence: .daily,
            options: minuteOptions,
            suggested: 15
        )
    }

    static let minuteOptions: [Double] = [5, 10, 15, 20, 30, 45, 60]

    static func options(for metric: GoalMetric, around amount: Double) -> [Double] {
        switch metric {
        case .completion: [1]
        case .duration: minuteOptions
        case .count: Array(stride(from: 1.0, through: max(7, amount), by: 1))
        case .quantity:
            // A ladder around the proposed amount: half, the amount, then up in halves.
            [0.5, 0.75, 1, 1.5, 2, 3].map { ($0 * amount).rounded() }.filter { $0 >= 1 }
        }
    }
}

/// The starter goals offered during onboarding, chosen from what the person said they're into.
public enum GoalSuggestionCatalog {
    private static func minutes(_ id: String, _ title: String, _ category: GoalCategory, _ suggested: Double = 15) -> GoalSuggestion {
        GoalSuggestion(
            id: id,
            title: title,
            category: category,
            metric: .duration,
            cadence: .daily,
            options: GoalSuggestion.minuteOptions,
            suggested: suggested
        )
    }

    private static func weekly(
        _ id: String,
        _ title: String,
        _ category: GoalCategory,
        unit: String,
        _ suggested: Double
    ) -> GoalSuggestion {
        GoalSuggestion(
            id: id, title: title, category: category, metric: .count(unitLabel: unit), cadence: .weekly,
            options: [1, 2, 3, 4, 5, 6, 7], suggested: suggested
        )
    }

    private static func daily(_ id: String, _ title: String, _ category: GoalCategory) -> GoalSuggestion {
        GoalSuggestion(id: id, title: title, category: category, metric: .completion, cadence: .daily, options: [1], suggested: 1)
    }

    /// Every starter, grouped by the interest it belongs to.
    public static let all: [GoalSuggestion] = [
        weekly("gym", "Go to the gym consistently", .fitness, unit: "sessions", 3),
        minutes("move", "Move every day", .fitness, 20),
        weekly("sport", "Practise my sport", .sports, unit: "sessions", 2),
        minutes("study", "Study every day", .education, 25),
        minutes("language", "Learn a language", .education, 15),
        minutes("app", "Build an app", .programming, 30),
        minutes("code", "Code every day", .programming, 25),
        minutes("tool", "Learn a new tool", .technology, 20),
        weekly("applications", "Apply to opportunities", .career, unit: "applications", 3),
        GoalSuggestion(
            id: "save", title: "Save money", category: .finance, metric: .quantity(unitLabel: "dollars"), cadence: .weekly,
            options: [5, 10, 25, 50, 100, 200], suggested: 25
        ),
        daily("create", "Make something every day", .creative),
        minutes("guitar", "Learn guitar", .music, 15),
        minutes("instrument", "Practise an instrument", .music, 15),
        GoalSuggestion(
            id: "read", title: "Read more", category: .reading, metric: .quantity(unitLabel: "pages"), cadence: .daily,
            options: [5, 10, 15, 20, 30, 50], suggested: 10
        ),
        weekly("cook", "Cook something new", .hobby, unit: "meals", 1),
        minutes("project", "Work on my project", .personalProjects, 30),
        daily("sleep", "Improve my sleep", .sleep),
        minutes("meditate", "Take a quiet moment", .wellness, 10),
        daily("screens", "Spend less time on my phone", .habitReduction),
        daily("recovery", "Take it one day at a time", .recovery),
        // Wellness commitments to stop or cut back. The goal model measures what you reach, not a
        // ceiling, so each is a daily check-in ("did today go the way I wanted"): the person decides
        // what that means for them. Plain wording, no promises and no shame.
        daily("vape-free", "Go vape-free", .wellness),
        daily("smoke-free", "Go smoke-free", .wellness),
        daily("nicotine-free", "Go nicotine-free", .wellness),
        daily("alcohol-break", "Take a break from alcohol", .wellness),
        // Counted in the direction the goal model measures: alcohol-free days reached each week.
        weekly("alcohol-less", "Drink less alcohol", .wellness, unit: "alcohol-free days", 3),
        daily("screen-time", "Cut back on screen time", .wellness),
        daily("routine", "Build a healthier routine", .wellness),
        weekly("call", "Call someone I care about", .relationships, unit: "calls", 1),
    ]

    /// The well-rounded set shown when nothing matches or no interests were picked.
    static let generalIDs = ["gym", "study", "guitar", "read", "app", "sleep", "save", "language"]

    /// Suggestions for the interests the person explicitly selected, in the order they picked them,
    /// topped up with general ones so there is always a useful handful. Never inferred from anything
    /// the person didn't say.
    public static func suggestions(for interests: [GoalCategory], limit: Int = 8) -> [GoalSuggestion] {
        var result: [GoalSuggestion] = []
        var seen = Set<String>()
        func add(_ suggestion: GoalSuggestion) {
            guard result.count < limit, seen.insert(suggestion.id).inserted else { return }
            result.append(suggestion)
        }
        // One per interest first so every pick is represented, then the rest of each interest's ideas.
        for interest in interests {
            all.first { $0.category == interest }.map(add)
        }
        for interest in interests {
            all.filter { $0.category == interest }.forEach(add)
        }
        for id in generalIDs {
            all.first { $0.id == id }.map(add)
        }
        return result
    }
}

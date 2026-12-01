import Foundation

/// What is being measured.
public enum GoalMetric: Sendable, Codable, Hashable {
    /// Discrete occurrences ("3 workouts", "5 chapters"). `unitLabel` is the plural noun.
    case count(unitLabel: String)
    /// Time, stored in seconds.
    case duration
    /// A continuous quantity with a unit ("12 km", "500 dollars").
    case quantity(unitLabel: String)
    /// A single yes/no completion (target value is always 1).
    case completion

    public var unitLabel: String {
        switch self {
        case let .count(unitLabel), let .quantity(unitLabel): unitLabel
        case .duration: "minutes"
        case .completion: "done"
        }
    }
}

/// How often the target resets.
public enum GoalCadence: Sendable, Codable, Hashable {
    case daily
    case weekly
    /// The target resets on the first day of each calendar month.
    case monthly
    /// A one-off cumulative target, optionally due by a deadline.
    case total(deadline: Date?)

    public var isRecurring: Bool {
        switch self {
        case .daily, .weekly, .monthly: true
        case .total: false
        }
    }
}

public struct GoalTarget: Sendable, Codable, Hashable {
    public var metric: GoalMetric
    /// The amount to reach per cadence period, expressed in the metric's base unit
    /// (seconds for `.duration`, 1 for `.completion`).
    public var value: Double
    public var cadence: GoalCadence

    public init(metric: GoalMetric, value: Double, cadence: GoalCadence) {
        precondition(value > 0, "A goal target must be positive.")
        self.metric = metric
        self.value = value
        self.cadence = cadence
    }

    public static func completion(cadence: GoalCadence = .daily) -> GoalTarget {
        GoalTarget(metric: .completion, value: 1, cadence: cadence)
    }
}

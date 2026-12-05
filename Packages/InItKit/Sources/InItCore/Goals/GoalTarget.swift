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

/// Whether a target is a floor or a ceiling.
public enum TargetBound: String, Sendable, Codable, CaseIterable {
    /// "At least": reaching the amount is the win ("8 hours of sleep", "10,000 steps"). The default.
    case atLeast
    /// "At most": staying within the amount is the win ("2 hours of screen time"). It is only judged
    /// once the period is over, and no data for a period is never read as success or failure.
    case atMost

    public var title: String {
        switch self {
        case .atLeast: "At least"
        case .atMost: "At most"
        }
    }
}

public struct GoalTarget: Sendable, Codable, Hashable {
    public var metric: GoalMetric
    /// The amount to reach per cadence period, expressed in the metric's base unit
    /// (seconds for `.duration`, 1 for `.completion`).
    public var value: Double
    public var cadence: GoalCadence
    /// A floor (the default) or a ceiling. Goals saved before this existed are floors.
    public var bound: TargetBound
    /// A count over a week, month or whole goal where each day counts at most once: "go to the gym
    /// 5 times a week" is five gym days, not five taps on Monday. Only meaningful for `.count`
    /// targets that are not daily; always false otherwise.
    public var countsOncePerDay: Bool

    /// - Parameter countsOncePerDay: `nil` applies the default: on for a weekly or monthly count whose
    ///   unit names a day's occasion (`defaultCountsOncePerDay`), off otherwise. A one-time total
    ///   ("10 sessions by March") only counts days when asked to.
    public init(metric: GoalMetric, value: Double, cadence: GoalCadence, bound: TargetBound = .atLeast, countsOncePerDay: Bool? = nil) {
        precondition(value > 0, "A goal target must be positive.")
        self.metric = metric
        self.value = value
        self.cadence = cadence
        // A yes/no commitment has no amount to stay under.
        self.bound = metric == .completion ? .atLeast : bound
        self.countsOncePerDay = Self.canCountOncePerDay(metric: metric, cadence: cadence, bound: self.bound)
            && (countsOncePerDay ?? (cadence.isRecurring && Self.defaultCountsOncePerDay(metric)))
    }

    /// Whether "once per day" means anything for this shape: a floor counted over more than a day.
    public static func canCountOncePerDay(metric: GoalMetric, cadence: GoalCadence, bound: TargetBound = .atLeast) -> Bool {
        guard case .count = metric, bound == .atLeast else { return false }
        return cadence != .daily
    }

    /// Units that name a day's occasion: a gym session, a workout, a visit, a day. Several of them on
    /// one day are still one day unless the person says otherwise.
    public static let oncePerDayUnits: Set<String> = ["session", "sessions", "workout", "workouts", "visit", "visits", "day", "days"]

    public static func defaultCountsOncePerDay(_ metric: GoalMetric) -> Bool {
        guard case let .count(unit) = metric else { return false }
        return oncePerDayUnits.contains(unit.lowercased().trimmingCharacters(in: .whitespaces))
    }

    private enum CodingKeys: String, CodingKey {
        case metric
        case value
        case cadence
        case bound
        case countsOncePerDay
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let metric = try c.decode(GoalMetric.self, forKey: .metric)
        let value = try c.decode(Double.self, forKey: .value)
        guard value > 0 else {
            throw DecodingError.dataCorruptedError(forKey: .value, in: c, debugDescription: "A goal target must be positive.")
        }
        let cadence = try c.decode(GoalCadence.self, forKey: .cadence)
        // A bound this build doesn't know reads as the default floor.
        let bound = (try? c.decodeIfPresent(TargetBound.self, forKey: .bound)).flatMap { $0 } ?? .atLeast
        // Saved before this existed: the unit's default, so an existing "5 gym sessions a week"
        // goal counts gym days from now on. Entries are untouched; only how they are counted changes.
        let oncePerDay = (try? c.decodeIfPresent(Bool.self, forKey: .countsOncePerDay)).flatMap { $0 }
        self.init(metric: metric, value: value, cadence: cadence, bound: bound, countsOncePerDay: oncePerDay)
    }

    public var isLimit: Bool {
        bound == .atMost
    }

    public static func completion(cadence: GoalCadence = .daily) -> GoalTarget {
        GoalTarget(metric: .completion, value: 1, cadence: cadence)
    }

    /// Whether `amount` for a period that is `periodIsOver` meets this target. A floor is met as soon
    /// as it is reached; a ceiling is only judged at the end, and only when something was recorded.
    public func isMet(by amount: Double, periodIsOver: Bool, hasData: Bool = true) -> Bool {
        switch bound {
        case .atLeast: amount >= value
        case .atMost: periodIsOver && hasData && amount <= value
        }
    }

    /// A ceiling has been passed. Said plainly, never as failure.
    public func isOverLimit(_ amount: Double) -> Bool {
        bound == .atMost && amount > value
    }
}

import Foundation

// A weight goal: a direction, an optional target the person chose, and a check-in rhythm.
//
// What this file refuses to do matters as much as what it does. There are no deadlines and no
// pace, so nothing here can promise or demand a rate of change. A day or a week without a reading
// is absent from every calculation, never a zero. And progress is only ever described, not judged:
// a reading that moved the "wrong" way is a reading, not a failure.

public enum WeightDirection: String, Sendable, Codable, CaseIterable, Identifiable {
    case lose
    case gain
    case maintain

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .lose: "Lose weight"
        case .gain: "Gain weight"
        case .maintain: "Maintain weight"
        }
    }

    public var healthKind: HealthGoalKind {
        switch self {
        case .lose: .loseWeight
        case .gain: .gainWeight
        case .maintain: .maintainWeight
        }
    }
}

/// How often the person wants to be reminded that a weigh-in is an option. It never changes what
/// counts as a kept commitment: the goal itself asks for one check-in a week, with or without a
/// number, so weighing more often earns nothing extra.
public enum CheckInFrequency: String, Sendable, Codable, CaseIterable, Identifiable {
    case weekly
    case everyTwoWeeks
    case monthly
    case flexible
    case daily

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .weekly: "Weekly"
        case .everyTwoWeeks: "Every 2 weeks"
        case .monthly: "Monthly"
        case .flexible: "Whenever"
        case .daily: "Daily"
        }
    }

    public var detail: String {
        switch self {
        case .weekly: "Once a week is plenty to see a trend."
        case .everyTwoWeeks: "A calmer rhythm that still shows direction."
        case .monthly: "The long view."
        case .flexible: "No schedule. Weigh in if and when you want to."
        case .daily: "Day-to-day numbers move a lot, so the weekly average is what's shown."
        }
    }

    /// Days between suggested weigh-ins. `nil` means none is ever suggested.
    public var intervalDays: Int? {
        switch self {
        case .daily: 1
        case .weekly: 7
        case .everyTwoWeeks: 14
        case .monthly: 30
        case .flexible: nil
        }
    }
}

public struct WeightPlan: Identifiable, Sendable, Codable, Hashable {
    public enum Mode: String, Sendable, Codable {
        /// A target weight the person chose.
        case weightTarget
        /// Supportive habits only: no target weight, no calorie guidance. Used for anyone who has
        /// not said they are an adult.
        case healthyHabits
    }

    public let goalID: GoalID
    public let ownerID: UserID
    public var direction: WeightDirection
    public var mode: Mode
    public var startKilograms: Double?
    public var goalKilograms: Double?
    /// For maintenance: how far either side of the goal still counts as holding steady.
    public var maintenanceBandKilograms: Double?
    public var frequency: CheckInFrequency
    /// Exercise and nutrition commitments set up alongside this plan. Each is an ordinary goal.
    public var linkedGoalIDs: [GoalID]
    public let createdAt: Date

    public var id: GoalID {
        goalID
    }

    public init(
        goalID: GoalID,
        ownerID: UserID,
        direction: WeightDirection,
        mode: Mode,
        startKilograms: Double? = nil,
        goalKilograms: Double? = nil,
        maintenanceBandKilograms: Double? = nil,
        frequency: CheckInFrequency = .weekly,
        linkedGoalIDs: [GoalID] = [],
        createdAt: Date
    ) {
        self.goalID = goalID
        self.ownerID = ownerID
        self.direction = direction
        self.mode = mode
        self.startKilograms = startKilograms
        self.goalKilograms = goalKilograms
        self.maintenanceBandKilograms = maintenanceBandKilograms
        self.frequency = frequency
        self.linkedGoalIDs = linkedGoalIDs
        self.createdAt = createdAt
    }
}

public enum WeightPlanIssue: Error, Sendable, Hashable, LocalizedError {
    case missingCurrentWeight
    case missingGoalWeight
    case implausibleWeight
    case implausibleHeight
    case goalNotBelowCurrent
    case goalNotAboveCurrent
    case goalBelowHealthyRange(minimumKilograms: Double)
    case alreadyBelowHealthyRange
    /// The target is further away than one plan should cover. `limitKilograms` is the nearest it can be.
    case changeTooLarge(limitKilograms: Double)
    case weightTargetsUnavailable

    public var errorDescription: String? {
        switch self {
        case .missingCurrentWeight: "Add your current weight to set a target."
        case .missingGoalWeight: "Add the weight you'd like to reach."
        case .implausibleWeight: "That weight doesn't look right. Check the number and the unit."
        case .implausibleHeight: "That height doesn't look right. Check the number and the unit."
        case .goalNotBelowCurrent: "To lose weight, the goal needs to be below your current weight."
        case .goalNotAboveCurrent: "To gain weight, the goal needs to be above your current weight."
        case .goalBelowHealthyRange:
            "That goal is below the range generally considered healthy for your height. Choose a higher one, or talk it through with a doctor."
        case .alreadyBelowHealthyRange:
            "At your height and weight, losing more isn't something to set up here. Maintaining or gaining is available, and a doctor can help you decide."
        case .changeTooLarge:
            "That's a big change for one plan. Start with a nearer milestone; you can set the next one when you get there."
        case .weightTargetsUnavailable: "Weight targets are only set up for adults. Healthy habits are available instead."
        }
    }
}

public enum WeightPlanRules {
    /// Wide enough for any adult, narrow enough to catch a slipped decimal or the wrong unit.
    public static let plausibleKilograms = 25.0 ... 400.0
    public static let plausibleCentimeters = 100.0 ... 250.0
    /// The lower end of the body-mass-index range the World Health Organization calls normal.
    public static let minimumBodyMassIndex = 18.5
    /// Without a height to judge by, one plan covers at most this share of current weight.
    public static let largestChangeFraction = 0.25
    /// Maintenance counts as holding steady within this share of the goal, either side.
    public static let maintenanceBandFraction = 0.02

    public static func bodyMassIndex(kilograms: Double, heightCentimeters: Double) -> Double {
        let metres = heightCentimeters / 100
        return metres > 0 ? kilograms / (metres * metres) : 0
    }

    public static func minimumHealthyKilograms(heightCentimeters: Double) -> Double {
        let metres = heightCentimeters / 100
        return minimumBodyMassIndex * metres * metres
    }

    /// A weight target is only offered to someone who said they are an adult.
    public static func mode(for ageBand: AgeBand?) -> WeightPlan.Mode {
        ageBand == .adult ? .weightTarget : .healthyHabits
    }

    public static func maintenanceBand(around kilograms: Double) -> Double {
        max(0.5, (kilograms * maintenanceBandFraction * 10).rounded() / 10)
    }

    /// Everything wrong with a proposed plan, most fundamental first. Empty means it can be saved.
    public static func issues(
        direction: WeightDirection,
        mode: WeightPlan.Mode,
        currentKilograms: Double?,
        goalKilograms: Double?,
        heightCentimeters: Double?
    ) -> [WeightPlanIssue] {
        if let heightCentimeters, !plausibleCentimeters.contains(heightCentimeters) {
            return [.implausibleHeight]
        }
        guard mode == .weightTarget else {
            // Healthy habits never carries a target, and a current weight is optional.
            if goalKilograms != nil {
                return [.weightTargetsUnavailable]
            }
            if let currentKilograms, !plausibleKilograms.contains(currentKilograms) {
                return [.implausibleWeight]
            }
            return []
        }
        guard let current = currentKilograms else { return [.missingCurrentWeight] }
        guard plausibleKilograms.contains(current) else { return [.implausibleWeight] }
        if direction == .maintain {
            if let goal = goalKilograms, !plausibleKilograms.contains(goal) {
                return [.implausibleWeight]
            }
            return []
        }
        guard let goal = goalKilograms else { return [.missingGoalWeight] }
        guard plausibleKilograms.contains(goal) else { return [.implausibleWeight] }
        switch direction {
        case .lose:
            guard goal < current else { return [.goalNotBelowCurrent] }
            if let heightCentimeters {
                let floor = minimumHealthyKilograms(heightCentimeters: heightCentimeters)
                if current <= floor {
                    return [.alreadyBelowHealthyRange]
                }
                if goal < floor {
                    return [.goalBelowHealthyRange(minimumKilograms: floor)]
                }
            } else if (current - goal) / current > largestChangeFraction {
                return [.changeTooLarge(limitKilograms: current * (1 - largestChangeFraction))]
            }
        case .gain:
            guard goal > current else { return [.goalNotAboveCurrent] }
            if (goal - current) / current > largestChangeFraction {
                return [.changeTooLarge(limitKilograms: current * (1 + largestChangeFraction))]
            }
        case .maintain:
            break
        }
        return []
    }
}

// MARK: - Progress

public struct WeightProgress: Sendable, Hashable {
    public let startKilograms: Double?
    public let latest: WeightMeasurement?
    public let goalKilograms: Double?
    /// How far from start to goal, 0...1. `nil` when there is nothing to measure against (no target,
    /// no reading yet, or a maintenance plan). A reading that moved away from the goal is 0, not negative.
    public let fraction: Double?
    /// Latest minus start. `nil` until there is a reading.
    public let changeFromStart: Double?
    /// How far the latest reading is from the goal, as a distance. 0 once it is reached.
    public let remainingKilograms: Double?
    /// Maintenance only: the latest reading is inside the band around the goal.
    public let isHoldingSteady: Bool?
}

public enum WeightChartRange: String, Sendable, CaseIterable, Identifiable {
    case daily
    case weekly
    case monthly
    case allTime

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .allTime: "All time"
        }
    }

    public var caption: String {
        switch self {
        case .daily: "Each day with a reading, last 30 days"
        case .weekly: "Weekly averages, last 12 weeks"
        case .monthly: "Monthly averages, last 12 months"
        case .allTime: "Everything you've recorded"
        }
    }
}

/// One plotted value: the average of the readings in a day, a week or a month.
public struct WeightChartPoint: Identifiable, Sendable, Hashable {
    /// The start of the day, week or month the value belongs to.
    public let date: Date
    public let kilograms: Double
    /// How many days with a reading went into the value.
    public let days: Int

    public var id: Date {
        date
    }
}

/// How the latest week with readings compares with the one before it that has any.
public struct WeightTrend: Sendable, Hashable {
    public let currentWeekStart: Date
    public let currentAverage: Double
    public let previousWeekStart: Date
    public let previousAverage: Double

    public var change: Double {
        currentAverage - previousAverage
    }
}

/// One week of a plan's life, for the check-in history.
public struct CheckInWeek: Identifiable, Sendable, Hashable {
    public let weekStart: Date
    public let checkedIn: Bool
    /// The week isn't over yet.
    public let isCurrent: Bool

    public var id: Date {
        weekStart
    }
}

public enum WeightHistory {
    /// One value per calendar day that has a reading: the average of that day's readings. Weighing
    /// five times in a day is one point, not five.
    public static func dailyValues(_ measurements: [WeightMeasurement], calendar: Calendar) -> [WeightChartPoint] {
        averaged(measurements.map { ($0.measuredAt, $0.kilograms) }) { calendar.startOfDay(for: $0) }
            .map { WeightChartPoint(date: $0.date, kilograms: $0.value, days: 1) }
    }

    public static func weeklyAverages(_ measurements: [WeightMeasurement], calendar: Calendar) -> [WeightChartPoint] {
        buckets(dailyValues(measurements, calendar: calendar)) {
            calendar.dateInterval(of: .weekOfYear, for: $0)?.start ?? calendar.startOfDay(for: $0)
        }
    }

    public static func monthlyAverages(_ measurements: [WeightMeasurement], calendar: Calendar) -> [WeightChartPoint] {
        buckets(dailyValues(measurements, calendar: calendar)) {
            calendar.dateInterval(of: .month, for: $0)?.start ?? calendar.startOfDay(for: $0)
        }
    }

    /// The points for one chart view. A period with no reading has no point: gaps stay gaps.
    public static func points(
        _ measurements: [WeightMeasurement],
        range: WeightChartRange,
        calendar: Calendar,
        now: Date
    ) -> [WeightChartPoint] {
        let past = measurements.filter { $0.measuredAt <= now }
        let today = calendar.startOfDay(for: now)
        func since(_ component: Calendar.Component, _ count: Int) -> Date {
            calendar.date(byAdding: component, value: -count, to: today) ?? today
        }
        switch range {
        case .daily:
            let start = since(.day, 29)
            return dailyValues(past, calendar: calendar).filter { $0.date >= start }
        case .weekly:
            let start = since(.weekOfYear, 12)
            return weeklyAverages(past, calendar: calendar).filter { $0.date >= start }
        case .monthly:
            let start = since(.month, 12)
            return monthlyAverages(past, calendar: calendar).filter { $0.date >= start }
        case .allTime:
            let daily = dailyValues(past, calendar: calendar)
            return daily.count > 60 ? weeklyAverages(past, calendar: calendar) : daily
        }
    }

    /// The latest week with readings against the one before it that has any. `nil` until there are
    /// two such weeks: one week alone is not a trend.
    public static func weeklyTrend(_ measurements: [WeightMeasurement], calendar: Calendar, now: Date) -> WeightTrend? {
        let weeks = weeklyAverages(measurements.filter { $0.measuredAt <= now }, calendar: calendar)
        guard weeks.count >= 2 else { return nil }
        let current = weeks[weeks.count - 1]
        let previous = weeks[weeks.count - 2]
        return WeightTrend(
            currentWeekStart: current.date, currentAverage: current.kilograms,
            previousWeekStart: previous.date, previousAverage: previous.kilograms
        )
    }

    public static func progress(plan: WeightPlan, measurements: [WeightMeasurement], now: Date) -> WeightProgress {
        let latest = measurements.filter { $0.ownerID == plan.ownerID && $0.measuredAt <= now }.max { $0.measuredAt < $1.measuredAt }
        let start = plan.startKilograms
        let goal = plan.mode == .weightTarget ? plan.goalKilograms : nil
        var fraction: Double?
        var steady: Bool?
        if let latest, let goal {
            if plan.direction == .maintain {
                let band = plan.maintenanceBandKilograms ?? WeightPlanRules.maintenanceBand(around: goal)
                steady = abs(latest.kilograms - goal) <= band
            } else if let start, start != goal {
                fraction = min(1, max(0, (start - latest.kilograms) / (start - goal)))
            }
        }
        var remaining: Double?
        if let latest, let goal, plan.direction != .maintain {
            let distance = plan.direction == .lose ? latest.kilograms - goal : goal - latest.kilograms
            remaining = max(0, distance)
        }
        return WeightProgress(
            startKilograms: start,
            latest: latest,
            goalKilograms: goal,
            fraction: fraction,
            changeFromStart: latest.flatMap { reading in start.map { reading.kilograms - $0 } },
            remainingKilograms: remaining,
            isHoldingSteady: steady
        )
    }

    /// The most recent weeks of a plan, newest first, each marked by whether a check-in was recorded.
    /// A week without one is simply unmarked.
    public static func checkInWeeks(
        entries: [ProgressEntry],
        since start: Date,
        calendar: Calendar,
        now: Date,
        limit: Int = 8
    ) -> [CheckInWeek] {
        func weekStart(_ date: Date) -> Date {
            calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        }
        let checked = Set(entries.filter { $0.value > 0 && $0.recordedAt <= now }.map { weekStart($0.recordedAt) })
        let first = weekStart(start)
        let current = weekStart(now)
        var weeks: [CheckInWeek] = []
        var cursor = current
        while cursor >= first, weeks.count < limit {
            weeks.append(CheckInWeek(weekStart: cursor, checkedIn: checked.contains(cursor), isCurrent: cursor == current))
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return weeks
    }

    // MARK: Averaging

    private static func averaged(_ values: [(Date, Double)], bucket: (Date) -> Date) -> [(date: Date, value: Double)] {
        var sums: [Date: (total: Double, count: Int)] = [:]
        for (date, value) in values {
            let key = bucket(date)
            let current = sums[key] ?? (0, 0)
            sums[key] = (current.total + value, current.count + 1)
        }
        return sums.map { (date: $0.key, value: $0.value.total / Double($0.value.count)) }.sorted { $0.date < $1.date }
    }

    /// Averages daily values into wider periods, so a week with seven readings and a week with one
    /// each count as what they are: the typical day of that week.
    private static func buckets(_ daily: [WeightChartPoint], bucket: (Date) -> Date) -> [WeightChartPoint] {
        var groups: [Date: [Double]] = [:]
        for point in daily {
            groups[bucket(point.date), default: []].append(point.kilograms)
        }
        return groups
            .map { WeightChartPoint(date: $0.key, kilograms: $0.value.reduce(0, +) / Double($0.value.count), days: $0.value.count) }
            .sorted { $0.date < $1.date }
    }
}

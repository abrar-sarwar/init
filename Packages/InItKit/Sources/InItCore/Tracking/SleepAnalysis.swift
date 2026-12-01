import Foundation

/// One night of sleep, read from a nightly `healthSleep` event.
public struct SleepNight: Sendable, Hashable, Identifiable {
    /// The calendar day the night ended on.
    public let wakeDay: Date
    public let bedtime: Date
    public let wakeTime: Date
    public let asleep: TimeInterval

    public var id: Date {
        wakeDay
    }
}

/// How regular sleep has been. Descriptive only: never a score to beat, never a ranking, never a
/// statement about health. It has no ordering on purpose.
public struct SleepConsistency: Sendable, Hashable {
    public enum Level: String, Sendable {
        case steady
        case mostlySteady
        case varied

        public var title: String {
            switch self {
            case .steady: "Steady"
            case .mostlySteady: "Mostly steady"
            case .varied: "Varies"
            }
        }
    }

    public let nights: Int
    /// How far bedtimes and wake times typically drift from their usual, in minutes.
    public let bedtimeSpreadMinutes: Double
    public let wakeSpreadMinutes: Double
    /// How far nightly sleep drifts from its usual length, in minutes.
    public let durationSpreadMinutes: Double
    public let level: Level

    public var summary: String {
        switch level {
        case .steady: "Your sleep times have been very similar night to night."
        case .mostlySteady: "Your sleep times have been fairly similar, with some nights shifting."
        case .varied: "Your sleep times have moved around quite a bit lately."
        }
    }
}

/// Last seven nights against the seven before, in how long sleep lasted.
public struct SleepWeeklyTrend: Sendable, Hashable {
    public enum Direction: String, Sendable {
        case longer
        case aboutTheSame
        case shorter
    }

    public let currentAverage: TimeInterval
    public let currentNights: Int
    public let previousAverage: TimeInterval?
    public let previousNights: Int
    /// `nil` until there is a previous week to compare with.
    public let difference: TimeInterval?
    public let direction: Direction?

    public var summary: String {
        guard let difference, let direction else { return "Not enough nights from the week before to compare yet." }
        let minutes = Int((abs(difference) / 60).rounded())
        switch direction {
        case .aboutTheSame: return "About the same amount of sleep as the week before."
        case .longer: return "About \(minutes) minutes more sleep a night than the week before."
        case .shorter: return "About \(minutes) minutes less sleep a night than the week before."
        }
    }
}

/// Pure functions over nightly sleep events. Times of day are read on the calendar's own clock, so a
/// daylight-saving change or a trip does not make a steady routine look irregular, and days are
/// counted as calendar days, never as 24-hour blocks.
public enum SleepAnalysis {
    public static let minimumNightsForConsistency = 4
    public static let minimumNightsForTrend = 3
    /// Differences under this many minutes read as "about the same".
    public static let sameThresholdMinutes = 15.0

    /// Nights from `healthSleep` events: one per wake day (the latest reading of a day wins), empty
    /// nights dropped. Events from other sources are ignored.
    public static func nights(from events: [TrackingEvent], calendar: Calendar) -> [SleepNight] {
        var byDay: [Date: SleepNight] = [:]
        for event in events where event.sourceID == .healthSleep && event.measurement > 0 && event.periodEnd > event.periodStart {
            let day = calendar.startOfDay(for: event.periodEnd)
            byDay[day] = SleepNight(wakeDay: day, bedtime: event.periodStart, wakeTime: event.periodEnd, asleep: event.measurement)
        }
        return byDay.values.sorted { $0.wakeDay < $1.wakeDay }
    }

    /// Minutes past midnight on the calendar's clock.
    static func minutesOfDay(_ date: Date, calendar: Calendar) -> Double {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// Circular standard deviation of times of day, in minutes. Midnight is not special: 23:50 and
    /// 00:10 are twenty minutes apart.
    static func circularSpreadMinutes(_ minutes: [Double]) -> Double {
        guard minutes.count > 1 else { return 0 }
        let angles = minutes.map { $0 / 1440 * 2 * .pi }
        let c = angles.map(cos).reduce(0, +) / Double(angles.count)
        let s = angles.map(sin).reduce(0, +) / Double(angles.count)
        let r = min(1, max(1e-9, (c * c + s * s).squareRoot()))
        return (-2 * log(r)).squareRoot() / (2 * .pi) * 1440
    }

    private static func spread(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
    }

    /// Regularity over the most recent `window` nights ending at or before `now`.
    /// `nil` until there are enough nights to say anything.
    public static func consistency(
        nights: [SleepNight],
        asOf now: Date,
        window: Int = 14,
        calendar: Calendar
    ) -> SleepConsistency? {
        let recent = nights.filter { $0.wakeTime <= now }.sorted { $0.wakeDay < $1.wakeDay }.suffix(window)
        guard recent.count >= minimumNightsForConsistency else { return nil }
        let bed = circularSpreadMinutes(recent.map { minutesOfDay($0.bedtime, calendar: calendar) })
        let wake = circularSpreadMinutes(recent.map { minutesOfDay($0.wakeTime, calendar: calendar) })
        let length = spread(recent.map { $0.asleep / 60 })
        let timing = (bed + wake) / 2
        let level: SleepConsistency.Level = if timing <= 30, length <= 45 {
            .steady
        } else if timing <= 75, length <= 90 {
            .mostlySteady
        } else {
            .varied
        }
        return SleepConsistency(
            nights: recent.count,
            bedtimeSpreadMinutes: bed,
            wakeSpreadMinutes: wake,
            durationSpreadMinutes: length,
            level: level
        )
    }

    /// Average nightly sleep over the seven calendar days ending on `now`'s day, against the seven
    /// before. `nil` when the current week has too few nights.
    public static func weeklyTrend(nights: [SleepNight], asOf now: Date, calendar: Calendar) -> SleepWeeklyTrend? {
        let today = calendar.startOfDay(for: now)
        func average(daysBack range: ClosedRange<Int>) -> (average: TimeInterval, count: Int)? {
            let included = nights.filter { night in
                let back = calendar.dateComponents([.day], from: night.wakeDay, to: today).day ?? Int.max
                return range.contains(back) && night.wakeTime <= now
            }
            guard !included.isEmpty else { return nil }
            return (included.reduce(0) { $0 + $1.asleep } / Double(included.count), included.count)
        }
        guard let current = average(daysBack: 0 ... 6), current.count >= minimumNightsForTrend else { return nil }
        let previous = average(daysBack: 7 ... 13)
        let usablePrevious = previous.flatMap { $0.count >= minimumNightsForTrend ? $0 : nil }
        let difference = usablePrevious.map { current.average - $0.average }
        let direction: SleepWeeklyTrend.Direction? = difference.map { gap in
            abs(gap) / 60 < sameThresholdMinutes ? .aboutTheSame : (gap > 0 ? .longer : .shorter)
        }
        return SleepWeeklyTrend(
            currentAverage: current.average,
            currentNights: current.count,
            previousAverage: usablePrevious?.average,
            previousNights: previous?.count ?? 0,
            difference: difference,
            direction: direction
        )
    }
}

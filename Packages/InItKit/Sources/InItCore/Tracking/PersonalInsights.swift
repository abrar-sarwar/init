import Foundation

/// A private reading compared with the person's own recent past. Shown to them alone.
///
/// Wording is deliberately plain and never medical: it says higher, lower or about the same as
/// *their own* usual, and nothing about what that means.
public struct PersonalInsightTrend: Sendable, Hashable {
    public enum Direction: String, Sendable {
        case higher
        case aboutTheSame
        case lower
    }

    public let source: TrackingSourceID
    /// Mean of the last seven days with a reading.
    public let recentAverage: Double
    /// Mean of the days before those, up to thirty.
    public let baselineAverage: Double
    public let recentDays: Int
    public let baselineDays: Int
    public let direction: Direction

    public var changeFraction: Double {
        baselineAverage == 0 ? 0 : (recentAverage - baselineAverage) / baselineAverage
    }

    public var summary: String {
        switch direction {
        case .aboutTheSame: "Your last week is about where it usually is."
        case .higher: "Your last week is a little higher than your usual."
        case .lower: "Your last week is a little lower than your usual."
        }
    }
}

public enum PersonalInsights {
    public static let recentDays = 7
    public static let baselineDays = 30
    public static let minimumRecent = 3
    public static let minimumBaseline = 7
    /// Changes smaller than this, relative to the usual, read as "about the same".
    public static let sameBand = 0.03

    /// The insight, or `nil` when there are not yet enough days for an honest comparison.
    /// Daily readings come from one event per day; missing days are skipped, never counted as zero.
    public static func trend(
        for source: TrackingSourceID,
        events: [TrackingEvent],
        asOf now: Date,
        calendar: Calendar
    ) -> PersonalInsightTrend? {
        guard TrackingRegistry.personalInsightSources.contains(source) else { return nil }
        let today = calendar.startOfDay(for: now)
        var perDay: [Int: Double] = [:]
        for event in events where event.sourceID == source && event.measurement > 0 && event.periodStart <= now {
            let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: event.periodStart), to: today).day ?? -1
            if back >= 0, back < recentDays + baselineDays {
                perDay[back] = event.measurement
            }
        }
        let recent = perDay.filter { $0.key < recentDays }.map(\.value)
        let baseline = perDay.filter { $0.key >= recentDays }.map(\.value)
        guard recent.count >= minimumRecent, baseline.count >= minimumBaseline else { return nil }
        let recentMean = recent.reduce(0, +) / Double(recent.count)
        let baselineMean = baseline.reduce(0, +) / Double(baseline.count)
        let change = baselineMean == 0 ? 0 : (recentMean - baselineMean) / baselineMean
        let direction: PersonalInsightTrend.Direction = abs(change) < sameBand ? .aboutTheSame : (change > 0 ? .higher : .lower)
        return PersonalInsightTrend(
            source: source, recentAverage: recentMean, baselineAverage: baselineMean,
            recentDays: recent.count, baselineDays: baseline.count, direction: direction
        )
    }

    /// Plain explanation shown before anything is turned on.
    public static func explanation(for source: TrackingSourceID) -> String {
        switch source {
        case .insightRestingHeartRate:
            "Compare your resting heart rate this week with your own usual. It can show how training and rest are settling in."
        case .insightHeartRateVariability:
            "Compare your heart rate variability this week with your own usual. It is noisy day to day, so only the week is shown."
        case .insightCardioFitness:
            "Compare your cardio fitness estimate with your own usual, to see whether regular movement is adding up."
        default: ""
        }
    }

    public static func unitLabel(for source: TrackingSourceID) -> String {
        switch source {
        case .insightRestingHeartRate: "beats per minute"
        case .insightHeartRateVariability: "milliseconds"
        case .insightCardioFitness: "mL/kg/min"
        default: ""
        }
    }
}

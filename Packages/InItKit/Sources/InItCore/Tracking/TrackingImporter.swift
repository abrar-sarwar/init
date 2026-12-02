import Foundation

/// Deterministic identifiers derived from text, so the same real-world thing always maps to the
/// same id and re-importing replaces instead of duplicating.
public enum StableID {
    public static func uuid(_ text: String) -> UUID {
        /// Two independent FNV-1a passes give 128 well-mixed bits. Not cryptographic; not needed.
        func hash(_ seed: UInt64) -> UInt64 {
            var value = seed
            for byte in text.utf8 {
                value ^= UInt64(byte)
                value = value &* 0x00000100000001B3
            }
            return value
        }
        let high = hash(0xCBF29CE484222325)
        let low = hash(0x84222325CBF29CE4 ^ UInt64(text.utf8.count))
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in 0 ..< 8 {
            bytes[index] = UInt8((high >> (8 * UInt64(7 - index))) & 0xFF)
            bytes[8 + index] = UInt8((low >> (8 * UInt64(7 - index))) & 0xFF)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5 style
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

public extension TrackingEvent {
    /// The instant a whole-day observation is stamped with: midday once midday has passed, the start
    /// of the day before that. Never "now", so reading the same day twice gives the same event.
    static func dayStamp(_ dayStart: Date, now: Date) -> Date {
        let noon = dayStart.addingTimeInterval(12 * 3600)
        return noon <= now ? noon : dayStart
    }

    /// The dedup key of a whole-day observation: the calendar day it measures ("day-2026-12-01", or
    /// "night-..." for sleep, named by the day the person woke), in the calendar used for the read. It is
    /// not an instant, so reading the same day again after a time-zone change is the same observation.
    static func dayDedupKey(_ prefix: String = "day", dayStart: Date, calendar: Calendar) -> String {
        "\(prefix)-\(DayKey(dayStart, calendar: calendar).rawValue)"
    }
}

/// Decides which sources suit a goal and converts their events into progress. Pure Foundation.
public enum TrackingImporter {
    /// Sources that can meaningfully feed `metric` for a goal in `category`. Empty means manual only.
    public static func suitableSources(metric: GoalMetric, category: GoalCategory, hint: String = "") -> [TrackingSourceID] {
        TrackingRegistry.suitableSources(metric: metric, category: category, hint: hint)
    }

    public static func isSuitable(_ source: TrackingSourceID, for goal: Goal) -> Bool {
        suitableSources(metric: goal.target.metric, category: goal.category, hint: goal.title).contains(source)
    }

    private static func isSteps(_ unit: String) -> Bool {
        unit.lowercased().contains("step")
    }

    /// Metres per one of `unit`, for distance goals. `nil` when the unit isn't a distance we know.
    static func distanceFactor(_ unit: String) -> Double? {
        let lowered = unit.lowercased().trimmingCharacters(in: .whitespaces)
        if lowered.hasPrefix("km") || lowered.hasPrefix("kilomet") {
            return 1000
        }
        if lowered.hasPrefix("mi") {
            return 1609.344
        }
        if lowered == "m" || lowered.hasPrefix("meter") || lowered.hasPrefix("metre") {
            return 1
        }
        return nil
    }

    /// The event's contribution in the goal's own unit, or `nil` when the units don't line up.
    /// Incompatible units are dropped rather than coerced into a misleading number.
    public static func value(of event: TrackingEvent, for goal: Goal) -> Double? {
        guard event.measurement > 0 else { return nil }
        switch (goal.target.metric, event.unit) {
        case (.duration, .seconds): return event.measurement
        case (.count, .count): return event.measurement
        case let (.count(unit), .steps), let (.quantity(unit), .steps): return isSteps(unit) ? event.measurement : nil
        case let (.quantity(unit), .meters): return distanceFactor(unit).map { event.measurement / $0 }
        case let (.quantity(unit), .kilocalories):
            let lowered = unit.lowercased()
            return lowered.contains("kcal") || lowered.contains("calor") ? event.measurement : nil
        case (.completion, .count), (.completion, .seconds): return 1
        default: return nil
        }
    }

    /// Progress entries for `events`, with ids derived from goal + source + dedup key. Recording the
    /// result twice (or after the source revised a value) leaves exactly one entry per observation.
    /// Yes/no goals get one entry per commitment period, however many observations fell inside it.
    public static func entries(
        from events: [TrackingEvent],
        for goal: Goal,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [ProgressEntry] {
        guard let sourceID = goal.trackingSource, let source = TrackingSource.source(sourceID) else { return [] }
        let since = max(goal.startDate, goal.trackingSince ?? goal.startDate)
        var seen = Set<String>()
        var completionPeriods = Set<Date>()
        return events
            // An observation counts when its period reaches into the goal's life: today's step total
            // belongs to a goal created this evening even though the total is stamped at midday.
            .filter { $0.sourceID == sourceID && $0.periodEnd > since && $0.timestamp <= now }
            .sorted { ($0.timestamp, $0.dedupKey) < ($1.timestamp, $1.dedupKey) }
            .compactMap { event in
                guard seen.insert(event.dedupIdentity).inserted, let value = value(of: event, for: goal) else { return nil }
                let recordedAt = max(event.timestamp, goal.startDate)
                var identity = event.dedupIdentity
                if goal.target.metric == .completion {
                    let period: Date = switch goal.target.cadence {
                    case .daily: calendar.startOfDay(for: recordedAt)
                    case .weekly: calendar.dateInterval(of: .weekOfYear, for: recordedAt)?.start ?? calendar.startOfDay(for: recordedAt)
                    case .monthly: calendar.dateInterval(of: .month, for: recordedAt)?.start ?? calendar.startOfDay(for: recordedAt)
                    case .total: goal.startDate
                    }
                    guard completionPeriods.insert(period).inserted else { return nil }
                    // Keyed by the period, so a later backfill revises this entry instead of adding one.
                    identity = "\(sourceID.rawValue)|completion|\(Int(period.timeIntervalSince1970))"
                }
                return ProgressEntry(
                    id: ProgressEntryID(StableID.uuid("\(goal.id.rawValue.uuidString)|\(identity)")),
                    goalID: goal.id,
                    value: value,
                    recordedAt: recordedAt,
                    source: source.progressSource,
                    evidence: event.isSample ? .unconfirmed : event.evidence,
                    note: event.isSample ? "Sample data (development)" : source.title
                )
            }
    }
}

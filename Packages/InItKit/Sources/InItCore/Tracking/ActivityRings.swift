import Foundation

/// One Activity ring on one day: what was done against the goal Health holds for that ring.
public struct ActivityRingProgress: Sendable, Hashable, Codable {
    public let value: Double
    public let goal: Double

    public init(value: Double, goal: Double) {
        self.value = max(0, value)
        self.goal = goal
    }

    /// 1 is the goal reached. `nil` when the ring has no goal, which is "not measured", not zero.
    public var ratio: Double? {
        goal > 0 ? value / goal : nil
    }

    public var isClosed: Bool {
        (ratio ?? 0) >= 1
    }
}

/// Move, Exercise and Stand for one calendar day, as Apple Health summarises them. Read-only.
///
/// A day Health has no summary for simply has no `ActivityRingDay`: it is "no data", never three
/// empty rings.
public struct ActivityRingDay: Sendable, Hashable, Codable, Identifiable {
    /// Start of the day in the calendar the summary was requested in.
    public let day: Date
    public let move: ActivityRingProgress
    public let exercise: ActivityRingProgress
    public let stand: ActivityRingProgress

    public init(day: Date, move: ActivityRingProgress, exercise: ActivityRingProgress, stand: ActivityRingProgress) {
        self.day = day
        self.move = move
        self.exercise = exercise
        self.stand = stand
    }

    public var id: Date {
        day
    }

    /// Every ring that has a goal is closed, and at least one ring has a goal.
    public var allClosed: Bool {
        let rings = [move, exercise, stand].filter { $0.ratio != nil }
        return !rings.isEmpty && rings.allSatisfy(\.isClosed)
    }

    public var closedCount: Int {
        [move, exercise, stand].filter(\.isClosed).count
    }

    public func ring(for source: TrackingSourceID) -> ActivityRingProgress? {
        switch source {
        case .healthRingMove: move
        case .healthRingExercise: exercise
        case .healthRingStand: stand
        default: nil
        }
    }
}

/// Turns ring days into tracking events: one per ring per day, plus a derived "closed all rings".
public enum ActivityRingEvents {
    public static let ringSources: [TrackingSourceID] = [.healthRingMove, .healthRingExercise, .healthRingStand]

    /// - Returns: events for `source` only. A ring without a goal produces no event; a missing day
    ///   produces nothing. A day whose rings are open still produces its (below one) ratio and a
    ///   closed-all value of 0, which is a real reading, not a gap.
    public static func events(
        from days: [ActivityRingDay],
        source: TrackingSourceID,
        now: Date,
        calendar: Calendar
    ) -> [TrackingEvent] {
        days.sorted { $0.day < $1.day }.compactMap { day in
            let start = calendar.startOfDay(for: day.day)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            let key = TrackingEvent.dayDedupKey(dayStart: start, calendar: calendar)
            let measurement: Double
            let unit: TrackingUnit
            if source == .healthRingsClosed {
                measurement = day.allClosed ? 1 : 0
                unit = .count
            } else if let ring = day.ring(for: source), let ratio = ring.ratio {
                measurement = (ratio * 1000).rounded() / 1000
                unit = .ratio
            } else {
                return nil
            }
            return TrackingEvent(
                id: StableID.uuid("\(source.rawValue)|\(key)"),
                sourceID: source,
                dedupKey: key,
                measurement: measurement,
                unit: unit,
                timestamp: TrackingEvent.dayStamp(start, now: now),
                periodStart: start,
                periodEnd: end,
                evidence: .deviceCorroborated
            )
        }
    }
}

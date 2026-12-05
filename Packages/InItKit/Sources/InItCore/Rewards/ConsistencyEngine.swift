import Foundation

// Thirty days of consistency.
//
// A consistency day is a calendar day on which a person kept a commitment they made. Days add up;
// they are never a streak, so a missed day costs nothing that was already earned. The engine reads
// goals and their recorded progress and nothing else: it never looks at a weight, a calorie count
// or any other body measurement, so no outfit can depend on one.
//
// What counts, per goal:
//
// - Every day: the day counts when that day's target is met.
// - Every week: a day with progress counts, and for goals counted in sessions only as many days as
//   the plan asks for, so training more than planned earns nothing extra. Once the week's target
//   is met the whole week counts: the days the plan left free are part of keeping it.
// - One big target: a day with progress counts.
//
// Per costume track the days of every matching goal are merged, so a calendar day counts once
// however many goals, entries or imported activities fall on it.

/// A calendar day in the person's own calendar, as "2026-11-30". Stored as text so it means the
/// same day wherever and whenever it is read back.
public struct DayKey: RawRepresentable, Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        rawValue = Self.text(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    /// "2026-11-30": the one place a day is written as text (`DayKey`, `CommitmentCalendar.dayKey`, `LocalDay.key`).
    /// The same text `String(format: "%04d-%02d-%02d")` gives, without the format parser, which was a measurable share
    /// of Today's load (Phase 11): every entry of every goal is keyed by its day, several times per load.
    public static func text(year: Int, month: Int, day: Int) -> String {
        guard year >= 0, month >= 0, day >= 0 else {
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
        }
        return padded(year, 4) + "-" + padded(month, 2) + "-" + padded(day, 2)
    }

    /// True for a real "yyyy-MM-dd" date. Anything else is not a day and is never credited.
    public var isValid: Bool {
        let parts = rawValue.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return false }
        return year >= 2000 && (1 ... 12).contains(month) && (1 ... 31).contains(day)
    }

    /// The start of this day in `calendar`.
    public func date(in calendar: Calendar) -> Date? {
        let parts = rawValue.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public var description: String {
        rawValue
    }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum ConsistencyEngine {
    /// Qualifying days an outfit takes.
    public static let requiredDays = 30
    /// Day counts worth a quiet word along the way. The last one is the unlock.
    public static let milestones = [1, 10, 20, 25, 30]

    /// The days on which `goal`'s commitment was kept, from its recorded progress.
    ///
    /// Days are calendar days in the goal's own time zone (`CommitmentCalendar.ownCalendar`), so a
    /// record keeps its day when the device's clock or time zone changes: the ledger only ever
    /// adds, and a record that moved to another day would otherwise be credited twice.
    ///
    /// - Daily goals: scheduled days whose target was met. Rest days ask nothing and earn nothing,
    ///   and take nothing away.
    /// - Weekly and monthly goals: days with real activity in the period. A goal that counts
    ///   sessions credits at most as many days per period as the plan asks for, so training every
    ///   day of a three-a-week plan earns three, and a completed period earns nothing further.
    /// - One-time goals: days progress was made.
    ///
    /// The `calendar` argument is the device's; it is used only for goals without a zone of their own.
    public static func qualifyingDays(for goal: Goal, entries: [ProgressEntry], calendar: Calendar, now: Date) -> Set<DayKey> {
        // Weight plans record weigh-ins. Supportive routines have their own goals and can earn credit.
        guard goal.healthKind?.isWeightManagement != true else { return [] }
        // A ceiling ("at most 2 hours") is kept by doing less; it doesn't earn costume days yet.
        guard !goal.target.isLimit else { return [] }
        let commitments = CommitmentCalendar(calendar: calendar)
        let own = commitments.ownCalendar(for: goal)
        // Qualifying activity only (ADR 0032): one record per id, one per day for day-counted goals.
        let usable = commitments.qualifying(entries, for: goal, asOf: now)
            .filter { $0.value > 0 && commitments.isActive(goal, on: $0.recordedAt) }
            // Days before the target last changed were credited (or not) under the old target.
            .filter { entry in goal.targetSince.map { entry.recordedAt >= own.startOfDay(for: $0) } ?? true }
        var totals: [Date: Double] = [:]
        for entry in usable {
            totals[own.startOfDay(for: entry.recordedAt), default: 0] += entry.value * entry.evidence.progressWeight
        }
        let target = goal.target.value
        var days: Set<Date> = []
        switch goal.target.cadence {
        case .daily:
            days = Set(totals.filter { $0.value >= target && commitments.isScheduled(goal, on: $0.key) }.keys)
        case .total:
            days = Set(totals.keys)
        case .weekly, .monthly:
            days = periodDays(totals: totals, goal: goal, commitments: commitments)
        }
        return Set(days.map { DayKey($0, calendar: own) })
    }

    /// Activity days per week or month, at most the planned number of sessions for goals that count them.
    private static func periodDays(totals: [Date: Double], goal: Goal, commitments: CommitmentCalendar) -> Set<Date> {
        var periods: [String: [Date]] = [:]
        for day in totals.keys {
            periods[commitments.period(for: goal, containing: day).key, default: []].append(day)
        }
        // Sessions are counted one per day, up to the number the plan asks for.
        let planned: Int? = switch goal.target.metric {
        case .count, .completion: max(1, Int(goal.target.value.rounded(.up)))
        case .duration, .quantity: nil
        }
        var result: Set<Date> = []
        for active in periods.values {
            let ordered = active.sorted()
            result.formUnion(planned.map { ordered.prefix($0) } ?? ordered[...])
        }
        return result
    }

    /// Qualifying days per costume track. Goals that share a track are merged: one calendar day
    /// counts once for the track, however many of its goals were kept that day.
    public static func qualifyingDays(
        goals: [Goal],
        entries: [GoalID: [ProgressEntry]],
        catalog: CostumeTrackCatalog = .standard,
        calendar: Calendar,
        now: Date
    ) -> [CostumeTrackID: Set<DayKey>] {
        var result: [CostumeTrackID: Set<DayKey>] = [:]
        for goal in goals {
            guard let track = catalog.track(for: goal) else { continue }
            let days = qualifyingDays(for: goal, entries: entries[goal.id] ?? [], calendar: calendar, now: now)
            guard !days.isEmpty else { continue }
            result[track.id, default: []].formUnion(days)
        }
        return result
    }
}

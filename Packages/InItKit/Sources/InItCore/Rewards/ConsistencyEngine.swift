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
        rawValue = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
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
    public static func qualifyingDays(for goal: Goal, entries: [ProgressEntry], calendar: Calendar, now: Date) -> Set<DayKey> {
        // Weight plans record weigh-ins. Supportive routines have their own goals and can earn credit.
        guard goal.healthKind?.isWeightManagement != true else { return [] }
        let commitments = CommitmentCalendar(calendar: calendar)
        // The same record delivered twice (a re-import, a retried save) is one record.
        var unique: [ProgressEntryID: ProgressEntry] = [:]
        for entry in entries
            where entry.goalID == goal.id && entry.value > 0 && entry.recordedAt >= goal.startDate && entry.recordedAt <= now
            && commitments.isActive(goal, on: entry.recordedAt) {
            unique[entry.id] = entry
        }
        var totals: [Date: Double] = [:]
        for entry in unique.values {
            totals[calendar.startOfDay(for: entry.recordedAt), default: 0] += entry.value * entry.evidence.progressWeight
        }
        let target = goal.target.value
        var days: Set<Date> = []
        switch goal.target.cadence {
        case .daily:
            days = Set(totals.filter { $0.value >= target && commitments.isScheduled(goal, on: $0.key) }.keys)
        case .total:
            days = Set(totals.keys)
        case .weekly:
            days = weeklyDays(totals: totals, goal: goal, calendar: calendar, now: now)
        case .monthly:
            let completed = Set(commitments.completions(for: goal, entries: entries, asOf: now).map(\.periodKey))
            let eligible = unique.values.filter { entry in
                commitments.isActive(goal, on: entry.recordedAt)
                    && completed.contains(commitments.period(for: goal, containing: entry.recordedAt).key)
            }
            days = Set(eligible.map { calendar.startOfDay(for: $0.recordedAt) })
        }
        return Set(days.map { DayKey($0, calendar: calendar) })
    }

    private static func weeklyDays(totals: [Date: Double], goal: Goal, calendar: Calendar, now: Date) -> Set<Date> {
        let target = goal.target.value
        let today = calendar.startOfDay(for: now)
        let firstDay = calendar.startOfDay(for: goal.startDate)
        var weeks: [Date: [Date]] = [:]
        for day in totals.keys {
            let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            weeks[week, default: []].append(day)
        }
        // Sessions are counted one per day, up to the number the plan asks for.
        var planned: Int? = switch goal.target.metric {
        case .count, .completion: max(1, Int(target.rounded(.up)))
        case .duration, .quantity: nil
        }
        var result: Set<Date> = []
        for (week, active) in weeks {
            let ordered = active.sorted()
            result.formUnion(planned.map { ordered.prefix($0) } ?? ordered[...])
            guard ordered.reduce(0, { $0 + (totals[$1] ?? 0) }) >= target else { continue }
            // The plan for the week was kept, so its rest days are part of keeping it. Only days
            // that have arrived, and none from before the goal existed.
            for offset in 0 ..< 7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: week), day >= firstDay, day <= today else { continue }
                result.insert(day)
            }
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

import Foundation

/// The heart of InIt: turns goals and entries into progress. Deterministic, synchronous and
/// dependency-free, so it is trivially testable and reusable from widgets, intents and servers.
///
/// Invariants enforced here:
/// - Every evidence classification counts in full (`EvidenceClassification.progressWeight`).
/// - Entries recorded before the goal's start date are ignored.
/// - Entries after `now` are ignored (clock skew, future-dated syncs).
public struct ProgressionEngine: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    // MARK: Individual

    public func snapshot(for goal: Goal, entries: [ProgressEntry], asOf now: Date) -> ProgressSnapshot {
        let relevant = entries.filter { $0.goalID == goal.id && $0.recordedAt >= goal.startDate && $0.recordedAt <= now }
        let period = currentPeriod(for: goal, asOf: now)
        let inPeriod = relevant.filter { period.contains($0.recordedAt) }

        var breakdown: [EvidenceClassification: Double] = [:]
        var accumulated = 0.0
        for entry in inPeriod {
            let weighted = entry.value * entry.evidence.progressWeight
            accumulated += weighted
            breakdown[entry.evidence, default: 0] += weighted
        }

        return ProgressSnapshot(
            goalID: goal.id,
            periodStart: period.start,
            periodEnd: period.end,
            accumulatedValue: accumulated,
            targetValue: goal.target.value,
            currentStreak: goal.target.cadence.isRecurring ? streak(for: goal, entries: relevant, asOf: now) : nil,
            evidenceBreakdown: breakdown,
            entryCount: inPeriod.count
        )
    }

    // MARK: Collective

    public func collective(_ snapshots: [ProgressSnapshot]) -> CollectiveSnapshot {
        guard !snapshots.isEmpty else {
            return CollectiveSnapshot(participantCount: 0, completedCount: 0, averageCompletion: 0, totalAccumulated: 0)
        }
        let completed = snapshots.filter(\.isComplete).count
        let average = snapshots.reduce(0) { $0 + $1.completionFraction } / Double(snapshots.count)
        let total = snapshots.reduce(0) { $0 + $1.accumulatedValue }
        return CollectiveSnapshot(
            participantCount: snapshots.count,
            completedCount: completed,
            averageCompletion: average,
            totalAccumulated: total
        )
    }

    // MARK: Periods

    /// A half-open interval `[start, end)`; `end == nil` means unbounded.
    struct Period: Sendable {
        let start: Date
        let end: Date?

        func contains(_ date: Date) -> Bool {
            guard date >= start else { return false }
            guard let end else { return true }
            return date < end
        }
    }

    func currentPeriod(for goal: Goal, asOf now: Date) -> Period {
        switch goal.target.cadence {
        case .daily:
            let start = calendar.startOfDay(for: now)
            return Period(start: start, end: calendar.date(byAdding: .day, value: 1, to: start))
        case .weekly:
            let interval = calendar.dateInterval(of: .weekOfYear, for: now)
                ?? DateInterval(start: calendar.startOfDay(for: now), duration: 7 * 86_400)
            return Period(start: interval.start, end: interval.end)
        case let .total(deadline):
            return Period(start: goal.startDate, end: deadline)
        }
    }

    private func previousPeriod(before period: Period, cadence: GoalCadence) -> Period? {
        let component: Calendar.Component
        switch cadence {
        case .daily: component = .day
        case .weekly: component = .weekOfYear
        case .total: return nil
        }
        guard let start = calendar.date(byAdding: component, value: -1, to: period.start) else { return nil }
        return Period(start: start, end: period.start)
    }

    // MARK: Streaks

    /// Counts consecutive met periods ending at the current period. If the current period is not
    /// yet met, the streak is still alive and counts from the previous period, so a user who has
    /// not checked in *yet today* does not see their streak vanish at midnight.
    func streak(for goal: Goal, entries: [ProgressEntry], asOf now: Date) -> Int {
        let target = goal.target.value
        var period = currentPeriod(for: goal, asOf: now)
        var count = 0

        func total(in period: Period) -> Double {
            entries.filter { period.contains($0.recordedAt) }.reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
        }

        if total(in: period) >= target {
            count += 1
        }
        // Walk backwards until a period misses the target or we pass the goal's start.
        var guardCounter = 0
        while let previous = previousPeriod(before: period, cadence: goal.target.cadence), guardCounter < 10_000 {
            guardCounter += 1
            guard let end = previous.end, end > goal.startDate else { break }
            if total(in: previous) >= target {
                count += 1
                period = previous
            } else {
                break
            }
        }
        return count
    }
}

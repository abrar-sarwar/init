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
        // Counted the way the goal's calendar counts them (once per day for day-counted goals).
        let relevant = commitments.qualifying(entries, for: goal, asOf: now)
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
            currentStreak: goal.target.cadence.isRecurring && !goal.target.isLimit ? streak(for: goal, entries: relevant, asOf: now) : nil,
            evidenceBreakdown: breakdown,
            entryCount: inPeriod.count,
            isLimit: goal.target.isLimit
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

    /// The goal's calendar: its periods and which days it is scheduled on.
    public var commitments: CommitmentCalendar {
        CommitmentCalendar(calendar: calendar)
    }

    /// The period `now` falls in, by the goal's own calendar and time zone (`CommitmentCalendar`).
    func currentPeriod(for goal: Goal, asOf now: Date) -> Period {
        let period = commitments.period(for: goal, containing: now)
        return Period(start: period.start, end: period.end)
    }

    // MARK: Streaks

    /// Counts consecutive met periods ending at the current period. If the current period is not
    /// yet met, the streak is still alive and counts from the previous period, so a user who has
    /// not checked in *yet today* does not see their streak vanish at midnight.
    func streak(for goal: Goal, entries: [ProgressEntry], asOf now: Date) -> Int {
        let target = goal.target.value
        let commitments = commitments
        var period = commitments.period(for: goal, containing: now)
        var count = 0

        // `qualifying` hands over entries oldest first, so a period's entries are one run of the array, found by
        // binary search. Before, every period walked back filtered every entry: a year-long daily streak read a
        // year of entries 365 times. Unsorted input (no caller passes it) keeps the old filter. The run is summed
        // in array order, as the filter did, so totals are identical to the last bit.
        let isSorted = zip(entries, entries.dropFirst()).allSatisfy { $0.recordedAt <= $1.recordedAt }
        func firstIndex(notBefore date: Date) -> Int {
            var low = 0
            var high = entries.count
            while low < high {
                let middle = (low + high) / 2
                if entries[middle].recordedAt < date {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }
        func total(in period: CommitmentPeriod) -> Double {
            guard isSorted else {
                return entries.filter { period.contains($0.recordedAt) }.reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
            }
            let start = firstIndex(notBefore: period.start)
            let end = max(start, period.end.map(firstIndex(notBefore:)) ?? entries.count)
            return entries[start ..< end].reduce(0) { $0 + $1.value * $1.evidence.progressWeight }
        }

        if total(in: period) >= target {
            count += 1
        }
        // Walk backwards until a scheduled period misses the target or we pass the goal's start.
        var guardCounter = 0
        while let previous = commitments.period(before: period, for: goal), guardCounter < 10_000 {
            guardCounter += 1
            guard let end = previous.end, end > goal.startDate else { break }
            period = previous
            if total(in: previous) >= target {
                count += 1
            } else if commitments.isRestDay(goal, on: previous.start) {
                // A scheduled rest day asks for nothing, so it neither adds to a streak nor ends one.
                continue
            } else {
                break
            }
        }
        return count
    }
}

import Foundation
import Testing
@testable import InItCore

/// Phase 11: streaks find each period's entries by binary search over the sorted entries instead of filtering every
/// entry once per period. The answer must be the same as the filter's, for every shape of goal.
@Suite("Streaks: binary search gives the filter's answer")
struct StreakSearchTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private let now = Date(timeIntervalSince1970: 1_795_996_800 + 18 * 3600)

    @Test("Random histories: sorted (searched) and shuffled (filtered) give the same streak")
    func sameAnswer() {
        let engine = ProgressionEngine(calendar: Self.calendar)
        var generator = SeededGenerator(seed: 11)
        let targets: [GoalTarget] = [
            GoalTarget(metric: .completion, value: 1, cadence: .daily),
            GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly),
            GoalTarget(metric: .quantity(unitLabel: "minutes"), value: 30, cadence: .daily),
            GoalTarget(metric: .count(unitLabel: "times"), value: 8, cadence: .monthly),
        ]
        for round in 0 ..< 60 {
            let target = targets[round % targets.count]
            let start = now.addingTimeInterval(-Double(40 + round * 3) * 86_400)
            let goal = Goal(ownerID: UserID(), title: "Goal", category: .fitness, target: target, createdAt: start)
            var entries: [ProgressEntry] = []
            let days = Int(now.timeIntervalSince(start) / 86_400)
            for day in 0 ... days where Int.random(in: 0 ..< 10, using: &generator) < 8 {
                for _ in 0 ..< Int.random(in: 1 ... 3, using: &generator) {
                    entries.append(ProgressEntry(
                        goalID: goal.id, value: Double(Int.random(in: 1 ... 25, using: &generator)),
                        recordedAt: start.addingTimeInterval(Double(day) * 86_400 + Double(Int.random(in: 0 ..< 86_400, using: &generator)))
                    ))
                }
            }
            let sorted = entries.sorted { $0.recordedAt < $1.recordedAt }
            var shuffled = sorted
            shuffled.shuffle(using: &generator)
            if shuffled == sorted, shuffled.count > 1 {
                shuffled.swapAt(0, shuffled.count - 1)
            }
            // Whole-number values, so the filter's different summing order can't change a total.
            #expect(
                engine.streak(for: goal, entries: sorted, asOf: now) == engine.streak(for: goal, entries: shuffled, asOf: now),
                "round \(round), \(target.cadence)"
            )
        }
    }

    @Test("Period boundaries: an entry exactly at a period's start belongs to it, one at its end to the next")
    func boundaries() {
        let engine = ProgressionEngine(calendar: Self.calendar)
        let today = Self.calendar.startOfDay(for: now)
        let goal = Goal(
            ownerID: UserID(), title: "Daily", category: .fitness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: today.addingTimeInterval(-10 * 86_400)
        )
        // Midnight of each of the last four days: each starts its own day.
        let entries = (1 ... 4).reversed().map { ProgressEntry(
            goalID: goal.id,
            value: 1,
            recordedAt: today.addingTimeInterval(-Double($0) * 86_400)
        ) }
        #expect(engine.streak(for: goal, entries: entries, asOf: now) == 4)
        #expect(engine.streak(for: goal, entries: entries.reversed(), asOf: now) == 4)
    }
}

/// A small deterministic generator (SplitMix64), so a failure can be replayed.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}

@Suite("Day keys: the fast text is the format's text")
struct DayKeyTextTests {
    @Test("Same text as String(format:) for ordinary and edge values")
    func sameText() {
        for year in [0, 1, 9, 10, 99, 100, 999, 1000, 2026, 9999, 10_000, 123_456] {
            for month in [0, 1, 9, 10, 12, 99, 100] {
                for day in [0, 1, 9, 10, 31, 99, 100] {
                    #expect(DayKey.text(year: year, month: month, day: day) == String(format: "%04d-%02d-%02d", year, month, day))
                }
            }
        }
        #expect(DayKey.text(year: -5, month: 1, day: 2) == String(format: "%04d-%02d-%02d", -5, 1, 2))
    }

    @Test("Every key path writes the same day the same way")
    func onePlace() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let date = Date(timeIntervalSince1970: 1_795_996_800)
        #expect(DayKey(date, calendar: calendar).rawValue == "2026-11-30")
        #expect(CommitmentCalendar.dayKey(date, calendar) == "2026-11-30")
        #expect(LocalDay(year: 2026, month: 11, day: 30).key == "2026-11-30")
    }
}

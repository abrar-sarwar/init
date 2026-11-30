import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("ProgressionEngine")
struct ProgressionEngineTests {
    let engine = ProgressionEngine(calendar: Self.utcCalendar)
    let now = DevelopmentFixtures.referenceDate
    let owner = DevelopmentFixtures.currentUserID

    static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(daysAgo: Double, hour: Double = 9) -> Date {
        now.addingTimeInterval(-daysAgo * 86_400 + (hour - 9) * 3600)
    }

    @Test("Daily goal accumulates only today's entries")
    func dailyAccumulation() {
        let goal = Goal(
            ownerID: owner,
            title: "Read",
            category: .hobby,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 10, cadence: .daily),
            createdAt: date(daysAgo: 10)
        )
        let entries = [
            ProgressEntry(goalID: goal.id, value: 4, recordedAt: date(daysAgo: 0, hour: 7)),
            ProgressEntry(goalID: goal.id, value: 3, recordedAt: date(daysAgo: 0, hour: 8)),
            ProgressEntry(goalID: goal.id, value: 50, recordedAt: date(daysAgo: 1)), // yesterday, excluded
        ]
        let snapshot = engine.snapshot(for: goal, entries: entries, asOf: now)
        #expect(snapshot.accumulatedValue == 7)
        #expect(snapshot.completionFraction == 0.7)
        #expect(snapshot.isComplete == false)
        #expect(snapshot.entryCount == 2)
    }

    @Test("Completion fraction clamps at 1 while raw ratio does not")
    func overachievement() {
        let goal = Goal(
            ownerID: owner,
            title: "Walk",
            category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 100, cadence: .daily),
            createdAt: date(daysAgo: 1)
        )
        let entries = [ProgressEntry(goalID: goal.id, value: 150, recordedAt: now)]
        let snapshot = engine.snapshot(for: goal, entries: entries, asOf: now)
        #expect(snapshot.completionFraction == 1)
        #expect(snapshot.rawRatio == 1.5)
        #expect(snapshot.isComplete)
    }

    @Test("Self-reported and unconfirmed evidence count fully — missing evidence is never a penalty")
    func evidenceNeverDiscounts() {
        let goal = Goal(
            ownerID: owner,
            title: "Practice",
            category: .creative,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 4, cadence: .daily),
            createdAt: date(daysAgo: 1)
        )
        let entries = [
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .healthKit),
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .manual),
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .integration(name: "test"), evidence: .inferred),
            ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .manual, evidence: .unconfirmed),
        ]
        let snapshot = engine.snapshot(for: goal, entries: entries, asOf: now)
        #expect(snapshot.isComplete)
        #expect(snapshot.evidenceBreakdown.count == 4)
        for classification in EvidenceClassification.allCases {
            #expect(classification.progressWeight == 1)
        }
    }

    @Test("Entries before the goal start or in the future are ignored")
    func boundaryFiltering() {
        let goal = Goal(
            ownerID: owner,
            title: "Save",
            category: .finance,
            target: GoalTarget(metric: .quantity(unitLabel: "dollars"), value: 100, cadence: .total(deadline: nil)),
            createdAt: date(daysAgo: 5)
        )
        let entries = [
            ProgressEntry(goalID: goal.id, value: 10, recordedAt: date(daysAgo: 6)), // before start
            ProgressEntry(goalID: goal.id, value: 20, recordedAt: date(daysAgo: 2)),
            ProgressEntry(goalID: goal.id, value: 30, recordedAt: now.addingTimeInterval(60)), // future
        ]
        let snapshot = engine.snapshot(for: goal, entries: entries, asOf: now)
        #expect(snapshot.accumulatedValue == 20)
        #expect(snapshot.currentStreak == nil, "streaks are undefined for one-off totals")
        #expect(snapshot.periodEnd == nil)
    }

    @Test("Streak counts consecutive met days and survives an unmet current day")
    func dailyStreak() {
        let goal = Goal(
            ownerID: owner,
            title: "Spanish",
            category: .education,
            target: GoalTarget(metric: .duration, value: 600, cadence: .daily),
            createdAt: date(daysAgo: 30)
        )
        var entries: [ProgressEntry] = []
        for day in 1 ... 5 { // yesterday back five days, nothing yet today
            entries.append(ProgressEntry(goalID: goal.id, value: 600, recordedAt: date(daysAgo: Double(day))))
        }
        entries.append(ProgressEntry(goalID: goal.id, value: 600, recordedAt: date(daysAgo: 7))) // gap at day 6

        let snapshot = engine.snapshot(for: goal, entries: entries, asOf: now)
        #expect(snapshot.currentStreak == 5)
        #expect(snapshot.isComplete == false)

        let withToday = entries + [ProgressEntry(goalID: goal.id, value: 600, recordedAt: now)]
        #expect(engine.snapshot(for: goal, entries: withToday, asOf: now).currentStreak == 6)
    }

    @Test("Weekly cadence uses calendar weeks")
    func weeklyPeriod() throws {
        let goal = Goal(
            ownerID: owner,
            title: "Run",
            category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly),
            createdAt: date(daysAgo: 60)
        )
        let snapshot = engine.snapshot(for: goal, entries: [], asOf: now)
        let interval = try #require(Self.utcCalendar.dateInterval(of: .weekOfYear, for: now))
        #expect(snapshot.periodStart == interval.start)
        #expect(snapshot.periodEnd == interval.end)
    }

    @Test("Collective snapshot aggregates participants")
    func collective() {
        let goal = Goal(
            ownerID: owner,
            title: "Any",
            category: .other,
            target: GoalTarget(metric: .count(unitLabel: "x"), value: 2, cadence: .daily),
            createdAt: date(daysAgo: 1)
        )
        let full = engine.snapshot(for: goal, entries: [ProgressEntry(goalID: goal.id, value: 2, recordedAt: now)], asOf: now)
        let half = engine.snapshot(for: goal, entries: [ProgressEntry(goalID: goal.id, value: 1, recordedAt: now)], asOf: now)
        let result = engine.collective([full, half])
        #expect(result.participantCount == 2)
        #expect(result.completedCount == 1)
        #expect(result.averageCompletion == 0.75)
        #expect(result.totalAccumulated == 3)
        #expect(engine.collective([]).participantCount == 0)
    }

    @Test("Fixtures produce the expected headline numbers", arguments: [
        (DevelopmentFixtures.spanishGoal.id, true, 4),
        (DevelopmentFixtures.readingGoal.id, false, 0),
    ])
    func fixtureSanity(goalID: GoalID, complete: Bool, streak: Int) throws {
        let goal = try #require(DevelopmentFixtures.goals.first { $0.id == goalID })
        let snapshot = engine.snapshot(for: goal, entries: DevelopmentFixtures.entries, asOf: now)
        #expect(snapshot.isComplete == complete)
        #expect(snapshot.currentStreak == streak)
    }
}

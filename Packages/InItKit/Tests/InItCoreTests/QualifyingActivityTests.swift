import Foundation
import InItCore
import Testing

/// ADR 0032: recorded activity, qualifying activity, goal progress and completion events are kept
/// apart, and every feature that turns a person's entries into progress reads the same qualifying
/// activity. The scenario is the one from the stabilization brief: five gym visits logged on Monday.
@Suite("One source of truth for goal progress")
struct QualifyingActivityTests {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private let engine = ProgressionEngine(calendar: Self.utc)
    private let me = UserID()
    private let circle = CircleID()

    /// Monday 30 November 2026, 00:00 UTC, plus `day` days and `hour` hours.
    private func at(_ day: Int, _ hour: Double = 12) -> Date {
        Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
    }

    private var gym: Goal {
        Goal(
            id: GoalID(UUID(uuidString: "6A9F2C10-0000-4000-8000-000000000001")!),
            ownerID: me, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 5, cadence: .weekly),
            visibility: .circles, createdAt: at(-30), sharedWith: [circle]
        )
    }

    /// Five visits on Monday morning, a few minutes apart.
    private func mondayVisits(_ goal: Goal) -> [ProgressEntry] {
        (0 ..< 5).map { ProgressEntry(goalID: goal.id, value: 1, recordedAt: at(0, 9 + Double($0) * 0.1)) }
    }

    @Test("Five visits on Monday: the goal shows 1 of 5 and nothing completes")
    func personalGoal() {
        let goal = gym
        let entries = mondayVisits(goal)
        let status = engine.commitments.status(for: goal, entries: entries, asOf: at(0, 20))
        #expect(status.accumulated == 1 && status.target == 5)
        #expect(engine.snapshot(for: goal, entries: entries, asOf: at(0, 20)).accumulatedValue == 1)
        #expect(engine.commitments.completions(for: goal, entries: entries, asOf: at(6, 20)).isEmpty)
        #expect(engine.commitments.qualifying(entries, for: goal, asOf: at(0, 20)).count == 1)
        #expect(entries.count == 5, "the recorded activity is untouched")
    }

    @Test("The circle sees the same 1 of 5")
    func circleProgress() {
        let goal = gym
        let shared = CircleGoal(circleID: circle, title: "Train together", category: .fitness, createdBy: me, createdAt: at(-30))
        let input = CollectiveEngine.Input(
            share: CommitmentShare(circleID: circle, circleGoalID: shared.id, goalID: goal.id, ownerID: me, sharedAt: at(-20)),
            goal: goal, entries: mondayVisits(goal)
        )
        let progress = CollectiveEngine(progression: engine).progress(for: shared, inputs: [input], members: [me], asOf: at(0, 20))
        let mine = progress.contributions.first { $0.ownerID == me }
        #expect(abs((mine?.fraction ?? 0) - 0.2) < 1e-9, "1 of 5 sessions, not 5 of 5")
    }

    @Test("A sessions challenge counts one qualifying day")
    func challenge() {
        let goal = gym
        let challenge = Challenge(
            circleID: nil, creatorID: me, title: "Gym week", startDate: at(-1), endDate: at(13),
            kind: .collective, measure: .sessions(unitLabel: "sessions"), target: 10, categories: [.fitness]
        )
        let contributions = GroupChallengeRules.contributions(
            to: challenge, goals: [goal], entries: [goal.id: mondayVisits(goal)], now: at(0, 20), calendar: Self.utc
        )
        #expect(contributions.reduce(0) { $0 + $1.amount } == 1)
    }

    @Test("Costume rewards and the activity log don't count a burst of taps as a completed week")
    func rewardsAndLog() {
        let goal = gym
        let monday = mondayVisits(goal)
        // Monday was a real gym day: one qualifying day for costume progress, not five.
        #expect(ConsistencyEngine.qualifyingDays(for: goal, entries: monday, calendar: Self.utc, now: at(6, 20)) == [DayKey(
            at(0),
            calendar: Self.utc
        )])
        let log = ActivityLogBuilder.items(from: .init(goals: [goal], entries: [goal.id: monday]), engine: engine, now: at(6, 20))
        #expect(!log.contains { $0.kind == .goalCompletion })

        // Five real gym days do complete it, everywhere, once.
        let week = (0 ..< 5).map { ProgressEntry(goalID: goal.id, value: 1, recordedAt: at($0, 18)) } + monday
        #expect(engine.commitments.completions(for: goal, entries: week, asOf: at(6, 20)).count == 1)
        let weekLog = ActivityLogBuilder.items(from: .init(goals: [goal], entries: [goal.id: week]), engine: engine, now: at(6, 20))
        #expect(weekLog.filter { $0.kind == .goalCompletion }.count == 1)
        #expect(weekLog.first { $0.kind == .goalCompletion }?.timestamp == at(4, 18), "completed on Friday, the fifth day")
    }

    @Test("Wrapped tells recorded activity from what counted")
    func wrapped() throws {
        let goal = gym
        let period = try #require(WrappedPeriod.containing(at(2), kind: .week, calendar: Self.utc))
        let report = WrappedBuilder(engine: engine).report(
            for: period, input: WrappedInput(goals: [goal], entries: [goal.id: mondayVisits(goal)]), now: at(6, 20)
        )
        let counted = try #require(report.stat("activity.counted"))
        #expect(counted.value == "1")
        #expect(counted.detail == "5 logged in all.")
        #expect(report.stat("commitments.completed") == nil, "no completed week to report")
    }

    @Test("The same entry delivered twice is one entry, for every goal shape")
    func redelivery() {
        let reading = Goal(
            ownerID: me, title: "Read", category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 30, cadence: .daily), createdAt: at(-30)
        )
        let entry = ProgressEntry(goalID: reading.id, value: 20, recordedAt: at(0, 9))
        var edited = entry
        edited.value = 25
        let qualifying = engine.commitments.qualifying([entry, edited], for: reading, asOf: at(0, 20))
        #expect(qualifying.map(\.value) == [25], "the later copy wins, as it does when recording")
    }

    @Test("A workout logged by hand and then imported from Apple Health counts once, even when sessions are counted")
    func manualThenImportedWorkout() {
        let sessions = Goal(
            ownerID: me, title: "Workouts", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "workouts"), value: 4, cadence: .weekly, countsOncePerDay: false),
            tracking: .automaticWhenAuthorized, trackingSource: .healthWorkouts, createdAt: at(-30)
        )
        let manual = ProgressEntry(goalID: sessions.id, value: 1, recordedAt: at(0, 7), source: .manual)
        let imported = ProgressEntry(
            goalID: sessions.id,
            value: 1,
            recordedAt: at(0, 7.5),
            source: .healthKit,
            evidence: .deviceCorroborated
        )
        let tuesdayByHand = ProgressEntry(goalID: sessions.id, value: 1, recordedAt: at(1, 7), source: .manual)
        let status = engine.commitments.status(for: sessions, entries: [manual, imported, tuesdayByHand], asOf: at(1, 20))
        #expect(status.accumulated == 2, "Monday once (Health's record), Tuesday by hand")
        // Two real Health workouts on one day still count twice when sessions are counted.
        let second = ProgressEntry(goalID: sessions.id, value: 1, recordedAt: at(0, 18), source: .healthKit, evidence: .deviceCorroborated)
        #expect(engine.commitments.status(for: sessions, entries: [manual, imported, second], asOf: at(0, 20)).accumulated == 2)
    }
}

import Foundation
import InItCore
import Testing

@Suite("Milo on Today, and the recap")
struct MiloMomentsTests {
    @Test("Milo's Today line follows the real state of the day, in the approved words")
    func todayLines() {
        #expect(MiloMoments.today(TodayMoment(commitments: 0, completed: 0, hour: 9)).line == "Something good starts here.")
        #expect(MiloMoments.today(TodayMoment(commitments: 3, completed: 0, hour: 8)).line == "Ready for a little progress?")
        #expect(MiloMoments.today(TodayMoment(commitments: 3, completed: 0, hour: 15)).line == "One small step is enough to get started.")
        #expect(MiloMoments.today(TodayMoment(commitments: 3, completed: 1, hour: 15)).line == "Look at us making progress!")
        #expect(MiloMoments.today(TodayMoment(commitments: 3, completed: 3, hour: 15)).line == "You did what you came here to do.")
        let late = MiloMoments.today(TodayMoment(commitments: 3, completed: 1, hour: 22, openDaily: 2))
        #expect(late.line == "Tomorrow is another chance. We can adjust the plan if you want.")
    }

    @Test("Progress is never invented: the count of completed goals can't exceed the goals there are")
    func neverFabricates() {
        let moment = TodayMoment(commitments: 2, completed: 9, hour: 10)
        #expect(moment.completed == 2)
        #expect(TodayMoment(commitments: -1, completed: -4, hour: 10).commitments == 0)
    }

    @Test("A missed day is met with an open door, never disappointment")
    func neverShames() {
        let late = MiloMoments.today(TodayMoment(commitments: 4, completed: 0, hour: 23, openDaily: 4))
        #expect(late.cue == .relaxed)
        #expect(late.cue != .concerned)
        for hour in 0 ..< 24 {
            for completed in 0 ... 3 {
                let reaction = MiloMoments.today(TodayMoment(commitments: 3, completed: completed, hour: hour, openDaily: 3 - completed))
                let line = (reaction.line ?? "").lowercased()
                for phrase in ["missed", "failed", "behind", "should have", "disappoint", "lazy", "streak lost"] {
                    #expect(!line.contains(phrase), "\"\(line)\" at \(hour):00")
                }
                #expect(![MiloCue.concerned, .sleepy].contains(reaction.cue), "Milo doesn't look let down at \(hour):00")
            }
        }
        // Late at night with only weekly goals open, nothing is "missed".
        #expect(MiloMoments.today(TodayMoment(commitments: 2, completed: 0, hour: 23, openDaily: 0)).line == MiloMoments.notStarted)
    }

    @Test("Celebrations are sized to the moment")
    func checkIns() {
        let first = MiloMoments.checkIn(.init(isFirstEver: true, completedGoal: false, completedEverything: false, goalTitle: "Read"))
        #expect(first.line == "Look at that. We started!")
        #expect(first.flourish == .confetti)
        let done = MiloMoments.checkIn(.init(isFirstEver: false, completedGoal: true, completedEverything: false, goalTitle: "Read"))
        #expect(done.cue == .celebrating)
        #expect(done.flourish == .confetti)
        let everything = MiloMoments.checkIn(.init(isFirstEver: false, completedGoal: true, completedEverything: true, goalTitle: "Read"))
        #expect(everything.line == MiloMoments.allDone)
        let small = MiloMoments.checkIn(.init(isFirstEver: false, completedGoal: false, completedEverything: false, goalTitle: "Read"))
        #expect(small.flourish == .hop, "an ordinary check-in gets a hop, not confetti")
        #expect(small.cue == .happy)
    }

    @Test("Milo's word on a goal follows its real progress and is encouraging at every stage")
    func goalLines() {
        func snapshot(_ value: Double, of target: Double = 10, streak: Int? = nil, entries: Int = 0) -> ProgressSnapshot {
            ProgressSnapshot(
                goalID: GoalID(), periodStart: Date(timeIntervalSince1970: 0), periodEnd: nil, accumulatedValue: value,
                targetValue: target, currentStreak: streak, evidenceBreakdown: [:], entryCount: entries
            )
        }
        let untouched = MiloMoments.goal(snapshot(0))
        #expect(untouched.line == "Start with something small. It counts.")
        #expect(MiloMoments.goal(snapshot(2, entries: 1)).line == "You're on your way. Keep it small and doable.")
        #expect(MiloMoments.goal(snapshot(6, entries: 3)).cue == .encouraging)
        #expect(MiloMoments.goal(snapshot(4, streak: 5, entries: 9)).line == "5 in a row. Easy days count too.")
        let done = MiloMoments.goal(snapshot(10, streak: 5, entries: 9))
        #expect(done.cue == .proud && done.line == "Done for this period. Enjoy that.", "finishing outranks the streak")
        // No progress is never met with a let-down face, and no line ever claims a number that isn't there.
        for value in [0.0, 1, 5, 9, 10, 15] {
            let reaction = MiloMoments.goal(snapshot(value, streak: 0, entries: Int(value)))
            #expect(![MiloCue.concerned, .sleepy].contains(reaction.cue))
            #expect(reaction.line?.contains("0 in a row") == false)
        }
    }

    @Test("While shaping a goal Milo keeps it realistic, and reassures when editing")
    func goalEditorGuidance() {
        #expect(MiloMoments.goalEditor(hasTitle: false, isEditing: false).line == "Start with something you can realistically keep doing.")
        #expect(MiloMoments.goalEditor(hasTitle: true, isEditing: false).line == "You can always adjust this later.")
        let editing = MiloMoments.goalEditor(hasTitle: true, isEditing: true)
        #expect(editing.line == "Change whatever stopped fitting. Your history stays.")
        #expect(editing.haptic == nil && editing.flourish == nil, "guidance is quiet: no haptics, no flourish")
    }

    @Test("A circle's line is only said when there is something true to say")
    func circleLine() {
        #expect(MiloMoments.circleLine(name: "The Lock-In", completedToday: 8) == "The Lock-In completed 8 commitments today.")
        #expect(MiloMoments.circleLine(name: "The Lock-In", completedToday: 1) == "The Lock-In completed 1 commitment today.")
        #expect(MiloMoments.circleLine(name: "The Lock-In", completedToday: 0) == nil)
    }

    // MARK: Recap

    private let now = Date(timeIntervalSince1970: 1_796_288_400)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func daysAgo(_ days: Double) -> Date {
        now.addingTimeInterval(-days * 86_400)
    }

    @Test("A recap counts only what was recorded")
    func recapCounts() {
        let owner = UserID()
        let study = Goal(
            ownerID: owner, title: "Study", category: .education,
            target: GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily), createdAt: daysAgo(10)
        )
        let runs = Goal(
            ownerID: owner, title: "Run", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly), createdAt: daysAgo(10)
        )
        let entries: [GoalID: [ProgressEntry]] = [
            study.id: (0 ..< 4).map { ProgressEntry(goalID: study.id, value: 25 * 60, recordedAt: daysAgo(Double($0))) },
            runs.id: [ProgressEntry(goalID: runs.id, value: 1, recordedAt: daysAgo(1))],
        ]
        let recap = ProgressRecap(goals: [study, runs], entries: entries, now: now, engine: ProgressionEngine(calendar: calendar))
        #expect(recap.checkIns == 5)
        #expect(recap.activeDays == 4)
        #expect(recap.goals == 2)
        #expect(recap.minutes == 100)
        #expect(recap.bestStreak == 4)
        #expect(recap.goalsDoneNow == 1)
        #expect(recap.topCategory == .education)
        #expect(recap.since == calendar.startOfDay(for: daysAgo(3)))
        #expect(recap.headline == "Look how far you've grown.")
        #expect(recap.highlights.map(\.value).contains("5"))
        let noZeros = recap.highlights.allSatisfy { $0.value != "0" }
        #expect(noZeros)
    }

    @Test("An empty history gives an honest empty recap")
    func recapEmpty() {
        let goal = Goal(ownerID: UserID(), title: "Read", category: .reading, target: .completion())
        let recap = ProgressRecap(goals: [goal], entries: [:], now: now, engine: ProgressionEngine(calendar: calendar))
        #expect(recap.isEmpty)
        #expect(recap.since == nil)
        #expect(recap.checkIns == 0 && recap.activeDays == 0 && recap.minutes == 0 && recap.bestStreak == 0)
        #expect(recap.headline == "Every big thing starts somewhere.")
        #expect(recap.highlights.map(\.label) == ["goal in motion"])
    }

    @Test("Entries for goals that aren't yours, or dated in the future, are not counted")
    func recapScope() {
        let mine = Goal(ownerID: UserID(), title: "Mine", category: .reading, target: .completion())
        let other = GoalID()
        let entries: [GoalID: [ProgressEntry]] = [
            mine.id: [
                ProgressEntry(goalID: mine.id, value: 1, recordedAt: daysAgo(1)),
                ProgressEntry(goalID: mine.id, value: 1, recordedAt: now.addingTimeInterval(86_400)),
            ],
            other: [ProgressEntry(goalID: other, value: 1, recordedAt: daysAgo(1))],
        ]
        let recap = ProgressRecap(goals: [mine], entries: entries, now: now, engine: ProgressionEngine(calendar: calendar))
        #expect(recap.checkIns == 1)
    }

    @Test("Headlines are earned: showing up for a week, or many small steps")
    func recapHeadlines() {
        let goal = Goal(ownerID: UserID(), title: "Read", category: .reading, target: .completion(), createdAt: daysAgo(30))
        let week = [goal.id: (0 ..< 7).map { ProgressEntry(goalID: goal.id, value: 1, recordedAt: daysAgo(Double($0))) }]
        #expect(ProgressRecap(goals: [goal], entries: week, now: now, engine: ProgressionEngine(calendar: calendar))
            .headline == "You kept showing up.")
        let many = [goal.id: (0 ..< 10).map { ProgressEntry(goalID: goal.id, value: 1, recordedAt: daysAgo(Double($0 % 3))) }]
        #expect(ProgressRecap(goals: [goal], entries: many, now: now, engine: ProgressionEngine(calendar: calendar))
            .headline == "Small steps added up.")
    }

    @Test("A circle's recap is totals only")
    func circleRecap() {
        let recap = CircleRecap(
            circleName: "Study Lock-In",
            memberCount: 268,
            contributors: 2,
            sharedGoals: 3,
            checkIns: 12,
            goalsDoneNow: 1
        )
        #expect(recap.headline == "Better together.")
        #expect(recap.highlights.map(\.label) == ["shared check-ins", "goals shared", "done this period", "members"])
        let quiet = CircleRecap(circleName: "New", memberCount: 1, contributors: 0, sharedGoals: 0, checkIns: 0, goalsDoneNow: 0)
        #expect(quiet.isEmpty)
        #expect(quiet.headline == "Growing starts together.")
        #expect(CircleRecap(circleName: "x", memberCount: -3, contributors: 0, sharedGoals: 0, checkIns: -1, goalsDoneNow: 0).checkIns == 0)
    }
}

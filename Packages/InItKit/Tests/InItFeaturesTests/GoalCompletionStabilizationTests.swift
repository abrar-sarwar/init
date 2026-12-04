import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// A clock the test moves by hand.
private final class StabilizationClock: DateProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) {
        current = date
    }

    func now() -> Date {
        lock.withLock { current }
    }

    func set(_ date: Date) {
        lock.withLock { current = date }
    }
}

/// Phase 1 of the stabilization pass (docs/STABILIZATION_REPORT.md): weekly commitments, completion
/// celebrations, duplicate taps and which goals offer a manual check-in at all.
@Suite("Stabilization: goal frequency, completion and check-ins")
@MainActor
struct GoalCompletionStabilizationTests {
    private static let zone = TimeZone(identifier: "America/New_York")!

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 1
        return calendar
    }

    /// December 2026. The week of Sunday 6 December runs to Saturday 12 December.
    private func at(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, month: Int = 12) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func dependencies(clock: StabilizationClock) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("stabilize-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.completions = LocalCompletionRepository(store: store)
        deps.dateProvider = clock
        deps.engine = ProgressionEngine(calendar: Self.calendar)
        deps.tracking = TrackingServices(providers: [])
        return deps
    }

    /// "Go to the gym 5 times a week", made the way the gym template makes it.
    private func weeklyGym(_ deps: AppDependencies, times: Double = 5) async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: times, cadence: .weekly),
            createdAt: at(6, 7)
        )
        try await deps.goals.save(goal)
        return goal
    }

    // MARK: 1. Weekly gym goal completes after five qualifying days

    @Test("A gym goal of 5 sessions a week counts days: five taps on Monday are 1 of 5, five days are 5 of 5")
    func weeklyGymCountsDistinctDays() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let goal = try await weeklyGym(deps)
        #expect(goal.target.countsOncePerDay, "the gym template's unit counts once per day by default")
        let today = TodayViewModel(dependencies: deps)
        await today.load()

        for second in 0 ..< 5 {
            clock.set(at(7, 7).addingTimeInterval(Double(second * 30)))
            _ = await today.quickCheckIn(goal)
        }
        let monday = try #require(today.items.first { $0.goal.id == goal.id }?.commitment)
        #expect(monday.accumulated == 1, "five taps on one day are one gym day")
        #expect(!monday.isComplete)

        for (offset, day) in [8, 9, 10].enumerated() {
            clock.set(at(day, 18, offset))
            #expect(await today.quickCheckIn(goal))
        }
        let thursday = try #require(today.items.first { $0.goal.id == goal.id }?.commitment)
        #expect(thursday.accumulated == 4 && thursday.target == 5)
        #expect(await deps.completions.completions(for: goal.id).isEmpty)

        clock.set(at(11, 18))
        #expect(await today.quickCheckIn(goal))
        let friday = try #require(today.items.first { $0.goal.id == goal.id }?.commitment)
        #expect(friday.accumulated == 5 && friday.isComplete)
        #expect(await deps.completions.completions(for: goal.id).map(\.periodKey) == ["w:2026-12-06"])
        #expect(today.reaction?.flourish == .confetti, "the fifth day completes the week and Milo celebrates it")
        #expect(thursday.isComplete == false)
    }

    @Test("The words on the row say how many of the week's days are done")
    func weeklyProgressLine() async throws {
        let clock = StabilizationClock(at(9, 9))
        let deps = dependencies(clock: clock)
        let goal = try await weeklyGym(deps)
        let service = CommitmentService(dependencies: deps)
        for day in [7, 8, 9] {
            clock.set(at(day, 9))
            try await service.record(ProgressEntry(goalID: goal.id, value: 1, recordedAt: at(day, 9)), for: goal)
        }
        let status = await service.status(for: goal)
        #expect(CommitmentFormatter.progressLine(status, metric: goal.target.metric) == "3 of 5 sessions this week")
    }

    // MARK: 2. Rapid repeated taps

    @Test("Rapid taps on a measured goal's row add one entry per tap that finished, never a burst")
    func rapidTapsCannotInflate() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Glasses of water", category: .wellness,
            target: GoalTarget(metric: .count(unitLabel: "glasses"), value: 8, cadence: .daily), createdAt: at(6, 7)
        )
        try await deps.goals.save(goal)
        let today = TodayViewModel(dependencies: deps)
        await today.load()
        // Ten taps land before the first one finishes.
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 10 {
                group.addTask { await today.quickCheckIn(goal) }
            }
        }
        #expect(try await deps.goals.entries(for: goal.id).count == 1, "taps that arrive while one is saving are dropped")
    }

    @Test("The check-in sheet can't save twice from a double tap")
    func sheetDoubleSave() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Read", category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "chapters"), value: 3, cadence: .daily), createdAt: at(6, 7)
        )
        try await deps.goals.save(goal)
        let sheet = CheckInViewModel(goal: goal, dependencies: deps)
        async let first = sheet.save()
        async let second = sheet.save()
        let saved = await [first, second].compactMap(\.self)
        #expect(saved.count == 1)
        #expect(try await deps.goals.entries(for: goal.id).count == 1)
    }

    // MARK: 3. Completion celebrations happen once per period

    @Test("Finishing a goal from the row celebrates it; a later load, relaunch or extra tap does not")
    func celebratesOnce() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Stretch", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sets"), value: 2, cadence: .daily), createdAt: at(6, 7)
        )
        let other = Goal(
            ownerID: deps.currentUserID, title: "Read", category: .reading, target: .completion(), createdAt: at(6, 7)
        )
        try await deps.goals.save(goal)
        try await deps.goals.save(other)
        // Not this account's first check-in ever (that one has its own "We started!" confetti).
        try await deps.goals.record(ProgressEntry(goalID: other.id, value: 1, recordedAt: at(6, 20)))
        let today = TodayViewModel(dependencies: deps)
        await today.load()

        clock.set(at(7, 8))
        #expect(await today.quickCheckIn(goal))
        #expect(today.reaction?.flourish != .confetti, "half way is not a finish")

        clock.set(at(7, 9))
        #expect(await today.quickCheckIn(goal))
        #expect(today.reaction?.flourish == .confetti, "the second set completes the day and Milo celebrates")
        #expect(today.reaction?.haptic == .success)

        // Opening Today again, or a fresh launch over the same store, celebrates nothing.
        today.settleReaction()
        await today.load()
        #expect(today.reaction?.flourish != .confetti)
        let relaunched = TodayViewModel(dependencies: deps)
        await relaunched.load()
        #expect(relaunched.reaction?.flourish != .confetti)
        #expect(await deps.completions.completions(for: goal.id).count == 1)
    }

    @Test("Finishing from the check-in sheet celebrates like the row does")
    func sheetCompletionCelebrates() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Practice", category: .reading,
            target: GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily), createdAt: at(6, 7)
        )
        let other = Goal(ownerID: deps.currentUserID, title: "Walk", category: .fitness, target: .completion(), createdAt: at(6, 7))
        try await deps.goals.save(goal)
        try await deps.goals.save(other)
        let today = TodayViewModel(dependencies: deps)
        await today.load()
        let sheet = CheckInViewModel(goal: goal, dependencies: deps)
        sheet.minutes = 25
        #expect(await sheet.save() != nil)
        #expect(sheet.completedPeriod)
        await today.progressRecorded(on: goal, completedPeriod: sheet.completedPeriod)
        #expect(today.reaction?.flourish == .confetti)
    }

    // MARK: 4. Weekly progress resets

    @Test("A new week starts from zero, and last week's completion stays recorded")
    func weeklyReset() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let goal = try await weeklyGym(deps, times: 2)
        let service = CommitmentService(dependencies: deps)
        for day in [7, 8] {
            clock.set(at(day, 9))
            try await service.record(ProgressEntry(goalID: goal.id, value: 1, recordedAt: at(day, 9)), for: goal)
        }
        #expect(await service.status(for: goal).isComplete)
        // Sunday 13 December: a new week in the goal's calendar.
        clock.set(at(13, 0, 1))
        let next = await service.status(for: goal)
        #expect(next.period.key == "w:2026-12-13" && next.accumulated == 0 && next.state == .open)
        #expect(await deps.completions.completions(for: goal.id).map(\.periodKey) == ["w:2026-12-06"])
    }

    // MARK: 5. Automatically tracked goals don't offer manual check-ins

    @Test("A step goal tracked by Apple Health has no check-in button and isn't something to do by hand")
    func automaticStepsHaveNoManualCheckIn() async throws {
        let clock = StabilizationClock(at(7, 7))
        let deps = dependencies(clock: clock)
        let steps = Goal(
            ownerID: deps.currentUserID, title: "Walk 10,000 steps", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 10_000, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: at(6, 7)
        )
        let read = Goal(
            ownerID: deps.currentUserID, title: "Read", category: .reading, target: .completion(), createdAt: at(6, 7)
        )
        try await deps.goals.save(steps)
        try await deps.goals.save(read)

        let stepsPolicy = TrackingPolicy(for: steps)
        #expect(stepsPolicy.isAutomatic && !stepsPolicy.allowsManualCheckIn && stepsPolicy.input == .none)
        #expect(TrackingPolicy(for: read).allowsManualCheckIn)

        let today = TodayViewModel(dependencies: deps)
        await today.load()
        #expect(today.needsAction.map(\.goal.id) == [read.id], "only goals waiting on the person")
        #expect(today.trackedAutomatically.map(\.goal.id) == [steps.id])
        #expect(await today.quickCheckIn(steps) == true, "a stray tap is absorbed")
        #expect(try await deps.goals.entries(for: steps.id).isEmpty, "and writes nothing")
        let sheet = CheckInViewModel(goal: steps, dependencies: deps)
        #expect(await sheet.save() == nil && sheet.errorMessage != nil)
        #expect(try await deps.goals.entries(for: steps.id).isEmpty)
    }

    @Test("A gym goal counted from workouts keeps an intentional manual fallback, once per day")
    func workoutGoalKeepsFallback() {
        let gym = Goal(
            ownerID: UserID(), title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly),
            tracking: .automaticWhenAuthorized, trackingSource: .healthWorkouts
        )
        let policy = TrackingPolicy(for: gym)
        #expect(policy.isAutomatic && policy.allowsManualCheckIn && policy.isFallback)
        #expect(policy.input == .tap, "a day is counted, not an amount")
        let focus = Goal(
            ownerID: UserID(), title: "Deep work", category: .career,
            target: GoalTarget(metric: .duration, value: 3600, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .focusTimer
        )
        #expect(TrackingPolicy(for: focus).input == .timer)
    }

    @Test("Older goals saved before once-per-day existed read with the sensible default")
    func decodingDefault() throws {
        let legacy = #"{"metric":{"count":{"unitLabel":"sessions"}},"value":5,"cadence":{"weekly":{}}}"#
        let target = try JSONDecoder().decode(GoalTarget.self, from: Data(legacy.utf8))
        #expect(target.countsOncePerDay)
        let chapters = #"{"metric":{"count":{"unitLabel":"chapters"}},"value":5,"cadence":{"weekly":{}}}"#
        #expect(try JSONDecoder().decode(GoalTarget.self, from: Data(chapters.utf8)).countsOncePerDay == false)
        var explicit = GoalTarget(metric: .count(unitLabel: "sessions"), value: 5, cadence: .weekly, countsOncePerDay: false)
        #expect(!explicit.countsOncePerDay, "an explicit choice wins")
        explicit = try JSONDecoder().decode(GoalTarget.self, from: JSONEncoder().encode(explicit))
        #expect(!explicit.countsOncePerDay, "and survives a round trip")
        #expect(!GoalTarget(metric: .count(unitLabel: "sessions"), value: 5, cadence: .daily).countsOncePerDay, "a daily goal is one day")
        #expect(
            !GoalTarget(metric: .count(unitLabel: "sessions"), value: 10, cadence: .total(deadline: nil)).countsOncePerDay,
            "a one-time total counts sessions unless asked to count days"
        )
        #expect(GoalTarget(metric: .count(unitLabel: "sessions"), value: 10, cadence: .total(deadline: nil), countsOncePerDay: true)
            .countsOncePerDay)
    }
}

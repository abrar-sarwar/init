import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// A clock the test moves by hand.
private final class MovableClock: DateProviding, @unchecked Sendable {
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

/// Remembers what it was asked to schedule.
private actor RecordingReminders: ReminderScheduling {
    private(set) var pending: [GoalID: [PlannedReminder]] = [:]
    private(set) var requestCount = 0
    private var status: ReminderAuthorization

    init(status: ReminderAuthorization = .notDetermined) {
        self.status = status
    }

    func authorization() async -> ReminderAuthorization {
        status
    }

    func requestAuthorization() async -> ReminderAuthorization {
        requestCount += 1
        status = .authorized
        return status
    }

    func activate(for _: UserID?) async {}

    func replace(_ reminders: [PlannedReminder], for goalID: GoalID, ownerID _: UserID) async {
        pending[goalID] = reminders
    }
}

/// A Health store with one workout per day the test names.
private actor DailyWorkouts: AppleHealthAuthorizing {
    nonisolated let sourceIDs: [TrackingSourceID] = [.healthWorkouts]
    nonisolated let isFixture = false
    private var workouts: [TrackingEvent] = []

    func add(at date: Date) {
        workouts.append(TrackingEvent(
            sourceID: .healthWorkouts, dedupKey: "w-\(Int(date.timeIntervalSince1970))", measurement: 1, unit: .count,
            timestamp: date, periodStart: date.addingTimeInterval(-1800), periodEnd: date, evidence: .deviceCorroborated
        ))
    }

    func healthAuthorizationStatus() async -> TrackingAuthorization {
        .requested
    }

    func requestHealthAuthorization() async -> TrackingAuthorization {
        .requested
    }

    func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        TrackingBatch(events: workouts, anchor: TrackingAnchor(lastSync: now))
    }
}

@Suite("Logging against a commitment's period")
@MainActor
struct CommitmentServiceTests {
    private static let zone = TimeZone(identifier: "America/New_York")!

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 1
        return calendar
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func dependencies(clock: MovableClock, health: (any AppleHealthAuthorizing)? = nil) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("commitments-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.completions = LocalCompletionRepository(store: store)
        deps.dateProvider = clock
        deps.engine = ProgressionEngine(calendar: Self.calendar)
        deps.tracking = TrackingServices(providers: health.map { [$0] } ?? [])
        return deps
    }

    private func gymGoal(_ deps: AppDependencies, schedule: GoalSchedule? = nil, source: TrackingSourceID? = nil) async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Go to the gym", category: .fitness, target: .completion(cadence: .daily),
            tracking: source == nil ? .manual : .automaticWhenAuthorized, trackingSource: source,
            createdAt: at(11, 23, 8), schedule: schedule
        )
        try await deps.goals.save(goal)
        return goal
    }

    @Test("Pressing check-in again, from the row or the sheet, adds nothing once the day is done")
    func repeatedPresses() async throws {
        let clock = MovableClock(at(12, 1, 7))
        let deps = dependencies(clock: clock)
        let goal = try await gymGoal(deps)
        let today = TodayViewModel(dependencies: deps)
        await today.load()
        #expect(today.open.map(\.goal.id) == [goal.id])

        #expect(await today.quickCheckIn(goal))
        #expect(try await deps.goals.entries(for: goal.id).count == 1)
        let done = try #require(today.done.first { $0.goal.id == goal.id })
        #expect(done.commitment?.isComplete == true && done.commitment?.acceptsCompletion == false)
        #expect(try CommitmentFormatter.headline(#require(done.commitment)) == "Completed for today")
        #expect(done.commitment?.nextCommitment == at(12, 2, 0))
        #expect(await deps.completions.completions(for: goal.id).map(\.periodKey) == ["d:2026-12-01"])

        // Ten more taps from the row, a few seconds apart.
        for second in 1 ... 10 {
            clock.set(at(12, 1, 7).addingTimeInterval(Double(second)))
            #expect(await today.quickCheckIn(goal), "the tap is handled, not bounced to a sheet")
        }
        // The sheet, with the switch on, for the same day.
        let sheet = CheckInViewModel(goal: goal, dependencies: deps)
        await sheet.refreshStatus()
        #expect(sheet.lockedReason?.hasPrefix("Completed for today.") == true)
        #expect(sheet.lockedReason?.contains("Next: tomorrow") == true)
        #expect(await sheet.save() == nil)
        // The repository alone, as another device or a retry would reach it.
        let service = CommitmentService(dependencies: deps)
        await #expect(throws: CommitmentError.self) { try await service.checkOff(goal) }

        #expect(try await deps.goals.entries(for: goal.id).count == 1, "one check-off for the day")
        #expect(await deps.completions.completions(for: goal.id).count == 1, "one completed day")
        await today.load()
        #expect(today.summary.done == 1 && today.summary.total == 1)
    }

    @Test("Two devices checking off the same day at the same moment leave one entry and one completion")
    func concurrentDevices() async throws {
        // A few seconds after both taps, so neither is in the future.
        let clock = MovableClock(at(12, 1, 7, 1))
        let deps = dependencies(clock: clock)
        let goal = try await gymGoal(deps)
        let service = CommitmentService(dependencies: deps)
        // Both read "open" before either writes: the identifier is what keeps it to one.
        let entries = try await deps.goals.entries(for: goal.id)
        let phone = service.calendar.checkOff(for: goal, at: at(12, 1, 7))
        let tablet = service.calendar.checkOff(for: goal, at: at(12, 1, 7, 0).addingTimeInterval(3))
        #expect(entries.isEmpty && phone.id == tablet.id)
        async let first: Void = deps.goals.record(phone)
        async let second: Void = deps.goals.record(tablet)
        _ = try await (first, second)
        async let settleOne = service.settle(goal)
        async let settleTwo = service.settle(goal)
        let settled = await settleOne + settleTwo
        #expect(settled.count == 1, "only one of them records the day as complete")
        #expect(try await deps.goals.entries(for: goal.id).count == 1)
        #expect(await deps.completions.completions(for: goal.id).count == 1)
    }

    @Test("A workout imported from Apple Health doesn't complete a day that was already checked off by hand")
    func healthImportAfterCheckOff() async throws {
        let health = DailyWorkouts()
        let clock = MovableClock(at(12, 1, 7))
        let deps = dependencies(clock: clock, health: health)
        let goal = try await gymGoal(deps, source: .healthWorkouts)
        try await CommitmentService(dependencies: deps).checkOff(goal)
        await health.add(at: at(12, 1, 6, 30))
        clock.set(at(12, 1, 9))
        let report = await TrackingCoordinator(dependencies: deps).sync()
        #expect(report.recorded == 0)
        #expect(try await deps.goals.entries(for: goal.id).count == 1)
        // The next day, the workout is what answers it.
        await health.add(at: at(12, 2, 6, 30))
        clock.set(at(12, 2, 9))
        #expect(await TrackingCoordinator(dependencies: deps).sync().recorded == 1)
        #expect(try await deps.goals.entries(for: goal.id).count == 2)
        #expect(await CommitmentService(dependencies: deps).settle(goal).map(\.periodKey) == ["d:2026-12-02"])
    }

    @Test("A study goal takes every real session and is completed once")
    func measuredSessions() async throws {
        let clock = MovableClock(at(12, 1, 9))
        let deps = dependencies(clock: clock)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Study", category: .education,
            target: GoalTarget(metric: .duration, value: 3600, cadence: .daily), createdAt: at(11, 20)
        )
        try await deps.goals.save(goal)
        let service = CommitmentService(dependencies: deps)
        for (hour, minutes) in [(9, 25.0), (13, 25.0), (17, 20.0), (21, 30.0)] {
            clock.set(at(12, 1, hour))
            try await service.record(
                ProgressEntry(goalID: goal.id, value: minutes * 60, recordedAt: at(12, 1, hour), source: .timer),
                for: goal
            )
        }
        #expect(try await deps.goals.entries(for: goal.id).count == 4, "every session is kept")
        let status = await service.status(for: goal)
        #expect(status.isComplete && status.accumulated == 6000 && status.completedAt == at(12, 1, 17))
        #expect(await deps.completions.completions(for: goal.id).count == 1)
    }

    @Test("Correcting an earlier day logs it once and doesn't complete it a second time")
    func corrections() async throws {
        let clock = MovableClock(at(12, 3, 10))
        let deps = dependencies(clock: clock)
        let goal = try await gymGoal(deps)
        let service = CommitmentService(dependencies: deps)
        // Forgot Tuesday: logged from the calendar on Thursday.
        let tuesday = at(12, 1, 12)
        let sheet = CheckInViewModel(goal: goal, dependencies: deps, date: tuesday)
        await sheet.refreshStatus()
        #expect(sheet.lockedReason == nil && sheet.status?.period.key == "d:2026-12-01")
        let saved = try #require(await sheet.save())
        #expect(saved.recordedAt == tuesday)
        #expect(await deps.completions.completions(for: goal.id).map(\.periodKey) == ["d:2026-12-01"])
        // Logged again for the same day: refused, and said why.
        let again = CheckInViewModel(goal: goal, dependencies: deps, date: tuesday.addingTimeInterval(3600))
        await again.refreshStatus()
        #expect(again.lockedReason?.hasPrefix("Completed for") == true)
        #expect(await again.save() == nil)
        // Removed by mistake and put back: the day shows done again, and is not a second completion.
        await deps.goalMaintenance?.deleteEntry(id: saved.id)
        #expect(try await service.status(for: goal, entries: deps.goals.entries(for: goal.id), on: tuesday).state == .open)
        try await service.checkOff(goal, on: tuesday)
        #expect(try await deps.goals.entries(for: goal.id).count == 1)
        #expect(await deps.completions.completions(for: goal.id).count == 1)
        // A future day can't be logged.
        let tomorrow = CheckInViewModel(goal: goal, dependencies: deps, date: at(12, 4))
        #expect(tomorrow.recordedAt == clock.now())
    }

    @Test("Today: a rest day is neither to do nor done, other days can be picked, and midnight opens the next one")
    func todayDays() async throws {
        let clock = MovableClock(at(12, 5, 10)) // a Saturday
        let deps = dependencies(clock: clock)
        let weekdays = try await gymGoal(deps, schedule: GoalSchedule(weekdays: [2, 3, 4, 5, 6]))
        let today = TodayViewModel(dependencies: deps)
        await today.load()
        #expect(today.open.isEmpty && today.done.isEmpty)
        #expect(today.resting.map(\.goal.id) == [weekdays.id])
        #expect(today.summary.total == 0, "a rest day asks nothing, so it isn't counted as to do")
        let resting = try #require(today.resting.first?.commitment)
        #expect(resting.state == .restDay && resting.nextCommitment == at(12, 7, 0))
        #expect(await today.quickCheckIn(weekdays), "a tap on a rest day is handled without writing anything")
        #expect(try await deps.goals.entries(for: weekdays.id).isEmpty)

        // Looking back at Friday, which had nothing logged.
        today.select(at(12, 4))
        #expect(today.selectedDay == at(12, 4, 0))
        let friday = try #require(today.dayPlan.first)
        #expect(friday.day.state == .missed && friday.canLog)
        today.select(at(12, 6))
        #expect(today.dayPlan.first?.day.state == .rest)
        today.shiftWeek(by: -1)
        #expect(!today.isShowingCurrentWeek && !today.week.contains(where: \.isToday))
        today.shiftWeek(by: 0)
        #expect(today.isShowingCurrentWeek && today.selectedDay == nil && today.week.contains(where: \.isToday))

        // Monday morning: the commitment opens by itself.
        clock.set(at(12, 7, 0, 1))
        await today.load()
        #expect(today.open.map(\.goal.id) == [weekdays.id] && today.resting.isEmpty)
    }

    @Test("Reminders are planned for scheduled days only, dropped once the day is done, and never name a private area")
    func reminders() async throws {
        let clock = MovableClock(at(12, 1, 7))
        let scheduler = RecordingReminders()
        var deps = dependencies(clock: clock)
        deps.reminders = scheduler
        let goal = try await gymGoal(deps, schedule: GoalSchedule(
            weekdays: [2, 4, 6], reminders: [ReminderTime(hour: 18, minute: 0)], timeZoneIdentifier: "America/New_York"
        ))
        await GoalReminderService(dependencies: deps).refresh(goal)
        var pending = await scheduler.pending[goal.id] ?? []
        // Tuesday 1 Dec: next scheduled days are Wed 2, Fri 4, Mon 7, ... within two weeks.
        #expect(pending.first?.fireDate == at(12, 2, 18))
        #expect(pending.allSatisfy { [2, 4, 6].contains(Self.calendar.component(.weekday, from: $0.fireDate)) })
        #expect(pending.count == 6 && pending.allSatisfy { $0.title == "Go to the gym" })
        #expect(Set(pending.map(\.id)).count == pending.count)

        // Wednesday morning, already done: tonight's reminder is taken back.
        clock.set(at(12, 2, 8))
        try await CommitmentService(dependencies: deps).checkOff(goal)
        let today = TodayViewModel(dependencies: deps)
        await today.load()
        pending = await scheduler.pending[goal.id] ?? []
        #expect(pending.first?.fireDate == at(12, 4, 18))

        // A goal in a private area of life is reminded about without its name.
        let savings = Goal(
            ownerID: deps.currentUserID, title: "Pay off the card", category: .finance, target: .completion(cadence: .weekly),
            createdAt: at(11, 1), schedule: GoalSchedule(reminders: [ReminderTime(hour: 9, minute: 0)])
        )
        let plan = ReminderPlanner.plan(for: savings, entries: [], calendar: deps.engine.commitments, now: at(12, 2, 8))
        #expect(!plan.isEmpty && plan.allSatisfy { $0.title == "A commitment of yours" })
        #expect(plan.count == 14, "a weekly goal is on every day of a week that isn't complete")
        let thisWeekDone = [deps.engine.commitments.checkOff(for: savings, at: at(12, 2, 7))]
        let quieter = ReminderPlanner.plan(for: savings, entries: thisWeekDone, calendar: deps.engine.commitments, now: at(12, 2, 8))
        #expect(quieter.first?.fireDate == at(12, 6, 9), "nothing more this week; next week's start")
    }

    @Test("The editor saves a schedule, keeps an untouched old goal without one, and asks for notifications once")
    func editorSchedule() async throws {
        let clock = MovableClock(at(12, 1, 9))
        let scheduler = RecordingReminders()
        var deps = dependencies(clock: clock)
        deps.reminders = scheduler
        let editor = GoalEditorViewModel(dependencies: deps, now: { clock.now() })
        editor.title = "Lift"
        editor.cadence = .daily
        editor.dayPattern = .chosenDays
        editor.weekdays = []
        #expect(editor.buildGoal() == nil && editor.validationMessage == "Pick at least one day of the week.")
        editor.toggleWeekday(2)
        editor.toggleWeekday(5)
        editor.endDate = at(11, 1)
        #expect(editor.buildGoal() == nil, "an end before the start")
        editor.endDate = at(12, 31)
        await editor.addReminder(hour: 18, minute: 30)
        await editor.addReminder(hour: 18, minute: 30)
        #expect(editor.reminders == [ReminderTime(hour: 18, minute: 30)])
        #expect(await scheduler.requestCount == 1)
        #expect(editor.reminderNote?.contains("scheduled") == true)
        let goal = try #require(await editor.save())
        #expect(goal.schedule?.weekdays == [2, 5] && goal.schedule?.endDate == at(12, 31))
        #expect(goal.schedule?.timeZoneIdentifier == TimeZone.autoupdatingCurrent.identifier)
        #expect(await scheduler.pending[goal.id]?.isEmpty == false, "saving plans the reminders")
        #expect(editor.scheduleSummary.contains("1 reminder"))

        // A goal from before schedules, edited without touching any of it, still has none.
        let old = Goal(
            ownerID: deps.currentUserID, title: "Read", category: .reading,
            target: GoalTarget(metric: .quantity(unitLabel: "pages"), value: 20, cadence: .daily), createdAt: at(10, 1)
        )
        try await deps.goals.save(old)
        let editing = GoalEditorViewModel(dependencies: deps, goal: old, now: { clock.now() })
        editing.title = "Read more"
        #expect(editing.buildGoal()?.schedule == nil)
        #expect(editing.buildGoal()?.startDate == old.startDate)
    }
}

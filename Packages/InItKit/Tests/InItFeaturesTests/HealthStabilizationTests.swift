import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// Apple Health as a test can script it: whether access was given, and each day's step total.
private actor StepsHealth: AppleHealthAuthorizing {
    nonisolated let sourceIDs: [TrackingSourceID] = [.healthSteps, .healthDistance]
    nonisolated let isFixture = false
    private var status: TrackingAuthorization
    private var days: [TrackingEvent] = []

    init(status: TrackingAuthorization) {
        self.status = status
    }

    func set(_ status: TrackingAuthorization) {
        self.status = status
    }

    /// Replaces the total for the day starting at `dayStart`, as Health does when the watch syncs.
    func steps(_ amount: Double, dayStart: Date, calendar: Calendar) {
        let key = TrackingEvent.dayDedupKey(dayStart: dayStart, calendar: calendar)
        days.removeAll { $0.dedupKey == key }
        days.append(TrackingEvent(
            id: StableID.uuid("steps|\(key)"), sourceID: .healthSteps, dedupKey: key, measurement: amount, unit: .steps,
            timestamp: dayStart.addingTimeInterval(12 * 3600), periodStart: dayStart, periodEnd: dayStart.addingTimeInterval(86_400),
            evidence: .deviceCorroborated
        ))
    }

    func healthAuthorizationStatus() async -> TrackingAuthorization {
        status
    }

    func requestHealthAuthorization() async -> TrackingAuthorization {
        status
    }

    func availability(for _: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for _: TrackingSourceID) async -> TrackingAuthorization {
        status
    }

    func requestAuthorization(for _: TrackingSourceID) async -> TrackingAuthorization {
        status
    }

    func events(for source: TrackingSourceID, since _: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        TrackingBatch(events: source == .healthSteps ? days : [], anchor: TrackingAnchor(lastSync: now))
    }
}

/// Records what would have been shown as a notification.
private actor AnnouncementInbox: ReminderScheduling {
    private(set) var announced: [CompletionAnnouncement] = []

    func authorization() async -> ReminderAuthorization {
        .authorized
    }

    func requestAuthorization() async -> ReminderAuthorization {
        .authorized
    }

    func activate(for _: UserID?) async {}
    func replace(_: [PlannedReminder], for _: GoalID, ownerID _: UserID) async {}
    func announce(_ announcement: CompletionAnnouncement, ownerID _: UserID) async {
        announced.append(announcement)
    }
}

private final class HealthClock: DateProviding, @unchecked Sendable {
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

/// Phase 2 (and the Phase 1 follow-ups) of the stabilization pass, at the level of the app's screens.
@Suite("Stabilization: Apple Health, check-in states and completions")
@MainActor
struct HealthStabilizationTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Monday 30 November 2026 UTC, plus days and hours.
    private func at(_ day: Int, _ hour: Double = 12) -> Date {
        Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
    }

    private struct World {
        var deps: AppDependencies
        let health: StepsHealth
        let inbox: AnnouncementInbox
        let clock: HealthClock
    }

    private func world(status: TrackingAuthorization = .requested, at date: Date) -> World {
        let clock = HealthClock(date)
        let health = StepsHealth(status: status)
        let inbox = AnnouncementInbox()
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("health-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.completions = LocalCompletionRepository(store: store)
        deps.dateProvider = clock
        deps.engine = ProgressionEngine(calendar: Self.calendar)
        deps.tracking = TrackingServices(providers: [health])
        deps.reminders = inbox
        deps.activity = nil
        deps.miloReactions = MiloReactionFeed()
        return World(deps: deps, health: health, inbox: inbox, clock: clock)
    }

    private func stepGoal(_ w: World, _ target: Double = 10_000, title: String = "Walk 10,000 steps every day") async throws -> Goal {
        let goal = Goal(
            ownerID: w.deps.currentUserID, title: title, category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: target, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: at(-7)
        )
        try await w.deps.goals.save(goal)
        return goal
    }

    private func manualGoal(_ w: World) async throws -> Goal {
        let goal = Goal(
            ownerID: w.deps.currentUserID, title: "Stretch", category: .wellness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: at(-7)
        )
        try await w.deps.goals.save(goal)
        return goal
    }

    // MARK: Check-in states

    @Test("No goals is its own state, not 'all caught up'")
    func noGoals() async {
        let w = world(at: at(0, 9))
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(today.checkInState == .noGoals)
    }

    @Test("Only automatic goals left, and their source can deliver: all caught up")
    func caughtUp() async throws {
        let w = world(at: at(0, 9))
        _ = try await stepGoal(w)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(today.checkInState == .caughtUp)
    }

    @Test("A manual goal still open means there's something to do, whatever is automatic")
    func needsAction() async throws {
        let w = world(at: at(0, 9))
        _ = try await stepGoal(w)
        _ = try await manualGoal(w)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(today.checkInState == .needsAction)
    }

    @Test("Automatic goals whose source isn't connected are not 'being tracked'")
    func trackingUnavailable() async throws {
        let w = world(status: .notDetermined, at: at(0, 9))
        _ = try await stepGoal(w)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        guard case let .trackingUnavailable(names) = today.checkInState else {
            Issue.record("expected tracking unavailable, got \(today.checkInState)")
            return
        }
        #expect(names == ["Steps"])
    }

    @Test("Everything done is its own state")
    func allDone() async throws {
        let w = world(at: at(0, 20))
        _ = try await stepGoal(w)
        await w.health.steps(11_000, dayStart: at(0, 0), calendar: Self.calendar)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(today.checkInState == .allDone)
    }

    // MARK: Existing activity

    @Test("Steps the dashboard already read count toward a goal made a minute later")
    func goalMadeRightAfterTheDashboardRead() async throws {
        let w = world(at: at(0, 15))
        await w.health.steps(6200, dayStart: at(0, 0), calendar: Self.calendar)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(today.modules.contains { $0.module.kind == .steps && $0.headline == "6,200" }, "steps are shown without a goal")

        w.clock.set(at(0, 15.02))
        let goal = Goal(
            ownerID: w.deps.currentUserID, title: "Walk 10,000 steps every day", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 10_000, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: at(0, 15.02)
        )
        try await w.deps.goals.save(goal)
        await today.load()
        let item = try #require(today.items.first { $0.goal.id == goal.id })
        #expect(item.commitment?.accumulated == 6200, "the walk already done today counts")
    }

    // MARK: Completions that arrive without a tap

    @Test("Steps reached while the app was closed: completed, celebrated and notified once when it opens")
    func closedAppCompletion() async throws {
        let w = world(at: at(0, 8))
        let goal = try await stepGoal(w)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await w.inbox.announced.isEmpty)

        // The app is closed all day; Health records the walk.
        await w.health.steps(10_400, dayStart: at(0, 0), calendar: Self.calendar)
        w.clock.set(at(0, 19))
        let reopened = TodayViewModel(dependencies: w.deps)
        await reopened.load()
        let records = await w.deps.completions.completions(for: goal.id)
        #expect(records.count == 1)
        #expect(await w.inbox.announced.map(\.id) == records.map(\.id))
        #expect(reopened.reaction?.flourish == .confetti, "Milo celebrates the finished day")

        // Opening again, or a second sync of the same total, changes nothing.
        await reopened.load()
        let again = TodayViewModel(dependencies: w.deps)
        await again.load()
        #expect(await w.deps.completions.completions(for: goal.id).count == 1)
        #expect(await w.inbox.announced.count == 1)
        #expect(again.reaction?.flourish != .confetti)
    }

    @Test("A completion found long after it happened is recorded but not announced as news")
    func staleCompletionIsQuiet() async throws {
        let w = world(at: at(0, 8))
        let goal = try await stepGoal(w)
        await w.health.steps(12_000, dayStart: at(-1, 0), calendar: Self.calendar)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await w.deps.completions.completions(for: goal.id).count == 1, "yesterday is completed")
        #expect(await w.inbox.announced.isEmpty, "a notification at 8am about yesterday is not news")
    }

    @Test("Two goals completed by one sync: one celebration, one notification each")
    func simultaneousCompletions() async throws {
        let w = world(at: at(0, 8))
        _ = try await stepGoal(w)
        _ = try await stepGoal(w, 6000, title: "Walk 6,000 steps")
        await TodayViewModel(dependencies: w.deps).load()
        await w.health.steps(10_400, dayStart: at(0, 0), calendar: Self.calendar)
        w.clock.set(at(0, 19))
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await w.inbox.announced.count == 2)
        #expect(today.reaction?.flourish == .confetti)
        #expect(today.reactionCount == 1)
        #expect(await w.deps.miloReactions.pending.filter { $0.key.hasPrefix("complete:") }.isEmpty, "no second celebration queued")
    }

    @Test("A check-in the person makes is celebrated in place, never also sent as a notification")
    func manualCompletionIsNotNotified() async throws {
        let w = world(at: at(0, 9))
        let goal = try await manualGoal(w)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        _ = await today.quickCheckIn(goal)
        #expect(await w.deps.completions.completions(for: goal.id).count == 1)
        await today.load()
        #expect(await w.inbox.announced.isEmpty)
    }

    // MARK: Goal editor

    @Test("Typing 'Walk 10,000 steps every day' sets the target and tracks it with connected Apple Health")
    func editorInfersStepGoal() async throws {
        let w = world(at: at(0, 9))
        let editor = GoalEditorViewModel(dependencies: w.deps, now: { at(0, 9) })
        await editor.loadTrackingContext()
        editor.title = "Walk 10,000 steps every day"
        #expect(editor.metricKind == .quantity && editor.unitLabel == "steps")
        #expect(editor.cadence == .daily)
        #expect(editor.healthSource?.id == .healthSteps)
        #expect(editor.tracksWithHealth, "Health is connected, so the source is chosen and shown")
        let goal = try #require(editor.buildGoal())
        #expect(goal.trackingSource == .healthSteps && goal.target.value == 10_000)
    }

    @Test("The person's own target wins over the words")
    func editorRespectsChoices() {
        let w = world(at: at(0, 9))
        let editor = GoalEditorViewModel(dependencies: w.deps, now: { at(0, 9) })
        editor.metricKind = .count
        editor.unitLabel = "laps"
        editor.title = "Walk 10,000 steps"
        #expect(editor.metricKind == .count && editor.unitLabel == "laps")
    }

    @Test("Editing a goal keeps its choice about counting days")
    func editorKeepsDayCounting() async throws {
        let w = world(at: at(0, 9))
        let goal = Goal(
            ownerID: w.deps.currentUserID, title: "Gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 4, cadence: .weekly, countsOncePerDay: false),
            createdAt: at(-7)
        )
        try await w.deps.goals.save(goal)
        let editor = GoalEditorViewModel(dependencies: w.deps, goal: goal, now: { at(0, 9) })
        let edited = try #require(editor.buildGoal())
        #expect(!edited.target.countsOncePerDay)
        #expect(edited.targetSince == nil, "an unchanged target is not a target change")
    }
}

import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

/// A provider the user has said no to.
private struct DeniedProvider: TrackingProvider {
    let sourceIDs: [TrackingSourceID] = [.healthSteps]
    let isFixture = false
    func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .denied
    }

    func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        Issue.record("a denied permission must never be requested again")
        return .denied
    }

    func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        Issue.record("nothing is read without access")
        return TrackingBatch(events: [], anchor: TrackingAnchor(lastSync: now))
    }
}

/// A test Health store with a step reading and no readable sleep data.
private struct PartialHealthProvider: AppleHealthAuthorizing {
    let hasData: Bool
    let sourceIDs: [TrackingSourceID] = [.healthSteps, .healthSleep]
    let isFixture = false

    func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func healthAuthorizationStatus() async -> TrackingAuthorization {
        .requested
    }

    func requestHealthAuthorization() async -> TrackingAuthorization {
        .requested
    }

    func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        let steps = TrackingEvent(
            sourceID: .healthSteps, dedupKey: "day-one", measurement: 800, unit: .steps,
            timestamp: now, periodStart: now.addingTimeInterval(-3600), periodEnd: now,
            evidence: .deviceCorroborated
        )
        return TrackingBatch(events: hasData && source == .healthSteps ? [steps] : [], anchor: TrackingAnchor(lastSync: now))
    }
}

private final class MemoryTimerStore: FocusTimerStoring, @unchecked Sendable {
    var states: [GoalID: FocusTimerState] = [:]
    func load(goalID: GoalID) -> FocusTimerState? {
        states[goalID]
    }

    func save(_ state: FocusTimerState?, goalID: GoalID) {
        states[goalID] = state
    }
}

@Suite("Tracking features")
@MainActor
struct TrackingFeatureTests {
    private func stepsGoal(_ deps: AppDependencies) async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: "8,000 steps", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 8000, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps,
            createdAt: DevelopmentFixtures.referenceDate.addingTimeInterval(-10 * 86_400)
        )
        try await deps.goals.save(goal)
        return goal
    }

    @Test("Syncing records progress once however many times it runs")
    func syncIsIdempotent() async throws {
        let deps = AppDependencies.preview
        let goal = try await stepsGoal(deps)
        await deps.tracking.store.setUsesSampleData(true)
        let coordinator = TrackingCoordinator(dependencies: deps)
        let first = await coordinator.sync()
        #expect(first.recorded > 0)
        let count = try await deps.goals.entries(for: goal.id).count
        let second = await coordinator.sync()
        #expect(second.recorded == 0)
        #expect(try await deps.goals.entries(for: goal.id).count == count)
        #expect(await coordinator.status(for: .healthSteps)?.usingSampleData == true)
        // Turning sample data off takes the made-up progress with it (needs entry deletion support).
        #expect(try await deps.goals.entries(for: goal.id).allSatisfy { $0.note == "Sample data (development)" })
    }

    @Test("Partial Apple Health data syncs once and cached readings stay with their account")
    func partialHealthData() async throws {
        var dependencies = AppDependencies.preview
        dependencies.tracking.providers = [PartialHealthProvider(hasData: true)]
        let goal = try await stepsGoal(dependencies)
        let sleep = Goal(
            ownerID: dependencies.currentUserID, title: "Sleep routine", category: .sleep,
            target: GoalTarget(metric: .duration, value: 3600, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSleep,
            createdAt: DevelopmentFixtures.referenceDate.addingTimeInterval(-86_400)
        )
        try await dependencies.goals.save(sleep)
        let tracker = TrackingCoordinator(dependencies: dependencies)
        #expect(await tracker.sync().recorded == 1)
        #expect(await tracker.sync().recorded == 0)
        let recorded = try #require(try await dependencies.goals.entries(for: goal.id).first)
        #expect(recorded.value == 800)
        #expect(!recorded.isShareable)
        #expect(try await dependencies.goals.entries(for: sleep.id).isEmpty)
        #expect(await tracker.status(for: .healthSteps)?.lastSync != nil)
        #expect(await tracker.status(for: .healthSleep)?.lastSync == nil)

        dependencies.currentUserID = UserID()
        dependencies.tracking.providers = [PartialHealthProvider(hasData: false)]
        let second = try await stepsGoal(dependencies)
        let otherTracker = TrackingCoordinator(dependencies: dependencies)
        #expect(await otherTracker.sync().recorded == 0)
        #expect(try await dependencies.goals.entries(for: second.id).isEmpty)
        #expect(await otherTracker.status(for: .healthSteps)?.lastSync == nil)
    }

    @Test("Without a provider or access nothing is recorded, nothing is invented, and manual still works")
    func unavailableAndDenied() async throws {
        var deps = AppDependencies.preview
        let goal = try await stepsGoal(deps)
        // Preview dependencies have no real Health provider and sample data is off.
        let none = await TrackingCoordinator(dependencies: deps).sync()
        #expect(none.recorded == 0)
        #expect(none.notes.contains { $0.contains("isn't available") })
        #expect(await TrackingCoordinator(dependencies: deps).status(for: .healthSteps)?.isActive == false)

        deps.tracking.providers = [DeniedProvider()]
        let coordinator = TrackingCoordinator(dependencies: deps)
        let denied = await coordinator.sync()
        #expect(denied.recorded == 0)
        #expect(denied.notes.contains { $0.contains("Manual check-ins still work") })
        #expect(await coordinator.connect(.healthSteps) == .denied)
        #expect(await coordinator.status(for: .healthSteps)?.canConnect == false)
        #expect(try await deps.goals.entries(for: goal.id).isEmpty, "missing data is not zero progress")
        try await deps.goals.record(ProgressEntry(
            goalID: goal.id,
            value: 3000,
            recordedAt: DevelopmentFixtures.referenceDate.addingTimeInterval(-60)
        ))
        #expect(try await deps.goals.entries(for: goal.id).count == 1)
    }

    @Test("A new goal needs only a name: it starts as a check-off, and its area follows the name until one is chosen")
    func editorDefaults() throws {
        let deps = AppDependencies.preview
        let editor = GoalEditorViewModel(dependencies: deps, now: { DevelopmentFixtures.referenceDate })
        #expect(editor.category == .other)
        #expect(editor.metricKind == .completion)
        #expect(editor.buildGoal() == nil, "a name is the one thing that is required")
        editor.title = "Stretch"
        #expect(editor.category == .fitness)
        editor.title = "Read before bed"
        #expect(editor.category == .reading)
        editor.title = "Be happy at the start of the day"
        #expect(editor.category == .other, "no clue in the name: no guess, and 'happy' is not an app")
        #expect(GoalCategory.suggested(forTitle: "Walk 8000 steps") == .fitness)
        #expect(GoalCategory.suggested(forTitle: "Practice guitar scales") == .music)
        #expect(GoalCategory.suggested(forTitle: "Save for a bike") == .finance, "the first area with a matching word wins")
        #expect(GoalCategory.suggested(forTitle: "   ") == nil)
        let goal = try #require(editor.buildGoal())
        #expect(goal.target == GoalTarget.completion(cadence: .weekly))
        #expect(goal.visibility == .private)

        // Once the person picks an area, typing no longer changes it.
        editor.category = .relationships
        editor.title = "Run to grandma's"
        #expect(editor.category == .relationships)

        // Onboarding starts from the interest just picked; an edited goal keeps its own area.
        let fromInterest = GoalEditorViewModel(dependencies: deps, category: .music)
        #expect(fromInterest.category == .music)
        fromInterest.title = "Tidy the flat"
        #expect(fromInterest.category == .music, "with no clue in the name, the starting area stays")
        let existing = Goal(ownerID: deps.currentUserID, title: "Run", category: .sports, target: .completion(cadence: .daily))
        let editing = GoalEditorViewModel(dependencies: deps, goal: existing)
        editing.title = "Read"
        #expect(editing.category == .sports)
    }

    @Test("The goal editor only offers sources that fit, and drops a source when the goal changes shape")
    func editorSources() async {
        let deps = AppDependencies.preview
        let editor = GoalEditorViewModel(dependencies: deps, now: { DevelopmentFixtures.referenceDate })
        editor.title = "Walk more"
        editor.category = .fitness
        editor.metricKind = .count
        editor.unitLabel = "steps"
        editor.targetText = "8000"
        editor.tracking = .automaticWhenAuthorized
        #expect(editor.suitableSources.map(\.id) == [.healthSteps])
        #expect(editor.buildGoal()?.trackingSource == .healthSteps)
        #expect(editor.asksWorkoutPlace)
        editor.unitLabel = "pages"
        editor.category = .reading
        editor.reconcileTrackingSource()
        #expect(editor.suitableSources.isEmpty)
        #expect(editor.buildGoal()?.trackingSource == nil)
        #expect(!editor.asksWorkoutPlace, "the workout-place question is never asked for unrelated goals")
        editor.tracking = .manual
        #expect(editor.buildGoal()?.tracking == .manual)

        editor.category = .fitness
        editor.unitLabel = "workouts"
        editor.tracking = .automaticWhenAuthorized
        editor.workoutPlace = .preferNotToSay
        #expect(await editor.save() != nil)
        #expect(await deps.tracking.store.gymSettings().preference == .preferNotToSay)
    }

    @Test("Gym places can be searched, saved and removed, up to the limit")
    func gymPlaces() async {
        let deps = AppDependencies.preview
        let model = TrackingSettingsViewModel(dependencies: deps)
        await model.load()
        model.query = "iron"
        await model.search()
        #expect(model.results.count == 2)
        await model.add(model.results[0])
        #expect(model.gym.locations.count == 1)
        #expect(await deps.tracking.store.gymSettings().locations.first?.name.contains("sample") == true)
        await model.remove(model.gym.locations[0])
        #expect(await deps.tracking.store.gymSettings().locations.isEmpty)
        model.query = "x"
        await model.search()
        #expect(model.results.isEmpty)
    }

    @Test("A countdown stops at zero from timestamps alone, survives relaunch, and logs once")
    func countdown() async throws {
        let deps = AppDependencies.preview
        let goal = DevelopmentFixtures.spanishGoal
        let store = MemoryTimerStore()
        var current = DevelopmentFixtures.referenceDate
        let timer = FocusTimerViewModel(goal: goal, dependencies: deps, store: store, clock: { current })
        timer.selectedMode = .countdown(seconds: 900)
        timer.start()
        #expect(store.states[goal.id]?.countdownEndsAt == current.addingTimeInterval(900))
        current += 400
        timer.pause()
        current += 5000
        timer.start()
        #expect(store.states[goal.id]?.countdownEndsAt == current.addingTimeInterval(500))
        // The app is killed and reopened long after the countdown ended: no ticks happened in between.
        current += 3 * 3600
        let reopened = FocusTimerViewModel(goal: goal, dependencies: deps, store: store, clock: { current })
        #expect(reopened.isCountdownComplete)
        #expect(reopened.elapsed == 900 && reopened.clockText == "00:00")
        #expect(!reopened.isRunning)
        let before = try await deps.goals.entries(for: goal.id).count
        await reopened.finish()
        #expect(reopened.savedEntry?.value == 900)
        #expect(try await deps.goals.entries(for: goal.id).count == before + 1)
        #expect(reopened.history.first?.outcome == .logged)
        #expect(reopened.history.first?.entryID == reopened.savedEntry?.id)
    }

    @Test("Cancelling logs no progress but keeps the session in history")
    func cancel() async throws {
        let deps = AppDependencies.preview
        let goal = DevelopmentFixtures.spanishGoal
        var current = DevelopmentFixtures.referenceDate
        let timer = FocusTimerViewModel(goal: goal, dependencies: deps, store: MemoryTimerStore(), clock: { current })
        let before = try await deps.goals.entries(for: goal.id).count
        timer.start()
        current += 300
        await timer.cancel()
        #expect(!timer.hasSession)
        #expect(try await deps.goals.entries(for: goal.id).count == before)
        #expect(timer.history.map(\.outcome) == [.cancelled])
        #expect(timer.history.first?.seconds == 300)
    }
}

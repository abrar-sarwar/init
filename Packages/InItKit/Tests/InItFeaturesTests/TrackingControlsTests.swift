import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

/// A Health provider that records what it is asked for, so a test can prove what was not.
private actor RecordingHealth: TrackingProvider {
    nonisolated let sourceIDs: [TrackingSourceID]
    nonisolated let isFixture = false
    private(set) var requested: [TrackingSourceID] = []
    private(set) var read: [TrackingSourceID] = []
    private var granted: Set<TrackingSourceID> = []
    private let readings: [TrackingSourceID: [TrackingEvent]]
    private let failing: Set<TrackingSourceID>

    init(sources: [TrackingSourceID], readings: [TrackingSourceID: [TrackingEvent]] = [:], failing: Set<TrackingSourceID> = []) {
        sourceIDs = sources
        self.readings = readings
        self.failing = failing
    }

    func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        granted.contains(source) ? .requested : .notDetermined
    }

    func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        requested.append(source)
        granted.insert(source)
        return .requested
    }

    func grant(_ source: TrackingSourceID) {
        granted.insert(source)
    }

    func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        read.append(source)
        if failing.contains(source) {
            throw TrackingError.readFailed(reason: "offline")
        }
        return TrackingBatch(events: readings[source] ?? [], anchor: TrackingAnchor(lastSync: now))
    }
}

private let referenceNow = DevelopmentFixtures.referenceDate

private func stepEvents(_ days: Int = 2) -> [TrackingEvent] {
    (1 ... days).map { back in
        let start = referenceNow.addingTimeInterval(Double(-back) * 86_400)
        return TrackingEvent(
            sourceID: .healthSteps, dedupKey: "day-\(back)", measurement: 9000, unit: .steps, timestamp: start, periodStart: start,
            periodEnd: start.addingTimeInterval(86_400), evidence: .deviceCorroborated
        )
    }
}

@Suite("Per-integration controls")
@MainActor
struct TrackingControlsTests {
    private func stepsGoal(_ deps: AppDependencies) async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: "8,000 steps", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 8000, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: referenceNow.addingTimeInterval(-10 * 86_400)
        )
        try await deps.goals.save(goal)
        return goal
    }

    @Test("A disconnected source is not read and not requested, and says so; connecting again turns it back on")
    func disabledSourceIsLeftAlone() async throws {
        let health = RecordingHealth(sources: [.healthSteps], readings: [.healthSteps: stepEvents()])
        await health.grant(.healthSteps)
        var deps = AppDependencies.preview
        deps.tracking.providers = [health]
        let goal = try await stepsGoal(deps)
        let coordinator = TrackingCoordinator(dependencies: deps)

        await coordinator.disconnect(.healthSteps)
        let off = await coordinator.sync()
        #expect(await health.read.isEmpty, "nothing is read for a disconnected source")
        #expect(off.recorded == 0 && off.notes.contains { $0.contains("turned off") })
        #expect(await coordinator.status(for: .healthSteps)?.isEnabled == false)
        #expect(await coordinator.status(for: .healthSteps)?.summary == "Turned off in InIt")
        #expect(await health.requested.isEmpty)
        #expect(try await deps.goals.entries(for: goal.id).isEmpty)

        _ = await coordinator.connect(.healthSteps)
        let on = await coordinator.sync()
        #expect(await health.read == [.healthSteps])
        #expect(on.recorded == 2)
        #expect(await coordinator.status(for: .healthSteps)?.isEnabled == true)
    }

    @Test("Connecting asks only for that source's own types, never the others")
    func purposeSpecificRequests() async {
        let health = RecordingHealth(sources: [.healthSteps, .healthSleep, .insightRestingHeartRate])
        var deps = AppDependencies.preview
        deps.tracking.providers = [health]
        let coordinator = TrackingCoordinator(dependencies: deps)
        _ = await coordinator.connect(.insightRestingHeartRate)
        #expect(await health.requested == [.insightRestingHeartRate])
        _ = await coordinator.connect(.insightRestingHeartRate)
        #expect(await health.requested == [.insightRestingHeartRate], "never re-asked once answered")
    }

    @Test("The last successful read is recorded per source, and a failed read does not move it")
    func lastSuccessfulSync() async throws {
        let health = RecordingHealth(
            sources: [.healthSteps, .healthSleep], readings: [.healthSteps: stepEvents()], failing: [.healthSleep]
        )
        await health.grant(.healthSteps)
        await health.grant(.healthSleep)
        var deps = AppDependencies.preview
        deps.tracking.providers = [health]
        _ = try await stepsGoal(deps)
        let sleep = Goal(
            ownerID: deps.currentUserID, title: "Sleep", category: .sleep, target: GoalTarget(
                metric: .duration,
                value: 7 * 3600,
                cadence: .daily
            ),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSleep, createdAt: referenceNow.addingTimeInterval(-86_400)
        )
        try await deps.goals.save(sleep)
        let coordinator = TrackingCoordinator(dependencies: deps)
        let report = await coordinator.sync()
        #expect(await coordinator.status(for: .healthSteps)?.lastSuccessfulSync == report.syncedAt)
        #expect(await coordinator.status(for: .healthSleep)?.lastSuccessfulSync == nil)
        #expect(report.notes.contains { $0.contains("offline") })
    }

    @Test("A source with nothing yet says Health may be catching up, not that nothing happened, and records no zero")
    func delayedHealthSync() async throws {
        let health = RecordingHealth(sources: [.healthSteps])
        await health.grant(.healthSteps)
        var deps = AppDependencies.preview
        deps.tracking.providers = [health]
        let goal = try await stepsGoal(deps)
        let report = await TrackingCoordinator(dependencies: deps).sync()
        #expect(report.recorded == 0 && report.notes.contains { $0.contains("take a while") })
        #expect(try await deps.goals.entries(for: goal.id).isEmpty)
    }

    @Test("Personal insights are read only after they are switched on, one at a time, and only for the person who turned them on")
    func insightsAreOptIn() async {
        let start = referenceNow.addingTimeInterval(-86_400)
        let reading = TrackingEvent(
            sourceID: .insightRestingHeartRate, dedupKey: "day-1", measurement: 58, unit: .beatsPerMinute, timestamp: start,
            periodStart: start, periodEnd: start.addingTimeInterval(86_400), evidence: .deviceCorroborated
        )
        let health = RecordingHealth(
            sources: TrackingRegistry.personalInsightSources, readings: [.insightRestingHeartRate: [reading]]
        )
        var deps = AppDependencies.preview
        deps.tracking.providers = [health]
        let coordinator = TrackingCoordinator(dependencies: deps)

        _ = await coordinator.sync()
        #expect(await health.read.isEmpty, "nothing is read or asked for until a switch is turned on")
        #expect(await coordinator.enabledInsights().isEmpty)

        _ = await coordinator.connect(.insightRestingHeartRate)
        _ = await coordinator.sync()
        #expect(await health.read == [.insightRestingHeartRate], "only the one that is on")
        #expect(await health.requested == [.insightRestingHeartRate])
        let stored = await deps.tracking.store.events(source: .insightRestingHeartRate)
        #expect(stored.count == 1 && stored[0].healthOwnerID == deps.currentUserID)

        await coordinator.disconnect(.insightRestingHeartRate)
        _ = await coordinator.sync()
        #expect(await health.read == [.insightRestingHeartRate], "turned off again, so not read again")
    }

    @Test("Settings lists insights separately, off by default, and shows no trend before there is data")
    func settingsInsights() async {
        let deps = AppDependencies.preview
        let model = TrackingSettingsViewModel(dependencies: deps)
        await model.load()
        #expect(model.insights.map(\.id) == TrackingRegistry.personalInsightSources)
        #expect(model.insights.allSatisfy { !$0.isOn && $0.trend == nil })
        #expect(!model.healthStatuses.contains { TrackingRegistry.isOptIn($0.source.id) })
    }
}

@Suite("The Automatically tracked card")
@MainActor
struct AutomaticTrackingCardTests {
    private func goal(_ deps: AppDependencies, tracking: TrackingPreference = .manual, source: TrackingSourceID? = nil) -> Goal {
        Goal(
            ownerID: deps.currentUserID, title: "10,000 steps", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 10_000, cadence: .daily),
            tracking: tracking, trackingSource: source, createdAt: referenceNow.addingTimeInterval(-86_400)
        )
    }

    @Test("It is offered only where the registry offers a source, with the best one recommended")
    func offered() {
        let deps = AppDependencies.preview
        let steps = GoalTrackingChange.suitableSources(for: goal(deps))
        #expect(steps.first?.id == .healthSteps)
        let reading = Goal(
            ownerID: deps.currentUserID, title: "Read", category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 10, cadence: .daily)
        )
        #expect(GoalTrackingChange.suitableSources(for: reading).isEmpty)
        let model = AutomaticTrackingCardModel(dependencies: deps, suitable: steps, source: nil, isTracking: false) { _, _ in }
        #expect(model.isOffered && model.source == .healthSteps && model.state?.isRecommended == true)
        let none = AutomaticTrackingCardModel(dependencies: deps, suitable: [], source: nil, isTracking: false) { _, _ in }
        #expect(!none.isOffered && none.state == nil)
    }

    @Test("Wording: plain reasons, never the framework's name, honest about each state")
    func wording() async throws {
        var deps = AppDependencies.preview
        let health = RecordingHealth(sources: [.healthSteps, .healthWorkouts])
        deps.tracking.providers = [health]
        let steps = try #require(TrackingSource.source(.healthSteps))
        let coordinator = TrackingCoordinator(dependencies: deps)
        let notConnected = await AutomaticTrackingCardState.make(
            source: steps, status: coordinator.status(for: .healthSteps), isTracking: false, suitable: [steps]
        )
        #expect(notConnected.connection == .notConnected && notConnected.tracking == .off)
        #expect(notConnected.explanation == TrackingRegistry.permissionReason(for: .healthSteps))
        #expect(!notConnected.explanation.contains("HealthKit"))
        #expect(notConnected.symbolName == steps.symbolName)
        await coordinator.connect(.healthSteps)
        let waiting = await AutomaticTrackingCardState.make(
            source: steps, status: coordinator.status(for: .healthSteps), isTracking: true, suitable: [steps]
        )
        #expect(waiting.connection == .connected && waiting.tracking == .waitingForFirstReading && waiting.lastSync == nil)
        await coordinator.disconnect(.healthSteps)
        let off = await AutomaticTrackingCardState.make(
            source: steps, status: coordinator.status(for: .healthSteps), isTracking: true, suitable: [steps]
        )
        #expect(off.connection == .turnedOff && off.tracking == .off && !off.canDisconnect)
        let missing = AutomaticTrackingCardState.make(source: steps, status: nil, isTracking: false, suitable: [steps])
        #expect(missing.connection == .unavailable("Not available in this build"))
    }

    @Test("Turning it on connects only that source, saves the choice, and turning it off goes back to check-ins by hand")
    func turnOnAndOff() async throws {
        var deps = AppDependencies.preview
        let health = RecordingHealth(sources: [.healthSteps], readings: [.healthSteps: stepEvents()])
        deps.tracking.providers = [health]
        let saved = goal(deps)
        try await deps.goals.save(saved)
        let model = AutomaticTrackingCardModel(
            dependencies: deps, suitable: GoalTrackingChange.suitableSources(for: saved), source: nil, isTracking: false
        ) { [deps] isTracking, source in
            guard let fresh = try? await deps.goals.goal(id: saved.id) else { return }
            try? await deps.goals.save(GoalTrackingChange.apply(isTracking: isTracking, source: source, to: fresh, now: referenceNow))
        }
        await model.turnOn()
        #expect(await health.requested == [.healthSteps])
        #expect(model.isTracking)
        let tracked = try await deps.goals.goal(id: saved.id)
        #expect(tracked.tracking == .automaticWhenAuthorized && tracked.trackingSource == .healthSteps && tracked
            .trackingSince == referenceNow)
        #expect(model.state?.lastSync != nil, "the first read happened")
        await model.useManual()
        let manual = try await deps.goals.goal(id: saved.id)
        #expect(manual.tracking == .manual && manual.trackingSource == nil)
        await model.turnOn()
        await model.disconnect()
        #expect(!model.isTracking && model.message?.contains("history") == true)
        #expect(await TrackingCoordinator(dependencies: deps).status(for: .healthSteps)?.isEnabled == false)
    }

    @Test("Switching source while tracking moves the goal to it; a new source counts from now so nothing is counted twice")
    func switching() async throws {
        let deps = AppDependencies.preview
        let before = goal(deps, tracking: .automaticWhenAuthorized, source: .healthWorkouts)
        let changed = GoalTrackingChange.apply(isTracking: true, source: .healthSteps, to: before, now: referenceNow)
        #expect(changed.trackingSource == .healthSteps && changed.trackingSince == referenceNow)
        let same = GoalTrackingChange.apply(isTracking: true, source: .healthWorkouts, to: before, now: referenceNow)
        #expect(same.trackingSince == before.trackingSince, "choosing the same source again changes nothing")
        var observed: [(Bool, TrackingSourceID?)] = []
        let model = try AutomaticTrackingCardModel(
            dependencies: deps,
            suitable: [#require(TrackingSource.source(.healthSteps)), #require(TrackingSource.source(.healthWorkouts))],
            source: .healthSteps, isTracking: true
        ) { isTracking, source in observed.append((isTracking, source)) }
        await model.choose(.healthWorkouts)
        #expect(observed.count == 1 && observed[0].0 && observed[0].1 == .healthWorkouts)
        await model.choose(.healthSleep)
        #expect(observed.count == 1, "a source that doesn't fit this commitment can't be chosen")
    }

    @Test("A denied permission is not asked again and the person is pointed at Settings")
    func denied() async throws {
        var deps = AppDependencies.preview
        deps.tracking.providers = [DeniedHealth()]
        let steps = try #require(TrackingSource.source(.healthSteps))
        let status = await TrackingCoordinator(dependencies: deps).status(for: .healthSteps)
        let state = AutomaticTrackingCardState.make(source: steps, status: status, isTracking: false, suitable: [steps])
        #expect(state.connection == .accessOff && state.offersSettingsLink)
        let model = AutomaticTrackingCardModel(dependencies: deps, suitable: [steps], source: .healthSteps, isTracking: false) { _, _ in }
        await model.turnOn()
        #expect(!model.isTracking && model.message?.contains("Settings") == true)
    }
}

private struct DeniedHealth: TrackingProvider {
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

@Suite("Goal editor: bounds, units and sharing")
@MainActor
struct GoalEditorBoundsTests {
    private func editor(_ goal: Goal? = nil) -> GoalEditorViewModel {
        GoalEditorViewModel(dependencies: .preview, goal: goal, now: { referenceNow })
    }

    @Test("A limit is saved as a ceiling, entered in hours, and read back the same way")
    func limitRoundTrip() throws {
        let form = editor()
        form.title = "Screen time"
        form.category = .wellness
        form.metricKind = .duration
        form.cadence = .daily
        form.setDurationUnit(.hours)
        form.targetText = "2"
        form.bound = .atMost
        let goal = try #require(form.buildGoal())
        #expect(goal.target.bound == .atMost && goal.target.value == 7200 && goal.target.metric == .duration)
        let reopened = editor(goal)
        #expect(reopened.bound == .atMost && reopened.durationUnit == .hours && reopened.targetText == "2")
        #expect(try #require(reopened.buildGoal()).target == goal.target)
    }

    @Test("Switching minutes and hours, or kilometers and miles, carries the number across")
    func unitSwitching() {
        let form = editor()
        form.metricKind = .duration
        form.targetText = "90"
        form.setDurationUnit(.hours)
        #expect(form.targetText == "1.5" && form.targetValue == 5400)
        form.setDurationUnit(.minutes)
        #expect(form.targetText == "90" && form.targetValue == 5400)
        form.metricKind = .quantity
        form.unitLabel = "km"
        form.targetText = "10"
        form.setDistanceUnit(.miles)
        #expect(form.unitLabel == "mi" && form.targetText == "6.21")
        form.setDistanceUnit(.kilometers)
        #expect(form.unitLabel == "km" && form.targetText == "10")
        form.metricKind = .count
        form.unitLabel = "pages"
        #expect(form.distanceUnit == nil)
    }

    @Test("A yes/no commitment cannot be a limit; goals made before bounds existed open as minimums")
    func defaults() throws {
        let form = editor()
        form.title = "Stretch"
        form.metricKind = .completion
        form.bound = .atMost
        #expect(!form.canSetBound)
        #expect(try #require(form.buildGoal()).target.bound == .atLeast)
        let old = Goal(
            ownerID: UserID(), title: "Read", category: .reading,
            target: GoalTarget(metric: .duration, value: 1800, cadence: .daily), createdAt: referenceNow
        )
        let reopened = editor(old)
        #expect(reopened.bound == .atLeast && reopened.durationUnit == .minutes && reopened.targetText == "30" && !reopened.sharesProgress)
    }

    @Test("Sharing a commitment's progress is off until the person turns it on, and is saved with the goal")
    func sharingConsent() throws {
        let form = editor()
        form.title = "Walk"
        #expect(!form.sharesProgress)
        #expect(try #require(form.buildGoal()).sharesProgress == false)
        form.sharesProgress = true
        #expect(try #require(form.buildGoal()).sharesProgress)
    }
}

@Suite("Nutrition permissions")
struct NutritionPermissionTests {
    private actor Spy: NutritionHealthReading {
        private(set) var requestedMeasures: [Set<NutritionMeasure>] = []
        func authorization() async -> TrackingAuthorization {
            .notDetermined
        }

        func requestAuthorization() async -> TrackingAuthorization {
            requestedMeasures.append(Set(NutritionMeasure.allCases))
            return .requested
        }

        func authorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
            .notDetermined
        }

        func requestAuthorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
            requestedMeasures.append(measures)
            return .requested
        }

        func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
            []
        }
    }

    @Test("Five measures exist, and a goal can ask for just the one it needs")
    func perMeasure() async {
        #expect(Set(NutritionMeasure.allCases) == [.energy, .protein, .carbohydrate, .fat, .water])
        let spy = Spy()
        _ = await spy.requestAuthorization(for: [.water])
        _ = await spy.requestAuthorization(for: [.protein])
        _ = await spy.requestAuthorization()
        #expect(await spy.requestedMeasures == [[.water], [.protein], Set(NutritionMeasure.allCases)])
    }

    @Test("A reader that only implements the whole-screen request still answers per-measure calls, asking for everything")
    func defaultsForward() async {
        struct WholeOnly: NutritionHealthReading {
            func authorization() async -> TrackingAuthorization {
                .requested
            }

            func requestAuthorization() async -> TrackingAuthorization {
                .requested
            }

            func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
                []
            }
        }
        let reader = WholeOnly()
        #expect(await reader.authorization(for: [.water]) == .requested)
        #expect(await reader.requestAuthorization(for: [.water]) == .requested)
        #expect(await (try? reader.records(for: UserID(), measures: [.water], in: DateInterval(start: Date(), duration: 1), now: Date()))?
            .isEmpty == true)
    }
}

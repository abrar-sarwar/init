import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// A test Health store holding whatever workouts the test puts in it.
private actor WorkoutHealthStore: AppleHealthAuthorizing {
    nonisolated let sourceIDs: [TrackingSourceID] = [.healthWorkouts]
    nonisolated let isFixture = false
    private var workouts: [TrackingEvent] = []

    func add(_ workout: TrackingEvent) {
        workouts.append(workout)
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

/// Location access that has never been asked for, and remembers what it was told to watch.
private actor ScriptedGymMonitor: GymAttendanceMonitoring {
    private(set) var requestCount = 0
    private(set) var monitored: [GymLocation] = []
    private var status: TrackingAuthorization
    private let answer: TrackingAuthorization

    init(status: TrackingAuthorization = .notDetermined, answer: TrackingAuthorization = .authorized) {
        self.status = status
        self.answer = answer
    }

    func availability() async -> TrackingAvailability {
        .available
    }

    func authorization() async -> TrackingAuthorization {
        status
    }

    func requestAuthorization() async -> TrackingAuthorization {
        requestCount += 1
        status = answer
        return answer
    }

    func monitor(_ locations: [GymLocation]) async {
        monitored = locations
    }
}

@Suite("Setting up how a goal is tracked")
@MainActor
struct GoalTrackingSetupTests {
    private var now: Date {
        DevelopmentFixtures.referenceDate
    }

    private func dependencies(health: (any AppleHealthAuthorizing)?, monitor: (any GymAttendanceMonitoring)? = nil) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "goal-tracking-\(UUID().uuidString)",
            isDirectory: true
        )
        let goals = LocalGoalRepository(store: LocalStore(directory: directory))
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.tracking = TrackingServices(providers: health.map { [$0] } ?? [], gymMonitor: monitor, places: FixturePlaceSearch())
        return deps
    }

    private func gymEditor(_ deps: AppDependencies, title: String = "Go to the gym") -> GoalEditorViewModel {
        let editor = GoalEditorViewModel(dependencies: deps, now: { DevelopmentFixtures.referenceDate.addingTimeInterval(-10 * 86_400) })
        editor.title = title
        editor.category = .fitness
        editor.metricKind = .count
        editor.unitLabel = "sessions"
        editor.targetText = "3"
        editor.shapeChanged()
        return editor
    }

    @Test("The Automatically tracked card is the one control for Health on the goal: switching it moves the editor's status")
    func cardDrivesTheEditor() async {
        let health = ScriptedAppleHealthProvider()
        let editor = gymEditor(dependencies(health: health))
        await editor.loadTrackingContext()
        let card = editor.trackingCardModel
        #expect(!editor.tracksWithHealth && editor.healthHeadline == "Track with Apple Health")
        await card.turnOn()
        #expect(editor.tracksWithHealth && editor.healthHeadline == "Tracking with Apple Health")
        await card.useManual()
        #expect(!editor.tracksWithHealth && editor.tracking == .manual && editor.healthHeadline == "Track with Apple Health")
    }

    @Test("With Apple Health already connected, a new gym goal is tracked by it and says so, without asking for anything")
    func connectedHealthIsShownAndUsed() async throws {
        let health = ScriptedAppleHealthProvider(status: .requested)
        let editor = gymEditor(dependencies(health: health))
        #expect(editor.healthSource?.id == .healthWorkouts)
        #expect(editor.healthHeadline == "Track with Apple Health", "nothing is claimed before Health has been checked")
        await editor.loadTrackingContext()
        #expect(editor.tracksWithHealth)
        #expect(editor.healthHeadline == "Tracking with Apple Health")
        #expect(editor.healthDetail.contains("Apple Health"))
        #expect(editor.isHealthSimulated, "a stand-in for Health is labelled as one")
        #expect(!editor.canConnectHealth)
        let goal = try #require(editor.buildGoal())
        #expect(goal.tracking == .automaticWhenAuthorized && goal.trackingSource == .healthWorkouts)
        #expect(goal.visibility == .private)
        #expect(await health.requestCount == 0, "showing the goal asks the system for nothing")
    }

    @Test("Without Apple Health connected the goal stays on check-ins until the person taps Connect")
    func connectingFromTheGoal() async {
        let health = ScriptedAppleHealthProvider()
        let editor = gymEditor(dependencies(health: health))
        await editor.loadTrackingContext()
        #expect(!editor.tracksWithHealth && editor.tracking == .manual)
        #expect(editor.healthHeadline == "Track with Apple Health")
        #expect(editor.canConnectHealth)
        #expect(await health.requestCount == 0)
        await editor.connectAppleHealth()
        #expect(await health.requestCount == 1)
        #expect(editor.tracksWithHealth && editor.healthHeadline == "Tracking with Apple Health")
        #expect(!editor.canConnectHealth, "the system is never asked a second time")
        await editor.connectAppleHealth()
        #expect(await health.requestCount == 1)
        #expect(editor.buildGoal()?.trackingSource == .healthWorkouts)
    }

    @Test("Where Health can't be used the goal says why and stays on check-ins")
    func healthUnavailable() async {
        let editor = gymEditor(dependencies(health: nil))
        await editor.loadTrackingContext()
        #expect(!editor.tracksWithHealth && !editor.canConnectHealth && !editor.isHealthConnected)
        #expect(editor.healthDetail.contains("isn't available"))
        #expect(editor.buildGoal()?.tracking == .manual)
    }

    @Test("The default follows the goal's shape, and never overrides a choice or an existing goal")
    func defaultFollowsShape() async {
        let deps = dependencies(health: ScriptedAppleHealthProvider(status: .requested))
        let editor = gymEditor(deps)
        await editor.loadTrackingContext()
        #expect(editor.tracksWithHealth)
        // A reading goal has nothing in Health: it goes back to check-ins rather than keeping a stale source.
        editor.category = .reading
        editor.unitLabel = "pages"
        editor.shapeChanged()
        #expect(editor.healthSource == nil && editor.tracking == .manual)
        #expect(editor.buildGoal()?.trackingSource == nil)
        // Steps do, and the reading changes with the shape.
        editor.category = .fitness
        editor.unitLabel = "steps"
        editor.shapeChanged()
        #expect(editor.tracksWithHealth && editor.trackingSource == .healthSteps)
        #expect(!editor.canCountGymVisits, "steps are not something a gym visit can supply")
        // Once the person switches it off it stays off, whatever the goal turns into.
        editor.setTracksWithHealth(false)
        editor.unitLabel = "sessions"
        editor.shapeChanged()
        #expect(!editor.tracksWithHealth && editor.tracking == .manual)
        editor.setTracksWithHealth(true)
        #expect(editor.trackingSource == .healthWorkouts)

        // A goal that already exists keeps the tracking it was saved with.
        let saved = Goal(
            ownerID: deps.currentUserID, title: "Go to the gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly), createdAt: now
        )
        let editing = GoalEditorViewModel(dependencies: deps, goal: saved)
        await editing.loadTrackingContext()
        #expect(editing.tracking == .manual && editing.healthHeadline == "Track with Apple Health")
        #expect(!editing.countsGymVisits, "an existing goal is not opted in to visits by its name")
    }

    @Test("Connecting Health from the card and then adding the gym leaves the goal tracked by Health, with visits counting too")
    func connectThenAddTheGym() async {
        let monitor = ScriptedGymMonitor()
        let editor = gymEditor(dependencies(health: ScriptedAppleHealthProvider(), monitor: monitor))
        await editor.loadTrackingContext()
        await editor.trackingCardModel.turnOn()
        #expect(editor.tracksWithHealth && editor.healthHeadline == "Tracking with Apple Health")
        editor.gymQuery = "iron"
        await editor.searchGyms()
        await editor.addGym(editor.gymResults[0])
        editor.syncTrackingCard()
        #expect(editor.isCountingGymVisits)
        #expect(editor.tracksWithHealth, "adding the gym must not move the goal off Apple Health")
        #expect(editor.healthHeadline == "Tracking with Apple Health")
        #expect(editor.trackingCardModel.isTracking)
        #expect(
            !editor.trackingCardModel.suitable.contains { $0.permission == .location },
            "gym visits are an add-on to Health workouts, not a rival source on the card"
        )
        #expect(editor.trackingCardModel.source == editor.trackingSource)
    }

    @Test("A goal already tracked by gym visits keeps that choice on the card")
    func gymOnlyGoalKeepsItsSource() {
        let all = TrackingImporter.suitableSources(metric: .completion, category: .fitness).compactMap(TrackingSource.source)
        #expect(!AutomaticTrackingCardModel.choices(from: all, keeping: nil).contains { $0.id == .gymAttendance })
        #expect(AutomaticTrackingCardModel.choices(from: all, keeping: .gymAttendance).contains { $0.id == .gymAttendance })
        let gymOnly = [TrackingSource.source(.gymAttendance)].compactMap { $0 }
        #expect(AutomaticTrackingCardModel.choices(from: gymOnly, keeping: nil).count == 1, "nothing else to offer: keep it")
    }

    @Test("Saving a gym on the goal keeps it on the device, asks for location once and counts visits for that goal")
    func savingAGym() async throws {
        let monitor = ScriptedGymMonitor()
        let deps = dependencies(health: ScriptedAppleHealthProvider(status: .requested), monitor: monitor)
        let editor = gymEditor(deps)
        await editor.loadTrackingContext()
        #expect(editor.canCountGymVisits)
        #expect(editor.gymLocations.isEmpty && editor.gymStatusLine == nil && !editor.isCountingGymVisits)
        editor.gymQuery = "x"
        await editor.searchGyms()
        #expect(editor.gymResults.isEmpty, "one letter is not a search")
        editor.gymQuery = "iron"
        await editor.searchGyms()
        #expect(editor.gymResults.count == 2)
        #expect(await monitor.requestCount == 0, "searching asks for nothing")
        await editor.addGym(editor.gymResults[0])
        #expect(editor.gymLocations.map(\.name) == ["Iron Fitness (sample)"])
        #expect(editor.gymResults.isEmpty && editor.gymQuery.isEmpty)
        #expect(await monitor.requestCount == 1)
        #expect(await monitor.monitored.map(\.name) == ["Iron Fitness (sample)"])
        #expect(editor.gymStatusLine?.contains("20 minutes") == true)
        #expect(!editor.canAskForLocation)
        #expect(editor.isCountingGymVisits)
        await editor.addGym(PlaceResult(name: "Iron Fitness (sample)", subtitle: "", latitude: 37.3349, longitude: -122.009))
        #expect(editor.gymLocations.count == 1, "the same place is saved once")

        let goal = try #require(await editor.save())
        let settings = await deps.tracking.store.gymSettings()
        #expect(settings.locations.count == 1)
        #expect(settings.countsVisits(for: goal.id))

        // Switching it off on the goal takes the goal off the list; the place stays saved.
        let editing = GoalEditorViewModel(dependencies: deps, goal: goal)
        await editing.loadTrackingContext()
        #expect(editing.countsGymVisits && editing.gymLocations.count == 1)
        editing.countsGymVisits = false
        #expect(await editing.save() != nil)
        #expect(await !deps.tracking.store.gymSettings().countsVisits(for: goal.id))
        #expect(await deps.tracking.store.gymSettings().locations.count == 1)
        await editing.removeGym(editing.gymLocations[0])
        #expect(await deps.tracking.store.gymSettings().locations.isEmpty)
        #expect(await monitor.monitored.isEmpty)
    }

    @Test("A saved gym does not turn a run into a gym visit, and a refused permission is said plainly")
    func otherGoalsAndDeniedLocation() async throws {
        let monitor = ScriptedGymMonitor(answer: .denied)
        let deps = dependencies(health: ScriptedAppleHealthProvider(status: .requested), monitor: monitor)
        await deps.tracking.store.saveGymSettings(GymSettings(locations: [GymLocation(name: "Iron Works", latitude: 1, longitude: 2)]))
        let run = gymEditor(deps, title: "Run 3 times a week")
        await run.loadTrackingContext()
        #expect(run.tracksWithHealth && run.gymLocations.count == 1)
        #expect(!run.countsGymVisits && !run.isCountingGymVisits)
        #expect(run.canAskForLocation)
        let goal = try #require(await run.save())
        #expect(await !deps.tracking.store.gymSettings().countsVisits(for: goal.id))

        let gym = gymEditor(deps, title: "Lift three times a week")
        await gym.loadTrackingContext()
        #expect(gym.countsGymVisits, "a goal that is plainly about the gym counts visits to the gym already saved")
        await gym.allowLocation()
        #expect(await monitor.requestCount == 1)
        #expect(gym.gymStatusLine?.contains("Settings") == true)
        #expect(!gym.canAskForLocation)
        await gym.allowLocation()
        #expect(await monitor.requestCount == 1, "a refusal is never asked about again")
        #expect(await monitor.monitored.isEmpty)
    }

    @Test("A late workout replaces the visit for measured and binary goals", arguments: [false, true])
    func visitThenWorkout(binary: Bool) async throws {
        let health = WorkoutHealthStore()
        let deps = dependencies(health: health)
        let calendar = deps.engine.calendar
        let editor = gymEditor(deps)
        if binary {
            editor.metricKind = .completion
        }
        await editor.loadTrackingContext()
        editor.gymQuery = "iron"
        await editor.searchGyms()
        await editor.addGym(editor.gymResults[0])
        let goal = try #require(await editor.save())
        let place = try #require(await deps.tracking.store.gymSettings().locations.first)
        let coordinator = TrackingCoordinator(dependencies: deps)

        // Nothing happened yet: nothing is recorded and nothing is invented.
        #expect(await coordinator.sync().recorded == 0)
        #expect(try await deps.goals.entries(for: goal.id).isEmpty)

        // Yesterday morning: 55 minutes at the gym, with no workout recorded.
        let arrival = calendar.startOfDay(for: now).addingTimeInterval(-86_400 + 6 * 3600)
        await deps.tracking.store.recordArrival(locationID: place.id, at: arrival)
        await deps.tracking.store.recordDeparture(locationID: place.id, at: arrival.addingTimeInterval(55 * 60))
        #expect(await coordinator.sync().recorded == 1)
        var entries = try await deps.goals.entries(for: goal.id)
        #expect(entries.count == 1)
        #expect(entries[0].source == .location && entries[0].evidence == .attendanceDetected && entries[0].value == 1)
        #expect(entries[0].recordedAt != arrival)
        #expect(await coordinator.sync().recorded == 0, "syncing again changes nothing")
        #expect(try await deps.goals.entries(for: goal.id).count == 1)

        // The watch syncs late: a workout during that same visit arrives in Apple Health.
        await health.add(TrackingEvent(
            sourceID: .healthWorkouts, dedupKey: "late-workout", measurement: 1, unit: .count,
            timestamp: arrival.addingTimeInterval(45 * 60), periodStart: arrival.addingTimeInterval(5 * 60),
            periodEnd: arrival.addingTimeInterval(45 * 60), evidence: .deviceCorroborated
        ))
        await coordinator.sync()
        entries = try await deps.goals.entries(for: goal.id)
        #expect(entries.count == 1, "one session, not two")
        #expect(entries[0].source == .healthKit && entries[0].evidence == .deviceCorroborated)

        // An evening run is a separate session but cannot complete a binary goal again.
        await health.add(TrackingEvent(
            sourceID: .healthWorkouts, dedupKey: "evening-run", measurement: 1, unit: .count,
            timestamp: arrival.addingTimeInterval(12 * 3600), periodStart: arrival.addingTimeInterval(11.5 * 3600),
            periodEnd: arrival.addingTimeInterval(12 * 3600), evidence: .deviceCorroborated
        ))
        await coordinator.sync()
        #expect(try await deps.goals.entries(for: goal.id).count == (binary ? 1 : 2))
        #expect(await coordinator.sync().recorded == 0)
    }

    @Test("With Health switched off for the goal's account, a visit still counts")
    func visitsWithoutHealth() async throws {
        let deps = dependencies(health: nil)
        await deps.tracking.store.saveGymSettings(GymSettings(locations: [GymLocation(name: "Iron Works", latitude: 1, longitude: 2)]))
        let place = try #require(await deps.tracking.store.gymSettings().locations.first)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Go to the gym", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly),
            tracking: .automaticWhenAuthorized, trackingSource: .healthWorkouts, createdAt: now.addingTimeInterval(-10 * 86_400)
        )
        try await deps.goals.save(goal)
        var settings = await deps.tracking.store.gymSettings()
        settings.setCountsVisits(true, for: goal.id)
        await deps.tracking.store.saveGymSettings(settings)
        let arrival = deps.engine.calendar.startOfDay(for: now).addingTimeInterval(-86_400 + 7 * 3600)
        await deps.tracking.store.recordArrival(locationID: place.id, at: arrival)
        await deps.tracking.store.recordDeparture(locationID: place.id, at: arrival.addingTimeInterval(40 * 60))
        let report = await TrackingCoordinator(dependencies: deps).sync()
        #expect(report.recorded == 1)
        #expect(report.notes.contains { $0.contains("Workouts") }, "the report still says Health could not be read")
        #expect(try await deps.goals.entries(for: goal.id).map(\.source) == [.location])
    }
}

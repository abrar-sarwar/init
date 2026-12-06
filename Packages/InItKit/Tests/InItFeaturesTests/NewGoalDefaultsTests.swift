import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// Phase 5.2: New Goal infers how a goal is tracked and refuses targets that can't be met.
@MainActor
@Suite("Stabilization: New Goal defaults and validation")
struct NewGoalDefaultsTests {
    private let now = DevelopmentFixtures.referenceDate

    private func dependencies(health: (any AppleHealthAuthorizing)? = nil) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("new-goal-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.reminders = nil
        deps.tracking = TrackingServices(providers: health.map { [$0] } ?? [], gymMonitor: nil, places: nil)
        return deps
    }

    private func editor(_ deps: AppDependencies) -> GoalEditorViewModel {
        GoalEditorViewModel(dependencies: deps, now: { now })
    }

    @Test("Focused time starts on the focus timer, and is saved with it")
    func focusSuggestsTheTimer() async throws {
        let editor = editor(dependencies())
        await editor.loadTrackingContext()
        editor.title = "Study 45 minutes a day"
        #expect(editor.metricKind == .duration)
        #expect(editor.trackingSuggestion == .focusTimer)
        #expect(editor.chosenTrackingSource?.id == .focusTimer)
        #expect(editor.otherTrackingSources.map(\.id) == [.focusTimer])
        let goal = try #require(editor.buildGoal())
        #expect(goal.tracking == .automaticWhenAuthorized && goal.trackingSource == .focusTimer)
        #expect(TrackingPolicy(for: goal).input == .timer)
    }

    @Test("Reading is checked in by hand, even for a time")
    func readingStaysManual() async throws {
        let editor = editor(dependencies())
        await editor.loadTrackingContext()
        editor.title = "Read 30 minutes"
        #expect(editor.trackingSuggestion == .manual)
        #expect(editor.chosenTrackingSource == nil)
        let goal = try #require(editor.buildGoal())
        #expect(goal.tracking == .manual && goal.trackingSource == nil)
    }

    @Test("Steps start on Apple Health when it is connected, and are only offered when it is not")
    func stepsSuggestHealth() async {
        let connected = editor(dependencies(health: ScriptedAppleHealthProvider(status: .requested)))
        await connected.loadTrackingContext()
        connected.title = "Walk 8,000 steps every day"
        #expect(connected.trackingSuggestion == .appleHealth(.healthSteps))
        #expect(connected.tracksWithHealth)

        let notConnected = editor(dependencies(health: ScriptedAppleHealthProvider()))
        await notConnected.loadTrackingContext()
        notConnected.title = "Walk 8,000 steps every day"
        #expect(notConnected.trackingSuggestion == .appleHealth(.healthSteps))
        #expect(!notConnected.tracksWithHealth, "nothing is switched on before Health is connected")
        #expect(notConnected.healthHeadline == "Track with Apple Health")
    }

    @Test("The person's choice in the menu wins, and a later change of name doesn't undo it")
    func choiceWins() async {
        let editor = editor(dependencies())
        await editor.loadTrackingContext()
        editor.title = "Study 45 minutes"
        editor.chooseTracking(nil)
        #expect(editor.chosenTrackingSource == nil)
        editor.title = "Study 50 minutes"
        #expect(editor.chosenTrackingSource == nil)
        editor.chooseTracking(.focusTimer)
        #expect(editor.chosenTrackingSource?.id == .focusTimer)
        editor.chooseTracking(.healthSleep)
        #expect(editor.chosenTrackingSource == nil, "a source that doesn't suit the goal is never saved")
    }

    @Test("A focus default goes away when the goal stops being timed")
    func defaultFollowsTheShape() async {
        let editor = editor(dependencies())
        await editor.loadTrackingContext()
        editor.title = "Study 45 minutes"
        #expect(editor.chosenTrackingSource?.id == .focusTimer)
        editor.title = "Study"
        #expect(editor.metricKind == .completion)
        #expect(editor.chosenTrackingSource == nil)
    }

    @Test("More time than the period holds, or part of an occasion, is refused with a plain reason")
    func impossibleTargets() {
        let editor = editor(dependencies())
        editor.title = "Practice"
        editor.metricKind = .duration
        editor.cadence = .daily
        editor.setDurationUnit(.hours)
        editor.targetText = "25"
        #expect(!editor.validate())
        #expect(editor.validationMessage == "A day only has 24 hours.")
        editor.cadence = .weekly
        #expect(editor.validate())
        editor.targetText = "169"
        #expect(!editor.validate())
        editor.cadence = .total
        #expect(editor.validate(), "one big target has no period to overflow")

        editor.metricKind = .count
        editor.cadence = .weekly
        editor.unitLabel = "runs"
        editor.targetText = "2.5"
        #expect(!editor.validate())
        #expect(editor.validationMessage == "Use a whole number of times.")
        editor.targetText = "3"
        #expect(editor.validate())
    }

    @Test("A deadline today is allowed; one before today is not")
    func deadlineToday() {
        let editor = editor(dependencies())
        editor.title = "Finish the course"
        editor.cadence = .total
        editor.deadline = Calendar.autoupdatingCurrent.startOfDay(for: now)
        #expect(editor.validate())
        editor.deadline = now.addingTimeInterval(-2 * 86_400)
        #expect(!editor.validate())
    }
}

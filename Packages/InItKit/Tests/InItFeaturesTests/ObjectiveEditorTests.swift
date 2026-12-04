import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// Phase 3 and 4 in the New Goal form and onboarding: Milo's commitments for a broad goal are only added when picked,
/// existing goals are linked instead of copied, and a similar goal is raised before anything is created.
@MainActor
@Suite("Stabilization: objectives and duplicates in New Goal")
struct ObjectiveEditorTests {
    private let now = Date(timeIntervalSince1970: 1_795_996_800)

    private func dependencies() -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("objective-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.reminders = nil
        return deps
    }

    private func editor(_ deps: AppDependencies) -> GoalEditorViewModel {
        GoalEditorViewModel(dependencies: deps, now: { now })
    }

    private func goals(_ deps: AppDependencies) async throws -> [Goal] {
        try await deps.goals.goals(ownedBy: deps.currentUserID)
    }

    @Test("A broad goal shows Milo's commitments, none picked, and saving makes only the goal")
    func suggestionsNeedApproval() async throws {
        let deps = dependencies()
        let editor = editor(deps)
        await editor.loadTrackingContext()
        editor.title = "Lose weight"
        #expect(editor.objective == .loseWeight)
        #expect(editor.recommendations.count == 4)
        #expect(editor.chosenRecommendations.isEmpty)
        let saved = try #require(await editor.save())
        #expect(try await goals(deps).map(\.id) == [saved.id], "no commitment was created without being picked")
    }

    @Test("Picked commitments are created and linked to the objective")
    func pickedCommitmentsAreLinked() async throws {
        let deps = dependencies()
        let editor = editor(deps)
        await editor.loadTrackingContext()
        editor.title = "Improve my fitness"
        editor.toggleRecommendation("objective-walk")
        editor.toggleRecommendation("objective-sleep")
        editor.toggleRecommendation("objective-sleep")
        let objective = try #require(await editor.save())
        let all = try await goals(deps)
        #expect(all.count == 2)
        let walk = try #require(all.first { $0.id != objective.id })
        #expect(walk.title == "Walk 6,000 steps")
        #expect(walk.objectiveID == objective.id)
        #expect(objective.objectiveID == nil)

        let detail = GoalDetailViewModel(goal: objective, dependencies: deps)
        await detail.load()
        #expect(detail.supporting.map(\.id) == [walk.id])
        let child = GoalDetailViewModel(goal: walk, dependencies: deps)
        await child.load()
        #expect(child.objective?.id == objective.id)
    }

    @Test("An existing goal that covers a commitment is linked, not duplicated, and keeps its target")
    func existingGoalIsLinked() async throws {
        let deps = dependencies()
        let steps = Goal(
            ownerID: deps.currentUserID, title: "Walk 8,000 steps every day", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 8000, cadence: .daily), createdAt: now
        )
        try await deps.goals.save(steps)
        let editor = editor(deps)
        await editor.loadTrackingContext()
        editor.title = "Lose weight"
        let walk = try #require(editor.recommendations.first { $0.id == "objective-walk" })
        #expect(walk.existing?.id == steps.id)
        editor.toggleRecommendation(walk.id)
        let objective = try #require(await editor.save())
        let all = try await goals(deps)
        #expect(all.count == 2)
        let linked = try #require(all.first { $0.id == steps.id })
        #expect(linked.objectiveID == objective.id)
        #expect(linked.target == steps.target)
    }

    @Test("'Not now' makes the goal on its own")
    func dismissingSuggestions() async throws {
        let deps = dependencies()
        let editor = editor(deps)
        editor.title = "Be more productive"
        editor.toggleRecommendation("objective-focus")
        editor.dismissObjective()
        editor.title = "Be more productive every day"
        #expect(editor.objective == nil && editor.recommendations.isEmpty)
        _ = try #require(await editor.save())
        #expect(try await goals(deps).count == 1)
    }

    @Test("A reading goal never gets weight questions")
    func readingGoalGetsNoWeightSetup() {
        let editor = editor(dependencies())
        editor.title = "Read 20 pages a day"
        #expect(editor.objective == nil)
        #expect(editor.healthKind == nil)
    }

    @Test("A similar goal is raised before anything is created")
    func duplicateIsRaisedFirst() async throws {
        let deps = dependencies()
        let existing = Goal(
            ownerID: deps.currentUserID, title: "Walk 10,000 steps", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 10_000, cadence: .daily), createdAt: now
        )
        try await deps.goals.save(existing)
        let editor = editor(deps)
        editor.title = "Get 10k steps every day"
        #expect(await editor.save() == nil)
        #expect(editor.similarGoal?.id == existing.id)
        #expect(try await goals(deps).count == 1, "nothing was created while the person decides")

        let edit = try #require(editor.editorForSimilarGoal())
        #expect(edit.isEditing && edit.title == "Walk 10,000 steps")

        let separate = try #require(await editor.createSeparately())
        #expect(try await goals(deps).count == 2)
        #expect(separate.id != existing.id)
        let untouched = try await deps.goals.goal(id: existing.id)
        #expect(untouched == existing, "the existing goal and its progress are never merged or changed")
    }

    @Test("Different commitments toward the same aim are not flagged")
    func distinctGoalsSaveDirectly() async throws {
        let deps = dependencies()
        try await deps.goals.save(Goal(
            ownerID: deps.currentUserID, title: "Walk 8,000 steps", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 8000, cadence: .daily), createdAt: now
        ))
        let editor = editor(deps)
        editor.title = "Run 3 times a week"
        #expect(await editor.save() != nil)
        #expect(editor.similarGoal == nil)
    }

    @Test("Editing a goal is never flagged as a duplicate of itself")
    func editingIsNotADuplicate() async throws {
        let deps = dependencies()
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Read 10 pages", category: .reading,
            target: GoalTarget(metric: .quantity(unitLabel: "pages"), value: 10, cadence: .daily), createdAt: now
        )
        try await deps.goals.save(goal)
        let editor = GoalEditorViewModel(dependencies: deps, goal: goal, now: { now })
        editor.targetText = "15"
        #expect(await editor.save() != nil)
    }

    @Test("Onboarding: typing an outcome offers its commitments and adds nothing")
    func onboardingOffersCommitments() async throws {
        var deps = dependencies()
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: deps.currentUserID, email: "sam@example.com", expiresAt: nil))
        let session = SessionController(dependencies: deps)
        await session.refresh()
        let onboarding = OnboardingViewModel(dependencies: deps, session: session, reduceMotion: true)
        onboarding.customGoalTitle = "I want to lose weight"
        await onboarding.proposeCustomGoal()
        #expect(onboarding.objective == .loseWeight)
        #expect(onboarding.suggestions.map(\.title).contains("Walk 6,000 steps"))
        #expect(onboarding.suggestion == nil)
        #expect(try await goals(deps).isEmpty)
        onboarding.clearObjective()
        #expect(!onboarding.suggestions.map(\.title).contains("Walk 6,000 steps"))

        onboarding.customGoalTitle = "Read 20 pages a day"
        await onboarding.proposeCustomGoal()
        #expect(onboarding.objective == nil)
    }
}

import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing
@testable import InItFeatures

/// Req 12: weight questions appear only when the goal is about weight. The New Goal form shows `WeightSetupFields`
/// exactly when `healthKind?.weightDirection` is set (GoalEditorView), and saving writes a `WeightPlan` only then.
/// Onboarding never asks weight questions: a weight outcome is offered as a plain commitment there.
@MainActor
@Suite("Req 12: weight setup only when relevant")
struct WeightSetupRelevanceTests {
    private let now = Date(timeIntervalSince1970: 1_795_996_800)

    private func dependencies() -> AppDependencies {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("weight-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.healthRecords = InMemoryHealthRecordsRepository()
        deps.reminders = nil
        return deps
    }

    private func editor(_ deps: AppDependencies) -> GoalEditorViewModel {
        GoalEditorViewModel(dependencies: deps, now: { now })
    }

    /// What decides whether the form shows the weight fields (GoalEditorView: `healthKind?.weightDirection`).
    private func showsWeightFields(_ editor: GoalEditorViewModel) -> Bool {
        editor.healthKind?.weightDirection != nil
    }

    @Test("Typing 'Lose weight' offers the weight setup; taking it makes the weight fields relevant and keeps the outcome")
    func loseWeightByName() async {
        let editor = editor(dependencies())
        editor.title = "Lose weight"
        #expect(editor.objective == .loseWeight)
        #expect(editor.objective?.healthKind == .loseWeight, "the objective card offers the weight setup")
        #expect(editor.healthKind == nil && !showsWeightFields(editor), "offered, never applied on its own")

        await editor.setUpObjectiveHealthPlan()
        #expect(editor.healthKind == .loseWeight)
        #expect(editor.healthKind?.weightDirection == .lose)
        #expect(showsWeightFields(editor))
        #expect(editor.objective == .loseWeight, "the outcome and its suggestions stay while the name changes")
        #expect(editor.visibility == .private)
    }

    @Test("Picking 'Lose weight' as a health goal saves the goal as a weight goal with its weight plan")
    func loseWeightPickedSavesPlan() async throws {
        let deps = dependencies()
        let editor = editor(deps)
        await editor.selectHealthGoal(.loseWeight)
        #expect(editor.healthKind == .loseWeight && showsWeightFields(editor))
        editor.weightSetup.ageBand = .adult
        editor.weightSetup.weightUnit = .kilograms
        editor.weightSetup.current = "82"
        editor.weightSetup.target = "76"

        let saved = try #require(await editor.save())
        #expect(saved.healthKind == .loseWeight)
        let plan = try #require(await deps.healthRecords.plan(for: saved.id))
        #expect(plan.direction == .lose)
        #expect(plan.startKilograms == 82 && plan.goalKilograms == 76)
        #expect(await deps.healthRecords.measurements(for: deps.currentUserID).map(\.kilograms) == [82])
    }

    @Test("Gain and maintain weight get the weight setup too, each with its own direction")
    func otherWeightKinds() async {
        for (kind, direction) in [(HealthGoalKind.gainWeight, WeightDirection.gain), (.maintainWeight, .maintain)] {
            let editor = editor(dependencies())
            await editor.selectHealthGoal(kind)
            #expect(editor.healthKind == kind)
            #expect(editor.healthKind?.weightDirection == direction)
        }
        let editor = editor(dependencies())
        editor.title = "Gain weight"
        #expect(editor.objective?.healthKind == .gainWeight)
    }

    @Test("Only the three weight kinds, and only the weight outcomes, lead to weight questions")
    func onlyWeightKinds() {
        let weightKinds = HealthGoalKind.allCases.filter { $0.weightDirection != nil }
        #expect(Set(weightKinds) == [.loseWeight, .gainWeight, .maintainWeight])
        let weightOutcomes = GoalObjective.allCases.filter { $0.healthKind?.weightDirection != nil }
        #expect(Set(weightOutcomes) == [.loseWeight, .gainWeight])
    }

    @Test("A reading goal never gets weight questions, even when the objective setup is asked for")
    func readingGoal() async throws {
        let deps = dependencies()
        let editor = editor(deps)
        editor.title = "Read 20 pages a day"
        #expect(editor.objective == nil)
        await editor.setUpObjectiveHealthPlan()
        #expect(editor.healthKind == nil && !showsWeightFields(editor))
        let saved = try #require(await editor.save())
        #expect(saved.healthKind == nil)
        #expect(await deps.healthRecords.plans(for: deps.currentUserID).isEmpty)
    }

    @Test("A steps goal is a health goal but gets no weight questions and saves no weight plan")
    func stepsGoal() async throws {
        let deps = dependencies()
        let editor = editor(deps)
        editor.title = "Walk 8,000 steps a day"
        #expect(editor.objective == nil && editor.healthKind == nil)

        await editor.selectHealthGoal(.increaseSteps)
        #expect(editor.healthKind == .increaseSteps)
        #expect(!showsWeightFields(editor))
        let saved = try #require(await editor.save())
        #expect(saved.healthKind == .increaseSteps)
        #expect(await deps.healthRecords.plan(for: saved.id) == nil)
        #expect(await deps.healthRecords.plans(for: deps.currentUserID).isEmpty)
        #expect(await deps.healthRecords.measurements(for: deps.currentUserID).isEmpty)
    }

    @Test("Leaving the weight setup clears the weight answers and hides the fields")
    func clearingWeightGoal() async {
        let editor = editor(dependencies())
        await editor.selectHealthGoal(.loseWeight)
        editor.weightSetup.current = "90"
        editor.clearHealthGoal()
        #expect(editor.healthKind == nil && !showsWeightFields(editor))
        #expect(editor.weightSetup.current.isEmpty)
    }

    @Test("Onboarding asks no weight questions: a weight outcome is offered as a plain commitment, saved without a plan")
    func onboardingHasNoWeightSetup() async throws {
        var deps = dependencies()
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: deps.currentUserID, email: "sam@example.com", expiresAt: nil))
        let session = SessionController(dependencies: deps)
        await session.refresh()
        let onboarding = OnboardingViewModel(dependencies: deps, session: session, reduceMotion: true)

        onboarding.customGoalTitle = "I want to lose weight"
        await onboarding.proposeCustomGoal()
        #expect(onboarding.objective == .loseWeight)
        let first = try #require(onboarding.suggestions.first)
        #expect(first.id == HealthGoalKind.loseWeight.commitment.id, "the weight commitment, in their own words")
        onboarding.choose(first)
        await onboarding.confirmGoal()
        let planted = try await deps.goals.goals(ownedBy: deps.currentUserID)
        #expect(planted.count == 1)
        #expect(planted.first?.healthKind == nil, "the weight setup is left for New Goal")
        #expect(await deps.healthRecords.plans(for: deps.currentUserID).isEmpty)
        #expect(await deps.healthRecords.profile(for: deps.currentUserID) == nil, "no age, height or units asked")

        onboarding.clearObjective()
        onboarding.customGoalTitle = "Read 20 pages a day"
        await onboarding.proposeCustomGoal()
        #expect(onboarding.objective == nil, "a reading goal is not a weight outcome")
        #expect(onboarding.suggestion?.id != HealthGoalKind.loseWeight.commitment.id)
    }
}

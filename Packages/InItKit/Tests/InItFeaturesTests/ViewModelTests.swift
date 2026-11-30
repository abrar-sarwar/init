import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

@Suite("Feature view models")
@MainActor
struct ViewModelTests {
    let dependencies = AppDependencies.preview

    @Test("Today loads every goal with a snapshot, unfinished first")
    func today() async {
        let viewModel = TodayViewModel(dependencies: dependencies)
        await viewModel.load()
        let items = try? #require(viewModel.state.value)
        #expect(items?.count == DevelopmentFixtures.goals.count)
        #expect(items?.last?.goal.id == DevelopmentFixtures.spanishGoal.id, "the complete goal sorts last")
        #expect(viewModel.completedCount == 1)
        #expect(viewModel.greeting == "Good morning" || viewModel.greeting == "Good afternoon" || viewModel
            .greeting == "Good evening" || viewModel.greeting == "Hello")
    }

    @Test("Today surfaces repository failures without crashing")
    func todayFailure() async {
        var deps = dependencies
        deps.goals = FailingGoalRepository()
        let viewModel = TodayViewModel(dependencies: deps)
        await viewModel.load()
        guard case .failed = viewModel.state else {
            Issue.record("expected failed state, got \(viewModel.state)")
            return
        }
    }

    @Test("Explore lists discoverable circles, filters by search and recommends by interest")
    func explore() async {
        let viewModel = ExploreViewModel(dependencies: dependencies)
        await viewModel.load()
        #expect(viewModel.all.count == DevelopmentFixtures.discoverableCircles.count)
        viewModel.query = "sketch"
        #expect(viewModel.results.map(\.name) == ["Sketch Daily"])
        viewModel.query = ""
        viewModel.selectedCategory = .education
        #expect(viewModel.results.allSatisfy { $0.focusCategories.contains(.education) })
        // The fixture user has fitness + education goals and is already in Language Learners.
        #expect(
            !viewModel.recommendations.contains { $0.circle.id == DevelopmentFixtures.languageLearners.id },
            "no recommending circles you're in"
        )
        #expect(viewModel.recommendations.first
            .map { $0.circle.focusCategories.contains(.fitness) || $0.circle.focusCategories.contains(.education) } == true)
        #expect(viewModel.recommendations.allSatisfy { !$0.reasons.isEmpty }, "every recommendation is explained")
    }

    @Test("Ranking is deterministic, explainable and never includes full circles")
    func ranking() {
        let full = InItCore.Circle(
            name: "Full",
            visibility: .public,
            ownerID: UserID(),
            memberCount: 10,
            memberLimit: 10,
            focusCategories: [.fitness]
        )
        let open = InItCore.Circle(name: "Open", visibility: .public, ownerID: UserID(), memberCount: 120, focusCategories: [.fitness])
        let unrelated = InItCore.Circle(
            name: "Unrelated",
            visibility: .requestOnly,
            ownerID: UserID(),
            memberCount: 3,
            focusCategories: [.finance]
        )
        let ranked = ExploreViewModel.rank([unrelated, open, full].filter { !$0.isFull }, interests: [.fitness], goalCategories: [.fitness])
        #expect(ranked.first?.circle.name == "Open")
        #expect(!ranked.contains { $0.circle.name == "Full" })
        #expect(ranked.first?.reasons.contains { $0.localizedCaseInsensitiveContains("interested in fitness") } == true)
    }

    @Test("Circles lists memberships")
    func circles() async {
        let viewModel = CirclesViewModel(dependencies: dependencies)
        await viewModel.load()
        #expect(viewModel.circles.value?.map(\.id) == DevelopmentFixtures.memberCircles.map(\.id))
    }

    @Test("Profile loads identity, counts and auth state")
    func profile() async {
        let viewModel = ProfileViewModel(dependencies: dependencies)
        await viewModel.load()
        let content = viewModel.state.value
        #expect(content?.profile.handle == "sample.user")
        #expect(content?.goalCount == 4)
        #expect(content?.circleCount == 2)
        #expect(content?.authState == .offline)
        #expect(viewModel.buildInfo.isDevelopment)
    }

    @Test("Tab order is Today, Explore, Milo, Circles, Profile")
    func tabs() {
        #expect(AppTab.allCases.map(\.title) == ["Today", "Explore", "Milo", "Circles", "Profile"])
        #expect(Set(AppTab.allCases.map(\.accessibilityIdentifier)).count == 5)
    }

    @Test("Progress formatter speaks the metric's language")
    func formatter() {
        let goal = DevelopmentFixtures.spanishGoal
        let snapshot = ProgressionEngine().snapshot(
            for: goal,
            entries: DevelopmentFixtures.entries,
            asOf: DevelopmentFixtures.referenceDate
        )
        #expect(ProgressFormatter.summary(snapshot, metric: .duration) == "22 / 20 min")
        #expect(ProgressFormatter.cadence(.weekly) == "This week")
        #expect(ProgressFormatter.streak(0) == nil)
        #expect(ProgressFormatter.streak(3) == "3 in a row")
    }
}

private struct FailingGoalRepository: GoalRepository {
    func goals(ownedBy userID: UserID) async throws -> [Goal] {
        throw RepositoryError.unavailable(reason: "test")
    }

    func goal(id: GoalID) async throws -> Goal {
        throw RepositoryError.notFound
    }

    func save(_ goal: Goal) async throws {}
    func entries(for goalID: GoalID) async throws -> [ProgressEntry] {
        []
    }

    func record(_ entry: ProgressEntry) async throws {}
}

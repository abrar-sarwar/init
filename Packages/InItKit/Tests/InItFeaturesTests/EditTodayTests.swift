import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Editing Today")
@MainActor
struct EditTodayTests {
    private struct World {
        var dependencies: AppDependencies
        let goals: InMemoryGoalRepository
        let directory: URL
        let me: UserID
        var now: Date {
            dependencies.dateProvider.now()
        }

        /// The same account after the app is quit and opened again: a new store over the same files.
        func relaunched() -> AppDependencies {
            var copy = dependencies
            copy.dashboards = LocalDashboardStore(store: LocalStore(directory: directory))
            return copy
        }
    }

    private func world() -> World {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-today-\(UUID().uuidString)")
        let me = UserID()
        let goals = InMemoryGoalRepository()
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.goals = goals
        deps.goalMaintenance = nil
        deps.profiles = InMemoryProfileRepository(profiles: [
            UserProfile(id: me, handle: "me", displayName: "Alex Rivera", interests: [.reading], onboardingCompletedAt: Date()),
        ])
        deps.nutrition = InMemoryNutritionRepository()
        deps.healthRecords = InMemoryHealthRecordsRepository()
        deps.dashboards = LocalDashboardStore(store: LocalStore(directory: directory))
        deps.tracking = TrackingServices(providers: [], sampleProvider: SampleHealthTrackingProvider())
        return World(dependencies: deps, goals: goals, directory: directory, me: me)
    }

    private func goal(_ owner: UserID, _ title: String, now: Date, age: Double) -> Goal {
        Goal(
            ownerID: owner, title: title, category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 20, cadence: .daily),
            createdAt: now.addingTimeInterval(-age * 86_400)
        )
    }

    @Test("Nobody has to arrange anything: a new account opens Today in the default layout")
    func noCustomizationRequired() async throws {
        let w = world()
        try await w.goals.save(goal(w.me, "Read", now: w.now, age: 3))
        let today = TodayViewModel(dependencies: w.dependencies)
        await today.load()
        #expect(today.layout.sections == TodaySection.defaultOrder)
        #expect(today.layout.hasDefaultLayout)
        #expect(today.modules.map(\.module.kind) == [.reading])

        // Opening the editor and leaving with Done changes nothing: tiles keep following the goals.
        let editor = DashboardEditorViewModel(dependencies: w.dependencies)
        await editor.load()
        #expect(editor.isDefault)
        await editor.save()
        let saved = await w.dependencies.dashboards.configuration(for: w.me)
        #expect(saved?.isCustomized == false)
        try await w.goals.save(Goal(
            ownerID: w.me, title: "Ship it", category: .personalProjects,
            target: GoalTarget(metric: .completion, value: 1, cadence: .total(deadline: nil)), createdAt: w.now
        ))
        await today.load()
        #expect(today.modules.map(\.module.kind).contains(.projectMilestones), "an untouched dashboard still follows new goals")
    }

    @Test("Reorder sections, hide some, add and remove tiles, put goals first: kept across a relaunch, and restored in one tap")
    func editPersistAndRestore() async throws {
        let w = world()
        let older = goal(w.me, "Older", now: w.now, age: 5)
        let newer = goal(w.me, "Newer", now: w.now, age: 1)
        try await w.goals.save(older)
        try await w.goals.save(newer)

        let editor = DashboardEditorViewModel(dependencies: w.dependencies)
        await editor.load()
        // Circle progress to the top, recent activity and the recap hidden.
        let circles = try #require(editor.sections.firstIndex(of: .circles))
        editor.moveSections(from: [circles], to: 0)
        editor.setShown(.recentActivity, false)
        editor.setShown(.weeklyRecap, false)
        editor.setShown(.commitments, false)
        #expect(editor.isShown(.commitments), "today's commitments can't be hidden")
        // Water and weight added, the reading tile removed.
        editor.add(DashboardModule(.water))
        editor.add(DashboardModule(.weightTrend))
        editor.remove(DashboardModule(.reading))
        #expect(!editor.addable.contains(DashboardModule(.water)))
        editor.move(from: [1], to: 0)
        editor.setPrioritized(newer.id, true)
        #expect(!editor.isDefault)
        await editor.save()

        // Quit and reopen.
        let today = TodayViewModel(dependencies: w.relaunched())
        await today.load()
        #expect(today.layout.sections.first == .circles)
        #expect(!today.layout.isVisible(.recentActivity))
        #expect(!today.layout.isVisible(.weeklyRecap))
        #expect(today.layout.isVisible(.dashboard))
        #expect(today.modules.map(\.module.kind) == [.weightTrend, .water])
        #expect(today.open.map(\.goal.title) == ["Newer", "Older"], "the goal put first leads; otherwise the older one would")

        // The weight tile says there is nothing yet rather than showing a zero, then shows the trend.
        let empty = try #require(today.modules.first { $0.module.kind == .weightTrend })
        #expect(empty.status == .noData)
        #expect(empty.destination == .weight)
        try await w.dependencies.healthRecords.save(
            WeightMeasurement(ownerID: w.me, kilograms: 80, measuredAt: w.now.addingTimeInterval(-10 * 86_400), createdAt: w.now),
            now: w.now
        )
        try await w.dependencies.healthRecords.save(
            WeightMeasurement(ownerID: w.me, kilograms: 79.2, measuredAt: w.now.addingTimeInterval(-3600), createdAt: w.now),
            now: w.now
        )
        await today.load()
        let weight = try #require(today.modules.first { $0.module.kind == .weightTrend })
        #expect(weight.status == .value)
        #expect(weight.headline == "79.2")
        #expect(weight.unit == "kg")
        #expect(weight.detail == "Down 0.8 kg in 30 days")

        // Restore: shown in the editor at once, saved with Done.
        let again = DashboardEditorViewModel(dependencies: w.relaunched())
        await again.load()
        #expect(again.sections.first == .circles)
        #expect(again.isPrioritized(newer.id))
        await again.restoreDefault()
        #expect(again.isDefault)
        #expect(again.sections == TodaySection.defaultOrder)
        #expect(again.chosen.map(\.kind) == [.reading])
        await again.save()
        let restored = TodayViewModel(dependencies: w.relaunched())
        await restored.load()
        #expect(restored.layout.hasDefaultLayout)
        #expect(restored.modules.map(\.module.kind) == [.reading])
        #expect(restored.open.map(\.goal.title) == ["Older", "Newer"])
    }

    @Test("Saving tiles alone keeps the sections the person arranged, and an archived goal drops out of 'first'")
    func tilesKeepLayout() async throws {
        let w = world()
        let reading = goal(w.me, "Read", now: w.now, age: 2)
        try await w.goals.save(reading)
        let service = DashboardService(dependencies: w.dependencies)
        await service.save(DashboardConfiguration(hiddenSections: [.friendMatches], priorityGoals: [reading.id, reading.id]))
        await service.save([DashboardModule(.water)])
        let saved = await service.configuration()
        #expect(saved.hiddenSections == [.friendMatches])
        #expect(saved.priorityGoals == [reading.id], "a goal is put first once")
        #expect(saved.modules == [DashboardModule(.water)] && saved.isCustomized)

        var archived = reading
        archived.isArchived = true
        try await w.goals.save(archived)
        let editor = DashboardEditorViewModel(dependencies: w.dependencies)
        await editor.load()
        #expect(editor.priorityGoals.isEmpty)
    }

    @Test("Done before the editor has loaded leaves the saved layout as it was")
    func saveBeforeLoad() async throws {
        let w = world()
        let reading = goal(w.me, "Read", now: w.now, age: 2)
        try await w.goals.save(reading)
        let stored = DashboardConfiguration(
            modules: [DashboardModule(.water)], isCustomized: true,
            hiddenSections: [.recentActivity], priorityGoals: [reading.id]
        )
        await w.dependencies.dashboards.save(stored, for: w.me)
        let editor = DashboardEditorViewModel(dependencies: w.dependencies)
        #expect(!editor.isLoaded)
        await editor.restoreDefault()
        await editor.save()
        #expect(await w.dependencies.dashboards.configuration(for: w.me) == stored)
    }

    /// Goals that can't be read, as when the connection drops.
    private struct FailingGoals: GoalRepository {
        func goals(ownedBy _: UserID) async throws -> [Goal] {
            throw RepositoryError.unavailable(reason: "offline")
        }

        func goal(id _: GoalID) async throws -> Goal {
            throw RepositoryError.unavailable(reason: "offline")
        }

        func save(_: Goal) async throws {
            throw RepositoryError.unavailable(reason: "offline")
        }

        func entries(for _: GoalID) async throws -> [ProgressEntry] {
            throw RepositoryError.unavailable(reason: "offline")
        }

        func record(_: ProgressEntry) async throws {
            throw RepositoryError.unavailable(reason: "offline")
        }
    }

    @Test("The stored layout applies even when the goals can't be read: hidden sections stay hidden")
    func layoutWithoutGoals() async {
        var w = world()
        await w.dependencies.dashboards.save(
            DashboardConfiguration(sectionOrder: [.circles], hiddenSections: [.recentActivity, .friendMatches]), for: w.me
        )
        w.dependencies.goals = FailingGoals()
        let today = TodayViewModel(dependencies: w.dependencies)
        #expect(!today.isLayoutKnown, "nothing below the top is drawn before the layout is known")
        await today.load()
        if case .failed = today.state {} else {
            Issue.record("the goals fetch was expected to fail")
        }
        #expect(today.isLayoutKnown)
        #expect(!today.layout.isVisible(.recentActivity))
        #expect(!today.layout.isVisible(.friendMatches))
        #expect(today.layout.sectionOrder == [.circles])
    }
}

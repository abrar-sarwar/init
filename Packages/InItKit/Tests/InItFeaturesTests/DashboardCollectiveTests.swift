import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Shared circle goals and the Today dashboard")
@MainActor
struct DashboardCollectiveTests {
    private struct World {
        var dependencies: AppDependencies
        let circles: LocalCircleRepository
        let goals: InMemoryGoalRepository
        let me: UserID
        let owner: UserID
        let friend: UserID
        let circle: InItCore.Circle
        var now: Date {
            dependencies.dateProvider.now()
        }

        func `as`(_ user: UserID) -> AppDependencies {
            var copy = dependencies
            copy.currentUserID = user
            return copy
        }
    }

    /// A circle owned by someone else that `me` and `friend` have joined. Real circle store, fresh everything else.
    private func world(health: (any TrackingProvider)? = nil) async throws -> World {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("collective-\(UUID().uuidString)"))
        let circles = LocalCircleRepository(store: store, seed: nil)
        let me = UserID(), owner = UserID(), friend = UserID()
        let goals = InMemoryGoalRepository()
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.circles = circles
        deps.circleManager = circles
        deps.goals = goals
        deps.goalMaintenance = nil
        deps.profiles = InMemoryProfileRepository(profiles: [
            UserProfile(id: me, handle: "me", displayName: "Alex Rivera", interests: [.reading, .fitness], onboardingCompletedAt: Date()),
        ])
        deps.blocks = InMemoryBlockRepository()
        deps.collective = InMemoryCollectiveRepository()
        deps.nutrition = InMemoryNutritionRepository()
        deps.dashboards = InMemoryDashboardStore()
        deps.tracking = TrackingServices(providers: health.map { [$0] } ?? [], sampleProvider: SampleHealthTrackingProvider())
        let circle = InItCore.Circle(name: "Page Turners", visibility: .public, ownerID: owner, focusCategories: [.reading])
        try await circles.create(circle, ownerID: owner)
        try await circles.join(circleID: circle.id, userID: me)
        try await circles.join(circleID: circle.id, userID: friend)
        return World(dependencies: deps, circles: circles, goals: goals, me: me, owner: owner, friend: friend, circle: circle)
    }

    private func goal(
        _ owner: UserID,
        _ title: String,
        _ value: Double,
        _ cadence: GoalCadence,
        now: Date,
        unit: String = "pages"
    ) -> Goal {
        Goal(
            ownerID: owner, title: title, category: .reading, target: GoalTarget(
                metric: .count(unitLabel: unit),
                value: value,
                cadence: cadence
            ),
            createdAt: now.addingTimeInterval(-20 * 86_400)
        )
    }

    @Test("Only owners and admins set shared goals, only members see them, and linking is each person's own choice")
    func whoCanDoWhat() async throws {
        let w = try await world()
        let mine = CollectiveService(dependencies: w.dependencies)
        await #expect(throws: CollectiveService.Failure.notAllowed) { try await mine.createSharedGoal(title: "Read more", in: w.circle.id) }
        let owners = CollectiveService(dependencies: w.as(w.owner))
        await #expect(throws: CollectiveService.Failure.needsTitle) { try await owners.createSharedGoal(title: "   ", in: w.circle.id) }
        let shared = try await owners.createSharedGoal(title: "Read more", category: .reading, in: w.circle.id)

        let stranger = CollectiveService(dependencies: w.as(UserID()))
        #expect(await stranger.state(for: w.circle) == nil, "a non-member is shown nothing")
        await #expect(throws: CollectiveService.Failure.notAMember) { try await stranger.createSharedGoal(title: "Mine", in: w.circle.id) }
        #expect(await stranger.candidates(for: shared).isEmpty)

        let empty = try #require(await mine.state(for: w.circle))
        #expect(empty.sharedGoals.map(\.goal.title) == ["Read more"])
        #expect(empty.weekFraction == nil, "a shared goal nobody has joined has no figure yet")
        #expect(!empty.canManage)
        #expect(await owners.state(for: w.circle)?.canManage == true)
        #expect(await mine.contributions().isEmpty, "nothing is shared until the person links something")

        // My commitments: a manual one can be linked, a Health-fed one cannot, and says why.
        let reading = goal(w.me, "Read 20 pages", 20, .weekly, now: w.now)
        var steps = goal(w.me, "8,000 steps", 8000, .daily, now: w.now, unit: "steps")
        steps.tracking = .automaticWhenAuthorized
        steps.trackingSource = .healthSteps
        try await w.goals.save(reading)
        try await w.goals.save(steps)
        let candidates = await mine.candidates(for: shared)
        #expect(candidates.map(\.goal.title) == ["Read 20 pages", "8,000 steps"], "linkable commitments come first")
        #expect(candidates.map(\.ineligibility) == [nil, .appleHealth])
        await #expect(throws: CollectiveService.Failure.ineligible(.appleHealth)) { try await mine.link(steps, to: shared) }
        // Someone else's commitment can't be linked on their behalf.
        await #expect(throws: CollectiveService.Failure.ineligible(.notYours)) { try await owners.link(reading, to: shared) }
        try await mine.link(reading, to: shared)
        #expect(await mine.candidates(for: shared).first?.isLinked == true)
        await #expect(throws: CollectiveService.Failure.notAllowed) { try await mine.archive(shared) }
    }

    @Test("One check-in moves the personal goal and the circle's shared progress together")
    func oneSourceOfTruth() async throws {
        let w = try await world()
        let owners = CollectiveService(dependencies: w.as(w.owner))
        let mine = CollectiveService(dependencies: w.dependencies)
        let shared = try await owners.createSharedGoal(title: "Read more", in: w.circle.id)
        let reading = goal(w.me, "Read 20 pages", 20, .weekly, now: w.now)
        let theirs = goal(w.friend, "Read 200 pages", 200, .weekly, now: w.now)
        try await w.goals.save(reading)
        try await w.goals.save(theirs)
        try await mine.link(reading, to: shared)
        try await CollectiveService(dependencies: w.as(w.friend)).link(theirs, to: shared)

        var state = try #require(await mine.state(for: w.circle))
        #expect(state.weekFraction == 0)
        #expect(state.participantCount == 2)
        #expect(state.sharedGoals.first?.progress.contribution(of: w.me)?.hasData == false)
        #expect(state.growth.stage == .seed)

        // I read 10 of my 20; my friend reads 200 of 200. Different amounts, each measured against their own target.
        try await w.goals.record(ProgressEntry(goalID: reading.id, value: 10, recordedAt: w.now.addingTimeInterval(-60)))
        try await w.goals.record(ProgressEntry(goalID: theirs.id, value: 200, recordedAt: w.now.addingTimeInterval(-60)))
        let today = TodayViewModel(dependencies: w.dependencies)
        await today.load()
        let personal = try #require(today.items.first { $0.goal.id == reading.id })
        #expect(personal.snapshot.completionFraction == 0.5)

        state = try #require(await mine.state(for: w.circle))
        let progress = try #require(state.sharedGoals.first?.progress)
        #expect(progress.contribution(of: w.me)?.fraction == personal.snapshot.completionFraction, "the same number, from the same entry")
        #expect(progress.contribution(of: w.friend)?.fraction == 1)
        #expect(state.weekFraction == 0.75)
        #expect(state.fraction(of: w.me) == 0.5)
        #expect(state.growth.count == 1, "my friend finishing their week grew the garden")
        #expect(state.growth.stage == .sprout)
        #expect(state.newMilestones.map(\.kind) == [.stage])
        #expect(await mine.state(for: w.circle)?.newMilestones.isEmpty == true, "a milestone is announced once")

        let cards = await mine.contributions()
        #expect(cards.count == 1)
        #expect(cards.first?.circle.id == w.circle.id)
        #expect(cards.first?.mine == 0.5)
        #expect(cards.first?.circleFraction == 0.75)
        #expect(cards.first?.commitments.map(\.id) == [reading.id])
        #expect(today.contributions == cards, "Today shows exactly what the circle page computes")

        // A Health entry on my manual goal is mine alone: it counts for me and not for the circle.
        try await w.goals.record(ProgressEntry(
            goalID: reading.id,
            value: 10,
            recordedAt: w.now.addingTimeInterval(-30),
            source: .healthKit
        ))
        await today.load()
        #expect(today.items.first { $0.goal.id == reading.id }?.snapshot.isComplete == true)
        #expect(await mine.state(for: w.circle)?.fraction(of: w.me) == 0.5)

        // Unlinking, or leaving, takes my part out of both sides; the garden keeps what it grew.
        await mine.unlink(reading, from: shared)
        state = try #require(await mine.state(for: w.circle))
        #expect(state.participantCount == 1)
        #expect(state.weekFraction == 1)
        #expect(state.growth.count == 1)
        #expect(await mine.contributions().isEmpty)
        try await mine.link(reading, to: shared)
        await mine.leftCircle(w.circle.id)
        #expect(await w.dependencies.collective.shares(ownedBy: w.me).allSatisfy { !$0.isActive })

        // A blocked member still counts in the total every member sees, but is not listed to me.
        await w.dependencies.blocks.setBlocked(true, user: w.friend, by: w.me)
        let blocked = try #require(await mine.state(for: w.circle))
        #expect(blocked.hidden.contains(w.friend))
        #expect(blocked.weekFraction == 1)
    }

    @Test("The dashboard follows the person's goals, keeps their own arrangement per account, and never shows a zero for a missing reading")
    func dashboard() async throws {
        let health = ScriptedAppleHealthProvider()
        let w = try await world(health: health)
        let service = DashboardService(dependencies: w.dependencies)
        let reading = goal(w.me, "Read 20 pages", 20, .daily, now: w.now)
        try await w.goals.save(reading)
        try await w.goals.record(ProgressEntry(goalID: reading.id, value: 12, recordedAt: w.now.addingTimeInterval(-60)))
        let today = TodayViewModel(dependencies: w.dependencies)
        await today.load()
        #expect(today.modules.map(\.module.kind) == [.reading], "interests in fitness alone add no health tiles")
        #expect(today.modules.first?.headline == "12 / 20 pages")
        #expect(today.modules.first?.status == .value)
        #expect(today.modules.first?.destination == .goal(reading.id))

        // Arranged by hand: saved for this account only.
        let chosen = [
            DashboardModule(.steps),
            DashboardModule(.caloriesRemaining),
            DashboardModule(.focusTime),
            DashboardModule(.reading),
            DashboardModule(.steps)
        ]
        await service.save(chosen)
        #expect(
            await service.modules(goals: [reading]).map(\.kind) == [.steps, .caloriesRemaining, .focusTime, .reading],
            "a repeated module is kept once"
        )
        #expect(await DashboardService(dependencies: w.as(w.friend)).modules(goals: []).isEmpty)

        await today.load()
        let states = Dictionary(today.modules.map { ($0.module.kind, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(states[.steps]?.status == .needsConnection)
        #expect(states[.steps]?.headline == "Not connected")
        #expect(states[.caloriesRemaining]?.status == .needsSetup)
        #expect(states[.focusTime]?.status == .noData)

        // Connected, but Health has nothing for today: that is "no reading yet", never 0 steps.
        _ = await TrackingCoordinator(dependencies: w.dependencies).connectAppleHealth()
        await today.load()
        let waiting = try #require(today.modules.first { $0.module.kind == .steps })
        #expect(waiting.status == .noData)
        #expect(waiting.headline == "No reading yet")
        #expect(!waiting.headline.contains("0"))

        // A calorie target with nothing logged is not "2,000 left".
        await w.dependencies.nutrition.setTarget(NutritionTarget(energyKilocalories: 2000), for: w.me)
        await today.load()
        var calories = try #require(today.modules.first { $0.module.kind == .caloriesRemaining })
        #expect(calories.status == .noData)
        #expect(calories.headline == "Nothing logged")
        try await w.dependencies.nutrition.save(NutritionEntry(
            ownerID: w.me, name: "Lunch", meal: .lunch, energyKilocalories: 650, consumedAt: w.now.addingTimeInterval(-600),
            createdAt: w.now
        ))
        await today.load()
        calories = try #require(today.modules.first { $0.module.kind == .caloriesRemaining })
        #expect(calories.headline == "1,350")
        #expect(calories.unit == "kcal left")
        #expect(calories.progress == 0.325)

        // Labelled sample readings (development only) show a value, and say what they are.
        await w.dependencies.tracking.store.setUsesSampleData(true)
        await today.load()
        let sample = try #require(today.modules.first { $0.module.kind == .steps })
        #expect(sample.status == .value)
        #expect(sample.isSample)
        #expect(sample.detail == "Sample data (development)")
        #expect(sample.unit == "steps")
        #expect(try await w.goals.entries(for: reading.id).count == 1, "reading a source for a module never writes progress to a goal")

        await service.resetToSuggested()
        await today.load()
        #expect(today.modules.map(\.module.kind).contains(.reading))
        #expect(!today.modules.map(\.module.kind).contains(.steps))
    }

    @Test("Today's summary, week and streak come from the same snapshots the goals show")
    func todaySummary() async throws {
        let w = try await world()
        let daily = goal(w.me, "Read 10 pages", 10, .daily, now: w.now)
        let weekly = goal(w.me, "Three chapters", 3, .weekly, now: w.now, unit: "chapters")
        try await w.goals.save(daily)
        try await w.goals.save(weekly)
        for day in 0 ..< 3 {
            try await w.goals.record(ProgressEntry(
                goalID: daily.id,
                value: 10,
                recordedAt: w.now.addingTimeInterval(-Double(day) * 86_400 - 60)
            ))
        }
        try await w.goals.record(ProgressEntry(goalID: weekly.id, value: 1, recordedAt: w.now.addingTimeInterval(-120)))
        let today = TodayViewModel(dependencies: w.dependencies)
        await today.load()
        #expect(today.summary.total == 2)
        #expect(today.summary.done == 1)
        #expect(today.summary.streak == 3)
        #expect(
            abs(today.summary.progress - (1.0 + 1.0 / 3.0) / 2.0) < 1e-9,
            "the average of how far each commitment is through its own period"
        )
        #expect(today.summary.streakTitle == "Read 10 pages")
        #expect(today.summary.weeklyTotal == 1 && today.summary.weeklyDone == 0)
        #expect(today.summary.activeDays >= 1)
        #expect(today.recentLog.first { $0.kind == .manualCheckIn }?.title == "Read 10 pages")
        #expect(today.recentLog.map(\.timestamp) == today.recentLog.map(\.timestamp).sorted(by: >))
        #expect(today.recentLog.count <= 5)
        let whole = await ActivityLogService(dependencies: w.dependencies).load()
        let logged = Set(whole.map(\.kind))
        #expect(logged.isSuperset(of: [.goalCompletion, .manualCheckIn, .milestone]))
        #expect(whole.filter { $0.kind == .manualCheckIn }.count == 4, "one line per check-in, none invented")
    }
}

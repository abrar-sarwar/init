import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("The circle's home: shared goals, activity and the garden")
@MainActor
struct CircleOverviewTests {
    /// Counts every call to the collective store, so a test can show that nothing was read.
    private actor CollectiveSpy: CollectiveRepository {
        private(set) var calls = 0
        private let store = InMemoryCollectiveRepository()

        func circleGoals(in circle: CircleID) async -> [CircleGoal] {
            calls += 1
            return await store.circleGoals(in: circle)
        }

        func save(_ goal: CircleGoal) async {
            calls += 1
            await store.save(goal)
        }

        func shares(in circle: CircleID) async -> [CommitmentShare] {
            calls += 1
            return await store.shares(in: circle)
        }

        func shares(ownedBy user: UserID) async -> [CommitmentShare] {
            calls += 1
            return await store.shares(ownedBy: user)
        }

        func add(_ share: CommitmentShare) async {
            calls += 1
            await store.add(share)
        }

        func endShare(goalID: GoalID, circleGoalID: CircleGoalID, at date: Date) async {
            calls += 1
            await store.endShare(goalID: goalID, circleGoalID: circleGoalID, at: date)
        }

        func endShares(ownedBy user: UserID, in circle: CircleID, at date: Date) async {
            calls += 1
            await store.endShares(ownedBy: user, in: circle, at: date)
        }

        func growth(for circle: CircleID) async -> CircleGrowth {
            calls += 1
            return await store.growth(for: circle)
        }

        func saveGrowth(_ growth: CircleGrowth, for circle: CircleID) async {
            calls += 1
            await store.saveGrowth(growth, for: circle)
        }

        func seenMilestones(in circle: CircleID, by user: UserID) async -> Int? {
            calls += 1
            return await store.seenMilestones(in: circle, by: user)
        }

        func setSeenMilestones(_ count: Int, in circle: CircleID, by user: UserID) async {
            calls += 1
            await store.setSeenMilestones(count, in: circle, by: user)
        }
    }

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

        @MainActor
        func screen(_ user: UserID? = nil) -> CircleDetailViewModel {
            CircleDetailViewModel(circle: circle, dependencies: self.as(user ?? me))
        }
    }

    /// A circle owned by someone else that `me` and `friend` have joined. Real circle store on
    /// disk, fresh everything else. The ids are fixed so the order contributions come back in
    /// (by id) is known: me, owner, friend.
    private func world(collective: (any CollectiveRepository)? = nil) async throws -> World {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("overview-\(UUID().uuidString)"))
        let circles = LocalCircleRepository(store: store, seed: nil)
        let me = try UserID(#require(UUID(uuidString: "10000000-0000-4000-8000-000000000001")))
        let owner = try UserID(#require(UUID(uuidString: "10000000-0000-4000-8000-000000000002")))
        let friend = try UserID(#require(UUID(uuidString: "10000000-0000-4000-8000-000000000003")))
        let goals = InMemoryGoalRepository()
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.circles = circles
        deps.circleManager = circles
        deps.goals = goals
        deps.goalMaintenance = nil
        // The owner has no profile on this device, which is how a member with none is listed.
        deps.profiles = InMemoryProfileRepository(profiles: [
            UserProfile(id: me, handle: "me", displayName: "Alex Rivera", onboardingCompletedAt: Date()),
            UserProfile(id: friend, handle: "taylor", displayName: "Taylor Kim", onboardingCompletedAt: Date()),
        ])
        deps.blocks = InMemoryBlockRepository()
        deps.collective = collective ?? InMemoryCollectiveRepository()
        deps.messages = nil
        let circle = InItCore.Circle(name: "Page Turners", visibility: .public, ownerID: owner, focusCategories: [.reading])
        try await circles.create(circle, ownerID: owner)
        try await circles.join(circleID: circle.id, userID: me)
        try await circles.join(circleID: circle.id, userID: friend)
        return World(dependencies: deps, circles: circles, goals: goals, me: me, owner: owner, friend: friend, circle: circle)
    }

    private func weekly(_ owner: UserID, _ title: String, _ pages: Double, now: Date, sharedWith circle: CircleID? = nil) -> Goal {
        Goal(
            ownerID: owner, title: title, category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: pages, cadence: .weekly),
            visibility: circle == nil ? .private : .circles,
            createdAt: now.addingTimeInterval(-20 * 86_400),
            sharedWith: circle.map { [$0] } ?? []
        )
    }

    /// The owner sets one shared goal, through the owner's own screen.
    private func sharedGoal(_ w: World, title: String = "Read more") async throws -> CircleGoal {
        let owners = w.screen(w.owner)
        await owners.load()
        #expect(await owners.createSharedGoal(title: title, category: .reading))
        return try #require(owners.collectiveState?.sharedGoals.first { $0.goal.title == title }?.goal)
    }

    @Test("Someone outside the circle loads nothing from inside it; joining opens it without replaying its history")
    func nonMember() async throws {
        let spy = CollectiveSpy()
        let w = try await world(collective: spy)
        _ = try await sharedGoal(w)
        let before = await spy.calls

        let stranger = UserID()
        let outside = w.screen(stranger)
        #expect(!outside.hasLoaded)
        await outside.load()
        #expect(outside.hasLoaded)
        #expect(!outside.canSeeInside)
        #expect(outside.collectiveState == nil)
        #expect(outside.activity.isEmpty)
        #expect(outside.myWeekFraction == nil)
        #expect(outside.freshMilestones.isEmpty)
        #expect(await outside.candidates(for: CircleGoal(circleID: w.circle.id, title: "Read more", createdBy: w.owner, createdAt: w.now))
            .isEmpty)
        #expect(await !outside.createSharedGoal(title: "Mine"))
        #expect(outside.sharedGoalError == CollectiveService.Failure.notAMember.errorDescription)
        #expect(await spy.calls == before, "the shared goals, links and garden are never read for a non-member")

        await outside.primaryAction()
        #expect(outside.canSeeInside)
        #expect(outside.collectiveState?.sharedGoals.map(\.goal.title) == ["Read more"])
        #expect(outside.sharedGoalError == nil, "an outsider's error does not follow them in")
        #expect(outside.freshMilestones.isEmpty)
        #expect(outside.podMood == .welcoming(memberID: stranger.description))
    }

    @Test("A member sees the shared goals; the week has no figure until someone links, then follows their check-ins")
    func linking() async throws {
        let w = try await world()
        let shared = try await sharedGoal(w)
        let reading = weekly(w.me, "Read 20 pages", 20, now: w.now)
        var steps = Goal(
            ownerID: w.me, title: "8,000 steps", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 8000, cadence: .daily),
            createdAt: w.now.addingTimeInterval(-20 * 86_400)
        )
        steps.tracking = .automaticWhenAuthorized
        steps.trackingSource = .healthSteps
        try await w.goals.save(reading)
        try await w.goals.save(steps)

        let screen = w.screen()
        await screen.load()
        var state = try #require(screen.collectiveState)
        #expect(state.sharedGoals.map(\.goal.title) == ["Read more"])
        #expect(state.weekFraction == nil, "nobody taking part is no figure, not zero")
        #expect(!state.canManage)
        #expect(state.growth.stage == .seed)
        #expect(screen.myWeekFraction == nil)
        #expect(screen.myLinkedCommitments.isEmpty)
        #expect(screen.activity.map(\.rows.count) == [0])

        // The sheet's list: what can be linked first, what can't with its reason.
        var candidates = await screen.candidates(for: shared)
        #expect(candidates.map(\.goal.title) == ["Read 20 pages", "8,000 steps"])
        #expect(candidates.map(\.isLinked) == [false, false])
        #expect(candidates.map(\.ineligibility) == [nil, .appleHealth])

        // A commitment filled in from Apple Health is refused, in words.
        #expect(await !screen.link(steps, to: shared))
        #expect(screen.sharedGoalError == CollectivePolicy.Ineligibility.appleHealth.explanation)
        #expect(screen.collectiveState?.weekFraction == nil)

        #expect(await screen.link(reading, to: shared))
        #expect(screen.sharedGoalError == nil, "a later success clears the earlier message")
        state = try #require(screen.collectiveState)
        #expect(state.weekFraction == 0)
        #expect(state.participantCount == 1)
        #expect(screen.myWeekFraction == 0)
        #expect(screen.myLinkedCommitments.map(\.id) == [reading.id])
        candidates = await screen.candidates(for: shared)
        #expect(candidates.first?.isLinked == true)
        let waiting = try #require(screen.activity.first?.rows.first)
        #expect(waiting.isViewer)
        #expect(!waiting.hasData, "linked but not checked in yet: said as that, not as a miss")
        #expect(!waiting.isComplete)

        try await w.goals.record(ProgressEntry(goalID: reading.id, value: 10, recordedAt: w.now.addingTimeInterval(-60)))
        await screen.load()
        #expect(screen.collectiveState?.weekFraction == 0.5)
        #expect(screen.myWeekFraction == 0.5)
        let underway = try #require(screen.activity.first?.rows.first)
        #expect(underway.fraction == 0.5)
        #expect(underway.hasData)
        #expect(underway.visibleTitles.isEmpty, "a private commitment is counted without being named")

        #expect(await screen.unlink(reading, from: shared))
        #expect(screen.collectiveState?.weekFraction == nil)
        #expect(screen.myWeekFraction == nil)
        #expect(screen.myLinkedCommitments.isEmpty)
        #expect(await screen.candidates(for: shared).first?.isLinked == false)
        #expect(try await w.goals.entries(for: reading.id).count == 1, "unlinking leaves the commitment and its check-ins alone")
    }

    @Test("Only the owner and admins create or archive shared goals; anyone else is told why")
    func managing() async throws {
        let w = try await world()
        let member = w.screen()
        await member.load()
        #expect(await !member.createSharedGoal(title: "Read more"))
        #expect(member.sharedGoalError == "Only the circle's owner and admins can change its shared goals.")
        #expect(member.collectiveState?.sharedGoals.isEmpty == true)
        member.clearSharedGoalError()
        #expect(member.sharedGoalError == nil)

        let owners = w.screen(w.owner)
        await owners.load()
        #expect(owners.collectiveState?.canManage == true)
        #expect(await !owners.createSharedGoal(title: "   "))
        #expect(owners.sharedGoalError == "Give the shared goal a name.")
        #expect(await owners.createSharedGoal(title: "  Read more ", detail: " A chapter counts ", category: .reading))
        #expect(owners.sharedGoalError == nil)
        let created = try #require(owners.collectiveState?.sharedGoals.first?.goal)
        #expect(created.title == "Read more")
        #expect(created.detail == "A chapter counts")
        #expect(created.category == .reading)

        await member.load()
        #expect(member.collectiveState?.sharedGoals.map(\.goal.id) == [created.id])
        #expect(await !member.archive(created))
        #expect(member.sharedGoalError == CollectiveService.Failure.notAllowed.errorDescription)
        #expect(member.collectiveState?.sharedGoals.count == 1, "a refused archive changes nothing")

        #expect(await owners.archive(created))
        #expect(owners.collectiveState?.sharedGoals.isEmpty == true)
        await member.load()
        #expect(member.collectiveState?.sharedGoals.isEmpty == true)
    }

    @Test("A new milestone is marked once: the pod celebrates, the banner names it, and the next visit is quiet")
    func milestoneOnce() async throws {
        let w = try await world()
        let shared = try await sharedGoal(w)
        let theirs = weekly(w.friend, "Read 200 pages", 200, now: w.now)
        try await w.goals.save(theirs)
        try await CollectiveService(dependencies: w.as(w.friend)).link(theirs, to: shared)

        let screen = w.screen()
        await screen.load()
        #expect(screen.freshMilestones.isEmpty)
        #expect(screen.milestoneMoment == nil)
        #expect(screen.podMood == .calm)
        #expect(screen.collectiveState?.growth.stage == .seed)

        // My friend finishes their week: the garden grows while I have the circle open.
        try await w.goals.record(ProgressEntry(goalID: theirs.id, value: 200, recordedAt: w.now.addingTimeInterval(-60)))
        await screen.load()
        #expect(screen.collectiveState?.growth.stage == .sprout)
        #expect(screen.freshMilestones.map(\.kind) == [.stage])
        #expect(screen.milestoneMoment?.title == "The garden reached sprout")
        #expect(screen.podMood == .celebrating)

        // The cheer settles and is not started again by a reload; the banner stays for the visit.
        screen.settleMood()
        await screen.load()
        #expect(screen.collectiveState?.newMilestones.isEmpty == true)
        #expect(screen.freshMilestones.count == 1, "kept for the visit, not lost to the next reload")
        #expect(screen.podMood == .calm)
        screen.dismissMilestones()
        #expect(screen.milestoneMoment == nil)
        await screen.load()
        #expect(screen.freshMilestones.isEmpty)

        // Coming back later: already seen, so nothing is announced again. The history keeps it.
        let later = w.screen()
        await later.load()
        #expect(later.freshMilestones.isEmpty)
        #expect(later.podMood == .calm)
        #expect(later.collectiveState?.growth.milestones.count == 1)

        // My friend has never opened the circle, and a first visit starts from now.
        let friends = w.screen(w.friend)
        await friends.load()
        #expect(friends.freshMilestones.isEmpty, "a first visit is not walked through the circle's history")
    }

    @Test("Leaving from the circle's screen ends what the viewer linked there, and nothing else")
    func leaving() async throws {
        let w = try await world()
        let shared = try await sharedGoal(w)
        let reading = weekly(w.me, "Read 20 pages", 20, now: w.now)
        let theirs = weekly(w.friend, "Read 200 pages", 200, now: w.now)
        try await w.goals.save(reading)
        try await w.goals.save(theirs)
        try await CollectiveService(dependencies: w.as(w.friend)).link(theirs, to: shared)

        let screen = w.screen()
        await screen.load()
        #expect(await screen.link(reading, to: shared))
        #expect(screen.collectiveState?.participantCount == 2)

        await screen.primaryAction()
        #expect(!screen.membership.isMember)
        #expect(screen.collectiveState == nil, "nothing from inside stays on screen after leaving")
        #expect(screen.activity.isEmpty)
        let mine = await w.dependencies.collective.shares(ownedBy: w.me)
        #expect(mine.count == 1)
        #expect(mine.allSatisfy { !$0.isActive })
        #expect(await w.dependencies.collective.shares(ownedBy: w.friend).allSatisfy(\.isActive), "other members' links are untouched")
        #expect(try await w.goals.goals(ownedBy: w.me).map(\.id) == [reading.id], "the commitment itself is still mine")

        let friends = w.screen(w.friend)
        await friends.load()
        #expect(friends.collectiveState?.participantCount == 1)
        #expect(friends.activity.first?.rows.map(\.id) == [w.friend])

        // Coming back does not quietly link it again.
        await screen.primaryAction()
        #expect(screen.membership.isMember)
        #expect(screen.myLinkedCommitments.isEmpty)
        #expect(screen.collectiveState?.participantCount == 1)
    }

    @Test("Activity lists members in the service's order with fractions only; a blocked member is counted but never listed")
    func activity() async throws {
        let w = try await world()
        let shared = try await sharedGoal(w)
        let mine = weekly(w.me, "Read 20 pages", 20, now: w.now)
        let owners = weekly(w.owner, "Read 50 pages", 50, now: w.now)
        let theirs = weekly(w.friend, "Read 200 pages", 200, now: w.now, sharedWith: w.circle.id)
        for goal in [mine, owners, theirs] {
            try await w.goals.save(goal)
            try await CollectiveService(dependencies: w.as(goal.ownerID)).link(goal, to: shared)
        }
        // Half, all and a quarter of each person's own week: by id the order is me, owner, friend,
        // which is neither best-first nor worst-first.
        try await w.goals.record(ProgressEntry(goalID: mine.id, value: 10, recordedAt: w.now.addingTimeInterval(-60)))
        try await w.goals.record(ProgressEntry(goalID: owners.id, value: 50, recordedAt: w.now.addingTimeInterval(-60)))
        try await w.goals.record(ProgressEntry(goalID: theirs.id, value: 50, recordedAt: w.now.addingTimeInterval(-60)))

        let screen = w.screen()
        await screen.load()
        let state = try #require(screen.collectiveState)
        let group = try #require(screen.activity.first)
        #expect(screen.activity.count == 1)
        #expect(group.sharedGoal.goal.id == shared.id)
        #expect(group.rows.map(\.id) == [w.me, w.owner, w.friend])
        #expect(group.rows.map(\.id) == state.sharedGoals[0].progress.contributions.map(\.ownerID), "the service's order, untouched")
        #expect(group.rows.map(\.fraction) == [0.5, 1, 0.25])
        #expect(group.rows.map(\.isComplete) == [false, true, false])
        #expect(group.rows.map(\.isViewer) == [true, false, false])
        #expect(group.unlistedCount == 0)
        #expect(group.rows[1].profile == nil, "a member whose profile isn't available is listed without a name")
        #expect(group.rows[2].profile?.displayName == "Taylor Kim")
        #expect(group.rows[2].visibleTitles == ["Read 200 pages"], "named, because they already show this goal to the circle")
        #expect(group.rows[0].visibleTitles.isEmpty)
        let week = try #require(state.weekFraction)
        #expect(abs(week - (0.5 + 1 + 0.25) / 3) < 1e-9)

        // Blocking takes the friend out of the rows. The circle's figure is the same for everyone.
        await screen.setBlocked(true, user: w.friend)
        let blocked = try #require(screen.collectiveState)
        #expect(blocked.hidden.contains(w.friend))
        #expect(blocked.weekFraction == week)
        #expect(blocked.participantCount == 3)
        let after = try #require(screen.activity.first)
        #expect(after.rows.map(\.id) == [w.me, w.owner])
        #expect(after.unlistedCount == 1)
        #expect(after.sharedGoal.progress.participantCount == 3)
        #expect(!screen.members.contains { $0.id == w.friend })

        // The same from the other side: whoever was blocked doesn't see the blocker listed either.
        let friends = w.screen(w.friend)
        await friends.load()
        #expect(friends.activity.first?.rows.map(\.id) == [w.owner, w.friend])
        #expect(friends.activity.first?.unlistedCount == 1)
        #expect(friends.collectiveState?.weekFraction == week)

        await screen.setBlocked(false, user: w.friend)
        #expect(screen.activity.first?.rows.count == 3)
        #expect(screen.activity.first?.unlistedCount == 0)
    }

    @Test("The garden drawing's stages line up with the circle's growth stages")
    func gardenStages() {
        for stage in CircleGrowthStage.allCases {
            #expect(CircleGardenView.stageName(stage.rawValue) == stage.title.lowercased())
        }
        #expect(CircleGardenView.stageName(-3) == "seed")
        #expect(CircleGardenView.stageName(99) == "flowering garden")
    }
}

import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Circle pods from real membership")
@MainActor
struct PodFeatureTests {
    private struct World {
        var dependencies: AppDependencies
        let circles: LocalCircleRepository
        let profiles: InMemoryProfileRepository
        let goals: InMemoryGoalRepository
        let me: UserID
        let owner: UserID
        let friend: UserID
        let circle: InItCore.Circle

        /// A minute before the world's (frozen) clock. Goals made with the default `createdAt: Date()`
        /// start at the wall clock, which is after the frozen fixture date, so their entries were ignored.
        var started: Date {
            dependencies.dateProvider.now().addingTimeInterval(-60)
        }

        func `as`(_ user: UserID) -> AppDependencies {
            var copy = dependencies
            copy.currentUserID = user
            return copy
        }
    }

    private actor ProfileReadSpy: ProfileRepository {
        private(set) var readCount = 0
        let repository: InMemoryProfileRepository

        init(_ repository: InMemoryProfileRepository) {
            self.repository = repository
        }

        func profile(for userID: UserID) async throws -> UserProfile {
            readCount += 1
            return try await repository.profile(for: userID)
        }

        func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
            readCount += 1
            return try await repository.profiles(for: userIDs)
        }

        func update(_ profile: UserProfile) async throws {
            try await repository.update(profile)
        }

        func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
            try await repository.isHandleAvailable(handle, excluding: userID)
        }
    }

    /// An open circle owned by someone else, with a third person who can join. Real stores throughout.
    private func world(visibility: CircleVisibility = .public) async throws -> World {
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("pod-\(UUID().uuidString)"))
        let circles = LocalCircleRepository(store: store, seed: nil)
        let me = UserID(), owner = UserID(), friend = UserID()
        var mine = UserProfile(id: me, handle: "me", displayName: "Alex Rivera", onboardingCompletedAt: Date())
        mine.miloAppearance = MiloAppearance(colorID: "peach", accessoryID: "headphones", headLeafID: "firstLeaf")
        var theirs = UserProfile(id: owner, handle: "jordan", displayName: "Jordan Lee", onboardingCompletedAt: Date())
        theirs.miloAppearance = MiloAppearance(colorID: "sky", accessoryID: "glasses", headLeafID: "firstLeaf")
        var third = UserProfile(id: friend, handle: "taylor", displayName: "Taylor Kim", onboardingCompletedAt: Date())
        third.miloAppearance = MiloAppearance(colorID: "lilac", hatID: "beanie", headLeafID: "firstLeaf")
        let profiles = InMemoryProfileRepository(profiles: [mine, theirs, third])
        let goals = InMemoryGoalRepository()
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.circles = circles
        deps.circleManager = circles
        deps.profiles = profiles
        deps.goals = goals
        deps.blocks = InMemoryBlockRepository()
        deps.messages = nil
        let circle = InItCore.Circle(name: "The Lock-In", visibility: visibility, ownerID: owner, focusCategories: [.education])
        try await circles.create(circle, ownerID: owner)
        return World(
            dependencies: deps,
            circles: circles,
            profiles: profiles,
            goals: goals,
            me: me,
            owner: owner,
            friend: friend,
            circle: circle
        )
    }

    private func pod(_ w: World, viewer: UserID? = nil, limit: Int = 8) async throws -> PodAssembler.Pod {
        let fresh = try await w.circles.circle(id: w.circle.id)
        return await PodAssembler(dependencies: w.as(viewer ?? w.me)).pod(for: fresh, limit: limit)
    }

    @Test("Someone outside the circle sees a closed pod and receives no member data")
    func closedToNonMembers() async throws {
        for visibility in [CircleVisibility.public, .requestOnly, .inviteOnly, .private] {
            let world = try await world(visibility: visibility)
            let profiles = ProfileReadSpy(world.profiles)
            var dependencies = world.dependencies
            dependencies.profiles = profiles
            let circle = try await world.circles.circle(id: world.circle.id)
            let outside = await PodAssembler(dependencies: dependencies).pod(for: circle, limit: 8)

            #expect(outside.isClosed, "\(visibility)")
            #expect(outside.roster.seats.isEmpty)
            #expect(outside.members().isEmpty)
            #expect(outside.roster.memberCount == 1, "the circle's size is still shown")
            #expect(await profiles.readCount == 0, "an outsider should never fetch member profiles")
        }
    }

    @Test("Joining opens the pod: your Milo is in it, beside the members' own Milos")
    func joiningOpensThePod() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        let inside = try await pod(w)
        #expect(!inside.isClosed)
        #expect(Set(inside.roster.seats.map(\.userID)) == [w.me, w.owner])
        let members = inside.members()
        let mine = try #require(members.first { $0.isViewer })
        #expect(mine.style == MiloStyle(colorID: "peach", accessoryID: "headphones"), "your own look")
        let jordan = try #require(members.first { $0.name == "Jordan Lee" })
        #expect(jordan.style == MiloStyle(colorID: "sky", accessoryID: "glasses"), "their own look, not a copy of yours")
        #expect(PodView.summary(names: members.map(\.name), overflow: inside.roster.overflow).contains("Jordan Lee"))
    }

    @Test("The pod follows membership: a new member appears and one who leaves is gone")
    func membershipChanges() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        #expect(try await pod(w).roster.seats.count == 2)
        try await w.circles.join(circleID: w.circle.id, userID: w.friend)
        let three = try await pod(w)
        #expect(three.roster.seats.count == 3)
        #expect(three.members().contains { $0.style == MiloStyle(colorID: "lilac", hatID: "beanie") })
        #expect(three.roster.seats[1].isViewer, "the viewer stays in the middle")
        try await w.circles.leave(circleID: w.circle.id, userID: w.friend)
        let two = try await pod(w)
        #expect(two.roster.seats.count == 2)
        #expect(!two.roster.seats.contains { $0.userID == w.friend })
    }

    @Test("When a member changes their Milo, the pod shows the new look next time it is drawn")
    func appearanceSync() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        var jordan = try await w.profiles.profile(for: w.owner)
        jordan.miloAppearance = MiloAppearance(colorID: "butter", hatID: "cap", headLeafID: "firstLeaf")
        try await w.profiles.update(jordan)
        let updated = try await pod(w)
        #expect(updated.members().first { !$0.isViewer }?.style == MiloStyle(colorID: "butter", hatID: "cap"))
        // Each person keeps control of their own character: the viewer's is untouched.
        #expect(updated.members().first(where: \.isViewer)?.style == MiloStyle(colorID: "peach", accessoryID: "headphones"))
    }

    @Test("A look this build can't draw falls back per slot instead of breaking the pod")
    func missingCosmetics() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        var jordan = try await w.profiles.profile(for: w.owner)
        jordan.miloAppearance = MiloAppearance(
            colorID: "sky",
            outfitID: "from-a-newer-build",
            hatID: "deleted-hat",
            headLeafID: "firstLeaf"
        )
        try await w.profiles.update(jordan)
        let safe = try await pod(w)
        #expect(safe.members().first { !$0.isViewer }?.style == MiloStyle(colorID: "sky"))
        jordan.miloAppearance = nil
        try await w.profiles.update(jordan)
        #expect(try await pod(w).members().first { !$0.isViewer }?.style == .classic, "no look saved: the default Milo")
    }

    @Test("Blocking removes someone from the pod, and you from theirs")
    func blocking() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        try await w.circles.join(circleID: w.circle.id, userID: w.friend)
        await w.dependencies.blocks.setBlocked(true, user: w.friend, by: w.me)
        let mine = try await pod(w)
        #expect(!mine.roster.seats.contains { $0.userID == w.friend })
        #expect(mine.roster.overflow == 0, "no '+1 more' standing in for a blocked person")
        let theirs = try await pod(w, viewer: w.friend)
        #expect(!theirs.roster.seats.contains { $0.userID == w.me }, "blocking works both ways")
        #expect(theirs.roster.seats.contains { $0.userID == w.owner })
        await w.dependencies.blocks.setBlocked(false, user: w.friend, by: w.me)
        #expect(try await pod(w).roster.seats.count == 3)
    }

    @Test("A member can keep their Milo out of the pod and still be counted")
    func hiddenMilo() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        var jordan = try await w.profiles.profile(for: w.owner)
        jordan.showsMiloToOthers = false
        try await w.profiles.update(jordan)
        let result = try await pod(w)
        #expect(result.roster.seats.map(\.userID) == [w.me])
        #expect(result.roster.overflow == 1)
        #expect(result.roster.memberCount == 2)
        #expect(try await pod(w, viewer: w.owner).roster.seats.contains { $0.userID == w.owner }, "you always see your own")
    }

    @Test("A big community draws a handful and counts the rest from its real size")
    func largeCircle() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        var big = try await w.circles.circle(id: w.circle.id)
        big.memberCount = 1204
        let result = await PodAssembler(dependencies: w.dependencies).pod(for: big, limit: 5)
        #expect(result.roster.seats.count == 2, "only people who are really there are drawn")
        #expect(result.roster.memberCount == 1204)
        #expect(result.roster.overflow == 1202)
    }

    @Test("A circle's pod colour is its own choice and never restyles its members")
    func podStyle() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        var purple = try await w.circles.circle(id: w.circle.id)
        purple.podStyleID = "plum"
        purple.podDecorationID = "snow"
        let result = await PodAssembler(dependencies: w.dependencies).pod(for: purple, limit: 8)
        #expect(result.style == .plum)
        #expect(result.decorationID == "snow")
        #expect(result.members().first(where: \.isViewer)?.style == MiloStyle(colorID: "peach", accessoryID: "headphones"))
        var themed = purple
        themed.podStyleID = nil
        themed.themeID = "ocean"
        #expect(await PodAssembler(dependencies: w.dependencies).pod(for: themed, limit: 8).style == .sky)
    }

    // MARK: Circle detail

    @Test("Joining from the circle's screen welcomes you into the pod, then everyone settles")
    func joinWelcome() async throws {
        let w = try await world()
        let viewModel = CircleDetailViewModel(circle: w.circle, dependencies: w.dependencies)
        await viewModel.load()
        #expect(viewModel.pod?.isClosed == true)
        #expect(viewModel.members.isEmpty, "no roster for a non-member")
        await viewModel.primaryAction()
        #expect(viewModel.membership.isMember)
        #expect(viewModel.pod?.isClosed == false)
        #expect(viewModel.podMood == .welcoming(memberID: w.me.description))
        #expect(viewModel.podMembers().contains { $0.isViewer })
        viewModel.settleMood()
        #expect(viewModel.podMood == .calm)
    }

    @Test("Members who finished what they share look proud; nobody is ever shown as having missed")
    func memberStates() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        let shared = Goal(
            ownerID: w.owner,
            title: "Two focus blocks",
            category: .education,
            target: .completion(),
            visibility: .circles,
            createdAt: w.started,
            sharedWith: [w.circle.id]
        )
        let unfinished = Goal(
            ownerID: w.me,
            title: "Read",
            category: .reading,
            target: .completion(),
            visibility: .circles,
            createdAt: w.started,
            sharedWith: [w.circle.id]
        )
        let secret = Goal(ownerID: w.owner, title: "Private thing", category: .finance, target: .completion(), createdAt: w.started)
        try await w.goals.save(shared)
        try await w.goals.save(unfinished)
        try await w.goals.save(secret)
        try await w.goals.record(ProgressEntry(goalID: shared.id, value: 1, recordedAt: w.dependencies.dateProvider.now()))
        let viewModel = CircleDetailViewModel(circle: w.circle, dependencies: w.dependencies)
        await viewModel.load()
        let states = Dictionary(uniqueKeysWithValues: viewModel.podMembers().map { ($0.name, $0.state) })
        #expect(states["Jordan Lee"] == .proud)
        #expect(states["Alex Rivera"] == .happy, "an unfinished goal changes nothing about how your Milo looks")
        let allowed: Set<MiloAnimationState> = [.happy, .proud]
        #expect(Set(states.values).isSubset(of: allowed))
        let jordan = try #require(viewModel.members.first { $0.id == w.owner })
        #expect(jordan.sharedGoals.map(\.goal.title) == ["Two focus blocks"], "private goals are never listed")
    }

    @Test("Blocking from the member sheet hides that member's row and Milo")
    func blockFromDetail() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        try await w.circles.join(circleID: w.circle.id, userID: w.friend)
        let viewModel = CircleDetailViewModel(circle: w.circle, dependencies: w.dependencies)
        await viewModel.load()
        #expect(viewModel.members.count == 3)
        await viewModel.setBlocked(true, user: w.friend)
        #expect(!viewModel.members.contains { $0.id == w.friend })
        #expect(!viewModel.podMembers().contains { $0.name == "Taylor Kim" })
        #expect(viewModel.blockedByMe == [w.friend], "still listed for unblocking, without their details")
        await viewModel.setBlocked(false, user: w.friend)
        #expect(viewModel.members.count == 3)
    }

    @Test("Circle moderators can decide a blocked applicant without loading their identity")
    func blockedJoinRequest() async throws {
        let w = try await world(visibility: .requestOnly)
        try await w.circles.requestToJoin(circleID: w.circle.id, userID: w.friend)
        var dependencies = w.dependencies
        dependencies.currentUserID = w.owner
        await dependencies.blocks.setBlocked(true, user: w.owner, by: w.friend)
        let viewModel = CircleDetailViewModel(circle: w.circle, dependencies: dependencies)
        await viewModel.load()
        let request = try #require(viewModel.pendingRequests.first)
        #expect(request.id == w.friend)
        #expect(request.displayName == nil)

        await viewModel.resolve(request, approve: false)
        #expect(viewModel.pendingRequests.isEmpty)
    }

    // MARK: Today

    @Test("Today's circle moment counts only what members chose to share with that circle")
    func todayCircleMoment() async throws {
        let w = try await world()
        try await w.circles.join(circleID: w.circle.id, userID: w.me)
        let now = w.dependencies.dateProvider.now()
        let shared = Goal(
            ownerID: w.owner,
            title: "Shared",
            category: .education,
            target: .completion(),
            visibility: .circles,
            createdAt: w.started,
            sharedWith: [w.circle.id]
        )
        let secret = Goal(ownerID: w.owner, title: "Secret", category: .education, target: .completion(), createdAt: w.started)
        try await w.goals.save(shared)
        try await w.goals.save(secret)
        try await w.goals.record(ProgressEntry(goalID: shared.id, value: 1, recordedAt: now))
        try await w.goals.record(ProgressEntry(goalID: secret.id, value: 1, recordedAt: now))
        let viewModel = TodayViewModel(dependencies: w.dependencies)
        await viewModel.load()
        let moment = try #require(viewModel.circleMoments.first)
        #expect(moment.completedToday == 1)
        #expect(moment.line == "The Lock-In completed 1 commitment today.")
        #expect(!moment.pod.isClosed)
        #expect(moment.pod.roster.seats.count == 2)
    }

    @Test("Today: the week strip, Milo's line, and his reaction to a first check-in")
    func todayMilo() async throws {
        let w = try await world()
        let goal = Goal(ownerID: w.me, title: "Read before bed", category: .reading, target: .completion(), createdAt: w.started)
        let other = Goal(
            ownerID: w.me,
            title: "Run",
            category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly),
            createdAt: w.started
        )
        try await w.goals.save(goal)
        try await w.goals.save(other)
        let viewModel = TodayViewModel(dependencies: w.dependencies)
        await viewModel.load()
        #expect(viewModel.week.count == 7)
        #expect(viewModel.week.filter(\.isToday).count == 1)
        #expect(viewModel.week.allSatisfy { !$0.hasProgress }, "no progress is shown where none was recorded")
        #expect(viewModel.personalGreeting.hasSuffix("Alex."))
        #expect([MiloMoments.morning, MiloMoments.notStarted].contains(viewModel.miloLine))

        #expect(await viewModel.quickCheckIn(goal))
        #expect(viewModel.reaction?.line == "Look at that. We started!")
        #expect(viewModel.miloLine == "Look at that. We started!")
        #expect(viewModel.week.first(where: \.isToday)?.hasProgress == true)
        viewModel.settleReaction()
        #expect(viewModel.miloLine == MiloMoments.underway, "one of two done")

        #expect(await viewModel.quickCheckIn(other))
        // One run of three crosses the 25 percent step: a small, encouraging reaction (a hop), not a celebration.
        #expect(viewModel.reaction?.line == MiloCelebrationCopy.progress[25])
        #expect(viewModel.reaction?.flourish == .hop)
    }
}

@Suite("Blocks reach every screen that draws another person")
@MainActor
struct BlockedPeopleTests {
    @Test("A block in either direction takes that person's clips out of the feed")
    func clipsFeed() async {
        let me = UserID(), friend = UserID(), other = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)"))
        let blocks = InMemoryBlockRepository()
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.blocks = blocks
        deps.videos = LocalVideoRepository(store: store, seed: [
            VideoPost(authorID: friend, caption: "Morning pages", isSample: true),
            VideoPost(authorID: other, caption: "Couch to 5k, week 2", isSample: true),
            VideoPost(authorID: me, caption: "My own clip", isSample: true)
        ])
        let feed = ClipsFeedViewModel(dependencies: deps)
        await feed.load()
        #expect(feed.posts.count == 3)

        await blocks.setBlocked(true, user: other, by: me)
        await feed.load()
        #expect(Set(feed.posts.map(\.authorID)) == [friend, me], "their clip is gone, mine and everyone else's stay")

        // The other way round: someone who blocked me doesn't appear in my feed either.
        await blocks.setBlocked(false, user: other, by: me)
        await blocks.setBlocked(true, user: me, by: friend)
        await feed.load()
        #expect(Set(feed.posts.map(\.authorID)) == [other, me])
    }
}

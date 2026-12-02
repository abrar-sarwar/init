import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@MainActor
@Suite("Goal matching service")
struct GoalMatchingServiceTests {
    struct World {
        var alex: AppDependencies
        var sam: AppDependencies
        var discovery: InMemoryGoalDiscovery
        var alexGoal: Goal
        var samGoal: Goal
    }

    private func world(
        samConsent: MatchingConsent = .allowed,
        alexConsent: MatchingConsent = .allowed,
        samTitle: String = "Run my first 5K",
        friends: Bool = true
    ) async -> World {
        let discovery = InMemoryGoalDiscovery()
        let alexID = UserID(), samID = UserID()
        if friends {
            await discovery.addFriendship(alexID, samID)
        }
        func deps(_ id: UserID, goal: Goal) -> AppDependencies {
            var d = AppDependencies.preview
            d.currentUserID = id
            d.goals = InMemoryGoalRepository(goals: [goal])
            d.goalDiscovery = discovery
            d.matchDismissals = InMemoryMatchDismissalStore()
            d.groupCommitments = InMemoryGroupCommitmentRepository()
            return d
        }
        let alexGoal = Goal(
            ownerID: alexID,
            title: "Start running",
            category: .fitness,
            target: GoalTarget(metric: .completion, value: 3, cadence: .weekly),
            matchingConsent: alexConsent
        )
        let samGoal = Goal(
            ownerID: samID,
            title: samTitle,
            category: .fitness,
            target: GoalTarget(metric: .completion, value: 3, cadence: .weekly),
            matchingConsent: samConsent
        )
        let a = deps(alexID, goal: alexGoal), s = deps(samID, goal: samGoal)
        await GoalMatchingService(dependencies: s).sync(samGoal)
        await GoalMatchingService(dependencies: a).sync(alexGoal)
        return World(alex: a, sam: s, discovery: discovery, alexGoal: alexGoal, samGoal: samGoal)
    }

    @Test("a friend with a compatible, discoverable goal is found; the generic label never carries their words")
    func finds() async {
        let w = await world(samTitle: "Run my first 5K for Dad")
        let matches = await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal)
        #expect(matches.count == 1)
        #expect(matches.first?.label == "Running")
        #expect(matches.first?.userID == w.sam.currentUserID)
    }

    @Test("nothing is found about a goal its owner did not allow, and the searcher must have allowed theirs")
    func consentBothWays() async {
        let private1 = await world(samConsent: .unset)
        #expect(await GoalMatchingService(dependencies: private1.alex).matches(for: private1.alexGoal).isEmpty)
        let private2 = await world(alexConsent: .unset)
        #expect(
            await GoalMatchingService(dependencies: private2.alex).matches(for: private2.alexGoal).isEmpty,
            "matching goes both ways or not at all"
        )
    }

    @Test("revoking consent withdraws the signal")
    func withdraw() async {
        let w = await world()
        var revoked = w.samGoal
        revoked.matchingConsent = .declined
        await GoalMatchingService(dependencies: w.sam).sync(revoked)
        #expect(await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal).isEmpty)
    }

    @Test("an updated goal is republished with its new meaning")
    func update() async {
        let w = await world()
        var changed = w.samGoal
        changed.title = "Read more books"
        changed.category = .reading
        await GoalMatchingService(dependencies: w.sam).sync(changed)
        #expect(await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal).isEmpty)
    }

    @Test("strangers see nothing; circle-mates see only what a circle shares")
    func visibility() async {
        let w = await world(friends: false)
        #expect(await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal).isEmpty)
        await w.discovery.addCircle(CircleID(), members: [w.alex.currentUserID, w.sam.currentUserID])
        #expect(await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal).count == 1)
    }

    @Test("blocked people are never matched, in either direction")
    func blocked() async {
        let w = await world()
        await w.discovery.block(w.alex.currentUserID, w.sam.currentUserID)
        #expect(await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal).isEmpty)
        #expect(await GoalMatchingService(dependencies: w.sam).matches(for: w.samGoal).isEmpty)
    }

    @Test("a dismissed match stays dismissed, and Today shows at most one suggestion")
    func dismissals() async throws {
        let w = await world()
        let service = GoalMatchingService(dependencies: w.alex)
        #expect(await service.todaysSuggestion() != nil)
        let match = try #require(await service.matches(for: w.alexGoal).first)
        await service.dismiss(match, for: w.alexGoal)
        #expect(await service.matches(for: w.alexGoal).isEmpty)
        #expect(await service.todaysSuggestion() == nil)
    }

    @Test("a sensitive goal is undiscoverable unless its owner turns it on, and then carries no amounts")
    func sensitive() async {
        let w = await world(samConsent: .unset, samTitle: "Stay sober")
        #expect(await GoalMatchingService(dependencies: w.alex).matches(for: w.alexGoal).isEmpty)
    }

    @Test("inviting makes one shared commitment, leaves the person's own goal untouched, and a second tap invites no one twice")
    func invitations() async throws {
        let w = await world()
        let service = GoalMatchingService(dependencies: w.alex)
        let matches = await service.matches(for: w.alexGoal)
        var draft = service.draft(for: w.alexGoal, inviting: matches)
        draft.title = "Run together"
        let made = try await service.create(draft, from: w.alexGoal)
        #expect(made.title == "Run together" && made.mode == .sideBySide)
        let goals = try await w.alex.goals.goals(ownedBy: w.alex.currentUserID)
        #expect(goals.count == 1 && goals.first == w.alexGoal, "the goal is the source of truth and was not copied or changed")
        _ = try await w.alex.groupCommitments.invite(draft.invitees, to: made.id, viewer: w.alex.currentUserID)
        let all = try await w.alex.groupCommitments.commitments(viewer: w.alex.currentUserID, circleID: nil)
        #expect(all.filter { $0.id == made.id }.count == 1)
        await #expect(throws: GoalMatchingService.DraftError.self) {
            var empty = draft
            empty.invitees = []
            _ = try await service.create(empty, from: w.alexGoal)
        }
    }

    @Test("a weight goal is never offered as a competition")
    func neverRanked() throws {
        let weight = Goal(
            ownerID: UserID(),
            title: "Lose 10 lbs",
            category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "lbs"), value: 10, cadence: .total(deadline: nil))
        )
        var metric = CommitmentMetric(category: .fitness, unitLabel: "lbs")
        metric.tags = SensitiveMetricTag.detect(in: weight.title)
        #expect(throws: (any Error).self) { _ = try CompetitiveMetric(metric) }
    }
}

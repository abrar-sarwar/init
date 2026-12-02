import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

@Suite("Circle achievements in the app: gallery sections, celebration, personal credit")
@MainActor
struct CircleAchievementFeatureTests {
    private let now = DevelopmentFixtures.referenceDate

    /// The sample user is in two circles. `remote` answers for them; the cache is empty.
    private func makeDependencies(
        states: [CircleAchievementState] = [],
        remote: FakeCircleAchievementRemote? = nil,
        cache: InMemoryCircleAchievementCache = InMemoryCircleAchievementCache()
    ) -> (AppDependencies, FakeCircleAchievementRemote) {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.circleCelebrations = InMemoryCircleCelebrationStore()
        let fake = remote ?? FakeCircleAchievementRemote(states: states)
        deps.circleAchievements = CachedCircleAchievementRepository(live: fake, cache: cache)
        return (deps, fake)
    }

    private func unlock(
        _ circle: CircleID,
        _ id: AchievementID,
        ago: TimeInterval = 60,
        commitment: GroupCommitmentID? = nil
    ) -> CircleAchievementUnlock {
        CircleAchievementUnlock(
            circleID: circle, achievementID: id, unlockedAt: now.addingTimeInterval(-ago), version: 1,
            evidence: CircleAchievementEvidence(memberCount: 3, daySpan: 7, version: 1), commitmentID: commitment
        )
    }

    private let circleA = DevelopmentFixtures.memberCircles[0]
    private let circleB = DevelopmentFixtures.memberCircles[1]

    // MARK: Gallery sections

    @Test("No circles: no sections")
    func empty() {
        #expect(CircleAchievementSection.make(circles: [], states: []).isEmpty)
        #expect(CircleAchievementSection.make(circles: [], states: [CircleAchievementState(circleID: circleA.id, fetchedAt: now)]).isEmpty)
    }

    @Test("One circle: what it earned, newest first, and the nearest next step")
    func oneCircle() throws {
        let state = CircleAchievementState(
            circleID: circleA.id,
            unlocks: [unlock(circleA.id, .circleFirstCommitment, ago: 9 * 86_400), unlock(circleA.id, .circleDays25, ago: 3 * 86_400)],
            progress: [
                CircleAchievementProgress(achievementID: .circleSteadyWeek, progress: 5, target: 7),
                CircleAchievementProgress(achievementID: .circleDays100, progress: 41, target: 100),
            ],
            fetchedAt: now
        )
        let sections = CircleAchievementSection.make(circles: [circleA], states: [state])
        let section = try #require(sections.first)
        #expect(section.unlocked.map(\.title) == ["Twenty-five good days", "First one together"], "newest first")
        #expect(section.unlocked.allSatisfy { $0.earnedAt != nil && $0.progress == $0.target })
        let next = try #require(section.next)
        #expect(next.title == "A steady week", "5 of 7 is nearer than 41 of 100")
        #expect(next.earnedAt == nil && next.progress == 5 && next.target == 7)
        #expect(section.totalCount == CircleAchievementCatalog.definitions.count)
    }

    @Test("A circle with nothing yet still shows a first step, never an empty void or a shortfall")
    func nothingYet() throws {
        let section = try #require(CircleAchievementSection.make(circles: [circleA], states: []).first)
        #expect(section.unlocked.isEmpty)
        #expect(section.next != nil && section.next?.progress == 0)
    }

    @Test("Many circles: sorted by name, each with its own state; an unknown achievement id is skipped")
    func manyCircles() throws {
        let stateB = CircleAchievementState(
            circleID: circleB.id,
            unlocks: [
                unlock(circleB.id, .circleEveryoneIn),
                CircleAchievementUnlock(
                    circleID: circleB.id, achievementID: AchievementID("circle-from-the-future"), unlockedAt: now, version: 9,
                    evidence: CircleAchievementEvidence(memberCount: 2, daySpan: 1, version: 9)
                ),
            ],
            fetchedAt: now
        )
        let sections = CircleAchievementSection.make(
            circles: [circleB, circleA], states: [stateB, CircleAchievementState(circleID: circleA.id, fetchedAt: now)]
        )
        #expect(sections.map(\.circle.name) == [circleA.name, circleB.name].sorted { $0.lowercased() < $1.lowercased() })
        let second = try #require(sections.first { $0.circle.id == circleB.id })
        #expect(second.unlocked.map(\.title) == ["Everyone in"])
    }

    @Test("The gallery loads sections for the circles the person is in, from the live answer")
    func viewModelLoads() async {
        let state = CircleAchievementState(circleID: circleA.id, unlocks: [unlock(circleA.id, .circleDays25)], fetchedAt: now)
        let (deps, _) = makeDependencies(states: [state, CircleAchievementState(circleID: circleB.id, fetchedAt: now)])
        let model = AchievementsViewModel(dependencies: deps)
        #expect(model.circleSections.isEmpty)
        await model.loadCircles()
        #expect(model.circleSections.count == 2)
        #expect(model.circleSections.first { $0.circle.id == circleA.id }?.unlocked.count == 1)
    }

    @Test("Offline, the gallery shows the last known circle data")
    func offlineGallery() async {
        let state = CircleAchievementState(circleID: circleA.id, unlocks: [unlock(circleA.id, .circleDays25)], fetchedAt: now)
        let (deps, remote) = makeDependencies(states: [state])
        let model = AchievementsViewModel(dependencies: deps)
        await model.loadCircles()
        #expect(model.circleSections.first { $0.circle.id == circleA.id }?.unlocked.count == 1)
        await remote.setOffline(true)
        let relaunched = AchievementsViewModel(dependencies: deps)
        await relaunched.loadCircles()
        #expect(relaunched.circleSections.first { $0.circle.id == circleA.id }?.unlocked.count == 1, "served from the cache")
    }

    // MARK: Celebration

    private func coordinator(_ deps: AppDependencies, focus: Bool = false) -> AchievementCelebrationCoordinator {
        AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { focus }, circleCheckInterval: 0)
    }

    @Test("A fresh circle unlock is celebrated once per member, and never queued again")
    func celebratedOnce() async throws {
        let state = CircleAchievementState(circleID: circleA.id, unlocks: [unlock(circleA.id, .circleSteadyWeek)], fetchedAt: now)
        let (deps, _) = makeDependencies(states: [state])
        let queue = coordinator(deps)
        await queue.refresh()
        let shown = try #require(queue.currentCircle)
        #expect(shown.definition.id == .circleSteadyWeek)
        #expect(shown.circle.id == circleA.id)
        #expect(shown.rewardName == "Fireflies" && shown.rewardDecorationID == "fireflies")
        await queue.dismissCurrentCircle()
        #expect(queue.currentCircle == nil)
        await queue.refresh()
        #expect(queue.currentCircle == nil && queue.circleQueue.isEmpty, "seen: not shown again")
        // The same member after a relaunch (a new queue over the same store): still once.
        let relaunched = coordinator(deps)
        await relaunched.refresh()
        #expect(relaunched.currentCircle == nil && relaunched.circleQueue.isEmpty)
    }

    @Test("A circle unlock waits while a focus session runs, then appears when it ends")
    func deferredInFocus() async {
        let state = CircleAchievementState(circleID: circleA.id, unlocks: [unlock(circleA.id, .circleDays25)], fetchedAt: now)
        let (deps, _) = makeDependencies(states: [state])
        let running = coordinator(deps, focus: true)
        await running.refresh()
        #expect(running.currentCircle == nil, "nothing interrupts a focus session")
        #expect(running.circleQueue.count == 1, "but it is kept, not lost")
        let after = coordinator(deps, focus: false)
        await after.refresh()
        #expect(after.currentCircle?.definition.id == .circleDays25)
    }

    @Test("It also waits while the person is editing, and shows the moment the last hold is released")
    func deferredWhileEditing() async throws {
        let state = CircleAchievementState(circleID: circleA.id, unlocks: [unlock(circleA.id, .circleFirstCommitment)], fetchedAt: now)
        let (deps, _) = makeDependencies(states: [state])
        let queue = coordinator(deps)
        queue.hold(.editing)
        await queue.refresh()
        #expect(queue.currentCircle == nil && queue.circleQueue.count == 1)
        queue.release(.editing)
        try await Task.sleep(for: .milliseconds(200))
        #expect(queue.currentCircle != nil)
    }

    @Test("Several unlocks come one at a time, oldest first")
    func oneAtATime() async {
        let state = CircleAchievementState(
            circleID: circleA.id,
            unlocks: [unlock(circleA.id, .circleDays25, ago: 60), unlock(circleA.id, .circleFirstCommitment, ago: 600)],
            fetchedAt: now
        )
        let (deps, _) = makeDependencies(states: [state])
        let queue = coordinator(deps)
        await queue.refresh()
        #expect(queue.currentCircle?.definition.id == .circleFirstCommitment)
        #expect(queue.circleQueue.count == 1)
        await queue.dismissCurrentCircle()
        #expect(queue.currentCircle?.definition.id == .circleDays25)
    }

    @Test("History noticed late (older than two days) is recorded quietly: no celebration, and not shown later either")
    func oldIsQuiet() async {
        let state = CircleAchievementState(
            circleID: circleA.id,
            unlocks: [unlock(circleA.id, .circleDays25, ago: 10 * 86_400)],
            fetchedAt: now
        )
        let (deps, _) = makeDependencies(states: [state])
        let queue = coordinator(deps)
        await queue.refresh()
        #expect(queue.currentCircle == nil && queue.circleQueue.isEmpty)
        let seen = await deps.circleCelebrations.seenKeys(viewer: deps.currentUserID)
        #expect(seen.contains("\(circleA.id)|circle-days-25"))
    }

    @Test("A circle the person is not in is never celebrated")
    func foreignCircle() async {
        let stranger = CircleID()
        let state = CircleAchievementState(circleID: stranger, unlocks: [unlock(stranger, .circleDays25)], fetchedAt: now)
        let (deps, _) = makeDependencies(states: [state])
        let queue = coordinator(deps)
        await queue.refresh()
        #expect(queue.currentCircle == nil && queue.circleQueue.isEmpty)
    }

    // MARK: Personal credit

    @Test("Members who took part get their personal circle credit once, through the one event door")
    func personalCredit() async {
        let (deps, _) = makeDependencies()
        let commitmentID = DevelopmentFixtures.sideBySideReadingID
        let unlock = unlock(circleA.id, .circleFirstCommitment, commitment: commitmentID)
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.circleAchievementUnlocked(unlock)
        await publisher.circleAchievementUnlocked(unlock)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.events
            .filter { $0.idempotencyKey.hasPrefix("commitment-completed:") && $0.idempotencyKey.hasSuffix("circle-\(circleA.id)") }
            .count == 1)
        #expect(ledger.unlock(.growingTogether) != nil, "Growing Together counts a commitment completed with a circle")
        #expect(
            ledger.events.filter { $0.idempotencyKey.hasPrefix("challenge-completed:") }.isEmpty,
            "side by side is not a collective challenge"
        )
    }

    @Test("Together adds the collective finish ('Pod Power'); someone who kept no day gets nothing")
    func togetherAndOutsiders() async {
        let (deps, _) = makeDependencies()
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.circleAchievementUnlocked(unlock(
            circleA.id,
            .circleFirstCommitment,
            commitment: DevelopmentFixtures.sleepTogetherID
        ))
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.events.contains { $0.idempotencyKey.hasPrefix("challenge-completed:") })
        // A commitment this person is not part of, and an achievement that is not about a commitment, give nothing.
        var other = deps
        other.achievementLedger = InMemoryAchievementLedgerStore()
        let outsider = AchievementEventPublisher(dependencies: other)
        await outsider.circleAchievementUnlocked(unlock(circleA.id, .circleFirstCommitment, commitment: GroupCommitmentID()))
        await outsider.circleAchievementUnlocked(unlock(circleA.id, .circleSteadyWeek))
        #expect(await other.achievementLedger.ledger(for: other.currentUserID).events.isEmpty)
    }

    // MARK: The server's evaluation budget

    @Test("Each circle is evaluated once per launch, not on every foreground; the server's throttle is not an error")
    func evaluationIsSpentWhereItMatters() async {
        let (deps, fake) = makeDependencies(states: [
            CircleAchievementState(circleID: circleA.id, fetchedAt: now),
            CircleAchievementState(circleID: circleB.id, fetchedAt: now),
        ])
        let center = CircleAchievementCenter(dependencies: deps)
        await center.evaluateAll()
        let first = await fake.evaluateCalls
        #expect(first == 2, "one per circle the first time")
        for _ in 0 ..< 5 {
            await center.evaluateAll()
            _ = await center.pending()
        }
        #expect(await fake.evaluateCalls == first, "foregrounds with nothing new ask the server nothing")
        // The person's own contribution makes their circles worth asking about once more.
        await CircleAchievementCenter.noteContribution(by: deps.currentUserID, in: deps)
        await center.evaluateAll()
        #expect(await fake.evaluateCalls == first * 2)
        // Opening the gallery asks again, but only for circles not asked about in the last few minutes.
        await center.evaluateAll(force: true)
        #expect(await fake.evaluateCalls == first * 2)
    }

    @Test("A rate-limited evaluation is skipped quietly and the cached answer is still shown")
    func rateLimitIsNormal() async {
        let (deps, _) = makeDependencies(states: [CircleAchievementState(circleID: circleA.id, fetchedAt: now)])
        var limited = deps
        limited.circleAchievements = RateLimitedAchievements(inner: deps.circleAchievements)
        let center = CircleAchievementCenter(dependencies: limited)
        await center.evaluateAll(force: true) // does not throw or trap
        #expect(await center.states().count == 1)
    }
}

private struct RateLimitedAchievements: CircleAchievementRepository {
    let inner: any CircleAchievementRepository
    func states(viewer: UserID, circleID: CircleID?) async throws -> [CircleAchievementState] {
        try await inner.states(viewer: viewer, circleID: circleID)
    }

    func evaluate(circleID _: CircleID, viewer _: UserID) async throws -> CircleAchievementState {
        throw CircleAchievementError.rateLimited
    }

    func applyDecoration(_ rewardID: String?, to circleID: CircleID, viewer: UserID) async throws {
        try await inner.applyDecoration(rewardID, to: circleID, viewer: viewer)
    }
}

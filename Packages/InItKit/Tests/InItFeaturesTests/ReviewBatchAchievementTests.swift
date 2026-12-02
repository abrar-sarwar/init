import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

/// A reward inventory that is slow to write, so two writers that are not serialized would interleave.
private struct SlowRewardInventory: RewardInventoryStore {
    let base = InMemoryRewardInventoryStore()

    func inventory(for userID: UserID) async -> RewardInventory {
        await base.inventory(for: userID)
    }

    func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout RewardInventory) -> T) async -> T {
        try? await Task.sleep(for: .milliseconds(4))
        return await base.update(for: userID, change)
    }
}

/// A circle somebody else founded long ago, which the signed-in person belongs to.
private struct OldMembershipCircles: CircleRepository {
    let circle: Circle

    func circles(containing _: UserID) async throws -> [Circle] {
        [circle]
    }

    func discoverableCircles() async throws -> [Circle] {
        []
    }
}

@Suite("Review batch 1: achievements in the app")
@MainActor
struct ReviewBatchAchievementTests {
    private let now = DevelopmentFixtures.referenceDate

    private func makeDependencies(remote: (any AchievementRemoteSyncing)? = nil) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.achievementSync = remote
        return deps
    }

    private func completion(_ day: String = "2026-11-30") -> AchievementEvent {
        .commitmentCompleted(
            goalID: GoalID(), periodKey: "p-\(day)", at: now, dayKey: DayKey(rawValue: day),
            scheduledDaily: true, beforeNineAM: false
        )
    }

    @Test("A refresh racing a dismissal never queues the dismissed celebration again")
    func dismissVersusRefresh() async {
        let deps = makeDependencies()
        await AchievementEventPublisher(dependencies: deps).publish([completion()])
        let coordinator = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { false })
        await coordinator.refresh()
        let shown = coordinator.current?.id
        #expect(shown != nil)
        async let dismissal: Void = coordinator.dismissCurrent()
        async let refresh: Void = coordinator.refresh()
        _ = await (dismissal, refresh)
        await coordinator.refresh()
        #expect(coordinator.current?.id != shown)
        #expect(!coordinator.queue.map(\.id).contains { $0 == shown })
    }

    @Test("Social facts are sent once, however many times history is replayed")
    func socialFactsSentOnce() async {
        let remote = FakeAchievementRemote()
        let deps = makeDependencies(remote: remote)
        let publisher = AchievementEventPublisher(dependencies: deps)
        let circle = CircleID()
        let events: [AchievementEvent] = [
            .circleCreated(circleID: circle, at: now.addingTimeInterval(-86_400 * 30)),
            .circleJoined(circleID: circle, at: now.addingTimeInterval(-86_400 * 30), atCreation: true),
        ]
        await publisher.publish(events, celebrate: false)
        let first = await remote.socialEventsSent
        #expect(first == 2)
        await publisher.publish(events, celebrate: false)
        await publisher.publish(events, celebrate: false)
        #expect(await remote.socialEventsSent == first)
        #expect(await remote.socialSubmitCalls == 1)
    }

    @Test("An unlock that only reached the ledger (a kill between the two writes) is copied to the repository and its reward granted")
    func crashBetweenWrites() async {
        let deps = makeDependencies()
        let userID = deps.currentUserID
        let earned = completion()
        await deps.achievementLedger.update(for: userID) { ledger in
            ledger.apply([earned], definitions: AchievementCatalog.definitions, now: DevelopmentFixtures.referenceDate) { _ in false }
        }
        #expect(await deps.achievements.earned(for: userID).filter { $0.achievementID == .firstCommitment }.isEmpty)
        await AchievementCenter(dependencies: deps).refresh()
        #expect(await deps.achievements.earned(for: userID).contains { $0.achievementID == .firstCommitment })
        #expect(await deps.rewardGrants.owned(for: userID).contains("hat:crown"))
    }

    @Test("An unlock only the repository knows (the older stats rules) becomes visible in the ledger")
    func legacyUnlockVisibleToLedger() async {
        let legacyID = AchievementID("season-summer-2027")
        let deps = makeDependencies()
        let userID = deps.currentUserID
        await deps.achievements.record([EarnedAchievement(achievementID: legacyID, earnedAt: now.addingTimeInterval(-3600))], for: userID)
        await AchievementCenter(dependencies: deps).refresh()
        let ledger = await deps.achievementLedger.ledger(for: userID)
        #expect(ledger.unlock(legacyID)?.unlockedAt == now.addingTimeInterval(-3600))
        #expect(!ledger.unseen.contains(legacyID.rawValue))
    }

    @Test("Replaying history dates old circle and challenge facts by their real dates and celebrates none of the old ones")
    func historyIsNotNews() async {
        var deps = makeDependencies()
        let founded = now.addingTimeInterval(-120 * 86_400)
        deps.circles = OldMembershipCircles(circle: Circle(name: "Old friends", ownerID: UserID(), createdAt: founded))
        await AchievementCenter(dependencies: deps).refresh()
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        let joins = ledger.events.filter {
            if case .circleJoined = $0.payload {
                true
            } else {
                false
            }
        }
        #expect(joins.count == 1 && joins.allSatisfy { $0.occurredAt == founded })
        let contributions = ledger.events.filter {
            if case .challengeContributed = $0.payload {
                true
            } else {
                false
            }
        }
        #expect(contributions.allSatisfy { $0.occurredAt < now })
        // Something that happened today may be celebrated; an old fact never is. (The publisher's window is two days.)
        let twoDays: TimeInterval = 2 * 86_400
        let staleButQueued = ledger.unlockList.filter {
            now.timeIntervalSince($0.unlockedAt) > twoDays && ledger.unseen
                .contains($0.achievementID.rawValue)
        }
        #expect(staleButQueued.isEmpty, "no old fact is queued for celebration from history")
        #expect(joins.allSatisfy { now.timeIntervalSince($0.occurredAt) > twoDays })
    }

    @Test("A loud grant from publishing is never turned quiet by a refresh running at the same time")
    func loudGrantSurvivesRefresh() async {
        for round in 0 ..< 5 {
            var deps = makeDependencies()
            deps.goals = InMemoryGoalRepository()
            deps.circles = OldMembershipCircles(circle: Circle(name: "x", ownerID: deps.currentUserID, createdAt: now))
            let slow = SlowRewardInventory()
            deps.rewardInventory = slow
            let publisher = AchievementEventPublisher(dependencies: deps)
            let event = completion("2026-11-\(10 + round)")
            let snapshot = deps
            async let loud = publisher.publish([event])
            async let refresh = AchievementCenter(dependencies: snapshot).refresh()
            _ = await (loud, refresh)
            let inventory = await slow.inventory(for: deps.currentUserID)
            let grant = inventory.grants.values.first { $0.rewardID == "hat:crown" }
            #expect(grant != nil)
            #expect(grant?.quiet == false, "round \(round): the new reward must stay new")
            #expect(inventory.newRewardIDs.contains("hat:crown"))
        }
    }

    @Test("An unchanged ledger update is not written again")
    func unchangedLedgerIsNotRewritten() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ledger-dirty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalAchievementLedgerStore(store: LocalStore(directory: directory))
        let user = UserID()
        let event = completion()
        await store.update(for: user) { $0.apply(
            [event],
            definitions: AchievementCatalog.definitions,
            now: DevelopmentFixtures.referenceDate
        ) }
        let file = try #require(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent.contains("achievement-ledger") })
        let first = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        try await Task.sleep(for: .milliseconds(1100))
        await store.update(for: user) { $0.apply(
            [event],
            definitions: AchievementCatalog.definitions,
            now: DevelopmentFixtures.referenceDate
        ) }
        let second = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(first == second)
    }
}

import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Achievement persistence")
struct AchievementPersistenceTests {
    private let user = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "achievements-\(UUID().uuidString)")
    }

    @Test("The ledger survives a relaunch: unlocks, progress, unseen and the pending sync queue")
    func ledgerRelaunch() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = LocalAchievementLedgerStore(store: LocalStore(directory: folder))
        let fresh = await first.update(for: user) { ledger in
            ledger.apply(
                [.commitmentCreated(goalID: GoalID(), at: now), .journeyShared(journeyID: "j", at: now)],
                definitions: AchievementCatalog.definitions, now: now
            )
        }
        #expect(fresh.map(\.achievementID).contains(.firstGoal))

        // A new store over the same folder is the app after a relaunch.
        let second = LocalAchievementLedgerStore(store: LocalStore(directory: folder))
        let ledger = await second.ledger(for: user)
        #expect(ledger.unlock(.firstGoal)?.unlockedAt == now)
        #expect(ledger.unseen.contains("first-goal"))
        #expect(ledger.pendingSync.contains { $0.achievementID == .firstGoal })
        #expect(ledger.events.count == 2)
        #expect(await second.ledger(for: UserID()).unlocks.isEmpty, "ledgers are per person")
    }

    @Test("Replaying the same events after a relaunch changes nothing")
    func replayAfterRelaunch() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let events: [AchievementEvent] = [.commitmentCreated(goalID: GoalID(), at: now)]
        let first = LocalAchievementLedgerStore(store: LocalStore(directory: folder))
        await first.update(for: user) { $0.apply(events, definitions: AchievementCatalog.definitions, now: now) }
        let before = await first.ledger(for: user)
        let second = LocalAchievementLedgerStore(store: LocalStore(directory: folder))
        let again = await second.update(for: user) { $0.apply(
            events,
            definitions: AchievementCatalog.definitions,
            now: now.addingTimeInterval(500)
        ) }
        #expect(again.isEmpty)
        #expect(await second.ledger(for: user) == before)
    }

    @Test("Concurrent updates never lose a write")
    func concurrentUpdates() async {
        let store = InMemoryAchievementLedgerStore()
        let events: [AchievementEvent] = (0 ..< 40).map { .challengeJoined(challengeID: "c\($0)", at: now.addingTimeInterval(Double($0))) }
        let user = user
        let now = now
        await withTaskGroup(of: Void.self) { group in
            for event in events {
                group.addTask {
                    await store.update(for: user) { $0.apply([event], definitions: AchievementCatalog.definitions, now: now) }
                }
            }
        }
        #expect(await store.ledger(for: user).events.count == 40)
    }

    @Test("An older ledger file with fewer fields still reads")
    func olderFileReads() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"{"schemaVersion":1,"ledgers":{"\#(user.description)":{"schemaVersion":1,"unlocks":{}}}}"#
        try Data(json.utf8).write(to: folder.appending(path: "achievement-ledger.json"))
        let store = LocalAchievementLedgerStore(store: LocalStore(directory: folder))
        let ledger = await store.ledger(for: user)
        #expect(ledger.events.isEmpty && ledger.showcase.isEmpty)
    }

    @Test("Earned records are deduped by achievement and keep the first date, after a relaunch too")
    func repositoryDedupe() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = LocalAchievementRepository(store: LocalStore(directory: folder))
        let early = EarnedAchievement(achievementID: .firstGoal, earnedAt: now)
        let late = EarnedAchievement(achievementID: .firstGoal, earnedAt: now.addingTimeInterval(9000))
        await repository.record([early, late, early], for: user)
        await repository.record([late], for: user)
        let reopened = LocalAchievementRepository(store: LocalStore(directory: folder))
        let earned = await reopened.earned(for: user)
        #expect(earned.count == 1)
        #expect(earned.first?.earnedAt == now)

        let memory = InMemoryAchievementRepository()
        await memory.record([early, late], for: user)
        await memory.record([late], for: user)
        #expect(await memory.earned(for: user) == [early])
    }
}

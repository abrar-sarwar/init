import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Circle achievement persistence")
struct CircleAchievementPersistenceTests {
    private let user = UserID()
    private let circle = CircleID()

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "circle-achievements-\(UUID().uuidString)")
    }

    private var state: CircleAchievementState {
        CircleAchievementState(
            circleID: circle,
            unlocks: [CircleAchievementUnlock(
                circleID: circle, achievementID: .circleDays25, unlockedAt: Date(timeIntervalSince1970: 1_800_000_000), version: 1,
                evidence: CircleAchievementEvidence(memberCount: 2, daySpan: 13, version: 1)
            )],
            progress: [CircleAchievementProgress(achievementID: .circleDays100, progress: 40, target: 100)],
            ownedRewardIDs: ["decoration:fireflies"],
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_100)
        )
    }

    @Test("The cached answer survives a relaunch and is per person")
    func cacheRelaunch() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = LocalCircleAchievementCache(store: LocalStore(directory: folder))
        await first.save([state], viewer: user)
        let second = LocalCircleAchievementCache(store: LocalStore(directory: folder))
        #expect(await second.load(viewer: user) == [state])
        #expect(await second.load(viewer: UserID()).isEmpty)
    }

    @Test("Wiping a person's local data removes their cache and what they were shown, and nobody else's")
    func wipe() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LocalStore(directory: folder)
        let cache = LocalCircleAchievementCache(store: store)
        let seen = LocalCircleCelebrationStore(store: store)
        let other = UserID()
        await cache.save([state], viewer: user)
        await cache.save([state], viewer: other)
        await seen.markSeen(["a|b"], viewer: user)
        await seen.markSeen(["a|b"], viewer: other)
        await cache.wipeLocalData(for: user)
        await seen.wipeLocalData(for: user)
        #expect(await cache.load(viewer: user).isEmpty)
        #expect(await seen.seenKeys(viewer: user).isEmpty)
        #expect(await cache.load(viewer: other) == [state])
        #expect(await seen.seenKeys(viewer: other) == ["a|b"])
    }

    @Test("What was celebrated is remembered across a relaunch, once")
    func celebrations() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = LocalCircleCelebrationStore(store: LocalStore(directory: folder))
        await first.markSeen(["x|circle-days-25"], viewer: user)
        await first.markSeen(["x|circle-days-25", "x|circle-days-100"], viewer: user)
        let second = LocalCircleCelebrationStore(store: LocalStore(directory: folder))
        #expect(await second.seenKeys(viewer: user) == ["x|circle-days-25", "x|circle-days-100"])
    }
}

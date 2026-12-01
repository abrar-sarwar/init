import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Reward inventory persistence")
struct RewardPersistenceTests {
    private let user = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "rewards-\(UUID().uuidString)")
    }

    private func service(_ folder: URL) -> (RewardGrantService, LocalAchievementRepository, LocalRewardInventoryStore) {
        let store = LocalStore(directory: folder)
        let achievements = LocalAchievementRepository(store: store)
        let inventory = LocalRewardInventoryStore(store: store)
        return (RewardGrantService(achievements: achievements, inventory: inventory), achievements, inventory)
    }

    @Test("Grants, New and seen survive a relaunch, and replaying after it grants nothing")
    func relaunch() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (first, _, _) = service(folder)
        let granted = await first.grant([.achievementUnlocked(.firstCommitment), .achievementUnlocked(.sevenDays)], for: user, now: now)
        #expect(granted.count == 2)
        await first.markSeen(["hat:crown"], for: user, now: now.addingTimeInterval(60))

        // A new store over the same folder is the app after a relaunch.
        let (second, achievements, inventory) = service(folder)
        let stored = await inventory.inventory(for: user)
        #expect(stored.ownedRewardIDs == ["hat:crown", "outfit:astronaut"])
        #expect(stored.newRewardIDs == ["outfit:astronaut"], "what was viewed stays viewed; the rest is still New")
        #expect(await achievements.ownedCosmetics(for: user).count == 2)
        #expect(await second.grant([.achievementUnlocked(.firstCommitment), .achievementUnlocked(.sevenDays)], for: user, now: now).isEmpty)
        #expect(await inventory.inventory(for: UserID()).all.isEmpty, "inventories are per person")
    }

    @Test("Old ownership in the achievements file is carried into the inventory without loss")
    func migratesOldOwnership() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = LocalAchievementRepository(store: LocalStore(directory: folder))
        let legacy: Set<CosmeticRef> = [CosmeticRef(.outfit, "chef"), CosmeticRef(.accessory, "medal"), CosmeticRef(.background, "night")]
        await old.grant(legacy, to: user)
        // The app after the update: same files, plus the new inventory store.
        let (grants, achievements, inventory) = service(folder)
        #expect(await inventory.inventory(for: user).all.isEmpty, "no inventory file existed before")
        await grants.adoptLegacyOwnership(for: user, now: now)
        let stored = await inventory.inventory(for: user)
        #expect(stored.ownedRewardIDs == Set(legacy.map(\.description)))
        #expect(stored.newRewardIDs.isEmpty)
        #expect(await achievements.ownedCosmetics(for: user) == legacy)
        // And again after another relaunch: still exactly those.
        let (_, _, again) = service(folder)
        #expect(await again.inventory(for: user).all.count == 3)
    }

    @Test("Concurrent grants against the file store lose nothing and duplicate nothing")
    func concurrent() async {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (grants, _, inventory) = service(folder)
        let user = user
        let now = now
        let counts = await withTaskGroup(of: Int.self) { group in
            for index in 0 ..< 16 {
                group.addTask {
                    let events: [RewardGrantEvent] = index.isMultiple(of: 2)
                        ? [.achievementUnlocked(.firstCommitment), .consistencyCompleted(.gym)]
                        : [.achievementUnlocked(.firstFocusSession), .growthStage(2)]
                    return await grants.grant(events, for: user, now: now).count
                }
            }
            var total = 0
            for await count in group {
                total += count
            }
            return total
        }
        #expect(counts == 4, "crown, gym outfit, party hat and the stage-two face, each once")
        let relaunched = LocalRewardInventoryStore(store: LocalStore(directory: folder))
        #expect(await relaunched.inventory(for: user).all.count == 4)
        _ = inventory
    }

    @Test("A file written before later fields existed still reads")
    func olderFile() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"{"inventories":{"\#(user.description)":{"grants":{"grant:hat:crown:legacy":{"grantKey":"grant:hat:crown:legacy","rewardID":"hat:crown"}}}}}"#
        try Data(json.utf8).write(to: folder.appending(path: "reward-inventory.json"))
        let store = LocalRewardInventoryStore(store: LocalStore(directory: folder))
        let inventory = await store.inventory(for: user)
        #expect(inventory.owns("hat:crown"))
        #expect(inventory.newRewardIDs.isEmpty, "unknown history is not announced")
    }
}

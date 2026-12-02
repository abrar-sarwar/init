import Foundation
import Testing
@testable import InItCore

@Suite("The First Leaf")
struct FirstLeafTests {
    private let earned = [EarnedAchievement(achievementID: .firstLeaf, earnedAt: Date(timeIntervalSince1970: 100))]

    @Test("A new look starts without the leaf; a look saved before it existed keeps it")
    func legacyCompatibility() throws {
        #expect(MiloAppearance().headLeafID == "none", "new accounts start bare")
        #expect(MiloAppearance.default.headLeafID == "none")
        // Saved by an older build: no version, no leaf field.
        let legacy = Data(#"{"colorID":"peach","outfitID":"gym","accessoryID":"none","hatID":"none"}"#.utf8)
        let old = try JSONDecoder().decode(MiloAppearance.self, from: legacy)
        #expect(old.headLeafID == "firstLeaf", "everyone who had a look before keeps the leaf")
        #expect(old.colorID == "peach" && old.outfitID == "gym", "and nothing else changes")
        // Saved by this build as bare, then read back: still bare.
        let fresh = try JSONEncoder().encode(MiloAppearance())
        #expect(try JSONDecoder().decode(MiloAppearance.self, from: fresh).headLeafID == "none")
        // Saved with the leaf on: still on.
        var equipped = MiloAppearance()
        equipped.headLeafID = "firstLeaf"
        let data = try JSONEncoder().encode(equipped)
        #expect(try JSONDecoder().decode(MiloAppearance.self, from: data).headLeafID == "firstLeaf")
    }

    @Test("The leaf is a real wardrobe item, locked until it is owned")
    func wardrobeItem() throws {
        let catalog = CosmeticCatalog.standard
        let item = try #require(catalog.item(.headLeaf, "firstLeaf"))
        #expect(item.unlock == .achievement(.firstLeaf))
        #expect(item.ref == FirstLeaf.reward)
        #expect(catalog.items(in: .headLeaf).map(\.id).contains("none"), "and a way to take it off")
        #expect(catalog.rewards(for: .firstLeaf) == [FirstLeaf.reward])
        #expect(catalog.state(of: item, owned: [], earned: [], now: Date(), calendar: .current).isSelectable == false)
        #expect(catalog.state(of: item, owned: [FirstLeaf.reward], earned: [], now: Date(), calendar: .current) == .owned)
    }

    @Test("An unowned leaf cannot stay equipped; an owned one can")
    func sanitizing() {
        var look = MiloAppearance()
        look.headLeafID = "firstLeaf"
        let dropped = CosmeticCatalog.standard.sanitized(look, owned: [], earned: [], now: Date(), calendar: .current)
        #expect(dropped.headLeafID == "none")
        let kept = CosmeticCatalog.standard.sanitized(look, owned: [FirstLeaf.reward], earned: [], now: Date(), calendar: .current)
        #expect(kept.headLeafID == "firstLeaf")
    }

    @Test("Pending, claimed and grandfathered are told apart")
    func rules() {
        #expect(FirstLeaf.isPending(earned: earned, owned: []))
        #expect(!FirstLeaf.isPending(earned: earned, owned: [FirstLeaf.reward]), "claimed: no reveal")
        #expect(!FirstLeaf.isPending(earned: [], owned: []), "not earned: no reveal")
        // Someone from before the reward existed has neither record: they are given the leaf.
        #expect(FirstLeaf.needsGrandfathering(earned: [], owned: []))
        #expect(!FirstLeaf.needsGrandfathering(earned: earned, owned: []), "a new account is not grandfathered: it earns it")
        #expect(!FirstLeaf.needsGrandfathering(earned: [], owned: [FirstLeaf.reward]))
    }

    @Test("The engine never grants it from counts, and the achievement has its own words")
    func engine() {
        let none = AchievementEngine.newlyEarned(stats: AchievementStats(), alreadyEarned: [], now: Date())
        #expect(!none.contains { $0.achievementID == .firstLeaf })
        let achievement = AchievementCatalog.achievement(.firstLeaf)
        #expect(achievement?.title == "The First Leaf")
        #expect(achievement?.detail == "Every great journey starts with a little growth.")
    }
}

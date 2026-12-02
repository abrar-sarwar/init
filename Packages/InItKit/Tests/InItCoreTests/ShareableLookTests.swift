import Foundation
import InItCore
import InItFixtures
import Testing

private actor Box<T: Sendable> {
    var value: T
    init(_ value: T) {
        self.value = value
    }

    func set(_ new: T) {
        value = new
    }
}

@Suite("A private Health-derived cosmetic is not published")
struct ShareableLookTests {
    private let catalog = CosmeticCatalog.standard

    private var hikers: MiloAppearance {
        MiloAppearance(shoesID: "hikers", backgroundID: "summit")
    }

    @Test("Shoes, sweatband and summit backdrop from Health achievements are held back unless that achievement is shared")
    func stripped() {
        let everything = MiloAppearance(accessoryID: "sweatband", shoesID: "trailblazers", backgroundID: "summit")
        let held = catalog.shareable(everything, sharedAchievements: [])
        #expect(held.shoesID == "none" && held.backgroundID == "none" && held.accessoryID == "none")
        let partly = catalog.shareable(everything, sharedAchievements: [.roadRunner])
        #expect(partly.shoesID == "trailblazers" && partly.backgroundID == "none" && partly.accessoryID == "none")
        let social = MiloAppearance(accessoryID: "sunglasses", hatID: "crown")
        #expect(catalog.shareable(social, sharedAchievements: []) == social, "non-Health pieces are untouched")
        #expect(catalog.wearsHealthDerivedItem(everything) && !catalog.wearsHealthDerivedItem(social))
    }

    @Test("The server copy omits the piece while the owner still sees it; widening then publishes it")
    func repository() async throws {
        let me = UserID()
        var profile = UserProfile(id: me, handle: "ana", displayName: "Ana")
        profile.miloAppearance = hikers
        let server = InMemoryProfileRepository(profiles: [profile])
        let local = Box<MiloAppearance?>(nil)
        let shared = Box<Set<AchievementID>>([])
        let repo = ShareableLookProfileRepository(
            wrapping: server,
            sharedAchievements: { _ in await shared.value },
            loadLocalLook: { _ in await local.value },
            saveLocalLook: { _, look in await local.set(look) }
        )
        try await repo.update(profile)
        let onServer = try #require(await server.profile(for: me).miloAppearance)
        #expect(onServer.shoesID == "none" && onServer.backgroundID == "none")
        let seenByOwner = try #require(await repo.profile(for: me).miloAppearance)
        #expect(seenByOwner == hikers, "the wardrobe still shows it to the owner")

        // Sharing the achievement and saving again publishes it.
        await shared.set([.theLongWay])
        try await repo.update(repo.profile(for: me))
        let published = try #require(await server.profile(for: me).miloAppearance)
        #expect(published.shoesID == "hikers" && published.backgroundID == "none")

        // Narrowing back withdraws it from the server.
        await shared.set([])
        try await repo.update(repo.profile(for: me))
        #expect(try await server.profile(for: me).miloAppearance?.shoesID == "none")
    }
}

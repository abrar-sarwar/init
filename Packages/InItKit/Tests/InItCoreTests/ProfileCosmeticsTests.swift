import Foundation
import InItFixtures
import Testing
@testable import InItCore

private actor Box<T: Sendable> {
    var value: T
    init(_ value: T) {
        self.value = value
    }

    func set(_ new: T) {
        value = new
    }
}

@Suite("Profile frames and banners: model, ownership and what leaves the device")
struct ProfileCosmeticsTests {
    private let rewards = RewardCatalog.standard

    /// A catalog with an extra frame earned from a Health-derived achievement (the standard catalog has none yet).
    private var withHealthFrame: RewardCatalog {
        RewardCatalog(definitions: rewards.definitions + [
            RewardDefinition(
                id: "profileframe:steps", kind: .profileFrame, itemID: "steps", name: "Steps frame", rarity: .rare,
                source: .achievement(.roadRunner), previewCopy: "For a lot of steps.", requirement: "Walk a lot."
            ),
        ])
    }

    // MARK: Decoding

    @Test("A profile stored before frames and banners existed decodes with neither")
    func oldProfileDecodes() throws {
        let id = UserID()
        let json = """
        {"id":"\(id.rawValue.uuidString)","handle":"ana","displayName":"Ana","interests":[],"joinedAt":0}
        """
        let profile = try JSONDecoder().decode(UserProfile.self, from: Data(json.utf8))
        #expect(profile.equippedFrameID == nil && profile.equippedBannerID == nil && profile.cosmetics.isEmpty)
    }

    @Test("Frame and banner round-trip through JSON, and unequip is nil")
    func roundTrip() throws {
        var profile = UserProfile(handle: "ana", displayName: "Ana")
        profile.cosmetics = ProfileCosmetics(frameID: "profileframe:leaf", bannerID: "profilebanner:meadow")
        let decoded = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(profile))
        #expect(decoded.equippedFrameID == "profileframe:leaf" && decoded.equippedBannerID == "profilebanner:meadow")
        var unequipped = decoded
        unequipped.cosmetics = .none
        let again = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(unequipped))
        #expect(again.cosmetics.isEmpty)
    }

    @Test("A friend from the server carries frame and banner only when the server sent them; older rows decode as none")
    func friendDecoding() throws {
        let id = UUID().uuidString
        let authorised = try JSONDecoder().decode(
            FriendProfile.self,
            from: Data("""
            {"id":"\(id)","handle":"bo","displayName":"Bo","equippedFrameID":"profileframe:bloom","equippedBannerID":null}
            """.utf8)
        )
        #expect(authorised.equippedFrameID == "profileframe:bloom" && authorised.equippedBannerID == nil)
        let plain = try JSONDecoder().decode(
            FriendProfile.self, from: Data("""
            {"id":"\(id)","handle":"bo","displayName":"Bo","equippedFrameID":null,"equippedBannerID":null}
            """.utf8)
        )
        #expect(plain.equippedFrameID == nil)
        let old = try JSONDecoder().decode(FriendProfile.self, from: Data(#"{"id":"\#(id)","handle":"bo","displayName":"Bo"}"#.utf8))
        #expect(old.equippedFrameID == nil && old.equippedBannerID == nil)
    }

    // MARK: Ownership

    @Test("Only owned frames and banners of the right kind survive validation")
    func ownership() {
        let owned: Set<String> = ["profileframe:leaf", "profilebanner:meadow", "hat:crown"]
        let kept = rewards.sanitized(ProfileCosmetics(frameID: "profileframe:leaf", bannerID: "profilebanner:meadow"), owned: owned)
        #expect(kept.frameID == "profileframe:leaf" && kept.bannerID == "profilebanner:meadow")
        let unowned = rewards.sanitized(ProfileCosmetics(frameID: "profileframe:bloom", bannerID: "profilebanner:grove"), owned: owned)
        #expect(unowned.isEmpty, "not owned")
        let wrongKind = rewards.sanitized(ProfileCosmetics(frameID: "profilebanner:meadow", bannerID: "profileframe:leaf"), owned: owned)
        #expect(wrongKind.isEmpty, "a banner is not a frame")
        #expect(rewards.sanitized(ProfileCosmetics(frameID: "hat:crown", bannerID: "profilebanner:nope"), owned: owned).isEmpty)
        #expect(rewards.sanitized(ProfileCosmetics(frameID: "profileframe:leaf"), owned: []).isEmpty, "ownership removed clears it")
    }

    @Test("Every frame and banner in the catalog is a profile kind with a profile id prefix")
    func catalogShape() {
        #expect(rewards.rewards(for: .profileFrame).map(\.id).sorted() == [
            "profileframe:bloom",
            "profileframe:finisher",
            "profileframe:leaf",
            "profileframe:steadymonth"
        ])
        #expect(rewards.rewards(for: .profileBanner).map(\.id).sorted() == [
            "profilebanner:grove",
            "profilebanner:meadow",
            "profilebanner:podpower",
            "profilebanner:steadyweek"
        ])
        #expect(rewards.profileRewards.allSatisfy { !rewards.isHealthDerived($0) }, "today's items come from growth, not Health")
    }

    // MARK: Private to the owner

    @Test("Milo's growth frames and banners never leave the device; the owner keeps wearing them; the server-verified ones do leave")
    func growthItemsStayPrivate() async throws {
        let growth = ProfileCosmetics(frameID: "profileframe:leaf", bannerID: "profilebanner:meadow")
        #expect(rewards.shareable(growth, sharedAchievements: []).isEmpty)
        let verified = ProfileCosmetics(frameID: "profileframe:finisher", bannerID: "profilebanner:steadyweek")
        #expect(rewards.shareable(verified, sharedAchievements: []) == verified)
        #expect(rewards.shareable(
            ProfileCosmetics(frameID: "profileframe:leaf", bannerID: "profilebanner:podpower"),
            sharedAchievements: []
        )
            == ProfileCosmetics(frameID: nil, bannerID: "profilebanner:podpower"))

        let me = UserID()
        let profile = UserProfile(id: me, handle: "ana", displayName: "Ana")
        let server = InMemoryProfileRepository(profiles: [profile])
        let local = Box<ProfileCosmetics?>(nil)
        let owned = Box<Set<String>>(["profileframe:leaf", "profilebanner:meadow"])
        let repo = ShareableLookProfileRepository(
            wrapping: server, rewards: rewards, sharedAchievements: { _ in [] }, loadLocalLook: { _ in nil }, saveLocalLook: { _, _ in },
            ownedRewardIDs: { _ in await owned.value }, loadLocalCosmetics: { _ in await local.value },
            saveLocalCosmetics: { _, value in await local.set(value) }
        )
        var wearing = profile
        wearing.cosmetics = growth
        try await repo.update(wearing)
        let onServer = try await server.profile(for: me)
        #expect(onServer.equippedFrameID == nil && onServer.equippedBannerID == nil, "nothing private is sent")
        #expect(try await repo.profile(for: me).cosmetics == growth, "the owner still sees their own choice")
    }

    // MARK: Health-derived

    @Test("A frame from a private Health-derived achievement is held back until the achievement is shared")
    func healthDerived() {
        let catalog = withHealthFrame
        let worn = ProfileCosmetics(frameID: "profileframe:steps", bannerID: "profilebanner:podpower")
        let held = catalog.shareable(worn, sharedAchievements: [])
        #expect(held.frameID == nil && held.bannerID == "profilebanner:podpower")
        #expect(catalog.shareable(worn, sharedAchievements: [.roadRunner]) == worn)
        #expect(catalog.shareable(worn, sharedAchievements: [.theLongWay]).frameID == nil, "another achievement does not publish it")
    }

    @Test("The server copy omits it while the owner still sees it; sharing then publishes it; unowned never leaves")
    func repository() async throws {
        let catalog = withHealthFrame
        let me = UserID()
        let profile = UserProfile(id: me, handle: "ana", displayName: "Ana")
        let server = InMemoryProfileRepository(profiles: [profile])
        let local = Box<ProfileCosmetics?>(nil)
        let shared = Box<Set<AchievementID>>([])
        let owned = Box<Set<String>>(["profileframe:steps", "profilebanner:podpower"])
        let repo = ShareableLookProfileRepository(
            wrapping: server,
            rewards: catalog,
            sharedAchievements: { _ in await shared.value },
            loadLocalLook: { _ in nil },
            saveLocalLook: { _, _ in },
            ownedRewardIDs: { _ in await owned.value },
            loadLocalCosmetics: { _ in await local.value },
            saveLocalCosmetics: { _, value in await local.set(value) }
        )
        var wearing = profile
        wearing.cosmetics = ProfileCosmetics(frameID: "profileframe:steps", bannerID: "profilebanner:podpower")
        try await repo.update(wearing)

        let onServer = try await server.profile(for: me)
        #expect(onServer.equippedFrameID == nil && onServer.equippedBannerID == "profilebanner:podpower")
        let seenByOwner = try await repo.profile(for: me)
        #expect(seenByOwner.equippedFrameID == "profileframe:steps", "the owner still sees their own frame")

        await shared.set([.roadRunner])
        try await repo.update(repo.profile(for: me))
        #expect(try await server.profile(for: me).equippedFrameID == "profileframe:steps")

        // Ownership is checked before anything is sent.
        var greedy = seenByOwner
        greedy.cosmetics = ProfileCosmetics(frameID: "profileframe:bloom", bannerID: "profilebanner:grove")
        try await repo.update(greedy)
        #expect(try await server.profile(for: me).cosmetics.isEmpty, "unowned items are not sent")
        #expect(try await repo.profile(for: me).cosmetics.isEmpty)
    }

    @Test("Equipping persists across a relaunch, unequip persists as none, and lost ownership clears it")
    func persistsAndClears() async throws {
        let me = UserID()
        let profile = UserProfile(id: me, handle: "ana", displayName: "Ana")
        let server = InMemoryProfileRepository(profiles: [profile])
        let local = Box<ProfileCosmetics?>(nil)
        let owned = Box<Set<String>>(["profileframe:leaf"])
        func make() -> ShareableLookProfileRepository {
            ShareableLookProfileRepository(
                wrapping: server,
                sharedAchievements: { _ in [] },
                loadLocalLook: { _ in nil },
                saveLocalLook: { _, _ in },
                ownedRewardIDs: { _ in await owned.value },
                loadLocalCosmetics: { _ in await local.value },
                saveLocalCosmetics: { _, value in await local.set(value) }
            )
        }
        var wearing = profile
        wearing.equippedFrameID = "profileframe:leaf"
        try await make().update(wearing)
        #expect(try await make().profile(for: me).equippedFrameID == "profileframe:leaf", "a new repository (relaunch) wears it")

        await owned.set([])
        #expect(try await make().profile(for: me).equippedFrameID == nil, "ownership removed")
        await owned.set(["profileframe:leaf"])

        var off = try await make().profile(for: me)
        off.cosmetics = .none
        try await make().update(off)
        #expect(try await make().profile(for: me).cosmetics.isEmpty)
        #expect(try await server.profile(for: me).cosmetics.isEmpty)
    }

    @Test("An empty inventory that is not known to be complete never erases what the server shows the person wearing")
    func unknownInventoryDoesNotErase() async throws {
        let me = UserID()
        var worn = UserProfile(id: me, handle: "ana", displayName: "Ana")
        worn.equippedBannerID = "profilebanner:podpower"
        let server = InMemoryProfileRepository(profiles: [worn])
        let complete = Flag()
        let repo = ShareableLookProfileRepository(
            wrapping: server,
            sharedAchievements: { _ in [] },
            loadLocalLook: { _ in nil },
            saveLocalLook: { _, _ in },
            ownedRewardIDs: { _ in [] }, // a new device: nothing known yet
            loadLocalCosmetics: { _ in nil },
            saveLocalCosmetics: { _, _ in },
            inventoryIsComplete: { _ in complete.value }
        )
        // An ordinary edit (a new display name) on the new device carries the worn frame along unchanged.
        var edited = try await server.profile(for: me)
        edited.displayName = "Ana B"
        try await repo.update(edited)
        #expect(try await server.profile(for: me).equippedBannerID == "profilebanner:podpower")
        // Once the inventory is known complete and the item really is not owned, the clear goes through.
        complete.value = true
        try await repo.update(edited)
        #expect(try await server.profile(for: me).equippedBannerID == nil)
    }

    @Test("Another person's profile is returned as the server sent it, never filled in from this device")
    func otherPeople() async throws {
        let me = UserID(), them = UserID()
        var theirs = UserProfile(id: them, handle: "bo", displayName: "Bo")
        theirs.equippedFrameID = "profileframe:bloom"
        let server = InMemoryProfileRepository(profiles: [UserProfile(id: me, handle: "ana", displayName: "Ana"), theirs])
        let repo = ShareableLookProfileRepository(
            wrapping: server,
            sharedAchievements: { _ in [] },
            loadLocalLook: { _ in nil },
            saveLocalLook: { _, _ in },
            ownedRewardIDs: { _ in [] },
            loadLocalCosmetics: { _ in ProfileCosmetics(frameID: "profileframe:leaf") },
            saveLocalCosmetics: { _, _ in }
        )
        // The device copy belongs to the owner only: for someone else the server's value (even when owned elsewhere) stands.
        let fetched = try await repo.profile(for: them)
        #expect(fetched.equippedFrameID == "profileframe:bloom")
        #expect(fetched.equippedFrameID != "profileframe:leaf", "this device's own choice never shows on someone else")
    }

    @Test("A friend row picks up the frame and banner from a profile the server returned")
    func friendWearsProfile() {
        var profile = UserProfile(handle: "bo", displayName: "Bo")
        profile.cosmetics = ProfileCosmetics(frameID: "profileframe:leaf", bannerID: "profilebanner:grove")
        let friend = FriendProfile(id: profile.id, handle: "bo", displayName: "Bo").wearing(profile)
        #expect(friend.equippedFrameID == "profileframe:leaf" && friend.equippedBannerID == "profilebanner:grove")
        let plain = FriendProfile(id: profile.id, handle: "bo", displayName: "Bo").wearing(UserProfile(handle: "bo", displayName: "Bo"))
        #expect(plain.equippedFrameID == nil && plain.equippedBannerID == nil, "absent data falls back to plain")
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

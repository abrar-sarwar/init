import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import Testing

@Suite("Profile frames and banners in the app")
@MainActor
struct ProfileRewardsTests {
    private let now = DevelopmentFixtures.referenceDate

    private func makeDependencies() -> AppDependencies {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.rewardInventory = InMemoryRewardInventoryStore()
        return deps
    }

    /// Owns the leaf frame and the meadow banner (growth stages 3 and 4).
    private func ownedDependencies() async -> AppDependencies {
        let deps = makeDependencies()
        _ = await deps.rewardGrants.grant([.growthStage(4)], for: deps.currentUserID, now: now)
        return deps
    }

    private func entry(_ model: ProfileRewardsViewModel, _ id: String) throws -> ProfileRewardsViewModel.Entry {
        try #require(model.entries.first { $0.id == id })
    }

    @Test("Preview, wear, relaunch, take off: frame and banner persist on the profile")
    func equipAndPersist() async throws {
        let deps = await ownedDependencies()
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        #expect(model.worn.isEmpty)

        try model.preview(entry(model, "profileframe:leaf"))
        #expect(model.shown.frameID == "profileframe:leaf", "the preview shows it before it is worn")
        #expect(model.worn.isEmpty, "previewing wears nothing")
        #expect(model.canWear && !model.canTakeOff)
        await model.wear()
        #expect(model.worn.frameID == "profileframe:leaf")
        try model.preview(entry(model, "profilebanner:meadow"))
        await model.wear()
        #expect(model.worn == ProfileCosmetics(frameID: "profileframe:leaf", bannerID: "profilebanner:meadow"))

        // A relaunch is a new view model over the same stores.
        let relaunched = ProfileRewardsViewModel(dependencies: deps)
        await relaunched.load()
        #expect(relaunched.worn == model.worn)
        let stored = try await deps.profiles.profile(for: deps.currentUserID)
        #expect(stored.equippedFrameID == "profileframe:leaf" && stored.equippedBannerID == "profilebanner:meadow")
        #expect(try relaunched.entry(for: "profileframe:leaf").isWorn)

        // Take the frame off; the banner stays.
        try relaunched.preview(entry(relaunched, "profileframe:leaf"))
        #expect(relaunched.canTakeOff && !relaunched.canWear)
        await relaunched.takeOff()
        #expect(relaunched.worn == ProfileCosmetics(bannerID: "profilebanner:meadow"))
        let afterOff = try await deps.profiles.profile(for: deps.currentUserID)
        #expect(afterOff.equippedFrameID == nil && afterOff.equippedBannerID == "profilebanner:meadow")
    }

    @Test("A locked item can be previewed with its requirement but never worn")
    func lockedIsNotWearable() async throws {
        let deps = await ownedDependencies()
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        let grove = try entry(model, "profilebanner:grove")
        #expect(!grove.isOwned)
        model.preview(grove)
        #expect(model.shown.bannerID == "profilebanner:grove", "locked items can be looked at")
        #expect(model.notice?.contains("Help Milo grow to Grove") == true && model.notice?.contains("locked") == true)
        #expect(!model.canWear)
        await model.wear()
        #expect(model.worn.isEmpty)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).cosmetics.isEmpty)
        model.stopPreviewing()
        #expect(model.shown.isEmpty)
    }

    @Test("A choice that is no longer owned is hidden when read back; the clear is stored only when the inventory is known complete")
    func lostOwnershipClears() async throws {
        var deps = await ownedDependencies()
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        try model.preview(entry(model, "profileframe:leaf"))
        await model.wear()
        #expect(model.worn.frameID == "profileframe:leaf")

        // A new device or an outage: the inventory is empty and not known to be complete. It is not drawn, but nothing is
        // erased for everyone else.
        deps.rewardInventory = InMemoryRewardInventoryStore()
        deps.rewardInventoryTrust = RewardInventoryTrust()
        let unknown = ProfileRewardsViewModel(dependencies: deps)
        await unknown.load()
        #expect(unknown.worn.isEmpty, "not shown as worn on this device")
        #expect(
            try await deps.profiles.profile(for: deps.currentUserID).cosmetics.frameID == "profileframe:leaf",
            "the server still shows the frame the person wears"
        )

        // After a reconcile that left nothing ungranted, the inventory is trusted: ownership really went away.
        deps.rewardInventoryTrust.markComplete(for: deps.currentUserID)
        let after = ProfileRewardsViewModel(dependencies: deps)
        await after.load()
        #expect(after.worn.isEmpty)
        #expect(try await deps.profiles.profile(for: deps.currentUserID).cosmetics.isEmpty)

        // The profile screen's own view of the profile applies the same rule.
        var withStale = try await deps.profiles.profile(for: deps.currentUserID)
        withStale.equippedFrameID = "profileframe:leaf"
        try await deps.profiles.update(withStale)
        let screen = ProfileViewModel(dependencies: deps)
        await screen.load()
        guard case let .loaded(content) = screen.state else {
            Issue.record("profile did not load")
            return
        }
        #expect(content.profile.equippedFrameID == nil, "the profile screen does not draw what is not owned")
    }

    @Test("The wardrobe's Profile section and the profile sheet are one model: same entries, same state")
    func sharedModel() async throws {
        let deps = await ownedDependencies()
        let wardrobe = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await wardrobe.load()
        let sheet = ProfileRewardsViewModel(dependencies: deps)
        await sheet.load()
        #expect(wardrobe.profileEntries == sheet.entries, "one list, not two")
        #expect(wardrobe.profileEntries.map(\.id) == deps.rewardCatalog.profileRewards.map(\.id))

        // Wear from the wardrobe's model; the sheet sees it after loading.
        try wardrobe.profileRewards.preview(#require(wardrobe.profileEntries.first { $0.id == "profileframe:leaf" }))
        await wardrobe.profileRewards.wear()
        await sheet.load()
        #expect(sheet.worn.frameID == "profileframe:leaf")
        #expect(wardrobe.profileEntries == sheet.entries)
    }

    @Test("New stays correct: owned and unopened is New, wearing or leaving opens it, wardrobe items are unaffected")
    func newIndicator() async throws {
        let deps = await ownedDependencies()
        let wardrobe = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await wardrobe.load()
        let new = wardrobe.profileEntries.filter(\.isNew).map(\.id).sorted()
        #expect(new == ["profilebanner:meadow", "profileframe:leaf"], "owned and unopened")
        #expect(wardrobe.profileEntries.filter { !$0.isOwned }.allSatisfy { !$0.isNew }, "a locked item is never New")
        let before = wardrobe.newCount
        #expect(before >= 2)

        // Wearing the frame opens it at once.
        try wardrobe.profileRewards.preview(#require(wardrobe.profileEntries.first { $0.id == "profileframe:leaf" }))
        await wardrobe.profileRewards.wear()
        #expect(wardrobe.profileEntries.first { $0.id == "profileframe:leaf" }?.isNew == false)
        #expect(wardrobe.newCount == before - 1)

        // Leaving the Profile section opens the rest, in the shared inventory too.
        await wardrobe.markViewed(slot: nil)
        #expect(wardrobe.profileEntries.allSatisfy { !$0.isNew })
        let remaining = await deps.rewardGrants.newRewardIDs(for: deps.currentUserID)
        #expect(remaining.isDisjoint(with: Set(deps.rewardCatalog.profileRewards.map(\.id))))
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).contains("profileframe:leaf"), "viewing never removes ownership")
    }

    @Test("Every frame and banner in the standard catalog is something the design system draws; unknown ids are not")
    func catalogIsDrawable() {
        for reward in RewardCatalog.standard.rewards(for: .profileFrame) {
            #expect(ProfileFrameStyle(rewardID: reward.id) != nil, "\(reward.id) has no frame art")
        }
        for reward in RewardCatalog.standard.rewards(for: .profileBanner) {
            #expect(ProfileBannerStyle(rewardID: reward.id) != nil, "\(reward.id) has no banner art")
        }
        #expect(ProfileFrameStyle(rewardID: "profileframe:retired") == nil && ProfileBannerStyle(rewardID: nil) == nil)
        #expect(ProfileFrameStyle(rewardID: "profilebanner:meadow") == nil, "a banner id is not a frame")
    }
}

private extension ProfileRewardsViewModel {
    func entry(for id: String) throws -> Entry {
        try #require(entries.first { $0.id == id })
    }
}

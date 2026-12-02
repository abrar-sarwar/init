import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

/// Profile store whose reads can fail (an outage) and which records every write, so a test can prove that nothing was
/// written from an incomplete inventory.
private actor FlakyProfiles: ProfileRepository {
    private var stored: UserProfile
    private(set) var updates: [UserProfile] = []
    var isDown = false

    init(_ profile: UserProfile) {
        stored = profile
    }

    func setDown(_ down: Bool) {
        isDown = down
    }

    func profile(for userID: UserID) async throws -> UserProfile {
        if isDown {
            throw URLError(.notConnectedToInternet)
        }
        return stored
    }

    func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        if isDown {
            throw URLError(.notConnectedToInternet)
        }
        return [stored]
    }

    func update(_ profile: UserProfile) async throws {
        updates.append(profile)
        stored = profile
    }

    func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        true
    }
}

/// The owner's equipped frame and banner come back from the server on a new device (docs/E2E_FLOW_VERIFICATION.md,
/// observation about a second device), without ever writing a clearing from an inventory that is not complete.
@Suite("Frames and banners on a second device")
@MainActor
struct ProfileRewardsSecondDeviceTests {
    private let banner = "profilebanner:steadyweek"

    /// A fresh install: no local inventory, not known complete, a profile on the server that wears the circle banner.
    private func newDevice(wearing cosmetics: ProfileCosmetics) async throws -> (AppDependencies, FlakyProfiles) {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.rewardInventory = InMemoryRewardInventoryStore()
        deps.rewardInventoryTrust = RewardInventoryTrust()
        var profile = try await deps.profiles.profile(for: deps.currentUserID)
        profile.cosmetics = cosmetics
        let profiles = FlakyProfiles(profile)
        deps.profiles = profiles
        return (deps, profiles)
    }

    @Test("New device: the banner the server holds is shown and owned, and nothing is written")
    func newDeviceShowsServerBanner() async throws {
        let (deps, profiles) = try await newDevice(wearing: ProfileCosmetics(frameID: nil, bannerID: banner))
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        #expect(model.worn.bannerID == banner, "the owner sees the banner they equipped on another device")
        let entry = try #require(model.entries.first { $0.id == banner })
        #expect(entry.isOwned && entry.isWorn)
        #expect(await profiles.updates.isEmpty, "no clearing is written from an incomplete inventory")

        let screen = ProfileViewModel(dependencies: deps)
        await screen.load()
        guard case let .loaded(content) = screen.state else {
            Issue.record("profile did not load")
            return
        }
        #expect(content.profile.equippedBannerID == banner, "the profile screen draws it too")
    }

    @Test("Outage, then reconcile: nothing is cleared while the server is unreachable, and the banner returns when it is back")
    func outageThenReconcile() async throws {
        let (deps, profiles) = try await newDevice(wearing: ProfileCosmetics(frameID: nil, bannerID: banner))
        await profiles.setDown(true)
        let during = ProfileRewardsViewModel(dependencies: deps)
        await during.load()
        #expect(during.worn.isEmpty, "nothing is known during the outage")
        #expect(await profiles.updates.isEmpty, "an outage never writes")

        await profiles.setDown(false)
        await during.load()
        #expect(during.worn.bannerID == banner, "after the reconcile the server's choice is shown again")
        #expect(await profiles.updates.isEmpty)
        let stored = try await profiles.profile(for: deps.currentUserID)
        #expect(stored.cosmetics.bannerID == banner, "the server's copy was never touched")
    }

    @Test("Taking off another item on the new device keeps the server-held banner")
    func takingOffTheFrameKeepsTheBanner() async throws {
        // Both worn: the leaf frame (growth, device-only: not known here) is not shown; the banner is.
        let (deps, profiles) = try await newDevice(wearing: ProfileCosmetics(frameID: nil, bannerID: banner))
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        let entry = try #require(model.entries.first { $0.id == banner })
        model.preview(entry)
        await model.takeOff()
        #expect(model.worn.isEmpty, "the person chose to take it off")
        #expect(try await profiles.profile(for: deps.currentUserID).cosmetics.isEmpty)
    }

    @Test("Items only this device can vouch for (Milo's growth) are still not shown on a device that does not own them")
    func growthItemsStayDeviceOnly() async throws {
        let (deps, profiles) = try await newDevice(wearing: ProfileCosmetics(frameID: "profileframe:leaf", bannerID: banner))
        let model = ProfileRewardsViewModel(dependencies: deps)
        await model.load()
        #expect(model.worn.frameID == nil)
        #expect(model.worn.bannerID == banner)
        #expect(await profiles.updates.isEmpty, "the stored choice is not erased on an incomplete inventory")
    }
}

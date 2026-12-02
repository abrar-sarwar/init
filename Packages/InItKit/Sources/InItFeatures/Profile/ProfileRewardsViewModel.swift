import Foundation
import InItCore
import Observation

/// Profile frames and banners: what is owned, what is worn, what is being previewed. One model behind both the
/// wardrobe's Profile section and the profile screen's "Frames & banners" sheet, so there is a single list, a
/// single "New" state and a single place that stores the choice.
///
/// Wearing is checked against the person's reward inventory here (and again by the profile repository and the
/// server). Unequip is `nil`. A choice that is no longer owned is cleared when read back.
@MainActor
@Observable
public final class ProfileRewardsViewModel {
    /// A frame or banner: collected here, owned or not.
    public struct Entry: Identifiable, Sendable, Hashable {
        public let reward: RewardDefinition
        public let isOwned: Bool
        public var isNew = false
        public let isWorn: Bool
        public var id: String {
            reward.id
        }

        /// "Others can see this one" (verified by the server) or "Only you see this one" (Milo's growth, kept on the device).
        public var audienceLabel: String {
            reward.audienceLabel ?? ""
        }
    }

    public private(set) var profile: UserProfile?
    public private(set) var worn = ProfileCosmetics.none
    public private(set) var previewed: RewardDefinition?
    public private(set) var notice: String?
    public private(set) var isLoaded = false
    public private(set) var isSaving = false
    /// Reward ids owned and not yet opened (frames and banners only).
    public private(set) var newRewardIDs: Set<String> = []
    private var ownedRewardIDs: Set<String> = []
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var catalog: RewardCatalog {
        dependencies.rewardCatalog
    }

    private var profileRewardIDs: Set<String> {
        Set(catalog.profileRewards.map(\.id))
    }

    public func load() async {
        let user = dependencies.currentUserID
        let grants = dependencies.rewardGrants
        await grants.adoptLegacyOwnership(for: user, now: dependencies.dateProvider.now())
        let stored = try? await dependencies.profiles.profile(for: user)
        // What the server holds as worn and can verify is owned (the server checked it when it was equipped), whatever this
        // device's inventory knows: a second device or a fresh install shows it, and it is never cleared from here.
        ownedRewardIDs = await grants.owned(for: user).union(catalog.serverConfirmed(stored?.cosmetics ?? .none))
        newRewardIDs = await grants.newRewardIDs(for: user).intersection(profileRewardIDs)
        profile = stored
        let valid = catalog.sanitized(stored?.cosmetics ?? .none, owned: ownedRewardIDs)
        worn = valid
        isLoaded = true
        if var stored, stored.cosmetics != valid {
            // What is shown is always checked against what this device holds. What is stored for everyone else to see is
            // only cleared when that inventory is KNOWN complete: on a new device, or after an outage, it is empty and
            // would erase items the person really owns. A circle reward is verified by the server and never cleared here.
            let cleared = [stored.cosmetics.frameID, stored.cosmetics.bannerID].compactMap { $0 }
                .filter { $0 != valid.frameID && $0 != valid.bannerID }
            let circleSourced = cleared.contains { id in
                guard let reward = catalog.profileRewards.first(where: { $0.id == id }) else { return false }
                if case .circleAchievement = reward.source {
                    return true
                }
                return false
            }
            let trusted = dependencies.rewardInventoryTrust.isComplete(for: user) && !circleSourced
            stored.cosmetics = valid
            profile = stored
            if trusted {
                try? await dependencies.profiles.update(stored)
            }
        }
    }

    /// Every frame and banner in catalog order, or one kind of them.
    public var entries: [Entry] {
        catalog.profileRewards.map(entry)
    }

    public func entries(of kind: RewardKind) -> [Entry] {
        catalog.rewards(for: kind).map(entry)
    }

    private func entry(_ reward: RewardDefinition) -> Entry {
        Entry(
            reward: reward,
            isOwned: ownedRewardIDs.contains(reward.id),
            isNew: newRewardIDs.contains(reward.id),
            isWorn: worn.frameID == reward.id || worn.bannerID == reward.id
        )
    }

    /// How many owned items are still waiting to be opened.
    public var newCount: Int {
        newRewardIDs.count
    }

    // MARK: Preview

    /// What the preview draws: what is worn, with the previewed item (owned or locked) on top of its own kind.
    public var shown: ProfileCosmetics {
        var result = worn
        switch previewed?.kind {
        case .profileFrame: result.frameID = previewed?.id
        case .profileBanner: result.bannerID = previewed?.id
        default: break
        }
        return result
    }

    public func preview(_ entry: Entry) {
        if previewed?.id == entry.id {
            previewed = nil
            notice = nil
            return
        }
        previewed = entry.reward
        if entry.isOwned {
            notice = (entry.isWorn ? "You're wearing this." : entry.reward.previewCopy) + " " + entry.audienceLabel + "."
        } else {
            notice = "\(entry.reward.name) is locked. \(entry.reward.requirement) \(entry.audienceLabel). Earned, never bought. You can look, not wear it yet."
        }
    }

    public func stopPreviewing() {
        previewed = nil
        notice = nil
    }

    /// Wear the previewed item: allowed only when it is owned and not already worn.
    public var canWear: Bool {
        guard let previewed, !isSaving else { return false }
        return ownedRewardIDs.contains(previewed.id) && !isWorn(previewed)
    }

    /// Take the previewed item off: allowed only when it is the one worn.
    public var canTakeOff: Bool {
        guard let previewed, !isSaving else { return false }
        return isWorn(previewed)
    }

    private func isWorn(_ reward: RewardDefinition) -> Bool {
        worn.frameID == reward.id || worn.bannerID == reward.id
    }

    // MARK: Wear and take off

    public func wear() async {
        guard let previewed, canWear else { return }
        var proposed = worn
        switch previewed.kind {
        case .profileFrame: proposed.frameID = previewed.id
        case .profileBanner: proposed.bannerID = previewed.id
        case .wardrobe: return
        }
        if await store(proposed) {
            await markSeen([previewed.id])
            notice = "Wearing \(previewed.name)."
        }
    }

    public func takeOff() async {
        guard let previewed, canTakeOff else { return }
        var proposed = worn
        if proposed.frameID == previewed.id {
            proposed.frameID = nil
        }
        if proposed.bannerID == previewed.id {
            proposed.bannerID = nil
        }
        if await store(proposed) {
            notice = "Took off \(previewed.name)."
        }
    }

    /// Saves what is worn on the profile, sanitised against the inventory. Returns whether it was stored.
    private func store(_ proposed: ProfileCosmetics) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let valid = catalog.sanitized(proposed, owned: ownedRewardIDs)
        guard var latest = try? await dependencies.profiles.profile(for: dependencies.currentUserID) else {
            notice = "Couldn't save that. Try again in a moment."
            return false
        }
        latest.cosmetics = valid
        do {
            try await dependencies.profiles.update(latest)
        } catch {
            notice = "Couldn't save that. Try again in a moment."
            return false
        }
        profile = latest
        worn = valid
        return true
    }

    // MARK: New

    /// The person looked at these: they are no longer New. Called when the sheet or the Profile section is left.
    public func markViewed() async {
        await markSeen(newRewardIDs)
    }

    private func markSeen(_ ids: Set<String>) async {
        let ids = ids.intersection(newRewardIDs)
        guard !ids.isEmpty else { return }
        newRewardIDs.subtract(ids)
        await dependencies.rewardGrants.markSeen(ids, for: dependencies.currentUserID, now: dependencies.dateProvider.now())
    }
}

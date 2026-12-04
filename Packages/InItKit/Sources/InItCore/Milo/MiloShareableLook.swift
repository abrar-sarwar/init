import Foundation

public extension CosmeticCatalog {
    /// Whether wearing `item` would show something derived from Health: a piece whose source achievement is
    /// health-derived (a step, distance, workout or stair milestone).
    func isHealthDerived(_ item: CosmeticItem) -> Bool {
        guard case let .achievement(id) = item.unlock else { return false }
        return AchievementCatalog.definition(id)?.healthDerived ?? false
    }

    /// The look another person may see. A piece earned from a Health-derived achievement is only shown while
    /// the person has chosen to share that achievement (`sharedAchievements`: those whose visibility is not
    /// private). Anything else stays in the owner's own wardrobe on this device.
    func shareable(_ appearance: MiloAppearance, sharedAchievements: Set<AchievementID>) -> MiloAppearance {
        var result = appearance
        for slot in CosmeticSlot.allCases {
            guard let item = item(slot, appearance[slot]), !item.isDefault, isHealthDerived(item),
                  case let .achievement(id) = item.unlock, !sharedAchievements.contains(id) else { continue }
            result[slot] = slot.defaultID
        }
        return result
    }

    /// Whether `appearance` wears anything that `shareable` would hold back unless it is shared.
    func wearsHealthDerivedItem(_ appearance: MiloAppearance) -> Bool {
        CosmeticSlot.allCases.contains { slot in
            item(slot, appearance[slot]).map { !$0.isDefault && isHealthDerived($0) } ?? false
        }
    }
}

/// Wraps the profile store so the look that leaves the device never shows a private, Health-derived piece.
///
/// The owner keeps the full look in a local copy and still sees it; the server and everyone else get
/// `CosmeticCatalog.shareable`. Every write goes through here, so changing an achievement's visibility and
/// saving the profile again is enough to publish or withdraw the piece.
public actor ShareableLookProfileRepository: ProfileRepository {
    private let inner: any ProfileRepository
    private let catalog: CosmeticCatalog
    private let sharedAchievements: @Sendable (UserID) async -> Set<AchievementID>
    private let loadLocalLook: @Sendable (UserID) async -> MiloAppearance?
    private let saveLocalLook: @Sendable (UserID, MiloAppearance) async -> Void
    private let rewards: RewardCatalog
    private let ownedRewardIDs: (@Sendable (UserID) async -> Set<String>)?
    private let loadLocalCosmetics: (@Sendable (UserID) async -> ProfileCosmetics?)?
    private let saveLocalCosmetics: (@Sendable (UserID, ProfileCosmetics) async -> Void)?
    private let inventoryIsComplete: (@Sendable (UserID) -> Bool)?
    private let loadLocalPictures: (@Sendable (UserID) async -> LocalProfilePictures?)?
    private let saveLocalPictures: (@Sendable (UserID, LocalProfilePictures) async -> Void)?

    /// - Parameters:
    ///   - ownedRewardIDs: the reward ids the person owns. When given, a frame or banner that is not owned is never
    ///     sent (the server checks again) and one no longer owned is cleared when read back.
    ///   - loadLocalCosmetics/saveLocalCosmetics: the owner's full frame and banner, kept on the device like the look.
    ///   - inventoryIsComplete: whether this device's inventory is known to be complete for the person (a reward reconcile
    ///     succeeded this session). While it is not, the inventory proves nothing about what is owned, so a profile
    ///     update never erases the worn frame or banner on its account (the server still checks ownership). `nil`: always
    ///     treated as complete.
    ///   - loadLocalPictures/saveLocalPictures: the owner's photo and banner on this device. A picture that is not an
    ///     https URL (a file on this device) is never sent; this copy shows it to the owner. `nil`: such a picture is
    ///     still not sent, and the owner sees none after reading the profile back.
    public init(
        wrapping inner: any ProfileRepository,
        catalog: CosmeticCatalog = .standard,
        rewards: RewardCatalog = .standard,
        sharedAchievements: @escaping @Sendable (UserID) async -> Set<AchievementID>,
        loadLocalLook: @escaping @Sendable (UserID) async -> MiloAppearance?,
        saveLocalLook: @escaping @Sendable (UserID, MiloAppearance) async -> Void,
        ownedRewardIDs: (@Sendable (UserID) async -> Set<String>)? = nil,
        loadLocalCosmetics: (@Sendable (UserID) async -> ProfileCosmetics?)? = nil,
        saveLocalCosmetics: (@Sendable (UserID, ProfileCosmetics) async -> Void)? = nil,
        inventoryIsComplete: (@Sendable (UserID) -> Bool)? = nil,
        loadLocalPictures: (@Sendable (UserID) async -> LocalProfilePictures?)? = nil,
        saveLocalPictures: (@Sendable (UserID, LocalProfilePictures) async -> Void)? = nil
    ) {
        self.loadLocalPictures = loadLocalPictures
        self.saveLocalPictures = saveLocalPictures
        self.inventoryIsComplete = inventoryIsComplete
        self.inner = inner
        self.catalog = catalog
        self.rewards = rewards
        self.sharedAchievements = sharedAchievements
        self.loadLocalLook = loadLocalLook
        self.saveLocalLook = saveLocalLook
        self.ownedRewardIDs = ownedRewardIDs
        self.loadLocalCosmetics = loadLocalCosmetics
        self.saveLocalCosmetics = saveLocalCosmetics
    }

    public func profile(for userID: UserID) async throws -> UserProfile {
        try await restoringLocalLook(inner.profile(for: userID))
    }

    public func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        var result: [UserProfile] = []
        for profile in try await inner.profiles(for: userIDs) {
            await result.append(restoringLocalLook(profile))
        }
        return result
    }

    public func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        try await inner.isHandleAvailable(handle, excluding: userID)
    }

    public func update(_ profile: UserProfile) async throws {
        var outgoing = profile
        let shared = await sharedAchievements(profile.id)
        if let appearance = profile.miloAppearance {
            outgoing.miloAppearance = catalog.shareable(appearance, sharedAchievements: shared)
            await saveLocalLook(profile.id, appearance)
        }
        // Frame and banner: only what the person owns, and nothing from a private Health-derived achievement leaves.
        var worn = profile.cosmetics
        if let ownedRewardIDs, inventoryIsComplete?(profile.id) ?? true {
            worn = await rewards.sanitized(worn, owned: ownedRewardIDs(profile.id))
        }
        outgoing.cosmetics = rewards.shareable(worn, sharedAchievements: shared)
        await saveLocalCosmetics?(profile.id, worn)
        // Pictures: only an https URL leaves the device; a file on this device stays in the local copy.
        outgoing.avatarURL = LocalProfilePictures.outgoing(profile.avatarURL)
        outgoing.bannerURL = LocalProfilePictures.outgoing(profile.bannerURL)
        await saveLocalPictures?(profile.id, LocalProfilePictures(avatarURL: profile.avatarURL, bannerURL: profile.bannerURL))
        try await inner.update(outgoing)
    }

    /// One picture: the owner's choice is kept on this device; only a shareable picture (https) goes to the server. A
    /// device file is never sent; it clears the server's picture only if the server still has one.
    public func setPicture(_ url: URL?, kind: MediaKind, for userID: UserID) async throws {
        guard kind == .avatar || kind == .banner else { throw MediaError.unsupported }
        if let saveLocalPictures {
            var local = await loadLocalPictures?(userID) ?? LocalProfilePictures()
            if kind == .avatar {
                local.avatarURL = url
            } else {
                local.bannerURL = url
            }
            await saveLocalPictures(userID, local)
        }
        let outgoing = LocalProfilePictures.outgoing(url)
        if outgoing == nil {
            let published = try await inner.profile(for: userID)
            guard (kind == .avatar ? published.avatarURL : published.bannerURL) != nil else { return }
        }
        try await inner.setPicture(outgoing, kind: kind, for: userID)
    }

    /// The owner's full look, but only while the server's copy is what that look publishes (so a change
    /// made on another device still wins).
    private func restoringLocalLook(_ profile: UserProfile) async -> UserProfile {
        var restored = profile
        let shared = await sharedAchievements(profile.id)
        if let local = await loadLocalLook(profile.id),
           catalog.shareable(local, sharedAchievements: shared) == profile.miloAppearance
           || catalog.shareable(local, sharedAchievements: []) == profile.miloAppearance {
            restored.miloAppearance = local
        }
        restored.cosmetics = await restoredCosmetics(for: profile, shared: shared)
        if let local = await loadLocalPictures?(profile.id) {
            restored.avatarURL = LocalProfilePictures.restored(local: local.avatarURL, published: profile.avatarURL)
            restored.bannerURL = LocalProfilePictures.restored(local: local.bannerURL, published: profile.bannerURL)
        }
        return restored
    }

    /// The owner's own frame and banner. The device copy wins while the server's copy is what it would publish, or
    /// is empty (the server only holds what it can confirm is owned); a change made on another device still wins.
    /// Anything no longer owned is cleared. Another person's profile is returned as the server sent it.
    private func restoredCosmetics(for profile: UserProfile, shared: Set<AchievementID>) async -> ProfileCosmetics {
        guard let loadLocalCosmetics, let local = await loadLocalCosmetics(profile.id) else { return profile.cosmetics }
        let published = profile.cosmetics
        guard published.isEmpty
            || rewards.shareable(local, sharedAchievements: shared) == published
            || rewards.shareable(local, sharedAchievements: []) == published else { return published }
        if let ownedRewardIDs {
            return await rewards.sanitized(local, owned: ownedRewardIDs(profile.id))
        }
        return local
    }
}

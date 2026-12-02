import Foundation

/// The profile frame and banner a person wears: reward ids of kind `profileframe` / `profilebanner`,
/// `nil` for none. Unequip is `nil`.
public struct ProfileCosmetics: Sendable, Hashable, Codable {
    public var frameID: String?
    public var bannerID: String?

    public static let none = ProfileCosmetics()

    public init(frameID: String? = nil, bannerID: String? = nil) {
        self.frameID = frameID
        self.bannerID = bannerID
    }

    public var isEmpty: Bool {
        frameID == nil && bannerID == nil
    }
}

public extension RewardCatalog {
    /// The frame definition for `id`, or `nil` when the id is absent, unknown or not a frame.
    func frame(_ id: String?) -> RewardDefinition? {
        id.flatMap { definition($0) }.flatMap { $0.kind == .profileFrame ? $0 : nil }
    }

    /// The banner definition for `id`, or `nil` when the id is absent, unknown or not a banner.
    func banner(_ id: String?) -> RewardDefinition? {
        id.flatMap { definition($0) }.flatMap { $0.kind == .profileBanner ? $0 : nil }
    }

    /// Whether wearing `reward` would show something derived from Health: a profile item whose source achievement
    /// is health-derived.
    func isHealthDerived(_ reward: RewardDefinition) -> Bool {
        guard case let .achievement(id) = reward.source else { return false }
        return AchievementCatalog.definition(id)?.healthDerived ?? false
    }

    /// `cosmetics` with every id that is unknown, of the wrong kind, or not in `owned` removed. Used before an
    /// equip is stored, and when a stored value is read back (so losing ownership clears it).
    func sanitized(_ cosmetics: ProfileCosmetics, owned: Set<String>) -> ProfileCosmetics {
        ProfileCosmetics(
            frameID: frame(cosmetics.frameID).flatMap { owned.contains($0.id) ? $0.id : nil },
            bannerID: banner(cosmetics.bannerID).flatMap { owned.contains($0.id) ? $0.id : nil }
        )
    }

    /// The owner's own view of what the server holds as worn. Items the server can verify (an achievement or a circle
    /// achievement) are in the server's inventory by the time it accepted them (`set_profile_cosmetics`), so the stored
    /// choice is shown on a new device or after an outage even though this device's inventory is empty or incomplete.
    /// Items only this device can vouch for (Milo's growth) still need the local inventory.
    func ownerVisible(_ cosmetics: ProfileCosmetics, owned: Set<String>) -> ProfileCosmetics {
        sanitized(cosmetics, owned: owned.union(serverConfirmed(cosmetics)))
    }

    /// The ids in `cosmetics` that are known, of the right kind and verifiable by the server.
    func serverConfirmed(_ cosmetics: ProfileCosmetics) -> Set<String> {
        var ids: Set<String> = []
        if let reward = frame(cosmetics.frameID), reward.isShownToOthers {
            ids.insert(reward.id)
        }
        if let reward = banner(cosmetics.bannerID), reward.isShownToOthers {
            ids.insert(reward.id)
        }
        return ids
    }

    /// What another person may see. Only what the server can verify leaves the device (`isShownToOthers`: Milo's growth
    /// items stay private to the owner). An item earned from a Health-derived achievement is only shown while the
    /// person shares that achievement (`sharedAchievements`: those whose visibility is not private); the owner
    /// keeps seeing it on their own device.
    func shareable(_ cosmetics: ProfileCosmetics, sharedAchievements: Set<AchievementID>) -> ProfileCosmetics {
        func allowed(_ reward: RewardDefinition?) -> Bool {
            guard let reward, reward.isShownToOthers else { return false }
            guard isHealthDerived(reward), case let .achievement(id) = reward.source else { return true }
            return sharedAchievements.contains(id)
        }
        return ProfileCosmetics(
            frameID: allowed(frame(cosmetics.frameID)) ? cosmetics.frameID : nil,
            bannerID: allowed(banner(cosmetics.bannerID)) ? cosmetics.bannerID : nil
        )
    }
}

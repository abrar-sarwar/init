import Foundation

/// "The First Leaf": Milo's signature leaf, given for finishing onboarding and claimed on a reveal.
///
/// New accounts start with Milo bare. Finishing onboarding records the achievement (the eligibility,
/// which survives skipping the tour); claiming it on the reveal grants the cosmetic and puts it on
/// Milo. Both steps are idempotent, so it unlocks exactly once however often the reveal is reached,
/// replayed or interrupted. People who had Milo's leaf before it was a reward keep it.
public enum FirstLeaf {
    /// The cosmetic it unlocks: a stable slot and id.
    public static let reward = CosmeticRef(.headLeaf, "firstLeaf")

    /// The reveal is waiting: eligible, and not yet claimed.
    public static func isPending(earned: [EarnedAchievement], owned: Set<CosmeticRef>) -> Bool {
        earned.contains { $0.achievementID == .firstLeaf } && !owned.contains(reward)
    }

    /// Someone who never went through the new onboarding (no record, no cosmetic) already had the
    /// leaf as part of Milo: they are given it, so nothing they had is lost.
    public static func needsGrandfathering(earned: [EarnedAchievement], owned: Set<CosmeticRef>) -> Bool {
        !earned.contains { $0.achievementID == .firstLeaf } && !owned.contains(reward)
    }

    public static let title = "The First Leaf"
    public static let detail = "Every great journey starts with a little growth."
    public static let miloLine = "You planted your first goals! Look what we've earned together!"
}

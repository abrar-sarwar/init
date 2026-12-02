import Foundation
import InItCore
import InItDesignSystem
import Observation

public extension MiloStyle {
    /// Bridges the stored appearance (domain) to what the mascot renderer draws.
    init(_ appearance: MiloAppearance) {
        self.init(
            colorID: appearance.colorID,
            outfitID: appearance.outfitID,
            accessoryID: appearance.accessoryID,
            hatID: appearance.hatID,
            shoesID: appearance.shoesID,
            backgroundID: appearance.backgroundID,
            decorationID: appearance.decorationID,
            expressionID: appearance.expressionID,
            headLeafID: appearance.headLeafID
        )
    }
}

/// The signed-in user's Milo, shared by every screen. Saved on the profile, so it survives relaunch
/// and (with a backend) follows the account.
@MainActor
@Observable
public final class MiloLookModel {
    public private(set) var appearance: MiloAppearance = .default
    private var profile: UserProfile?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var style: MiloStyle {
        MiloStyle(appearance)
    }

    public func load() async {
        await RewardCenter(dependencies: dependencies).carryOverLegacyWardrobe()
        profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
        appearance = await permitted(profile?.miloAppearance ?? .default)
        // A look saved before pieces earned from Health were held back may still be on the server; saving it
        // again through the profile store publishes only what is shared.
        if let profile, let stored = profile.miloAppearance, dependencies.cosmetics.wearsHealthDerivedItem(stored) {
            try? await dependencies.profiles.update(profile)
        }
    }

    /// The look with anything the user doesn't own (or that no longer fits together) removed. Applied
    /// on the way in and on the way out, so a stale or hand-edited profile can't wear a locked piece.
    private func permitted(_ appearance: MiloAppearance) async -> MiloAppearance {
        let userID = dependencies.currentUserID
        let owned = await dependencies.achievements.ownedCosmetics(for: userID)
        let earned = await Set(dependencies.achievements.earned(for: userID).map(\.achievementID))
        return dependencies.cosmetics.sanitized(
            appearance,
            owned: owned,
            earned: earned,
            now: dependencies.dateProvider.now(),
            calendar: dependencies.engine.calendar
        )
    }

    /// Returns false when the look could not be saved; the previous look stays.
    @discardableResult
    public func save(_ new: MiloAppearance) async -> Bool {
        // Always write onto the latest stored profile so a look never rides on a stale copy.
        guard var updated = try? await dependencies.profiles.profile(for: dependencies.currentUserID) else { return false }
        let clean = await permitted(new)
        updated.miloAppearance = clean
        do {
            try await dependencies.profiles.update(updated)
            profile = updated
            appearance = clean
            return true
        } catch {
            return false
        }
    }
}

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
            expressionID: appearance.expressionID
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
        profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
        appearance = profile?.miloAppearance ?? .default
    }

    /// Returns false when the look could not be saved; the previous look stays.
    @discardableResult
    public func save(_ new: MiloAppearance) async -> Bool {
        if profile == nil {
            profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
        }
        guard var updated = profile else { return false }
        updated.miloAppearance = new
        do {
            try await dependencies.profiles.update(updated)
            profile = updated
            appearance = new
            return true
        } catch {
            return false
        }
    }
}

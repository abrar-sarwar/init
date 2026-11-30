import Foundation

/// How a goal expects progress to arrive. Automatic tracking is always *in addition to*
/// manual check-ins, never a replacement, and requires explicit, purpose-specific permission.
public enum TrackingPreference: String, Sendable, Codable, CaseIterable {
    /// The user records progress themselves.
    case manual
    /// Device or integration data may be used when the user has authorized it.
    /// Falls back to manual check-ins when unavailable.
    case automaticWhenAuthorized
}

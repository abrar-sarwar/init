import Foundation

/// How a goal expects progress to arrive. Automatic tracking requires explicit, purpose-specific
/// permission. Whether manual check-ins are offered next to it is decided by `TrackingPolicy`:
/// measured sources (steps, distance, sleep) take none, occasion sources (workouts, gym visits)
/// keep a manual fallback. See ADR 0031.
public enum TrackingPreference: String, Sendable, Codable, CaseIterable {
    /// The user records progress themselves.
    case manual
    /// Device or integration data may be used when the user has authorized it.
    /// Falls back to manual check-ins when unavailable.
    case automaticWhenAuthorized
}

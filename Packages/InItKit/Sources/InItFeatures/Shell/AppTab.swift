import Foundation

/// The five root destinations. Order here is the order in the tab bar.
public enum AppTab: String, CaseIterable, Identifiable, Sendable, Hashable {
    case today
    case explore
    case milo
    case circles
    case profile

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .today: "Today"
        case .explore: "Explore"
        case .milo: "Milo"
        case .circles: "Circles"
        case .profile: "Profile"
        }
    }

    public var systemImage: String {
        switch self {
        case .today: "sun.max"
        case .explore: "safari"
        case .milo: "sparkles"
        case .circles: "person.3"
        case .profile: "person.crop.circle"
        }
    }

    /// Stable identifier for UI tests.
    public var accessibilityIdentifier: String {
        "screen.\(rawValue)"
    }
}

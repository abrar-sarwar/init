import Foundation

/// Who can see a goal and its progress.
public enum GoalVisibility: String, CaseIterable, Sendable, Codable {
    /// Only the owner. Always the default for sensitive categories.
    case `private`
    /// Members of circles the goal has been shared with.
    case circles
    /// Anyone on the platform (subject to moderation in later phases).
    case `public`

    /// Product rule: sensitive goals default to private; everything else defaults to private too,
    /// because sharing is an explicit, opt-in act. The split exists so a future "share by default
    /// for non-sensitive goals" setting can be introduced without touching call sites.
    public static func `default`(for category: GoalCategory) -> GoalVisibility {
        category.isSensitiveByDefault ? .private : .private
    }

    public var displayName: String {
        switch self {
        case .private: "Private"
        case .circles: "Circles"
        case .public: "Public"
        }
    }
}

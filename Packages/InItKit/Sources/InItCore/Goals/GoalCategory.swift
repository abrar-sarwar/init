import Foundation

/// The broad area of life a goal belongs to. InIt is deliberately not fitness-only.
public enum GoalCategory: String, CaseIterable, Sendable, Codable, Identifiable {
    case fitness
    case education
    case career
    case finance
    case hobby
    case creative
    case habitReduction
    case wellness
    case relationships
    case other

    public var id: String {
        rawValue
    }

    /// Human-readable name. Localization is deferred to a later phase.
    public var displayName: String {
        switch self {
        case .fitness: "Fitness"
        case .education: "Education"
        case .career: "Career"
        case .finance: "Finance"
        case .hobby: "Hobbies"
        case .creative: "Creative"
        case .habitReduction: "Habit reduction"
        case .wellness: "Wellness"
        case .relationships: "Relationships"
        case .other: "Other"
        }
    }

    /// SF Symbol name used by the presentation layer. Kept here so every surface agrees.
    public var symbolName: String {
        switch self {
        case .fitness: "figure.run"
        case .education: "book"
        case .career: "briefcase"
        case .finance: "banknote"
        case .hobby: "puzzlepiece"
        case .creative: "paintpalette"
        case .habitReduction: "leaf"
        case .wellness: "heart"
        case .relationships: "person.2"
        case .other: "star"
        }
    }

    /// Categories that commonly hold sensitive personal information. Goals in these categories
    /// default to private visibility (see `GoalVisibility.default(for:)`). The user can still
    /// choose to share them explicitly.
    public var isSensitiveByDefault: Bool {
        switch self {
        case .finance, .habitReduction, .wellness: true
        case .fitness, .education, .career, .hobby, .creative, .relationships, .other: false
        }
    }
}

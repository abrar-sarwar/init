import Foundation

/// A suggestion from Milo. Suggestions are advisory: Milo can propose, but only the user can
/// create or change goals, and nothing here can write progress. See docs/SECURITY.md.
public struct MiloSuggestion: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable, Codable {
        case encouragement
        case nudge
        case insight
        case goalIdea
    }

    public let id: UUID
    public let kind: Kind
    public let headline: String
    public let body: String
    /// The goal this relates to, if any.
    public let goalID: GoalID?

    public init(id: UUID = UUID(), kind: Kind, headline: String, body: String, goalID: GoalID? = nil) {
        self.id = id
        self.kind = kind
        self.headline = headline
        self.body = body
        self.goalID = goalID
    }
}

/// Milo's mood, driving the mascot's expression. Pure data so any renderer (placeholder, Rive) can use it.
public enum MiloMood: String, Sendable, CaseIterable, Codable {
    case happy
    case thinking
    case cheering
    case sleepy
}

/// Abstraction over whatever produces Milo's guidance (rules today, an AI provider later).
/// The return type is intentionally read-only: implementations cannot mutate goals or progress.
public protocol MiloGuidanceProviding: Sendable {
    func suggestions(for goals: [Goal], snapshots: [ProgressSnapshot]) async throws -> [MiloSuggestion]
    func mood(for snapshots: [ProgressSnapshot]) -> MiloMood
}

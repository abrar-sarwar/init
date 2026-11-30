import Foundation

/// Milo's look, chosen by the user. All options are free. Stored as ids so the catalog can grow.
public struct MiloAppearance: Sendable, Codable, Hashable {
    public var colorID: String
    public var outfitID: String
    public var accessoryID: String

    public init(colorID: String = "matcha", outfitID: String = "classic", accessoryID: String = "none") {
        self.colorID = colorID
        self.outfitID = outfitID
        self.accessoryID = accessoryID
    }

    public static let `default` = MiloAppearance()
}

/// A goal Milo suggests. Nothing is created until the user approves it.
public struct GoalProposal: Sendable, Hashable, Identifiable {
    public let id: UUID
    public var title: String
    public var category: GoalCategory
    public var target: GoalTarget
    public var rationale: String
    public var milestones: [String]

    public init(id: UUID = UUID(), title: String, category: GoalCategory, target: GoalTarget, rationale: String, milestones: [String]) {
        self.id = id
        self.title = title
        self.category = category
        self.target = target
        self.rationale = rationale
        self.milestones = milestones
    }

    public func makeGoal(ownerID: UserID, now: Date = Date()) -> Goal {
        Goal(ownerID: ownerID, title: title, detail: rationale, category: category, target: target, createdAt: now)
    }
}

public struct MiloChatMessage: Identifiable, Sendable, Hashable {
    public enum Role: Sendable { case user, milo }
    public let id: UUID
    public let role: Role
    public var text: String
    public var proposal: GoalProposal?
    public var proposalAccepted: Bool
    public let sentAt: Date

    public init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        proposal: GoalProposal? = nil,
        proposalAccepted: Bool = false,
        sentAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.proposal = proposal
        self.proposalAccepted = proposalAccepted
        self.sentAt = sentAt
    }
}

/// What Milo is allowed to know when answering: the user's own goals and computed progress.
public struct MiloContext: Sendable {
    public struct GoalState: Sendable, Hashable {
        public let goal: Goal
        public let snapshot: ProgressSnapshot
        public init(goal: Goal, snapshot: ProgressSnapshot) {
            self.goal = goal
            self.snapshot = snapshot
        }
    }

    public var displayName: String
    public var interests: [GoalCategory]
    public var goals: [GoalState]
    public var now: Date

    public init(displayName: String, interests: [GoalCategory], goals: [GoalState], now: Date) {
        self.displayName = displayName
        self.interests = interests
        self.goals = goals
        self.now = now
    }
}

public struct MiloReply: Sendable, Hashable {
    public var text: String
    public var proposal: GoalProposal?
    public var mood: MiloMood

    public init(text: String, proposal: GoalProposal? = nil, mood: MiloMood = .happy) {
        self.text = text
        self.proposal = proposal
        self.mood = mood
    }
}

/// The replaceable brain. Implementations: `RuleBasedMiloProvider` (offline, deterministic) today;
/// a server-mediated LLM provider later. Providers only return text and proposals; they can never
/// change goals or progress.
public protocol MiloModelProvider: Sendable {
    func reply(to message: String, history: [MiloChatMessage], context: MiloContext) async throws -> MiloReply
}

/// Milo's voice and boundaries, applied to every provider's output.
public enum MiloPersonality {
    public static let name = "Milo"
    public static let tagline = "Suggests, never decides. You're in charge."
    public static let starterPrompts = ["Plan my day", "How's my week going?", "Help me start a new goal", "I need a pep talk"]

    private static let shaming = ["lazy", "pathetic", "failure", "you should be ashamed", "no excuse"]

    /// Removes shaming language and keeps replies short. Deterministic.
    public static func polish(_ reply: MiloReply) -> MiloReply {
        var text = reply.text
        for phrase in shaming {
            text = text.replacingOccurrences(of: phrase, with: "human", options: .caseInsensitive)
        }
        if text.count > 600 {
            text = String(text.prefix(597)) + "…"
        }
        var polished = reply
        polished.text = text
        return polished
    }
}

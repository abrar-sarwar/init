import Foundation

/// Milo's look, chosen by the user. All options are free. Stored as ids so the catalog can grow;
/// unknown ids fall back to the default for their slot. See `CosmeticCatalog`.
public struct MiloAppearance: Sendable, Codable, Hashable {
    /// The version of this descriptor's shape. Lets a newer build add slots while older builds keep
    /// reading what they understand; unknown ids already fall back per slot.
    public var version: Int = MiloAppearance.currentVersion
    public var colorID: String
    public var outfitID: String
    public var accessoryID: String
    public var hatID: String
    /// Resting face. `"auto"` lets the app pick an expression from context.
    public var expressionID: String
    public var shoesID: String
    public var backgroundID: String
    public var decorationID: String
    /// Milo's signature leaf: `"firstLeaf"` once it is on him, `"none"` before. Looks saved before
    /// this existed (version 1) had the leaf, so they decode as `"firstLeaf"` and keep it.
    public var headLeafID: String

    public init(
        colorID: String = "matcha",
        outfitID: String = "classic",
        accessoryID: String = "none",
        hatID: String = "none",
        expressionID: String = "auto",
        shoesID: String = "none",
        backgroundID: String = "none",
        decorationID: String = "none",
        headLeafID: String = "none"
    ) {
        self.colorID = colorID
        self.outfitID = outfitID
        self.accessoryID = accessoryID
        self.hatID = hatID
        self.expressionID = expressionID
        self.shoesID = shoesID
        self.backgroundID = backgroundID
        self.decorationID = decorationID
        self.headLeafID = headLeafID
    }

    public static let `default` = MiloAppearance()
    public static let currentVersion = 2

    private enum CodingKeys: String, CodingKey {
        case version
        case colorID
        case outfitID
        case accessoryID
        case hatID
        case expressionID
        case shoesID
        case backgroundID
        case decorationID
        case headLeafID
    }

    /// Appearances saved before the wardrobe existed only carry colour, outfit and accessory.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Looks saved before versions existed are version 1. A newer version is read as far as this
        // build understands it and written back as this build's version.
        let storedVersion = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        version = min(storedVersion, Self.currentVersion)
        colorID = try c.decodeIfPresent(String.self, forKey: .colorID) ?? "matcha"
        outfitID = try c.decodeIfPresent(String.self, forKey: .outfitID) ?? "classic"
        accessoryID = try c.decodeIfPresent(String.self, forKey: .accessoryID) ?? "none"
        hatID = try c.decodeIfPresent(String.self, forKey: .hatID) ?? "none"
        expressionID = try c.decodeIfPresent(String.self, forKey: .expressionID) ?? "auto"
        shoesID = try c.decodeIfPresent(String.self, forKey: .shoesID) ?? "none"
        backgroundID = try c.decodeIfPresent(String.self, forKey: .backgroundID) ?? "none"
        decorationID = try c.decodeIfPresent(String.self, forKey: .decorationID) ?? "none"
        // Everyone who had a look before the leaf became a reward still has theirs.
        headLeafID = try c.decodeIfPresent(String.self, forKey: .headLeafID) ?? (storedVersion < 2 ? "firstLeaf" : "none")
    }

    public subscript(slot: CosmeticSlot) -> String {
        get {
            switch slot {
            case .bodyColor: colorID
            case .outfit: outfitID
            case .hat: hatID
            case .accessory: accessoryID
            case .expression: expressionID
            case .shoes: shoesID
            case .background: backgroundID
            case .decoration: decorationID
            case .headLeaf: headLeafID
            }
        }
        set {
            switch slot {
            case .bodyColor: colorID = newValue
            case .outfit: outfitID = newValue
            case .hat: hatID = newValue
            case .accessory: accessoryID = newValue
            case .expression: expressionID = newValue
            case .shoes: shoesID = newValue
            case .background: backgroundID = newValue
            case .decoration: decorationID = newValue
            case .headLeaf: headLeafID = newValue
            }
        }
    }
}

/// A goal Milo suggests. Nothing is created until the user approves it.
public struct GoalProposal: Sendable, Hashable, Identifiable {
    public let id: UUID
    public var title: String
    public var category: GoalCategory
    public var target: GoalTarget
    public var rationale: String
    public var milestones: [String]
    /// Set when the suggestion is one of the health goals with its own setup. Approving it opens
    /// that setup, where the person fills in and confirms the details; nothing is created before then.
    public var healthKind: HealthGoalKind?
    /// What comes with it: how it can be tracked, what is optional, which outfit it counts toward.
    public var notes: [String]

    public init(
        id: UUID = UUID(),
        title: String,
        category: GoalCategory,
        target: GoalTarget,
        rationale: String,
        milestones: [String],
        healthKind: HealthGoalKind? = nil,
        notes: [String] = []
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.target = target
        self.rationale = rationale
        self.milestones = milestones
        self.healthKind = healthKind
        self.notes = notes
    }

    public func makeGoal(ownerID: UserID, now: Date = Date()) -> Goal {
        Goal(ownerID: ownerID, title: title, detail: rationale, category: category, target: target, healthKind: healthKind, createdAt: now)
    }
}

/// Where an offered action stands. Only `.done` means something changed, and only after the app did it.
public enum MiloActionState: Sendable, Hashable {
    case offered
    case working
    case done(String)
    case dismissed
    case failed(String)
}

public struct MiloChatMessage: Identifiable, Sendable, Hashable {
    public enum Role: Sendable { case user, milo }
    public let id: UUID
    public let role: Role
    public var text: String
    public var proposal: GoalProposal?
    public var proposalAccepted: Bool
    /// A group challenge Milo suggests. A draft only: nothing exists until the person confirms it.
    public var challengeProposal: GroupChallengeProposal?
    /// Something Milo offers to remember. Saved only if the person says yes.
    public var memoryProposal: MiloMemory?
    public var memoryDecided: Bool = false
    /// Where this reply came from (Milo's messages only).
    public var source: MiloReplySource?
    /// An action Milo offers, built by InIt with InIt's numbers. Nothing happens until the person confirms.
    public var action: MiloAction?
    public var actionState: MiloActionState = .offered
    public let sentAt: Date
    /// A card from a saved conversation, shown as a read-only line (never as a live button).
    public var restoredNote: String?

    public init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        proposal: GoalProposal? = nil,
        proposalAccepted: Bool = false,
        challengeProposal: GroupChallengeProposal? = nil,
        memoryProposal: MiloMemory? = nil,
        source: MiloReplySource? = nil,
        sentAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.proposal = proposal
        self.proposalAccepted = proposalAccepted
        self.challengeProposal = challengeProposal
        self.memoryProposal = memoryProposal
        self.source = source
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

    /// Where one of Milo's outfits stands, read off the reward ledger.
    public struct OutfitState: Sendable, Hashable {
        public let name: String
        public let area: String
        public let days: Int
        public let required: Int
        public let isUnlocked: Bool
        public let hasActiveGoal: Bool

        public init(name: String, area: String, days: Int, required: Int, isUnlocked: Bool, hasActiveGoal: Bool) {
            self.name = name
            self.area = area
            self.days = days
            self.required = required
            self.isUnlocked = isUnlocked
            self.hasActiveGoal = hasActiveGoal
        }

        public init(_ progress: CostumeProgress) {
            self.init(
                name: progress.track.name, area: progress.track.areaPhrase, days: progress.days, required: progress.required,
                isUnlocked: progress.isUnlocked, hasActiveGoal: progress.hasActiveGoal
            )
        }
    }

    /// What the person has logged today, when they track nutrition. Only what they entered.
    public struct NutritionGlance: Sendable, Hashable {
        public var proteinToday: Double?
        public var proteinTarget: Double?

        public init(proteinToday: Double? = nil, proteinTarget: Double? = nil) {
            self.proteinToday = proteinToday
            self.proteinTarget = proteinTarget
        }
    }

    public var displayName: String
    public var interests: [GoalCategory]
    public var goals: [GoalState]
    public var now: Date
    /// Names of eligible discoverable communities, ranked for this user.
    public var recommendedCommunities: [String]
    /// Outfits earned through consistency and where the person stands on each.
    public var outfits: [OutfitState]
    /// `nil` unless the person has turned nutrition tracking on.
    public var nutrition: NutritionGlance?
    /// How many accepted friends the person has. A count only: nothing about any of them.
    /// Used by built-in rules on the device; never sent to an AI provider.
    public var friendCount: Int = 0
    /// Target changes the person's own history suggests (`AdaptiveAccountability`). Computed, never guessed.
    public var adjustments: [AccountabilityAdjustment] = []
    /// Goals with something asked of them today. Empty means unknown.
    public var dueToday: Set<GoalID> = []
    /// What Milo can help with for this person. `nil`: no actions are offered.
    public var registry: MiloCapabilityRegistry?
    /// Patterns InIt inferred from the person's own history (minus any they dismissed). Labelled as inferences.
    public var patterns: [MiloPattern] = []
    /// What the person told Milo about how they like to be supported.
    public var preferences: MiloPreferences = .none
    /// The person's own entries per goal, for verified summaries. Never sent to an AI provider.
    public var entries: [GoalID: [ProgressEntry]] = [:]

    public init(
        displayName: String,
        interests: [GoalCategory],
        goals: [GoalState],
        now: Date,
        recommendedCommunities: [String] = [],
        outfits: [OutfitState] = [],
        nutrition: NutritionGlance? = nil
    ) {
        self.displayName = displayName
        self.interests = interests
        self.goals = goals
        self.now = now
        self.recommendedCommunities = recommendedCommunities
        self.outfits = outfits
        self.nutrition = nutrition
    }
}

/// Where a reply came from, so the app can say so honestly.
public enum MiloReplySource: Sendable, Hashable {
    /// Built-in rules on this device.
    case builtIn
    /// A live model through InIt's AI gateway.
    case live
    /// A fixed, reviewed safety answer. Nothing was sent to any AI provider.
    case safety
    /// The live model was unavailable; built-in rules answered instead.
    case fallback(AIGatewayError)
}

public struct MiloReply: Sendable, Hashable {
    public var text: String
    public var proposal: GoalProposal?
    public var challengeProposal: GroupChallengeProposal?
    public var mood: MiloMood
    public var source: MiloReplySource
    /// The action the model chose, by name only. The app builds and validates it (`MiloActionPlanner`).
    public var wireAction: AIWireAction?

    public init(
        text: String,
        proposal: GoalProposal? = nil,
        challengeProposal: GroupChallengeProposal? = nil,
        mood: MiloMood = .happy,
        source: MiloReplySource = .builtIn,
        wireAction: AIWireAction? = nil
    ) {
        self.wireAction = wireAction
        self.text = text
        self.proposal = proposal
        self.challengeProposal = challengeProposal
        self.mood = mood
        self.source = source
    }
}

/// The replaceable brain. Implementations: `RuleBasedMiloProvider` (offline, deterministic) today;
/// a server-mediated LLM provider later. Providers only return text and proposals; they can never
/// change goals or progress.
public protocol MiloModelProvider: Sendable {
    func reply(to message: String, history: [MiloChatMessage], context: MiloContext) async throws -> MiloReply
    /// True when replies come from a live language model. The app says so honestly either way:
    /// built-in rules are never presented as AI inference.
    var isLiveModel: Bool { get }
}

public extension MiloModelProvider {
    var isLiveModel: Bool {
        false
    }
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

public extension MiloChatMessage {
    /// A message from a saved conversation: text plus a read-only note. No card in it can be confirmed again.
    init(restoring saved: MiloSavedMessage) {
        self.init(id: saved.id, role: saved.role == .user ? .user : .milo, text: saved.text, sentAt: saved.sentAt)
        restoredNote = saved.note
    }
}

import Foundation

/// Everything InIt AI may ever propose. The model can only *propose* one of these; the app decides.
/// Read-only actions show something; state-changing actions need the person's explicit confirmation
/// and then run through the normal domain path (goal save, etc.), never a direct database write.
public enum AIActionKind: String, Sendable, CaseIterable, Codable {
    case proposeGoal = "propose_goal"
    case proposeGoalAdjustment = "propose_goal_adjustment"
    case explainProgress = "explain_progress"
    case suggestCircle = "suggest_circle"
    case proposeSharedCommitment = "propose_shared_commitment"
    case generateFocusPlan = "generate_focus_plan"
    case suggestReminder = "suggest_reminder"
    case savePreference = "save_preference"
    case suggestChallenge = "suggest_challenge"

    public var isStateChanging: Bool {
        switch self {
        case .explainProgress, .suggestCircle, .generateFocusPlan, .suggestChallenge: false
        case .proposeGoal, .proposeGoalAdjustment, .proposeSharedCommitment, .suggestReminder, .savePreference: true
        }
    }

    /// Wired end to end in this build. Others are registered for the roadmap and rejected if proposed.
    public var isImplemented: Bool {
        switch self {
        case .proposeGoal, .proposeGoalAdjustment, .explainProgress, .savePreference: true
        default: false
        }
    }
}

/// A proposed action, as it reaches the app.
public struct AIProposedAction: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let kind: String
    /// For goal actions: the `g1`… reference from the context that was sent.
    public let goalRef: String?

    public init(id: UUID = UUID(), kind: String, goalRef: String? = nil) {
        self.id = id
        self.kind = kind
        self.goalRef = goalRef
    }
}

/// Decides whether a proposed action may go ahead. Pure and deterministic.
public struct AIActionGate: Sendable {
    public enum Decision: Sendable, Equatable {
        case allowed(AIActionKind, goalID: GoalID?)
        case needsConfirmation(AIActionKind, goalID: GoalID?)
        case rejected(Reason)
    }

    public enum Reason: Sendable, Equatable {
        case unsupported
        case notImplemented
        case unknownResource
        case duplicate
    }

    /// The `g1`… references from the request this answer belongs to, mapped back to the person's own goals.
    private let goalRefs: [String: GoalID]

    public init(sentGoals: [GoalID]) {
        goalRefs = Dictionary(uniqueKeysWithValues: sentGoals.enumerated().map { ("g\($0.offset + 1)", $0.element) })
    }

    public func evaluate(_ action: AIProposedAction, confirmed: Bool, alreadyHandled: Set<UUID>) -> Decision {
        guard !alreadyHandled.contains(action.id) else { return .rejected(.duplicate) }
        guard let kind = AIActionKind(rawValue: action.kind) else { return .rejected(.unsupported) }
        guard kind.isImplemented else { return .rejected(.notImplemented) }
        var goalID: GoalID?
        if let ref = action.goalRef {
            // Only references that were in what the app sent resolve; an invented id never reaches the store.
            guard let resolved = goalRefs[ref] else { return .rejected(.unknownResource) }
            goalID = resolved
        } else if kind == .proposeGoalAdjustment || kind == .explainProgress {
            return .rejected(.unknownResource)
        }
        if kind.isStateChanging, !confirmed {
            return .needsConfirmation(kind, goalID: goalID)
        }
        return .allowed(kind, goalID: goalID)
    }
}

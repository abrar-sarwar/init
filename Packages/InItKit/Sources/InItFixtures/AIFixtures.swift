import Foundation
import InItCore

/// A deterministic stand-in for the InIt AI gateway. No network. Answers each task with fixed,
/// well-formed content built only from the request, the same way the server's mock provider does,
/// so the whole app path (consent, context, validation, proposal, confirmation) can run and be
/// tested without a model. Labelled as a development fixture wherever it is shown.
public actor MockAIGateway: AIGatewayClient {
    public enum Behavior: Sendable, Equatable {
        case normal
        case failing(AIGatewayError)
        /// Returns a goal draft that must be rejected (too demanding).
        case unsafeGoal
        /// Waits this long before answering (for cancellation and loading-state tests).
        case slow(Duration)
    }

    public private(set) var requests: [AIGatewayRequest] = []
    private var behavior: Behavior

    public init(behavior: Behavior = .normal) {
        self.behavior = behavior
    }

    public func setBehavior(_ behavior: Behavior) {
        self.behavior = behavior
    }

    public func perform(_ request: AIGatewayRequest) async throws -> AIGatewayResponse {
        requests.append(request)
        switch behavior {
        case let .failing(error):
            throw error
        case let .slow(duration):
            try await Task.sleep(for: duration)
        case .normal, .unsafeGoal:
            break
        }
        let usage = AIGatewayResponse.Usage(inputTokens: 300, outputTokens: 40, costMicros: 190)
        switch request.task {
        case .goalsGenerate:
            return AIGatewayResponse(
                task: .goalsGenerate, requestId: request.requestId, source: .model,
                reply: "Here's a gentle start. Change anything before you add it.",
                intent: nil, goal: draft(for: request.message ?? ""), model: "mock", usage: usage
            )
        case .dailyCheckIn:
            let today = request.context.today
            let left = max(0, (today?.due ?? 0) - (today?.done ?? 0))
            let line = left == 0
                ? "Everything's done for today. Nice and steady."
                : "\(left) left today. Start with the smallest one."
            return AIGatewayResponse(
                task: .dailyCheckIn,
                requestId: request.requestId,
                source: .model,
                line: line,
                intent: "nudge",
                model: "mock",
                usage: usage
            )
        case .miloChat, .miloPlan:
            // Like the real gateway after grounding: figures only from the request, actions by name only.
            let goals = request.context.goals ?? []
            let can = Set(request.context.can ?? [])
            let message = (request.message ?? "").lowercased()
            var action: AIWireAction?
            let reply: String
            if let adjustment = request.context.adjustments?.first, let index = Int(adjustment.ref.dropFirst()),
               let goal = goals[safe: index - 1], adjustment.kind != "restart" {
                reply = "\(goal.title) has asked a lot of you lately. Want to look at a target that fits the weeks you've had?"
                if can.contains(MiloActionKind.adjustGoal.rawValue) {
                    action = AIWireAction(
                        kind: MiloActionKind.adjustGoal.rawValue,
                        goal: adjustment.ref,
                        option: adjustment.kind == "raise_target" ? "harder" : "easier"
                    )
                }
            } else if message.contains("focus") || message.contains("exam"), can.contains(MiloActionKind.startFocus.rawValue) {
                reply = "A short, protected block helps. Want to start one?"
                action = AIWireAction(kind: MiloActionKind.startFocus.rawValue, option: "standard")
            } else if !goals.isEmpty {
                // Doesn't guess which goal the person means; the device's own reading of the message picks the card.
                reply = "I hear you. Let's find something that fits the week you're having."
            } else {
                reply = "Sounds good. What's one small thing you'd like to do today?"
            }
            return AIGatewayResponse(
                task: request.task,
                requestId: request.requestId,
                source: .model,
                reply: reply,
                intent: "nudge",
                action: action,
                model: "mock",
                usage: usage
            )
        }
    }

    private func draft(for message: String) -> AIGoalDraft {
        if behavior == .unsafeGoal {
            return AIGoalDraft(
                title: "Gym twice a day", category: "fitness", metric: "count", unit: "workouts", target: 14 * 3,
                cadence: "weekly", difficulty: "stretch", explanation: "Go hard."
            )
        }
        let lower = message.lowercased()
        if lower.contains("vap") || lower.contains("smok") || lower.contains("nicotine") {
            return AIGoalDraft(
                title: "Nicotine-free today", category: "habit_reduction", description: "One day at a time.",
                metric: "completion", unit: "done", target: 1, cadence: "daily", difficulty: "gentle",
                milestone: "First full week", explanation: "A daily yes or no keeps it about today."
            )
        }
        if lower.contains("run") || lower.contains("5k") {
            return AIGoalDraft(
                title: "Run three times a week", category: "fitness", description: "Easy runs, any distance.",
                metric: "count", unit: "runs", target: 3, cadence: "weekly", difficulty: "gentle",
                milestone: "First 5K", explanation: "Three easy runs build the habit before the distance."
            )
        }
        return AIGoalDraft(
            title: "Work out twice a week", category: "fitness", description: "Any workout counts.",
            metric: "count", unit: "workouts", target: 2, cadence: "weekly", difficulty: "gentle",
            milestone: "Four weeks in a row", explanation: "Starting below what you think you can do makes it easier to keep going."
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// AI settings kept in memory. Off until changed.
public actor InMemoryAISettingsStore: AISettingsStore {
    private var byUser: [UserID: AISettings]

    public init(_ initial: [UserID: AISettings] = [:]) {
        byUser = initial
    }

    public func settings(for user: UserID) async throws -> AISettings {
        byUser[user] ?? .off
    }

    public func save(_ settings: AISettings, for user: UserID) async throws {
        byUser[user] = settings
    }

    public func remove(for user: UserID) {
        byUser[user] = nil
    }
}

/// Memories kept in memory, strictly per owner.
public actor InMemoryMiloMemoryRepository: MiloMemoryRepository {
    private var items: [UUID: MiloMemory] = [:]

    public init(_ memories: [MiloMemory] = []) {
        for memory in memories {
            items[memory.id] = memory
        }
    }

    public func memories(ownedBy owner: UserID) async throws -> [MiloMemory] {
        items.values.filter { $0.ownerID == owner }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func save(_ memory: MiloMemory, by owner: UserID) async throws {
        guard memory.ownerID == owner else { throw MiloMemoryError.notOwner }
        if let existing = items[memory.id], existing.ownerID != owner {
            throw MiloMemoryError.notOwner
        }
        guard !memory.content.isEmpty else { throw MiloMemoryError.empty }
        items[memory.id] = memory
    }

    public func delete(_ id: UUID, by owner: UserID) async throws {
        guard let existing = items[id] else { return }
        guard existing.ownerID == owner else { throw MiloMemoryError.notOwner }
        items[id] = nil
    }

    public func deleteAll(ownedBy owner: UserID) async throws {
        items = items.filter { $0.value.ownerID != owner }
    }
}

/// Milo's explicit preferences, kept in memory per person.
public actor InMemoryMiloPreferenceStore: MiloPreferenceStore {
    private var byUser: [UserID: MiloPreferences]

    public init(_ initial: [UserID: MiloPreferences] = [:]) {
        byUser = initial
    }

    public func preferences(for user: UserID) async -> MiloPreferences {
        byUser[user] ?? .none
    }

    public func save(_ preferences: MiloPreferences, for user: UserID) async {
        byUser[user] = preferences
    }

    public func remove(for user: UserID) async {
        byUser[user] = nil
    }
}

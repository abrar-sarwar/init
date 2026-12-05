import Foundation

// Milo's conversation history: what was said, kept on this device under the signed-in account.
//
// Five different things, kept apart on purpose:
//   1. Conversation history (this file): the text of past chats, on the device only, never synced, never sent anywhere
//      as a whole. The person can start a new one, delete one, delete all, or stop saving.
//   2. Temporary AI context: the last few turns of the OPEN conversation (`AIContextBuilder.history`), sent with a
//      request only when the person has consented to InIt AI. Never the history list.
//   3. Approved long-term memories (`MiloMemory`): only what the person explicitly asked Milo to remember and approved.
//      Nothing here ever becomes a memory by itself.
//   4. Verified application data: goals, check-ins and InIt's own numbers.
//   5. Inferred patterns (`MiloPattern`): computed from check-ins, phrased as "seems", dismissable.

/// One saved message. Text only; an action card is kept as a note of what was offered and what happened, never as a
/// button, so an old offer can't be confirmed later with stale numbers.
public struct MiloSavedMessage: Codable, Sendable, Hashable, Identifiable {
    public enum Role: String, Codable, Sendable {
        case user
        case milo
    }

    public let id: UUID
    public var role: Role
    public var text: String
    public var sentAt: Date
    /// In InIt's words: "Suggested change: Gym, 5 → 3 workouts a week · Done".
    public var note: String?

    public init(id: UUID = UUID(), role: Role, text: String, sentAt: Date, note: String? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.sentAt = sentAt
        self.note = note
    }
}

/// A conversation as it is kept on the device.
public struct MiloSavedConversation: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var startedAt: Date
    public var updatedAt: Date
    public var messages: [MiloSavedMessage]

    public init(id: UUID = UUID(), startedAt: Date, updatedAt: Date, messages: [MiloSavedMessage]) {
        self.id = id
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.messages = messages
    }

    /// The person's first message, shortened, for the history list.
    public var title: String {
        let first = messages.first { $0.role == .user }?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !first.isEmpty else { return "Conversation with Milo" }
        return first.count > 48 ? String(first.prefix(47)).trimmingCharacters(in: .whitespaces) + "…" : first
    }

    /// Worth keeping: the person said something.
    public var hasUserMessage: Bool {
        messages.contains { $0.role == .user }
    }
}

/// How much history is kept. Older conversations are removed when a new one is saved.
public enum MiloConversationRetention {
    public static let maximumConversations = 30
    public static let maximumMessages = 200
    public static let maximumAge: TimeInterval = 90 * 86_400

    /// Newest first, within the limits.
    public static func pruned(_ conversations: [MiloSavedConversation], now: Date) -> [MiloSavedConversation] {
        conversations
            .filter { now.timeIntervalSince($0.updatedAt) <= maximumAge && $0.hasUserMessage }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(maximumConversations)
            .map { conversation in
                var kept = conversation
                kept.messages = Array(conversation.messages.suffix(maximumMessages))
                return kept
            }
    }
}

/// Saved conversations for one account, on this device. Implementations must keep accounts apart and remove
/// everything for an account when asked (`LocalDataWiping`).
public protocol MiloConversationStore: Sendable {
    /// Newest first.
    func conversations(for user: UserID) async -> [MiloSavedConversation]
    func save(_ conversation: MiloSavedConversation, for user: UserID) async
    func delete(_ id: UUID, for user: UserID) async
    func deleteAll(for user: UserID) async
    /// Whether new conversations are saved for this account. On unless the person turned it off.
    func isSaving(for user: UserID) async -> Bool
    func setSaving(_ on: Bool, for user: UserID) async
}

public extension MiloChatMessage {
    /// The saved form: text plus a note for a card. Proposals, memories and actions are not restored as live cards.
    func saved(now: Date) -> MiloSavedMessage {
        MiloSavedMessage(id: id, role: role == .user ? .user : .milo, text: text, sentAt: sentAt, note: cardNote)
    }

    /// What a card showed and how it ended, in InIt's own words.
    var cardNote: String? {
        if let action {
            let outcome: String? = switch actionState {
            case let .done(note): note
            case .dismissed: "Left as it was"
            case .failed: "Not changed"
            case .offered, .working: nil
            }
            return ["\(action.cardTitle)", outcome].compactMap(\.self).joined(separator: " · ")
        }
        if let proposal {
            return "Goal idea: \(proposal.title)" + (proposalAccepted ? " · Added" : "")
        }
        if let memoryProposal {
            return "Remember: \(memoryProposal.content)" + (memoryDecided ? " · Decided" : "")
        }
        return restoredNote
    }
}

public extension MiloAction {
    /// A short line naming the card, with InIt's numbers.
    var cardTitle: String {
        switch self {
        case .createGoal: "New goal"
        case let .adjustGoal(_, title, from, to, _): "Suggested change: \(title), \(MiloNumbers.target(from)) → \(MiloNumbers.target(to))"
        case let .addReminder(_, title, time): "Reminder for \(title) at \(String(format: "%d:%02d", time.hour, time.minute))"
        case let .startFocus(minutes, _, _): "\(minutes) minutes of focus"
        case .weeklySummary: "Your week"
        case let .sharedGoal(_, title): "Do \(title) together"
        case .showAchievements: "Achievements"
        }
    }
}

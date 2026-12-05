import Foundation
import InItCore

/// Saved Milo conversations in memory, per account. For previews and tests.
public actor InMemoryMiloConversationStore: MiloConversationStore, LocalDataWiping {
    private var byUser: [UserID: [MiloSavedConversation]] = [:]
    private var off: Set<UserID> = []
    private let now: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    public func conversations(for user: UserID) -> [MiloSavedConversation] {
        MiloConversationRetention.pruned(byUser[user] ?? [], now: now())
    }

    public func save(_ conversation: MiloSavedConversation, for user: UserID) {
        var all = conversations(for: user).filter { $0.id != conversation.id }
        all.append(conversation)
        byUser[user] = MiloConversationRetention.pruned(all, now: now())
    }

    public func delete(_ id: UUID, for user: UserID) {
        byUser[user] = conversations(for: user).filter { $0.id != id }
    }

    public func deleteAll(for user: UserID) {
        byUser[user] = nil
    }

    public func isSaving(for user: UserID) -> Bool {
        !off.contains(user)
    }

    public func setSaving(_ on: Bool, for user: UserID) {
        if on {
            off.remove(user)
        } else {
            off.insert(user)
        }
    }

    public func wipeLocalData(for userID: UserID) {
        byUser[userID] = nil
        off.remove(userID)
    }
}

import Foundation
import InItCore

/// Milo's saved conversations: one file per account, named by the account id, so another account signing in on the
/// same phone never reads them. On a device the file has complete file protection (unreadable while the phone is
/// locked) and is excluded from backups: conversations stay on this phone. Signing out keeps them for that account only;
/// they are removed on account deletion (`LocalDataWiping`) and from Milo's settings.
public actor LocalMiloConversationStore: MiloConversationStore, LocalDataWiping {
    public static let keyPrefix = "milo-conversations."
    static let offKeyPrefix = "milo-conversations-off."
    private let store: LocalStore
    private let now: @Sendable () -> Date

    public init(store: LocalStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    private func key(_ user: UserID) -> String {
        Self.keyPrefix + user.rawValue.uuidString
    }

    public func conversations(for user: UserID) async -> [MiloSavedConversation] {
        let saved = await store.load([MiloSavedConversation].self, key: key(user)) ?? []
        return MiloConversationRetention.pruned(saved, now: now())
    }

    public func save(_ conversation: MiloSavedConversation, for user: UserID) async {
        var all = await conversations(for: user).filter { $0.id != conversation.id }
        all.append(conversation)
        await write(MiloConversationRetention.pruned(all, now: now()), for: user)
    }

    public func delete(_ id: UUID, for user: UserID) async {
        await write(conversations(for: user).filter { $0.id != id }, for: user)
    }

    public func deleteAll(for user: UserID) async {
        await store.remove(key: key(user))
    }

    public func isSaving(for user: UserID) async -> Bool {
        await store.load(Bool.self, key: Self.offKeyPrefix + user.rawValue.uuidString) == nil
    }

    public func setSaving(_ on: Bool, for user: UserID) async {
        let key = Self.offKeyPrefix + user.rawValue.uuidString
        if on {
            await store.remove(key: key)
        } else {
            await store.save(true, key: key)
        }
    }

    public func wipeLocalData(for userID: UserID) async {
        await deleteAll(for: userID)
        await setSaving(true, for: userID)
    }

    private func write(_ conversations: [MiloSavedConversation], for user: UserID) async {
        if conversations.isEmpty {
            await store.remove(key: key(user))
        } else {
            await store.save(conversations, key: key(user), excludedFromBackup: true)
        }
    }
}

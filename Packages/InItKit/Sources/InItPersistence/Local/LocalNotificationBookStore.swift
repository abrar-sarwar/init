import Foundation
import InItCore

/// Each account's notification history, delivery log and preferences on this device. One file per account, excluded
/// from backup (the server holds what matters for social notifications), wiped with the account's other local data.
public actor LocalNotificationBookStore: NotificationBookStoring, LocalDataWiping {
    private let store: LocalStore
    private var cache: [UserID: NotificationBook] = [:]

    public init(store: LocalStore) {
        self.store = store
    }

    static func key(for userID: UserID) -> String {
        "notifications-\(userID.description)"
    }

    public func book(for userID: UserID) async -> NotificationBook {
        if let cached = cache[userID] {
            return cached
        }
        let loaded = await store.load(NotificationBook.self, key: Self.key(for: userID)) ?? NotificationBook()
        // Another call may have filled the cache while this one waited on the disk.
        if let cached = cache[userID] {
            return cached
        }
        cache[userID] = loaded
        return loaded
    }

    @discardableResult
    public func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout NotificationBook) -> T) async -> T {
        var book = await book(for: userID)
        let result = change(&book)
        cache[userID] = book
        await store.save(book, key: Self.key(for: userID), excludedFromBackup: true)
        return result
    }

    public func clear(for userID: UserID) async {
        cache[userID] = nil
        await store.remove(key: Self.key(for: userID))
    }

    public func wipeLocalData(for userID: UserID) async {
        await clear(for: userID)
    }
}

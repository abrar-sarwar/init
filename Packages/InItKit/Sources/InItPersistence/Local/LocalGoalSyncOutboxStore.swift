import Foundation
import InItCore

/// Goal changes waiting for the server, one file per account. Kept at sign-out (they are the person's own
/// changes, sent at their next sign-in); removed when the account is deleted.
public actor LocalGoalSyncOutboxStore: GoalSyncOutboxStoring, LocalDataWiping {
    public static let keyPrefix = "goal-sync-outbox-"
    private let store: LocalStore

    public init(store: LocalStore) {
        self.store = store
    }

    private static func key(_ owner: UserID) -> String {
        keyPrefix + owner.description
    }

    public func outbox(for owner: UserID) async -> GoalSyncOutbox {
        await store.load(GoalSyncOutbox.self, key: Self.key(owner)) ?? GoalSyncOutbox()
    }

    public func save(_ outbox: GoalSyncOutbox, for owner: UserID) async {
        if outbox.isEmpty {
            await store.remove(key: Self.key(owner))
        } else {
            await store.save(outbox, key: Self.key(owner))
        }
    }

    public func wipeLocalData(for userID: UserID) async {
        await store.remove(key: Self.key(userID))
    }
}

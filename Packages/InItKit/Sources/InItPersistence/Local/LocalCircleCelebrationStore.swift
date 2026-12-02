import Foundation
import InItCore

/// Which circle unlocks this person has been shown. Survives relaunch; wiped with the rest of their local data.
public actor LocalCircleCelebrationStore: CircleCelebrationStoring, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 1
        var seen: [String: Set<String>] = [:]
    }

    private static let key = "circle-celebrations"
    private let store: LocalStore
    private var data: Persisted?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        let value = await store.load(Persisted.self, key: Self.key) ?? Persisted()
        if let data {
            return data
        }
        data = value
        return value
    }

    public func seenKeys(viewer: UserID) async -> Set<String> {
        await loaded().seen[viewer.description] ?? []
    }

    public func markSeen(_ keys: [String], viewer: UserID) async {
        var value = await loaded()
        let before = value.seen[viewer.description] ?? []
        let after = before.union(keys)
        guard after != before else { return }
        value.seen[viewer.description] = after
        data = value
        await store.save(value, key: Self.key)
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value.seen[userID.description] != nil else { return }
        value.seen[userID.description] = nil
        data = value
        await store.save(value, key: Self.key)
    }
}

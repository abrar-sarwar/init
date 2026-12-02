import Foundation
import InItCore

/// The last circle achievement answer for each signed-in person, so the gallery shows what was last known when there is no
/// signal. Counts and ids only (no member, no amount), and it is wiped with the rest of the person's local data.
public actor LocalCircleAchievementCache: CircleAchievementCaching, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 1
        var byUser: [String: [CircleAchievementState]] = [:]
    }

    private static let key = "circle-achievement-cache"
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

    public func load(viewer: UserID) async -> [CircleAchievementState] {
        await loaded().byUser[viewer.description] ?? []
    }

    public func save(_ states: [CircleAchievementState], viewer: UserID) async {
        var value = await loaded()
        value.byUser[viewer.description] = states
        data = value
        await store.save(value, key: Self.key)
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value.byUser[userID.description] != nil else { return }
        value.byUser[userID.description] = nil
        data = value
        await store.save(value, key: Self.key)
    }
}

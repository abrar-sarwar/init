import Foundation
import InItCore

/// The reward inventory in the local file store. Survives relaunch; an earlier or later file shape
/// is read with defaults (`decodeIfPresent`), never discarded.
public actor LocalRewardInventoryStore: RewardInventoryStore, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 1
        var inventories: [String: RewardInventory] = [:]

        init() {}

        private enum CodingKeys: String, CodingKey {
            case schemaVersion
            case inventories
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            inventories = try c.decodeIfPresent([String: RewardInventory].self, forKey: .inventories) ?? [:]
        }
    }

    private static let key = "reward-inventory"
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

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value.inventories[userID.description] != nil else { return }
        value.inventories[userID.description] = nil
        data = value
        await store.save(value, key: Self.key)
    }

    public func inventory(for userID: UserID) async -> RewardInventory {
        await loaded().inventories[userID.description] ?? RewardInventory()
    }

    @discardableResult
    public func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout RewardInventory) -> T) async -> T {
        var value = await loaded()
        var inventory = value.inventories[userID.description] ?? RewardInventory()
        let before = inventory
        let result = change(&inventory)
        guard inventory != before else { return result }
        value.inventories[userID.description] = inventory
        data = value
        await store.save(value, key: Self.key)
        return result
    }
}

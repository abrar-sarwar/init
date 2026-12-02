import Foundation
import InItCore

/// The achievement ledger in the local file store: events, unlocks, progress, what is waiting to be
/// celebrated and what still has to sync. Survives relaunch.
///
/// Health totals live in these events, so this file stays on the device and is excluded from backups
/// (the same rule as the tracking data it was derived from).
public actor LocalAchievementLedgerStore: AchievementLedgerStore, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 1
        var ledgers: [String: AchievementLedger] = [:]
    }

    private static let key = "achievement-ledger"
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
        guard value.ledgers[userID.description] != nil else { return }
        value.ledgers[userID.description] = nil
        data = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
    }

    public func ledger(for userID: UserID) async -> AchievementLedger {
        await loaded().ledgers[userID.description] ?? AchievementLedger()
    }

    @discardableResult
    public func update(
        for userID: UserID,
        _ change: @Sendable (inout AchievementLedger) -> [AchievementUnlock]
    ) async -> [AchievementUnlock] {
        var value = await loaded()
        var ledger = value.ledgers[userID.description] ?? AchievementLedger()
        let before = ledger.mutations.value
        let result = change(&ledger)
        // Only a ledger that was written to is saved; reads and no-op updates cost nothing.
        guard ledger.mutations.value != before else { return result }
        value.ledgers[userID.description] = ledger
        data = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
        return result
    }
}

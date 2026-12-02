import Foundation
import InItCore

/// The automatic-contribution outbox in the local file store: for each signed-in user, the last value the
/// server acknowledged for each commitment day. Survives relaunch, never leaves the device, is excluded from
/// backups (the days derive from Health data) and is removed with the account's other health-derived data.
public actor LocalGroupContributionOutboxStore: GroupContributionOutboxStoring, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 1
        /// Keyed by user id, so one account never reads another's.
        var outboxes: [String: GroupContributionOutbox] = [:]
    }

    private static let key = "group-contribution-outbox"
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

    public func outbox(for user: UserID) async -> GroupContributionOutbox {
        await loaded().outboxes[user.description] ?? GroupContributionOutbox()
    }

    public func update(for user: UserID, _ change: @Sendable (inout GroupContributionOutbox) -> Void) async {
        var value = await loaded()
        var outbox = value.outboxes[user.description] ?? GroupContributionOutbox()
        let before = outbox
        change(&outbox)
        guard outbox != before else { return }
        value.outboxes[user.description] = outbox
        data = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value.outboxes[userID.description] != nil else { return }
        value.outboxes[userID.description] = nil
        data = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
    }
}

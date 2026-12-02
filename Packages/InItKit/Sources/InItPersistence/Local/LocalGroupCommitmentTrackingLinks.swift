import Foundation
import InItCore

/// Tracking links in the local file store: which of a person's own sources feeds which group commitment.
/// Written with complete file protection, excluded from device backups, never synced. A different account on
/// the same device never sees them, and the data wipe removes them with the rest of the tracking data.
public actor LocalGroupCommitmentTrackingLinks: GroupCommitmentTrackingLinking, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 1
        var links: [String: GroupCommitmentTrackingLink] = [:]

        init() {}

        private enum CodingKeys: String, CodingKey {
            case schemaVersion
            case links
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            links = try c.decodeIfPresent([String: GroupCommitmentTrackingLink].self, forKey: .links) ?? [:]
        }
    }

    private static let key = "group-commitment-tracking-links"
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

    private func save(_ value: Persisted) async {
        data = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
    }

    private static func id(_ commitmentID: GroupCommitmentID, _ user: UserID) -> String {
        GroupCommitmentTrackingLink(commitmentID: commitmentID, userID: user, source: nil).id
    }

    public func link(for commitmentID: GroupCommitmentID, user: UserID) async -> GroupCommitmentTrackingLink? {
        await loaded().links[Self.id(commitmentID, user)]
    }

    public func links(for user: UserID) async -> [GroupCommitmentTrackingLink] {
        await loaded().links.values.filter { $0.userID == user }.sorted { $0.id < $1.id }
    }

    public func setLink(_ link: GroupCommitmentTrackingLink) async {
        var value = await loaded()
        value.links[link.id] = link
        await save(value)
    }

    public func removeLink(commitmentID: GroupCommitmentID, user: UserID) async {
        var value = await loaded()
        guard value.links[Self.id(commitmentID, user)] != nil else { return }
        value.links[Self.id(commitmentID, user)] = nil
        await save(value)
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        let remaining = value.links.filter { $0.value.userID != userID }
        guard remaining.count != value.links.count else { return }
        value.links = remaining
        await save(value)
    }
}

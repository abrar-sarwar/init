import Foundation
import InItCore

/// The device's offline copy of what the server last said about a person's circles. One file per account, excluded from
/// backups (it holds invite codes the person may read), and removed with the account's other data.
public struct LocalCircleSnapshotStore: CircleSnapshotStoring {
    private let store: LocalStore

    public init(store: LocalStore) {
        self.store = store
    }

    public static func key(for viewer: UserID) -> String {
        "circle-sync-\(viewer.description)"
    }

    public func load(viewer: UserID) async -> CircleSnapshot {
        await store.load(CircleSnapshot.self, key: Self.key(for: viewer)) ?? CircleSnapshot()
    }

    public func save(_ snapshot: CircleSnapshot, viewer: UserID) async {
        await store.save(snapshot, key: Self.key(for: viewer), excludedFromBackup: true)
    }
}

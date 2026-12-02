import Foundation
import InItCore

/// In-memory offline copy for `CircleSnapshotStoring`. Used by tests and previews.
public actor InMemoryCircleSnapshotStore: CircleSnapshotStoring {
    private var snapshots: [UserID: CircleSnapshot] = [:]

    public init() {}

    public func load(viewer: UserID) async -> CircleSnapshot {
        snapshots[viewer] ?? CircleSnapshot()
    }

    public func save(_ snapshot: CircleSnapshot, viewer: UserID) async {
        snapshots[viewer] = snapshot
    }
}

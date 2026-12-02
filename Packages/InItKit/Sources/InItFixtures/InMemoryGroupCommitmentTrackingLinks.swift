import Foundation
import InItCore

/// Tracking links held in memory: previews, tests and a build with no persistent store.
public actor InMemoryGroupCommitmentTrackingLinks: GroupCommitmentTrackingLinking, LocalDataWiping {
    private var stored: [String: GroupCommitmentTrackingLink]

    public init(_ links: [GroupCommitmentTrackingLink] = []) {
        stored = Dictionary(links.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    private static func id(_ commitmentID: GroupCommitmentID, _ user: UserID) -> String {
        GroupCommitmentTrackingLink(commitmentID: commitmentID, userID: user, source: nil).id
    }

    public func link(for commitmentID: GroupCommitmentID, user: UserID) async -> GroupCommitmentTrackingLink? {
        stored[Self.id(commitmentID, user)]
    }

    public func links(for user: UserID) async -> [GroupCommitmentTrackingLink] {
        stored.values.filter { $0.userID == user }.sorted { $0.id < $1.id }
    }

    public func setLink(_ link: GroupCommitmentTrackingLink) async {
        stored[link.id] = link
    }

    public func removeLink(commitmentID: GroupCommitmentID, user: UserID) async {
        stored[Self.id(commitmentID, user)] = nil
    }

    public func wipeLocalData(for userID: UserID) async {
        stored = stored.filter { $0.value.userID != userID }
    }
}

import Foundation

/// Which of this person's own tracking sources feeds one group commitment on this device. `nil` means by hand.
/// Stored per user on the device; never uploaded. The server only ever sees derived daily contributions.
public struct GroupCommitmentTrackingLink: Sendable, Codable, Hashable, Identifiable {
    public let commitmentID: GroupCommitmentID
    public let userID: UserID
    public var source: TrackingSourceID?

    public init(commitmentID: GroupCommitmentID, userID: UserID, source: TrackingSourceID?) {
        self.commitmentID = commitmentID
        self.userID = userID
        self.source = source
    }

    public var id: String {
        "\(userID.description)|\(commitmentID.rawValue.uuidString)"
    }
}

public protocol GroupCommitmentTrackingLinking: Sendable {
    func link(for commitmentID: GroupCommitmentID, user: UserID) async -> GroupCommitmentTrackingLink?
    func links(for user: UserID) async -> [GroupCommitmentTrackingLink]
    func setLink(_ link: GroupCommitmentTrackingLink) async
    func removeLink(commitmentID: GroupCommitmentID, user: UserID) async
}

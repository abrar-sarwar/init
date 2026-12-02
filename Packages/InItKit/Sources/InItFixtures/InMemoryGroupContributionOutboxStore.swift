import Foundation
import InItCore

/// The automatic-contribution outbox held in memory, for previews and tests. One outbox per user.
public actor InMemoryGroupContributionOutboxStore: GroupContributionOutboxStoring, LocalDataWiping {
    private var outboxes: [UserID: GroupContributionOutbox] = [:]

    public init() {}

    public func outbox(for user: UserID) async -> GroupContributionOutbox {
        outboxes[user] ?? GroupContributionOutbox()
    }

    public func update(for user: UserID, _ change: @Sendable (inout GroupContributionOutbox) -> Void) async {
        var value = outboxes[user] ?? GroupContributionOutbox()
        change(&value)
        outboxes[user] = value
    }

    public func wipeLocalData(for userID: UserID) async {
        outboxes[userID] = nil
    }
}

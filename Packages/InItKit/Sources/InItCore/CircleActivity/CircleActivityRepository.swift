import Foundation

/// One entry of a circle's feed with its reactions, ready to show.
public struct ActivityFeedItem: Identifiable, Sendable, Hashable {
    public let event: CircleActivityEvent
    public let actorName: String?
    public let reactionCounts: [ReactionKind: Int]
    /// The kinds the viewer has given on this event.
    public let viewerReactions: Set<ReactionKind>

    public init(event: CircleActivityEvent, actorName: String?, reactionCounts: [ReactionKind: Int], viewerReactions: Set<ReactionKind>) {
        self.event = event
        self.actorName = actorName
        self.reactionCounts = reactionCounts
        self.viewerReactions = viewerReactions
    }

    public var id: UUID {
        event.id
    }

    public var totalReactions: Int {
        reactionCounts.values.reduce(0, +)
    }
}

/// A circle's activity: events, lightweight reactions, encouragement, preferences and what's unread.
/// Every operation acts as `viewer`, and a circle the viewer isn't in is never answered.
public protocol CircleActivityRepository: Sendable {
    /// Stores the event once per idempotency key. Returns `false` when it already existed or the person
    /// has chosen not to share that kind. A member-about event may only be published by that member.
    func publish(_ event: CircleActivityEvent, viewer: UserID) async throws -> Bool
    /// Newest first. Hides people hidden from the viewer, kinds they've hidden, and deleted accounts' own events.
    func feed(circleID: CircleID, viewer: UserID, limit: Int) async throws -> [ActivityFeedItem]
    func setReaction(_ kind: ReactionKind, on eventID: UUID, in circleID: CircleID, isOn: Bool, viewer: UserID) async throws
    func encourage(
        _ preset: EncouragementPreset,
        to recipient: UserID,
        in circleID: CircleID,
        commitmentID: GroupCommitmentID?,
        viewer: UserID
    ) async throws
    func encouragementsReceived(in circleID: CircleID, viewer: UserID) async throws -> [Encouragement]
    func preference(for circleID: CircleID, viewer: UserID) async throws -> CircleNotificationPreference
    func setPreference(_ preference: CircleNotificationPreference, viewer: UserID) async throws
    func markRead(circleID: CircleID, viewer: UserID) async throws
    func unreadCounts(viewer: UserID) async throws -> [CircleID: Int]
}

/// Turns what just changed in a commitment into feed events. Pure, and idempotent by key, so calling it
/// twice for the same change publishes the same events once. The achievement publisher builds its own
/// events with `CircleActivityEvent.achievementUnlocked` and sends them through `CircleActivityRepository`.
public enum CommitmentEventDeriver {
    public static func events(
        for contribution: CommitmentContribution,
        by participation: CommitmentParticipation,
        commitment: GroupCommitment,
        circleID: CircleID,
        before: CommitmentProgress,
        after: CommitmentProgress,
        now: Date
    ) -> [CircleActivityEvent] {
        var events: [CircleActivityEvent] = []
        if CommitmentEngine.isKept(contribution, participation: participation, commitment: commitment) {
            events.append(.memberCompleted(commitment, circleID: circleID, member: contribution.userID, day: contribution.day, at: now))
        }
        if commitment.mode == .together {
            let period: LocalDay? = commitment.targetPeriod == .weekly ? contribution.day.weekStart : nil
            for percent in after.milestones where !before.milestones.contains(percent) && percent < 100 {
                events.append(.milestone(commitment, circleID: circleID, percent: percent, periodStart: period, at: now))
            }
            if after.isComplete, !before.isComplete {
                events.append(.challengeCompleted(commitment, circleID: circleID, at: now))
            }
        }
        return events
    }
}

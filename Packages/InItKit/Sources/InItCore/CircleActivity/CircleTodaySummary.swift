import Foundation

/// A compact look at one circle for the Today screen: who is in it, how today is going, what is
/// running and what was just accomplished. Plain data; the Today screen decides how to draw it.
public struct CircleTodaySummary: Identifiable, Sendable, Hashable {
    public struct ActiveCommitment: Identifiable, Sendable, Hashable {
        public let id: GroupCommitmentID
        public let title: String
        public let mode: CommitmentMode
        public let fraction: Double

        public init(id: GroupCommitmentID, title: String, mode: CommitmentMode, fraction: Double) {
            self.id = id
            self.title = title
            self.mode = mode
            self.fraction = fraction
        }
    }

    public struct Accomplishment: Identifiable, Sendable, Hashable {
        public let id: UUID
        public let kind: CircleActivityKind
        public let actorName: String?
        public let title: String?
        public let milestonePercent: Int?
        public let occurredAt: Date

        public init(id: UUID, kind: CircleActivityKind, actorName: String?, title: String?, milestonePercent: Int?, occurredAt: Date) {
            self.id = id
            self.kind = kind
            self.actorName = actorName
            self.title = title
            self.milestonePercent = milestonePercent
            self.occurredAt = occurredAt
        }
    }

    public let circleID: CircleID
    public let name: String
    /// People to draw as avatars, never including anyone hidden from the viewer. Capped by the provider.
    public let memberIDs: [UserID]
    public let memberCount: Int
    /// Share of members expected today who have kept today. `nil` when nobody is expected to do anything today.
    public let dailyProgress: Double?
    public let activeCommitments: [ActiveCommitment]
    public let recentAccomplishments: [Accomplishment]
    public let unreadCount: Int
    public let lastActivityAt: Date?
    /// The viewer has a commitment here that is still open today.
    public let viewerHasOpenCommitmentToday: Bool
    public let notificationLevel: NotificationLevel

    public var id: CircleID {
        circleID
    }

    public init(
        circleID: CircleID,
        name: String,
        memberIDs: [UserID],
        memberCount: Int,
        dailyProgress: Double?,
        activeCommitments: [ActiveCommitment],
        recentAccomplishments: [Accomplishment],
        unreadCount: Int,
        lastActivityAt: Date?,
        viewerHasOpenCommitmentToday: Bool,
        notificationLevel: NotificationLevel = .mentionsAndMilestones
    ) {
        self.circleID = circleID
        self.name = name
        self.memberIDs = memberIDs
        self.memberCount = memberCount
        self.dailyProgress = dailyProgress
        self.activeCommitments = activeCommitments
        self.recentAccomplishments = recentAccomplishments
        self.unreadCount = unreadCount
        self.lastActivityAt = lastActivityAt
        self.viewerHasOpenCommitmentToday = viewerHasOpenCommitmentToday
        self.notificationLevel = notificationLevel
    }
}

/// Which circles deserve room on Today. Pure and deterministic.
public enum CircleRelevance {
    /// Higher is more relevant. A circle needing the viewer today beats one that merely has news, and
    /// recent life beats old.
    public static func score(_ summary: CircleTodaySummary, now: Date) -> Double {
        var score = 0.0
        if summary.viewerHasOpenCommitmentToday {
            score += 50
        }
        score += Double(min(summary.unreadCount, 10)) * 3
        score += Double(min(summary.activeCommitments.count, 3)) * 5
        if let progress = summary.dailyProgress, progress >= 0.5, progress < 1 {
            // Nearly there: a nudge is worth the most.
            score += 8
        }
        if let last = summary.lastActivityAt {
            let hours = max(0, now.timeIntervalSince(last)) / 3600
            switch hours {
            case ..<6: score += 20
            case ..<24: score += 10
            case ..<72: score += 4
            default: break
            }
        }
        return score
    }

    /// The most relevant circles, best first. Muted circles appear only when they need the viewer today,
    /// never because of unread chatter. Ties break by name, then id, so the order never flickers.
    public static func rank(_ summaries: [CircleTodaySummary], now: Date, limit: Int? = nil) -> [CircleTodaySummary] {
        let eligible = summaries.filter { $0.notificationLevel != .muted || $0.viewerHasOpenCommitmentToday }
        let scored = eligible.map { summary -> (CircleTodaySummary, Double) in
            let base = score(summary, now: now)
            let mutedPenalty = summary.notificationLevel == .muted ? Double(min(summary.unreadCount, 10)) * 3 : 0
            return (summary, base - mutedPenalty)
        }
        let ordered = scored.sorted {
            if $0.1 != $1.1 {
                return $0.1 > $1.1
            }
            if $0.0.name != $1.0.name {
                return $0.0.name.localizedCaseInsensitiveCompare($1.0.name) == .orderedAscending
            }
            return $0.0.circleID.description < $1.0.circleID.description
        }.map(\.0)
        return limit.map { Array(ordered.prefix($0)) } ?? ordered
    }
}

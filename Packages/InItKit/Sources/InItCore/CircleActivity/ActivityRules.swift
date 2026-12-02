import Foundation

/// The fixed, small set of reactions. No free text, no counts of "how much", nothing to compete on.
public enum ReactionKind: String, Sendable, Codable, CaseIterable, Hashable, Identifiable {
    case cheer
    case heart
    case fire
    case clap
    case strong

    public var id: String {
        rawValue
    }

    public var emoji: String {
        switch self {
        case .cheer: "🎉"
        case .heart: "💚"
        case .fire: "🔥"
        case .clap: "👏"
        case .strong: "💪"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .cheer: "Celebrate"
        case .heart: "Love"
        case .fire: "On fire"
        case .clap: "Applause"
        case .strong: "Strong"
        }
    }
}

public struct EventReaction: Sendable, Codable, Hashable {
    public let eventID: UUID
    public let userID: UserID
    public let kind: ReactionKind
    public let createdAt: Date

    public init(eventID: UUID, userID: UserID, kind: ReactionKind, createdAt: Date) {
        self.eventID = eventID
        self.userID = userID
        self.kind = kind
        self.createdAt = createdAt
    }
}

/// Words a member can send another to say "I'm with you". Fixed, kind and short: no free text to be
/// unkind with, and nothing about a miss.
public enum EncouragementPreset: String, Sendable, Codable, CaseIterable, Hashable, Identifiable {
    case youGotThis
    case proudOfYou
    case keepGoing
    case here
    case letsDoItTogether

    public var id: String {
        rawValue
    }

    public var text: String {
        switch self {
        case .youGotThis: "You've got this."
        case .proudOfYou: "Proud of you."
        case .keepGoing: "Keep going, one day at a time."
        case .here: "I'm here if you need me."
        case .letsDoItTogether: "Let's do it together today."
        }
    }
}

public struct Encouragement: Sendable, Codable, Hashable, Identifiable {
    public let id: UUID
    public let circleID: CircleID
    public let senderID: UserID
    public let recipientID: UserID
    public let commitmentID: GroupCommitmentID?
    public let preset: EncouragementPreset
    public let sentAt: Date

    public init(
        id: UUID = UUID(),
        circleID: CircleID,
        senderID: UserID,
        recipientID: UserID,
        commitmentID: GroupCommitmentID? = nil,
        preset: EncouragementPreset,
        sentAt: Date
    ) {
        self.id = id
        self.circleID = circleID
        self.senderID = senderID
        self.recipientID = recipientID
        self.commitmentID = commitmentID
        self.preset = preset
        self.sentAt = sentAt
    }
}

public enum NotificationLevel: String, Sendable, Codable, CaseIterable, Hashable, Identifiable {
    case all
    case mentionsAndMilestones
    case muted

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .all: "Everything"
        case .mentionsAndMilestones: "Mentions and milestones"
        case .muted: "Muted"
        }
    }
}

/// How one person wants to hear from one circle. Quiet by default.
public struct CircleNotificationPreference: Sendable, Codable, Hashable {
    public var circleID: CircleID
    public var level: NotificationLevel
    /// Kinds this person doesn't want to see or be told about from this circle.
    public var hiddenKinds: Set<CircleActivityKind>
    /// Kinds this person doesn't want published about them.
    public var unsharedKinds: Set<CircleActivityKind>

    public init(
        circleID: CircleID,
        level: NotificationLevel = .mentionsAndMilestones,
        hiddenKinds: Set<CircleActivityKind> = [],
        unsharedKinds: Set<CircleActivityKind> = []
    ) {
        self.circleID = circleID
        self.level = level
        self.hiddenKinds = hiddenKinds
        self.unsharedKinds = unsharedKinds
    }

    public func notifies(_ kind: CircleActivityKind, isMention: Bool) -> Bool {
        guard !hiddenKinds.contains(kind) else { return false }
        switch level {
        case .all: return true
        case .mentionsAndMilestones: return isMention || kind == .milestoneReached || kind == .challengeCompleted
        case .muted: return false
        }
    }

    public func shares(_ kind: CircleActivityKind) -> Bool {
        !unsharedKinds.contains(kind)
    }
}

public enum ActivityRules {
    /// Reactions one person can give in a day, across all circles. Generous for real use, closed to spam.
    public static let reactionsPerDay = 40
    /// Encouragements one person can send in a day, and to any one person.
    public static let encouragementsPerDay = 5
    public static let encouragementsPerRecipientPerDay = 1

    public enum ReactionVerdict: Sendable, Hashable {
        case allowed
        case alreadyGiven
        case ownEvent
        case dailyLimit
    }

    private static func utcDay(_ instant: Date) -> LocalDay {
        MemberCalendar.localDay(of: instant, timeZoneID: "UTC")
    }

    /// One reaction per person per event per kind; none on your own event; a daily ceiling. Reactions earn
    /// nothing, so there is nothing to farm.
    public static func reaction(
        _ kind: ReactionKind,
        by user: UserID,
        on event: CircleActivityEvent,
        existing: [EventReaction],
        now: Date
    ) -> ReactionVerdict {
        if event.actorID == user {
            return .ownEvent
        }
        if existing.contains(where: { $0.eventID == event.id && $0.userID == user && $0.kind == kind }) {
            return .alreadyGiven
        }
        let today = utcDay(now)
        if existing.count(where: { $0.userID == user && utcDay($0.createdAt) == today }) >= reactionsPerDay {
            return .dailyLimit
        }
        return .allowed
    }

    public enum EncouragementVerdict: Sendable, Hashable {
        case allowed
        case toSelf
        case alreadyEncouragedToday
        case dailyLimit
    }

    public static func encouragement(
        from sender: UserID,
        to recipient: UserID,
        existing: [Encouragement],
        now: Date
    ) -> EncouragementVerdict {
        if sender == recipient {
            return .toSelf
        }
        let today = utcDay(now)
        let sentToday = existing.filter { $0.senderID == sender && utcDay($0.sentAt) == today }
        if sentToday.count >= encouragementsPerDay {
            return .dailyLimit
        }
        if sentToday.count(where: { $0.recipientID == recipient }) >= encouragementsPerRecipientPerDay {
            return .alreadyEncouragedToday
        }
        return .allowed
    }

    /// Events the viewer hasn't seen: newer than their read mark, by someone else, not from a person hidden
    /// from them, and of a kind they haven't hidden.
    public static func unreadCount(
        events: [CircleActivityEvent],
        readAt: Date?,
        viewer: UserID,
        hidden: Set<UserID>,
        hiddenKinds: Set<CircleActivityKind>
    ) -> Int {
        events.count { event in
            guard event.actorID != viewer, !hiddenKinds.contains(event.kind) else { return false }
            if let actor = event.actorID, hidden.contains(actor) {
                return false
            }
            return readAt.map { event.occurredAt > $0 } ?? true
        }
    }

    /// Whether an event may be shown to `viewer` at all.
    public static func isVisible(
        _ event: CircleActivityEvent,
        to viewer: UserID,
        hidden: Set<UserID>,
        hiddenKinds: Set<CircleActivityKind>
    ) -> Bool {
        if hiddenKinds.contains(event.kind) {
            return false
        }
        if let actor = event.actorID, hidden.contains(actor) {
            return false
        }
        // Someone's deleted account leaves no trace of what they personally did.
        return event.actorID != nil || event.kind.isAboutTheCircle || event.isCircleAchievement
    }
}

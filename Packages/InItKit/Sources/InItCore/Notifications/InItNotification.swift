import Foundation

/// What a notification is about. Raw values are shared with the server (`notifications.kind`, migration 0032) and with the
/// `init.kind` key of a push payload, so they never change.
public enum NotificationKind: String, Sendable, Codable, CaseIterable, Hashable {
    case goalReminder = "goal_reminder"
    case friendRequest = "friend_request"
    case friendAccepted = "friend_accepted"
    case circleInvitation = "circle_invitation"
    case circleJoinRequest = "circle_join_request"
    case circleMessage = "circle_message"
    case directMessage = "direct_message"
    case sharedGoal = "shared_goal"
    case accountability
    case focusComplete = "focus_complete"
    case weeklySummary = "weekly_summary"
    case achievement
    case milestone
    case challengeUpdate = "challenge_update"
    case milo
    /// Level 1: the app confirming something the person just did ("Saved"). In-app only, never stored or pushed.
    case confirmation

    public var category: NotificationCategory {
        switch self {
        // Matches the server's mapping (migration 0032). Shared-goal discoveries are social, not AI: they aren't behind
        // the opt-in "Smart timing" switch.
        case .friendRequest, .friendAccepted, .directMessage, .sharedGoal: .social
        case .circleInvitation, .circleJoinRequest, .circleMessage, .accountability, .challengeUpdate, .milestone: .circles
        case .goalReminder: .goals
        case .focusComplete: .focus
        case .weeklySummary: .summaries
        case .achievement: .achievements
        case .milo: .milo
        case .confirmation: .system
        }
    }

    public var level: PresentationLevel {
        switch self {
        case .confirmation: .micro
        case .achievement: .achievement
        // A circle passing 25 or 50 percent is news, not a full-screen moment. Level 4 is reserved for unlocks that
        // `AchievementDefinition.isMajorMilestone` picks out.
        default: .social
        }
    }

    /// Content that can say something private on a lock screen: a message, a goal in a sensitive area of life.
    public var isSensitive: Bool {
        self == .directMessage || self == .goalReminder
    }

    /// Something the person set up or started themselves (a reminder they chose, a session they began). Quiet hours and
    /// daily caps don't apply to it, and no advice may hold it back.
    public var isPersonRequested: Bool {
        self == .goalReminder || self == .focusComplete || self == .confirmation
    }

    /// Someone is waiting on an answer. Never suppressed by advice, only by the person's own switches.
    public var awaitsAnswer: Bool {
        self == .friendRequest || self == .circleInvitation || self == .circleJoinRequest || self == .directMessage
            || self == .circleMessage
    }

    /// The least time between two of these about the same person or circle. Inside it, the second one is folded into the
    /// first instead of interrupting again.
    public var cooldown: TimeInterval {
        switch self {
        case .confirmation, .focusComplete, .goalReminder, .friendRequest, .circleInvitation, .achievement, .milestone: 0
        case .directMessage, .circleMessage: 120
        case .friendAccepted, .circleJoinRequest: 600
        case .accountability, .challengeUpdate: 1800
        case .sharedGoal, .milo: 6 * 3600
        case .weeklySummary: 5 * 86_400
        }
    }
}

/// The switches a person has in Notification settings. Raw values match `notifications.category` on the server.
public enum NotificationCategory: String, Sendable, Codable, CaseIterable, Hashable {
    case social
    case circles
    case goals
    case milo
    case achievements
    case recommendations
    case summaries
    case focus
    /// The app's own confirmations. Always on.
    case system
}

/// How loudly something is presented inside the app.
public enum PresentationLevel: Int, Sendable, Codable, Comparable, CaseIterable {
    /// A small pop-up that confirms an ordinary action and fades on its own.
    case micro = 1
    /// A floating card from the top: a person, a circle, an update.
    case social = 2
    /// A celebration card with Milo's reaction: an achievement, a commitment kept.
    case achievement = 3
    /// The full-screen moment, kept for genuinely big things (30 days, 100 days, a circle finishing a challenge).
    case milestone = 4

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The picture on a notification. Never an emoji: a person, a circle, Milo, or a drawn badge.
public enum NotificationArtwork: Sendable, Codable, Hashable {
    case milo(MiloMood)
    case person(name: String, avatarURL: URL?)
    case circle(id: CircleID?, name: String)
    case achievement(artworkID: String, symbolName: String)
    case symbol(String)
}

/// An action that can be taken straight from a notification, without opening anything.
public enum NotificationAction: String, Sendable, Codable, Hashable, CaseIterable {
    case acceptFriend
    case declineFriend
    case joinCircle
    case cheer
    case view
    /// Outside the app only: answer a message from the notification (the text comes with the response).
    case reply
    /// Outside the app only: the same reminder again in an hour.
    case later

    public var title: String {
        switch self {
        case .acceptFriend: "Accept"
        case .declineFriend: "Not now"
        case .joinCircle: "Join"
        case .cheer: "Cheer"
        case .view: "View"
        case .reply: "Reply"
        case .later: "In an hour"
        }
    }
}

/// One notification: shown as a banner, kept in the notification center, possibly delivered as a push.
public struct InItNotification: Identifiable, Sendable, Codable, Hashable {
    public let id: String
    public let kind: NotificationKind
    public var title: String
    public var body: String
    public var artwork: NotificationArtwork
    public var destination: NotificationDestination?
    public let createdAt: Date
    /// Two notifications with the same key are the same notification, wherever they came from (a push and the server's
    /// history, a local reminder planned twice).
    public let dedupeKey: String
    public var actorID: UserID?
    public var circleID: CircleID?
    public var readAt: Date?
    public var actions: [NotificationAction]
    /// How many updates were folded into this one (a burst from the same circle becomes one banner).
    public var foldedCount: Int
    /// Who a push was addressed to, when it says. Actions are refused when that isn't the person signed in now (the
    /// phone switched accounts after it was sent).
    public var recipientID: UserID?

    public init(
        id: String = UUID().uuidString,
        kind: NotificationKind,
        title: String,
        body: String = "",
        artwork: NotificationArtwork,
        destination: NotificationDestination? = nil,
        createdAt: Date,
        dedupeKey: String? = nil,
        actorID: UserID? = nil,
        circleID: CircleID? = nil,
        readAt: Date? = nil,
        actions: [NotificationAction] = [],
        foldedCount: Int = 1,
        recipientID: UserID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.artwork = artwork
        self.destination = destination
        self.createdAt = createdAt
        self.dedupeKey = dedupeKey ?? id
        self.actorID = actorID
        self.circleID = circleID
        self.readAt = readAt
        self.actions = actions
        self.foldedCount = foldedCount
        self.recipientID = recipientID
    }

    public var category: NotificationCategory {
        kind.category
    }

    public var level: PresentationLevel {
        kind.level
    }

    public var isRead: Bool {
        readAt != nil
    }

    /// Updates sharing this key arrive in a burst and are folded together: same kind, same person or circle.
    public var groupKey: String {
        "\(kind.rawValue)|\(circleID?.description ?? actorID?.description ?? "-")"
    }
}

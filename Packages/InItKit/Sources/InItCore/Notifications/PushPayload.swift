import Foundation

/// Reads the `init` dictionary of a push (or of a local notification's `userInfo`). The keys are a contract with the
/// `send-push` Edge Function (docs/NOTIFICATIONS_BACKEND.md):
///
/// ```json
/// {"aps": {"alert": {"title": "...", "body": "..."}, ...},
///  "init": {"v": 1, "id": "...", "kind": "friend_request", "category": "social", "link": "initapp://friends",
///           "actor_id": "...", "actor_name": "...", "circle_id": "...", "circle_name": "...", "dedupe": "..."}}
/// ```
///
/// Anything malformed is ignored rather than guessed at: an unknown kind, a missing id, a link that isn't ours.
public enum PushPayload {
    public static let key = "init"
    public static let version = 1

    /// iOS notification category identifiers registered by the app. Each decides the buttons under a notification and
    /// which expanded view the content extension draws. The same mapping lives in `send-push` (`apsCategory`).
    public enum Category: String, Sendable, CaseIterable {
        case friendRequest = "FRIEND_REQUEST"
        case circleInvite = "CIRCLE_INVITE"
        case message = "MESSAGE"
        case progress = "PROGRESS"
        case achievement = "ACHIEVEMENT"
        case reminder = "REMINDER"
        case general = "GENERAL"

        public init(kind: NotificationKind) {
            switch kind {
            case .friendRequest: self = .friendRequest
            case .circleInvitation: self = .circleInvite
            case .directMessage, .circleMessage: self = .message
            case .friendAccepted, .circleJoinRequest, .sharedGoal, .accountability, .challengeUpdate, .milestone:
                self = .progress
            case .achievement: self = .achievement
            case .goalReminder, .milo, .focusComplete: self = .reminder
            case .weeklySummary, .confirmation: self = .general
            }
        }

        /// The buttons under a notification of this category, in order.
        public var actions: [NotificationAction] {
            switch self {
            case .friendRequest: [.acceptFriend, .declineFriend]
            case .circleInvite: [.joinCircle]
            case .message: [.reply]
            case .progress: [.cheer]
            case .reminder: [.later]
            case .achievement, .general: []
            }
        }
    }

    public static func notification(
        userInfo: [AnyHashable: Any], title: String, body: String, receivedAt: Date
    ) -> InItNotification? {
        guard let info = userInfo[key] as? [String: Any],
              let id = info["id"] as? String, !id.isEmpty,
              let kindRaw = info["kind"] as? String, let kind = NotificationKind(rawValue: kindRaw), kind != .confirmation
        else { return nil }
        let rich = PushRichContent(userInfo: userInfo)
        // An id, never shown: needed to answer (reply, accept) even when previews keep names and faces private.
        let actorID = (info["actor_id"] as? String).flatMap(UUID.init(uuidString:)).map(UserID.init)
        let circleID = (info["circle_id"] as? String).flatMap(UUID.init(uuidString:)).map(CircleID.init)
        return InItNotification(
            id: id,
            kind: kind,
            title: title,
            body: body,
            artwork: artwork(for: kind, rich: rich, circleID: circleID),
            destination: (info["link"] as? String).flatMap(NotificationDestination.init(link:)),
            createdAt: receivedAt,
            dedupeKey: (info["dedupe"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
            actorID: actorID,
            circleID: circleID,
            actions: defaultActions(for: kind),
            recipientID: rich.recipient
        )
    }

    /// The picture for a push: the achievement's badge, the circle, the person, or InIt's own art for the kind.
    public static func artwork(for kind: NotificationKind, rich: PushRichContent, circleID: CircleID?) -> NotificationArtwork {
        if kind == .achievement, let artworkID = rich.achievementArtworkID {
            return .achievement(artworkID: artworkID, symbolName: "star.fill")
        }
        if rich.isPrivate {
            return defaultArtwork(for: kind)
        }
        if let circleName = rich.circleName, kind.category == .circles {
            return .circle(id: circleID, name: circleName)
        }
        if let actorName = rich.actorName {
            return .person(name: actorName, avatarURL: rich.actorAvatar)
        }
        if let mood = rich.miloMood {
            return .milo(mood)
        }
        return defaultArtwork(for: kind)
    }

    /// The `init` dictionary for a notification the device schedules itself (a reminder, a focus alert), so a tap on it
    /// is routed exactly like a push.
    public static func userInfo(for notification: InItNotification, rich: PushRichContent? = nil) -> [String: Any] {
        var info: [String: Any] = rich?.userInfoFields ?? [:]
        info.merge([
            "v": version, "id": notification.id, "kind": notification.kind.rawValue,
            "category": notification.category.rawValue, "dedupe": notification.dedupeKey,
        ]) { _, new in new }
        if let link = notification.destination?.url.absoluteString {
            info["link"] = link
        }
        return [key: info]
    }

    public static func defaultArtwork(for kind: NotificationKind) -> NotificationArtwork {
        switch kind {
        case .goalReminder: .milo(.happy)
        case .focusComplete: .milo(.cheering)
        case .achievement, .milestone: .milo(.cheering)
        case .milo: .milo(.happy)
        case .weeklySummary: .symbol("calendar")
        case .sharedGoal: .symbol("point.3.connected.trianglepath.dotted")
        case .friendRequest, .friendAccepted: .symbol("person.crop.circle.badge.plus")
        case .directMessage, .circleMessage: .symbol("bubble.left.and.bubble.right")
        default: .symbol("person.3")
        }
    }

    public static func defaultActions(for kind: NotificationKind) -> [NotificationAction] {
        switch kind {
        case .friendRequest: [.acceptFriend, .declineFriend]
        case .accountability, .challengeUpdate: [.cheer]
        default: []
        }
    }
}

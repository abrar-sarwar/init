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

    /// iOS notification category identifiers registered by the app.
    public enum Category: String, Sendable, CaseIterable {
        case friendRequest = "FRIEND_REQUEST"
        case circleInvite = "CIRCLE_INVITE"
        case general = "GENERAL"

        public init(kind: NotificationKind) {
            switch kind {
            case .friendRequest: self = .friendRequest
            case .circleInvitation, .circleJoinRequest: self = .circleInvite
            default: self = .general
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
        let actorID = (info["actor_id"] as? String).flatMap(UUID.init(uuidString:)).map(UserID.init)
        let circleID = (info["circle_id"] as? String).flatMap(UUID.init(uuidString:)).map(CircleID.init)
        let actorName = (info["actor_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let circleName = (info["circle_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let artwork: NotificationArtwork = if let circleName, kind.category == .circles {
            .circle(id: circleID, name: circleName)
        } else if let actorName {
            .person(name: actorName, avatarURL: nil)
        } else {
            defaultArtwork(for: kind)
        }
        return InItNotification(
            id: id,
            kind: kind,
            title: title,
            body: body,
            artwork: artwork,
            destination: (info["link"] as? String).flatMap(NotificationDestination.init(link:)),
            createdAt: receivedAt,
            dedupeKey: (info["dedupe"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
            actorID: actorID,
            circleID: circleID,
            actions: defaultActions(for: kind)
        )
    }

    /// The `init` dictionary for a notification the device schedules itself (a reminder, a focus alert), so a tap on it
    /// is routed exactly like a push.
    public static func userInfo(for notification: InItNotification) -> [String: Any] {
        var info: [String: Any] = [
            "v": version, "id": notification.id, "kind": notification.kind.rawValue,
            "category": notification.category.rawValue, "dedupe": notification.dedupeKey,
        ]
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

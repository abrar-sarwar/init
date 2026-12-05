import Foundation

/// Where a notification takes the person. Encoded as an `initapp://` link so the server, a push payload, a local
/// reminder and an in-app banner all point at content the same way.
public enum NotificationDestination: Sendable, Codable, Hashable {
    case today
    case goal(GoalID)
    case circle(CircleID)
    case friends
    case messages
    case notifications
    case milo
    case achievements
    case focus
    case commitment(GroupCommitmentID)
    case notificationSettings

    public static let scheme = "initapp"

    public var url: URL {
        // Every component is a fixed word or a UUID, so the string is always a valid URL.
        URL(string: "\(Self.scheme)://\(path)")!
    }

    private var path: String {
        switch self {
        case .today: "today"
        case let .goal(id): "goal/\(id)"
        case let .circle(id): "circle/\(id)"
        case .friends: "friends"
        case .messages: "messages"
        case .notifications: "notifications"
        case .milo: "milo"
        case .achievements: "achievements"
        case .focus: "focus"
        case let .commitment(id): "commitment/\(id)"
        case .notificationSettings: "settings/notifications"
        }
    }

    /// `nil` for anything that isn't one of ours, including a well-formed link with an id that isn't a UUID. An unknown
    /// link is ignored rather than guessed at.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host()?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        func uuid() -> UUID? {
            parts.count == 1 ? UUID(uuidString: parts[0]) : nil
        }
        switch host {
        case "today" where parts.isEmpty: self = .today
        case "friends" where parts.isEmpty: self = .friends
        case "messages" where parts.isEmpty: self = .messages
        case "notifications" where parts.isEmpty: self = .notifications
        case "milo" where parts.isEmpty: self = .milo
        case "achievements" where parts.isEmpty: self = .achievements
        case "focus" where parts.isEmpty: self = .focus
        case "settings" where parts == ["notifications"]: self = .notificationSettings
        case "goal": guard let id = uuid() else { return nil }
            self = .goal(GoalID(id))
        case "circle": guard let id = uuid() else { return nil }
            self = .circle(CircleID(id))
        case "commitment": guard let id = uuid() else { return nil }
            self = .commitment(GroupCommitmentID(id))
        default: return nil
        }
    }

    public init?(link: String) {
        guard let url = URL(string: link) else { return nil }
        self.init(url: url)
    }
}

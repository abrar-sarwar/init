import Foundation

/// Where a notification was shown.
public enum NotificationChannel: String, Sendable, Codable, Hashable {
    /// A banner or pop-up inside the open app.
    case inApp
    /// The lock screen or notification list, delivered by the system.
    case system
}

/// That a notification was put in front of the person, kept so later ones can be deduplicated, cooled down and capped.
public struct DeliveryRecord: Sendable, Codable, Hashable {
    public let dedupeKey: String
    public let groupKey: String
    public let kind: NotificationKind
    public let channel: NotificationChannel
    public let at: Date

    public init(dedupeKey: String, groupKey: String, kind: NotificationKind, channel: NotificationChannel, at: Date) {
        self.dedupeKey = dedupeKey
        self.groupKey = groupKey
        self.kind = kind
        self.channel = channel
        self.at = at
    }

    public init(_ notification: InItNotification, channel: NotificationChannel, at: Date) {
        self.init(
            dedupeKey: notification.dedupeKey, groupKey: notification.groupKey, kind: notification.kind, channel: channel, at: at
        )
    }
}

/// What the person did with a notification. Counts only: which kinds are useful to them, never what they said.
public enum NotificationResponse: String, Sendable, Codable, Hashable {
    case opened
    case dismissed
    case ignored
}

public struct EngagementRecord: Sendable, Codable, Hashable {
    public let kind: NotificationKind
    public let response: NotificationResponse
    public let at: Date

    public init(kind: NotificationKind, response: NotificationResponse, at: Date) {
        self.kind = kind
        self.response = response
        self.at = at
    }
}

/// One account's notifications on this device: the history the notification center shows, what was delivered (for
/// deduplication and limits) and how the person responded (for the advisory layer). Pure value with pure rules.
public struct NotificationBook: Sendable, Codable, Hashable {
    public private(set) var items: [InItNotification] = []
    public private(set) var deliveries: [DeliveryRecord] = []
    public private(set) var engagement: [EngagementRecord] = []
    public var preferences = NotificationPreferences()

    /// History kept: the newest items, and nothing older than this.
    public static let maximumItems = 200
    public static let retention: TimeInterval = 60 * 86_400
    /// Delivery and engagement logs are only needed for limits and learning.
    public static let logRetention: TimeInterval = 30 * 86_400

    public init() {}

    /// Adds a notification to the history. Returns `false`, and changes nothing, when one with the same dedupe key is
    /// already there. Confirmations are never stored.
    @discardableResult
    public mutating func record(_ notification: InItNotification) -> Bool {
        guard notification.kind != .confirmation, !items.contains(where: { $0.dedupeKey == notification.dedupeKey }) else {
            return false
        }
        items.append(notification)
        items.sort { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
        if items.count > Self.maximumItems {
            items.removeLast(items.count - Self.maximumItems)
        }
        return true
    }

    /// Merges what the server holds. The server's read marks win only in one direction: something read on either side
    /// stays read.
    public mutating func merge(remote: [InItNotification]) {
        for incoming in remote {
            if let index = items.firstIndex(where: { $0.dedupeKey == incoming.dedupeKey || $0.id == incoming.id }) {
                if items[index].readAt == nil, let read = incoming.readAt {
                    items[index].readAt = read
                }
            } else {
                record(incoming)
            }
        }
    }

    public mutating func markRead(_ ids: Set<String>, at date: Date) {
        for index in items.indices where ids.contains(items[index].id) && items[index].readAt == nil {
            items[index].readAt = date
        }
    }

    public mutating func markAllRead(at date: Date) {
        markRead(Set(items.map(\.id)), at: date)
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    public mutating func logDelivery(_ record: DeliveryRecord) {
        deliveries.append(record)
    }

    public mutating func logResponse(_ record: EngagementRecord) {
        engagement.append(record)
    }

    public mutating func prune(now: Date) {
        items.removeAll { now.timeIntervalSince($0.createdAt) > Self.retention }
        deliveries.removeAll { now.timeIntervalSince($0.at) > Self.logRetention }
        engagement.removeAll { now.timeIntervalSince($0.at) > Self.logRetention }
    }

    public var unreadCount: Int {
        items.filter { !$0.isRead }.count
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([InItNotification].self, forKey: .items) ?? []
        deliveries = try c.decodeIfPresent([DeliveryRecord].self, forKey: .deliveries) ?? []
        engagement = try c.decodeIfPresent([EngagementRecord].self, forKey: .engagement) ?? []
        preferences = try c.decodeIfPresent(NotificationPreferences.self, forKey: .preferences) ?? .default
    }
}

/// Keeps each account's `NotificationBook`. Local and per account; switching accounts never shows another person's.
public protocol NotificationBookStoring: Sendable {
    func book(for userID: UserID) async -> NotificationBook
    /// Applies `change` atomically and returns what it returned.
    @discardableResult
    func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout NotificationBook) -> T) async -> T
    func clear(for userID: UserID) async
}

/// The server side of notifications, where there is one: the history written by server triggers, this device's push
/// token, and the preferences the server applies before sending a push. Every call acts as `viewer`.
public protocol NotificationRemoteServicing: Sendable {
    func recent(viewer: UserID) async throws -> [InItNotification]
    func markRead(_ ids: [String], viewer: UserID) async throws
    func markAllRead(viewer: UserID) async throws
    func savePreferences(_ preferences: NotificationPreferences, timeZone: TimeZone, viewer: UserID) async throws
    func registerDevice(token: String, environment: PushEnvironment, appVersion: String, viewer: UserID) async throws
    func unregisterDevice(token: String, viewer: UserID) async throws
}

/// Which APNs gateway a device token belongs to. Development builds get sandbox tokens.
public enum PushEnvironment: String, Sendable, Codable, Hashable {
    case sandbox
    case production
}

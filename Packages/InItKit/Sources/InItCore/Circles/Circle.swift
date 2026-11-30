import Foundation

public typealias CircleID = Identifier<Circle>

/// Who can find and join a circle.
public enum CircleVisibility: String, Sendable, Codable, CaseIterable {
    /// Invite-only; not discoverable.
    case `private`
    /// Discoverable; anyone can join.
    case `public`
    /// Discoverable; joining requires approval.
    case requestOnly

    public var displayName: String {
        switch self {
        case .private: "Private"
        case .public: "Public"
        case .requestOnly: "Request to join"
        }
    }

    public var isDiscoverable: Bool {
        self != .private
    }
}

/// A group of people pursuing goals together.
public struct Circle: Identifiable, Sendable, Codable, Hashable {
    public let id: CircleID
    public var name: String
    public var tagline: String?
    public var visibility: CircleVisibility
    public let ownerID: UserID
    public var memberCount: Int
    public var focusCategories: [GoalCategory]
    /// Message of the day, shown to members. Managed by circle admins.
    public var messageOfTheDay: String?
    public let createdAt: Date

    public init(
        id: CircleID = CircleID(),
        name: String,
        tagline: String? = nil,
        visibility: CircleVisibility = .private,
        ownerID: UserID,
        memberCount: Int = 1,
        focusCategories: [GoalCategory] = [],
        messageOfTheDay: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.visibility = visibility
        self.ownerID = ownerID
        self.memberCount = memberCount
        self.focusCategories = focusCategories
        self.messageOfTheDay = messageOfTheDay
        self.createdAt = createdAt
    }
}

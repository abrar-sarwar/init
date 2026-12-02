import Foundation

public typealias CircleID = Identifier<Circle>

/// Who can find and join a circle.
public enum CircleVisibility: String, Sendable, Codable, CaseIterable {
    /// Discoverable; anyone can join.
    case `public`
    /// Discoverable; joining requires approval.
    case requestOnly
    /// Not discoverable; joined through an invite code or link.
    case inviteOnly
    /// Not discoverable; members added only by the owner.
    case `private`

    public var displayName: String {
        switch self {
        case .public: "Open"
        case .requestOnly: "Request to join"
        case .inviteOnly: "Invite only"
        case .private: "Private"
        }
    }

    public var detail: String {
        switch self {
        case .public: "Anyone can find and join."
        case .requestOnly: "Anyone can find it; you approve who joins."
        case .inviteOnly: "Hidden from Explore. People join with your invite code."
        case .private: "Hidden, with no invite code."
        }
    }

    public var symbol: String {
        switch self {
        case .public: "globe"
        case .requestOnly: "hand.raised"
        case .inviteOnly: "link"
        case .private: "lock"
        }
    }

    public var isDiscoverable: Bool {
        self == .public || self == .requestOnly
    }

    /// Whether an invite code can add a member directly.
    public var acceptsInviteCodes: Bool {
        self == .public || self == .inviteOnly
    }
}

public enum CircleMembershipRole: String, Sendable, Codable, CaseIterable {
    case owner
    case admin
    case member
}

public enum CircleMembershipStatus: Sendable, Hashable {
    case notMember
    case requested
    case member(CircleMembershipRole)

    public var isMember: Bool {
        if case .member = self {
            return true
        }
        return false
    }
}

/// A group of people pursuing goals together.
public struct Circle: Identifiable, Sendable, Codable, Hashable {
    public let id: CircleID
    public var name: String
    public var tagline: String?
    public var about: String?
    public var rules: String?
    public var visibility: CircleVisibility
    public var ownerID: UserID
    public var memberCount: Int
    public var memberLimit: Int?
    public var focusCategories: [GoalCategory]
    /// Message of the day, shown to members. Managed by circle admins.
    public var messageOfTheDay: String?
    public var themeID: String?
    /// The colour of the circle's pod. `nil` follows the theme. Never changes members' own Milos.
    public var podStyleID: String?
    /// A seasonal decoration around the pod. `nil` or an unknown id draws none.
    public var podDecorationID: String?
    /// Legacy. Circles no longer show an emoji; see `resolvedIdentity`. Kept so saved circles still decode.
    public var emoji: String?
    /// Legacy uploaded picture. `identity` supersedes it; `resolvedIdentity` reads both.
    public var avatarURL: URL?
    /// The circle's picture. `nil` on circles saved before identities existed.
    public var identity: CircleIdentity?
    public var bannerURL: URL?
    /// Join code for invite-only circles (and a shortcut for any circle).
    public var inviteCode: String
    /// Official starter communities are labelled so nobody mistakes them for organic groups.
    public var isOfficial: Bool
    /// Opt-in friendly ranking. `nil`/false = off. Ignored for sensitive circles.
    public var leaderboardEnabled: Bool?
    public let createdAt: Date

    public init(
        id: CircleID = CircleID(),
        name: String,
        tagline: String? = nil,
        about: String? = nil,
        rules: String? = nil,
        visibility: CircleVisibility = .private,
        ownerID: UserID,
        memberCount: Int = 1,
        memberLimit: Int? = nil,
        focusCategories: [GoalCategory] = [],
        messageOfTheDay: String? = nil,
        themeID: String? = nil,
        emoji: String? = nil,
        avatarURL: URL? = nil,
        bannerURL: URL? = nil,
        inviteCode: String = Circle.makeInviteCode(),
        isOfficial: Bool = false,
        leaderboardEnabled: Bool? = nil,
        createdAt: Date = Date(),
        identity: CircleIdentity? = nil
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.about = about
        self.rules = rules
        self.visibility = visibility
        self.ownerID = ownerID
        self.memberCount = memberCount
        self.memberLimit = memberLimit
        self.focusCategories = focusCategories
        self.messageOfTheDay = messageOfTheDay
        self.themeID = themeID
        self.emoji = emoji
        self.avatarURL = avatarURL
        self.bannerURL = bannerURL
        self.inviteCode = inviteCode
        self.isOfficial = isOfficial
        self.leaderboardEnabled = leaderboardEnabled
        self.createdAt = createdAt
        self.identity = identity
    }

    public var isFull: Bool {
        guard let memberLimit else { return false }
        return memberCount >= memberLimit
    }

    /// 6 unambiguous uppercase characters.
    public static func makeInviteCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0 ..< 6).map { _ in alphabet.randomElement()! })
    }
}

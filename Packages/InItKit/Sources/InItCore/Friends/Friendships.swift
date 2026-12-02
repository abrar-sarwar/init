import Foundation

/// Information a discoverable account has chosen to show to other users.
public struct FriendProfile: Identifiable, Sendable, Codable, Hashable {
    public let id: UserID
    public let handle: String
    public let displayName: String
    public let bio: String?
    public let avatarURL: URL?
    /// Reward ids of the frame and banner this person wears, as the server returned them for an accepted friend.
    public let equippedFrameID: String?
    public let equippedBannerID: String?

    public init(
        id: UserID,
        handle: String,
        displayName: String,
        bio: String? = nil,
        avatarURL: URL? = nil,
        equippedFrameID: String? = nil,
        equippedBannerID: String? = nil
    ) {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.bio = bio
        self.avatarURL = avatarURL
        self.equippedFrameID = equippedFrameID
        self.equippedBannerID = equippedBannerID
    }
}

public extension FriendProfile {
    /// The same person with the frame and banner on `profile` (what the server returned for this viewer).
    func wearing(_ profile: UserProfile) -> FriendProfile {
        FriendProfile(
            id: id, handle: handle, displayName: displayName, bio: bio, avatarURL: avatarURL,
            equippedFrameID: profile.equippedFrameID, equippedBannerID: profile.equippedBannerID
        )
    }
}

public struct FriendConnection: Identifiable, Sendable, Codable, Hashable {
    public enum Status: String, Sendable, Codable, Hashable {
        case incoming
        case outgoing
        case friends
    }

    public let person: FriendProfile
    public let status: Status
    public var id: UserID {
        person.id
    }

    public init(person: FriendProfile, status: Status) {
        self.person = person
        self.status = status
    }
}

public enum FriendshipAction: String, Sendable, Codable {
    case request
    case accept
    case decline
    case remove
}

/// The viewer is scoped explicitly so an account switch cannot turn a pending action into
/// an action for the next person. Backends also authorize each operation for the signed-in user.
public protocol FriendRepository: Sendable {
    func search(handle: String, viewer: UserID) async throws -> [FriendProfile]
    func connections(viewer: UserID) async throws -> [FriendConnection]
    func apply(_ action: FriendshipAction, to person: UserID, viewer: UserID) async throws
}

public enum FriendPresence: String, Sendable, Codable, Hashable {
    case online
    case away
    case focusing
    case offline

    public var title: String {
        rawValue.capitalized
    }
}

public struct FriendPresenceUpdate: Sendable, Codable, Hashable {
    public let userID: UserID
    public let status: FriendPresence

    public init(userID: UserID, status: FriendPresence) {
        self.userID = userID
        self.status = status
    }
}

public protocol FriendPresenceProviding: Sendable {
    func presence(viewer: UserID) async throws -> [FriendPresenceUpdate]
    func sharesPresence(viewer: UserID) async throws -> Bool
    func setSharesPresence(_ shares: Bool, viewer: UserID) async throws
    func publishPresence(_ status: FriendPresence, viewer: UserID) async throws
}

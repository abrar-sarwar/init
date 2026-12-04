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
    /// Their banner photo. The server sends it to accepted friends only (migration 0035).
    public let bannerURL: URL?
    /// Whether they let others see their Milo. `false` when the server said nothing (an older server, a request, a
    /// stranger): a Milo is only ever shown when it was explicitly allowed.
    public let showsMilo: Bool
    /// The look their Milo wears, when they show it. `nil` with `showsMilo` means the default Milo.
    public let miloAppearance: MiloAppearance?

    public init(
        id: UserID,
        handle: String,
        displayName: String,
        bio: String? = nil,
        avatarURL: URL? = nil,
        equippedFrameID: String? = nil,
        equippedBannerID: String? = nil,
        bannerURL: URL? = nil,
        showsMilo: Bool = false,
        miloAppearance: MiloAppearance? = nil
    ) {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.bio = bio
        self.avatarURL = avatarURL
        self.equippedFrameID = equippedFrameID
        self.equippedBannerID = equippedBannerID
        self.bannerURL = bannerURL
        self.showsMilo = showsMilo
        self.miloAppearance = showsMilo ? miloAppearance : nil
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case handle
        case displayName
        case bio
        case avatarURL
        case equippedFrameID
        case equippedBannerID
        case bannerURL
        case showsMilo
        case miloAppearance
    }

    /// Tolerant: payloads from before 0035 have none of the new fields, and a malformed photo link or Milo look drops
    /// only that field, never the person.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UserID.self, forKey: .id)
        handle = try c.decode(String.self, forKey: .handle)
        displayName = try c.decode(String.self, forKey: .displayName)
        bio = try c.decodeIfPresent(String.self, forKey: .bio)
        avatarURL = (try? c.decodeIfPresent(URL.self, forKey: .avatarURL)) ?? nil
        equippedFrameID = try c.decodeIfPresent(String.self, forKey: .equippedFrameID)
        equippedBannerID = try c.decodeIfPresent(String.self, forKey: .equippedBannerID)
        bannerURL = (try? c.decodeIfPresent(URL.self, forKey: .bannerURL)) ?? nil
        let shows = (try? c.decodeIfPresent(Bool.self, forKey: .showsMilo)) ?? nil
        showsMilo = shows ?? false
        miloAppearance = showsMilo ? ((try? c.decodeIfPresent(MiloAppearance.self, forKey: .miloAppearance)) ?? nil) : nil
    }
}

public extension FriendProfile {
    /// Their photo or banner to load, only when it is a picture in their own folder of the private bucket; never an
    /// arbitrary link, whatever a server or cache returned.
    func shownPicture(_ kind: MediaKind) -> URL? {
        let url = kind == .banner ? bannerURL : avatarURL
        return ProfileMediaPath.isStoredPath(url, kind: kind, owner: id) ? url : nil
    }

    /// The same person with the frame and banner on `profile` (what the server returned for this viewer).
    func wearing(_ profile: UserProfile) -> FriendProfile {
        FriendProfile(
            id: id, handle: handle, displayName: displayName, bio: bio, avatarURL: avatarURL,
            equippedFrameID: profile.equippedFrameID, equippedBannerID: profile.equippedBannerID,
            bannerURL: bannerURL, showsMilo: showsMilo, miloAppearance: miloAppearance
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

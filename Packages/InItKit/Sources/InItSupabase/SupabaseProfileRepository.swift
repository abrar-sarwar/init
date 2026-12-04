import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Own-profile writes and public profile reads use separate server projections.
public actor SupabaseProfileRepository: ProfileRepository {
    private struct PublicProfile: Decodable {
        let id: UserID
        let handle: String
        let displayName: String
        let bio: String?
        let avatarURL: URL?
        let bannerURL: URL?
        /// Present only when the server judged this viewer authorised (friend, circle or challenge mate, not blocked).
        let equippedFrameID: String?
        let equippedBannerID: String?

        var profile: UserProfile {
            var profile = UserProfile(
                id: id, handle: handle, displayName: displayName, bio: bio, avatarURL: avatarURL, bannerURL: bannerURL
            )
            profile.equippedFrameID = equippedFrameID
            profile.equippedBannerID = equippedBannerID
            return profile
        }
    }

    /// Both ids are always sent (null clears), because the server function takes the whole pair.
    private struct CosmeticsParameters: Encodable {
        let frameID: String?
        let bannerID: String?

        enum CodingKeys: String, CodingKey { case frame_id, banner_id }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(frameID, forKey: .frame_id)
            try container.encode(bannerID, forKey: .banner_id)
        }
    }

    private struct SaveParameters: Encodable {
        let descriptor: UserProfile
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration
    private var ownProfile: UserProfile?

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func profile(for userID: UserID) async throws -> UserProfile {
        guard let profile = try await profiles(for: [userID]).first else {
            throw RepositoryError.notFound
        }
        return profile
    }

    public func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        guard !userIDs.isEmpty else { return [] }
        let session = try await client.auth.session
        let viewer = UserID(session.user.id)
        let api = database(for: session)
        var profiles: [UserProfile] = []
        let peers = Set(userIDs).subtracting([viewer])
        if !peers.isEmpty {
            let rows: [PublicProfile] = try await api.from("public_profiles")
                .select(
                    "id,handle,displayName:display_name,bio,avatarURL:avatar_url,bannerURL:banner_url," +
                        "equippedFrameID:equipped_frame_id,equippedBannerID:equipped_banner_id"
                )
                .in("id", values: peers.map(\.description))
                .execute().value
            profiles = rows.map { withProjectPictures($0.profile) }
        }
        if userIDs.contains(viewer) {
            do {
                let rows: [UserProfile] = try await api.from("profiles")
                    .select(
                        "id,handle,displayName:display_name,bio,avatarURL:avatar_url,bannerURL:banner_url," +
                            "themeID:theme_id,interests,participation,onboardingCompletedAt:onboarding_completed_at," +
                            "miloAppearance:milo_appearance,showsMiloToOthers:shows_milo_to_others," +
                            "equippedFrameID:equipped_frame_id,equippedBannerID:equipped_banner_id,joinedAt:joined_at"
                    )
                    .eq("id", value: viewer.description)
                    .execute().value
                try verifyViewer(viewer)
                ownProfile = rows.first.map(withProjectPictures)
            } catch let error as URLError {
                // Peer rows must always be reauthorized. Only the account owner's own row can fall back.
                try verifyViewer(viewer)
                guard ownProfile?.id == viewer else { throw error }
            }
            if let ownProfile, ownProfile.id == viewer {
                profiles.append(ownProfile)
            }
        }
        try verifyViewer(viewer)
        return profiles
    }

    public func update(_ profile: UserProfile) async throws {
        let session = try await client.auth.session
        guard profile.id.rawValue == session.user.id else { throw RepositoryError.unauthorized }
        // Pictures are not part of a whole-profile save (migration 0034): they change only through `setPicture`, so
        // this save can never undo a picture change made meanwhile, and no device path is ever sent.
        var descriptor = profile
        descriptor.avatarURL = nil
        descriptor.bannerURL = nil
        let saved: Bool = try await database(for: session)
            .rpc("save_own_profile", params: SaveParameters(descriptor: descriptor)).execute().value
        guard saved else { throw RepositoryError.notFound }
        // The frame and banner go through their own function, which checks ownership against the server's inventory.
        // `false` means it holds no confirmed ownership of that item; the wrapper keeps the owner's choice on this
        // device, so the owner still sees it and nobody else does.
        let accepted: Bool = try await database(for: session)
            .rpc("set_profile_cosmetics", params: CosmeticsParameters(frameID: profile.equippedFrameID, bannerID: profile.equippedBannerID))
            .execute().value
        if !accepted, profile.cosmetics.isEmpty == false {
            _ = try? await database(for: session)
                .rpc("set_profile_cosmetics", params: CosmeticsParameters(frameID: nil, bannerID: nil)).execute()
        }
        try verifyViewer(profile.id)
        ownProfile = profile
    }

    private struct PictureParameters: Encodable {
        let kind: String
        let objectPath: String?

        enum CodingKeys: String, CodingKey {
            case kind
            case objectPath = "object_path"
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(kind, forKey: .kind)
            // Always sent (null to clear): PostgREST picks the function by the keys it receives.
            try container.encode(objectPath, forKey: .objectPath)
        }
    }

    /// Sets or clears one picture through `set_own_profile_picture` (0034), as an object path in the person's own
    /// folder. Anything else (a device file, another host, someone else's folder) is refused here and by the server.
    public func setPicture(_ url: URL?, kind: MediaKind, for userID: UserID) async throws {
        let session = try await client.auth.session
        guard userID.rawValue == session.user.id else { throw RepositoryError.unauthorized }
        guard kind == .avatar || kind == .banner else { throw MediaError.unsupported }
        let path: String?
        if let url {
            guard let stored = Self.picturePath(url, kind: kind, owner: userID, project: configuration.url) else {
                throw MediaError.unsupported
            }
            path = stored
        } else {
            path = nil
        }
        let saved: Bool = try await database(for: session)
            .rpc("set_own_profile_picture", params: PictureParameters(kind: kind.rawValue, objectPath: path)).execute().value
        guard saved else { throw RepositoryError.notFound }
        try verifyViewer(userID)
        if var cached = ownProfile, cached.id == userID {
            let shown = path.map { ProfileMediaPath.url(for: $0, project: configuration.url) }
            if kind == .avatar {
                cached.avatarURL = shown
            } else {
                cached.bannerURL = shown
            }
            ownProfile = cached
        }
    }

    /// The object path to store for a picture URL: only a picture of that kind in the owner's own folder, given as
    /// the stable URL on this project or as a bare path.
    static func picturePath(_ url: URL, kind: MediaKind, owner: UserID, project: URL) -> String? {
        ProfileMediaPath.storedPath(for: url, kind: kind, owner: owner, project: project)
    }

    /// A profile as the app uses it: a stored object path becomes the stable URL on this project (the host comes from
    /// the app's own configuration, never from the row). Anything else a row may still hold is dropped.
    private func withProjectPictures(_ profile: UserProfile) -> UserProfile {
        var shown = profile
        shown.avatarURL = Self.projectURL(profile.avatarURL, kind: .avatar, owner: profile.id, project: configuration.url)
        shown.bannerURL = Self.projectURL(profile.bannerURL, kind: .banner, owner: profile.id, project: configuration.url)
        return shown
    }

    static func projectURL(_ stored: URL?, kind: MediaKind, owner: UserID, project: URL) -> URL? {
        guard let stored, stored.scheme == nil, stored.host() == nil,
              let path = ProfileMediaPath.storedPath(for: stored, kind: kind, owner: owner, project: project) else { return nil }
        return ProfileMediaPath.url(for: path, project: project)
    }

    public func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        let session = try await client.auth.session
        let viewer = UserID(session.user.id)
        guard userID == nil || userID == viewer else { throw RepositoryError.unauthorized }
        let available: Bool = try await database(for: session)
            .rpc("profile_handle_available", params: ["candidate": handle]).execute().value
        try verifyViewer(viewer)
        return available
    }

    private func verifyViewer(_ viewer: UserID) throws {
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
    }

    private func database(for session: Session) -> PostgrestClient {
        // Pin the token so a concurrent account switch cannot change the request's identity.
        PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}

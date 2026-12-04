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
            profiles = rows.map(\.profile)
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
                ownProfile = rows.first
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
        let profile = Self.withShareablePictures(profile, server: ownProfile)
        let saved: Bool = try await database(for: session)
            .rpc("save_own_profile", params: SaveParameters(descriptor: profile)).execute().value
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

    /// The profile as it may be saved: a photo or banner that is not an https URL (a file on one device) is never sent;
    /// the server keeps the https picture it last had from this device, or none.
    static func withShareablePictures(_ profile: UserProfile, server: UserProfile?) -> UserProfile {
        var outgoing = profile
        let known = server?.id == profile.id ? server : nil
        // `nil` is a removal and is sent as it is.
        if profile.avatarURL != nil, !LocalProfilePictures.isShareable(profile.avatarURL) {
            outgoing.avatarURL = LocalProfilePictures.outgoing(known?.avatarURL)
        }
        if profile.bannerURL != nil, !LocalProfilePictures.isShareable(profile.bannerURL) {
            outgoing.bannerURL = LocalProfilePictures.outgoing(known?.bannerURL)
        }
        return outgoing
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
